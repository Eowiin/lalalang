import Foundation
import OSLog
import SwiftData

/// Sépare l'ancien statut « actif » de `LexemeState` en rappel et production : un mot
/// produit deux jours différents devient **produit**, les autres actifs (carte de rappel
/// connue) deviennent **rappelés**. La date reprise est `activeAt`.
///
/// La date du deuxième jour de production n'a jamais été gardée : pour un mot à la fois
/// rappelé et produit, `producedAt` est celle où il est devenu actif, la plus proche
/// qu'on ait. Une seule fois au démarrage (`DataMigration`).
@MainActor
enum LexemeStatusMigration {

    static let completionKey = "lexeme-recalled-produced"

    enum Outcome: Equatable {
        case alreadyDone
        /// Le nombre de mots qui avaient l'ancien statut.
        case finished(produced: Int, recalled: Int)
        case failed
    }

    @discardableResult
    static func finishIfNeeded(in context: ModelContext, now: Date = .now) -> Outcome {
        let key = completionKey
        do {
            let done = try context.fetchCount(FetchDescriptor<DataMigration>(predicate: #Predicate { $0.key == key }))
            if done > 0 { return .alreadyDone }
            let (produced, recalled) = try split(in: context, now: now)
            context.insert(DataMigration(key: key, completedAt: now))
            try context.save()
            log.info("lexique : \(produced) mots produits, \(recalled) rappelés, repris de l'ancien statut actif")
            return .finished(produced: produced, recalled: recalled)
        } catch {
            log.error("séparation rappel/production interrompue : \(String(describing: error), privacy: .public)")
            context.rollback()
            return .failed
        }
    }

    /// Une passe, sans inscription ni `save`.
    static func split(in context: ModelContext, now: Date = .now) throws -> (produced: Int, recalled: Int) {
        let legacy = LexemeState.Status.legacyActive
        let states = try context.fetch(FetchDescriptor<LexemeState>(predicate: #Predicate { $0.status == legacy }))
        var produced = 0, recalled = 0
        for state in states {
            let date = state.activeAt ?? state.lastProducedAt ?? now
            if state.productionDays >= LexemeState.productionDaysToProduce {
                state.status = LexemeState.Status.produced
                if state.producedAt == nil { state.producedAt = date }
                produced += 1
            } else {
                state.status = LexemeState.Status.recalled
                if state.recalledAt == nil { state.recalledAt = date }
                recalled += 1
            }
        }
        return (produced, recalled)
    }

    private static let log = Logger(subsystem: "AssimilES", category: "lexique")
}
