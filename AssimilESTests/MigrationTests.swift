import Foundation
import SwiftData
import Testing
@testable import AssimilES

@Suite("Migration des données existantes")
@MainActor
struct MigrationTests {
    @Test("Un stockage avec les cinq tables d'Assimil s'ouvre : cartes, mots, temps et série restent")
    func assimilTablesDropped() throws {
        let url = Fixture.storeURL()
        do {
            let container = try Fixture.container(at: url, models: LegacyStore.models + AssimilESApp.models)
            let context = container.mainContext
            context.insert(LegacyStore.LessonProgress(lessonNumber: 12))
            context.insert(LegacyStore.DifficultSentence(key: "L012-S03"))
            context.insert(LegacyStore.StudyDay(day: Fixture.date(day: 1)))
            context.insert(LegacyStore.DailySession(key: "U012-1"))
            context.insert(LegacyStore.CourseAnchor(key: "course"))

            let word = Card(item: try #require(VocabItem(lemma: "casa")).itemID(), angle: Card.Angle.recognize,
                            language: "es", scheduler: Card.Scheduler.fsrs, at: Fixture.date(day: 8))
            context.insert(word)
            CardReview.grade(word, .good, at: Fixture.date(day: 8), in: context)
            // La prod n'a pas encore retiré les cartes d'Assimil : le mot connu passe
            // d'abord dans le lexique, puis la carte part.
            let known = Card(item: try #require(VocabItem(lemma: "hablar")).itemID(pack: AssimilCardsRemoval.pack),
                             angle: Card.Angle.recognize, language: "es", scheduler: Card.Scheduler.fsrs,
                             at: Fixture.date(day: 1))
            known.fsrsState = FSRS.State.review.rawValue
            known.lastReviewedAt = Fixture.date(day: 4)
            context.insert(known)
            context.insert(StudyEvent(day: Fixture.calendar.startOfDay(for: Fixture.date(day: 9)),
                                      startedAt: Fixture.date(day: 9), seconds: 600, language: "es",
                                      activity: "assimil.daily", courseID: "assimil-es"))
            try context.save()
            #expect(try context.fetchCount(FetchDescriptor<LegacyStore.DailySession>()) == 1)
        }

        let current = try Fixture.container(at: url)
        let context = current.mainContext
        #expect(try context.fetchCount(FetchDescriptor<Card>()) == 2)
        #expect(try context.fetchCount(FetchDescriptor<ReviewLog>()) == 1)

        #expect(LexiconMigration.finishIfNeeded(ranks: { [:] }, in: context) == .finished(.init(created: 2, raised: 0)))
        #expect(LexemeStatusMigration.finishIfNeeded(in: context) == .finished(produced: 0, recalled: 0))
        #expect(AssimilCardsRemoval.finishIfNeeded(in: context) == .finished(cards: 1, logs: 0))

        let cards = try context.fetch(FetchDescriptor<Card>())
        #expect(cards.map(\.key) == ["lexique-es:V:casa#recognize"])
        #expect(cards.first?.reps == 1)
        let hablar = try context.fetch(FetchDescriptor<LexemeState>()).first { $0.lemma == "hablar" }
        #expect(hablar?.status == LexemeState.Status.recognized)
        let events = try context.fetch(FetchDescriptor<StudyEvent>())
        #expect(StudyTime.total(events) == 600)
        #expect(Streak.current(validatedOn: Streak.dates(sessions: [], events: events, lessons: []),
                               today: Fixture.date(day: 9, hour: 22), calendar: Fixture.calendar) == 1)
    }

    @Test("Un stockage d'avant les conversations s'ouvre, cartes intactes, et en garde une")
    func storeBeforeConversationsOpens() throws {
        let url = Fixture.storeURL()
        let previous = AssimilESApp.models.filter { ObjectIdentifier($0) != ObjectIdentifier(ConversationRecord.self) }
        #expect(previous.count == AssimilESApp.models.count - 1)

        do {
            let container = try Fixture.container(at: url, models: previous)
            let item = try #require(VocabItem(lemma: "estar")).itemID()
            container.mainContext.insert(Card(item: item, angle: Card.Angle.recognize, language: "es",
                                              scheduler: Card.Scheduler.fsrs, at: Fixture.date(day: 8)))
            try container.mainContext.save()
        }

        // Le conteneur est gardé : un contexte seul ne le retient pas.
        let current = try Fixture.container(at: url)
        let context = current.mainContext
        #expect(try context.fetch(FetchDescriptor<Card>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<ConversationRecord>()).isEmpty)

        let messages = [ConversationMessage(role: .assistant, content: "¿Qué tal?"),
                        ConversationMessage(role: .user, content: "Yo soy cansado.")]
        let record = ConversationRecord(startedAt: Fixture.date(day: 9), endedAt: Fixture.date(day: 9, hour: 21),
                                        messages: messages)
        context.insert(record)
        try context.save()
        let saved = try #require(try context.fetch(FetchDescriptor<ConversationRecord>()).first)
        #expect(saved.messages == messages)
        #expect(saved.reviewedCorrections == nil)
        saved.reviewedCorrections = [ConversationCorrection(said: "Yo soy cansado.", corrected: "Estoy cansado.",
                                                            explanation: "Un état : estar.")]
        try context.save()
        #expect(try context.fetch(FetchDescriptor<ConversationRecord>()).first?.reviewedCorrections?.count == 1)
    }

    @Test("Un stockage d'avant la prononciation s'ouvre, conversations intactes, et garde une prise")
    func storeBeforePronunciationOpens() throws {
        let url = Fixture.storeURL()
        let previous = AssimilESApp.models.filter { ObjectIdentifier($0) != ObjectIdentifier(PronunciationRecord.self) }
        #expect(previous.count == AssimilESApp.models.count - 1)

        do {
            let container = try Fixture.container(at: url, models: previous)
            container.mainContext.insert(ConversationRecord(startedAt: Fixture.date(day: 9), endedAt: Fixture.date(day: 9),
                                                            messages: [ConversationMessage(role: .user, content: "Hola")]))
            try container.mainContext.save()
        }

        let current = try Fixture.container(at: url)
        let context = current.mainContext
        #expect(try context.fetch(FetchDescriptor<ConversationRecord>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<PronunciationRecord>()).isEmpty)

        let sentence = DrillSentence(index: 1, text: "Una jarra.", audio: nil, targets: [.jota, .r])
        let fault = JudgedPhone(expected: "r", heard: "ʁ", fault: true, reason: "r", hint: false, tip: "Le r…",
                                score: nil, threshold: nil, start: 0.5, end: 0.6)
        let result = PronunciationResult(words: [JudgedWord(text: "una", fault: false, phonemes: []),
                                                 JudgedWord(text: "jarra", fault: true, phonemes: [fault])],
                                         heard: "u n a x a ʁ a", seconds: 0.2)
        context.insert(PronunciationRecord(judgedAt: Fixture.date(day: 10), sentence: sentence, attempt: 2, result: result))
        try context.save()

        let saved = try #require(try context.fetch(FetchDescriptor<PronunciationRecord>()).first)
        #expect(saved.lesson == PronunciationRecord.absorptionLesson && saved.sentence == 2 && saved.attempt == 2)
        #expect(saved.text == "Una jarra.")
        #expect(saved.faultSymbols == ["r"])
        #expect(saved.result == result)
    }
}

/// Les cinq tables d'Assimil telles que l'app les avait, sous les mêmes noms d'entité :
/// de quoi fabriquer un stockage d'avant leur retrait.
enum LegacyStore {
    static let models: [any PersistentModel.Type] = [
        LessonProgress.self, DifficultSentence.self, StudyDay.self, DailySession.self, CourseAnchor.self,
    ]

    @Model final class LessonProgress {
        #Unique<LessonProgress>([\.lessonNumber])
        var lessonNumber: Int = 0
        init(lessonNumber: Int) { self.lessonNumber = lessonNumber }
    }

    @Model final class DifficultSentence {
        #Unique<DifficultSentence>([\.key])
        var key: String = ""
        init(key: String) { self.key = key }
    }

    @Model final class StudyDay {
        #Unique<StudyDay>([\.day])
        var day: Date = Date.now
        var seconds: Double = 0
        init(day: Date) { self.day = day }
    }

    @Model final class DailySession {
        #Unique<DailySession>([\.key])
        var key: String = ""
        var completedAt: Date?
        var progressData: Data = Data()
        init(key: String) { self.key = key }
    }

    @Model final class CourseAnchor {
        #Unique<CourseAnchor>([\.key])
        var key: String = "course"
        init(key: String) { self.key = key }
    }
}
