"""Les unités : les lire, dire leurs dialogues, vérifier leurs questions.

Une unité (`unites/<niveau>/<nom>.json`) porte 6 compréhensions orales (CO) et 6 écrites
(CE) : 2 pour tout le monde (`core`), 3 en réserve pour qui bloque (`reserve`), 1 gardée
pour le test final (`final`). Trois étapes, chacune se lance seule :

    uv run python essais/unite.py --voix                  # les voix candidates, mêmes phrases
    uv run python essais/unite.py --audio --femme kore --homme charon   # les 6 CO
    uv run python essais/unite.py --phrases manger-dehors # les mots et les phrases des leçons
    uv run python essais/unite.py --questions             # l'IA répond avec, puis sans le texte

Le script prend toutes les unités, ou celles qu'on nomme (`qui-es-tu ma-famille`).
Sans option, il les vérifie et écrit seulement leurs pages de relecture
(`essais/sortie/unite/<id>/index.html`) ; il n'a alors besoin ni de clé ni du serveur :

    python3 essais/unite.py

Voxtral 3.1 n'a qu'une voix espagnole, Elena (doc lue le 2026-12-28) : ses voix d'homme
sont d'une autre langue, forcées en espagnol par `language`. Google (Chirp 3 HD) a 30 voix
d'Espagne, gratuites jusqu'à un million de caractères par mois. À juger à l'oreille : le θ
de « cerveza », la jota, l'accent. `--voix` et `--audio` demandent ffmpeg, et la clé de
chaque service essayé : `MISTRAL_API_KEY`, `GOOGLE_TTS_API_KEY`. Une voix sans clé est
sautée. `--questions` demande `MISTRAL_API_KEY`.
"""

from __future__ import annotations

import argparse
import base64
import html
import json
import os
import random
import re
import sys
import threading
import time
import wave
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ICI = Path(__file__).resolve().parent
RACINE = ICI.parents[1]
sys.path.insert(0, str(ICI.parent))

UNITES = RACINE / "unites"
SORTIE = ICI / "sortie" / "unite"
# L'audio embarqué dans l'app : un fichier par réplique, `<id>/co1-01.m4a`, et par phrase de
# leçon, `<id>/phrases/un-te-por-favor.m4a`.
AUDIO = UNITES / "audio"
# Le service, le nom de la voix chez lui, et son genre.
VOIX = {
    "elena": ("mistral", "voice_483", "f"),      # espagnole
    "jordi": ("mistral", "voice_3143", "m"),     # catalan
    "lorenzo": ("mistral", "voice_482", "m"),    # italien
    "baptiste": ("mistral", "voice_3161", "m"),  # français
    "kore": ("google", "es-ES-Chirp3-HD-Kore", "f"),
    "aoede": ("google", "es-ES-Chirp3-HD-Aoede", "f"),
    "charon": ("google", "es-ES-Chirp3-HD-Charon", "m"),
    "iapetus": ("google", "es-ES-Chirp3-HD-Iapetus", "m"),
}
CLES = {"mistral": "MISTRAL_API_KEY", "google": "GOOGLE_TTS_API_KEY"}
# 0,9 (serveur) × 0,85 (app, niveau A1) : ce qu'entend un apprenant A1.
VITESSE = 0.9 * 0.85
FREQUENCE = 24000
PAUSE = 0.5
ROLES = {"core": 2, "reserve": 3, "final": 1}
ROLES_FR = {"core": "pour tout le monde", "reserve": "en réserve", "final": "test final"}
# Au hasard, une question est devinée 7 fois sur 10 dans 2 % des cas.
ESSAIS_SANS_TEXTE = 10
# Les essais d'un même texte ne dépendent pas les uns des autres.
APPELS_EN_MEME_TEMPS = 5
# Mistral en accepte 100 (vu le 2026-12-29) : il en reste pour le serveur, qui a la même clé.
APPELS_PAR_MINUTE = 80
# Google refuse au-delà d'un quota par minute : on reste dessous, et on attend s'il refuse quand même.
VOIX_PAR_MINUTE = 120
ATTENTES_QUOTA = 5
DEVINEE = 7
PHRASES = [
    "Buenos días. ¿Qué quiere?",
    "Un café con leche y una cerveza, por favor.",
    "Hoy no hay paella. Hay carne con verdura o pescado con ensalada.",
    "Son quince euros. ¡Gracias, hasta luego!",
    "El joven Jorge cena a las diez en el restaurante de la plaza.",
]


def lire_unites(noms: list[str] = ()) -> list[dict]:
    """Les unités nommées, ou toutes, dans l'ordre de la carte."""
    chemins = [c for c in UNITES.glob("*/*.json") if not noms or c.stem in noms]
    if inconnus := set(noms) - {c.stem for c in chemins}:
        raise SystemExit(f"Unité inconnue : {', '.join(sorted(inconnus))}")
    return sorted((json.loads(c.read_text(encoding="utf-8")) for c in chemins), key=lambda u: u.get("number", 0))


def texte(item: dict) -> str:
    """Le texte d'une CE, ou les répliques d'une CO."""
    if "text" in item:
        return item["text"]
    return "\n".join(f"{qui}: {dit}" for qui, dit in item["lines"])


def verifier(unite: dict) -> list[str]:
    """Les défauts de forme d'une unité ; une liste vide si tout va bien."""
    defauts = []
    if not isinstance(unite.get("number"), int):
        defauts.append("il manque son numéro dans la carte (`number`)")
    for genre in ("co", "ce"):
        items = unite[genre]
        compte = {r: sum(i["role"] == r for i in items) for r in ROLES}
        if compte != ROLES:
            defauts.append(f"{genre} : {compte}, attendu {ROLES}")
        for item in items:
            if len(item["questions"]) != 3:
                defauts.append(f"{item['id']} : {len(item['questions'])} questions, attendu 3")
            for q in item["questions"]:
                if len(set(q["options"])) != 3 or q["answer"] not in range(3) or not q["why"]:
                    defauts.append(f"{item['id']} : question mal formée, « {q['q']} »")
            if len({q["answer"] for q in item["questions"]}) != 3:
                defauts.append(f"{item['id']} : la bonne réponse revient à la même place")
            if genre == "co":
                inconnus = {qui for qui, _ in item["lines"]} - set(item["speakers"])
                genres = list(item["speakers"].values())
                if inconnus or len(set(genres)) != len(genres) or set(genres) - {"f", "m"}:
                    defauts.append(f"{item['id']} : locuteurs inconnus, ou deux de la même voix")
    for mot in unite["words"]:
        # La carte de révision cache la forme dans la phrase : elle doit y être, en mot entier.
        exemple = mot.get("example", {})
        if not exemple.get("fr") or not re.search(rf"\b{re.escape(exemple.get('form') or '?')}\b", exemple.get("es", "")):
            defauts.append(f"« {mot['es']} » : exemple absent, sans traduction, ou sans le mot")
    ids = [i["id"] for i in unite["co"] + unite["ce"]]
    if len(set(ids)) != len(ids):
        defauts.append("deux textes portent le même id")
    return defauts + verifier_lecons(unite)


def verifier_lecons(unite: dict) -> list[str]:
    """Les défauts du découpage : ce qu'une leçon cite existe, est traduit, et rien n'est oublié."""
    from app.missions import Mission

    lecons, defauts = unite.get("lessons") or [], []
    if not lecons:
        return []
    textes = {i["id"]: i for i in unite["co"] + unite["ce"]}
    mots, regles = [m["es"] for m in unite["words"]], [g["title"] for g in unite["grammar"]]
    cites = [m for l in lecons for m in l["words"]]
    defauts += [f"mot appris deux fois ou inconnu : « {m} »" for m in set(cites) if cites.count(m) > 1 or m not in mots]
    defauts += [f"mot dans aucune leçon : « {m} »" for m in mots if m not in cites]
    defauts += [f"règle dans aucune leçon : « {r} »" for r in regles if r not in [l["grammar"] for l in lecons]]
    if not unite.get("rescue"):
        defauts.append("il manque les phrases de secours")
    for l in lecons:
        def note(quoi, l=l):
            defauts.append(f"{l['id']} : {quoi}")
        if l["grammar"] is not None and l["grammar"] not in regles:
            note(f"règle inconnue, « {l['grammar']} »")
        if (l["co"] is None) != (l["gist"] is None):
            note("un dialogue va avec sa question générale")
        if l["co"] and len(textes[l["co"]].get("lines_fr") or []) != len(textes[l["co"]]["lines"]):
            note(f"{l['co']} mal traduit")
        if l.get("ce") and not textes[l["ce"]].get("text_fr"):
            note(f"{l['ce']} sans traduction")
        if any(n not in range(len(unite["culture"])) for n in l["culture"]):
            note("note de culture inconnue")
        for q in [*l["recognise"], *([l["gist"]] if l["gist"] else [])]:
            if len(set(q["options"])) != 3 or q["answer"] not in range(3):
                note("question mal formée")
        if len(l["recognise"]) > 2 and len({r["answer"] for r in l["recognise"]}) == 1:
            note("la bonne réponse revient à la même place")
        for c in l["writing"]["complete"]:
            if c["prompt"].count("___") != 1 or " " in c["answer"]:
                note(f"un seul mot à compléter, « {c['prompt']} »")
        mission = l["mission"]
        if mission["kind"] == "oral":
            # Le serveur refuserait la mission : mieux vaut le voir ici.
            Mission.model_validate(mission)
        elif not mission.get("model") or not mission.get("visible_fr"):
            note("mission écrite sans exemple ou sans traduction")
    finaux = {i["id"] for i in unite["co"] + unite["ce"] if i["role"] == "final"}
    if set(lecons[-1].get("test") or []) != finaux:
        defauts.append("la dernière leçon ne porte pas le test final")
    if any(set(finaux) & {l["co"], l.get("ce")} for l in lecons):
        defauts.append("un texte du test final est déjà montré dans une leçon")
    return defauts


# --- Les voix ---------------------------------------------------------------------------

class Rythme:
    """Espace les appels, tous fils confondus, pour rester sous la limite du service."""

    def __init__(self, par_minute: int):
        self.ecart, self.prochain, self.verrou = 60 / par_minute, 0.0, threading.Lock()

    def attendre(self) -> None:
        with self.verrou:
            depart = max(self.prochain, time.monotonic())
            self.prochain = depart + self.ecart
        time.sleep(max(0.0, depart - time.monotonic()))


RYTHME_VOIX = Rythme(VOIX_PAR_MINUTE)


def demander(voix: str, phrase: str) -> bytes:
    """Le WAV que rend le service de cette voix, à sa vitesse propre."""
    for attente in range(ATTENTES_QUOTA + 1):
        RYTHME_VOIX.attendre()
        reponse, champ = appeler(voix, phrase)
        if reponse.status_code != 429 or attente == ATTENTES_QUOTA:
            break
        time.sleep(20 * (attente + 1))
    if reponse.is_error:
        raise SystemExit(f"{VOIX[voix][0]} refuse la voix {voix} ({reponse.status_code}) : {reponse.text[:300]}")
    return base64.b64decode(reponse.json()[champ])


def appeler(voix: str, phrase: str):
    import httpx

    service, nom, _ = VOIX[voix]
    cle = os.environ[CLES[service]]
    if service == "mistral":
        reponse = httpx.post("https://api.mistral.ai/v1/audio/speech", timeout=60,
                             headers={"Authorization": f"Bearer {cle}"},
                             json={"model": "voxtral-mini-tts-3-1", "input": phrase, "voice_id": nom,
                                   "language": "es", "response_format": "wav"})
        champ = "audio_data"
    else:
        reponse = httpx.post("https://texttospeech.googleapis.com/v1/text:synthesize", timeout=60,
                             headers={"X-Goog-Api-Key": cle},
                             json={"input": {"text": phrase}, "voice": {"languageCode": "es-ES", "name": nom},
                                   "audioConfig": {"audioEncoding": "LINEAR16"}})
        champ = "audioContent"
    return reponse, champ


def dire(voix: str, phrase: str) -> bytes:
    """La phrase en échantillons mono 16 bits, au débit d'un A1."""
    import subprocess

    return subprocess.run(
        ["ffmpeg", "-loglevel", "error", "-i", "pipe:0", "-filter:a", f"atempo={VITESSE:.3f}",
         "-ac", "1", "-ar", str(FREQUENCE), "-f", "s16le", "pipe:1"],
        input=demander(voix, phrase), check=True, capture_output=True).stdout


def ecrire_wav(morceaux: list[bytes], chemin: Path) -> float:
    """Les répliques à la suite, une pause entre deux ; rend la durée en secondes."""
    donnees = (b"\0\0" * int(FREQUENCE * PAUSE)).join(morceaux)
    chemin.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(chemin), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(FREQUENCE)
        f.writeframes(donnees)
    return len(donnees) / 2 / FREQUENCE


def ecrire_m4a(morceau: bytes, chemin: Path) -> None:
    """Une réplique seule, au format de l'app."""
    import subprocess

    chemin.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        ["ffmpeg", "-loglevel", "error", "-y", "-f", "s16le", "-ar", str(FREQUENCE), "-ac", "1", "-i", "pipe:0",
         "-c:a", "aac", "-b:a", "64k", str(chemin)], input=morceau, check=True)


def cle_manquante(voix: str) -> str | None:
    cle = CLES[VOIX[voix][0]]
    return None if os.environ.get(cle) else cle


def comparer_voix() -> None:
    for voix in VOIX:
        if cle := cle_manquante(voix):
            print(f"voix {voix:<9} sautée : il manque {cle}")
            continue
        duree = ecrire_wav([dire(voix, p) for p in PHRASES], SORTIE / "voix" / f"{voix}.wav")
        print(f"voix {voix:<9} {duree:5.1f} s")


def dire_les_co(unite: dict, femme: str, homme: str, dossier: Path) -> None:
    for voix in (femme, homme):
        if cle := cle_manquante(voix):
            raise SystemExit(f"La voix {voix} demande sa clé : export {cle}=…")
    for item in unite["co"]:
        voix = {qui: femme if g == "f" else homme for qui, g in item["speakers"].items()}
        repliques = [dire(voix[qui], dit) for qui, dit in item["lines"]]
        duree = ecrire_wav(repliques, dossier / "co" / f"{item['id']}.wav")
        for ancien in (AUDIO / unite["id"]).glob(f"{item['id']}-*.m4a"):
            ancien.unlink()
        for n, replique in enumerate(repliques, 1):
            ecrire_m4a(replique, AUDIO / unite["id"] / f"{item['id']}-{n:02}.m4a")
        print(f"{item['id']} {duree:5.1f} s  {item['title']}")


def nom_audio(phrase: str) -> str:
    """Le fichier d'une phrase, d'après ses lettres. L'app calcule le même (`UnitAudio.name`)."""
    import unicodedata

    sans = "".join(c for c in unicodedata.normalize("NFD", phrase.lower()) if not unicodedata.combining(c))
    return "-".join(re.findall(r"[a-z0-9]+", sans))


def phrases_a_dire(unite: dict) -> list[str]:
    """Tout ce qu'une leçon fait entendre hors des dialogues, une fois chacun : mots et exemples,
    grammaire, phrases et variantes, phrases à reconnaître, textes à compléter, secours."""
    lecons = unite.get("lessons", [])
    mots = {m for l in lecons for m in l["words"]}
    textes = [t for m in unite["words"] if m["es"] in mots for t in (m["es"], m["example"]["es"])]
    textes += [x["es"] for g in unite["grammar"] if any(l["grammar"] == g["title"] for l in lecons)
               for x in g["examples"]]
    for l in lecons:
        textes += [t for p in l["phrases"] for t in (p["es"], p["swap"]["es"])]
        textes += [r["es"] for r in l["recognise"]]
        textes += [c["prompt"].replace("___", c["answer"]) for c in l["writing"]["complete"]]
        textes += [b["model"] for b in l["mission"]["boxes"]]
    textes += [r["es"] for r in unite["rescue"]] if lecons else []
    uniques = {}
    for t in textes:
        uniques.setdefault(nom_audio(t), t)
    return list(uniques.values())


def dire_les_phrases(unite: dict, voix: str) -> None:
    """Ne refait que ce qui manque : effacer un fichier le fait redire."""
    if cle := cle_manquante(voix):
        raise SystemExit(f"La voix {voix} demande sa clé : export {cle}=…")
    textes = phrases_a_dire(unite)
    dossier = AUDIO / unite["id"] / "phrases"
    manquent = [t for t in textes if not (dossier / f"{nom_audio(t)}.m4a").exists()]
    with ThreadPoolExecutor(APPELS_EN_MEME_TEMPS) as pool:
        list(pool.map(lambda t: ecrire_m4a(dire(voix, t), dossier / f"{nom_audio(t)}.m4a"), manquent))
    print(f"{len(manquent)} phrase(s) dite(s), {len(textes)} en tout")


# --- Les questions ----------------------------------------------------------------------

RYTHME = Rythme(APPELS_PAR_MINUTE)


def verifier_questions(unite: dict) -> int:
    """Avec le texte, l'IA doit trouver la bonne réponse et aucune autre. Sans le texte,
    elle ne doit pas la deviner à presque tous les coups (hasard : 1 sur 3)."""
    from pydantic import BaseModel

    from app.llm import choisir_llm

    class Justes(BaseModel):
        # Pour chaque question, les numéros de toutes les options que le texte rend vraies.
        reponses: list[list[int]]

    class Choix(BaseModel):
        # Pour chaque question, le numéro de l'option choisie.
        reponses: list[int]

    llm = choisir_llm()
    hasard = random.Random(0)
    a_revoir = 0

    def enonce(questions, ordres):
        return "\n\n".join(
            f"Question {n} : {q['q']}\n" + "\n".join(f"{k}. {q['options'][i]}" for k, i in enumerate(ordre))
            for n, (q, ordre) in enumerate(zip(questions, ordres), 1))

    for item in unite["co"] + unite["ce"]:
        questions = item["questions"]
        droit = [[0, 1, 2]] * len(questions)
        # Tirés avant les appels : le hasard reste le même d'un passage à l'autre.
        # Mêmes options pour A, B, C d'un panneau : mélangées aussi, l'ordre ne doit rien dire.
        tirages = [[hasard.sample(range(3), 3) for _ in questions] for _ in range(ESSAIS_SANS_TEXTE)]

        def deviner(ordres):
            RYTHME.attendre()
            return llm.structured([
                {"role": "system", "content": "Tu passes un examen d'espagnol, mais le texte manque. Pour chaque "
                 "question, choisis quand même l'option la plus probable : donne son numéro."},
                {"role": "user", "content": enonce(questions, ordres)}], Choix, temperature=0.7).reponses

        with ThreadPoolExecutor(APPELS_EN_MEME_TEMPS) as pool:
            sans_texte = list(pool.map(deviner, tirages))
        RYTHME.attendre()
        avec = llm.structured([
            {"role": "system", "content": "Tu relis un exercice d'espagnol. Pour chaque question, donne les "
             "numéros de TOUTES les options que le texte rend vraies (liste vide si aucune). Ne te sers que du texte."},
            {"role": "user", "content": f"Texte :\n{texte(item)}\n\n{enonce(questions, droit)}"}], Justes).reponses
        devinees = [0] * len(questions)
        for ordres, sans in zip(tirages, sans_texte):
            for n, (q, ordre) in enumerate(zip(questions, ordres)):
                devinees[n] += n < len(sans) and sans[n] in range(3) and ordre[sans[n]] == q["answer"]
        for n, q in enumerate(questions):
            trouve = n < len(avec) and avec[n] == [q["answer"]]
            devinable = devinees[n] >= DEVINEE
            a_revoir += not trouve or devinable
            print(f"{'✓' if trouve and not devinable else '✗'} {item['id']} {q['q']}"
                  + ("" if trouve else f"  avec le texte : {avec[n] if n < len(avec) else 'rien'}, attendu [{q['answer']}]")
                  + (f"  devinée {devinees[n]}/{ESSAIS_SANS_TEXTE} sans le texte" if devinable else ""), flush=True)
    return a_revoir


# --- La page de relecture ---------------------------------------------------------------

STYLE = """
body{font:17px/1.55 -apple-system,system-ui,sans-serif;max-width:720px;margin:0 auto;padding:24px 18px 80px;
background:#FBF7F0;color:#1D1A14}h1,h2{font-family:Georgia,serif}h1{margin-bottom:0}h2{margin-top:2.2em}
h3{margin:1.8em 0 .4em}.role{font-size:14px;color:#6B625A;font-weight:400}.gris{color:#6B625A}
table{border-collapse:collapse;width:100%}td{padding:5px 8px 5px 0;border-bottom:1px solid #E4DCD0;vertical-align:top}
pre{white-space:pre-wrap;font:inherit;background:#fff;border:1px solid #E4DCD0;border-radius:10px;padding:12px 14px}
summary{cursor:pointer;color:#A63F26;padding:6px 0}audio{width:100%;margin:6px 0}li{margin:.25em 0}
ol.opt{list-style:upper-alpha;margin:.2em 0}
"""


def page(unite: dict, dossier: Path) -> Path:
    e = html.escape

    def liste(elements):
        return "<ul>" + "".join(f"<li>{x}</li>" for x in elements) + "</ul>"

    def son(chemin):
        return f'<audio controls preload="none" src="{chemin}"></audio>' if (dossier / chemin).exists() else ""

    def exercice(item, oral):
        corps = f"<pre>{e(texte(item))}</pre>"
        if oral:
            corps = (son(f"co/{item['id']}.wav") or '<p class="gris">Audio pas encore fait.</p>') \
                + f"<details><summary>Voir le texte</summary>{corps}</details>"
        questions = "".join(
            f"<p><b>{n}. {e(q['q'])}</b></p><ol class=opt>" + "".join(f"<li>{e(o)}</li>" for o in q["options"])
            + f"</ol><details><summary>Réponse</summary>{'ABC'[q['answer']]}. {e(q['why'])}</details>"
            for n, q in enumerate(item["questions"], 1))
        return (f"<h3>{item['id'].upper()} · {e(item['title'])} <span class=role>({ROLES_FR[item['role']]})</span></h3>"
                + corps + questions)

    tache = unite["task"]
    morceaux = [
        f"<h1>{e(unite['title'])}</h1><p class=gris>{unite['level']} · {e(unite['theme'])}</p><p>{e(unite['can_do'])}</p>",
        "<h2>Ce qu'on apprend à dire</h2>" + liste(
            f"{e(f['fr'])} : <i>{e(' '.join(f['es']))}</i>" for f in unite["functions"]),
        "<h2>À comprendre quand on te le dit</h2>" + liste(
            f"<i>{e(x['es'])}</i> {e(x['fr'])}" for x in unite["to_recognise"]),
        f"<h2>{len(unite['words'])} mots</h2><table>" + "".join(
            f"<tr><td><b>{e(m['es'])}</b></td><td>{e(m['fr'])}"
            + (f"<br><span class=gris>{e(m['note'])}</span>" if "note" in m else "")
            + f"<br><i>{e(m['example']['es'])}</i> <span class=gris>{e(m['example']['fr'])}</span></td></tr>"
            for m in unite["words"]) + "</table>",
        "<h2>Grammaire</h2>" + "".join(
            f"<h3>{e(g['title'])}</h3>" + liste(map(e, g["lines"]))
            + liste(f"<i>{e(x['es'])}</i> {e(x['fr'])}" for x in g["examples"]) for g in unite["grammar"]),
        "<h2>Compréhension orale</h2>" + "".join(exercice(i, True) for i in unite["co"]),
        "<h2>Compréhension écrite</h2>" + "".join(exercice(i, False) for i in unite["ce"]),
        "<h2>Culture</h2>" + liste(map(e, unite["culture"])),
        f"<h2>La tâche finale</h2><p>{e(tache['can_do'])}</p><p>{e(tache['brief'])}</p>"
        f"<details><summary>Ce que l'IA sait (tu ne le verras pas dans l'app)</summary><p>{e(tache['scene'])}</p>"
        + liste(map(e, tache["obstacles"])) + f"<p>Réussi si : {e(tache['success'])}</p></details>",
    ]
    dossier.mkdir(parents=True, exist_ok=True)
    chemin = dossier / "index.html"
    chemin.write_text(
        f'<!DOCTYPE html><html lang="fr"><meta charset="utf-8"><meta name="viewport" content="width=device-width">'
        f"<title>{e(unite['title'])}</title><style>{STYLE}</style>{''.join(morceaux)}</html>", encoding="utf-8")
    return chemin


def main() -> None:
    options = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    options.add_argument("unites", nargs="*", help="les noms des fichiers, sans .json ; toutes par défaut")
    options.add_argument("--voix", action="store_true", help="comparer les voix candidates")
    options.add_argument("--audio", action="store_true", help="dire les CO")
    options.add_argument("--phrases", action="store_true", help="dire les mots et les phrases des leçons")
    options.add_argument("--femme", choices=[v for v in VOIX if VOIX[v][2] == "f"], default="kore")
    options.add_argument("--homme", choices=[v for v in VOIX if VOIX[v][2] == "m"], default="charon")
    options.add_argument("--questions", action="store_true", help="faire répondre l'IA")
    choix = options.parse_args()

    unites = lire_unites(choix.unites)
    defauts = [f"{u['id']} : {d}" for u in unites for d in verifier(u)]
    if defauts:
        raise SystemExit("À corriger :\n- " + "\n- ".join(defauts))
    if choix.voix:
        comparer_voix()
    a_revoir = 0
    for unite in unites:
        print(f"\n{unite['number']}. {unite['title']}")
        dossier = SORTIE / unite["id"]
        if choix.audio:
            dire_les_co(unite, choix.femme, choix.homme, dossier)
        if choix.phrases:
            dire_les_phrases(unite, choix.femme)
        if choix.questions:
            a_revoir += verifier_questions(unite)
        print(f"Page de relecture : {page(unite, dossier)}")
    if choix.questions:
        print(f"\n{a_revoir} question(s) à revoir.")


if __name__ == "__main__":
    main()
