import Foundation
import SwiftData
import Testing
@testable import AssimilES

@Suite("Révision du vocabulaire")
@MainActor
struct VocabStudyTests {

    /// Un lexique réduit à ces mots, chacun avec sa phrase.
    func lexicon(_ lemmas: [String]) -> LexiconWords { AbsorptionTests.lexicon(lemmas) }

    func card(_ lemma: String, _ angle: String = Card.Angle.recognize, created: Date,
              in context: ModelContext) throws -> Card {
        let new = VocabStudy.NewCard(item: try #require(VocabItem(lemma: lemma)), angle: angle)
        return VocabStudy.introduce(new, at: created, in: context)
    }

    // MARK: - Dû et nouveau

    @Test("Due : en révision, dès le matin ; en apprentissage, à la minute ; une carte orpheline, jamais")
    func due() throws {
        let container = try Fixture.container()
        let context = container.mainContext
        let morning = Fixture.date(day: 10, hour: 8)

        let tonight = try card("a", created: Fixture.date(day: 1), in: context)
        CardReview.grade(tonight, .easy, at: Fixture.date(day: 1), in: context)
        tonight.dueAt = Fixture.date(day: 10, hour: 21)
        let tomorrow = try card("b", created: Fixture.date(day: 1), in: context)
        CardReview.grade(tomorrow, .easy, at: Fixture.date(day: 1), in: context)
        tomorrow.dueAt = Fixture.date(day: 11, hour: 6)
        let learningLater = try card("c", created: morning, in: context)
        CardReview.grade(learningLater, .good, at: morning.addingTimeInterval(-60), in: context) // due dans 9 min
        let retired = try card("d", created: Fixture.date(day: 1), in: context)
        retired.isActive = false
        let assimil = Card(item: ItemID(pack: AssimilCardsRemoval.pack, path: "V:a"),
                          angle: Card.Angle.recognize, language: "es", scheduler: Card.Scheduler.fsrs,
                          at: Fixture.date(day: 1))
        // Le même mot, dans une carte d'Assimil d'avant : elle ne compte pas.
        context.insert(assimil)
        // « tal » n'a pas sa phrase dans le lexique : sa carte, due, n'a rien à montrer.
        let orphan = try card("tal", created: Fixture.date(day: 1), in: context)
        let orphanSoon = try card("tel", created: morning, in: context)
        CardReview.grade(orphanSoon, .good, at: morning.addingTimeInterval(-60), in: context)

        let cards = try context.fetch(FetchDescriptor<Card>())
        let lexicon = lexicon(["a", "b", "c", "d"])
        #expect(VocabStudy.due(cards, in: lexicon, now: morning, calendar: Fixture.calendar).map(\.key)
                == [tonight.key])
        #expect(VocabStudy.dueSoon(cards, in: lexicon, now: morning).map(\.key) == [learningLater.key])
        #expect(orphan.isActive, "écartée, pas désactivée : son mot peut revenir")
    }

    @Test("Au plus 20 nouvelles cartes par jour : celles créées aujourd'hui comptent")
    func newPerDay() throws {
        let container = try Fixture.container()
        let context = container.mainContext
        let now = Fixture.date(day: 10, hour: 18)
        for i in 0..<15 { _ = try card("hier\(i)", created: Fixture.date(day: 9, hour: 20), in: context) }
        for i in 0..<12 { _ = try card("aujourdhui\(i)", created: Fixture.date(day: 10, hour: 7), in: context) }
        let cards = try context.fetch(FetchDescriptor<Card>())
        #expect(VocabStudy.newRemaining(cards, now: now, calendar: Fixture.calendar) == 8)
        for i in 0..<10 { _ = try card("encore\(i)", created: now, in: context) }
        #expect(VocabStudy.newRemaining(try context.fetch(FetchDescriptor<Card>()), now: now,
                                        calendar: Fixture.calendar) == 0)
    }

    @Test("La carte « retrouver » n'arrive qu'une fois « reconnaître » connue ; un mot retiré ne revient pas")
    func recallUnlockAndRetire() throws {
        let container = try Fixture.container()
        let context = container.mainContext
        let lexicon = lexicon(["uno", "dos", "tres"])
        let day1 = Fixture.date(day: 1, hour: 9)
        func new() throws -> [String] {
            VocabStudy.newCards(lexicon: lexicon, cards: try context.fetch(FetchDescriptor<Card>()), limit: 10,
                                calendar: Fixture.calendar).map(\.key)
        }

        let first = try card("uno", created: day1, in: context)
        CardReview.grade(first, .good, at: day1, in: context) // en apprentissage, étape 1
        #expect(try new() == ["lexique-es:V:dos#recognize", "lexique-es:V:tres#recognize"])

        CardReview.grade(first, .good, at: day1.addingTimeInterval(600), in: context) // passe en révision
        #expect(first.isInReview)
        // Le jour même, pas encore connue : pas de carte « retrouver ».
        #expect(try !new().contains { $0.hasSuffix(Card.Angle.recall) })
        // Réussie deux jours plus tard : connue.
        CardReview.grade(first, .good, at: Fixture.date(day: 3, hour: 9), in: context)
        #expect(first.isKnown(calendar: Fixture.calendar))
        let second = try #require(VocabItem(lemma: "dos"))
        VocabStudy.retire(second, cards: try context.fetch(FetchDescriptor<Card>()), at: day1, in: context)

        #expect(try new() == ["lexique-es:V:uno#recall", "lexique-es:V:tres#recognize"])
        // Retirer crée les deux cartes, inactives : rien n'est supprimé, rien ne revient.
        let retired = try context.fetch(FetchDescriptor<Card>()).filter { $0.vocabItem == second }
        #expect(retired.count == 2 && retired.allSatisfy { !$0.isActive })
    }

    @Test("Rétention : la part des notes réussies sur les cartes du lexique, nil sans révision")
    func retention() throws {
        let container = try Fixture.container()
        let context = container.mainContext
        let start = Fixture.date(day: 1)
        let word = try card("uno", created: start, in: context)
        #expect(RevisionView.retention(logs: [], cards: [word], since: start) == nil)
        for rating in [FSRS.Rating.again, .hard, .good, .easy] {
            CardReview.grade(word, rating, at: Fixture.date(day: 2), in: context)
        }
        // Une revue d'avant la période, et celle d'une carte inconnue, ne comptent pas.
        context.insert(ReviewLog(cardKey: word.key, reviewedAt: start.addingTimeInterval(-60),
                                 context: ReviewLog.Context.graded, rating: 1))
        context.insert(ReviewLog(cardKey: "assimil-es:V:uno#recognize", reviewedAt: Fixture.date(day: 2),
                                 context: ReviewLog.Context.graded, rating: 1))
        let logs = try context.fetch(FetchDescriptor<ReviewLog>())
        #expect(RevisionView.retention(logs: logs, cards: [word], since: start) == 0.75)
    }

    // MARK: - La file d'une séance

    @Test("Séance bornée (bloc 1, étape 5a) : les cartes entamées, puis les dues, puis les nouvelles")
    func sessionLimit() throws {
        let container = try Fixture.container()
        let context = container.mainContext
        let due = try ["uno", "dos", "tres", "cuatro"].map { try card($0, created: Fixture.date(day: 1), in: context) }
        let soon = try card("revient", created: Fixture.date(day: 1), in: context)
        let new = try ["a", "b", "c"].map {
            VocabStudy.NewCard(item: try #require(VocabItem(lemma: $0)), angle: Card.Angle.recognize)
        }
        #expect(VocabSession(due: due, new: new, soon: [soon], limit: 3).remaining == 3)
        #expect(VocabSession(due: due, new: new, soon: [soon], limit: 10).remaining == 8)
        #expect(VocabSession(due: due, new: new, soon: [soon]).remaining == 8)
        let capped = VocabSession(due: due, new: new, soon: [soon], limit: 6)
        #expect(capped.waiting.count == 1 && capped.pending.count == 5)
        guard case .new = capped.pending.last else { Issue.record("la dernière est une nouvelle"); return }

        #expect(VocabSession.capped(due: 14, new: 5, limit: 10) == (10, 0))
        #expect(VocabSession.capped(due: 4, new: 20, limit: 10) == (4, 6))
        #expect(SurgeryBlockContent.reviewsDetail((14, 5)) == "10 à revoir · 9 pour les cycles suivants")
        #expect(SurgeryBlockContent.reviewsDetail((2, 1)) == "2 à revoir · 1 nouveau")
    }

    @Test("Séance : les dues puis les nouvelles ; une carte ratée revient dans la séance")
    func sessionQueue() throws {
        let container = try Fixture.container()
        let context = container.mainContext
        let now = Fixture.date(day: 10, hour: 9)
        let dueCard = try card("dû", created: Fixture.date(day: 1), in: context)
        let a = VocabStudy.NewCard(item: try #require(VocabItem(lemma: "a")), angle: Card.Angle.recognize)
        let b = VocabStudy.NewCard(item: try #require(VocabItem(lemma: "b")), angle: Card.Angle.recognize)

        var session = VocabSession(due: [dueCard], new: [a, b])
        session.advance(now: now)
        #expect(session.remaining == 3)
        guard case .card(let first) = session.current else { Issue.record("une carte due d'abord"); return }
        #expect(first === dueCard)

        // Ratée : elle revient dans une minute, après les autres s'il en reste.
        CardReview.grade(dueCard, .again, at: now, in: context)
        session.finishCurrent(with: dueCard, now: now)
        #expect(session.current?.item?.lemma == "a")
        #expect(session.remaining == 3)

        // « a » est retirée : « b » suit, puis la carte ratée, même avant son heure.
        session.drop(try #require(VocabItem(lemma: "a")))
        session.finishCurrent(with: nil, now: now)
        #expect(session.current?.item?.lemma == "b")
        session.finishCurrent(with: nil, now: now)
        #expect(session.current?.item?.lemma == "dû")
        // Notée « Facile » : partie pour des jours, la séance est finie.
        CardReview.grade(dueCard, .easy, at: now.addingTimeInterval(30), in: context)
        session.finishCurrent(with: dueCard, now: now.addingTimeInterval(30))
        #expect(session.current == nil)
        #expect(session.remaining == 0)
    }

    // MARK: - Libellés

    @Test("Les délais sous les boutons")
    func delays() {
        let now = Fixture.date(day: 1)
        #expect(VocabReviewView.delay(from: now, to: now.addingTimeInterval(60)) == "1 min")
        #expect(VocabReviewView.delay(from: now, to: now.addingTimeInterval(330)) == "6 min")
        #expect(VocabReviewView.delay(from: now, to: now.addingTimeInterval(3 * 3600)) == "3 h")
        #expect(VocabReviewView.delay(from: now, to: now.addingTimeInterval(8 * 86_400)) == "8 j")
        #expect(VocabReviewView.delay(from: now, to: now.addingTimeInterval(65 * 86_400)) == "2 mois")
        #expect(VocabReviewView.delay(from: now, to: now.addingTimeInterval(500 * 86_400)) == "1,4 an")
        #expect(TodayView.vocabDetail(due: 14, new: 20) == "14 à revoir · 20 nouveaux")
        #expect(TodayView.vocabDetail(due: 1, new: 0) == "1 à revoir")
        #expect(TodayView.vocabDetail(due: 0, new: 1) == "1 nouveau")
    }
}
