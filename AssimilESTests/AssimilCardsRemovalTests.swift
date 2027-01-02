import Foundation
import SwiftData
import Testing
@testable import AssimilES

@Suite("Les cartes d'Assimil quittent la révision")
@MainActor
struct AssimilCardsRemovalTests {

    @Test("Cartes et revues d'Assimil supprimées une seule fois ; celles du lexique et l'état restent")
    func removeOnce() throws {
        let container = try Fixture.container()
        let context = container.mainContext
        let date = Fixture.date(day: 1)
        func card(_ raw: String, _ angle: String) -> Card {
            let card = Card(item: ItemID(raw)!, angle: angle, language: "es", scheduler: Card.Scheduler.fsrs, at: date)
            context.insert(card)
            context.insert(ReviewLog(cardKey: card.key, reviewedAt: date, context: ReviewLog.Context.graded, rating: 3))
            return card
        }
        _ = card("assimil-es:V:casa", Card.Angle.recognize)
        _ = card("assimil-es:V:casa", Card.Angle.recall)
        _ = card("assimil-es:L012:S04", "listen")
        let lexicon = card("\(VocabStudy.lexiconPack):V:perro", Card.Angle.recognize)
        let state = LexemeState(language: "es", lemma: "casa", rank: 100, source: "assimil", at: date)
        state.raise(to: LexemeState.Status.recalled, at: date)
        context.insert(state)
        try context.save()

        #expect(AssimilCardsRemoval.finishIfNeeded(in: context) == .finished(cards: 3, logs: 3))
        #expect(try context.fetch(FetchDescriptor<Card>()).map(\.key) == [lexicon.key])
        #expect(try context.fetch(FetchDescriptor<ReviewLog>()).map(\.cardKey) == [lexicon.key])
        #expect(try context.fetch(FetchDescriptor<LexemeState>()).first?.status == LexemeState.Status.recalled)
        #expect(AssimilCardsRemoval.finishIfNeeded(in: context) == .alreadyDone)
    }
}
