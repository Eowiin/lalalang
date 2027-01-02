"""Le serveur de la maison.

L'app l'interroge par Tailscale. Le serveur ne garde rien de l'apprenant :
l'iPhone envoie à chaque échange ce qu'il faut, et range lui-même ce qui revient
(cadrage v2, décision 2).
"""

from __future__ import annotations

import base64
import logging
import shutil
import subprocess
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from contextlib import asynccontextmanager
from functools import lru_cache
from typing import Literal

from fastapi import FastAPI, File, Form, HTTPException, Request, UploadFile
from pydantic import BaseModel, Field, TypeAdapter, ValidationError

from .conversation import (Amorce, Amorces, Correction, CorrectionEcrite, CorrectionsEcrit,
                           CorrectionsEcritObjectif, Message, MotTrouve, Moteurs,
                           IssueTache, Niveau, Objectif, Profil, Recast, Tache,
                           UsageObjectif, juger_tache, amorces_propres, avec_cherches,
                           connus_du_tour, derniere_replique, langue_d_ecoute, lemmes_produits,
                           messages_amorces, messages_correction, messages_ecrit, messages_ouverture,
                           messages_recast, messages_tour, mesurer, modele_correction,
                           morceaux_conversation, mots_cherches_propres, mots_du_recast,
                           juger_par_phrase, phrases_d_un_ecrit, phrases_produites, recast_propre,
                           sans_demandes, sans_francais, texte_corrige, vraies_corrections)
from .ecrits import corriger, elements_presents
from .langue import Langue
from .llm import LLM, LLMIndisponible
from .missions import Etat, Jugement, Mission, decider, dire, lire, mots_manquants, vocabulaire
from .placement import JugementDefi, PlacementRequest, evaluer
from .prises import Carnet
from .prononciation.jugement import par_mots
from .seance import InputRequest, InputText, generer

VERSION = "0.2.0"
# Monte quand une route change de forme : l'app saura qu'elle parle à un serveur
# trop ancien ou trop récent pour elle (elle exige l'égalité, `HomeServer.supportedAPI`).
# Ajouter une route ne la fait pas monter : `modules` dit ce qui est prêt. 2 : le moteur
# adaptatif (placement, texte du bloc 2, voix, objectif et lemmes), monté avec l'app qui
# s'en sert.
API_VERSION = 2

# Le journal de uvicorn : ses messages sortent dans le terminal du serveur, sans réglage.
journal = logging.getLogger("uvicorn.error")


class Health(BaseModel):
    status: str
    version: str
    api: int
    gpu: str | None
    modules: list[str]


class Timings(BaseModel):
    """Le temps de chaque étape, en secondes."""
    listen: float | None = None
    think: float
    speak: float


class Reply(BaseModel):
    """Une réplique de l'IA. `audio` est un .m4a (AAC) en base64. `coverage` : la part
    de mots connus de la réplique, et `attempts` : combien de versions l'IA en a
    écrites (1 à 3), quand le profil donne `allowed_lemmas` et que la langue est
    chargée ; null sinon."""
    reply: str
    audio: str
    timings: Timings
    coverage: float | None = None
    attempts: int | None = None
    # Des débuts de réponse (étape 5b), quand le profil les demande ; null sinon, ou si
    # l'IA n'a pas pu les écrire.
    hints: list[Amorce] | None = None


class Turn(Reply):
    """`recast` (chantier 2) : sur une prise « Le dire en français », la phrase espagnole
    que l'apprenant voulait dire, à répéter. `reply` la reprend et `audio` est sa voix :
    l'IA ne répond pas à ce tour. Null sur un tour normal."""
    heard: str
    recast: str | None = None


class StartRequest(BaseModel):
    topic: str | None = None
    profile: Profil | None = None


class ReviewRequest(BaseModel):
    history: list[Message]
    objective: Objectif | None = None
    level: Niveau | None = None
    # La tâche jouée (chantier 5) : le récapitulatif dit si elle est réussie.
    task: Tache | None = None


class Review(BaseModel):
    """`objective_uses` : null sans objectif demandé. `lemmas_produced` : les lemmes
    des phrases de l'apprenant, par spaCy ; null si la langue n'est pas chargée.
    `searched` : les mots dits en français ou demandés (étape 6b), null au-delà de
    l'A1 sans demande. `task_outcome` : la tâche réussie ou pas encore (chantier 5) ;
    null sans tâche demandée, ou si le juge n'a pas pu répondre."""
    corrections: list[Correction]
    objective_uses: list[UsageObjectif] | None = None
    lemmas_produced: list[str] | None = None
    searched: list[MotTrouve] | None = None
    task_outcome: IssueTache | None = None


class WritingRequest(BaseModel):
    text: str
    level: Niveau | None = None
    objective: Objectif | None = None


class WritingReview(BaseModel):
    corrections: list[CorrectionEcrite]
    corrected_text: str
    objective_uses: list[UsageObjectif] | None = None
    lemmas_produced: list[str] | None = None


# Les phrases dites en une demande : le texte du bloc 2 en compte une vingtaine.
PHRASES_TTS_AU_PLUS = 40


class MissionTurn(BaseModel):
    """Un tour de mission : l'app garde `state` et le renvoie au tour suivant."""
    heard: str
    reply: str
    audio: str
    timings: Timings
    state: Etat
    # Les cases que cette phrase vient de remplir, et celle dont la réponse est refusée.
    filled: list[int]
    refused: int | None = None
    # `success`, `missed` (une case manquée), ou rien : la scène continue.
    end: Literal["success", "missed"] | None = None


class Listened(BaseModel):
    """Une phrase répétée : ce que Whisper a compris, et les mots attendus qu'il n'a pas."""
    heard: str
    missing: list[str]


class LessonWritingRequest(BaseModel):
    text: str = Field(max_length=2000)
    brief: str
    # Ce que le texte doit contenir, et ce que l'élève a sous les yeux.
    checks: list[str] = Field(default_factory=list)
    visible: str = ""
    # Les phrases de l'unité, justes par définition.
    phrases: list[str] = Field(default_factory=list)
    level: str = "A1"


class LessonWriting(BaseModel):
    corrections: list[CorrectionEcrite]
    corrected_text: str
    # Pour chaque élément de `checks`, s'il y est.
    present: list[bool]


class TTSRequest(BaseModel):
    sentences: list[str] = Field(min_length=1, max_length=PHRASES_TTS_AU_PLUS)


class SentenceAudio(BaseModel):
    """Une phrase et sa voix, un .m4a (AAC) en base64."""
    text: str
    audio: str


class Speech(BaseModel):
    audios: list[SentenceAudio]
    seconds: float


class Phone(BaseModel):
    """Un son attendu, jugé. `heard` : ce qui a été entendu à la place, pour une faute
    ou un indice. `reason` : qui l'a repéré (gop, r, zipa). `hint` : un simple indice
    (le r roulé dit battu, que beaucoup de natifs font), pas une faute. `start` et
    `end` : sa place dans l'audio, en secondes. Un son non noté (mot étranger, sigle)
    a `score` à null."""
    expected: str
    heard: str | None
    fault: bool
    reason: str | None
    hint: bool
    tip: str | None
    score: float | None
    threshold: float | None
    start: float | None
    end: float | None


class Word(BaseModel):
    text: str
    fault: bool
    phonemes: list[Phone]


class Pronunciation(BaseModel):
    """Le jugement d'une phrase. `heard` : les sons reconnus, sans la phrase attendue."""
    words: list[Word]
    heard: str
    seconds: float


DUREE_MIN = 0.3  # secondes d'audio : en dessous, rien à juger


@lru_cache(maxsize=1)
def gpu_name() -> str | None:
    """Le nom de la carte graphique, si `nvidia-smi` répond. Sous WSL2, il est
    fourni par le pilote Windows. Lu une fois : la carte ne change pas en route."""
    if shutil.which("nvidia-smi") is None:
        return None
    try:
        out = subprocess.run(
            ["nvidia-smi", "--query-gpu=name", "--format=csv,noheader"],
            capture_output=True, text=True, timeout=5, check=True,
        ).stdout
    except (subprocess.SubprocessError, OSError):
        return None
    first = out.strip().splitlines()
    return first[0].strip() if first else None


def charger_moteurs() -> Moteurs:
    """Les vrais modèles, chargés et préchauffés. Importés ici seulement : les tests
    n'ont pas à tirer PyTorch."""
    from .moteurs import Reels, Reglages

    reglages = Reglages.depuis_environnement()
    journal.info("Chargement de Whisper %s et de la voix…", reglages.whisper)
    moteurs = Reels.charger(reglages)
    journal.info("IA : %s. Voix : %s.", moteurs.llm.nom, moteurs.tts.nom)
    debut = time.perf_counter()
    try:
        moteurs.prechauffer()
        journal.info("Tour à vide fait en %.1f s.", time.perf_counter() - debut)
    except LLMIndisponible as erreur:
        journal.warning("L'IA ne répond pas (%s) : la conversation attendra.", erreur)
    return moteurs


def charger_prononciation():
    """Les deux modèles phonétiques (wav2vec2 sur la carte, ZIPA sur le processeur).
    S'ils manquent, la conversation tourne quand même."""
    from .prononciation.analyse import MODELE, Analyseur

    journal.info("Chargement de la prononciation (%s et ZIPA)…", MODELE)
    try:
        analyseur = Analyseur()
        # Le premier passage sur la carte est lent : fait ici, pas sur la première phrase.
        import numpy
        analyseur.analyser(numpy.zeros(16000, numpy.float32), "Hola")
        return analyseur
    except Exception:
        journal.exception("La prononciation n'a pas pu être chargée : elle restera indisponible.")
        return None


def charger_langue() -> Langue | None:
    """spaCy, pour mesurer les mots connus d'un texte. S'il manque, le reste tourne."""
    from .langue.analyse import MODELE, Spacy

    journal.info("Chargement de la langue (%s)…", MODELE)
    try:
        langue = Spacy()
        langue.lemmatiser("Hola, ¿qué tal?")
        return langue
    except Exception:
        journal.exception("La langue n'a pas pu être chargée : elle restera indisponible.")
        return None


def create_app(moteurs: Moteurs | None = None, charger: bool = True,
               prononciation=None, langue: Langue | None = None) -> FastAPI:
    """`moteurs`, `prononciation` et `langue` : des modèles déjà prêts (les tests passent des
    faux). Sans eux et avec `charger`, les vrais sont chargés au démarrage ; sans eux
    et sans `charger`, le serveur ne fait que répondre au voyant."""

    @asynccontextmanager
    async def demarrage(app: FastAPI):
        if app.state.moteurs is None and charger:
            app.state.moteurs = charger_moteurs()
        if app.state.prononciation is None and charger:
            app.state.prononciation = charger_prononciation()
        if app.state.langue is None and charger:
            app.state.langue = charger_langue()
        yield

    app = FastAPI(title="Assimil, serveur de la maison", version=VERSION, lifespan=demarrage)
    app.state.moteurs = moteurs
    app.state.prononciation = prononciation
    app.state.langue = langue
    # Les prises des débutants, gardées pour l'essai du crosstalk si la variable le demande.
    app.state.prises = Carnet.depuis_environnement()
    # Une carte graphique, un utilisateur : les tours passent l'un après l'autre.
    verrou = threading.Lock()

    def prets(request: Request) -> Moteurs:
        m = request.app.state.moteurs
        if m is None:
            raise HTTPException(503, "La conversation n'est pas chargée sur ce serveur.")
        return m

    def chrono(fonction, *args):
        debut = time.perf_counter()
        resultat = fonction(*args)
        return resultat, round(time.perf_counter() - debut, 2)

    def penser(fonction, *args):
        try:
            return chrono(fonction, *args)
        except LLMIndisponible as erreur:
            raise HTTPException(503, f"L'IA ne répond pas : {erreur}") from erreur

    def repliquer(request: Request, messages: list[dict], profil: Profil | None,
                  phrase: str | None = None, ecoute: float | None = None,
                  historique: list[Message] | None = None, fin: bool = False) -> Reply:
        """La réplique de l'IA, mesurée si l'app donne les mots connus, puis dite. Les
        amorces, quand le profil les demande, s'écrivent pendant que la voix se fait."""
        m = request.app.state.moteurs
        langue: Langue | None = request.app.state.langue
        debut = time.perf_counter()
        reponse, _ = penser(m.repondre, messages)
        # Lue à voix haute : pas d'astérisques (l'IA en met parfois, « *usted* »).
        reponse = reponse.replace("*", "")
        couverture = essais = None
        if profil and profil.allowed_lemmas and langue is not None:
            mesure = mesurer(reponse, m.repondre, langue, connus_du_tour(profil, phrase, langue),
                             profil.level)
            reponse, couverture, essais = mesure.texte, mesure.couverture, mesure.essais
            if essais > 1:
                journal.info("Réplique réécrite (%d versions), couverture %.0f %%.",
                             essais, couverture * 100)
        ia = round(time.perf_counter() - debut, 2)
        if profil and profil.hints and not fin:
            with ThreadPoolExecutor(max_workers=1) as fond:
                en_cours = fond.submit(amorcer, m, historique or [], reponse, profil)
                audio, voix = chrono(m.dire, reponse)
                amorces = en_cours.result()
        else:
            audio, voix = chrono(m.dire, reponse)
            amorces = None
        return Reply(reply=reponse, audio=base64.b64encode(audio).decode(),
                     timings=Timings(listen=ecoute, think=ia, speak=voix),
                     coverage=couverture, attempts=essais, hints=amorces)

    def rendre_en_espagnol(m: Moteurs, historique: list[Message], francais: str,
                           profil: Profil | None, ecoute: float | None) -> Turn:
        """La phrase espagnole d'une prise en français, et sa voix. Ni mesurée (l'abaisser
        trahirait le sens), ni amorcée : elle est elle-même l'aide."""
        recast, ia = penser(m.structurer, messages_recast(historique, francais, profil), Recast)
        es = recast_propre(recast)
        if not es:
            raise HTTPException(503, "L'IA n'a pas rendu la phrase en espagnol : réessaie.")
        audio, voix = chrono(m.dire, es)
        return Turn(heard=francais, recast=es, reply=es, audio=base64.b64encode(audio).decode(),
                    timings=Timings(listen=ecoute, think=ia, speak=voix))

    def amorcer(m: Moteurs, historique: list[Message], reponse: str, profil: Profil) -> list[Amorce] | None:
        """Les amorces, ou rien : elles aident, la réplique ne les attend pas."""
        try:
            return amorces_propres(m.structurer(messages_amorces(historique, reponse, profil), Amorces)) or None
        except Exception as erreur:  # noqa: BLE001 — une aide qui manque ne fait pas échouer le tour
            journal.warning("Amorces impossibles : %s", erreur)
            return None

    def lemmes(request: Request, phrases: list[str] | list[tuple[str, str | None]]) -> list[str] | None:
        langue: Langue | None = request.app.state.langue
        return lemmes_produits(phrases, langue) if langue is not None else None

    @app.get("/health")
    def health(request: Request) -> Health:
        """Ce que le voyant de l'app interroge : le serveur répond, sur quelle carte,
        et quels modules sont prêts."""
        etat = request.app.state
        moteurs, langue = etat.moteurs is not None, etat.langue is not None
        modules = [nom for nom, pret in (("conversation", moteurs),
                                         ("placement", moteurs),
                                         ("session_input", moteurs and langue),
                                         ("tts", moteurs),
                                         ("pronunciation", etat.prononciation is not None),
                                         ("language", langue),
                                         ("lessons", getattr(etat.moteurs, "lecons", None) is not None))
                   if pret]
        return Health(status="ok", version=VERSION, api=API_VERSION, gpu=gpu_name(), modules=modules)

    @app.post("/conversation/start")
    def start(request: Request, body: StartRequest | None = None) -> Reply:
        """La première réplique : l'IA salue et propose un sujet."""
        prets(request)
        profil = body.profile if body else None
        if profil:
            journal.info("Profil reçu : %s", _resume(profil))
        with verrou:
            return repliquer(request, messages_ouverture(body.topic if body else None, profil), profil)

    @app.post("/conversation/turn")
    def turn(request: Request,
             history: str = Form("[]", description="les répliques précédentes, en JSON"),
             audio: UploadFile | None = File(None),
             text: str | None = Form(None),
             profile: str | None = Form(None, description="le profil de l'apprenant, en JSON"),
             closing: bool = Form(False, description="la dernière réponse permise : l'IA conclut"),
             ask: bool = Form(False, description="une demande « Je ne sais pas le dire », en français")) -> Turn:
        """Un tour : ce que l'apprenant a dit (audio, ou texte), et la réponse. Une
        demande s'écoute en français et ne compte pas comme une réponse : `closing` n'y
        joue pas, et l'IA n'y répond pas : le serveur rend la phrase espagnole (`recast`)."""
        m = prets(request)
        try:
            historique = TypeAdapter(list[Message]).validate_json(history)
        except ValidationError as erreur:
            raise HTTPException(422, f"Historique illisible : {erreur.errors()[0]['msg']}") from erreur
        try:
            profil = Profil.model_validate_json(profile) if profile else None
        except ValidationError as erreur:
            raise HTTPException(422, f"Profil illisible : {erreur.errors()[0]['msg']}") from erreur
        if audio is None and not (text and text.strip()):
            raise HTTPException(422, "Il faut un audio ou un texte.")
        with verrou:
            if audio is not None:
                son, ecoute_en = audio.file.read(), langue_d_ecoute(ask)
                compris, ecoute = chrono(m.ecouter, son, derniere_replique(historique), ecoute_en)
                carnet: Carnet | None = request.app.state.prises
                if carnet is not None and ecoute_en == "es":
                    carnet.garder(son, audio.filename, compris, derniere_replique(historique))
            else:
                compris, ecoute = text.strip(), None
            if not compris:
                raise HTTPException(422, "Je n'ai rien entendu.")
            if ask:
                return rendre_en_espagnol(m, historique, compris, profil, ecoute)
            replique = repliquer(request, messages_tour(historique, compris, profil, fin=closing),
                                 profil, compris, ecoute,
                                 historique=historique + [Message(role="user", content=compris)],
                                 fin=closing)
        return Turn(heard=compris, **replique.model_dump())

    @app.post("/conversation/review")
    def review(request: Request, body: ReviewRequest) -> Review:
        """Le récapitulatif : les phrases fautives de l'apprenant, corrigées."""
        m = prets(request)
        # Une demande n'est pas une production : ni corrigée comme telle, ni lemmatisée ;
        # la phrase qui suit un recast ne compte pas les mots du recast.
        phrases = phrases_produites(body.history)
        cherches = avec_cherches(body.history, body.level)
        if not any(msg.role == "user" for msg in body.history):
            return Review(corrections=[], objective_uses=[] if body.objective else None,
                          lemmas_produced=[] if request.app.state.langue is not None else None,
                          searched=[] if cherches else None,
                          task_outcome=issue_tache(m, body) if body.task else None)
        bloc = (messages_correction(body.history, body.objective, body.level),
                modele_correction(bool(body.objective), cherches))
        # Chaque phrase sans l'objectif : il est jugé d'un bloc (`juger_par_phrase`).
        par_phrase = [(messages_correction(morceau, None, body.level),
                       modele_correction(False, avec_cherches(morceau, body.level)))
                      for morceau in morceaux_conversation(body.history)]
        with verrou, ThreadPoolExecutor(1) as pool:
            # La tâche se juge pendant les corrections : un appel à part, à Mistral.
            tache = pool.submit(issue_tache, m, body) if body.task else None
            (recap, corrections), _ = penser(juger_par_phrase, m.structurer, bloc, par_phrase)
            if corrections is None:
                journal.warning("Récapitulatif : une phrase n'a pas pu être jugée seule, "
                                "les corrections d'un bloc servent.")
            trouves = mots_cherches_propres(recap.searched, body.history) if cherches else None
            francais = [c.fr for c in trouves or []]
            if cherches and (langue := request.app.state.langue) is not None:
                # Ceux des recasts d'abord : leur carte a une vraie traduction.
                du_recast = mots_du_recast(body.history, langue)
                deja = {mot.lemma for mot in du_recast}
                trouves = du_recast + [mot for mot in trouves or [] if mot.lemma not in deja]
            produits = lemmes(request, [(propre, recast) for phrase, recast in phrases
                                        for propre in sans_francais([phrase], francais)])
        return Review(corrections=vraies_corrections(
                          sans_demandes(recap.corrections if corrections is None else corrections,
                                        body.history),
                          usages=recap.objective_uses if body.objective else None),
                      objective_uses=recap.objective_uses if body.objective else None,
                      lemmas_produced=produits, searched=trouves,
                      task_outcome=tache.result() if tache else None)

    def issue_tache(m: Moteurs, body: ReviewRequest) -> IssueTache | None:
        """La tâche jugée ; null si le juge échoue : le récapitulatif part quand même."""
        try:
            return juger_tache(m.structurer, body.task, body.history, body.level)
        except Exception as erreur:  # noqa: BLE001 — le reste du récapitulatif vaut plus que la tâche
            journal.warning("Récapitulatif : la tâche %s n'a pas pu être jugée (%s).", body.task.id, erreur)
            return None

    @app.post("/writing/review")
    def writing_review(request: Request, body: WritingRequest) -> WritingReview:
        """L'écrit du bloc 4, corrigé : les phrases fautives, le texte entier corrigé, et
        l'objectif du jour jugé."""
        m = prets(request)
        texte = body.text.strip()
        if not texte:
            raise HTTPException(422, "Il faut un texte.")
        bloc = (messages_ecrit(texte, body.objective, body.level),
                CorrectionsEcritObjectif if body.objective else CorrectionsEcrit)
        par_phrase = [(messages_ecrit(phrase, None, body.level), CorrectionsEcrit)
                      for phrase in phrases_d_un_ecrit(texte)]
        with verrou:
            (recap, corrections), _ = penser(juger_par_phrase, m.structurer, bloc, par_phrase)
            if corrections is None:
                journal.warning("Écrit : une phrase n'a pas pu être jugée seule, "
                                "les corrections d'un bloc servent.")
            produits = lemmes(request, [texte])
        gardees = vraies_corrections(recap.corrections if corrections is None else corrections,
                                     ecrit=True, usages=recap.objective_uses if body.objective else None)
        # Le texte corrigé suit les corrections montrées ; celui du bloc, sinon.
        corrige = texte_corrige(texte, gardees) if corrections is not None else None
        return WritingReview(corrections=gardees,
                             corrected_text=corrige or recap.corrected_text,
                             objective_uses=recap.objective_uses if body.objective else None,
                             lemmas_produced=produits)

    def ia_des_lecons(m: Moteurs) -> LLM:
        lecons = getattr(m, "lecons", None)
        if lecons is None:
            raise HTTPException(503, "L'IA des leçons n'est pas chargée sur ce serveur.")
        return lecons

    def ecouter_prise(request: Request, m: Moteurs, audio: UploadFile, contexte: str | None,
                      vocabulaire: str | None = None) -> tuple[str, float]:
        """Une prise en espagnol, transcrite, et gardée si le serveur garde les prises."""
        son = audio.file.read()
        try:
            with verrou:
                compris, duree = chrono(m.ecouter, son, contexte, "es", vocabulaire)
        except subprocess.CalledProcessError as erreur:
            raise HTTPException(422, "Audio illisible.") from erreur
        carnet: Carnet | None = request.app.state.prises
        if carnet is not None:
            carnet.garder(son, audio.filename, compris, contexte)
        if not compris:
            raise HTTPException(422, "Je n'ai rien entendu.")
        return compris, duree

    @app.post("/mission/turn")
    def mission_turn(request: Request,
                     mission: str = Form(..., description="la mission de l'unité, en JSON"),
                     history: str = Form(..., description="les répliques, l'ouverture comprise, en JSON"),
                     state: str = Form("{}", description="l'état rendu au tour d'avant, en JSON"),
                     level: str = Form("A1"),
                     audio: UploadFile | None = File(None),
                     text: str | None = Form(None)) -> MissionTurn:
        """Un tour d'une mission orale. Le code décide des cases, des prix et de la fin ; l'IA
        juge, et ne parle que si la scène n'avance pas (`missions.py`)."""
        m = prets(request)
        ia = ia_des_lecons(m)
        try:
            donnees = Mission.model_validate_json(mission).donnees()
            historique = [(h.role, h.content) for h in TypeAdapter(list[Message]).validate_json(history)]
            etat = TypeAdapter(Etat).validate_json(state)
        except ValidationError as erreur:
            raise HTTPException(422, f"Mission illisible : {erreur.errors()[0]['msg']}") from erreur
        if not etat.convient(donnees):
            raise HTTPException(422, "L'état ne va pas avec cette mission.")
        if not historique or historique[-1][0] != "assistant":
            raise HTTPException(422, "L'historique doit finir par le partenaire.")
        if audio is None and not (text and text.strip()):
            raise HTTPException(422, "Il faut un audio ou un texte.")
        if audio is not None:
            compris, ecoute = ecouter_prise(request, m, audio, historique[-1][1],
                                            vocabulaire(donnees))
        else:
            compris, ecoute = text.strip(), None
        historique.append(("user", compris))

        def jouer():
            neuves, refus = lire(donnees, etat, historique, lambda msgs: ia.structured(msgs, Jugement))
            suite = decider(donnees, etat, neuves, refus, historique)
            return neuves, refus, suite, dire(donnees, suite, historique, ia.chat, level)[0]

        (neuves, refus, suite, reponse), ia_duree = penser(jouer)
        with verrou:
            voix, duree = chrono(m.dire, reponse)
        return MissionTurn(heard=compris, reply=reponse, audio=base64.b64encode(voix).decode(),
                           timings=Timings(listen=ecoute, think=ia_duree, speak=duree),
                           state=etat, filled=neuves, refused=refus,
                           end={"reussie": "success", "manquee": "missed"}.get(suite.fin))

    @app.post("/lesson/listen")
    def lesson_listen(request: Request,
                      audio: UploadFile = File(..., description="la phrase dite"),
                      text: str = Form(..., description="la phrase attendue")) -> Listened:
        """Une phrase redite de mémoire : a-t-on entendu tous ses mots ?"""
        m = prets(request)
        if not text.strip():
            raise HTTPException(422, "Il faut la phrase attendue.")
        compris, _ = ecouter_prise(request, m, audio, None)
        return Listened(heard=compris, missing=mots_manquants(text, compris))

    @app.post("/lesson/writing")
    def lesson_writing(request: Request, body: LessonWritingRequest) -> LessonWriting:
        """Le texte d'une leçon : ce qui manque, et les fautes, contrôlées (`ecrits.py`)."""
        ia = ia_des_lecons(prets(request))
        texte = body.text.strip()
        if not texte:
            raise HTTPException(422, "Il faut un texte.")

        def juger():
            with ThreadPoolExecutor(2) as pool:
                presents = pool.submit(elements_presents, ia.structured, texte, body.brief, body.checks,
                                       body.visible, body.level)
                corriges = pool.submit(corriger, ia.structured, texte, body.brief, body.phrases, body.level)
                return presents.result(), corriges.result()

        (presents, (corrections, corrige, _)), duree = penser(juger)
        journal.info("Texte de leçon : %d corrections en %.1f s.", len(corrections), duree)
        return LessonWriting(corrections=corrections, corrected_text=corrige, present=presents)

    @app.post("/placement/evaluate")
    def placement(request: Request, body: PlacementRequest) -> list[JugementDefi]:
        """Les défis du placement, un verdict chacun : `shown`, `correct_not_shown` ou
        `wrong`. Les réponses vides ou identiques au paquet sont triées sans l'IA."""
        m = prets(request)
        with verrou:
            verdicts, duree = penser(evaluer, body.items, m.structurer, body.level)
        journal.info("Placement : %d défis jugés en %.1f s.", len(verdicts), duree)
        return verdicts

    @app.post("/session/generate-input")
    def generate_input(request: Request, body: InputRequest) -> InputText:
        """Le texte du bloc 2, écrit pour l'apprenant et mesuré : 95 % de mots connus
        visés, nouvelle formulation sous 92 %."""
        m = prets(request)
        langue: Langue | None = request.app.state.langue
        if langue is None:
            raise HTTPException(503, "La langue (spaCy) n'est pas chargée sur ce serveur.")
        with verrou:
            texte, duree = penser(generer, body, m.rediger, langue, m.structurer)
        journal.info("Texte du bloc 2 : %d versions, couverture %.0f %%, en %.1f s.",
                     texte.attempts, texte.coverage * 100, duree)
        return texte

    @app.post("/tts")
    def tts(request: Request, body: TTSRequest) -> Speech:
        """Chaque phrase à voix haute, un .m4a par phrase, dans l'ordre."""
        m = prets(request)
        phrases = [p.strip() for p in body.sentences]
        if not all(phrases):
            raise HTTPException(422, "Une phrase est vide.")
        debut = time.perf_counter()
        with verrou:
            audios = [SentenceAudio(text=p, audio=base64.b64encode(m.dire(p)).decode())
                      for p in phrases]
        return Speech(audios=audios, seconds=round(time.perf_counter() - debut, 2))

    @app.post("/pronunciation")
    def pronunciation(request: Request,
                      audio: UploadFile = File(..., description="la phrase dite (m4a, wav…)"),
                      text: str = Form(..., description="la phrase attendue")) -> Pronunciation:
        """Juge chaque son d'une phrase lue : les fautes d'un francophone (θ, jota, r, v)
        et tout son trop loin de ce que disent les natifs."""
        analyseur = request.app.state.prononciation
        if analyseur is None:
            raise HTTPException(503, "La prononciation n'est pas chargée sur ce serveur.")
        if not text.strip():
            raise HTTPException(422, "Il faut la phrase attendue.")
        from .moteurs import decoder_16k

        try:
            son = decoder_16k(audio.file.read())
        except subprocess.CalledProcessError as erreur:
            raise HTTPException(422, "Audio illisible.") from erreur
        if len(son) < DUREE_MIN * 16000:
            raise HTTPException(422, "L'enregistrement est trop court.")
        with verrou:
            try:
                resultat, duree = chrono(analyseur.analyser, son, text)
            except ValueError as erreur:  # la phrase ne se transcrit pas en sons
                raise HTTPException(422, f"Phrase illisible : {erreur}") from erreur
        return Pronunciation(words=par_mots(resultat), heard=" ".join(resultat["entendu"]),
                             seconds=duree)

    return app


def _resume(profil: Profil) -> str:
    """Le profil pour le journal, sans la liste des lemmes connus (des centaines)."""
    resume = profil.model_dump(exclude={"allowed_lemmas", "objective"}, exclude_none=True)
    if profil.objective:
        resume["objective"] = profil.objective.id
    if profil.allowed_lemmas:
        resume["allowed_lemmas"] = len(profil.allowed_lemmas)
    return str(resume)


app = create_app()
