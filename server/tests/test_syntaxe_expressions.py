"""Le chantier 4 : la syntaxe d'un texte (le vrai parseur, sauté sans spaCy), ses plafonds
par niveau, les expressions de plusieurs mots, et la réécriture qui en tient compte."""

import pytest
from app.conversation import a_changer, ameliorer, mesurer, style
from app.langue import Couverture, Langue, Mot
from app.langue.analyse import installe
from app.langue.expressions import charger, lire, regrouper, trouver
from app.langue.syntaxe import PLAFONDS, PhraseMesuree, decouper, hors_plafond, regle


@pytest.fixture(scope="module")
def spacy_es():
    if not installe():
        pytest.skip("es_core_news_lg n'est pas installé")
    from app.langue.analyse import Spacy
    return Spacy()


# --- La syntaxe ----------------------------------------------------------------------------

@pytest.mark.parametrize("phrase, subordonnees, profondeur", [
    ("Me llamo Ana.", 0, 0),
    ("Quiero comer porque tengo hambre.", 1, 1),
    ("Antes de salir, cierra la puerta.", 0, 0),
    ("Mi hermano es más alto que yo.", 0, 0),
    ("Creo que va a llover.", 1, 1),
    ("Cuando llegué a casa, vi que la puerta estaba abierta.", 2, 1),
    ("Creo que dijo que vendría mañana.", 2, 2),
])
def test_subordonnees(spacy_es, phrase, subordonnees, profondeur):
    [mesure] = spacy_es.syntaxe(phrase)
    assert (mesure.subordonnees, mesure.profondeur) == (subordonnees, profondeur)


def test_une_mesure_par_phrase_et_les_mots_comptes(spacy_es):
    mesures = spacy_es.syntaxe("Hola, me llamo Ana. ¿Y tú? Vivo en Madrid desde 2019.")
    assert [m.mots for m in mesures] == [4, 2, 4]


def test_decouper():
    assert decouper("¡Qué bien que estés bien!\n¿Qué tal el día hasta ahora?") == [
        "¡Qué bien que estés bien!", "¿Qué tal el día hasta ahora?"]
    assert decouper("Me dijo: «¡Vamos!» Y se fue. Bueno… ya está\n\nVale") == [
        "Me dijo: «¡Vamos!»", "Y se fue.", "Bueno…", "ya está", "Vale"]
    assert decouper("Cuesta 3.50 euros.") == ["Cuesta 3.50 euros."]
    assert decouper("  \n ") == []


def test_le_parseur_ne_colle_plus_les_questions(spacy_es):
    # Deux répliques de Mistral qu'il mesurait en une seule phrase (essai du 2026-12-16).
    mesures = spacy_es.syntaxe("¡Qué bien que estés bien!\n¿Qué tal el día hasta ahora?")
    assert [m.mots for m in mesures] == [5, 6]
    mesures = spacy_es.syntaxe("¿Y qué tal la oficina? ¿Es moderna o antigua?\n\n"
                               "¿Qué haces exactamente cuando trabajas?")
    assert len(mesures) == 3 and max(m.subordonnees for m in mesures) <= 1
    assert hors_plafond(mesures, "A1") == []


def plafond(mots, subordonnees):
    return PhraseMesuree(texte=f"{mots}/{subordonnees}", mots=mots, subordonnees=subordonnees,
                         profondeur=min(subordonnees, 1))


def test_hors_plafond():
    mesures = [plafond(8, 0), plafond(9, 0), plafond(5, 1)]
    assert [m.texte for m in hors_plafond(mesures, "A0")] == ["9/0", "5/1"]
    assert hors_plafond(mesures, "A2") == []
    assert hors_plafond([plafond(60, 5)], "C1") == [] and hors_plafond([plafond(60, 5)], None) == []
    # B2 laisse passer 3 subordonnées (« Claro, si pensabas que sería más corto, es normal
    # que te molestara »), pas 4.
    assert [m.texte for m in hors_plafond([plafond(14, 3), plafond(14, 4)], "B2")] == ["14/4"]


def test_les_plafonds_montent_avec_le_niveau():
    niveaux = ["A0", "A1", "A2", "B1", "B2"]
    assert list(PLAFONDS) == niveaux
    for avant, apres in zip(niveaux, niveaux[1:]):
        assert PLAFONDS[avant].mots < PLAFONDS[apres].mots
        assert PLAFONDS[avant].subordonnees <= PLAFONDS[apres].subordonnees


def test_la_regle_est_dans_la_consigne():
    assert "8 palabras como máximo" in regle("A0") and "sin oraciones subordinadas" in regle("A0")
    assert "una oración subordinada como mucho" in regle("A1")
    assert regle("C1") is None
    assert "12 palabras como máximo" in style("A1") and style("C2") == style("C1")


# --- Les expressions ---------------------------------------------------------------------

def mots(*paires):
    return [Mot(forme=f, lemme=l) for f, l in paires]


def test_lire():
    e = lire("darse cuenta")
    assert e.cle == "darse cuenta" and [(x.texte, x.verbe) for x in e.elements] == [("dar", True), ("cuenta", False)]
    e = lire("volver a + inf")
    assert e.cle == "volver a" and e.infinitif_apres
    assert [x.verbe for x in lire("a lo mejor").elements] == [False, False, False]
    assert lire("irse a la cama").elements[0].texte == "ir"


def test_la_liste_se_lit_et_n_a_pas_de_doublon():
    liste = charger()
    assert len(liste) >= 250
    assert len({e.cle for e in liste}) == len(liste)
    assert all(len(e.elements) >= 2 for e in liste)


def test_le_verbe_a_toutes_ses_formes_et_un_intensif_peut_suivre():
    liste = [lire("echar de menos")]
    texte = mots(("te", "tú"), ("echo", "echar"), ("mucho", "mucho"), ("de", "de"), ("menos", "menos"))
    [(debut, fin, e)] = trouver(texte, liste)
    assert (debut, fin, e.cle) == (1, 5, "echar de menos")
    regroupe = regrouper(texte, liste)
    assert [m.lemme for m in regroupe] == ["tú", "echar de menos"]
    assert regroupe[1].forme == "echo mucho de menos"


def test_devant_un_infinitif_seulement():
    liste = [lire("volver a + inf")]
    assert trouver(mots(("vuelvo", "volver"), ("a", "a"), ("casa", "casa")), liste) == []
    assert trouver(mots(("vuelvo", "volver"), ("a", "a"), ("leer", "leer")), liste)


def test_la_plus_longue_gagne_et_l_accord():
    liste = [lire("tener que"), lire("tener que ver con"), lire("estar harto de")]
    texte = mots(("tiene", "tener"), ("que", "que"), ("ver", "ver"), ("con", "con"))
    assert [e.cle for _, _, e in trouver(texte, liste)] == ["tener que ver con"]
    assert trouver(mots(("estoy", "estar"), ("hartas", "hartar"), ("de", "de")), liste)


def test_avec_spacy(spacy_es):
    regroupes = [m.lemme for m in spacy_es.mots("Ayer me di cuenta de que te echo de menos.")]
    assert "darse cuenta" in regroupes and "echar de menos" in regroupes
    # Les lemmes produits gardent les mots et l'expression.
    lemmes = spacy_es.lemmatiser("Te echo de menos.")
    assert {"echar", "menos", "echar de menos"} <= set(lemmes)


def test_une_expression_inconnue_compte_pour_un_mot(spacy_es):
    connus = {"yo", "tú", "echar", "de", "menos", "mucho"}
    c = spacy_es.couverture("Te echo de menos.", connus)
    assert c.inconnus == ["echar de menos"] and c.mots == 2
    assert spacy_es.couverture("Te echo de menos.", connus | {"echar de menos"}).taux == 1


# --- La réécriture -----------------------------------------------------------------------

class Courte(Langue):
    """Un mot par espace, tous connus ; une phrase par point, trop longue au-delà de 4 mots
    (son plafond à elle)."""
    nom = "courte"

    def mots(self, texte):
        return [Mot(forme=f, lemme=f) for f in texte.lower().split()]

    def syntaxe(self, texte):
        phrases = [p.strip() for p in texte.split(".") if p.strip()]
        return [PhraseMesuree(texte=p, mots=len(p.split()), subordonnees=0, profondeur=0) for p in phrases]

    def jauger(self, texte, connus, niveau):
        trop = tuple(m.texte for m in self.syntaxe(texte) if m.mots > 4)
        return Couverture(taux=1.0, inconnus=[], mots=len(self.mots(texte)), trop_complexes=trop)


def test_une_phrase_trop_longue_se_reecrit_meme_toute_connue():
    demandes = []

    def repondre(messages):
        demandes.append(messages)
        return "uno dos tres. cuatro cinco seis."

    mesure = mesurer("uno dos tres cuatro cinco seis.", repondre, Courte(), set(), niveau="A1")
    assert mesure.texte == "uno dos tres. cuatro cinco seis." and mesure.essais == 2
    consigne = demandes[0][0]["content"]
    assert "«uno dos tres cuatro cinco seis»" in consigne and "Divídelas" in consigne
    assert "demasiado difíciles" not in consigne


def test_moins_de_phrases_trop_complexes_l_emporte_sur_la_couverture():
    versions = {"a": Couverture(0.99, [], 10, ("x", "y")), "b": Couverture(0.9, [], 10, ()),
                "c": Couverture(1.0, [], 10, ("x",))}
    garde, couverture, essais = ameliorer("a", versions.__getitem__, lambda v, c: {"a": "b", "b": "c"}[v],
                                          seuil=0.85)
    assert garde == "b" and essais == 2


def test_a_changer():
    assert a_changer([], [], "A1") == ""
    assert "palabras son demasiado difíciles para él: perro" in a_changer(["perro"], [], "A1")
    assert "12 palabras como máximo" in a_changer([], ["una frase larga"], "A1")
