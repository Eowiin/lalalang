import Foundation
import Testing
import UIKit
@testable import AssimilES

@Suite("Changement de jour, app ouverte")
@MainActor
struct DayClockTests {
    final class Now: @unchecked Sendable { var date = Fixture.date(day: 10, hour: 23, minute: 59) }

    @Test("Minuit publie le nouveau jour sans relancer l'app")
    func midnight() async throws {
        let now = Now()
        let center = NotificationCenter()
        let clock = DayClock(now: { now.date }, calendar: Fixture.calendar, center: center)
        #expect(clock.today == Fixture.calendar.startOfDay(for: Fixture.date(day: 10)))

        now.date = Fixture.date(day: 11, hour: 0, minute: 1)
        center.post(name: .NSCalendarDayChanged, object: nil)
        let expected = Fixture.calendar.startOfDay(for: Fixture.date(day: 11))
        for _ in 0..<100 where clock.today != expected {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(clock.today == expected)
    }

    @Test("Retour au premier plan : le jour est relu")
    func foreground() async throws {
        let now = Now()
        let center = NotificationCenter()
        let clock = DayClock(now: { now.date }, calendar: Fixture.calendar, center: center)
        now.date = Fixture.date(day: 13, hour: 7)
        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        let expected = Fixture.calendar.startOfDay(for: now.date)
        for _ in 0..<100 where clock.today != expected {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(clock.today == expected)
    }
}
