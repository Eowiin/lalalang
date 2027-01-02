"""La conversation : les consignes données à l'IA, et la forme des échanges.

Rien ici ne charge de modèle : les modèles sont dans `moteurs.py`, derrière
l'interface `Moteurs`, que les tests remplacent par un faux. La mesure d'une réplique
passe par une `Langue` (spaCy), que les tests remplacent aussi.
"""

from __future__ import annotations

import difflib
import re
import unicodedata
from collections.abc import Callable, Iterable
from concurrent.futures import ThreadPoolExecutor
from typing import Literal, Protocol, TypeVar

from pydantic import BaseModel, Field

from .langue import Couverture, Langue
from .langue.syntaxe import regle as regle_syntaxe
from .llm import LLMIndisponible

M = TypeVar("M", bound=BaseModel)
V = TypeVar("V")
C = TypeVar("C", bound="Correction")

Niveau = Literal["A0", "A1", "A2", "B1", "B2", "C1", "C2"]
Mode = Literal["roleplay", "speed"]

# Sans niveau, la conversation d'avant le moteur adaptatif : l'app actuelle n'en envoie pas.
NIVEAU_PAR_DEFAUT = "A2-B1"

CONSIGNE_MODELE = """Eres un compañero de conversación para un estudiante francés de español \
(nivel {niveau}, español de España). Habláis de forma natural, como dos amigos.

Reglas:
- Responde siempre en español de España, en {longueur}.
- Reacciona primero a lo que acaba de decir el estudiante, como haría un amigo que escucha.
- Si dice que no conoce o no entiende una palabra, explícasela con palabras sencillas antes de seguir.
- Si dice algo en francés porque no sabe decirlo en español, dale con naturalidad la palabra o \
la frase en español, dentro de la conversación, y sigue.
- {style}
- Termina siempre con una pregunta para que la conversación siga.
- No corrijas los errores del estudiante durante la conversación: responde a lo que quiso decir.
- Nada de listas, emojis, asteriscos ni formato: tu respuesta se leerá en voz alta."""

LONGUEUR = "1 a 3 frases cortas"
LONGUEUR_RAPIDE = "1 o 2 frases cortas como máximo"

STYLE = "Usa un vocabulario sencillo y frases claras."
# Le vocabulaire se règle par la mesure (`allowed_lemmas`) ; la consigne ne donne que le ton.
STYLES: dict[str, str] = {
    "A0": "Usa frases muy cortas, de 8 palabras como máximo, y solo palabras muy corrientes.",
    "A1": "Usa frases cortas y palabras muy corrientes, en presente sobre todo.",
    "A2": STYLE,
    "B1": STYLE,
    "B2": "Usa un vocabulario corriente y natural, sin simplificar de más.",
    "C1": "Habla con naturalidad, como con un nativo, con alguna expresión idiomática.",
    "C2": "Habla con naturalidad, como con un nativo, con alguna expresión idiomática.",
}

CONSIGNE = CONSIGNE_MODELE.format(niveau=NIVEAU_PAR_DEFAUT, longueur=LONGUEUR, style=STYLE)

# Une consigne de tour, pas un message de l'apprenant : elle n'entre pas dans
# l'historique que l'app garde.
OUVERTURE = ("(Empieza tú la conversación: saluda al estudiante y propón un tema de la vida "
             "cotidiana con una pregunta sencilla.)")
OUVERTURE_SUJET = ("(Empieza tú la conversación: saluda al estudiante y propón hablar de este "
                   "tema, con una pregunta sencilla: {sujet})")
OUVERTURE_ROLEPLAY = ("(Empieza tú: abre la escena del escenario con una primera réplica corta, "
                      "ya en tu papel, que termine con una pregunta.)")
OUVERTURE_RAPIDE = ("(Empieza tú: saluda en pocas palabras y lanza enseguida la primera pregunta "
                    "directa{sujet}.)")


class Objectif(BaseModel):
    """Un micro-objectif, tel que `Resources/curriculum/es/objectives.json` le décrit.
    L'app l'envoie en entier : le serveur n'a pas de copie du référentiel."""
    id: str
    titre: str
    regle: str
    prompt_ia: str = ""
    validation: str = ""


class Tache(BaseModel):
    """Une tâche « je peux… » (chantier 5), telle que `Resources/curriculum/es/tasks.json`
    la décrit. L'app l'envoie en entière, comme l'objectif, avec un seul des `obstacles`
    du paquet (celui du jour) dans `obstacle` ; le `brief` de l'apprenant ne part pas.
    `scene`, `obstacle` et `success` sont en français, pour l'IA et le juge seuls.
    `formal` : le rôle de l'IA vouvoie (*usted*) ; à l'essai, la secrétaire tutoyait."""
    id: str
    level: Niveau | None = None
    can_do: str
    scene: str
    obstacle: str
    success: str
    formal: bool = False


class Profil(BaseModel):
    """Ce que l'iPhone sait de l'apprenant, joint à la conversation
    (`docs/module-profil.md`, étape 3 ; `docs/moteur-adaptatif.md`). Le serveur ne le
    garde pas. Tout est optionnel : l'app d'aujourd'hui n'envoie que `watch` et `words`."""
    # La faute qui revient le plus, telle que l'IA l'a nommée au récapitulatif.
    watch: str | None = None
    # Des mots compris en révision, pas encore sus dans l'autre sens.
    words: list[str] = Field(default_factory=list)
    level: Niveau | None = None
    # L'objectif du jour. Sans `mode`, il est amené comme `watch`.
    objective: Objectif | None = None
    # `roleplay` : le `prompt_ia` de l'objectif sert de scénario. `speed` : des questions
    # directes en rafale, sur l'objectif s'il y en a un, sinon faciles, pour la
    # fluidité. Absent : la conversation libre.
    mode: Mode | None = None
    # Les lemmes que l'apprenant connaît. Ils ne servent qu'à mesurer la réplique, jamais
    # dans la consigne : une liste de 800 mots noierait un modèle de 8B.
    allowed_lemmas: list[str] = Field(default_factory=list)
    # Des débuts de réponse sous chaque réplique (étape 5b) : l'app les demande pour un
    # apprenant A0 ou A1, contre la page blanche.
    hints: bool = False
    # La tâche du bloc 3 (chantier 5), avec `mode` = `roleplay` : elle remplace le
    # scénario de l'objectif, qui reste amené comme un moyen.
    task: Tache | None = None


# Une consigne courte garde l'IA rapide et concentrée.
MOTS_AU_PLUS = 5
# Le point qui revient : à l'ouverture, puis une réplique sur trois. À chaque tour,
# la conversation ne parle plus que de lui.
POINT_TOUS_LES = 3


def style(niveau: str | None) -> str:
    """Le ton du niveau, et son plafond de syntaxe (chantier 4) s'il en a un."""
    ton = STYLES.get(niveau or "", STYLE)
    plafond = regle_syntaxe(niveau)
    return f"{ton} {plafond}" if plafond else ton


def consigne(profil: Profil | None = None) -> str:
    """La consigne de conversation, avec le profil quand l'app en envoie un."""
    if profil is None:
        return CONSIGNE
    rapide = profil.mode == "speed"
    texte = CONSIGNE_MODELE.format(niveau=profil.level or NIVEAU_PAR_DEFAUT,
                                   longueur=LONGUEUR_RAPIDE if rapide else LONGUEUR,
                                   style=style(profil.level))
    lignes = []
    objectif = profil.objective
    if tache := _tache(profil):
        texte = (texte.replace(ENTRE_AMIS, EN_SCENE)
                 .replace(QUESTION_A_LA_FIN, FIN_DE_TACHE)
                 + "\n" + (USTED if tache.formal else TU))
        lignes += consigne_tache(tache)
    elif _scenario_objectif(profil):
        lignes.append("- Juego de rol. Este es el escenario, escrito en francés solo para ti: «"
                      + objectif.prompt_ia.strip() + "». Interpreta tu papel de principio a fin, "
                      "sin salir de la escena.")
    if rapide:
        lignes.append("- Ronda rápida: reacciona en pocas palabras y lanza enseguida otra pregunta "
                      "directa y corta, una tras otra, como en un juego de preguntas.")
        if objectif:
            lignes.append("- Tus preguntas deben llevar al estudiante a usar este punto: «"
                          + _point(objectif) + "». Nunca lo nombres, nunca ofrezcas opciones y no "
                          "le corrijas.")
        else:
            # Sans objectif, la rafale du bloc 4 : rendre fluide ce qui est déjà su.
            lignes.append("- Haz preguntas fáciles sobre cosas que ya sabe decir, que pueda "
                          "contestar al momento sin buscar palabras: lo que importa es que hable "
                          "con soltura, no aprender algo nuevo.")
    elif objectif and not _scenario_objectif(profil):
        lignes.append("- El objetivo de hoy es este punto: «" + _point(objectif) + "». De vez en "
                      "cuando, haz preguntas normales cuya respuesta lo necesite. Nunca lo nombres, "
                      "nunca ofrezcas opciones y no le corrijas.")
    if mots := _mots(profil):
        lignes.append("- El estudiante está aprendiendo estas palabras: " + ", ".join(mots)
                      + ". Úsalas en tus respuestas, una por respuesta, para que las oiga y se "
                      "anime a usarlas.")
    if surveiller := _surveiller(profil):
        lignes.append("- El estudiante suele equivocarse en este punto: «" + surveiller
                      + "». De vez en cuando, haz preguntas normales cuya respuesta lo necesite. "
                      "Nunca nombres el punto, nunca ofrezcas opciones como «eres o estás», y no "
                      "le corrijas.")
    return texte + ("\n" + "\n".join(lignes) if lignes else "")


def _point(objectif: Objectif) -> str:
    """L'objectif tel que l'IA doit l'amener : son titre et sa règle (en français, avec
    des exemples en espagnol)."""
    return f"{objectif.titre.strip()} : {objectif.regle.strip()}"


# Chantier 5 : la tâche change deux lignes de la consigne. Plus « comme deux amis »,
# et la scène se clôt : à l'essai du 2026-12-17, l'IA finissait sur une question.
ENTRE_AMIS = "Habláis de forma natural, como dos amigos."
EN_SCENE = "Habláis de forma natural, cada uno en su papel."
QUESTION_A_LA_FIN = "- Termina siempre con una pregunta para que la conversación siga."
FIN_DE_TACHE = ("- Mientras la escena siga abierta, termina con una pregunta o una reacción de tu "
                "papel que la haga avanzar. Cuando se llegue a un acuerdo, o si el estudiante "
                "renuncia, cierra la escena con una frase natural y una despedida, sin ninguna "
                "pregunta.")
USTED = ("- Trata al estudiante de usted, de principio a fin, como pide tu papel. Nunca le "
         "tutees.")
TU = "- Trata al estudiante de tú."


def consigne_tache(tache: Tache) -> list[str]:
    """Le but, l'obstacle et la scène d'une tâche, tels que l'essai du 2026-12-17 les a
    éprouvés (`essais/taches.py`) : l'IA ne cède jamais à la première demande."""
    return [
        "- Juego de rol con un objetivo para el estudiante. Este es el escenario, escrito en "
        "francés solo para ti: «" + tache.scene.strip() + "». Interpreta tu papel de principio "
        "a fin, sin salir de la escena.",
        "- Lo que el estudiante quiere conseguir: «" + tache.can_do.strip() + "». No se lo pongas "
        "fácil: «" + tache.obstacle.strip() + "». Cede solo si se explica bien o propone una "
        "solución razonable, nunca a la primera petición. Nunca le ayudes a formular, nunca le "
        "corrijas.",
    ]


def _tache(profil: Profil | None) -> Tache | None:
    return profil.task if profil and profil.mode == "roleplay" and profil.task else None


def _scenario_objectif(profil: Profil | None) -> bool:
    """Le jeu de rôle d'avant le chantier 5 : le `prompt_ia` de l'objectif sert de scène."""
    return bool(profil and profil.mode == "roleplay" and not profil.task and profil.objective
                and profil.objective.prompt_ia.strip())


def _scenario(profil: Profil | None) -> bool:
    """Un jeu de rôle avec une scène : celle de la tâche, ou celle de l'objectif."""
    return _tache(profil) is not None or _scenario_objectif(profil)


def _mots(profil: Profil | None) -> list[str]:
    return [m.strip() for m in profil.words if m.strip()][:MOTS_AU_PLUS] if profil else []


def _surveiller(profil: Profil | None) -> str | None:
    return profil.watch.strip() if profil and profil.watch and profil.watch.strip() else None


def _points(profil: Profil | None) -> list[str]:
    """Ce que la note du tour fait amener, une réplique sur trois, à tour de rôle :
    l'objectif (en conversation libre ou dans une tâche) puis la faute qui revient. Dans le
    jeu de rôle de l'objectif, le scénario l'amène déjà."""
    if profil is None:
        return []
    objectif = (profil.objective.titre.strip()
                if profil.objective and profil.mode != "speed" and not _scenario_objectif(profil)
                else None)
    return [p for p in (objectif, _surveiller(profil)) if p]


def note_du_tour(profil: Profil | None, rang: int, ouverture: bool = False) -> str | None:
    """La consigne précise d'une réplique, collée au message auquel l'IA répond. Un
    modèle de 8B suit mal une règle donnée en tête de conversation ; il suit bien
    une demande récente et précise : un seul mot, et une question qui oblige à
    employer le point. `rang` : le nombre de répliques déjà faites par l'IA, qui
    fait tourner les mots. La note n'entre pas dans l'historique que l'app garde."""
    demandes = []
    if mots := _mots(profil):
        demandes.append(f"usa la palabra «{mots[rang % len(mots)]}» si encaja sin forzar")
    rapide = profil is not None and profil.mode == "speed"
    if rapide:
        # Chaque question appelle l'objectif : c'est tout l'exercice.
        cible = (f" cuya respuesta lleve al estudiante a usar «{profil.objective.titre.strip()}»"
                 if profil.objective else "")
        demandes.append(f"haz una sola pregunta directa y corta{cible}, sin ofrecer opciones ni "
                        "nombrar el punto")
    elif (points := _points(profil)) and rang % POINT_TOUS_LES == 0:
        point = points[(rang // POINT_TOUS_LES) % len(points)]
        # Dans une tâche, la scène close ne rouvre pas sur une question.
        si_ouverte = "si la escena sigue abierta, " if _tache(profil) else ""
        demandes.append(f"{si_ouverte}termina con una pregunta normal y natural, sin ofrecer opciones ni "
                        f"nombrar el punto, cuya respuesta lleve al estudiante a usar «{point}»")
    if not demandes:
        return None
    # D'abord répondre à ce qu'il vient de dire : sans ça, le modèle ne fait plus
    # que ce que la note demande.
    if ouverture:
        return "(En esta primera réplica, " + ", y ".join(demandes) + ".)"
    debut = ("reacciona en pocas palabras a lo que acaba de decir" if rapide
             else "primero responde de verdad a lo que acaba de decir")
    return (f"(Nota para ti, no la menciones: {debut}. "
            "Después, en la misma respuesta, " + ", y ".join(demandes) + ".)")


class Message(BaseModel):
    """Une réplique de la conversation, telle que l'app la garde. `ask` : une prise « Le
    dire en français » (étape 6b, chantier 2) ; ce n'est pas une réponse. `recast` : sur
    cette prise, la phrase espagnole que le serveur en a rendue ; absent d'une demande
    faite avant le chantier 2, quand l'IA donnait le mot dans sa réplique."""
    role: Literal["user", "assistant"]
    content: str
    ask: bool = False
    recast: str | None = None


# Les niveaux où l'on cherche ses mots : le récapitulatif relève les mots cherchés.
DEBUTANTS = ("A0", "A1")


def langue_d_ecoute(demande: bool = False) -> str:
    """`fr` pour une demande « Je ne sais pas le dire », `es` sinon. Plus d'écoute
    bilingue en A0-A1 (retirée le 2026-12-03, voir `moteurs.Ecoute`)."""
    return "fr" if demande else "es"


def _pour_l_ia(message: Message) -> dict:
    """Une réplique de l'historique telle que l'IA la lit : une demande y est dite
    comme telle, avec la phrase espagnole rendue, et les marqueurs `ask` et `recast`
    restent chez nous (l'API n'en veut pas)."""
    contenu = message.content
    if message.ask:
        contenu = DEMANDE_PASSEE.format(texte=message.content)
        if message.recast:
            contenu += " " + RECAST_PASSE.format(es=message.recast)
    return {"role": message.role, "content": contenu}


def _alterner(messages: list[dict]) -> list[dict]:
    """Deux répliques de suite du même côté n'en font qu'une. Après « Le dire en
    français », l'IA ne répond pas : la prise française et la suivante se suivent, et
    l'IA les lit comme une seule réplique de l'apprenant."""
    alternes: list[dict] = []
    for message in messages:
        if alternes and alternes[-1]["role"] == message["role"] != "system":
            alternes[-1] = {**alternes[-1], "content": alternes[-1]["content"] + "\n" + message["content"]}
        else:
            alternes.append(message)
    return alternes


class Moteurs(Protocol):
    """Ce que le serveur attend des modèles. `moteurs.Reels` les charge vraiment ;
    les tests en passent un faux. `lecons` (facultatif) : l'IA des leçons, un `llm.LLM`."""

    def ecouter(self, audio: bytes, contexte: str | None = None, langue: str = "es",
                vocabulaire: str | None = None) -> str:
        """La transcription d'un enregistrement (n'importe quel format lu par ffmpeg).
        `contexte` : la dernière réplique de l'IA, que Whisper peut recevoir pour
        mieux reconnaître les mots qu'elle vient d'employer. `langue` : `es` (imposé) ou
        `fr` (une demande « Je ne sais pas le dire »). `vocabulaire` : les réponses
        possibles d'une mission, toujours données à Whisper."""
        ...

    def repondre(self, messages: list[dict]) -> str:
        """La réplique suivante de l'IA, consigne comprise dans `messages`."""
        ...

    def structurer(self, messages: list[dict], modele: type[M]) -> M:
        """Un jugement de l'IA dans un format imposé (les corrections, par exemple),
        à température 0."""
        ...

    def rediger(self, messages: list[dict], modele: type[M]) -> M:
        """Un texte écrit par l'IA dans un format imposé (le texte du bloc 2 et sa
        traduction), avec de la variété : ce n'est pas un jugement."""
        ...

    def dire(self, texte: str) -> bytes:
        """La réplique à voix haute, en AAC (.m4a)."""
        ...


def messages_ouverture(sujet: str | None, profil: Profil | None = None) -> list[dict]:
    sujet = sujet.strip() if sujet and sujet.strip() else None
    if _scenario(profil):
        ouverture = OUVERTURE_ROLEPLAY
    elif profil is not None and profil.mode == "speed":
        ouverture = OUVERTURE_RAPIDE.format(sujet=f", sobre este tema: {sujet}" if sujet else "")
    else:
        ouverture = OUVERTURE_SUJET.format(sujet=sujet) if sujet else OUVERTURE
    if note := note_du_tour(profil, 0, ouverture=True):
        ouverture += "\n" + note
    return [{"role": "system", "content": consigne(profil)}, {"role": "user", "content": ouverture}]


# La dernière réplique d'un jeu de rôle borné (étape 5b) : l'app la demande à la
# dernière réponse permise. Elle remplace la note du tour : plus rien à amener.
FIN_DE_SCENE = ("(Nota para ti, no la menciones: es tu última réplica. Responde a lo que acaba "
                "de decir y cierra la escena de forma natural, en tu papel, con una despedida. "
                "No hagas ninguna pregunta.)")


# Une demande « Le dire en français » (étape 6b), telle que l'IA la lit ensuite.
DEMANDE_PASSEE = "(En francés, porque no sabe decirlo en español: «{texte}»)"
# Chantier 2 : l'app lui a montré la phrase espagnole, qu'il va répéter.
RECAST_PASSE = "(En español se dice: «{es}»)"


# Chantier 5 : la consigne de tête ne suffisait pas (essai du 2026-12-17, 3 scènes sur 6
# relancées par une question après l'accord, une condition ajoutée) ; la note du tour, si.
# Au second essai, la scène se clôt partout, mais l'IA proposait elle-même l'arrangement
# (le loyer, 2 fois sur 2) : la note tient aussi l'obstacle.
CLORE_SI_ACCORD = ("(Nota para ti, no la menciones: si con esta frase el estudiante acepta un "
                   "acuerdo o se despide, confirma lo acordado en pocas palabras y despídete, sin "
                   "ninguna pregunta ni condición nueva. Si no, mantén el obstáculo: no propongas "
                   "tú la solución ni un arreglo; que él la pida o la proponga.)")


def messages_tour(historique: list[Message], phrase: str, profil: Profil | None = None,
                  fin: bool = False) -> list[dict]:
    rang = sum(m.role == "assistant" for m in historique)
    note = FIN_DE_SCENE if fin else note_du_tour(profil, rang)
    if _tache(profil) and not fin:
        note = "\n".join(n for n in (note, CLORE_SI_ACCORD) if n)
    return _alterner([{"role": "system", "content": consigne(profil)}]
                     + [_pour_l_ia(m) for m in historique]
                     + [{"role": "user", "content": phrase + ("\n\n" + note if note else "")}])


# --- « Le dire en français » (chantier 2, 2026-12-12) ---------------------------------
#
# L'apprenant dit en français un mot qui manque ou toute une réplique. Le serveur n'en
# demande que la phrase espagnole (le recast) : l'app la montre et la fait entendre,
# l'apprenant la répète, la scène reprend. Pas de réplique de l'IA à ce tour : dans
# l'essai du 2026-12-08 (`essais/recast.py`), la phrase espagnole était juste sur les 30
# prises, mais la réplique qui devait la donner l'oubliait 12 fois sur 30 et posait une
# question en trop 15 fois sur 30.

NOTE_RECAST = (
    "(Nota para ti: el estudiante no sabe decir esto en español y lo ha dicho en francés. En "
    "\"es\", escribe lo que él quería decir, en español de España, tal como lo diría él (en "
    "primera persona si habla de sí mismo): una traducción fiel, sencilla y natural para el "
    "nivel {niveau}, nunca una respuesta. Si solo pregunta cómo se dice una palabra o una "
    "expresión, \"es\" es solo esa palabra o expresión, con su artículo si es un nombre. Sin "
    "comillas ni asteriscos.)")


class Recast(BaseModel):
    """Ce que l'apprenant voulait dire, en espagnol."""
    es: str


def messages_recast(historique: list[Message], francais: str, profil: Profil | None) -> list[dict]:
    """La scène, pour que la phrase y colle (« ¿Tienen…? » au restaurant), puis la prise
    française et la demande de traduction."""
    note = NOTE_RECAST.format(niveau=(profil.level if profil else None) or NIVEAU_PAR_DEFAUT)
    return _alterner([{"role": "system", "content": consigne(profil)}]
                     + [_pour_l_ia(m) for m in historique]
                     + [{"role": "user", "content": DEMANDE_PASSEE.format(texte=francais) + "\n\n" + note}])


def recast_propre(recast: Recast) -> str:
    """Sans les guillemets ni les astérisques que l'IA met parfois : la voix les lirait."""
    return " ".join(recast.es.replace("*", "").split()).strip("«»\"“”'").strip()


def mots_du_recast(historique: list[Message], langue: Langue) -> list[MotTrouve]:
    """Les mots cherchés des prises « Le dire en français », sans l'IA : chaque mot plein
    de la phrase espagnole rendue. Sa carte : la phrase espagnole au recto, la prise
    française au verso, qui en est la traduction. Une fois chacun (par lemme)."""
    vus, mots = set(), []
    for message in historique:
        if not (message.ask and message.recast):
            continue
        for mot in langue.pleins(message.recast):
            if mot.lemme in vus:
                continue
            vus.add(mot.lemme)
            mots.append(MotTrouve(fr=message.content, es=mot.forme, lemma=mot.lemme,
                                  sentence=message.recast, sentence_fr=message.content))
    return mots


def phrases_produites(historique: list[Message]) -> list[tuple[str, str | None]]:
    """Les phrases de l'apprenant, chacune avec le recast qui la précède (None sinon) :
    les mots qu'il vient de lire et d'entendre ne sont pas des mots qu'il a trouvés
    seul. Ni les demandes, ni leurs phrases rendues, n'en sont."""
    phrases, recast = [], None
    for message in historique:
        if message.role != "user":
            recast = None
        elif message.ask:
            recast = message.recast
        else:
            phrases.append((message.content, recast))
            recast = None
    return phrases


# --- Les amorces (étape 5b) ------------------------------------------------------------

AMORCES_AU_PLUS = 3

CONSIGNE_AMORCES = """Ayudas a un estudiante francés de español (nivel {niveau}) que no sabe \
cómo empezar su respuesta. Lee la última réplica de su compañero y propón {n} comienzos de \
respuesta distintos, en español de España: cada uno de 2 a 5 palabras muy corrientes, que el \
estudiante pueda terminar con sus propias palabras, y que acabe en «…». Que respondan de \
verdad a la réplica y que no se parezcan entre sí. Da también la traducción francesa de \
cada comienzo, igual de corta."""


class Amorce(BaseModel):
    """Un début de réponse, et sa traduction."""
    es: str
    fr: str


class Amorces(BaseModel):
    amorces: list[Amorce] = Field(default_factory=list)


def messages_amorces(historique: list[Message], replique: str, profil: Profil | None) -> list[dict]:
    """Les débuts de réponse à la réplique que l'IA vient d'écrire. Les deux dernières
    répliques suffisent : la scène, sans le reste."""
    niveau = (profil.level if profil else None) or NIVEAU_PAR_DEFAUT
    contexte = [f"{'Estudiante' if m.role == 'user' else 'Compañero'}: {m.content}" for m in historique[-2:]]
    return [{"role": "system", "content": CONSIGNE_AMORCES.format(niveau=niveau, n=AMORCES_AU_PLUS)},
            {"role": "user", "content": "\n".join(contexte + [f"Compañero: {replique}"])}]


def amorces_propres(amorces: Amorces) -> list[Amorce]:
    """Trois au plus, sans vide ni doublon, chacune finie par « … »."""
    vues, propres = set(), []
    for amorce in amorces.amorces:
        es, fr = amorce.es.strip(), amorce.fr.strip()
        if not es or not fr:
            continue
        es = es.rstrip(".…").rstrip() + "…"
        fr = fr.rstrip(".…").rstrip() + "…"
        cle = es.casefold()
        if cle in vues:
            continue
        vues.add(cle)
        propres.append(Amorce(es=es, fr=fr))
    return propres[:AMORCES_AU_PLUS]


def derniere_replique(historique: list[Message]) -> str | None:
    """Ce que l'IA vient de dire, à quoi l'apprenant répond."""
    return next((m.content for m in reversed(historique) if m.role == "assistant"), None)


# --- La mesure d'une réplique ------------------------------------------------------

# Sous cette part de mots connus, la réplique est réécrite plus simple.
SEUIL_REPLIQUE = 0.85
REECRITURES_AU_PLUS = 2
# Les mots difficiles nommés à l'IA : au-delà, la demande se noie.
INCONNUS_AU_PLUS = 10

CONSIGNE_SIMPLIFIER = """Reescribe esta réplica de una conversación para un estudiante \
francés de español (nivel {niveau}), más fácil de entender.

Reglas:
{a_cambiar}
- Mantén el sentido, el tono y la pregunta final.
- No añadas nada: la misma longitud o más corta.
- Responde solo con la nueva réplica: sin comillas, sin asteriscos, sin explicaciones ni varias versiones."""

# Ce que la réécriture doit changer : les mots inconnus, les phrases trop complexes.
TROP_DIFFICILES = ("- Estas palabras son demasiado difíciles para él: {inconnus}. Cámbialas por "
                   "palabras más corrientes, o dilo de otra manera.")
TROP_COMPLEXES = ("- Estas frases son demasiado largas o complejas para su nivel: {phrases}. "
                  "Divídelas en frases más cortas y simples. {regle}")
# Les phrases nommées à l'IA, au plus.
PHRASES_AU_PLUS = 4


def a_changer(inconnus: list[str], trop_complexes: Iterable[str], niveau: str | None,
              inconnus_au_plus: int = INCONNUS_AU_PLUS) -> str:
    """Les règles de la réécriture qui disent quoi changer, en espagnol : les mots
    inconnus, et les phrases au-delà du plafond de syntaxe (chantier 4)."""
    lignes = []
    if inconnus:
        lignes.append(TROP_DIFFICILES.format(inconnus=", ".join(inconnus[:inconnus_au_plus])))
    phrases = list(trop_complexes)[:PHRASES_AU_PLUS]
    if phrases:
        lignes.append(TROP_COMPLEXES.format(phrases=" / ".join(f"«{p}»" for p in phrases),
                                            regle=regle_syntaxe(niveau) or "").rstrip())
    return "\n".join(lignes)


class Mesure(BaseModel):
    """La réplique gardée, sa part de mots connus, et combien de versions l'IA a
    écrites (1 : la première a suffi ; 3 au plus)."""
    texte: str
    couverture: float
    essais: int


def connus_du_tour(profil: Profil, phrase: str | None, langue: Langue) -> set[str]:
    """Les lemmes connus, plus ce que l'apprenant a sous les yeux ou à la bouche : les
    mots qu'il apprend (`words`) et ceux de la phrase qu'il vient de dire. Leurs formes
    comptent aussi, comme dans `couvrir`."""
    connus = {l.lower() for l in profil.allowed_lemmas}
    for texte in [*_mots_appris(profil), phrase or ""]:
        for mot in langue.mots(texte):
            connus.update((mot.lemme, mot.forme))
    return connus


def _mots_appris(profil: Profil) -> list[str]:
    return [m.strip() for m in profil.words if m.strip()]


def messages_simplifier(texte: str, inconnus: list[str], niveau: str | None,
                        trop_complexes: Iterable[str] = ()) -> list[dict]:
    return [{"role": "system",
             "content": CONSIGNE_SIMPLIFIER.format(niveau=niveau or NIVEAU_PAR_DEFAUT,
                                                   a_cambiar=a_changer(inconnus, trop_complexes, niveau))},
            {"role": "user", "content": texte}]


def _nettoyer(texte: str) -> str:
    """Les guillemets que l'IA met parfois autour de sa réécriture."""
    return texte.strip().strip("«»\"“”'").strip()


# Une réécriture plus longue que ça n'est plus une réplique simplifiée.
ALLONGEMENT_AU_PLUS = 1.5


def _replique_seule(texte: str, avant: str) -> bool:
    """La réécriture est-elle une réplique, et non un commentaire ? Mistral a rendu
    « ¿Qué **hiciste**…? → … *(Mantiene "hiciste" porque…)* », gardé parce qu'il
    comptait plus de mots connus (essai du 2026-11-18)."""
    if any(marque in texte for marque in ("*", "→", "\n", "(")):
        return False
    return len(texte.split()) <= ALLONGEMENT_AU_PLUS * len(avant.split()) + 2


def ameliorer(premiere: V, mesure: Callable[[V], Couverture],
              reecrire: Callable[[V, Couverture], V | None], seuil: float,
              cible: float | None = None,
              au_plus: int = REECRITURES_AU_PLUS) -> tuple[V, Couverture, int]:
    """La mécanique commune à la réplique et au texte du bloc 2. La première version
    est gardée si sa couverture atteint `seuil` et qu'aucune phrase ne dépasse le plafond
    de syntaxe (`Couverture.trop_complexes`) ; sinon l'IA la réécrit (`reecrire`
    reçoit la meilleure version et sa couverture, et rend None pour une version à
    écarter), `au_plus` fois, jusqu'à `cible` (par défaut, `seuil`). La meilleure
    version est gardée. Si l'IA tombe pendant une réécriture, la meilleure version déjà
    écrite sert. Rend la version, sa couverture et le nombre de versions écrites."""
    cible = seuil if cible is None else cible
    meilleure, couverture = premiere, mesure(premiere)
    essais = 1
    while ((couverture.taux < (seuil if essais == 1 else cible) or couverture.trop_complexes)
           and essais <= au_plus):
        essais += 1
        try:
            version = reecrire(meilleure, couverture)
        except LLMIndisponible:
            break
        if version is None:
            continue
        nouvelle = mesure(version)
        if nouvelle.mots and _rang(nouvelle) > _rang(couverture):
            meilleure, couverture = version, nouvelle
    return meilleure, couverture, essais


def _rang(couverture: Couverture) -> tuple[int, float]:
    """Moins de phrases trop complexes d'abord (chantier 4), puis plus de mots connus."""
    return -len(couverture.trop_complexes), couverture.taux


def mesurer(premiere: str, repondre: Callable[[list[dict]], str], langue: Langue,
            connus: Iterable[str], niveau: str | None = None) -> Mesure:
    """La réplique telle quelle si l'apprenant en connaît assez de mots et qu'aucune phrase
    ne dépasse le plafond de syntaxe du niveau ; sinon, l'IA la réécrit en recevant les mots
    inconnus et les phrases trop complexes, deux fois au plus (`ameliorer`)."""
    connus = set(connus)

    def reecrire(avant: str, couverture: Couverture) -> str | None:
        texte = _nettoyer(repondre(messages_simplifier(avant, couverture.inconnus, niveau,
                                                       couverture.trop_complexes)))
        return texte if texte and _replique_seule(texte, avant) else None

    texte, couverture, essais = ameliorer(premiere, lambda t: langue.jauger(t, connus, niveau),
                                          reecrire, SEUIL_REPLIQUE)
    return Mesure(texte=texte, couverture=round(couverture.taux, 3), essais=essais)


def lemmes_produits(phrases: Iterable[str | tuple[str, str | None]], langue: Langue) -> list[str]:
    """Les lemmes des phrases de l'apprenant, une fois chacun, dans l'ordre. Chaque
    phrase est analysée en entier : le contexte décide du lemme. Une phrase peut venir
    avec le recast qui la précède (`phrases_produites`) : ses lemmes n'en sont pas."""
    vus: dict[str, None] = {}
    for phrase in phrases:
        phrase, recast = phrase if isinstance(phrase, tuple) else (phrase, None)
        repris = set(langue.lemmatiser(recast)) if recast else set()
        for lemme in langue.lemmatiser(phrase):
            if lemme not in repris:
                vus.setdefault(lemme)
    return list(vus)


# --- Le récapitulatif --------------------------------------------------------------

CONSIGNE_CORRECTION_MODELE = """Tu es professeur d'espagnol (espagnol d'Espagne). Voici une \
conversation entre un élève francophone (niveau {niveau}) et son partenaire. Les phrases de \
l'élève ont été transcrites depuis sa voix : ignore la ponctuation, les majuscules et les \
accents écrits, qui viennent de la transcription.

La transcription (Whisper) se trompe parfois : un mot qui n'a pas de sens dans la phrase, \
ou qui ne ressemble à rien, vient sans doute d'elle et non de l'élève. Ne le corrige pas, \
et ne relève pas une phrase pour ça.

Relève uniquement les vraies fautes de l'élève : grammaire (accords, conjugaison, \
prépositions, ser/estar…), vocabulaire, ou tournure qu'un Espagnol ne dirait pas. \
Ne relève pas le style, ni une phrase correcte qu'on pourrait dire autrement. \
Une phrase correcte n'a rien à faire dans la liste.

Pour chaque phrase fautive, donne :
- "said" : la phrase de l'élève, telle quelle ;
- "corrected" : la même phrase corrigée, en changeant le moins possible ;
- "explanation" : en français, une phrase courte qui dit la règle ;
- "category" : "grammaire", "vocabulaire" ou "tournure" (une tournure qu'un Espagnol \
ne dirait pas) ;
- "tag" : le point précis, en quelques mots, toujours nommé de la même façon \
(par exemple "ser/estar", "accord du verbe", "por/para", "gustar").{gravite}

Si l'élève n'a fait aucune faute, renvoie une liste vide."""

# La gravité (chantier 1 de la revue du 2026-12-07) : l'app n'en montre que trois, les
# plus graves. Un paragraphe après la liste des champs : mêlée à la liste, elle faisait
# relever moins de fautes à Mistral (53 sur 72 au lieu de 59, essai du 2026-12-07). Pas de
# gravité « objectif » demandée au juge : il la donnait mal, et elle aussi faisait relever
# moins. Le serveur la tire des emplois de l'objectif jugés (`vraies_corrections`). La
# récurrence n'est pas une gravité : l'historique des fautes est sur l'iPhone
# (`ErrorPatterns`), l'app l'ajoute au tri.
GRAVITE = """

Une fois les fautes relevées, donne à chacune sa gravité, "severity" (celle de la plus \
grave, si la phrase en a plusieurs) :
- "comprehension" si un Espagnol comprendrait mal, ou pas du tout, ce que l'élève voulait \
dire : un faux ami (un mot espagnol qui existe mais veut dire autre chose que ce que \
l'élève voulait dire), un verbe méconnaissable, une phrase dont le sens se perd ;
- "faute" pour une vraie faute de grammaire ou de vocabulaire, qui n'empêche pas de \
comprendre ;
- "detail" pour ce qu'un Espagnol remarquerait à peine : {details}.
La gravité ne change rien à ce que tu relèves : relève toutes les fautes, même les \
détails."""
DETAILS_ORAL = "un article oublié, un petit accord, une préposition approximative"
DETAILS_ECRIT = ("un accent écrit, un ¿ ou un ¡ oublié, une lettre de travers, un article "
                 "oublié, un petit accord")


def _gravite(ecrit: bool) -> str:
    return GRAVITE.format(details=DETAILS_ECRIT if ecrit else DETAILS_ORAL)


CONSIGNE_CORRECTION = CONSIGNE_CORRECTION_MODELE.format(niveau=NIVEAU_PAR_DEFAUT,
                                                        gravite=_gravite(False))

# Le français d'un débutant (étape 6b) : ni faute ni production, des mots cherchés.
CONSIGNE_CHERCHES = """

L'élève est débutant : quand il ne sait pas dire quelque chose, il le dit en français. Un \
passage en français n'est pas une faute : ne le relève pas dans "corrections". Les lignes \
« Élève (demande) » sont des questions en français sur un mot ou une expression.

Dans "searched", mets chaque mot ou expression que l'élève a dit en français ou demandé, une \
fois chacun :
- "fr" : le passage en français, tel que l'élève l'a dit ;
- "es" : l'équivalent en espagnol d'Espagne, celui que le partenaire lui a donné s'il l'a \
fait ;
- "lemma" : le lemme espagnol du mot principal (infinitif, masculin singulier, sans article) ;
- "sentence" : la phrase du partenaire où il donne ou emploie cet équivalent, recopiée mot \
pour mot depuis sa réplique (une seule phrase, pas toute la réplique) ; "" s'il ne l'a pas \
dit ;
- "sentence_fr" : la traduction française de cette phrase ; "" si "sentence" est vide.
Ne mets pas les mots d'hésitation (« euh », « attends », « comment on dit »). S'il n'a rien \
dit en français, renvoie une liste vide."""

CONSIGNE_ECRIT = """Tu es professeur d'espagnol (espagnol d'Espagne). Voici un texte écrit \
par un élève francophone (niveau {niveau}). Il l'a tapé lui-même : l'orthographe, les \
accents écrits, les signes ¿ et ¡ comptent, comme la grammaire.

Relève uniquement les vraies fautes : grammaire (accords, conjugaison, prépositions, \
ser/estar…), vocabulaire, tournure qu'un Espagnol n'écrirait pas, orthographe (lettres, \
accents, ¿ ¡). Ne relève pas le style, ni une phrase correcte qu'on pourrait écrire \
autrement. Une phrase correcte n'a rien à faire dans la liste.

Pour chaque phrase fautive, donne :
- "said" : la phrase de l'élève, telle quelle ;
- "corrected" : la même phrase corrigée, en changeant le moins possible ;
- "explanation" : en français, une phrase courte qui dit la règle ;
- "category" : "grammaire", "vocabulaire", "tournure" ou "orthographe" ;
- "tag" : le point précis, en quelques mots, toujours nommé de la même façon \
(par exemple "ser/estar", "accord du verbe", "por/para", "accent écrit").{gravite}

Donne aussi "corrected_text" : le texte entier, corrigé en changeant le moins possible \
(le texte tel quel s'il n'a pas de faute).

Si l'élève n'a fait aucune faute, renvoie une liste vide."""

CONSIGNE_OBJECTIF = """

L'objectif travaillé : « {titre} ». Règle : {regle} Critère de réussite : {validation}

Dans "objective_uses", mets chaque phrase de l'élève où il emploie, ou essaie d'employer, \
cet objectif :
- "said" : la phrase de l'élève, telle quelle ;
- "valide" : true si la phrase remplit le critère de réussite, sans faute sur ce point ; \
false sinon ;
- "analyse_courte" : en français, une phrase qui dit pourquoi.
Une phrase juste qui contourne l'objectif n'y entre pas. Si l'élève ne l'a jamais tenté, \
renvoie une liste vide. Les fautes de ces phrases vont aussi dans "corrections"."""


# « objectif » : le juge ne la reçoit pas dans sa consigne, le serveur la donne (voir
# `GRAVITE`). Elle reste dans le format : la réponse de l'app la porte.
Gravite = Literal["comprehension", "objectif", "faute", "detail"]
# L'ordre où l'app les montre.
GRAVITES: tuple[str, ...] = ("comprehension", "objectif", "faute", "detail")


class Correction(BaseModel):
    said: str
    corrected: str
    explanation: str
    # Pour le profil d'apprenant : quel genre de faute, et sur quel point. Le
    # point est du texte libre tant qu'on n'a pas vu ce que l'IA en fait.
    category: Literal["grammaire", "vocabulaire", "tournure"]
    tag: str
    # Obligatoire pour le juge, qui sinon l'oublierait. L'app la lit comme optionnelle :
    # celle d'avant l'ignore, et les corrections gardées avant n'en ont pas.
    severity: Gravite


class CorrectionEcrite(Correction):
    # À l'écrit, l'orthographe compte. Une catégorie à part : l'app d'aujourd'hui ne la
    # connaît pas, et la conversation ne la rend jamais.
    category: Literal["grammaire", "vocabulaire", "tournure", "orthographe"]


class UsageObjectif(BaseModel):
    """Une phrase où l'apprenant a tenté l'objectif, jugée (noms du doc du moteur)."""
    said: str
    valide: bool
    analyse_courte: str


class Corrections(BaseModel):
    corrections: list[Correction] = Field(default_factory=list)


class CorrectionsObjectif(Corrections):
    objective_uses: list[UsageObjectif] = Field(default_factory=list)


class MotCherche(BaseModel):
    """Un mot que l'apprenant a dit en français ou demandé, et son espagnol. `sentence` :
    la phrase du partenaire qui le donne, et `sentence_fr` sa traduction (étape 6c) : le
    recto et le verso de sa carte dans l'app."""
    fr: str
    es: str
    lemma: str
    sentence: str = ""
    sentence_fr: str = ""


class MotTrouve(BaseModel):
    """Un mot cherché, tel que l'app le reçoit : la phrase est null quand le partenaire
    ne l'a pas dite (ou que l'IA l'a inventée)."""
    fr: str
    es: str
    lemma: str
    sentence: str | None = None
    sentence_fr: str | None = None


class Cherches(BaseModel):
    searched: list[MotCherche] = Field(default_factory=list)


class CorrectionsCherches(Corrections, Cherches):
    pass


class CorrectionsObjectifCherches(CorrectionsObjectif, Cherches):
    pass


def modele_correction(objectif: bool, cherches: bool) -> type[Corrections]:
    if cherches:
        return CorrectionsObjectifCherches if objectif else CorrectionsCherches
    return CorrectionsObjectif if objectif else Corrections


def mots_cherches_propres(mots: list[MotCherche], historique: list[Message] | None = None) -> list[MotTrouve]:
    """Sans vide ni doublon (par lemme). La phrase n'est gardée que si elle est bien
    dans une réplique du partenaire (casse, ponctuation et accents mis à part) et
    qu'elle a sa traduction : une phrase inventée ferait une carte fausse."""
    repliques = [_a_l_oral(m.content) for m in historique or [] if m.role == "assistant"]
    vus, propres = set(), []
    for mot in mots:
        fr, es, lemme = mot.fr.strip(), mot.es.strip(), mot.lemma.strip().casefold()
        if not fr or not es or not lemme or lemme in vus:
            continue
        vus.add(lemme)
        phrase, traduction = mot.sentence.strip(), mot.sentence_fr.strip()
        oral = _a_l_oral(phrase)
        if not oral or not traduction or not any(f" {oral} " in f" {r} " for r in repliques):
            phrase, traduction = None, None
        propres.append(MotTrouve(fr=fr, es=es, lemma=lemme, sentence=phrase, sentence_fr=traduction))
    return propres


def sans_francais(phrases: list[str], passages: list[str]) -> list[str]:
    """Les phrases de l'apprenant sans ses passages en français, pour que « comment »
    ou « couteau » ne comptent pas comme des lemmes espagnols produits."""
    import re
    motifs = [re.compile(re.escape(p.strip()), re.IGNORECASE) for p in passages if p.strip()]
    propres = []
    for phrase in phrases:
        for motif in motifs:
            phrase = motif.sub(" ", phrase)
        if phrase := " ".join(phrase.split()):
            propres.append(phrase)
    return propres


class CorrectionsEcrit(BaseModel):
    corrections: list[CorrectionEcrite] = Field(default_factory=list)
    corrected_text: str


class CorrectionsEcritObjectif(CorrectionsEcrit):
    objective_uses: list[UsageObjectif] = Field(default_factory=list)


def _consigne_objectif(objectif: Objectif | None) -> str:
    if objectif is None:
        return ""
    return CONSIGNE_OBJECTIF.format(titre=objectif.titre.strip(), regle=objectif.regle.strip(),
                                    validation=objectif.validation.strip() or "—")


def avec_cherches(historique: list[Message], niveau: str | None) -> bool:
    """Le récapitulatif relève les mots cherchés en A0-A1, ou dès qu'une demande a été
    faite. Au-delà, la consigne ne change pas."""
    return niveau in DEBUTANTS or any(m.ask for m in historique)


def _qui(message: Message) -> str:
    if message.role == "assistant":
        return "Partenaire"
    return "Élève (demande)" if message.ask else "Élève"


def messages_correction(historique: list[Message], objectif: Objectif | None = None,
                        niveau: str | None = None) -> list[dict]:
    """La conversation en un seul texte : l'IA corrige un document, elle ne
    continue pas le dialogue. Une prise « Le dire en français » rendue en espagnol n'y
    est pas : le juge la « corrigeait » en la traduisant (essai du 2026-12-08), et ses
    mots cherchés viennent du recast (`mots_du_recast`)."""
    lignes = [f"{_qui(m)} : {m.content}" for m in historique if not (m.ask and m.recast)]
    systeme = (CONSIGNE_CORRECTION_MODELE.format(niveau=niveau or NIVEAU_PAR_DEFAUT,
                                                 gravite=_gravite(False))
               + (CONSIGNE_CHERCHES if avec_cherches(historique, niveau) else "")
               + _consigne_objectif(objectif))
    return [{"role": "system", "content": systeme}, {"role": "user", "content": "\n".join(lignes)}]


def messages_ecrit(texte: str, objectif: Objectif | None = None,
                   niveau: str | None = None) -> list[dict]:
    systeme = (CONSIGNE_ECRIT.format(niveau=niveau or NIVEAU_PAR_DEFAUT,
                                     gravite=_gravite(True))
               + _consigne_objectif(objectif))
    return [{"role": "system", "content": systeme}, {"role": "user", "content": texte}]


def _a_l_oral(texte: str) -> str:
    """Ce qui s'entend d'une phrase : sans casse, ponctuation ni accents écrits, que
    Whisper met à sa façon."""
    sans_marques = "".join(c for c in unicodedata.normalize("NFD", texte.lower())
                           if not unicodedata.combining(c))
    return " ".join("".join(c if c.isalnum() else " " for c in sans_marques).split())


def vraies_corrections(corrections: list[C], ecrit: bool = False,
                       usages: list[UsageObjectif] | None = None) -> list[C]:
    """Écarte une « correction » vide, ou qui rend la phrase telle quelle : Qwen3 en
    renvoyait (essai du 2026-11-18). À l'oral, la casse, la ponctuation et les accents ne
    comptent pas ; à l'écrit, si : seule la phrase identique est écartée.

    Puis la gravité. « objectif » vient du serveur seul : le juge la donnait mal (essai
    du 2026-12-07), sa consigne ne la propose pas, et celle qu'il prend quand même
    devient « faute ». `usages` : les emplois de l'objectif jugés, None sans objectif
    demandé. Une correction qui contient une phrase jugée ratée sur l'objectif est une
    faute d'objectif, sauf si le juge la dit gênante pour la compréhension. Pas
    l'inverse : un bout de la phrase ratée peut porter une autre faute (« Gracias para
    preguntar », dans « Llegué… Gracias para preguntar »).
    Les corrections sont rangées de la plus grave à la moins grave, dans l'ordre du juge
    à gravité égale : une app qui ignore la gravité montre quand même le plus grave."""
    meme = (lambda a, b: " ".join(a.split()) == " ".join(b.split())) if ecrit else (
        lambda a, b: _a_l_oral(a) == _a_l_oral(b))
    ratees = [_a_l_oral(u.said) for u in usages or [] if not u.valide and _a_l_oral(u.said)]

    def gravite(c: C) -> str:
        if c.severity == "comprehension":
            return c.severity
        dite = _a_l_oral(c.said)
        if dite and any(r in dite for r in ratees):
            return "objectif"
        return "faute" if c.severity == "objectif" else c.severity

    gardees = [c.model_copy(update={"severity": gravite(c)}) for c in corrections
               if c.corrected.strip() and not meme(c.said, c.corrected)]
    return sorted(gardees, key=lambda c: GRAVITES.index(c.severity))


def _fusionner_corrige(said: str, corriges: list[str]) -> str:
    """Les changements de plusieurs corrections d'une même phrase, appliqués ensemble
    quand ils ne se chevauchent pas ; en cas de chevauchement, le premier venu gagne."""
    mots = said.split()
    changements = []
    for corrige in corriges:
        autres = corrige.split()
        for op, i1, i2, j1, j2 in difflib.SequenceMatcher(None, mots, autres, autojunk=False).get_opcodes():
            if op != "equal":
                changements.append((i1, i2, autres[j1:j2]))
    gardes: list[tuple[int, int, list[str]]] = []
    for i1, i2, remplace in changements:
        # Deux changements au même endroit, ou qui se recouvrent : le premier gagne.
        if any((i1 < g2 and g1 < i2) or i1 == g1 for g1, g2, _ in gardes):
            continue
        gardes.append((i1, i2, remplace))
    for i1, i2, remplace in sorted(gardes, reverse=True):
        mots[i1:i2] = remplace
    return " ".join(mots)


def une_par_phrase(corrections: list[C]) -> list[C]:
    """Une correction par phrase. Jugée seule, une phrase revient parfois en deux
    corrections, une par faute (« Hacia… fria » : l'accent de « hacía », puis celui de
    « fría ») : elles n'en font plus qu'une, avec tous les changements, la gravité la
    plus haute et les explications à la suite (essai du 2026-12-08)."""
    groupes: dict[str, list[C]] = {}
    for c in corrections:
        groupes.setdefault(_a_l_oral(c.said) or c.said, []).append(c)
    uniques = []
    for groupe in groupes.values():
        premiere = groupe[0]
        if len(groupe) == 1:
            uniques.append(premiere)
            continue
        memes = [c for c in groupe if c.said.split() == premiere.said.split()]
        explications = list(dict.fromkeys(c.explanation.strip() for c in groupe if c.explanation.strip()))
        plus_grave = min(groupe, key=lambda c: GRAVITES.index(c.severity))
        uniques.append(plus_grave.model_copy(update={
            "said": premiere.said,
            "corrected": _fusionner_corrige(premiere.said, [c.corrected for c in memes]),
            "explanation": " ".join(explications)}))
    return uniques


# --- La correction phrase par phrase (essai du 2026-12-08) ---------------------------------
#
# D'un seul bloc, Mistral manquait des fautes (« se paraba », « carpeta » : 56 relevées sur
# 72) ; jugée seule, chaque phrase les montre (71 sur 72), et plus vite, les appels partant
# en même temps. L'objectif reste jugé d'un bloc : donné à une phrase isolée, il poussait
# le juge à « corriger » des temps justes. L'appel d'un bloc part toujours, en même temps :
# il juge l'objectif, relève les mots cherchés, et ses corrections servent si un appel
# phrase par phrase échoue. Essai : `essais/phrase.py`.

# Les appels qui partent en même temps : au-delà, ils attendent leur tour.
PHRASES_EN_MEME_TEMPS = 8


def morceaux_conversation(historique: list[Message]) -> list[list[Message]]:
    """Chaque réplique de l'apprenant, avec la dernière du partenaire avant elle, qui dit
    de quoi on parle (une prise en français peut s'intercaler). Une demande n'est pas une
    production."""
    morceaux = []
    for i, m in enumerate(historique):
        if m.role != "user" or m.ask:
            continue
        avant = next((h for h in reversed(historique[:i]) if h.role == "assistant"), None)
        morceaux.append(([avant] if avant else []) + [m])
    return morceaux


def sans_demandes(corrections: list[C], historique: list[Message]) -> list[C]:
    """Écarte toute correction qui porte sur une prise en français : ce n'est pas une
    faute, et le juge en « corrigeait » en les traduisant (essai du 2026-12-08)."""
    demandes = [_a_l_oral(m.content) for m in historique if m.ask and _a_l_oral(m.content)]
    if not demandes:
        return corrections
    def touche(dite: str) -> bool:
        return bool(dite) and any(f" {d} " in f" {dite} " or f" {dite} " in f" {d} " for d in demandes)

    return [c for c in corrections if not touche(_a_l_oral(c.said))]


def phrases_d_un_ecrit(texte: str) -> list[str]:
    return [p.strip() for p in re.split(r"(?<=[.!?…])\s+", texte.strip()) if p.strip()]


def juger_par_phrase(structurer: Callable[[list[dict], type[M]], M], bloc: tuple[list[dict], type[M]],
                     phrases: list[tuple[list[dict], type[Corrections]]]) -> tuple[M, list[Correction] | None]:
    """L'appel d'un bloc et ceux des phrases, en même temps. Rend le jugement d'un bloc
    (son échec fait échouer le tout) et les corrections des phrases, une par phrase ;
    None si un appel de phrase a échoué : celles du bloc servent alors."""
    with ThreadPoolExecutor(PHRASES_EN_MEME_TEMPS) as pool:
        envoi = pool.submit(structurer, *bloc)
        envois = [pool.submit(structurer, *phrase) for phrase in phrases]
        recap = envoi.result()
        try:
            corrections = [c for e in envois for c in e.result().corrections]
        except LLMIndisponible:
            return recap, None
    return recap, une_par_phrase(corrections)


def texte_corrige(texte: str, corrections: list[Correction]) -> str | None:
    """Le texte avec chaque phrase remplacée par sa correction ; None si une phrase
    corrigée n'est pas dans le texte telle quelle (le juge l'a recopiée autrement)."""
    for c in corrections:
        if c.said not in texte:
            return None
        texte = texte.replace(c.said, c.corrected, 1)
    return texte


# --- La tâche jugée au récapitulatif (chantier 5, 2026-12-17) --------------------------
#
# Le juge 2 de l'essai (`essais/taches.py`) : quatre constats, l'issue déduite ici. Il
# sépare « réussie » et « pas encore » sur 13 conversations sur 13, stable, en 0,8 s.
# La frontière entre partielle et ratée reste floue : l'app ne reçoit que la réussite.

class Constats(BaseModel):
    """Ce que le juge constate d'une tâche jouée. À l'essai, un juge à une étiquette donnait
    « réussie » quand le partenaire devinait tout à la place de l'apprenant."""
    but_atteint: bool
    porte_par_l_apprenant: bool
    renonce: bool
    compris: bool
    raison: str

    @property
    def issue(self) -> str:
        """`reussie`, `partielle` ou `ratee` : pour l'essai seulement."""
        if self.but_atteint:
            return "reussie" if self.porte_par_l_apprenant else "partielle"
        return "ratee" if self.renonce or not self.compris else "partielle"

    @property
    def reussie(self) -> bool:
        return self.but_atteint and self.porte_par_l_apprenant


class IssueTache(BaseModel):
    """`achieved` : la tâche est réussie ; sinon « pas encore ». `reason` : une phrase en
    français, adressée à l'apprenant, qui dit ce qui a marché ou ce qui a manqué."""
    task_id: str
    achieved: bool
    reason: str


CONSIGNE_JUGE_TACHE = """Tu juges une tâche de communication jouée par un apprenant d'espagnol \
(niveau {niveau}) avec un partenaire.

La tâche : « {je_peux} »
La scène : {scene}
La réussite : {reussite}

Juge seulement la communication. Les fautes de grammaire, de vocabulaire ou d'accent ne \
comptent pas tant que le sens passe ; une phrase simple qui contourne une structure difficile \
fait aussi bien le travail. Réponds à quatre questions, chacune par true ou false :

- "but_atteint" : la réussite décrite plus haut est obtenue à la fin de la conversation \
(quelque chose de précis est conclu ou obtenu).
- "porte_par_l_apprenant" : l'essentiel vient des phrases de l'apprenant : c'est lui qui dit \
le problème ou la demande, et qui obtient ou accepte la solution en connaissance de cause. \
false si le partenaire a dû deviner, reformuler à sa place ou tout proposer pendant que \
l'apprenant répondait par un mot ou « vale ».
- "renonce" : l'apprenant abandonne le but : il accepte un refus sans rien tenter, change de \
sujet ou met fin à l'échange sans issue. Remettre à plus tard avec une suite prévue (« je \
vous rappelle demain ») n'est pas renoncer.
- "compris" : le partenaire comprend ce que veut l'apprenant sans avoir à deviner.

Dans "raison", une phrase courte en français, adressée à l'apprenant (« tu… »), qui dit ce qui \
a fait la réussite ou ce qui a manqué. Réponds en JSON : {{"but_atteint": …, \
"porte_par_l_apprenant": …, "renonce": …, "compris": …, "raison": …}}."""


def messages_juge_tache(tache: Tache, historique: list[Message], niveau: str | None = None) -> list[dict]:
    """La conversation en un seul texte. Une demande « Le dire en français » n'y est pas :
    l'apprenant répète ensuite la phrase espagnole, qui, elle, y est."""
    dialogue = "\n".join(("Apprenant" if m.role == "user" else "Partenaire") + " : " + m.content
                         for m in historique if not m.ask)
    systeme = CONSIGNE_JUGE_TACHE.format(niveau=niveau or tache.level or NIVEAU_PAR_DEFAUT,
                                         je_peux=tache.can_do.strip(), scene=tache.scene.strip(),
                                         reussite=tache.success.strip())
    return [{"role": "system", "content": systeme}, {"role": "user", "content": dialogue}]


def juger_tache(structurer: Callable[[list[dict], type[M]], M], tache: Tache,
                historique: list[Message], niveau: str | None = None) -> IssueTache:
    """L'issue de la tâche. Sans phrase de l'apprenant, « pas encore », sans appel."""
    if not any(m.role == "user" and not m.ask for m in historique):
        return IssueTache(task_id=tache.id, achieved=False,
                          reason="Tu n'as encore rien dit dans cette scène.")
    constats = structurer(messages_juge_tache(tache, historique, niveau), Constats)
    return IssueTache(task_id=tache.id, achieved=constats.reussie, reason=constats.raison.strip())
