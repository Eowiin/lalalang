"""Les routes des leçons, sans modèle : la mission, la phrase redite, le texte."""

import json

import httpx
import pytest
from fastapi.testclient import TestClient

from app import main
from app.conversation import CorrectionEcrite
from app.ecrits import Element, Elements, Lecture, Verdict, Verdicts
from app.llm import LLMIndisponible, MistralFlash
from app.missions import CaseJugee, Jugement, Mission, mots_manquants
from app.prises import Carnet
from essais.unite import RACINE, nom_audio, phrases_a_dire

UNITE = json.loads((RACINE / "unites/a1/manger-dehors.json").read_text(encoding="utf-8"))
TEMOINS = json.loads((RACINE / "server/essais/missions_temoins.json").read_text(encoding="utf-8"))
BAR = UNITE["lessons"][0]["mission"]
ORALES = {l["id"]: l["mission"] for l in UNITE["lessons"] if l["mission"]["kind"] == "oral"} | TEMOINS


class IA:
    """L'IA des leçons : `rendus` par schéma, `phrases` pour ce qu'elle dit."""

    def __init__(self, phrases=(), **rendus):
        self.phrases, self.rendus, self.appels = list(phrases), rendus, []

    def structured(self, messages, modele, temperature=0):
        self.appels.append((modele.__name__, messages))
        rendu = self.rendus.get(modele.__name__, Jugement(cases=[]) if modele is Jugement else None)
        rendu = rendu(messages) if callable(rendu) else rendu
        if isinstance(rendu, Exception):
            raise rendu
        return rendu

    def chat(self, messages, temperature=0.7):
        self.appels.append(("chat", messages))
        return self.phrases.pop(0)


class Faux:
    def __init__(self, ia, entendu=""):
        self.lecons, self.entendu = ia, entendu

    def ecouter(self, audio, contexte=None, langue="es", vocabulaire=None):
        assert langue == "es"
        self.vocabulaire = vocabulaire
        return self.entendu

    def dire(self, texte):
        return f"m4a:{texte}".encode()


def client(ia=None, entendu=""):
    return TestClient(main.create_app(moteurs=Faux(ia, entendu), charger=False))


def remplir(*cases):
    return Jugement(cases=[CaseJugee(numero=n, preuve=v, remplie=True, valeur=v) for n, v in cases])


class Partie:
    """Une mission jouée comme le fait l'app : l'état et l'historique repartent à chaque tour."""

    def __init__(self, c, mission):
        self.c, self.mission, self.etat = c, mission, {}
        self.historique = [{"role": "assistant", "content": mission["opening"]}]

    def dire(self, texte):
        r = self.c.post("/mission/turn", data={"mission": json.dumps(self.mission), "state": json.dumps(self.etat),
                                               "history": json.dumps(self.historique), "text": texte})
        assert r.status_code == 200, r.text
        corps = r.json()
        self.etat = corps["state"]
        self.historique += [{"role": "user", "content": corps["heard"]}, {"role": "assistant", "content": corps["reply"]}]
        return corps


def test_la_mission_du_bar_se_joue_et_se_ferme_seule():
    ia = IA(Jugement=lambda m: remplir((3, "¿Cuánto es?")))
    p = Partie(client(ia), BAR)
    un = p.dire("Un té")
    assert un["filled"] == [0] and un["end"] is None and "Té, muy bien." in un["reply"]
    assert p.dire("Tortilla")["filled"] == [1]
    assert ia.appels == []  # les mots de la carte se reconnaissent sans l'IA
    fin = p.dire("¿Cuánto es?")
    assert fin["end"] == "success"
    assert fin["reply"] == "Son 6 euros. ¡Gracias! Hasta luego."


def test_l_ia_ne_parle_que_si_la_scene_n_avance_pas():
    ia = IA(phrases=["Son dos euros. ¿Qué quiere?", "No pasa nada. ¿Qué quiere?"])
    corps = Partie(client(ia), BAR).dire("No entiendo")
    assert corps["filled"] == [] and corps["reply"] == "No pasa nada. ¿Qué quiere?"  # le prix inventé est refusé
    assert corps["state"]["immobile"] == 1


@pytest.mark.parametrize("nom", ORALES)
def test_chaque_mission_orale_passe_telle_quelle(nom):
    """La forme contrôlée ne perd rien, pas même un choix sans prix (null)."""
    donnees = Mission.model_validate(ORALES[nom]).donnees()
    assert donnees == {k: v for k, v in ORALES[nom].items() if k in Mission.model_fields}


def test_une_reponse_refusee_puis_acceptee():
    p = Partie(client(IA()), TEMOINS["billete"])
    p.dire("Toledo")
    refus = p.dire("Once")
    assert refus["refused"] == 1 and "completo" in refus["reply"]
    assert p.dire("Nueve")["filled"] == [1]


@pytest.mark.parametrize("ask, attendu", [
    ("¿{others}?", "¿Diez o doce?"), ("¿A las {others}?", "¿A las diez o doce?")])
def test_la_majuscule_ne_va_qu_au_debut(ask, attendu):
    heure = {"label": "Ton heure", "hint": "Choisis.", "model": "A las nueve.", "counts": "Une heure.", "ask": "¿A qué hora?",
             "choices": {"nueve": None, "diez": None, "doce": None},
             "refuse_first": {"say": "A las {value} está completo.", "ask": ask}}
    p = Partie(client(IA()), BAR | {"boxes": [heure], "total": None})
    assert p.dire("Nueve")["reply"] == f"A las nueve está completo. {attendu}"


@pytest.mark.parametrize("change", [
    {"mission": "{}"}, {"state": '{"remplies": {"9": "x"}}'}, {"history": "[]"}, {"text": " "},
    {"history": '[{"role": "user", "content": "Hola"}]'}])
def test_un_tour_mal_forme_est_refuse(change):
    envoi = {"mission": json.dumps(BAR), "state": "{}", "text": "Un té",
             "history": json.dumps([{"role": "assistant", "content": BAR["opening"]}])} | change
    assert client(IA()).post("/mission/turn", data=envoi).status_code == 422


def test_un_tour_dit_a_la_voix_est_ecoute_et_garde(tmp_path):
    c = client(IA(Jugement=remplir((1, "Un té"))), "Un té, por favor.")
    c.app.state.prises = Carnet(tmp_path)
    r = c.post("/mission/turn", files={"audio": ("tour.m4a", b"son")}, data={
        "mission": json.dumps(BAR), "history": json.dumps([{"role": "assistant", "content": BAR["opening"]}])})
    assert r.json()["heard"] == "Un té, por favor." and r.json()["filled"] == [0]
    assert c.app.state.moteurs.vocabulaire == "Café. Té. Agua. Tortilla. Carne."
    assert json.loads((tmp_path / "entendu.json").read_text())["1"]["entendu"] == "Un té, por favor."


def test_une_ia_eteinte_se_dit():
    r = client(IA(Jugement=LLMIndisponible("Mistral répond 500."))).post("/mission/turn", data={
        "mission": json.dumps(BAR), "text": "Quiero una cosa caliente por favor",
        "history": json.dumps([{"role": "assistant", "content": BAR["opening"]}])})
    assert r.status_code == 503


def test_sans_ia_des_lecons_le_module_manque():
    assert "lessons" not in client().get("/health").json()["modules"]
    assert "lessons" in client(IA()).get("/health").json()["modules"]


@pytest.mark.parametrize("attendue, entendue, manque", [
    ("Un café con leche, por favor.", "un cafe con leche por favor", []),
    ("Una cerveza, por favor.", "Un cerveza, por favor.", ["Una"]),
    ("Es un café, no dos.", "Es un café, no 2.", []),
    ("No, gracias. ¿Cuánto es?", "Gracias.", ["No", "Cuánto", "es"])])
def test_mots_manquants(attendue, entendue, manque):
    assert mots_manquants(attendue, entendue) == manque
    r = client(IA(), entendue).post("/lesson/listen", files={"audio": ("p.m4a", b"son")}, data={"text": attendue})
    assert r.json() == {"heard": entendue, "missing": manque}


def test_rien_entendu():
    r = client(IA(), "").post("/lesson/listen", files={"audio": ("p.m4a", b"son")}, data={"text": "Hola"})
    assert r.status_code == 422


def corr(dit, corrige):
    return CorrectionEcrite(said=dit, corrected=corrige, explanation="Parce que.", category="grammaire", tag="genre",
                            severity="faute")


def test_un_texte_les_fautes_controlees_et_ce_qui_manque():
    ia = IA(Lecture=Lecture(corrections=[corr("Una té.", "Un té."), corr("Por favor.", "Por favor, señora.")]),
            Verdicts=Verdicts(verdicts=[Verdict(numero=1, raison="", fautive=True, explication_juste=False),
                                        Verdict(numero=2, raison="", fautive=False, explication_juste=True)]),
            Elements=Elements(elements=[Element(numero=1, preuve="té", present=True),
                                        Element(numero=2, preuve="", present=False)]))
    r = client(ia).post("/lesson/writing", json={"text": "Una té. Por favor.", "brief": "Commande.",
                                                 "checks": ["une boisson", "un sandwich"], "phrases": ["Un té, por favor."]})
    corps = r.json()
    assert [c["corrected"] for c in corps["corrections"]] == ["Un té."]
    assert corps["corrections"][0]["explanation"] == ""  # une explication fausse n'est pas montrée
    assert corps["corrected_text"] == "Un té. Por favor."
    assert corps["present"] == [True, False]
    assert sum(nom == "Lecture" for nom, _ in ia.appels) == 2


def test_flash_sans_temperature_et_redemande_une_fois(monkeypatch):
    monkeypatch.setattr(MistralFlash, "PAUSE", 0)
    recus = []

    def gerer(requete):
        recus.append(json.loads(requete.content))
        if len(recus) == 1:
            return httpx.Response(429)
        return httpx.Response(200, json={"choices": [{"message": {"content": [
            {"type": "thinking", "thinking": []}, {"type": "text", "text": " Vale. "}]}}]})

    flash = MistralFlash("cle", "mistral-5-flash", client=httpx.Client(
        base_url="https://mistral", transport=httpx.MockTransport(gerer)))
    assert flash.chat([{"role": "user", "content": "Hola"}]) == "Vale."
    assert len(recus) == 2 and "temperature" not in recus[0] and recus[0]["reasoning_effort"] == "low"


def test_chaque_phrase_d_une_lecon_a_son_fichier():
    textes = phrases_a_dire(UNITE)
    noms = [nom_audio(t) for t in textes]
    assert len(set(noms)) == len(noms)
    assert nom_audio("¿Cuánto es?") == "cuanto-es" and nom_audio("Mañana, señor.") == "manana-senor"
    lecon = UNITE["lessons"][0]
    for texte in [*lecon["words"], *(p["swap"]["es"] for p in lecon["phrases"])]:
        assert texte in textes
