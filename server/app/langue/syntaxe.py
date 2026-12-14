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

from dataclasses import dataclass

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
