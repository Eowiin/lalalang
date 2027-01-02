import Foundation
import SwiftData
@testable import AssimilES

/// Ce que les tests partagent : un stockage isolé et des dates fixes.
enum Fixture {

    @MainActor
    static func container(at url: URL? = nil,
                          models: [any PersistentModel.Type] = AssimilESApp.models) throws -> ModelContainer {
        let schema = Schema(models)
        let configuration = url.map { ModelConfiguration(schema: schema, url: $0) }
            ?? ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    static func storeURL() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("assimil-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("test.store")
    }

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    /// Un jour de septembre 2026, heure locale de Paris.
    static func date(day: Int, hour: Int = 9, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour, minute: minute))!
    }
}
