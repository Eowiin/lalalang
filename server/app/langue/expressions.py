"""Les expressions de plusieurs mots (chantier 4) : « echar de menos », « a lo mejor »,
« darse cuenta ». Elles se mesurent comme un seul mot : connaître « echar », « de » et
« menos » ne dit pas ce que veut dire « te echo de menos ».

La liste est écrite une fois et relue (`expressions_es.json`). Le script du lexique la
recopie dans le paquet de l'app avec un rang et un niveau ; l'app envoie celles que
l'apprenant connaît parmi ses lemmes connus, sous leur clé (« echar de menos »).

Le repérage se fait sur les `Mot` d'un texte, dans l'ordre :
- un verbe à l'infinitif, en tête de l'expression, se reconnaît à son lemme : « echo »,
  « echaba », « échame » ; le pronom d'un verbe pronominal (« darse », « pasarlo ») n'est
  pas exigé, il est souvent devant (« me di cuenta ») ;
- un autre mot, à sa forme ou à son lemme, au féminin et au pluriel aussi (« harta » pour
  « estar harto de ») ;
- un seul intensif peut suivre le verbe (« te echo *mucho* de menos », « lo pasamos *muy*
  bien », « no tiene *nada* que ver ») ;
- « + inf » : l'expression n'est gardée que devant un infinitif (« vuelvo a leer », pas
  « vuelvo a casa ») ;
- les mots se suivent, sans rien entre eux ; la plus longue gagne (« tener que ver con »
  plutôt que « tener que »), et deux expressions ne se chevauchent pas.
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass
from pathlib import Path

from . import Mot

FICHIER = Path(__file__).with_name("expressions_es.json")

INFINITIF = re.compile(r"^[a-zñü]*(?:ar|er|ir|ír)$")   # « ir » compris
# Un infinitif suivi de ses pronoms collés : « darse », « pasarlo », « hacerse ».
PRONOMINAL = re.compile(r"^(?P<verbe>[a-zñü]*(?:ar|er|ir|ír))(?:me|te|se|nos|os|lo|la|le|los|las|les)+$")
# Ce qu'un mot qui suit doit être pour « + inf » : un infinitif, pronoms collés compris.
SUIVI_D_INFINITIF = re.compile(r"^[a-zñüáéíóú]+(?:ar|er|ir|ír)(?:me|te|se|nos|os|lo|la|le|los|las|les)*$")
MARQUE_INFINITIF = "+ inf"
# Ce qui peut se glisser entre le verbe et la suite de l'expression.
INTENSIFS = {"mucho", "mucha", "muchos", "muchas", "poco", "poca", "pocos", "pocas", "bastante",
             "bastantes", "tanto", "tanta", "tantos", "tantas", "muy", "tan", "nada", "más", "menos",
             "ya", "también", "todavía", "siempre", "nunca", "bien"}


def accords(texte: str) -> set[str]:
    """« harto » : harto, harta, hartos, hartas."""
    if texte.endswith("o"):
        return {texte, texte[:-1] + "a", texte + "s", texte[:-1] + "as"}
    return {texte}


@dataclass(frozen=True)
class Element:
    texte: str
    verbe: bool

    def accepte(self, mot: Mot) -> bool:
        if self.verbe:
            return mot.lemme == self.texte
        return mot.forme in accords(self.texte) or mot.lemme == self.texte


@dataclass(frozen=True)
class Expression:
    cle: str
    fr: str
    elements: tuple[Element, ...]
    infinitif_apres: bool = False


def lire(es: str, fr: str = "") -> Expression:
    """Une expression telle que la liste l'écrit."""
    texte = es.strip().lower()
    infinitif_apres = texte.endswith(MARQUE_INFINITIF)
    if infinitif_apres:
        texte = texte[: -len(MARQUE_INFINITIF)].strip()
    mots = re.findall(r"[a-záéíóúüñ]+", texte)
    elements = []
    for i, mot in enumerate(mots):
        if i == 0 and (coupe := PRONOMINAL.match(mot)):
            elements.append(Element(coupe["verbe"], verbe=True))
        elif i == 0 and INFINITIF.match(mot):
            elements.append(Element(mot, verbe=True))
        else:
            elements.append(Element(mot, verbe=False))
    return Expression(cle=texte, fr=fr, elements=tuple(elements), infinitif_apres=infinitif_apres)


def charger(chemin: Path = FICHIER) -> list[Expression]:
    donnees = json.loads(chemin.read_text(encoding="utf-8"))
    return [lire(e["es"], e.get("fr", "")) for e in donnees["expressions"]]


def _longueur(expression: Expression) -> int:
    return len(expression.elements)


def correspond(mots: list[Mot], debut: int, expression: Expression) -> int | None:
    """La fin (exclue) de l'expression si elle commence à `debut`, sinon None."""
    tete, *suite = expression.elements
    if not tete.accepte(mots[debut]):
        return None
    j = debut + 1
    if (tete.verbe and suite and j < len(mots) and mots[j].forme in INTENSIFS
            and not suite[0].accepte(mots[j])):
        j += 1
    for element in suite:
        if j >= len(mots) or not element.accepte(mots[j]):
            return None
        j += 1
    return j


def trouver(mots: list[Mot], expressions: list[Expression]) -> list[tuple[int, int, Expression]]:
    """Les expressions du texte : (début, fin exclue, expression), de gauche à droite."""
    par_tete: dict[str, list[Expression]] = {}
    for e in sorted(expressions, key=_longueur, reverse=True):
        par_tete.setdefault(e.elements[0].texte, []).append(e)
    trouvees = []
    i = 0
    while i < len(mots):
        candidates = par_tete.get(mots[i].lemme, []) + par_tete.get(mots[i].forme, [])
        meilleure = None
        for e in sorted(set(candidates), key=_longueur, reverse=True):
            fin = correspond(mots, i, e)
            if fin is None:
                continue
            if e.infinitif_apres and (fin >= len(mots) or not SUIVI_D_INFINITIF.match(mots[fin].forme)):
                continue
            meilleure = (i, fin, e)
            break
        if meilleure:
            trouvees.append(meilleure)
            i = meilleure[1]
        else:
            i += 1
    return trouvees


def regrouper(mots: list[Mot], expressions: list[Expression]) -> list[Mot]:
    """Les mots du texte, chaque expression trouvée réunie en un seul `Mot` : sa forme est
    le texte tel qu'écrit (« echo de menos »), son lemme la clé (« echar de menos »)."""
    if not expressions:
        return mots
    sortie: list[Mot] = []
    precedente = 0
    for debut, fin, e in trouver(mots, expressions):
        sortie.extend(mots[precedente:debut])
        sortie.append(Mot(forme=" ".join(m.forme for m in mots[debut:fin]), lemme=e.cle, plein=True))
        precedente = fin
    sortie.extend(mots[precedente:])
    return sortie
