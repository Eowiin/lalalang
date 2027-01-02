import Foundation
import SwiftData
import Testing
@testable import AssimilES

@Suite("Temps d'étude")
@MainActor
struct StudyTimeTests {

    @Test("Un événement par enregistrement ; zéro seconde n'écrit rien")
    func recordWritesEvents() throws {
        let container = try Fixture.container()
        let context = container.mainContext
        let now = Fixture.date(day: 10, hour: 18, minute: 30)
        StudyTime.record(90, as: .vocab, in: context, now: now, calendar: Fixture.calendar)
        StudyTime.record(600, as: .adaptive, in: context, now: now, calendar: Fixture.calendar)
        StudyTime.record(0, as: .conversation, in: context, now: now, calendar: Fixture.calendar)

        let events = try context.fetch(FetchDescriptor<StudyEvent>())
        #expect(events.count == 2)
        let vocab = try #require(events.first { $0.activity == "vocab" })
        #expect(vocab.seconds == 90)
        #expect(vocab.courseID == nil)
        #expect(vocab.language == "es")
        #expect(vocab.startedAt == now.addingTimeInterval(-90))
        #expect(vocab.day == Fixture.calendar.startOfDay(for: now))
    }

    @Test("Le total et le temps par jour gardent les anciens événements d'Assimil")
    func totals() {
        let calendar = Fixture.calendar
        func event(_ day: Int, hour: Int, _ seconds: Double, _ activity: String) -> StudyEvent {
            let date = Fixture.date(day: day, hour: hour)
            return StudyEvent(day: calendar.startOfDay(for: date), startedAt: date, seconds: seconds,
                              language: "es", activity: activity, courseID: nil)
        }
        let events = [event(5, hour: 0, 600, "assimil.legacy"), event(5, hour: 21, 60, "vocab"),
                      event(6, hour: 8, 300, StudyEvent.Activity.assimilDaily)]
        #expect(StudyTime.total(events) == 960)
        let byDay = StudyTime.secondsByDay(events, calendar: calendar)
        #expect(byDay.count == 2)
        #expect(byDay[calendar.startOfDay(for: Fixture.date(day: 5))] == 660)
        #expect(byDay[calendar.startOfDay(for: Fixture.date(day: 6))] == 300)
        #expect(StudyTime.secondsByDay([], calendar: calendar).isEmpty)
    }
}
