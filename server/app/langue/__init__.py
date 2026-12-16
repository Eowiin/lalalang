"""La langue : les lemmes d'un texte espagnol, et la part qu'en connaît l'apprenant.

Sert à mesurer ce que l'IA écrit : la réplique d'une conversation (sous 85 % de
mots connus, elle est réécrite plus simple), et le texte du bloc 2 (95 % visés,
reformulé sous 92 %). Le vrai analyseur est spaCy (`analyse.Spacy`), chargé au
démarrage ; les tests des routes passent un faux, qui n'a qu'à découper les mots.

Le serveur ne garde pas de lexique : l'app envoie les lemmes connus à chaque
demande (décision 2 du moteur adaptatif). Seule la liste des expressions de plusieurs
mots vit ici (`expressions_es.json`, chantier 4) : il faut toutes les connaître pour les
repérer, connues ou non ; l'app la reçoit par son paquet.
"""

from __future__ import annotations

from abc import ABC, abstractmethod
from collections.abc import Iterable
from dataclasses import dataclass, field, replace


@dataclass(frozen=True)
class Mot:
    """Un mot qui compte : ni nom propre, ni nombre, ni ponctuation, ni symbole.
    `forme` : tel qu'écrit, en minuscules. `lemme` : sa forme de dictionnaire. `plein` :
    un nom, un verbe, un adjectif ou un adverbe qui a du sens, pas un mot-outil (article,
    pronom, préposition, auxiliaire) ; il ne compte pas dans l'égalité."""
    forme: str
    lemme: str
    plein: bool = field(default=True, compare=False)


@dataclass(frozen=True)
class Couverture:
    """`taux` : la part des mots du texte qui sont connus, chaque occurrence comptée
    (un mot répété compte autant de fois qu'il apparaît). `inconnus` : les lemmes
    inconnus, une fois chacun, dans l'ordre où ils apparaissent. `mots` : combien de
    mots ont compté. `trop_complexes` : les phrases qui dépassent le plafond de syntaxe du
    niveau (`syntaxe.PLAFONDS`, chantier 4), vide sans niveau ou sans parseur."""
    taux: float
    inconnus: list[str]
    mots: int
    trop_complexes: tuple[str, ...] = ()


def couvrir(mots: Iterable[Mot], connus: Iterable[str]) -> Couverture:
    """Un mot est connu si son lemme ou sa forme est dans `connus`. La forme sert de
    filet : le lexique de l'app a été nettoyé (Hunspell, pluriels réparés), spaCy en
    direct peut se tromper de lemme sur un mot que l'apprenant connaît bien.
    Un texte sans aucun mot qui compte est couvert en entier."""
    connus = {c.lower() for c in connus}
    total = 0
    sus = 0
    inconnus: dict[str, None] = {}
    for mot in mots:
        total += 1
        if mot.lemme in connus or mot.forme in connus:
            sus += 1
        else:
            inconnus.setdefault(mot.lemme)
    return Couverture(taux=sus / total if total else 1.0, inconnus=list(inconnus), mots=total)


class Langue(ABC):
    """Ce que les routes attendent. Une implémentation n'a qu'à découper un texte en
    `Mot` ; lemmatiser et mesurer s'en déduisent."""

    nom: str

    @abstractmethod
    def mots(self, texte: str) -> list[Mot]:
        """Les mots qui comptent, dans l'ordre du texte. Le texte est toujours analysé
        en entier : un mot seul ne dit pas son lemme (« vino » : le vin, ou venir ?)."""

    def mots_seuls(self, texte: str) -> list[Mot]:
        """Les mots sans les expressions réunies (`analyse.Spacy`) : « echo », « de »,
        « menos ». Sans expressions, les mêmes que `mots`."""
        return self.mots(texte)

    def pleins(self, texte: str) -> list[Mot]:
        """Les mots pleins, dans l'ordre du texte : ceux qu'on apprend (les mots
        cherchés d'une phrase rendue en espagnol, chantier 2)."""
        return [m for m in self.mots(texte) if m.plein]

    def lemmatiser(self, texte: str) -> list[str]:
        return [m.lemme for m in self.mots(texte)]

    def couverture(self, texte: str, connus: Iterable[str]) -> Couverture:
        return couvrir(self.mots(texte), connus)

    def jauger(self, texte: str, connus: Iterable[str], niveau: str | None) -> Couverture:
        """La couverture, et les phrases trop complexes pour le niveau : ce que mesurent la
        réplique et le texte du bloc 2."""
        from .syntaxe import hors_plafond

        couverture = self.couverture(texte, connus)
        trop = tuple(p.texte for p in hors_plafond(self.syntaxe(texte), niveau))
        return replace(couverture, trop_complexes=trop) if trop else couverture

    def syntaxe(self, texte: str) -> list:
        """La longueur et les subordonnées de chaque phrase (`syntaxe.PhraseMesuree`).
        Sans parseur, rien : aucun plafond de syntaxe ne s'applique."""
        return []
