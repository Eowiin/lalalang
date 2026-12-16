"""Le débit de la voix (chantier 4) : combien de syllabes par seconde dit Elena (Voxtral),
et ce qu'en ferait la courbe proposée, niveau par niveau.

Voxtral lit les 60 phrases de `syntaxe_phrases.json` à sa vitesse propre (1, sans le
ralenti du serveur). Pour chacune : ses syllabes (celles des mots, `coach/g2p.py`, sans
compter les liaisons entre mots), et le temps de parole, silences du début et de la fin
retirés (sous −40 dB). Puis le débit qu'entend l'apprenant : vitesse propre × 0,9 (le
serveur) × le facteur de l'app (`FACTEURS`).

Une phrase est écrite en m4a à chaque niveau (`essais/sortie/debit/A0.m4a`…), ralentie par
ffmpeg comme le serveur : pour juger la courbe à l'oreille. L'iPhone ralentit autrement
(AVAudioPlayer), mais à peu près de même.

    uv run python essais/debit.py
    uv run python essais/debit.py --phrase "Cuando llegué a casa, vi que la puerta estaba abierta."
"""

from __future__ import annotations

import argparse
import json
import os
import re
import statistics
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.moteurs import decoder_16k
from app.prononciation.coach.g2p import transcribe_word
from app.voix import VoxtralTTS, en_m4a, ralentir

ICI = Path(__file__).resolve().parent
SORTIE = ICI / "sortie" / "debit"
SERVEUR = 0.9
# Le facteur de l'app, par niveau (`LearnerLevel.rates`). C1 et C2 montent vers le débit
# natif (7,5 à 8 syll./s) : Elena dit 6,8 syll./s à sa vitesse propre (essai du 2026-12-16).
FACTEURS = {"A0": 0.80, "A1": 0.85, "A2": 0.90, "B1": 0.95, "B2": 1.00, "C1": 1.15, "C2": 1.25}
SEUIL_DB = -40
FREQUENCE = 16000


def syllabes(phrase: str) -> int:
    return sum(len(transcribe_word(m).syllables)
               for m in re.findall(r"[a-záéíóúüñ]+", phrase.lower()))


def parole(audio: bytes) -> float:
    """Les secondes entre le premier et le dernier passage au-dessus du seuil (par
    fenêtres de 20 ms)."""
    import numpy

    echantillons = decoder_16k(audio)
    fenetre = FREQUENCE // 50
    n = len(echantillons) // fenetre
    if n == 0:
        return 0.0
    blocs = echantillons[:n * fenetre].reshape(n, fenetre)
    db = 20 * numpy.log10(numpy.sqrt((blocs ** 2).mean(axis=1)) + 1e-9)
    actifs = numpy.flatnonzero(db > SEUIL_DB)
    if len(actifs) == 0:
        return 0.0
    return (actifs[-1] - actifs[0] + 1) / 50


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--phrase", default="Cuando llegué a casa, vi que la puerta estaba abierta.",
                   help="la phrase écrite à chaque niveau, pour l'oreille")
    args = p.parse_args()
    cle = os.environ.get("MISTRAL_API_KEY", "")
    if not cle:
        sys.exit("La voix Voxtral demande MISTRAL_API_KEY.")
    voix = VoxtralTTS(cle=cle, voix=os.environ.get("ASSIMIL_VOXTRAL_VOIX", "voice_483"), vitesse=1.0)

    phrases = [p["es"] for p in json.loads((ICI / "syntaxe_phrases.json").read_text(encoding="utf-8"))["phrases"]]
    debits = []
    print(f"== {voix.nom}, vitesse propre, {len(phrases)} phrases")
    for phrase in phrases:
        audio = voix.dire(phrase).donnees
        secondes = parole(audio)
        if secondes <= 0:
            print(f"   (silence) {phrase}")
            continue
        s = syllabes(phrase)
        debits.append(s / secondes)
        print(f"   {s:>3} syll. {secondes:>5.2f} s {s / secondes:>5.1f} syll./s  {phrase}")
    propre = statistics.median(debits)
    courtes = statistics.median(d for d, ph in zip(debits, phrases) if syllabes(ph) <= 10)
    print(f"\n   médiane : {propre:.2f} syll./s (phrases de 10 syllabes au plus : {courtes:.2f}) ; "
          f"quartiles {statistics.quantiles(debits, n=4)[0]:.2f} à {statistics.quantiles(debits, n=4)[2]:.2f}")

    print("\n   Ce qu'entendrait l'apprenant :")
    SORTIE.mkdir(parents=True, exist_ok=True)
    brut = voix.dire(args.phrase)
    for niveau, facteur in FACTEURS.items():
        vitesse = SERVEUR * facteur
        print(f"   {niveau} : ×{facteur:.2f} → vitesse {vitesse:.2f}, {propre * vitesse:.1f} syll./s")
        (SORTIE / f"{niveau}.m4a").write_bytes(en_m4a(ralentir(brut, vitesse)))
    print(f"\n   « {args.phrase} » à chaque niveau : {SORTIE}/")


if __name__ == "__main__":
    main()
