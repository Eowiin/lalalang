import Foundation
import SwiftData

/// Le niveau de l'apprenant (`docs/moteur-adaptatif.md`, étape 5b) : celui de son objectif
/// actif, sinon celui du dernier placement validé.
///
/// Depuis la 5a, un cycle peut reprendre un objectif d'un niveau plus bas. L'IA, le texte
/// du bloc 2, les amorces et la longueur de l'écrit se règlent sur l'apprenant, pas sur
/// l'objectif repris : un apprenant B1 qui revoit un point A1 ne redevient pas débutant.
@MainActor
enum LearnerLevel {

    static func current(pack: CurriculumPack, in context: ModelContext) -> String? {
        let language = pack.language
        let active = ObjectiveProgress.Status.active
        let progresses = (try? context.fetch(FetchDescriptor<ObjectiveProgress>(
            predicate: #Predicate { $0.status == active }))) ?? []
        let ids = Set(progresses.filter { $0.language == language }.map(\.objectiveID))
        // Dans l'ordre du parcours : s'il y en avait deux, le premier.
        if let objective = pack.objectives.first(where: { ids.contains($0.id) }) { return objective.level }
        return PlacementStore.latestCompleted(language: language, in: context)?.level
    }

    /// A0 et A1 : les amorces sous chaque réplique, un écrit très court.
    nonisolated static func isBeginner(_ level: String?) -> Bool {
        level == "A0" || level == "A1"
    }

    /// La vitesse de la voix selon le niveau (chantier 4), sans changer la hauteur : en
    /// conversation, à la rafale, au texte du bloc 2 et aux phrases du bloc 1. Elle s'ajoute
    /// au ralenti du serveur (0,9) : de 0,72 de la vitesse d'Elena en A0 à 1,125 en C2, soit
    /// de 4,9 à 7,7 syllabes par seconde (un natif : 7,5 à 8 ; `essais/debit.py`). C1 et C2
    /// sautent plus haut pour rejoindre le débit natif. Sans niveau, celle d'un B2.
    nonisolated static func playbackRate(_ level: String?) -> Float {
        rates[level ?? ""] ?? 1
    }

    nonisolated static let rates: [String: Float] = [
        "A0": 0.80, "A1": 0.85, "A2": 0.90, "B1": 0.95, "B2": 1.00, "C1": 1.15, "C2": 1.25,
    ]

    /// La vitesse de la voix pour l'apprenant d'aujourd'hui.
    static func voiceRate(in context: ModelContext) -> Float {
        playbackRate(CurriculumStore.spanish.flatMap { current(pack: $0, in: context) })
    }
}
