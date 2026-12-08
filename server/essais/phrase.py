"""Corriger phrase par phrase : le juge relève-t-il plus de fautes ?

Suite du chantier 1 (2026-12-08). Mistral manque des fautes quand il corrige toute
une conversation ou tout un écrit d'un coup (« carpeta », « fue un dia »), et il
fusionne parfois plusieurs phrases en une correction. Ici, chaque phrase de
l'apprenant passe seule, en parallèle, avec la réplique du partenaire qui la précède
(conversation) ou seule (écrit), par les mêmes consignes que le serveur. Trois façons
passent sur les cas de `gravite.py`, plusieurs fois : d'un bloc (le serveur d'avant),
phrase par phrase avec l'objectif, et hybride (le serveur d'aujourd'hui : les phrases
sans l'objectif, l'objectif jugé d'un bloc en même temps). Pour chacune :

- fautes plantées relevées et bien classées ;
- corrections rendues, et combien ne sont pas des détails (le bruit) ;
- fausses corrections (une phrase juste « corrigée ») et doublons ;
- le temps du récapitulatif (les appels d'une même façon partent en même temps).

Écarté le même jour : donner toute la conversation en contexte, la phrase à corriger
marquée. Le juge corrigeait tout à chaque appel (172 doublons, 6 fausses corrections).

    uv run python essais/phrase.py
    uv run python essais/phrase.py --fois 2 --paralleles 4
"""

from __future__ import annotations

import argparse
import re
import sys
import time
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.conversation import (_a_l_oral, CorrectionsEcrit, CorrectionsEcritObjectif,  # noqa: E402
                              CorrectionsObjectif, Corrections, messages_correction,
                              messages_ecrit, une_par_phrase, vraies_corrections)
from app.llm import LLMIndisponible, choisir_llm  # noqa: E402
from essais.gravite import CAS, Cas, a_montrer, objectif, trouver  # noqa: E402


def d_un_bloc(llm, cas: Cas):
    """Comme le serveur aujourd'hui : un seul appel."""
    obj = objectif(cas.objectif)
    if cas.texte is not None:
        recap = llm.structured(messages_ecrit(cas.texte, obj, cas.niveau),
                               CorrectionsEcritObjectif if obj else CorrectionsEcrit)
        return vraies_corrections(recap.corrections, ecrit=True,
                                  usages=recap.objective_uses if obj else None), 1
    recap = llm.structured(messages_correction(cas.historique, obj, cas.niveau),
                           CorrectionsObjectif if obj else Corrections)
    return vraies_corrections(recap.corrections, usages=recap.objective_uses if obj else None), 1


def phrases_d_un_ecrit(texte: str) -> list[str]:
    return [p.strip() for p in re.split(r"(?<=[.!?…])\s+", texte) if p.strip()]


def morceaux(cas: Cas) -> list:
    """Ce que reçoit chaque appel : une phrase d'un écrit, ou une réplique de l'élève
    avec celle du partenaire qui la précède."""
    if cas.texte is not None:
        return phrases_d_un_ecrit(cas.texte)
    h = cas.historique
    return [h[max(0, i - 1):i + 1] for i, m in enumerate(h) if m.role == "user" and not m.ask]


def par_phrase(llm, cas: Cas, paralleles: int):
    obj = objectif(cas.objectif)
    ecrit = cas.texte is not None

    def juger(morceau):
        if ecrit:
            return llm.structured(messages_ecrit(morceau, obj, cas.niveau),
                                  CorrectionsEcritObjectif if obj else CorrectionsEcrit)
        return llm.structured(messages_correction(morceau, obj, cas.niveau),
                              CorrectionsObjectif if obj else Corrections)

    parts = morceaux(cas)
    with ThreadPoolExecutor(paralleles) as pool:
        recaps = list(pool.map(juger, parts))
    corrections = [c for r in recaps for c in r.corrections]
    usages = [u for r in recaps for u in r.objective_uses] if obj else None
    return vraies_corrections(corrections, ecrit=ecrit, usages=usages), len(parts)


def hybride(llm, cas: Cas, paralleles: int):
    """Les phrases une par une, sans l'objectif (il pousse le juge à « corriger » les
    temps d'une phrase isolée), et, en même temps, l'appel d'un bloc pour juger
    l'objectif. Les corrections d'une même phrase fusionnées (`une_par_phrase`)."""
    obj = objectif(cas.objectif)
    ecrit = cas.texte is not None

    def juger(morceau):
        if ecrit:
            return llm.structured(messages_ecrit(morceau, None, cas.niveau), CorrectionsEcrit)
        return llm.structured(messages_correction(morceau, None, cas.niveau), Corrections)

    parts = morceaux(cas)
    with ThreadPoolExecutor(paralleles) as pool:
        bloc = pool.submit(d_un_bloc_brut, llm, cas, obj) if obj else None
        recaps = list(pool.map(juger, parts))
        usages = bloc.result().objective_uses if bloc else None
    corrections = une_par_phrase([c for r in recaps for c in r.corrections])
    return vraies_corrections(corrections, ecrit=ecrit, usages=usages), len(parts) + bool(obj)


def d_un_bloc_brut(llm, cas: Cas, obj):
    if cas.texte is not None:
        return llm.structured(messages_ecrit(cas.texte, obj, cas.niveau), CorrectionsEcritObjectif)
    return llm.structured(messages_correction(cas.historique, obj, cas.niveau), CorrectionsObjectif)


# Les phrases justes des cas : une correction qui les touche est une fausse correction.
JUSTES = ["Mientras esperaba, leí un libro y hablé con una señora muy simpática",
          "Mi casa está en París, es pequeña pero muy bonita",
          "Comimos una paella en un restaurante cerca del mar",
          "Al final la encontramos en la arena",
          "El sábado pasado fui al cine con mi hermana",
          "te escribo para contarte mis vacaciones"]


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--fois", type=int, default=3)
    p.add_argument("--paralleles", type=int, default=6)
    args = p.parse_args()
    try:
        llm = choisir_llm()
    except ValueError as erreur:
        sys.exit(str(erreur))
    print(f"== {llm.nom}, {args.fois} passages par cas")
    facons = {"d'un bloc": d_un_bloc, "par phrase": lambda l, c: par_phrase(l, c, args.paralleles),
              "hybride": lambda l, c: hybride(l, c, args.paralleles)}
    bilan = {nom: Counter() for nom in facons}
    temps = {nom: [] for nom in facons}
    manquees = {nom: Counter() for nom in facons}
    for cas in CAS:
        print(f"\n── {cas.nom}")
        for nom, facon in facons.items():
            lignes = []
            for _ in range(args.fois):
                debut = time.perf_counter()
                try:
                    corrections, appels = facon(llm, cas)
                except LLMIndisponible as erreur:
                    print(f"   {nom} : indisponible ({erreur})")
                    bilan[nom]["erreurs"] += 1
                    continue
                duree = time.perf_counter() - debut
                temps[nom].append(duree)
                b = bilan[nom]
                b["corrections"] += len(corrections)
                b["hors_detail"] += sum(c.severity != "detail" for c in corrections)
                b["montrees"] += len(a_montrer(corrections))
                b["passages"] += 1
                for juste in JUSTES:
                    if any(trouver([c], juste) for c in corrections):
                        b["fausses"] += 1
                        print(f"   {nom} : fausse correction de « {juste} »")
                # Deux corrections pour la même phrase : un doublon.
                vues = Counter(_a_l_oral(c.said) for c in corrections)
                b["doublons"] += sum(n - 1 for n in vues.values())
                marques = []
                for cle, attendues in cas.plantees:
                    b["plantees"] += 1
                    c = trouver(corrections, cle)
                    if c is None:
                        manquees[nom][cle] += 1
                        marques.append("·")
                    else:
                        b["relevees"] += 1
                        b["justes"] += c.severity in attendues
                        marques.append("✓" if c.severity in attendues else "✗")
                lignes.append(f"{''.join(marques)} {len(corrections)} corr. {duree:.1f} s")
            print(f"   {nom:10} ({appels} appel{'s' if appels > 1 else ''}) : " + " | ".join(lignes))
        if cas.plantees:
            print("   fautes : " + ", ".join(f"«{cle}»" for cle, _ in cas.plantees)
                  + "   (✓ bien classée, ✗ mal classée, · non relevée)")
    print("\n== bilan")
    for nom in facons:
        b, t = bilan[nom], sorted(temps[nom])
        n = max(b["passages"], 1)
        print(f"   {nom:10} : relevées {b['relevees']}/{b['plantees']}, bien classées {b['justes']}, "
              f"{b['corrections'] / n:.1f} corrections par cas dont {b['hors_detail'] / n:.1f} hors détail, "
              f"temps médian {t[len(t) // 2]:.1f} s (max {t[-1]:.1f}), {b['erreurs']} erreurs, "
              f"{b['fausses']} fausses corrections, {b['doublons']} doublons")
        print(f"              manquées : {dict(manquees[nom])}")


if __name__ == "__main__":
    main()
