import Foundation
import OSLog
import SwiftData

/// Les cartes d'Assimil quittent la révision (2026-12-16) : l'app n'embarque plus ses
/// contenus, et ses cartes (phrases marquées, mots du livre) ne peuvent plus être
/// montrées. Elles sont supprimées avec leur journal, une seule fois au démarrage
/// (`DataMigration`). Ce qu'elles avaient appris au lexique adaptatif reste : la reprise
/// d'Assimil (`LexiconMigration`) l'a déjà inscrit dans `LexemeState`, qui ne bouge pas.
@MainActor
enum AssimilCardsRemoval {

    static let completionKey = "assimil-cards-removed"
    /// Le paquet des cartes d'Assimil, tel qu'il est écrit dans les stockages d'avant.
    static let pack = "assimil-es"

    enum Outcome: Equatable {
        case alreadyDone
        case finished(cards: Int, logs: Int)
        case failed
    }

    @discardableResult
    static func finishIfNeeded(in context: ModelContext, now: Date = .now) -> Outcome {
        let key = completionKey
        do {
            let done = try context.fetchCount(FetchDescriptor<DataMigration>(predicate: #Predicate { $0.key == key }))
            if done > 0 { return .alreadyDone }
            let (cards, logs) = try remove(in: context)
            context.insert(DataMigration(key: key, completedAt: now))
            try context.save()
            log.info("Assimil : \(cards) cartes et \(logs) revues supprimées")
            return .finished(cards: cards, logs: logs)
        } catch {
            log.error("suppression des cartes Assimil interrompue : \(String(describing: error), privacy: .public)")
            context.rollback()
            return .failed
        }
    }

    /// Une passe, sans inscription ni `save`. Une carte d'Assimil a un `itemID` du paquet
    /// `assimil-es` (« assimil-es:L012:S04 », « assimil-es:V:casa ») ; son journal, une
    /// `cardKey` qui commence de même.
    static func remove(in context: ModelContext) throws -> (cards: Int, logs: Int) {
        let prefix = pack + ":"
        let cards = try context.fetch(FetchDescriptor<Card>(predicate: #Predicate { $0.itemID.starts(with: prefix) }))
        let logs = try context.fetch(FetchDescriptor<ReviewLog>(predicate: #Predicate { $0.cardKey.starts(with: prefix) }))
        cards.forEach(context.delete)
        logs.forEach(context.delete)
        return (cards.count, logs.count)
    }

    private static let log = Logger(subsystem: "AssimilES", category: "lexique")
}
