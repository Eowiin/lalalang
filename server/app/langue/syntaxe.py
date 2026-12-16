"""La syntaxe d'un texte espagnol : la longueur de chaque phrase et ses subordonnées
(chantier 4 de la revue du 2026-12-07).

Une **subordonnée** est une proposition conjuguée rattachée à une autre : complément
(« creo *que viene* », « no sé *dónde está* »), sujet (« es importante *que lo hagas* »),
circonstancielle (« *si tuviera tiempo*, iría ») ou relative (« el chico *que vive aquí* »).
Un infinitif ou un gérondif n'en fait pas (« quiero comer », « antes de salir ») : il ne
pèse pas sur la compréhension comme une proposition à part entière.

La **profondeur** est l'enchâssement le plus haut : « creo que dijo que vendría » a deux
subordonnées, l'une dans l'autre (profondeur 2) ; « cuando llegué, vi que estaba
abierta » en a deux côte à côte (profondeur 1).

Il faut le parseur de spaCy, que `Spacy` n'active pas pour les lemmes : la mesure prend un
`Doc` déjà analysé avec lui.
"""

from __future__ import annotations

import re
from dataclasses import dataclass

# La fin d'une phrase : « . ! ? … », un guillemet ou une parenthèse fermante possible, puis
# un blanc ; ou un retour à la ligne. Le parseur de spaCy, seul, ne coupe pas toujours après
# « ? » ou « ! » : « ¡Qué bien!\n¿Qué tal el día? » lui faisait une seule phrase, et une
# réplique à trois questions, une phrase à trois subordonnées.
FIN = re.compile(r"(?:(?<=[.!?…])|(?<=[.!?…][\"'»”’)]))[ \t]+|\s*\n\s*")


def decouper(texte: str) -> list[str]:
    """Les phrases du texte, avant le parseur (qui peut encore couper dans chacune)."""
    return [p for p in (m.strip() for m in FIN.split(texte)) if p]


# Les rattachements d'une proposition (UD, tels que les rend `es_core_news_lg`). Une relative
# arrive en `acl`. `xcomp` est d'ordinaire un infinitif (« quiero comer »), qui ne compte pas
# (`conjuguee` l'écarte) ; mais « creo que *va a llover* » y arrive aussi, l'auxiliaire
# conjugué « va » rattaché à l'infinitif.
RATTACHEMENTS = {"advcl", "ccomp", "csubj", "acl", "acl:relcl", "xcomp"}


@dataclass(frozen=True)
class PhraseMesuree:
    texte: str
    mots: int
    subordonnees: int
    profondeur: int


def conjuguee(tete) -> bool:
    """La tête de la proposition est-elle conjuguée, elle ou son auxiliaire, sa copule
    (« que *está* cansado ») ?"""
    if "Fin" in tete.morph.get("VerbForm"):
        return True
    return any(e.dep_ in ("aux", "cop") and "Fin" in e.morph.get("VerbForm") for e in tete.children)


def subordonnee(token) -> bool:
    return token.dep_ in RATTACHEMENTS and conjuguee(token)


def profondeur(token) -> int:
    """Combien de subordonnées enchâssées mènent à ce mot, lui compris."""
    n = 0
    while token.head.i != token.i:
        if subordonnee(token):
            n += 1
        token = token.head
    return n


def mot(token) -> bool:
    """Ce qui compte dans la longueur : tout mot qui a une lettre, noms propres compris."""
    return not token.is_punct and not token.is_space and any(c.isalpha() for c in token.text)


def mesurer_phrase(phrase) -> PhraseMesuree:
    subs = [t for t in phrase if subordonnee(t)]
    return PhraseMesuree(texte=phrase.text.strip(), mots=sum(1 for t in phrase if mot(t)),
                         subordonnees=len(subs),
                         profondeur=max((profondeur(t) for t in subs), default=0))


def mesurer(doc) -> list[PhraseMesuree]:
    """Chaque phrase du `Doc` (découpé par le parseur)."""
    return [mesurer_phrase(p) for p in doc.sents if any(mot(t) for t in p)]


# --- Les plafonds par niveau -------------------------------------------------------------

@dataclass(frozen=True)
class Plafond:
    """Ce qu'une phrase écrite pour l'apprenant ne dépasse pas : `mots`, et `subordonnees`
    conjuguées. La profondeur n'est pas plafonnée : à l'essai, ses seuls écarts venaient de
    rattachements ambigus (« porque » rattaché à la subordonnée ou au verbe principal)."""
    mots: int
    subordonnees: int


# D'après les usages des lectures graduées (2026-12-14), confrontés à ce qu'écrit Mistral
# (`essais/syntaxe.py ia`, 2026-12-16) : il les tient déjà ; B2 passe à 3 subordonnées, qui
# refusait des phrases naturelles (« Claro, si pensabas que sería más corto, es normal que
# te molestara »). Rien en C1-C2.
PLAFONDS: dict[str, Plafond] = {
    "A0": Plafond(mots=8, subordonnees=0),
    "A1": Plafond(mots=12, subordonnees=1),
    "A2": Plafond(mots=16, subordonnees=1),
    "B1": Plafond(mots=22, subordonnees=2),
    "B2": Plafond(mots=28, subordonnees=3),
}


def hors_plafond(mesures: list[PhraseMesuree], niveau: str | None) -> list[PhraseMesuree]:
    """Les phrases trop longues ou trop complexes pour le niveau ; aucune sans plafond."""
    plafond = PLAFONDS.get(niveau or "")
    if plafond is None:
        return []
    return [m for m in mesures if m.mots > plafond.mots or m.subordonnees > plafond.subordonnees]


def regle(niveau: str | None) -> str | None:
    """Le plafond dit à l'IA, en espagnol, ou None sans plafond."""
    plafond = PLAFONDS.get(niveau or "")
    if plafond is None:
        return None
    if plafond.subordonnees == 0:
        complexite = "sin oraciones subordinadas: solo frases simples"
    elif plafond.subordonnees == 1:
        complexite = "con una oración subordinada como mucho (con porque, cuando, que…)"
    else:
        complexite = f"con {plafond.subordonnees} oraciones subordinadas como mucho"
    return f"Cada frase tiene {plafond.mots} palabras como máximo, {complexite}."
