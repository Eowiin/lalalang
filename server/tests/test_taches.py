"""Chantier 5 : la tâche « je peux… » dans la consigne du jeu de rôle, et son issue au
récapitulatif. Sans clé Mistral : le faux de `test_conversation`."""

import json
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from test_conversation import Faux

from app import main
from app.conversation import (CLORE_SI_ACCORD, CONSIGNE_MODELE, EN_SCENE, ENTRE_AMIS, FIN_DE_SCENE, FIN_DE_TACHE,
                              OUVERTURE_ROLEPLAY, QUESTION_A_LA_FIN, TU, USTED, Constats, Message,
                              Objectif, Profil, Tache, consigne, messages_juge_tache,
                              messages_ouverture, messages_tour, note_du_tour)
from app.llm import LLMIndisponible

TASKS = Path(__file__).resolve().parents[2] / "Resources/curriculum/es/tasks.json"

MEDECIN = {
    "id": "task_a2_medecin", "level": "A2",
    "can_do": "Je peux prendre un rendez-vous chez le médecin et me mettre d'accord sur une heure.",
    "scene": "Tu es la secrétaire d'un cabinet médical à Madrid.",
    "obstacle": "Demain matin est complet.",
    "success": "Un rendez-vous précis est fixé.",
    "formal": True,
}
OBJECTIF = Objectif(id="obj_031", titre="Le futur proche", regle="ir a + infinitif",
                    prompt_ia="Tu es un ami qui prépare le week-end.")

HISTOIRE = [
    {"role": "assistant", "content": "Consulta del doctor Ruiz, ¿dígame?"},
    {"role": "user", "content": "Quiero una cita mañana por la mañana."},
    {"role": "assistant", "content": "Mañana por la mañana está completo. ¿Qué le pasa?"},
    {"role": "user", "content": "¿Cómo se dit « j'ai mal à la gorge » ?", "ask": True,
     "recast": "Me duele la garganta"},
    {"role": "user", "content": "Me duele la garganta. ¿Y por la tarde?"},
]


def profil(**champs) -> Profil:
    return Profil(level="A2", mode="roleplay", task=Tache(**MEDECIN), **champs)


# --- La consigne -------------------------------------------------------------------

def test_les_lignes_remplacees_sont_bien_dans_le_modele():
    # Si le modèle de consigne change, le remplacement ne doit pas se perdre en silence.
    assert ENTRE_AMIS in CONSIGNE_MODELE and QUESTION_A_LA_FIN in CONSIGNE_MODELE


def test_la_consigne_porte_la_scene_le_but_et_l_obstacle():
    texte = consigne(profil())
    for morceau in (MEDECIN["scene"], MEDECIN["can_do"], MEDECIN["obstacle"],
                    "nunca a la primera petición"):
        assert morceau in texte
    # Le juge seul lit la réussite.
    assert MEDECIN["success"] not in texte


def test_la_tache_clot_la_scene_au_lieu_de_finir_sur_une_question():
    texte = consigne(profil())
    assert FIN_DE_TACHE in texte and QUESTION_A_LA_FIN not in texte
    assert EN_SCENE in texte and ENTRE_AMIS not in texte


def test_un_role_formel_vouvoie_un_autre_tutoie():
    assert USTED in consigne(profil()) and TU not in consigne(profil())
    familier = Profil(level="A2", mode="roleplay", task=Tache(**{**MEDECIN, "formal": False}))
    assert TU in consigne(familier) and USTED not in consigne(familier)


def test_la_tache_remplace_le_scenario_de_l_objectif_qui_reste_un_moyen():
    texte = consigne(profil(objective=OBJECTIF))
    assert OBJECTIF.prompt_ia not in texte
    assert "El objetivo de hoy es este punto: «Le futur proche" in texte
    # La note du tour l'amène, sans rouvrir une scène close.
    note = note_du_tour(profil(objective=OBJECTIF), 0)
    assert "si la escena sigue abierta, termina con una pregunta" in note
    assert "Le futur proche" in note


def test_l_ouverture_et_la_fin_d_une_tache():
    assert OUVERTURE_ROLEPLAY in messages_ouverture(None, profil())[1]["content"]
    historique = [Message(**m) for m in HISTOIRE[:3]]
    assert messages_tour(historique, "Vale, adiós.", profil(), fin=True)[-1]["content"].endswith(FIN_DE_SCENE)


def test_chaque_tour_d_une_tache_rappelle_de_clore_sur_un_accord():
    historique = [Message(**m) for m in HISTOIRE[:3]]
    dernier = messages_tour(historique, "Vale, a las cinco.", profil(objective=OBJECTIF))[-1]["content"]
    assert dernier.endswith(CLORE_SI_ACCORD)
    # Avec la note de l'objectif, quand elle tombe : les deux.
    premier = messages_tour([], "Hola.", profil(objective=OBJECTIF))[-1]["content"]
    assert "Le futur proche" in premier and premier.endswith(CLORE_SI_ACCORD)
    # Sans tâche, rien ; à la fin, la fin de scène seule.
    assert CLORE_SI_ACCORD not in messages_tour(historique, "Vale.", Profil(level="A2"))[-1]["content"]
    assert CLORE_SI_ACCORD not in messages_tour(historique, "Vale.", profil(), fin=True)[-1]["content"]


def test_la_replique_perd_ses_asterisques(faux):
    faux.repliques = ["Buenos días. ¿Qué horario tiene disponible *usted*?"]
    client = TestClient(main.create_app(moteurs=faux, charger=False))
    corps = client.post("/conversation/start", json={"profile": profil().model_dump()}).json()
    assert corps["reply"] == "Buenos días. ¿Qué horario tiene disponible usted?"


def test_sans_tache_la_consigne_ne_change_pas():
    sans = Profil(level="A2", mode="roleplay", objective=OBJECTIF)
    texte = consigne(sans)
    assert OBJECTIF.prompt_ia in texte
    assert ENTRE_AMIS in texte and QUESTION_A_LA_FIN in texte and USTED not in texte
    # Une tâche hors du jeu de rôle n'est pas jouée.
    assert MEDECIN["scene"] not in consigne(Profil(level="A2", task=Tache(**MEDECIN)))


# --- L'issue -----------------------------------------------------------------------

@pytest.mark.parametrize("but, porte, renonce, compris, issue", [
    (True, True, False, True, "reussie"),
    (True, False, False, True, "partielle"),
    (False, True, False, True, "partielle"),
    (False, True, True, True, "ratee"),
    (False, True, False, False, "ratee"),
])
def test_l_issue_se_deduit_des_constats(but, porte, renonce, compris, issue):
    constats = Constats(but_atteint=but, porte_par_l_apprenant=porte, renonce=renonce,
                        compris=compris, raison="…")
    assert constats.issue == issue
    assert constats.reussie == (issue == "reussie")


def test_le_juge_lit_la_tache_et_la_conversation_sans_les_demandes():
    systeme, dialogue = messages_juge_tache(Tache(**MEDECIN), [Message(**m) for m in HISTOIRE], "A2")
    for morceau in (MEDECIN["can_do"], MEDECIN["scene"], MEDECIN["success"], "niveau A2"):
        assert morceau in systeme["content"]
    assert dialogue["content"] == ("Partenaire : Consulta del doctor Ruiz, ¿dígame?\n"
                                   "Apprenant : Quiero una cita mañana por la mañana.\n"
                                   "Partenaire : Mañana por la mañana está completo. ¿Qué le pasa?\n"
                                   "Apprenant : Me duele la garganta. ¿Y por la tarde?")


@pytest.fixture
def faux():
    return Faux()


@pytest.fixture
def client(faux):
    return TestClient(main.create_app(moteurs=faux, charger=False))


def test_review_rend_l_issue_de_la_tache(client, faux):
    corps = client.post("/conversation/review",
                        json={"history": HISTOIRE, "level": "A2", "task": MEDECIN}).json()
    assert corps["task_outcome"] == {"task_id": "task_a2_medecin", "achieved": True,
                                     "reason": "Tu as obtenu un rendez-vous précis en expliquant ton problème."}
    assert len(faux.demandes_tache) == 1
    # Les corrections sont toujours là.
    assert [c["said"] for c in corps["corrections"]] == ["Yo soy cansado"]


def test_review_pas_encore_quand_le_partenaire_a_tout_fait(client, faux):
    faux.constats = Constats(but_atteint=True, porte_par_l_apprenant=False, renonce=False,
                             compris=True, raison="La secrétaire a tout proposé à ta place.")
    corps = client.post("/conversation/review", json={"history": HISTOIRE, "task": MEDECIN}).json()
    assert corps["task_outcome"]["achieved"] is False
    assert corps["task_outcome"]["reason"] == "La secrétaire a tout proposé à ta place."


def test_review_sans_tache_pas_d_issue(client, faux):
    corps = client.post("/conversation/review", json={"history": HISTOIRE}).json()
    assert corps["task_outcome"] is None and faux.demandes_tache == []


def test_review_le_juge_en_panne_n_empeche_pas_les_corrections(client, faux):
    faux.constats = LLMIndisponible("Mistral ne répond pas")
    reponse = client.post("/conversation/review", json={"history": HISTOIRE, "task": MEDECIN})
    assert reponse.status_code == 200
    corps = reponse.json()
    assert corps["task_outcome"] is None and corps["corrections"]


def test_review_sans_phrase_de_l_apprenant_pas_encore_sans_appel(client, faux):
    corps = client.post("/conversation/review", json={"history": HISTOIRE[:1], "task": MEDECIN}).json()
    assert corps["task_outcome"]["achieved"] is False
    assert faux.demandes_tache == []


# --- Le paquet ---------------------------------------------------------------------

def test_chaque_tache_du_paquet_se_lit():
    # L'app envoie la tâche avec un seul de ses obstacles : chacun doit passer.
    paquet = json.loads(TASKS.read_text())["tasks"]
    assert len(paquet) == 24
    for t in paquet:
        assert "formal" in t and t["brief"] and len(t["obstacles"]) == 2
        champs = {k: v for k, v in t.items() if k not in ("obstacles", "brief", "objectives")}
        for obstacle in t["obstacles"]:
            Tache(**champs, obstacle=obstacle)
