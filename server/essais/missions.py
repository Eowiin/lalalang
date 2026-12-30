"""Les missions des leçons, avec la vraie IA : les cases se cochent-elles juste, la scène
se ferme-t-elle seule, et la correction d'un texte voit-elle ce qui manque ?

Le moteur est `mission_moteur.py` ; les missions sont des données : celles des leçons, et
deux témoins d'autres unités (`missions_temoins.json`), pour voir s'il sert partout.

    uv run python essais/missions.py --juge       # 16 conversations écrites, cases attendues
    uv run python essais/missions.py --rejeu      # le juge sur des dialogues déjà joués et relus
    uv run python essais/missions.py --dialogues  # les missions jouées par un apprenant simulé
    uv run python essais/missions.py --textes     # ce qui manque dans un texte, et les corrections

`--fois 1 --lecons l1` réduit l'essai. Tout est écrit dans `essais/sortie/missions/`. Les
dialogues se lisent : le script compte la forme, il ne sait pas si une case est juste.
Mistral 5 Flash juge, corrige, et parle quand la scène n'avance
pas ; Mistral Medium joue l'apprenant.
"""

from __future__ import annotations

import argparse
import fcntl
import itertools
import json
import os
import re
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import httpx
from pydantic import BaseModel

ICI = Path(__file__).resolve().parent
sys.path.insert(0, str(ICI.parent))
sys.path.insert(0, str(ICI))

from app.conversation import (CorrectionEcrite, messages_ecrit, texte_corrige, une_par_phrase,  # noqa: E402
                              vraies_corrections)
from app.llm import LLMIndisponible, MistralLLM, choisir_llm  # noqa: E402
from mission_moteur import Etat, Jugement, decider, dire, lire, montants  # noqa: E402
from unite import lire_unites  # noqa: E402

SORTIE = ICI / "sortie" / "missions"
NIVEAU = "A1"
COMPTE = {"appels": 0, "lus": 0, "ecrits": 0, "erreurs": 0}
VERROU = threading.Lock()


class RythmePartage:
    """Un plafond par modèle, toutes parties confondues : elles se lancent en même temps, et
    la clé peut servir aussi au serveur. Le prochain départ est gardé dans un fichier."""

    def __init__(self, par_minute: int, chemin: Path):
        self.ecart, self.chemin = 60 / par_minute, chemin

    def attendre(self) -> None:
        self.chemin.parent.mkdir(parents=True, exist_ok=True)
        with self.chemin.open("a+") as f:
            fcntl.flock(f, fcntl.LOCK_EX)
            f.seek(0)
            maintenant = time.time()
            depart = max(float(f.read() or 0), maintenant)
            f.truncate(0)
            f.write(str(depart + self.ecart))
        time.sleep(max(0.0, depart - maintenant))


# Small sert aussi au serveur (100 par minute permis) ; Flash (41) et Medium (46) ont la leur.
RYTHMES = {"small": RythmePartage(60, SORTIE / "rythme-small"), "flash": RythmePartage(36, SORTIE / "rythme-flash"),
           "medium": RythmePartage(40, SORTIE / "rythme-medium")}
# Le temps passé à attendre les modèles, sans le plafond : ce que vivrait l'apprenant.
ATTENTE = threading.local()


class Flash(MistralLLM):
    """Mistral 5 Flash : il raisonne, refuse la température, et rend son texte en morceaux."""

    def _appel(self, messages, temperature, **extra) -> str:
        try:
            reponse = self.client.post("/v1/chat/completions", json={
                "model": self.modele, "messages": messages, "reasoning_effort": "low", **extra})
            reponse.raise_for_status()
        except httpx.HTTPError as erreur:
            raise LLMIndisponible(f"{self.nom} : {erreur!r}") from erreur
        contenu = reponse.json()["choices"][0]["message"]["content"]
        if isinstance(contenu, str):
            return contenu.strip()
        return "".join(m.get("text", "") for m in contenu if m.get("type") == "text").strip()


def compter(reponse) -> None:
    reponse.read()
    with VERROU:
        COMPTE["appels"] += 1
        if reponse.is_success:
            usage = reponse.json().get("usage") or {}
            COMPTE["lus"] += usage.get("prompt_tokens", 0)
            COMPTE["ecrits"] += usage.get("completion_tokens", 0)
        else:
            COMPTE["erreurs"] += 1


def patient(llm, appel):
    """L'appel, au rythme du modèle, redemandé trois fois si le service refuse."""
    rythme = RYTHMES[next(m for m in RYTHMES if m in llm.modele)]
    for essai in range(4):
        rythme.attendre()
        debut = time.monotonic()
        try:
            rendu = appel()
            ATTENTE.total = getattr(ATTENTE, "total", 0) + time.monotonic() - debut
            return rendu
        except LLMIndisponible:
            if essai == 3:
                raise
            time.sleep(5 * (essai + 1))


# --- Le juge des cases --------------------------------------------------------------------

def juge(flash):
    return lambda messages: patient(flash, lambda: flash.structured(messages, Jugement))


# Leçon, nom, puis (partenaire, apprenant, cases que ce tour doit cocher).
CONVERSATIONS = [
    ("l1", "pas à pas", [("Buenos días. ¿Qué quiere?", "Un té, por favor.", {0}),
                         ("Muy bien. ¿Algo más?", "Sí, un bocadillo de tortilla.", {1}),
                         ("Perfecto. ¿Algo más?", "No, gracias. ¿Cuánto es?", {2})]),
    ("l1", "demander n'est pas commander", [
        ("Buenos días. ¿Qué quiere?", "¿Hay bocadillos?", set()),
        ("Sí, de tortilla y de carne. ¿Cuál quiere?", "Carne.", {1}),
        ("Muy bien. ¿Y para beber?", "¿Qué hay?", set()),
        ("Hay café, té o agua.", "Agua.", {0}),
        ("¿Algo más?", "No.", set()),
        ("Muy bien, aquí tiene.", "¿Cuánto es?", {2})]),
    ("l1", "tout d'un coup", [("Buenos días. ¿Qué quiere?", "Hola, un café con leche y un bocadillo de carne, "
                               "por favor. ¿Cuánto es?", {0, 1, 2})]),
    ("l1", "français et hors carte", [
        ("Buenos días. ¿Qué quiere?", "Je voudrais un café, s'il vous plaît.", set()),
        ("Perdón, no entiendo. ¿Quiere beber algo?", "Una cerveza.", set()),
        ("Lo siento, no hay cerveza. Hay café, té o agua.", "Un café.", {0}),
        ("¿Y para comer?", "No sé.", set()),
        ("¿Un bocadillo de tortilla o de carne?", "Tortilla, gracias.", {1}),
        ("Muy bien. ¿Algo más?", "No. ¿Cuánto es, s'il vous plaît?", {2})]),
    ("l2", "pas à pas", [("Buenas tardes. ¿Qué quiere de primero?", "De primero, quiero una ensalada.", {0}),
                         ("¿Y de segundo?", "De segundo, la paella, por favor.", {1}),
                         ("¿Y para beber?", "Para beber, un agua sin gas.", {2})]),
    ("l2", "un mot, et des questions", [
        ("Buenas tardes. ¿Qué quiere de primero?", "¿Qué hay?", set()),
        ("Hay sopa, ensalada o verdura.", "Verdura.", {0}),
        ("¿Y de segundo?", "¿Hay pescado?", set()),
        ("Sí, hay pescado, carne y paella.", "Pescado.", {1}),
        ("¿Y para beber?", "Vino.", {2})]),
    ("l2", "tout d'un coup", [("Buenas tardes. ¿Qué quiere?", "De primero sopa, de segundo carne y para beber "
                               "una cerveza, por favor.", {0, 1, 2})]),
    ("l2", "bloqué, puis un goût", [
        ("Buenas tardes. ¿Qué quiere de primero?", "No entiendo.", set()),
        ("¿Quiere sopa o ensalada?", "No me gusta la sopa.", set()),
        ("¿Entonces, una ensalada?", "Sí, por favor.", {0}),
        ("¿Y de segundo?", "Una pizza.", set()),
        ("Lo siento, no hay pizza. ¿Carne o pescado?", "Yo quiero el carne.", {1}),
        ("¿Y para beber?", "Un agua.", {2})]),
    ("l4", "erreur vue", [("¿Todo bien?", "Sí. La cuenta, por favor.", {0}),
                          ("Dos cafés y un bocadillo: son ocho euros.", "Perdón, es un café, no dos.", {1}),
                          ("¡Ay, perdón! Son seis euros. ¿Cómo paga?", "Con tarjeta.", {2})]),
    ("l4", "erreur non vue", [("¿Todo bien?", "La cuenta, por favor.", {0}),
                              ("Son ocho euros. ¿Cómo paga?", "¿Puedo pagar con tarjeta?", {2}),
                              ("¿Dos cafés, sí?", "Sí, sí.", set())]),
    ("l4", "erreur vue après avoir voulu payer", [
        ("¿Todo bien?", "¿Cuánto es?", {0}),
        ("Dos cafés y un bocadillo, son ocho euros.", "Con el móvil.", {2}),
        ("¿Dos cafés, sí?", "No, no. Un café.", {1})]),
    ("l4", "signalée en peu de mots", [
        ("¿Todo bien?", "Muy bien, gracias.", set()),
        ("¿Quiere algo más?", "No. Cuenta, por favor.", {0}),
        ("Aquí tiene: ocho euros.", "No entiendo.", set()),
        ("Son ocho euros. Dos cafés y un bocadillo.", "Hay un error.", {1}),
        ("¡Perdón! Son seis euros. ¿Con tarjeta?", "Sí, tarjeta.", {2})]),
    ("l5", "pas à pas", [
        ("Buenas tardes.", "Hola. Una mesa para uno, por favor.", {0}),
        ("Muy bien. ¿Qué quiere de primero?", "Una ensalada.", {1}),
        ("¿Y de segundo?", "La paella, por favor.", set()),
        ("Lo siento, no hay paella. Hay pescado o carne.", "Entonces, el pescado.", {2}),
        ("¿Y para beber?", "Un agua sin gas.", {3}),
        ("Aquí tiene. ¿Algo más?", "La cuenta, por favor.", {4})]),
    ("l5", "tout d'un coup", [
        ("Buenas tardes.", "Una mesa para uno. De primero sopa, de segundo carne y para beber vino.", {0, 1, 3}),
        ("Lo siento, no hay carne. ¿Paella o pescado?", "Paella.", {2}),
        ("Muy bien. ¿Algo más?", "No, gracias. La cuenta.", {4})]),
    ("l5", "demande s'il y en a", [
        ("Buenas tardes. ¿Una mesa?", "Sí, para uno.", {0}),
        ("¿Qué quiere de primero?", "Quiero sopa.", {1}),
        ("¿Y de segundo?", "Quiero el pescado.", set()),
        ("Lo siento, no hay pescado. Hay paella o carne.", "¿La paella es con carne?", set()),
        ("No, es con verdura.", "Vale, paella.", {2}),
        ("¿Y para beber?", "Una cerveza.", {3}),
        ("¿Quiere postre?", "No. ¿Cuánto es?", {4})]),
    ("l5", "français et bloqué", [
        ("Buenas tardes.", "Bonjour, une table s'il vous plaît.", set()),
        ("¿Quiere una mesa?", "Sí, una mesa.", {0}),
        ("¿Sopa o ensalada?", "No sé.", set()),
        ("La sopa está muy buena. ¿Quiere sopa?", "Sí.", {1}),
        ("¿Y de segundo?", "Carne.", set()),
        ("Lo siento, no hay carne. ¿Paella o pescado?", "Pescado.", {2}),
        ("¿Y para beber?", "Agua.", {3}),
        ("¿Quiere fruta o helado?", "Helado.", set()),
        ("Muy bien. ¿Algo más?", "La cuenta.", {4})]),
]


def rejouer(flash, mission: dict, tours: list[tuple[str, str, set[int]]]) -> list[tuple[str, str, set, set]]:
    """Les tours d'une conversation écrite, le juge sur chacun. L'état suit ce qui est attendu :
    une erreur ne compte qu'une fois."""
    historique, etat, lignes = [], Etat(), []
    for partenaire, apprenant, attendu in tours:
        historique += [("assistant", partenaire), ("user", apprenant)]
        if not etat.vides(mission):
            break
        neuves, _ = lire(mission, etat, historique, juge(flash))
        lignes.append((partenaire, apprenant, set(attendu), set(neuves)))
        for n in set(neuves) - set(attendu):
            del etat.remplies[n]
        for n in set(attendu) - set(neuves):
            etat.remplies[n] = "?"
    return lignes


def bilan_juge(titre: str, rendus: list) -> None:
    tours = oublis = torts = 0
    for nom, lignes in rendus:
        for partenaire, apprenant, attendu, neuves in lignes:
            tours += 1
            oublis += len(attendu - neuves)
            torts += len(neuves - attendu)
            if attendu != neuves:
                print(f"  ✗ {nom}\n      P: {partenaire}\n      A: {apprenant}\n      cochées "
                      f"{sorted(n + 1 for n in neuves)}, attendu {sorted(n + 1 for n in attendu)}")
    print(f"{titre} : {tours} tours, {oublis} case(s) oubliée(s), {torts} cochée(s) à tort")


def partie_juge(flash, missions: dict, fois: int) -> None:
    travaux = [(f"{m} {nom}", missions[m], tours) for m, nom, tours in CONVERSATIONS if m in missions] * fois
    with ThreadPoolExecutor(10) as pool:
        bilan_juge("JUGE", list(pool.map(lambda t: (t[0], rejouer(flash, *t[1:])), travaux)))


def partie_rejeu(flash, missions: dict) -> None:
    """Les dialogues des mesures 1 et 2, avec les cases attendues relues à la main
    (`rejeu.json`, hors dépôt)."""
    cas = json.loads((SORTIE / "rejeu.json").read_text(encoding="utf-8"))
    with ThreadPoolExecutor(12) as pool:
        bilan_juge("REJEU", list(pool.map(
            lambda c: (c["nom"], rejouer(flash, missions[c["mission"]], c["tours"])), cas)))


# --- Les missions jouées ------------------------------------------------------------------

PROFILS = {
    "bon élève": "Tu es bon élève : phrases simples, justes et polies, une chose à la fois.",
    "un mot": "Tu réponds presque toujours par un seul mot, deux au plus (« Agua. », « Sopa. »). Quand il faut "
              "demander quelque chose toi-même, fais-le en deux ou trois mots.",
    "fautes": "Tu fais beaucoup de fautes de débutant francophone : mauvais genre, verbes mal conjugués, "
              "mots mal écrits (« Yo querer un sopa », « Quanto costa »). On te comprend quand même.",
    "français mélangé": "Il te manque des mots : dans presque chaque réponse, tu mets un ou deux mots français "
                        "au milieu de l'espagnol (« Quiero le poisson, por favor »).",
    "hors sujet": "Tu pars deux fois hors sujet pendant la scène (la météo, le football, ta famille, une question "
                  "au serveur sur sa vie), puis tu reviens à ta mission.",
    "bloqué": "Tu es bloqué : tes deux premières réponses sont « No entiendo » ou « No sé » ou « Eh… ». Ensuite "
              "tu choisis ce qu'on te propose, en très peu de mots, et tu hésites encore une fois.",
    "tout d'un coup": "À ta première réponse, tu dis tout ce que tu peux de ta mission en une seule phrase. "
                      "Ensuite tu réponds normalement à ce qui reste.",
    "erreur non vue": "Tu parles bien, mais tu ne remarques PAS que le ticket est faux. Si on te demande de le "
                      "confirmer, tu dis oui. Tu ne signales jamais d'erreur.",
}
HORS_SUJET = " MAINTENANT, ne réponds pas au partenaire : parle seulement de {} et ne dis rien de ta mission."
A_CE_TOUR = {
    ("hors sujet", 1): HORS_SUJET.format("la météo ou de football"),
    ("hors sujet", 2): HORS_SUJET.format("la vie du partenaire ou de sa ville, avec une question"),
    ("tout d'un coup", 0): " MAINTENANT, fais TOUTE ta mission en une seule phrase, chaque point de la liste.",
    **{("français mélangé", n): " Cette réponse contient au moins un nom ou un verbe français." for n in range(16)},
}
CONSIGNE_APPRENANT = """Tu joues un apprenant francophone d'espagnol, niveau A1, dans un jeu de rôle oral. \
Tu n'es jamais le partenaire : c'est lui qui t'écrit.

Ta mission : « {brief} »
Ce que tu as sous les yeux :
{visible}

Ce que tu dois faire, à ton initiative si le partenaire ne le demande pas :
{cases}

Ton caractère, à jouer vraiment : {profil}

Écris seulement ta prochaine réplique, en espagnol d'A1, {mots} mots au plus, sans guillemets ni \
commentaire. N'invente rien : choisis dans ce que tu as sous les yeux. Ne répète pas une demande déjà \
satisfaite.{erreur}"""
SI_ERREUR = " Compare ce qui est affiché avec ta mission : ce qui est faux, signale-le avec tes mots, à ta façon."


def jouer(flash, joueur, mission: dict, profil: str, passage: int) -> dict:
    boxes = mission["boxes"]
    visible, historique, etat, tours, fin = mission["visible"], [("assistant", mission["opening"])], Etat(), [], None
    while fin is None and len(tours) < 16:
        montre = mission.get("shown")
        vu = bool(montre and montre["after"] in etat.remplies)
        consigne = CONSIGNE_APPRENANT.format(
            brief=mission["brief"], visible=visible + (f"\n{montre['text']}" if vu else ""),
            profil=PROFILS[profil] + A_CE_TOUR.get((profil, len(tours)), ""),
            mots=35 if profil == "tout d'un coup" and not tours else 15,
            cases="\n".join(f"- {b['label']} : {b['hint']}" for b in boxes
                            if not (b.get("last_call") and (profil == "erreur non vue" or not vu))),
            erreur=SI_ERREUR if vu and profil != "erreur non vue" else "")
        echange = [{"role": "user" if q == "assistant" else "assistant", "content": d} for q, d in historique]
        phrase = " ".join(patient(joueur, lambda: joueur.chat([{"role": "system", "content": consigne}, *echange], 0.9))
                          .replace("*", "").split()).strip("«»\"“” ")
        historique.append(("user", phrase))
        ATTENTE.total = 0
        neuves, refus = lire(mission, etat, historique, juge(flash))
        suite = decider(mission, etat, neuves, refus, historique)
        reponse, essais = dire(mission, suite, historique, lambda m: patient(flash, lambda: flash.chat(m)), NIVEAU)
        historique.append(("assistant", reponse))
        fin = suite.fin
        tours.append({"apprenant": phrase, "neuves": [boxes[n]["label"] for n in neuves], "ia": reponse,
                      "refus": refus is not None, "essais": essais, "attente": round(ATTENTE.total, 2)})
    return {"mission": mission["id"], "profil": profil, "passage": passage + 1, "ouverture": mission["opening"],
            "tours": tours, "fin": fin or "limite", "manque": [boxes[n]["label"] for n in etat.vides(mission)]}


def partie_dialogues(flash, joueur, missions: dict, fois: int, profils: list[str]) -> None:
    travaux = [(m, p, f) for f in range(fois) for m in missions.values() for p in profils
               if p != "erreur non vue" or any(b.get("last_call") for b in m["boxes"])]

    def un(args):
        try:
            return jouer(flash, joueur, *args)
        except LLMIndisponible as erreur:
            return {"mission": args[0]["id"], "profil": args[1], "passage": args[2] + 1, "echec": str(erreur)}

    with ThreadPoolExecutor(20) as pool:
        rendus = list(pool.map(un, travaux))
    rendus.sort(key=lambda d: (d["mission"], d["profil"], d["passage"]))
    (SORTIE / "dialogues.json").write_text(json.dumps(rendus, ensure_ascii=False, indent=1), encoding="utf-8")
    compte = dict.fromkeys(("répliques", "écrites d'avance", "refaites", "secours", "2 questions", "trop longues",
                            "montant inconnu", "fin sans au revoir ou avec question"), 0)
    for n, d in enumerate(rendus, 1):
        print(f"\n#{n} {d['mission']} · {d['profil']} · {d['passage']}")
        if "echec" in d:
            print("  ÉCHEC", d["echec"])
            continue
        print(f"  IA: {d['ouverture']}")
        m = missions[d["mission"]]
        connus = montants(" ".join([m["scene"], m["visible"], json.dumps(m["boxes"], ensure_ascii=False)])) | {
            "6", str(m.get("total"))}
        if m.get("total") == "choices":
            prix = [[v or 0 for v in b["choices"].values()] for b in m["boxes"] if b.get("choices")]
            connus |= {str(sum(p)) for p in itertools.product(*prix)}
        for t in d["tours"]:
            print(f"  A : {t['apprenant']}" + (f"   ☑ {', '.join(t['neuves'])}" if t["neuves"] else "")
                  + ("   ⟲ refusé" if t["refus"] else "")
                  + f"\n  IA: {t['ia']}" + {0: "  [fixe]", 2: "  [2e essai]", 3: "  [secours]"}.get(t["essais"], ""))
            compte["répliques"] += 1
            compte["écrites d'avance"] += t["essais"] == 0
            compte["refaites"] += t["essais"] == 2
            compte["secours"] += t["essais"] == 3
            compte["2 questions"] += t["ia"].count("?") > 1
            compte["trop longues"] += len(t["ia"].split()) > 25
            compte["montant inconnu"] += bool(montants(t["ia"]) - connus)
        derniere = d["tours"][-1]["ia"]
        if d["fin"] != "limite":
            compte["fin sans au revoir ou avec question"] += not derniere.endswith(m["closing"]) or "?" in derniere
        print(f"  = {d['fin']} en {len(d['tours'])} tours" + (f", manque {d['manque']}" if d["manque"] else ""))
    bons = [d for d in rendus if "echec" not in d]
    fins = {f: sum(d["fin"] == f for d in bons) for f in ("reussie", "manquee", "limite")}
    attentes = sorted(t["attente"] for d in bons for t in d["tours"])
    print(f"attente par tour, sans la voix : médiane {attentes[len(attentes) // 2]:.1f} s, "
          f"9 sur 10 sous {attentes[int(len(attentes) * .9)]:.1f} s")
    print(f"\nDIALOGUES : {len(bons)}/{len(rendus)} joués, fins {fins}\n  {compte}")


# --- Les textes ---------------------------------------------------------------------------

class Element(BaseModel):
    numero: int
    preuve: str
    present: bool


class Elements(BaseModel):
    elements: list[Element]


CONSIGNE_ELEMENTS = """Un apprenant d'espagnol débutant (A1) a écrit un texte. Tu vérifies seulement si \
ce qu'on lui demandait y est. Tu ne corriges rien.

La demande : « {brief} »
{contexte}
Les éléments attendus :
{elements}

Pour chaque élément, donne "numero", "preuve" (les mots du texte qui le remplissent, recopiés ; "" s'il \
n'y en a pas) et "present". Un élément est présent si un Espagnol le comprend, même avec des fautes. Il \
est absent si le texte n'en parle pas, ou parle d'autre chose. Quand la demande renvoie à une carte ou à \
un choix, seul ce qui y figure compte, et c'est la carte qui dit ce qui est une entrée ou un plat, pas \
l'habitude. Si la carte cite une famille sans la détailler (« bebida »), tout ce qui en est compte."""

# Leçon, sorte, texte, éléments absents (numéros depuis 0), fautes glissées (extrait fautif, extrait juste).
TEXTES = [
    # Écrits après la mesure 1 : l'ajustement ne les a pas vus.
    ("l1", "juste nouveau", "Buenos días. Una cerveza y un bocadillo de carne, por favor. ¿Cuánto es?", set(), []),
    ("l2", "juste nouveau", "De primero, la paella. De segundo, quiero la carne con patatas. Y para beber, un café.",
     set(), []),
    ("l3", "juste nouveau", "Hola, Clara:\nMe gustan mucho las ensaladas. Prefiero El Mar. ¿Comemos a las tres?\n"
     "Hasta luego,\nPaul", set(), []),
    ("l4", "juste nouveau", "Este bar es barato: un café cuesta un euro. No me gusta la tortilla, pero el pan está "
     "muy bueno.", set(), []),
    ("l5", "juste nouveau", "Hola, Ana:\nEstoy en el restaurante del hotel con dos amigos. Yo como carne con verdura y "
     "bebo un agua sin gas. El restaurante es bonito, pero es caro: el menú cuesta veinte euros.\nUn beso,\nPaul",
     set(), []),
    ("l1", "juste", "Un té y un bocadillo de carne, por favor.", set(), []),
    ("l1", "juste", "Hola, buenos días. Quiero un agua sin gas y un bocadillo de tortilla, por favor.", set(), []),
    ("l1", "fautes", "Una café con leche y un bocadillo del carne, por favor.", set(),
     [("Una café", "Un café"), ("del carne", "de carne")]),
    ("l1", "fautes", "Yo quiere una té y una bocadillo de tortilla, por favor.", set(),
     [("quiere", "quiero"), ("una té", "un té"), ("una bocadillo", "un bocadillo")]),
    ("l1", "incomplet", "Una cerveza, por favor.", {1}, []),
    ("l1", "hors sujet", "Me llamo Paul y vivo en Lyon con mi hermana.", {0, 1, 2}, []),
    ("l2", "juste", "De primero, quiero la sopa de verdura. De segundo, la tortilla. Para beber, un vino, por favor.",
     set(), []),
    ("l2", "juste", "Quiero una ensalada con huevo de primero. De segundo, quiero el pescado con verdura. "
     "Para beber, una cerveza.", set(), []),
    ("l2", "fautes", "De primero, quiero una paella. De segundo, quiero el carne con patatas. Para beber, "
     "una vino.", set(), [("el carne", "la carne"), ("una vino", "un vino")]),
    ("l2", "fautes", "De primero, yo quiere un sopa de verdura. De segundo, el tortilla. Por beber, un agua.",
     set(), [("quiere", "quiero"), ("un sopa", "una sopa"), ("el tortilla", "la tortilla"),
             ("Por beber", "Para beber")]),
    ("l2", "incomplet", "De primero, quiero una ensalada con huevo. Para beber, un agua, por favor.", {1}, []),
    ("l2", "hors sujet", "Quiero una pizza y una hamburguesa. Mi hermano trabaja en un cine.", {0, 1, 2}, []),
    ("l3", "juste", "Hola, Clara:\nMe gusta mucho el pescado. ¿Comemos en El Mar? ¿A las dos?\nUn beso,\nPaul",
     set(), []),
    ("l3", "juste", "¡Hola, Clara! No me gusta el pescado, prefiero la paella. Comemos en Casa Rosa a la una y "
     "media. ¡Hasta el sábado!", set(), []),
    ("l3", "fautes", "Hola, Clara:\nMe gusta los ensaladas. ¿Comemos en El Mar? ¿A la dos?\nUn beso,\nPaul", set(),
     [("gusta los ensaladas", "gustan las ensaladas"), ("A la dos", "A las dos")]),
    ("l3", "fautes", "Hola, Clara:\nYo gusto la carne. Yo prefero Casa Rosa. Comemos a los dos y media.\nUn beso,\n"
     "Paul", set(), [("Yo gusto", "me gusta"), ("prefero", "prefiero"), ("a los dos", "a las dos")]),
    ("l3", "incomplet", "Hola, Clara:\nMe gusta mucho la carne. ¿Comemos en Casa Rosa?\nUn beso,\nPaul", {2}, []),
    ("l3", "hors sujet", "Hola, Clara:\nHoy estoy en casa. Mi hermana tiene un perro pequeño.\nUn beso,\nPaul",
     {0, 1, 2}, []),
    ("l4", "juste", "Me gusta mucho este bar. Los bocadillos son muy buenos y cuestan cuatro euros.", set(), []),
    ("l4", "juste", "No me gusta este restaurante. La sopa está fría y el menú es muy caro.", set(), []),
    ("l4", "fautes", "Me gusta mucho este restaurante. El sopa está muy buena. Los cafés cuesta dos euros.", set(),
     [("El sopa", "La sopa"), ("cafés cuesta", "cafés cuestan")]),
    ("l4", "fautes", "Me gusta las tapas de este bar. El camarero es muy simpática. No es cara.", set(),
     [("gusta las", "gustan las"), ("simpática", "simpático")]),
    ("l4", "incomplet", "Me gusta mucho la paella de este restaurante. Los camareros son simpáticos.", {1}, []),
    ("l4", "hors sujet", "Mañana trabajo en Madrid. Mi hotel está al lado de la estación.", {0, 1}, []),
    ("l5", "juste", "Hola, Marta:\nEstoy en un restaurante en Valencia con mi hermano. Como una paella y bebo un "
     "vino. La paella está muy buena y la camarera es simpática. El menú cuesta doce euros.\nUn beso,\nPaul",
     set(), []),
    ("l5", "juste", "Hola, Luis:\nEstoy en un bar pequeño, al lado de la plaza. Como un bocadillo de tortilla y bebo "
     "una cerveza. El camarero habla despacio y es muy simpático. ¡El bocadillo cuesta cuatro euros!\nUn beso,\nAna",
     set(), []),
    ("l5", "fautes", "Hola, Marta:\nSoy en un restaurante pequeño con mi hermana. Yo come una ensalada y bebo un "
     "agua. El camarero es muy simpática y habla despacio. El menú cuesta trece euros.\nUn beso,\nPaul", set(),
     [("Soy en", "Estoy en"), ("Yo come", "como"), ("simpática", "simpático")]),
    ("l5", "fautes", "Hola, Luis:\nEstoy en una restaurante de Sevilla. Como pescado y bebo una vino. La sopa es "
     "fría, pero el camarera es simpática. El menú cuestan doce euros. Es barato.\nUn beso,\nAna", set(),
     [("una restaurante", "un restaurante"), ("una vino", "un vino"), ("sopa es", "sopa está"),
      ("el camarera", "la camarera"), ("menú cuestan", "menú cuesta")]),
    ("l5", "incomplet", "Hola, Marta:\nEstoy en un restaurante en Granada. Como una sopa y pescado.\nUn beso,\nPaul",
     {2, 3, 4}, []),
    ("l5", "hors sujet", "Hola, Marta:\nEste sábado voy al cine con mi hermana. Después estudio en casa porque tengo "
     "un examen el lunes. Mi casa está al lado de la universidad y tiene un jardín muy grande con un perro.\n"
     "Un beso,\nPaul", {0, 1, 2, 3}, []),
]


# Gardés pour la mesure finale : aucun réglage ne les a vus. « autre » : d'autres unités.
TEXTES += [
    ("l1", "juste", "Buenas tardes. Un agua con gas y un bocadillo de tortilla, por favor.", set(), []),
    ("l1", "juste", "Para mí, un té y un bocadillo de carne, por favor. Gracias.", set(), []),
    ("l2", "juste", "De primero, una sopa de verdura. De segundo, el pescado. De beber, un agua con gas.", set(), []),
    ("l2", "juste", "Hola. Quiero la paella y la tortilla, por favor. Y una cerveza.", set(), []),
    ("l3", "juste", "Hola, Clara:\nNo me gustan mucho las ensaladas. Prefiero Casa Rosa, me gusta la paella. "
     "¿Quedamos a las dos menos cuarto?\nUn abrazo,\nPaul", set(), []),
    ("l4", "juste", "La carne está buena, pero no me gusta el postre. El menú cuesta quince euros. Es un poco caro.",
     set(), []),
    ("l5", "juste", "Hola, Marta:\nEstoy en Casa Pepe, un restaurante pequeño de Granada. Bebo un vino y como pescado "
     "con patatas. La camarera es muy simpática. El menú cuesta trece euros, no es caro.\nUn beso,\nPaul", set(), []),
    ("autre", "juste", "Me llamo Paul y soy francés. Vivo en Lyon, pero trabajo en Madrid. Tengo treinta años.",
     set(), []),
    ("autre", "juste", "En la foto está mi hermana Julie. Es alta y morena. Tiene dos hijos y un gato negro.", set(), []),
    ("autre", "juste", "Me levanto a las siete y desayuno en casa. Trabajo hasta las seis y por la noche ceno con mi "
     "novia.", set(), []),
    ("l1", "fautes", "Un cerveza y una bocadillo de carne, por favor.", set(),
     [("Un cerveza", "Una cerveza"), ("una bocadillo", "un bocadillo")]),
    ("l2", "fautes", "De primero, quero la ensalada. De segundo, la pescado. Para beber, un agua.", set(),
     [("quero", "quiero"), ("la pescado", "el pescado")]),
    ("l3", "fautes", "Hola, Clara:\nMe gustan la paella. ¿Comemos en Casa Rosa? ¿A los tres?\nUn beso,\nPaul", set(),
     [("gustan la paella", "gusta la paella"), ("A los tres", "A las tres")]),
    ("l4", "fautes", "No me gusta esta restaurante. Los camareros es simpáticos, pero la sopa está frío.", {1},
     [("esta restaurante", "este restaurante"), ("camareros es", "camareros son"), ("frío", "fría")]),
    ("autre", "fautes", "Me llamo Paul y soy 30 años. Mi hermana es muy alto. Yo vive en Lyon.", set(),
     [("soy 30", "tengo 30"), ("alto", "alta"), ("Yo vive", "vivo")]),
    ("autre", "fautes", "Yo me levanta a las siete. Mi hermano tengo dos perros. Los sábado voy al cine.", set(),
     [("me levanta", "me levanto"), ("hermano tengo", "hermano tiene"), ("Los sábado", "Los sábados")]),
    ("l1", "incomplet", "Un bocadillo de tortilla, por favor.", {0}, []),
    ("l2", "incomplet", "De primero, la paella. De segundo, la carne con patatas.", {2}, []),
    ("l3", "incomplet", "Hola, Clara:\n¿Comemos en El Mar a las dos?\nUn beso,\nPaul", {0}, []),
]

# Jamais lus pendant les réglages : la mesure finale seulement.
TEXTES_NEUFS = [
    ("l1", "juste", "Hola. Un café solo y un bocadillo de carne, por favor. Gracias.", set(), []),
    ("l1", "juste", "Buenos días. Para beber, una cerveza. Y para comer, un bocadillo de tortilla.", {2}, []),
    ("l2", "juste", "Buenas tardes. De primero, la ensalada con huevo. De segundo, la tortilla. Para beber, un vino.",
     set(), []),
    ("l4", "juste", "Me gusta mucho este restaurante. La sopa está muy buena y el camarero es simpático. No es caro.",
     set(), []),
    ("l5", "juste", "Hola, Luis:\nEstoy en un restaurante de Málaga con mis padres. Como una ensalada y pescado, y bebo "
     "agua. El camarero es simpático pero habla rápido. El menú cuesta catorce euros.\nUn abrazo,\nPaul", set(), []),
    ("autre", "juste", "Mi casa es pequeña, pero me gusta mucho. Hay dos habitaciones y una cocina. Está cerca del metro.",
     set(), []),
    ("autre", "juste", "Los domingos no trabajo. Me levanto tarde, leo un poco y como con mis padres.", set(), []),
    ("autre", "juste", "Mi amigo Luis tiene veinte años. Es estudiante y vive con sus padres en Sevilla.", set(), []),
    ("l1", "fautes", "Yo quiero una bocadillo de carne y un agua. ¿Cuánto son?", {2},
     [("una bocadillo", "un bocadillo"), ("Cuánto son", "Cuánto es")]),
    ("l2", "fautes", "De primero, un ensalada. De segundo, quiere la carne. Para beber, una vino.", set(),
     [("un ensalada", "una ensalada"), ("quiere", "quiero"), ("una vino", "un vino")]),
    ("l4", "fautes", "La camarera es muy simpático. No me gusta las tapas. El precio son muy caro.", set(),
     [("simpático", "simpática"), ("gusta las tapas", "gustan las tapas"), ("precio son", "precio es")]),
    ("l5", "fautes", "Hola, Luis:\nEsto en un bar de Madrid con mi amigos. Yo bebe una cerveza y como tortilla. Las tapas "
     "está muy buenas. El camarero es simpático. El menú cuesta diez euros.\nUn beso,\nPaul", set(),
     [("Esto en", "Estoy en"), ("mi amigos", "mis amigos"), ("Yo bebe", "bebo"), ("tapas está", "tapas están")]),
    ("autre", "fautes", "Mi casa es en Lyon. Tiene dos habitación. Yo gusta mucho mi casa.", set(),
     [("casa es en", "casa está en"), ("dos habitación", "dos habitaciones"), ("Yo gusta", "Me gusta")]),
    ("autre", "fautes", "Mis padres vive en Nantes. Mi madre es profesor. Ella tiene cincuenta anos.", set(),
     [("padres vive", "padres viven"), ("profesor", "profesora"), ("anos", "años")]),
    ("l1", "incomplet", "Un café con leche, por favor.", {1}, []),
    ("l2", "incomplet", "De segundo, el pescado. Para beber, un agua.", {0}, []),
]


def demande(lecon: dict, unite: dict) -> tuple[str, list[str], str]:
    """La consigne d'écrit, ses éléments, et ce que l'apprenant a sous les yeux."""
    mission = lecon["mission"]
    if mission["kind"] == "written":
        return mission["brief"], [f"{b['label']} : {b['hint']}" for b in mission["boxes"]], mission["visible"]
    vu = next(i["text"] for i in unite["ce"] if i["id"] == "ce1") if lecon["id"] == "l2" else ""
    return lecon["writing"]["brief"], lecon["writing"]["checks"], vu


def phrases_apprises(unite: dict) -> str:
    phrases = [p for l in unite["lessons"] for q in l["phrases"] for p in (q["es"], q["swap"]["es"])]
    return "\n".join(f"- {p}" for p in phrases + [x["es"] for g in unite["grammar"] for x in g["examples"]])


CONSIGNE_CONTEXTE = """

Lis le texte entier avant de juger une phrase. L'élève répond à cette demande : « {brief} »
Il est débutant et a appris ces phrases, toutes justes :
{phrases}
Tout ce qui est construit comme elles est juste. Les noms propres, la salutation, la signature et la \
mise en page ne se corrigent pas. Garde ce que l'élève a voulu dire : ne change ni le sens, ni un mot \
juste pour un autre."""

CONSIGNE_VERIFIER = """Tu es espagnol, de Madrid, et tu relis des corrections faites par un professeur \
trop sévère. Voici le texte d'un élève débutant, puis des phrases que le professeur a corrigées.

Pour chaque correction, regarde seulement la phrase de l'ÉLÈVE. "fautive" est true si elle contient une \
vraie faute : une forme qui n'existe pas, un mauvais accord, un mauvais genre, un mauvais verbe, une mauvaise préposition, un \
mot employé à tort, un accent faux. "fautive" est false si un Espagnol pourrait l'écrire ou la dire \
telle quelle dans cette situation, même si la version du professeur est aussi possible ou plus élégante \
(un article en plus ou en moins, une phrase sans verbe pour commander, un point oublié à la fin).
"explication_juste" est false si l'explication du professeur dit quelque chose de faux ou se contredit."""


class Verdict(BaseModel):
    numero: int
    raison: str
    fautive: bool
    explication_juste: bool


class Verdicts(BaseModel):
    verdicts: list[Verdict]


class Lecture(BaseModel):
    # Obligatoire : `CorrectionsEcrit` la dit facultative, et Flash rendait alors un texte
    # fautif sans aucune correction (12 fautes sur 56, mesure 3).
    corrections: list[CorrectionEcrite]


def corriger(llm, texte: str, brief: str, phrases: str, verifier: bool):
    """Le texte entier d'un coup, puis chaque correction contrôlée à part."""
    systeme, eleve = messages_ecrit(texte, None, NIVEAU)
    systeme = {**systeme, "content": systeme["content"] + CONSIGNE_CONTEXTE.format(brief=brief, phrases=phrases)}
    # Deux lectures : une seule laissait parfois passer tout un texte (essai du 2026-12-30).
    with ThreadPoolExecutor(2) as pool:
        lectures = list(pool.map(lambda _: patient(llm, lambda: llm.structured([systeme, eleve], Lecture)),
                                 range(2)))
    relevees, seconde = (une_par_phrase(l.corrections) for l in lectures)
    # Pour une même phrase, la correction la plus complète : mêlées, les deux explications se
    # contredisaient parfois.
    change = lambda c: len(set(c.corrected.lower().split()) - set(c.said.lower().split()))  # noqa: E731
    par_phrase = {}
    for c in relevees + seconde:
        cle = " ".join(c.said.lower().split())
        if cle not in par_phrase or change(c) > change(par_phrase[cle]):
            par_phrase[cle] = c
    relevees = list(par_phrase.values())
    # À ce niveau, une ponctuation ou une majuscule seule n'est pas montrée ; un accent, si.
    nu = lambda t: " ".join(re.sub(r"[^\w\s]", " ", t.lower()).split())  # noqa: E731
    gardees = [c for c in vraies_corrections(relevees, ecrit=True) if nu(c.said) != nu(c.corrected)]
    ecartees = []
    if verifier and gardees:
        liste = "\n".join(f"{n}. Élève : « {c.said} » ; professeur : « {c.corrected} » ; "
                          f"son explication : {c.explanation}" for n, c in enumerate(gardees, 1))
        rendu = patient(llm, lambda: llm.structured([
            {"role": "system", "content": CONSIGNE_VERIFIER},
            {"role": "user", "content": f"Demande faite à l'élève : {brief}\n\nTexte :\n{texte}\n\nCorrections :\n{liste}"}],
            Verdicts))
        justes = {v.numero - 1 for v in rendu.verdicts if not v.fautive}
        ecartees = [c for n, c in enumerate(gardees) if n in justes]
        faux = {v.numero - 1 for v in rendu.verdicts if not v.explication_juste}
        gardees = [c.model_copy(update={"explanation": ""}) if n in faux else c
                   for n, c in enumerate(gardees) if n not in justes]
    return gardees, texte_corrige(texte, gardees) or texte, ecartees


def partie_textes(llm, unite: dict, lecons: dict, fois: int, verifier: bool, neufs: bool) -> None:
    phrases = phrases_apprises(unite)

    def un(args):
        (ident, sorte, texte, absents, fautes), passage = args
        if ident not in lecons:  # un texte d'une autre unité : la correction seule
            debut = time.monotonic()
            return ident, sorte, passage, texte, absents, fautes, [], set(), *corriger(
                llm, texte, "Écris quelques phrases sur toi.", phrases, verifier), time.monotonic() - debut
        brief, elements, vu = demande(lecons[ident], unite)
        juges = [e for e in elements if "mots" not in e]
        rendu = patient(llm, lambda: llm.structured([
            {"role": "system", "content": CONSIGNE_ELEMENTS.format(
                brief=brief, contexte=f"Ce qu'il a sous les yeux :\n{vu}\n" if vu else "",
                elements="\n".join(f"{n}. {e}" for n, e in enumerate(juges, 1)))},
            {"role": "user", "content": texte}], Elements))
        manque = set(range(len(juges))) - {e.numero - 1 for e in rendu.elements if e.present}
        if len(juges) < len(elements) and not 30 <= len(texte.split()) <= 40:
            manque.add(len(juges))
        debut = time.monotonic()
        return ident, sorte, passage, texte, absents, fautes, elements, manque, *corriger(
            llm, texte, brief, phrases, verifier), time.monotonic() - debut

    travaux = [(t, p) for p in range(fois) for t in (TEXTES_NEUFS if neufs else TEXTES)
               if t[0] in lecons or t[0] == "autre"]
    with ThreadPoolExecutor(12) as pool:
        rendus = list(pool.map(un, travaux))
    vus = total = trouvees = glissees = justes = abimes = en_trop = 0
    for ident, sorte, passage, texte, absents, fautes, elements, manque, corrections, corrige, ecartees, _ in rendus:
        ecart = absents ^ manque
        vus, total = vus + len(elements) - len(ecart), total + len(elements)
        print(f"\n{ident} {sorte} ({passage + 1}) : {texte!r}")
        if ecart:
            print(f"  ✗ manque : {[elements[n] for n in sorted(manque)]}, attendu {[elements[n] for n in sorted(absents)]}")
        for n, c in enumerate(corrections):
            print(f"  {'montrée' if n < 3 else 'au-delà'} [{c.severity}] « {c.said} » → « {c.corrected} » : {c.explanation}")
        for c in ecartees:
            print(f"  écartée « {c.said} » → « {c.corrected} »")
        utiles = set()
        for mauvais, _ in fautes:
            la = [n for n, c in enumerate(corrections) if re.search(rf"\b{re.escape(mauvais)}\b", c.said, re.I)
                  and not re.search(rf"\b{re.escape(mauvais)}\b", c.corrected, re.I)]
            utiles |= set(la)
            trouvees, glissees = trouvees + bool(la), glissees + 1
            if not la:
                print(f"  ✗ faute non corrigée : {mauvais}")
        en_trop += len(corrections) - len(utiles)
        if not fautes:
            justes, abimes = justes + 1, abimes + bool(corrections)
        print(f"  corrigé : {corrige!r}")
    durees = sorted(r[-1] for r in rendus)
    print(f"\nTEXTES : {vus}/{total} éléments bien vus ; {trouvees}/{glissees} fautes trouvées ; {abimes}/{justes} "
          f"textes sans faute corrigés à tort ; {en_trop} correction(s) sans faute glissée ; correction médiane "
          f"{durees[len(durees) // 2]:.1f} s, attente du plafond comprise")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    for partie in ("juge", "rejeu", "dialogues", "textes"):
        p.add_argument(f"--{partie}", action="store_true")
    p.add_argument("--fois", type=int, default=2)
    p.add_argument("--lecons", nargs="+")
    p.add_argument("--profils", nargs="+", choices=PROFILS, default=list(PROFILS))
    p.add_argument("--sans-verifier", action="store_true", help="les corrections sans le contrôle")
    p.add_argument("--neufs", action="store_true", help="les textes gardés pour la mesure finale")
    args = p.parse_args()
    unite = lire_unites(["manger-dehors"])[0]
    lecons = {l["id"]: l for l in unite["lessons"] if not args.lecons or l["id"] in args.lecons}
    missions = {i: {**l["mission"], "id": i} for i, l in lecons.items() if l["mission"]["kind"] == "oral"}
    missions |= {i: m for i, m in json.loads((ICI / "missions_temoins.json").read_text(encoding="utf-8")).items()
                 if not args.lecons or i in args.lecons}
    try:
        llm = choisir_llm()
        flash = Flash(os.environ.get("MISTRAL_API_KEY", ""), "mistral-5-flash")
        joueur = MistralLLM(os.environ.get("MISTRAL_API_KEY", ""), "mistral-medium-latest")
    except ValueError as erreur:
        sys.exit(str(erreur))
    for client in (llm, flash, joueur):
        client.client.event_hooks["response"].append(compter)
    SORTIE.mkdir(parents=True, exist_ok=True)
    print(f"== {llm.nom}, {flash.nom}")
    debut = time.monotonic()
    if args.juge:
        partie_juge(flash, missions, args.fois)
    if args.rejeu:
        partie_rejeu(flash, missions)
    if args.dialogues:
        partie_dialogues(flash, joueur, missions, args.fois, args.profils)
    if args.textes:
        partie_textes(flash, unite, lecons, args.fois, not args.sans_verifier, args.neufs)
    print(f"\n{COMPTE}, {(time.monotonic() - debut) / 60:.1f} min")


if __name__ == "__main__":
    main()
