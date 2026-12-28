import Foundation
import Testing
@testable import AssimilES

@Suite("Identifiants des mots")
struct VocabItemTests {

    @Test("Un mot a un identifiant canonique, et seul celui-là se relit")
    func canonicalItem() throws {
        let item = try #require(VocabItem(lemma: "estar"))
        #expect(item.itemID().rawValue == "lexique-es:V:estar")
        #expect(VocabItem(item.itemID()) == item)
        #expect(Card.makeKey(item: item.itemID(), angle: Card.Angle.recognize) == "lexique-es:V:estar#recognize")

        #expect(VocabItem(lemma: "Estar") == nil)
        #expect(VocabItem(lemma: "") == nil)
        #expect(VocabItem(lemma: "a:b") == nil)
        #expect(VocabItem(lemma: "a#b") == nil)
        // Une expression : des mots séparés par une seule espace.
        #expect(VocabItem(lemma: "qué tal")?.itemID().rawValue == "lexique-es:V:qué tal")
        #expect(VocabItem(lemma: "qué tal")?.isExpression == true)
        #expect(VocabItem(lemma: "estar")?.isExpression == false)
        #expect(VocabItem(lemma: "qué  tal") == nil)
        #expect(VocabItem(lemma: " qué tal") == nil)
        #expect(VocabItem(lemma: "qué tal ") == nil)
        #expect(VocabItem(lemma: "qué\ttal") == nil)
        // « á » décomposé (a + accent) n'est pas la forme canonique de « á ».
        #expect(VocabItem(lemma: "ma\u{0301}s") == nil)
        #expect(VocabItem(lemma: "más") != nil)
        // Une ancienne phrase d'Assimil n'est pas un mot.
        #expect(VocabItem(try #require(ItemID("assimil-es:L012:S04"))) == nil)
    }

    @Test("La forme canonique d'un mot quelconque")
    func canonicalForm() {
        #expect(VocabItem.canonical("Fatal.") == "fatal")
        #expect(VocabItem.canonical("¡Hola!") == "hola")
        #expect(VocabItem.canonical("ma\u{0301}s") == "más")
        #expect(VocabItem.canonical("...") == nil)
        #expect(VocabItem.canonical("¿Qué   tal?") == "qué tal")
    }

    @Test("Le paquet : minuscules, chiffres, tirets, et non vide", arguments: [
        "", ":V:casa", "Lexique-ES:V:casa", "lexique es:V:casa", "lexique-es:", "lexique-es",
    ])
    func rejectsBadPack(_ raw: String) {
        #expect(ItemID(raw) == nil)
    }

    @Test("Le chemin appartient au paquet : l'identifiant ne le lit pas")
    func opaquePath() throws {
        let id = try #require(ItemID("conjugaison-es:ser:presente:1s"))
        #expect(id.pack == "conjugaison-es" && id.path == "ser:presente:1s")
        #expect(VocabItem(id) == nil)
    }
}
