"""Un texte d'une leçon : ce qui y manque, et ce qui y est faux.

Le texte entier est lu deux fois, puis chaque correction est contrôlée à part : c'est ce qui
évite de corriger un texte juste (mesure 4 de `essais/missions.py`, 2026-12-30). La route est
`POST /lesson/writing` ; l'écrit du bloc 4 garde la sienne (`/writing/review`).
"""

from __future__ import annotations

import re
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from typing import TypeVar

from pydantic import BaseModel

from .conversation import (CorrectionEcrite, messages_ecrit, texte_corrige, une_par_phrase,
                           vraies_corrections)

M = TypeVar("M", bound=BaseModel)
Structurer = Callable[[list[dict], type[M]], M]


# --- Ce qui manque ------------------------------------------------------------------------

class Element(BaseModel):
    numero: int
    preuve: str
    present: bool


class Elements(BaseModel):
    elements: list[Element]


CONSIGNE_ELEMENTS = """Un apprenant d'espagnol débutant ({niveau}) a écrit un texte. Tu vérifies seulement si \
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


def elements_presents(structurer: Structurer, texte: str, brief: str, elements: list[str], vu: str = "",
                      niveau: str = "A1") -> list[bool]:
    """Pour chaque élément demandé, s'il est dans le texte. `vu` : ce que l'élève a sous les yeux."""
    if not elements:
        return []
    rendu = structurer([
        {"role": "system", "content": CONSIGNE_ELEMENTS.format(
            niveau=niveau, brief=brief, contexte=f"Ce qu'il a sous les yeux :\n{vu}\n" if vu else "",
            elements="\n".join(f"{n}. {e}" for n, e in enumerate(elements, 1)))},
        {"role": "user", "content": texte}], Elements)
    presents = {e.numero - 1 for e in rendu.elements if e.present}
    return [n in presents for n in range(len(elements))]


# --- Ce qui est faux ----------------------------------------------------------------------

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


def _change(c: CorrectionEcrite) -> int:
    return len(set(c.corrected.lower().split()) - set(c.said.lower().split()))


def _nu(texte: str) -> str:
    return " ".join(re.sub(r"[^\w\s]", " ", texte.lower()).split())


def corriger(structurer: Structurer, texte: str, brief: str, phrases: list[str], niveau: str = "A1",
             verifier: bool = True) -> tuple[list[CorrectionEcrite], str, list[CorrectionEcrite]]:
    """Les corrections à montrer, le texte corrigé, et les corrections écartées par le contrôle.
    `phrases` : ce que l'élève a appris, et qui est donc juste."""
    systeme, eleve = messages_ecrit(texte, None, niveau)
    systeme = {**systeme, "content": systeme["content"] + CONSIGNE_CONTEXTE.format(
        brief=brief, phrases="\n".join(f"- {p}" for p in phrases))}
    # Deux lectures : une seule laissait parfois passer tout un texte (essai du 2026-12-30).
    with ThreadPoolExecutor(2) as pool:
        lectures = list(pool.map(lambda _: structurer([systeme, eleve], Lecture), range(2)))
    # Pour une même phrase, la correction la plus complète : mêlées, les deux explications se
    # contredisaient parfois.
    par_phrase: dict[str, CorrectionEcrite] = {}
    for c in [c for lecture in lectures for c in une_par_phrase(lecture.corrections)]:
        cle = " ".join(c.said.lower().split())
        if cle not in par_phrase or _change(c) > _change(par_phrase[cle]):
            par_phrase[cle] = c
    # À ce niveau, une ponctuation ou une majuscule seule n'est pas montrée ; un accent, si.
    gardees = [c for c in vraies_corrections(list(par_phrase.values()), ecrit=True) if _nu(c.said) != _nu(c.corrected)]
    ecartees = []
    if verifier and gardees:
        liste = "\n".join(f"{n}. Élève : « {c.said} » ; professeur : « {c.corrected} » ; "
                          f"son explication : {c.explanation}" for n, c in enumerate(gardees, 1))
        rendu = structurer([
            {"role": "system", "content": CONSIGNE_VERIFIER},
            {"role": "user", "content": f"Demande faite à l'élève : {brief}\n\nTexte :\n{texte}\n\nCorrections :\n{liste}"}],
            Verdicts)
        justes = {v.numero - 1 for v in rendu.verdicts if not v.fautive}
        ecartees = [c for n, c in enumerate(gardees) if n in justes]
        faux = {v.numero - 1 for v in rendu.verdicts if not v.explication_juste}
        gardees = [c.model_copy(update={"explanation": ""}) if n in faux else c
                   for n, c in enumerate(gardees) if n not in justes]
    return gardees, texte_corrige(texte, gardees) or texte, ecartees
