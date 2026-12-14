"""La syntaxe du bloc 2 et des répliques (chantier 4) : la longueur des phrases et leurs
subordonnées, mesurées par le parseur de spaCy (`app.langue.syntaxe`).

Trois mesures :

- `fiabilite` (par défaut, sans l'IA) : les 60 phrases de `syntaxe_phrases.json`, aux
  subordonnées comptées à la main, comparées au compte de spaCy ; et le temps que
  coûte le parseur ;
- `ia` : ce que Mistral écrit aujourd'hui, de A0 à B2, comme le serveur (`generer`,
  `mesurer`) : 3 textes du bloc 2 et 3 scènes (l'ouverture et deux tours) par niveau.
  Demande `MISTRAL_API_KEY` ; écrit `essais/sortie/syntaxe-ia.json` ;
- `textes FICHIER` : un corpus déjà gradué, `{"A1": ["texte", …], …}`.

Chaque niveau est confronté aux plafonds proposés (`PLAFONDS`) : combien de phrases les
dépassent.

    uv run python essais/syntaxe.py
    uv run python essais/syntaxe.py ia
    uv run python essais/syntaxe.py ia --niveaux A1 B1
    uv run python essais/syntaxe.py textes corpus.json
"""

from __future__ import annotations

import argparse
import json
import statistics
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.conversation import Message, Profil, messages_ouverture, messages_tour, mesurer
from app.langue.analyse import MODELE, Spacy, installe
from app.langue.syntaxe import PhraseMesuree
from app.langue.syntaxe import mesurer as mesurer_syntaxe

ICI = Path(__file__).resolve().parent
PAQUET = ICI.parents[1] / "Resources/curriculum/es"
SORTIE = ICI / "sortie"
NIVEAUX = ["A0", "A1", "A2", "B1", "B2"]

# Les plafonds proposés : (mots par phrase en moyenne, au plus, subordonnées par phrase,
# profondeur, part des phrases qui ont une subordonnée).
PLAFONDS = {
    "A0": (6, 8, 0, 0, 0.0),
    "A1": (8, 12, 1, 1, 0.2),
    "A2": (11, 16, 1, 1, 1.0),
    "B1": (14, 22, 2, 1, 1.0),
    "B2": (18, 28, 2, 2, 1.0),
}
# Les lemmes connus d'un apprenant du niveau : les premiers du lexique.
CONNUS = {"A0": 300, "A1": 600, "A2": 1500, "B1": 2800, "B2": 4200}
# Ce que dit l'apprenant aux deux tours d'une scène, à son niveau.
REPONSES = {
    "A0": ["Hola. Bien, gracias.", "Sí. Me llamo Ethan."],
    "A1": ["Sí, quiero un café, por favor.", "Vivo en Lyon, con mi familia."],
    "A2": ["Ayer fui al cine con un amigo y vimos una película muy divertida.",
           "Normalmente trabajo en casa, pero los viernes voy a la oficina."],
    "B1": ["Cuando era pequeño pasaba los veranos en casa de mis abuelos, en el campo.",
           "Me gustaría viajar más, pero ahora tengo mucho trabajo y poco tiempo."],
    "B2": ["Si hubiera sabido que el viaje iba a ser tan largo, habría llevado un libro.",
           "No creo que la ciudad haya cambiado tanto, aunque hay más turistas que antes."],
}


def charger(nom: str) -> dict:
    return json.loads((PAQUET / nom).read_text(encoding="utf-8"))


def analyseur() -> Spacy:
    if not installe():
        sys.exit(f"{MODELE} n'est pas installé (`uv sync`).")
    langue = Spacy()
    langue.nlp.enable_pipe("parser")
    langue.nlp.disable_pipe("senter")   # le parseur découpe les phrases lui-même
    return langue


# --- Fiabilité -------------------------------------------------------------------------

def fiabilite(langue: Spacy) -> None:
    phrases = json.loads((ICI / "syntaxe_phrases.json").read_text(encoding="utf-8"))["phrases"]
    justes = profondeurs = 0
    ecarts = []
    trop = peu = 0
    for p in phrases:
        mesures = mesurer_syntaxe(langue.nlp(p["es"]))
        sub = sum(m.subordonnees for m in mesures)
        prof = max((m.profondeur for m in mesures), default=0)
        justes += sub == p["sub"]
        profondeurs += prof == p["prof"]
        trop += max(0, sub - p["sub"])
        peu += max(0, p["sub"] - sub)
        if sub != p["sub"] or prof != p["prof"]:
            ecarts.append(f"  {p['sub']}/{p['prof']} attendu, {sub}/{prof} trouvé : {p['es']}")
    n = len(phrases)
    total = sum(p["sub"] for p in phrases)
    print(f"\n== Fiabilité ({n} phrases, {total} subordonnées)")
    print(f"   nombre juste : {justes}/{n} ; profondeur juste : {profondeurs}/{n}")
    print(f"   subordonnées en trop : {trop} ; manquées : {peu}")
    if ecarts:
        print("   écarts (sub/prof) :")
        print("\n".join(ecarts))

    # Le temps : un texte du bloc 2 (une centaine de mots), avec et sans parseur.
    texte = " ".join(p["es"] for p in phrases[18:30])
    mots = len(texte.split())
    for avec in (False, True):
        nlp = langue.nlp
        (nlp.enable_pipe if avec else nlp.disable_pipe)("parser")
        (nlp.disable_pipe if avec else nlp.enable_pipe)("senter")
        nlp(texte)
        debut = time.perf_counter()
        for _ in range(20):
            nlp(texte)
        ms = (time.perf_counter() - debut) / 20 * 1000
        print(f"   {mots} mots, {'avec' if avec else 'sans'} parseur : {ms:.0f} ms")


# --- Bilan d'un niveau -----------------------------------------------------------------

def bilan(niveau: str, quoi: str, mesures: list[PhraseMesuree]) -> dict:
    if not mesures:
        return {}
    mots = [m.mots for m in mesures]
    subs = [m.subordonnees for m in mesures]
    profs = [m.profondeur for m in mesures]
    avec_sub = sum(s > 0 for s in subs) / len(subs)
    resume = {"phrases": len(mesures), "mots_moyenne": round(statistics.mean(mots), 1),
              "mots_p90": sorted(mots)[int(0.9 * (len(mots) - 1))], "mots_max": max(mots),
              "part_avec_sub": round(avec_sub, 2), "sub_max": max(subs), "prof_max": max(profs)}
    ligne = (f"   {niveau} {quoi:<8} {len(mesures):>3} phrases ; mots {resume['mots_moyenne']:>4} en "
             f"moyenne, p90 {resume['mots_p90']:>2}, max {resume['mots_max']:>2} ; "
             f"{avec_sub:>4.0%} avec subordonnée, au plus {max(subs)} (profondeur {max(profs)})")
    if niveau in PLAFONDS:
        moyenne, au_plus, sub_max, prof_max, part = PLAFONDS[niveau]
        hors = [m for m in mesures if m.mots > au_plus or m.subordonnees > sub_max
                or m.profondeur > prof_max]
        resume["hors_plafond"] = len(hors)
        ligne += f"\n        hors plafond : {len(hors)}/{len(mesures)}"
        if resume["mots_moyenne"] > moyenne:
            ligne += f" ; moyenne au-dessus de {moyenne}"
        if avec_sub > part:
            ligne += f" ; {avec_sub:.0%} avec subordonnée (plafond {part:.0%})"
        for m in hors[:4]:
            ligne += f"\n          ({m.mots} mots, {m.subordonnees} sub.) {m.texte}"
    print(ligne)
    return resume


def textes(langue: Spacy, chemin: Path) -> None:
    corpus = json.loads(chemin.read_text(encoding="utf-8"))
    print(f"\n== Corpus {chemin.name}")
    for niveau, liste in corpus.items():
        mesures = [m for t in liste for m in mesurer_syntaxe(langue.nlp(t))]
        bilan(niveau, "textes", mesures)


# --- Ce que Mistral écrit --------------------------------------------------------------

def ia(langue: Spacy, niveaux: list[str], n: int) -> None:
    from app.llm import LLMIndisponible, choisir_llm
    from app.seance import InputRequest, generer

    try:
        llm = choisir_llm()
    except ValueError as erreur:
        sys.exit(str(erreur))
    lexique = charger("lexicon.json")["lemmas"]
    objectifs = charger("objectives.json")["objectives"]
    themes = charger("themes.json")["themes"]
    from app.conversation import Objectif

    def objectif(o: dict) -> Objectif:
        return Objectif(id=o["id"], titre=o["titre"], regle=o["regle"],
                        prompt_ia=o.get("prompt_ia", ""), validation=o.get("validation", ""))

    sortie: dict = {}
    print(f"\n== Ce qu'écrit {llm.nom}")
    for niveau in niveaux:
        connus = [x["lemma"] for x in lexique if x["rank"] <= CONNUS[niveau]]
        nouveaux = [x["lemma"] for x in lexique if x["rank"] > CONNUS[niveau]
                    and x["pos"] in ("NOUN", "VERB", "ADJ")][:7]
        du_niveau = [o for o in objectifs if o["niveau"] == niveau][:n]
        ecrits: list[str] = []
        repliques: list[str] = []
        for i, o in enumerate(du_niveau):
            demande = InputRequest(level=niveau, theme=themes[i * 7 % len(themes)]["es"],
                                   objective=objectif(o), known_lemmas=connus,
                                   new_lemmas=nouveaux, target_words=95)
            try:
                texte = generer(demande, lambda m, mod: llm.structured(m, mod, temperature=0.7),
                                langue, lambda m, mod: llm.structured(m, mod, temperature=0))
                ecrits.append(texte.text)
            except LLMIndisponible as erreur:
                print(f"   {niveau} texte : indisponible ({erreur})")
            profil = Profil(level=niveau, objective=objectif(o), mode="roleplay", allowed_lemmas=connus)
            historique: list[Message] = []
            try:
                reponse = llm.chat(messages_ouverture(None, profil), temperature=0.7)
                replique = mesurer(reponse, llm.chat, langue, connus, niveau).texte
                historique.append(Message(role="assistant", content=replique))
                repliques.append(replique)
                for phrase in REPONSES[niveau]:
                    reponse = llm.chat(messages_tour(historique, phrase, profil), temperature=0.7)
                    replique = mesurer(reponse, llm.chat, langue, connus, niveau).texte
                    historique += [Message(role="user", content=phrase),
                                   Message(role="assistant", content=replique)]
                    repliques.append(replique)
            except LLMIndisponible as erreur:
                print(f"   {niveau} scène : indisponible ({erreur})")
        mesures_t = [m for t in ecrits for m in mesurer_syntaxe(langue.nlp(t))]
        mesures_r = [m for r in repliques for m in mesurer_syntaxe(langue.nlp(r))]
        sortie[niveau] = {"textes": ecrits, "repliques": repliques,
                          "bilan_textes": bilan(niveau, "bloc 2", mesures_t),
                          "bilan_repliques": bilan(niveau, "répliques", mesures_r)}
    SORTIE.mkdir(exist_ok=True)
    chemin = SORTIE / "syntaxe-ia.json"
    chemin.write_text(json.dumps(sortie, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"\n   textes et répliques gardés dans {chemin}")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("mesure", nargs="?", default="fiabilite", choices=["fiabilite", "ia", "textes"])
    p.add_argument("fichier", nargs="?", type=Path, help="le corpus gradué (mesure `textes`)")
    p.add_argument("--niveaux", nargs="+", default=NIVEAUX, choices=NIVEAUX)
    p.add_argument("-n", type=int, default=3, help="objectifs par niveau (mesure `ia`)")
    args = p.parse_args()
    langue = analyseur()
    if args.mesure == "fiabilite":
        fiabilite(langue)
    elif args.mesure == "ia":
        ia(langue, args.niveaux, args.n)
    else:
        if not args.fichier:
            sys.exit("Donne le corpus : essais/syntaxe.py textes corpus.json")
        textes(langue, args.fichier)


if __name__ == "__main__":
    main()
