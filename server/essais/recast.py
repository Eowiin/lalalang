"""Le crosstalk par prise entière (chantier 2, 2026-12-08), avec Mistral, avant de le brancher.

En A0-A1, l'apprenant dit en français un mot qui manque ou toute une réplique (le bouton
« Le dire en français »). L'IA rend la phrase espagnole qu'il voulait dire (`es`, le
recast), et une réplique dans son rôle qui la lui donne et l'invite à la dire (`reply`).
L'apprenant la répète, et la scène reprend.

Ni Whisper ni la voix : les prises françaises sont écrites d'avance, comme Whisper les
rendrait en français imposé. Quatre scènes de jeu de rôle, des demandes de mot, des
répliques entières, des questions au partenaire, des phrases à moitié en espagnol.

À regarder, pour chaque prise :
- `es` est-il fidèle au sens (une traduction, pas une réponse) ? juste, en espagnol
  d'Espagne ? court et simple pour le niveau ? (« attendu » : ce qu'on espère à peu près)
- `es` est-il dans `reply` (sinon le serveur devra l'y ajouter) ?
- `reply` pose-t-il une question en plus de `es` ?
- après la répétition, la scène reprend-elle (l'IA répond à ce qui a été dit, sans
  reformuler encore) ?
Puis, par scène, les mots cherchés du récapitulatif : des mots ou de courtes
expressions, pas des phrases entières.

Pas de seuil de ressemblance pour reconnaître une répétition : mesuré sans l'IA, une
répétition écorchée (« Me yamo Tom ») et une autre réponse qui reprend le mot (« Sí, el
semáforo, a la derecha ») se ressemblent autant au recast (0,50). Le serveur retirera
plutôt, de la prise qui suit un recast, les lemmes du recast.

    uv run python essais/recast.py
    uv run python essais/recast.py --fois 2   # chaque scène 2 fois (stabilité)
"""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from pydantic import BaseModel  # noqa: E402

from app.conversation import (DEMANDE_PASSEE, CorrectionsCherches, Message, Objectif,  # noqa: E402
                              Profil, _a_l_oral, _pour_l_ia, consigne, messages_correction,
                              messages_tour, mots_cherches_propres)
from app.llm import LLMIndisponible, choisir_llm  # noqa: E402

PAQUET = Path(__file__).resolve().parents[2] / "Resources/curriculum/es"

# --- Ce qui sera branché, si l'essai le valide ----------------------------------------


class Recast(BaseModel):
    """La phrase que l'apprenant voulait dire, et la réplique qui la lui donne."""
    es: str
    reply: str


NOTE_RECAST = (
    "(Nota para ti, no la menciones: el estudiante no sabe decir esto en español y lo ha dicho "
    "en francés. En \"es\", escribe lo que él quería decir, en español de España, tal como lo "
    "diría él (en primera persona si habla de sí mismo): una traducción fiel, sencilla y natural "
    "para el nivel {niveau}, nunca una respuesta. Si solo pregunta cómo se dice una palabra o una "
    "expresión, \"es\" es solo esa palabra o expresión, con su artículo si es un nombre. En "
    "\"reply\", dentro de tu papel y en una o dos frases muy cortas, dale \"es\" escrito tal cual "
    "y anímale a decirlo. No hagas ninguna otra pregunta.)")


def messages_recast(historique: list[Message], francais: str, profil: Profil) -> list[dict]:
    note = NOTE_RECAST.format(niveau=profil.level)
    return ([{"role": "system", "content": consigne(profil)}]
            + [_pour_l_ia(m) for m in historique]
            + [{"role": "user", "content": DEMANDE_PASSEE.format(texte=francais) + "\n\n" + note}])


# --- Les scènes -----------------------------------------------------------------------

# Chaque prise : ce que l'apprenant dit en français, et ce qu'on attend à peu près.
SCENES = [
    ("restaurant", "A1", "obj_019", "¡Buenas noches! Bienvenido. ¿Qué va a tomar de primero?", [
        ("Je voudrais une salade et après le poisson", "Quiero una ensalada y después el pescado"),
        ("Est-ce que vous avez des plats végétariens ?", "¿Tiene platos vegetarianos?"),
        ("Sí, y también une bouteille d'eau gazeuse", "Sí, y también una botella de agua con gas"),
        ("comment on dit l'addition ?", "la cuenta"),
    ]),
    ("chemin", "A1", "obj_018", "Perdona, ¿sabes dónde está la estación de tren?", [
        ("Je ne sais pas, je ne suis pas d'ici", "No lo sé, no soy de aquí"),
        ("Ah si, c'est tout droit puis à gauche après la pharmacie",
         "Sí, está todo recto y luego a la izquierda, después de la farmacia"),
        ("feu rouge", "el semáforo"),
    ]),
    ("présentation", "A0", "obj_002", "¡Hola! ¿Cómo te llamas?", [
        ("Je m'appelle Tom, et toi ?", "Me llamo Tom, ¿y tú?"),
        ("Je viens de Lyon mais j'habite à Paris", "Soy de Lyon, pero vivo en París"),
        ("Je suis ingénieur, je travaille dans l'informatique", "Soy ingeniero, trabajo en informática"),
        ("pareil que toi", "Igual que tú"),
    ]),
    ("loisirs", "A1", "obj_014", "¿Qué te gusta hacer los fines de semana?", [
        ("J'aime faire du vélo et lire", "Me gusta montar en bici y leer"),
        ("euh j'ai pas compris la question", "No he entendido la pregunta"),
        ("comment on dit randonnée ?", "el senderismo"),
        ("Je déteste le football, c'est ennuyeux", "Odio el fútbol, es aburrido"),
    ]),
]

def objectif(identifiant: str) -> Objectif:
    tous = json.loads((PAQUET / "objectives.json").read_text(encoding="utf-8"))["objectives"]
    o = next(o for o in tous if o["id"] == identifiant)
    return Objectif(id=o["id"], titre=o["titre"], regle=o["regle"], prompt_ia=o["prompt_ia"],
                    validation=o.get("validation", ""))


def questions_en_plus(es: str, reply: str) -> int:
    return max(0, reply.count("?") - es.count("?"))


class Bilan:
    def __init__(self) -> None:
        self.prises = self.dedans = self.questions = self.longs_mots = 0
        self.durees: list[float] = []
        self.cherches_longs: list[str] = []


def jouer_scene(llm, nom: str, niveau: str, ident: str, ouverture: str,
                prises: list[tuple[str, str]], bilan: Bilan) -> None:
    profil = Profil(level=niveau, objective=objectif(ident), mode="roleplay")
    print(f"\n══ {nom} ({niveau}, {ident})\n   IA : {ouverture}")
    historique = [Message(role="assistant", content=ouverture)]
    for francais, attendu in prises:
        debut = time.perf_counter()
        recast = llm.structured(messages_recast(historique, francais, profil), Recast)
        duree = time.perf_counter() - debut
        bilan.prises += 1
        bilan.durees.append(duree)
        es, reply = recast.es.strip(), recast.reply.strip()
        dedans = _a_l_oral(es) in _a_l_oral(reply)
        bilan.dedans += dedans
        questions = questions_en_plus(es, reply)
        bilan.questions += questions > 0
        demande_de_mot = francais.startswith("comment on dit") or len(francais.split()) <= 2
        if demande_de_mot and len(es.split()) > 3:
            bilan.longs_mots += 1
        print(f"\n   FR   : {francais}")
        print(f"   es   : {es}   ({duree:.1f} s)")
        print(f"   att. : {attendu}")
        print(f"   IA   : {reply}")
        marques = []
        if not dedans:
            marques.append("es absent de reply")
        if questions:
            marques.append(f"{questions} question(s) en plus")
        if demande_de_mot and len(es.split()) > 3:
            marques.append("demande de mot rendue longue")
        if marques:
            print("   ⚠ " + " · ".join(marques))
        # La répétition, puis la scène qui reprend, comme le serveur le fera.
        historique += [Message(role="user", content=francais, ask=True),
                       Message(role="assistant", content=reply),
                       Message(role="user", content=es)]
        suite = llm.chat(messages_tour(historique[:-1], es, profil)).strip()
        print(f"   ↳ répète « {es} »\n   IA   : {suite}")
        historique.append(Message(role="assistant", content=suite))

    recap = llm.structured(messages_correction(historique, None, niveau), CorrectionsCherches)
    trouves = mots_cherches_propres(recap.searched, historique)
    print(f"\n   Mots cherchés ({len(trouves)}) :")
    for mot in trouves:
        long = len(mot.es.split()) > 3
        if long:
            bilan.cherches_longs.append(mot.es)
        print(f"   · {mot.fr!r} → {mot.es!r} (lemme {mot.lemma})" + ("   ⚠ long" if long else ""))
    for c in recap.corrections:
        print(f"   correction : {c.said!r} → {c.corrected!r}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--fois", type=int, default=1, help="nombre de passages par scène")
    args = parser.parse_args()
    llm = choisir_llm()
    print(f"\n{llm.nom}, {args.fois} passage(s)")
    bilan = Bilan()
    try:
        for _ in range(args.fois):
            for scene in SCENES:
                jouer_scene(llm, *scene, bilan)
    except LLMIndisponible as erreur:
        sys.exit(f"L'IA ne répond pas : {erreur}")
    durees = sorted(bilan.durees)
    print(f"\nBilan sur {bilan.prises} prises : es dans reply {bilan.dedans}/{bilan.prises} · "
          f"question en plus {bilan.questions} · demande de mot rendue longue {bilan.longs_mots} · "
          f"mots cherchés longs {len(bilan.cherches_longs)} · "
          f"temps médian {durees[len(durees) // 2]:.1f} s, max {durees[-1]:.1f} s")


if __name__ == "__main__":
    main()
