"""Chaque unité du dépôt a la forme attendue (6 CO, 6 CE, 3 questions, bonne réponse)."""

import copy
import json

import pytest

from essais.unite import RACINE, lire_unites, verifier

UNITES = sorted((RACINE / "unites").glob("*/*.json"))


def lire(chemin):
    return json.loads(chemin.read_text(encoding="utf-8"))


@pytest.mark.parametrize("chemin", UNITES, ids=lambda c: c.stem)
def test_unite_bien_formee(chemin):
    assert verifier(lire(chemin)) == []


def test_numeros_et_ids_uniques():
    unites = lire_unites()
    for cle in ("number", "id"):
        assert len({u[cle] for u in unites}) == len(unites)


def test_les_defauts_sont_vus():
    unite = copy.deepcopy(lire(UNITES[0]))
    unite["co"][0]["questions"][0]["answer"] = 3
    unite["ce"].pop()
    unite["co"][1]["speakers"] = {"Camarero": "m", "Laura": "m"}
    assert len(verifier(unite)) >= 3


@pytest.mark.parametrize("exemple", [None, {"es": "Soy Ana.", "form": "hola", "fr": "Je suis Ana."},
                                     {"es": "¡Hola!", "form": "Hola", "fr": ""}])
def test_un_mot_sans_bon_exemple_est_vu(exemple):
    unite = copy.deepcopy(lire(UNITES[0]))
    unite["words"][0].pop("example")
    if exemple:
        unite["words"][0]["example"] = exemple
    assert len(verifier(unite)) == 1


def test_les_defauts_des_lecons_sont_vus():
    unite = lire(RACINE / "unites" / "a1" / "manger-dehors.json")
    unite["lessons"][0]["words"].pop()
    unite["lessons"][1]["grammar"] = "Inconnue"
    unite["lessons"][-1].pop("test")
    defauts = " ; ".join(verifier(unite))
    for quoi in ("dans aucune leçon", "règle inconnue", "test final"):
        assert quoi in defauts
