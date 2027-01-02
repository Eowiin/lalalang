"""Les routes des leçons avec les vrais modèles, et une voix de synthèse à la place de l'élève.

La voix de synthèse prononce bien : l'essai dit si la chaîne marche et si Whisper comprend des
phrases très courtes (« Un té »), pas ce qu'il fera d'un débutant français.

    uv run python essais/lecon.py --ecoute    # chaque phrase et chaque mot de carte, dit puis transcrit
    uv run python essais/lecon.py --mission   # les missions de `PARTIES` jouées à la voix, de bout en bout
    uv run python essais/lecon.py --texte     # quelques textes de la leçon 1, et le temps d'attente

Sur le PC, sans arrêter le serveur dev : `--url` prend l'adresse d'un serveur déjà lancé. La voix
demande `GOOGLE_TTS_API_KEY`.
"""

from __future__ import annotations

import argparse
import json
import statistics
import sys
import time
from pathlib import Path

import httpx

ICI = Path(__file__).resolve().parent
sys.path.insert(0, str(ICI.parent))
sys.path.insert(0, str(ICI))

from missions import phrases_apprises  # noqa: E402
from unite import dire, ecrire_m4a, lire_unites, nom_audio  # noqa: E402

VOIX = "charon"
PRISES = ICI / "sortie" / "lecon"
PARTIES = {
    "l1": [["Un té, por favor.", "Un bocadillo de tortilla, por favor.", "No, gracias. ¿Cuánto es?"],
           ["Té.", "Carne.", "¿Cuánto es?"],
           ["Una cerveza, por favor.", "Un agua.", "No entiendo.", "Tortilla.", "No, gracias.", "Sí, gracias."],
           ["Un vino, por favor.", "Un pan.", "Je voudrais un thé.", "Agua.", "Un bocadillo de queso.", "De carne."],
           ["Buenos días. Un café con leche y un bocadillo de carne, por favor. ¿Cuánto es?"]],
}
TEXTES = ["Un té y un bocadillo de tortilla, por favor.", "Una café y un bocadillo de carne, por favor.",
          "Quiero una agua i un bocadillo de tortila", "Un café con leche, por favor.", "Hola. Dos té por favor"]


def prise(phrase: str) -> bytes:
    chemin = PRISES / f"{nom_audio(phrase)}.m4a"
    if not chemin.exists():
        ecrire_m4a(dire(VOIX, phrase), chemin)
    return chemin.read_bytes()


def envoyer(client, route, **corps):
    debut = time.monotonic()
    r = client.post(route, **corps)
    duree = time.monotonic() - debut
    return (r.json() if r.is_success else {"echec": f"{r.status_code} {r.text[:200]}"}), duree


def ecoute(client, unite: dict) -> None:
    phrases = {t for l in unite["lessons"] for p in l["phrases"] for t in (p["es"], p["swap"]["es"])}
    phrases |= {f"{c.capitalize()}." for l in unite["lessons"] for b in l["mission"]["boxes"] for c in b.get("choices") or {}}
    phrases |= {t for parties in PARTIES.values() for tours in parties for t in tours}
    rates, durees = 0, []
    for p in sorted(phrases):
        rendu, duree = envoyer(client, "/lesson/listen", files={"audio": ("p.m4a", prise(p))}, data={"text": p})
        durees.append(duree)
        if rendu.get("missing", True):
            rates += 1
            print(f"  ✗ {p!r} : {rendu}")
    print(f"ÉCOUTE : {len(phrases) - rates}/{len(phrases)} entendues en entier, {statistics.median(durees):.1f} s en médiane")


def missions(client, unite: dict) -> None:
    durees = []
    for lecon in unite["lessons"]:
        for tours in PARTIES.get(lecon["id"], []):
            mission, etat = lecon["mission"], {}
            historique = [{"role": "assistant", "content": mission["opening"]}]
            print(f"\n{lecon['id']}  — {mission['opening']}")
            for t in tours:
                rendu, duree = envoyer(client, "/mission/turn", files={"audio": ("t.m4a", prise(t))}, data={
                    "mission": json.dumps(mission), "state": json.dumps(etat), "history": json.dumps(historique)})
                durees.append(duree)
                if "echec" in rendu:
                    print(f"  ✗ {rendu['echec']}")
                    break
                etat = rendu["state"]
                historique += [{"role": "user", "content": rendu["heard"]}, {"role": "assistant", "content": rendu["reply"]}]
                print(f"  dit {t!r}, entendu {rendu['heard']!r}, cases {rendu['filled']}\n"
                      f"  — {rendu['reply']}   [{duree:.1f} s : {rendu['timings']}] {rendu['end'] or ''}")
                if rendu["end"]:
                    break
    if durees:
        durees.sort()
        print(f"\nMISSIONS : un tour complet, {statistics.median(durees):.1f} s en médiane, {durees[-1]:.1f} s au pire")


def textes(client, unite: dict) -> None:
    ecrit, durees = unite["lessons"][0]["writing"], []
    for t in TEXTES:
        rendu, duree = envoyer(client, "/lesson/writing", json={
            "text": t, "brief": ecrit["brief"], "checks": ecrit["checks"], "phrases": phrases_apprises(unite)})
        durees.append(duree)
        print(f"\n{t!r}  [{duree:.1f} s]")
        if "echec" in rendu:
            print(f"  ✗ {rendu['echec']}")
            continue
        print(f"  présents {rendu['present']}, corrigé {rendu['corrected_text']!r}")
        for c in rendu["corrections"]:
            print(f"  « {c['said']} » → « {c['corrected']} » : {c['explanation']}")
    print(f"\nTEXTES : {statistics.median(durees):.1f} s en médiane, {max(durees):.1f} s au pire")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    for partie in ("ecoute", "mission", "texte"):
        p.add_argument(f"--{partie}", action="store_true")
    p.add_argument("--url", default="http://127.0.0.1:6158")
    args = p.parse_args()
    unite = lire_unites(["manger-dehors"])[0]
    with httpx.Client(base_url=args.url, timeout=120) as client:
        if args.ecoute:
            ecoute(client, unite)
        if args.mission:
            missions(client, unite)
        if args.texte:
            textes(client, unite)


if __name__ == "__main__":
    main()
