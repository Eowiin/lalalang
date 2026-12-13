import Foundation
import Testing
@testable import AssimilES

private func fault(_ said: String, _ severity: ConversationCorrection.Severity?, tag: String? = nil) -> ConversationCorrection {
    ConversationCorrection(said: said, corrected: said + " (corrigé)", explanation: "", category: .grammar,
                           tag: tag ?? said, severity: severity)
}

@Suite("Récapitulatif : les corrections les plus graves d'abord, le reste replié")
struct CorrectionPriorityTests {

    @Test("Rangées par gravité, trois au plus, le reste replié")
    func rankAndFold() {
        let priority = CorrectionPriority([
            fault("a", .detail), fault("b", .fault), fault("c", .objective),
            fault("d", .comprehension), fault("e", .fault), fault("f", .detail),
        ])
        #expect(priority.shown.map(\.said) == ["d", "c", "b"])
        #expect(priority.folded.map(\.said) == ["e", "a", "f"])
        #expect(!priority.foldedAreDetails)
        #expect(ConversationRecapView.title(priority) == "3 phrases à reprendre en priorité")
        #expect(ConversationRecapView.foldedLabel(priority) == "3 autres corrections")
    }

    @Test("Pas de détail montré s'il reste mieux ; des détails seuls, montrés quand même")
    func detailsOnlyWhenNothingElse() {
        let mixed = CorrectionPriority([fault("a", .detail), fault("b", .fault), fault("c", .detail)])
        #expect(mixed.shown.map(\.said) == ["b"])
        #expect(mixed.foldedAreDetails)
        #expect(ConversationRecapView.title(mixed) == "Une phrase à reprendre en priorité")
        #expect(ConversationRecapView.foldedLabel(mixed) == "2 détails")

        let details = CorrectionPriority([fault("a", .detail), fault("b", .detail)])
        #expect(details.shown.map(\.said) == ["a", "b"])
        #expect(details.folded.isEmpty)
        #expect(ConversationRecapView.title(details) == "2 phrases à reprendre")
        #expect(ConversationRecapView.foldedLabel(details) == nil)
    }

    @Test("Un seul par point : le deuxième ser/estar est replié")
    func onePerTag() {
        let priority = CorrectionPriority([
            fault("Soy cansado", .fault, tag: "ser/estar"), fault("Es enferma", .fault, tag: "Ser / Estar"),
            fault("Gracias para", .fault, tag: "por/para"), fault("Sin point", .fault, tag: ""),
        ])
        #expect(priority.shown.map(\.said) == ["Soy cansado", "Gracias para", "Sin point"])
        #expect(priority.folded.map(\.said) == ["Es enferma"])
    }

    @Test("À gravité égale, la faute qui revient passe devant")
    func recurringFirst() {
        let day = { (n: Double) in Date(timeIntervalSince1970: 1_800_000_000 + n * 86_400) }
        let earlier = ErrorPatterns(productions: [
            .init(date: day(1), kind: .conversation, corrections: [fault("x", .fault, tag: "gustar")]),
            .init(date: day(2), kind: .writing, corrections: [fault("y", .fault, tag: "gustar")]),
        ])
        let priority = CorrectionPriority([
            fault("a", .fault, tag: "por/para"), fault("b", .fault, tag: "ser/estar"),
            fault("c", .fault, tag: "accord"), fault("Me gusta los perros", .fault, tag: "gustar"),
            fault("d", .comprehension, tag: "faux ami"),
        ], earlier: earlier)
        #expect(priority.shown.map(\.said) == ["d", "Me gusta los perros", "a"])
    }

    @Test("Des corrections d'avant la gravité : toutes montrées, dans l'ordre")
    func legacyShowsEverything() {
        let corrections = (1...5).map { fault("p\($0)", nil) }
        let priority = CorrectionPriority(corrections)
        #expect(priority.shown == corrections)
        #expect(priority.folded.isEmpty)
        #expect(ConversationRecapView.title(priority) == "5 phrases à reprendre")
    }

    @Test("La gravité se lit, se garde, et une inconnue ne perd pas la correction")
    func decoding() throws {
        let json = Data("""
        [{"said": "a", "corrected": "b", "explanation": "c", "severity": "objectif"},
         {"said": "d", "corrected": "e", "explanation": "f", "severity": "grave"},
         {"said": "g", "corrected": "h", "explanation": "i"}]
        """.utf8)
        let corrections = try JSONDecoder().decode([ConversationCorrection].self, from: json)
        #expect(corrections.map(\.severity) == [.objective, nil, nil])
        let again = try JSONDecoder().decode([ConversationCorrection].self, from: JSONEncoder().encode(corrections))
        #expect(again == corrections)
    }
}
