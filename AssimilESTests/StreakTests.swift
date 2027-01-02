import Foundation
import Testing
@testable import AssimilES

@Suite("Série : les jours de séance validée")
struct StreakTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    private func day(_ offset: Int, hour: Int = 20) -> Date {
        let base = calendar.date(from: DateComponents(year: 2026, month: 10, day: 7, hour: hour))!
        return calendar.date(byAdding: .day, value: offset, to: base)!
    }

    @Test("Des jours validés d'affilée font la série, aujourd'hui compris")
    func consecutiveDays() {
        let dates = [day(0), day(-1), day(-2), day(-4)]
        #expect(Streak.current(validatedOn: dates, today: day(0, hour: 22), calendar: calendar) == 3)
    }

    @Test("La séance du jour pas encore validée ne rompt pas la série le matin")
    func todayNotYetValidated() {
        let dates = [day(-1), day(-2)]
        #expect(Streak.current(validatedOn: dates, today: day(0, hour: 8), calendar: calendar) == 2)
    }

    @Test("Un jour manqué remet la série à zéro")
    func missedDay() {
        #expect(Streak.current(validatedOn: [day(-2), day(-3)], today: day(0), calendar: calendar) == 0)
        #expect(Streak.current(validatedOn: [], today: day(0), calendar: calendar) == 0)
    }

    @Test("Les jours d'Assimil d'avant comptent encore, par leur temps d'étude ; une révision quittée en route, non")
    func assimilDaysKept() {
        func event(_ offset: Int, _ activity: String) -> StudyEvent {
            StudyEvent(day: calendar.startOfDay(for: day(offset)), startedAt: day(offset), seconds: 600,
                       language: "es", activity: activity, courseID: nil)
        }
        let session = StudySession(language: "es", day: day(0), objectiveID: nil, startedAt: day(0))
        session.completedAt = day(0)
        let unfinished = StudySession(language: "es", day: day(-3), objectiveID: nil, startedAt: day(-3))
        let dates = Streak.dates(sessions: [session, unfinished],
                                 events: [event(-1, "assimil.daily"), event(-2, "vocab")], lessons: [])
        #expect(Streak.current(validatedOn: dates, today: day(0, hour: 22), calendar: calendar) == 2)
    }

    @Test("Une étape de leçon finie compte, une étape quittée non ; les étapes d'avant comptent par l'avancement")
    func lessonSteps() {
        func event(_ offset: Int, _ activity: StudyActivity) -> StudyEvent {
            StudyEvent(day: calendar.startOfDay(for: day(offset)), startedAt: day(offset), seconds: 60,
                       language: "es", activity: activity.name, courseID: nil)
        }
        let before = UnitLessonProgress(key: "a/l1")
        before.finish(.listen, of: [.listen, .say], at: day(-2))
        let opened = UnitLessonProgress(key: "a/l2")
        opened.updatedAt = day(-3)
        let dates = Streak.dates(sessions: [], events: [event(0, .lessonDone), event(-1, .lessonDone), event(-3, .lesson)],
                                 lessons: [before, opened])
        #expect(Streak.current(validatedOn: dates, today: day(0, hour: 22), calendar: calendar) == 3)
    }

    @Test("Une révision menée au bout compte dans la série")
    func finishedReview() {
        let events = [(0, StudyActivity.vocabDone), (-1, .lessonDone), (-2, .vocab)].map { offset, activity in
            StudyEvent(day: calendar.startOfDay(for: day(offset)), startedAt: day(offset), seconds: 60,
                       language: "es", activity: activity.name, courseID: nil)
        }
        let dates = Streak.dates(sessions: [], events: events, lessons: [])
        #expect(Streak.current(validatedOn: dates, today: day(0, hour: 22), calendar: calendar) == 2)
    }
}
