"""Le moteur d'une mission orale, le même pour toutes les unités.

La mission est décrite par ses données ; rien ici ne connaît une unité ni une leçon :

- `scene` : le rôle de l'IA et ce qu'elle sait. `opening`, `closing` : première et dernière
  répliques. `idle` : la question neutre quand l'apprenant doit prendre l'initiative.
- `shown` : {after, text}, ce que l'écran montre une fois la case `after` remplie.
- `total` : un montant, ou "choices" (la somme des prix choisis).
- `boxes`, dans l'ordre de la scène. Pour chacune, en plus de `label`, `hint`, `model` :
  `counts` : ce qui la remplit, pour le juge ; `ask` : la question qui y mène ;
  `initiative` : l'apprenant doit y penser seul, `ask` ne sert que s'il est bloqué ;
  `choices` : les réponses possibles, et leur prix ou null ;
  `reply` : la réplique fixe quand elle se remplit ({value}, {total}) ;
  `after_all` : sa `reply` attend que les autres cases soient remplies (une addition) ;
  `refuse_first` : {say, ask}, la première réponse est refusée ({value}, {others}) ;
  `last_call` : la case peut être manquée ; cette question donne une dernière chance.

À chaque tour, un juge lit la phrase de l'apprenant (sauf si elle n'est qu'un mot de la carte),
puis le code décide : cases, imprévus, montants, question suivante, fin. Quand la scène avance,
tout est écrit d'avance. L'IA ne parle que si elle n'avance pas (question, blocage, hors sujet),
et le code vérifie ce qu'elle écrit.

Mesuré par `essais/missions.py`. La route est `POST /mission/turn` : l'app envoie la mission et
l'état à chaque tour, le serveur ne garde rien.
"""

from __future__ import annotations

import difflib
import re
import unicodedata
from collections.abc import Callable
from dataclasses import dataclass, field

from pydantic import BaseModel, Field, model_validator

BLOQUE_APRES = 2
MOTS_AU_PLUS = 25
NOMBRES = {m: n for n, m in enumerate(
    "cero uno dos tres cuatro cinco seis siete ocho nueve diez once doce trece catorce quince dieciseis "
    "diecisiete dieciocho diecinueve veinte".split())}
MOTS = {str(n): m for m, n in NOMBRES.items()}
NOMBRES |= {"un": 1, "una": 1}


def plat(texte: str) -> str:
    """Sans casse, accents ni ponctuation."""
    sans = "".join(c for c in unicodedata.normalize("NFD", texte.lower()) if not unicodedata.combining(c))
    return " ".join("".join(c if c.isalnum() else " " for c in sans).split())


def _en_mots(texte: str) -> list[str]:
    """Les mots, les nombres en lettres : la reconnaissance vocale les écrit souvent en chiffres."""
    return [MOTS.get(m, m) for m in plat(texte).split()]


def mots_manquants(attendue: str, entendue: str) -> list[str]:
    """Les mots d'une phrase attendue qu'on n'a pas entendus, dans l'ordre, tels qu'écrits."""
    ecrits = [m for m in re.findall(r"\w+", attendue)]
    attendus, dits = [_en_mots(m)[0] for m in ecrits], _en_mots(entendue)
    trouves = {i + k for i, _, taille in difflib.SequenceMatcher(None, attendus, dits, autojunk=False)
               .get_matching_blocks() for k in range(taille)}
    return [m for n, m in enumerate(ecrits) if n not in trouves]


# --- La mission, telle que l'app l'envoie --------------------------------------------------

class Refus(BaseModel):
    say: str
    ask: str


class Case(BaseModel):
    label: str
    hint: str
    model: str
    counts: str | None = None
    ask: str | None = None
    initiative: bool = False
    choices: dict[str, int | None] | None = None
    reply: str | None = None
    after_all: bool = False
    refuse_first: Refus | None = None
    last_call: str | None = None


class Montre(BaseModel):
    after: int
    text: str


class Mission(BaseModel):
    """Vérifie la forme ; le moteur lit le dictionnaire (`donnees`)."""
    brief: str
    scene: str
    opening: str
    closing: str
    idle: str
    boxes: list[Case] = Field(min_length=1)
    formal: bool = True
    shown: Montre | None = None
    total: int | str | None = None

    @model_validator(mode="after")
    def _coherente(self) -> "Mission":
        if self.shown and not 0 <= self.shown.after < len(self.boxes):
            raise ValueError("shown.after ne désigne aucune case")
        return self

    def donnees(self) -> dict:
        # `exclude_unset`, pas `exclude_none` : un choix sans prix vaut null.
        return self.model_dump(exclude_unset=True)


# --- Le juge ------------------------------------------------------------------------------

class CaseJugee(BaseModel):
    numero: int
    # Les mots de l'apprenant, avant de trancher.
    preuve: str
    remplie: bool
    # Ce qu'il a choisi ou donné ; "" si rien.
    valeur: str


class Jugement(BaseModel):
    cases: list[CaseJugee]


CONSIGNE_JUGE = """Un apprenant d'espagnol débutant joue une scène avec un partenaire. Il doit remplir des \
cases. Tu dis lesquelles sa NOUVELLE phrase remplit, lue comme une réponse au partenaire.

Sa mission : « {brief} »

Les cases encore vides :
{cases}

Pour chaque case vide, donne "numero", "preuve" (les mots de l'apprenant qui la remplissent, "" sinon), \
"valeur" (ce qu'il choisit ou donne, en espagnol ; s'il dit plusieurs réponses possibles, toutes ; "" \
sinon) et "remplie" : true seulement si la phrase fait vraiment ce que le critère décrit.
- Un seul mot suffit s'il répond au partenaire. Les fautes ne comptent pas.
- Français et espagnol mélangés : la case est remplie si les mots qui comptent (le produit, la demande, \
le nom, le chiffre) sont en espagnol, ou si un Espagnol comprendrait. Une phrase entièrement en \
français ne remplit rien.
- « Sí » remplit une case si le partenaire proposait justement cela. « No », « c'est tout », « no sé », \
« no entiendo » ou un autre sujet ne remplissent rien, sauf si le critère le dit.
- Demander si une chose existe ou ce qu'elle est, dire un goût, ou nommer un mot de la case en parlant \
d'autre chose, n'est pas choisir. Mais une réponse dite en hésitant (« ¿dos? », « ¿el jueves? ») à la \
question du partenaire est une proposition : elle compte.
- Un jour, une heure ou un nombre dit à propos d'autre chose (« trabajo a las ocho ») ne compte pas pour \
la case.
- Une phrase peut remplir plusieurs cases. Une case se remplit aussi par une phrase d'avant si elle le \
faisait clairement et qu'on l'a manquée."""


def _case(n: int, box: dict) -> str:
    texte = f"{n}. {box['label']} : {box.get('counts') or box['hint']}"
    texte += f" Exemple qui la remplit : « {box['model']} »"
    if choix := box.get("choices"):
        texte += f" Réponses possibles, et aucune autre : {', '.join(choix)}."
    return texte


def messages_juge(mission: dict, vides: list[int], historique: list[tuple[str, str]]) -> list[dict]:
    lignes = [("Apprenant" if qui == "user" else "Partenaire") + " : " + dit for qui, dit in historique]
    avant = "\n".join(lignes[:-2]) or "(rien)"
    return [{"role": "system", "content": CONSIGNE_JUGE.format(
                brief=mission["brief"], cases="\n".join(_case(n + 1, mission["boxes"][n]) for n in vides))},
            {"role": "user", "content": f"Avant :\n{avant}\n\nDernière phrase du partenaire :\n{lignes[-2]}\n\n"
                                        f"NOUVELLE phrase :\n{lignes[-1]}"}]


# Une carte a des mots communs aux deux langues (« un café ») : une phrase française est un doute.
FRANCAIS = re.compile(r"\b(je|j|voudrais|veux|vous|plait|merci|avec|bonjour|et|les|des|prends|pour)\b")


def _choix_dits(texte: str, choix: dict) -> list[str]:
    """Les choix de la carte que contient `texte`, dans l'ordre où il les dit."""
    dit = " ".join(_en_mots(texte))
    lieux = {c: re.search(rf"\b{re.escape(plat(c))}s?\b", dit) for c in choix}
    return sorted((c for c, lieu in lieux.items() if lieu), key=lambda c: lieux[c].start())


# --- L'état et le code qui décide ---------------------------------------------------------

@dataclass
class Etat:
    remplies: dict[int, str] = field(default_factory=dict)
    refusees: dict[int, str] = field(default_factory=dict)
    differees: list[int] = field(default_factory=list)
    relances: int = 0
    immobile: int = 0

    def convient(self, mission: dict) -> bool:
        """L'état ne parle que de cases de cette mission."""
        cases = range(len(mission["boxes"]))
        return all(n in cases for n in [*self.remplies, *self.refusees, *self.differees])

    def vides(self, mission: dict) -> list[int]:
        return [n for n in range(len(mission["boxes"])) if n not in self.remplies]

    def ouvertes(self, mission: dict) -> list[int]:
        """Les cases vides qu'on peut remplir : une erreur ne se signale pas avant d'être montrée."""
        montre = mission.get("shown")
        return [n for n in self.vides(mission) if not (
            mission["boxes"][n].get("last_call") and montre and montre["after"] not in self.remplies)]


def vocabulaire(mission: dict) -> str | None:
    """Les réponses possibles, pour Whisper : « Té » seul devenait « T ». Un choix par phrase ;
    la carte telle quelle lui faisait répéter ou ajouter des mots (essai du 2026-12-30, 160
    prises : 149 justes sans rien, 141 avec la carte, 152 avec les choix)."""
    choix = dict.fromkeys(c for box in mission["boxes"] for c in box.get("choices") or {})
    return " ".join(f"{c[0].upper()}{c[1:]}." for c in choix) or None


def directes(mission: dict, etat: Etat, phrase: str) -> dict[int, str]:
    """Un ou deux mots de la carte dits seuls, sans question, « no » ni français : ce sont des
    choix, sans demander au juge."""
    if len(plat(phrase).split()) > 3 or "?" in phrase or re.search(r"\bno\b", plat(phrase)) or FRANCAIS.search(plat(phrase)):
        return {}
    dits = {n: _choix_dits(phrase, mission["boxes"][n].get("choices") or {}) for n in etat.ouvertes(mission)}
    return {n: " ".join(d) for n, d in dits.items() if d}


def lire(mission: dict, etat: Etat, historique: list[tuple[str, str]],
         juger: Callable[[list[dict]], Jugement]) -> tuple[list[int], int | None]:
    """Les cases que remplit la dernière phrase, et celle dont la première réponse est refusée. Une
    réponse hors des choix, ou celle qu'on vient de refuser, ne compte pas."""
    ouvertes = etat.ouvertes(mission)
    trouvees = directes(mission, etat, historique[-1][1])
    if not trouvees:
        jugement = juger(messages_juge(mission, ouvertes, historique))
        trouvees = {c.numero - 1: c.valeur or c.preuve for c in jugement.cases
                    if c.remplie and c.numero - 1 in ouvertes}
    neuves, refus = [], None
    for n, valeur in sorted(trouvees.items()):
        box, refusee = mission["boxes"][n], etat.refusees.get(n)
        if choix := box.get("choices"):
            dits = [c for c in _choix_dits(valeur, choix) or _choix_dits(historique[-1][1], choix) if c != refusee]
            if not dits:
                continue
            valeur = dits[0]
        elif refusee and plat(valeur) == plat(refusee):
            continue
        if box.get("refuse_first") and refusee is None:
            etat.refusees[n], refus = valeur, n
            continue
        etat.remplies[n] = valeur
        neuves.append(n)
    etat.immobile = 0 if neuves or refus is not None else etat.immobile + 1
    return neuves, refus


def total(mission: dict, etat: Etat) -> int | None:
    if mission.get("total") != "choices":
        return mission.get("total")
    return sum(mission["boxes"][n].get("choices", {}).get(v) or 0 for n, v in etat.remplies.items())


@dataclass
class Suite:
    """Ce que le partenaire dit : `texte`, écrit d'avance, ou, avec une `note`, ce que l'IA écrit ;
    `texte` est alors le secours. `fin` : reussie, manquee ou None."""
    texte: str = ""
    note: str = ""
    fin: str | None = None


NOTE = ("(Nota para ti, no la menciones: contesta a lo que acaba de decir en muy pocas palabras y vuelve a la "
        "escena con UNA sola pregunta muy corta. La pregunta que toca: «{question}»; si no entiende o no sabe, dila "
        "más fácil{choix}. Si lo ha dicho en francés, empieza por «Se dice:» y la frase que él "
        "necesita en español (como «{modele}»), y después pregunta. No digas "
        "ningún precio, no añadas detalles ni productos que no están en tu papel, y no te despidas.)")
ACCORDS = ("Muy bien.", "Perfecto.", "Vale.")


def _accord(mission: dict, etat: Etat, neuves: list[int]) -> str:
    """La réaction quand une case se remplit : le choix répété, pour montrer qu'on a compris."""
    dits = [etat.remplies[n] for n in neuves if mission["boxes"][n].get("choices")]
    if not dits:
        return ACCORDS[len(etat.remplies) % len(ACCORDS)]
    dits = " y ".join([", ".join(dits[:-1]), dits[-1]] if len(dits) > 1 else dits)
    return f"{dits[0].upper()}{dits[1:]}, muy bien."


def _question(mission: dict, etat: Etat) -> str:
    """La question qui mène à la première case vide, dans l'ordre de la scène."""
    for n in etat.vides(mission):
        box = mission["boxes"][n]
        if box.get("last_call"):
            continue
        if box.get("ask") and (not box.get("initiative") or etat.immobile >= BLOQUE_APRES):
            return box["ask"]
        return mission["idle"]
    return mission["idle"]


def decider(mission: dict, etat: Etat, neuves: list[int], refus: int | None, historique: list[tuple[str, str]]) -> Suite:
    boxes, phrase = mission["boxes"], plat(historique[-1][1])
    vides = etat.vides(mission)
    attendues = [n for n in vides if not boxes[n].get("last_call")]
    # Une addition attend que tout soit commandé.
    etat.differees += [n for n in neuves if boxes[n].get("reply")]
    dites = [n for n in etat.differees if not (boxes[n].get("after_all") and attendues)]
    etat.differees = [n for n in etat.differees if n not in dites]
    debut = [boxes[n]["reply"].format(value=etat.remplies[n], total=total(mission, etat)) for n in dites]
    if refus is not None:
        box = boxes[refus]
        autres = [c for c in box.get("choices", {}) if c != etat.refusees[refus]]
        autres = " o ".join([", ".join(autres[:-1]), autres[-1]] if len(autres) > 1 else autres)
        valeurs = {"value": etat.refusees[refus], "others": autres}
        dits = [box["refuse_first"][c].format(**valeurs) for c in ("say", "ask")]
        # « ¿Negro o gris? », mais « ¿A las diez o cuatro? ».
        dits = [re.sub(r"^¿?[^\W\d_]", lambda m: m[0].upper(), d) for d in dits]
        return Suite(" ".join([*debut, *dits]))
    if neuves and not debut:
        debut = [_accord(mission, etat, neuves)]
    if not vides:
        return Suite(" ".join([*debut, mission["closing"]]), fin="reussie")
    if not attendues:
        secours = re.search(r"\bno (entiendo|se|comprendo)\b|repetir|despacio", phrase)
        if etat.relances and not (secours and etat.relances < 3):
            return Suite(f"{ACCORDS[0]} {mission['closing']}", fin="manquee")
        etat.relances += 1
        return Suite(" ".join([*debut, boxes[vides[0]]["last_call"]]))
    # « ¿Algo más? — No, gracias. » : on passe à ce qui reste.
    if not neuves and historique[-2][1].endswith(mission["idle"]) and re.match(r"(no|non|nada|eso es todo)\b", phrase) \
            and len(phrase.split()) <= 5 \
            and not re.search(r"\bno (entiendo|se|comprendo)\b", phrase) and boxes[attendues[0]].get("ask"):
        etat.immobile = BLOQUE_APRES
        return Suite(f"{ACCORDS[0]} {boxes[attendues[0]]['ask']}")
    question = _question(mission, etat)
    if neuves:
        return Suite(" ".join([*debut, question]))
    cible = boxes[attendues[0]]
    choix = f" y ofrécele: {', '.join(cible['choices'])}" if cible.get("choices") and question == cible.get("ask") else ""
    return Suite(question, note=NOTE.format(question=question, choix=choix, modele=cible["model"]))


# --- Ce que l'IA écrit, vérifié -----------------------------------------------------------

AU_REVOIR = re.compile(r"\b(adios|hasta (luego|pronto|manana|el|la)|que tenga|buen dia)\b")


def montants(texte: str) -> set[str]:
    """Les prix dits : « seis euros » et « 6 € » donnent « 6 »."""
    mots = re.findall(r"(\w+(?:[.,]\d+)?)\s*(?:euros?\b(?: con \w+)?|€)", texte.lower())
    return {str(NOMBRES.get(plat(m), m)) for m in mots}


def defaut(texte: str) -> str | None:
    """Ce qui empêche de dire cette réplique, en espagnol pour la redemander ; None si elle va."""
    if texte.count("?") != 1:
        return "haz exactamente una pregunta"
    if len(texte.split()) > MOTS_AU_PLUS:
        return "sé mucho más breve"
    if re.search(r"[()\[\]→:]", texte.replace("Se dice:", "")):
        return "escribe solo lo que dices en voz alta"
    if AU_REVOIR.search(plat(texte)):
        return "no te despidas"
    if re.search(r"\beuros?\b|€", texte.lower()):
        return "no digas ningún precio"
    return None


CONSIGNE_ROLE = """Eres un personaje en una escena corta con un estudiante francés de español (nivel \
{niveau}, español de España). Tu papel, escrito en francés solo para ti: «{scene}»

- Responde siempre en español de España, en 1 o 2 frases muy cortas, con palabras muy corrientes.
- Habla solo de lo que está en tu papel: nunca inventes productos, variedades, precios ni datos. Si pide \
otra cosa, di que no hay. No preguntes detalles que no cambian nada en la escena.
- Si dice algo en francés, dale la palabra en español con naturalidad y sigue.
- No corrijas sus errores ni hables de gramática: responde a lo que quiso decir.
- Nada de listas, emojis ni asteriscos: se leerá en voz alta.
- Trata al estudiante de {trato}, siempre."""


def dire(mission: dict, suite: Suite, historique: list[tuple[str, str]], ecrire: Callable[[list[dict]], str],
         niveau: str = "A1") -> tuple[str, int]:
    """La réplique, et le nombre d'essais de l'IA (0 : tout était écrit). Deux essais au plus,
    puis la question prévue seule : la scène ne dépend jamais d'une réplique bancale."""
    if not suite.note:
        return suite.texte, 0
    systeme = CONSIGNE_ROLE.format(niveau=niveau, scene=mission["scene"],
                                   trato="usted" if mission.get("formal", True) else "tú")
    messages = [{"role": "system", "content": systeme}, {"role": "user", "content": "(Empieza la escena.)"},
                *({"role": q, "content": d} for q, d in historique)]
    phrase, demande = messages[-1]["content"], suite.note
    for essai in (1, 2):
        messages[-1] = {"role": "user", "content": phrase + "\n\n" + demande}
        texte = " ".join(ecrire(messages).replace("*", "").split()).strip("«»\"“”")
        probleme = defaut(texte)
        if probleme is None:
            return texte, essai
        demande = suite.note + f" (Importante: {probleme}.)"
    return suite.texte, 3
