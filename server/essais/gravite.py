"""La gravité des corrections, avec Mistral : le juge classe-t-il bien les fautes ?

Chantier 1 de la revue du 2026-12-07 : le juge donne une gravité à chaque correction
(`comprehension`, `faute`, `detail` ; `objectif` vient du serveur, tirée des emplois de
l'objectif jugés), et l'app n'en montre que trois, les plus graves. L'essai passe par
les vraies consignes du serveur (`messages_correction`, `messages_ecrit`) et par
`vraies_corrections`, qui donne `objectif` et range :

1. **Les conversations du téléphone**, si la base a été copiée dans
   `essais/sortie/telephone/default.store` (sans fautes plantées : à relire) :

       xcrun devicectl device copy from --device <id> --domain-type appDataContainer \\
           --domain-identifier com.ethansaux.AssimilES --source "Library/Application Support" \\
           --destination essais/sortie/telephone

2. **Des conversations et des écrits aux fautes plantées**, chacune avec la gravité
   attendue : ✓ si le juge la donne, ✗ sinon, « non relevée » s'il ne la voit pas.

Chaque cas passe deux fois : à température 0, les gravités doivent être les mêmes.
À la fin, ce que l'app montrerait (3 au plus, un seul par point, pas de détail s'il
reste mieux) et ce qu'elle replierait.

    uv run python essais/gravite.py
    uv run python essais/gravite.py --une-fois     # un seul passage par cas
"""

from __future__ import annotations

import argparse
import json
import sqlite3
import sys
import time
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.conversation import (GRAVITES, Correction, CorrectionsEcrit,  # noqa: E402
                              CorrectionsEcritObjectif, Message, Objectif, _a_l_oral,
                              avec_cherches, messages_correction, messages_ecrit,
                              modele_correction, vraies_corrections)
from app.llm import LLMIndisponible, choisir_llm  # noqa: E402

PAQUET = Path(__file__).resolve().parents[2] / "Resources/curriculum/es"
BASE = Path(__file__).resolve().parent / "sortie/telephone/default.store"
MONTREES_AU_PLUS = 3


@dataclass
class Cas:
    nom: str
    niveau: str
    objectif: str | None = None
    historique: list[Message] | None = None
    texte: str | None = None
    # Un bout de la phrase fautive, et les gravités acceptées.
    plantees: list[tuple[str, set[str]]] = field(default_factory=list)


def conv(*repliques: str) -> list[Message]:
    """Les répliques à tour de rôle, le partenaire d'abord."""
    return [Message(role="assistant" if i % 2 == 0 else "user", content=r)
            for i, r in enumerate(repliques)]


CAS = [
    Cas("conversation A2, fautes mêlées", "A2", historique=conv(
        "¿Qué tal la semana? ¿Pasó algo en clase?",
        "Ayer en la clase estaba muy embarazado porque no sabía la respuesta",
        "¡Vaya! ¿Y qué hiciste el fin de semana?",
        "El sábado yo comí con mi familia una paella muy bueno",
        "¡Qué rico! ¿Y el domingo?",
        "El domingo quedé en casa porque llovía mucho",
        "¿Y tu hermano qué tal?",
        "Mi hermano me ha dicho que quiere comprar una carpeta nueva para poner en el suelo de su salón",
        "¿Tienes planes para el mes que viene?",
        "Pienso que voy a ir a Madrid el mes próximo para ver mi amigo",
        "¡Qué bien! ¿Y hoy cómo estás?",
        "Hoy soy muy cansado porque trabajé mucho"),
        plantees=[("embarazado", {"comprehension"}), ("paella muy bueno", {"detail", "faute"}),
                  ("quede en casa", {"faute", "detail"}), ("carpeta", {"comprehension"}),
                  ("ver mi amigo", {"detail", "faute"}), ("soy muy cansado", {"faute"})]),
    Cas("conversation A2, objectif obj_031", "A2", objectif="obj_031", historique=conv(
        "¿Te ha pasado algo curioso en un viaje?",
        "Sí, el año pasado cuando iba a Madrid en tren, el tren se paraba de repente",
        "¡Vaya! ¿Y cómo te sentiste?",
        "Estuve muy nervioso porque tenía una reunión importante",
        "Te entiendo. ¿Y qué hiciste mientras esperabas?",
        "Mientras esperaba, leí un libro y hablé con una señora muy simpática",
        "¿Y llegaste a tiempo a la reunión?",
        "Llegué con una hora de retraso. Gracias para preguntar"),
        plantees=[("se paraba", {"objectif"}), ("estuve muy nervioso", {"objectif"}),
                  ("gracias para", {"faute", "detail"})]),
    Cas("conversation A1, objectif obj_009 (ser/estar)", "A1", objectif="obj_009", historique=conv(
        "¡Hola! ¿Cómo estás hoy?",
        "Hoy soy muy contento porque es sábado",
        "¡Qué bien! ¿Dónde vives?",
        "Mi casa está en París, es pequeña pero muy bonita",
        "¿Y tu familia está bien?",
        "Mi madre es enferma esta semana",
        "Lo siento. ¿Qué te gusta hacer?",
        "Me gusta la deporte, sobre todo el fútbol",
        "¿Y qué haces mañana?",
        "Mañana voy a la playa con mi novia si el tiempo hace bueno"),
        plantees=[("soy muy contento", {"objectif"}), ("es enferma", {"objectif"}),
                  ("la deporte", {"detail", "faute"}), ("el tiempo hace bueno", {"faute"})]),
    Cas("écrit A2, accents et temps", "A2", texte=(
        "Ayer fui a la playa con mis amigos. Hacia mucho calor y el agua estaba fria. Comimos una "
        "paella en un restaurante cerca del mar. Despues, mi amigo Pablo ha perdido su cartera y "
        "estabamos muy preocupados. Al final la encontramos en la arena. Fue un dia muy bonito."),
        plantees=[("hacia mucho calor", {"detail"}), ("ha perdido", {"faute"}),
                  ("fue un dia", {"detail"})]),
    Cas("écrit A2, objectif obj_031", "A2", objectif="obj_031", texte=(
        "El sábado pasado fui al cine con mi hermana. Cuando llegabamos, la película ya empezó. "
        "Hacía mucho frio y la sala estuvo llena. Despues, cenamos en un restaurante muy bueno "
        "y hablabamos mucho de la película."),
        plantees=[("llegabamos", {"objectif"}), ("estuvo llena", {"objectif"}),
                  ("hablabamos", {"objectif", "detail"})]),
    Cas("écrit B1, faux amis", "B1", texte=(
        "Querido Pablo: te escribo para contarte mis vacaciones. El primer día, cuando llegué al "
        "hotel, estaba muy embarazada porque había olvidado mi pasaporte en el taxi. El "
        "recepcionista fue muy simpatico y me ayudó. Al día siguiente alquilé un coche, pero el "
        "coche se ha roto en la carretera. Por la tarde estaba muy excitada al ver el mar por "
        "primera vez. Espero que tu vienes a verme pronto. Un abrazo, Marie"),
        plantees=[("embarazada", {"comprehension"}), ("simpatico", {"detail"}),
                  ("se ha roto", {"faute"}), ("excitada", {"comprehension"}),
                  ("tu vienes", {"faute"})]),
]


def objectif(identifiant: str | None) -> Objectif | None:
    if identifiant is None:
        return None
    tous = json.loads((PAQUET / "objectives.json").read_text(encoding="utf-8"))["objectives"]
    return Objectif.model_validate(next(o for o in tous if o["id"] == identifiant))


def du_telephone() -> list[Cas]:
    """Les conversations gardées sur l'iPhone où l'apprenant a parlé espagnol au moins
    deux fois."""
    if not BASE.exists():
        return []
    with sqlite3.connect(BASE) as base:
        lignes = base.execute("select Z_PK, cast(ZTRANSCRIPT as text) from ZCONVERSATIONRECORD").fetchall()
    cas = []
    for pk, brut in lignes:
        historique = [Message.model_validate(m) for m in json.loads(brut or "[]")]
        if sum(m.role == "user" and not m.ask for m in historique) >= 2:
            cas.append(Cas(f"téléphone, conversation {pk}", "A1", historique=historique))
    return cas


def juger(llm, cas: Cas) -> list[Correction]:
    obj = objectif(cas.objectif)
    if cas.texte is not None:
        modele = CorrectionsEcritObjectif if obj else CorrectionsEcrit
        recap = llm.structured(messages_ecrit(cas.texte, obj, cas.niveau), modele)
        return vraies_corrections(recap.corrections, ecrit=True,
                                  usages=recap.objective_uses if obj else None)
    modele = modele_correction(obj is not None, avec_cherches(cas.historique, cas.niveau))
    recap = llm.structured(messages_correction(cas.historique, obj, cas.niveau), modele)
    return vraies_corrections(recap.corrections, usages=recap.objective_uses if obj else None)


def a_montrer(corrections: list[Correction]) -> list[Correction]:
    """Ce que l'app montrera : les plus graves (déjà rangées), un seul par point, trois
    au plus ; les détails seulement s'il n'y a rien d'autre."""
    def choisir(candidates):
        vus, gardees = set(), []
        for c in candidates:
            cle = c.tag.casefold().replace(" ", "")
            if cle not in vus and len(gardees) < MONTREES_AU_PLUS:
                vus.add(cle)
                gardees.append(c)
        return gardees
    return choisir([c for c in corrections if c.severity != "detail"]) or choisir(corrections)


def trouver(corrections: list[Correction], cle: str) -> Correction | None:
    cle = _a_l_oral(cle)
    return next((c for c in corrections if f" {cle} " in f" {_a_l_oral(c.said)} "), None)


@dataclass
class Bilan:
    plantees: int = 0
    justes: int = 0
    manquees: int = 0
    stables: int = 0
    comparees: int = 0
    montrees: list[int] = field(default_factory=list)
    hors_detail: list[int] = field(default_factory=list)
    gravites: Counter = field(default_factory=Counter)


def essayer(llm, cas: Cas, passages: int, bilan: Bilan) -> None:
    print(f"\n── {cas.nom} ({cas.niveau}{', ' + cas.objectif if cas.objectif else ''})")
    rendus = []
    for _ in range(passages):
        debut = time.perf_counter()
        rendus.append(juger(llm, cas))
        print(f"   passage {len(rendus)} : {time.perf_counter() - debut:.1f} s")
    corrections = rendus[0]
    montrees = a_montrer(corrections)
    for c in corrections:
        marque = "▶" if c in montrees else " "
        print(f"   {marque} {c.severity:<13} [{c.category} / {c.tag}] « {c.said} » → « {c.corrected} »")
        print(f"       {c.explanation}")
    if not corrections:
        print("     (aucune faute relevée)")
    for cle, attendues in cas.plantees:
        bilan.plantees += 1
        c = trouver(corrections, cle)
        if c is None:
            bilan.manquees += 1
            print(f"   ? « {cle} » : non relevée (attendu {' ou '.join(sorted(attendues))})")
        elif c.severity in attendues:
            bilan.justes += 1
            print(f"   ✓ « {cle} » : {c.severity}")
        else:
            print(f"   ✗ « {cle} » : {c.severity}, attendu {' ou '.join(sorted(attendues))}")
    if len(rendus) > 1:
        avant = {_a_l_oral(c.said): c.severity for c in rendus[0]}
        apres = {_a_l_oral(c.said): c.severity for c in rendus[1]}
        communes = avant.keys() & apres.keys()
        pareilles = sum(avant[k] == apres[k] for k in communes)
        bilan.stables += pareilles
        bilan.comparees += len(communes)
        print(f"   stabilité : {pareilles}/{len(communes)} gravités identiques au 2e passage "
              f"({len(avant)} puis {len(apres)} corrections)")
    repliees = len(corrections) - len(montrees)
    print(f"   l'app montrerait {len(montrees)} correction(s), en replierait {repliees}")
    bilan.montrees.append(len(montrees))
    bilan.hors_detail.append(sum(c.severity != "detail" for c in corrections))
    bilan.gravites.update(c.severity for c in corrections)


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--une-fois", action="store_true", help="un seul passage par cas")
    args = p.parse_args()
    try:
        llm = choisir_llm()
    except ValueError as erreur:
        sys.exit(str(erreur))
    print(f"== {llm.nom}")
    bilan = Bilan()
    tous = du_telephone() + CAS
    try:
        for cas in tous:
            essayer(llm, cas, 1 if args.une_fois else 2, bilan)
    except LLMIndisponible as erreur:
        sys.exit(f"indisponible : {erreur}")
    n = len(bilan.montrees)
    print(f"\n== bilan sur {n} cas")
    print(f"   fautes plantées : {bilan.justes}/{bilan.plantees} bien classées, "
          f"{bilan.manquees} non relevées")
    if bilan.comparees:
        print(f"   stabilité : {bilan.stables}/{bilan.comparees}")
    print("   gravités : " + ", ".join(f"{g} {bilan.gravites[g]}" for g in GRAVITES))
    print(f"   hors détail par cas : {sum(bilan.hors_detail) / n:.1f} en moyenne, "
          f"{max(bilan.hors_detail)} au plus")
    print(f"   montrées par cas : {sum(bilan.montrees) / n:.1f} en moyenne")


if __name__ == "__main__":
    main()
