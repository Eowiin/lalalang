import Foundation
import SwiftData

/// Le bloc 3 de la séance (`docs/moteur-adaptatif.md`, étape 4d, chantier 5) : la tâche
/// « je peux… » du cycle, ou, sans tâche, le jeu de rôle de l'objectif du jour. Le profil
/// le règle ; le récapitulatif donne l'issue de la tâche, les preuves de l'objectif et les
/// mots produits.
@MainActor
enum SessionConversation {
    /// La partie du bloc cochée quand un récapitulatif est arrivé.
    nonisolated static let part = "\(StudyBlock.conversation.rawValue).roleplay"
    /// Le jeu de rôle se conclut à la sixième réponse (étape 5b), à tous les niveaux.
    nonisolated static let roleplayTurns = 6

    /// Les mots du jour compris : ceux que le texte du bloc 2 a vraiment employés, pas
    /// les sept proposés. Sans texte, aucun.
    static func dayWords(of session: StudySession) -> [String] {
        Absorption.text(of: session)?.newUsed.filter { !$0.isEmpty } ?? []
    }

    /// Le profil du jeu de rôle, nil sans objectif ni tâche. Le niveau est celui de
    /// l'apprenant (`LearnerLevel`), pas celui d'un objectif repris ; un débutant reçoit des
    /// amorces. Pas de faute à surveiller : la scène reste sur la tâche et l'objectif.
    static func profile(for session: StudySession, pack: CurriculumPack,
                        in context: ModelContext) -> ConversationProfile? {
        let objective = session.objectiveID.flatMap(pack.objective)
        let task = SessionTask.task(for: session, pack: pack, in: context)
        guard objective != nil || task != nil else { return nil }
        let estimate = PlacementStore.latestCompleted(language: pack.language, in: context)?.lexiconEstimate ?? 0
        let states = (try? context.fetch(FetchDescriptor<LexemeState>())) ?? []
        let day = dayWords(of: session)
        var allowed = KnownVocabulary.lemmas(pack: pack, estimate: estimate, states: states)
        let known = Set(allowed)
        allowed += day.filter { !known.contains($0) }
        let level = LearnerLevel.current(pack: pack, in: context) ?? objective?.level ?? task?.task.level
        return ConversationProfile(words: Array(day.prefix(ConversationProfile.maxWords)),
                                   level: level, objective: objective.map(ConversationObjective.init),
                                   mode: "roleplay", allowedLemmas: allowed, hints: LearnerLevel.isBeginner(level),
                                   task: task.map { ConversationTask($0.task, obstacle: $0.obstacle) })
    }

    /// Le récapitulatif d'une conversation, à inscrire une fois : l'issue de la tâche du
    /// cycle (si le juge l'a rendue), chaque emploi de l'objectif au journal (une réussite
    /// au plus pour la conversation), les mots produits montent, les mots cherchés
    /// deviennent des cartes, la partie du bloc est cochée. `part` : le jeu de rôle, ou la
    /// rafale du bloc 4.
    static func record(_ review: ConversationReview, in session: StudySession, pack: CurriculumPack,
                       part: String = SessionConversation.part, at date: Date, in context: ModelContext) throws {
        if part == Self.part, let outcome = review.taskOutcome, outcome.taskID == session.taskID,
           let task = pack.task(outcome.taskID) {
            context.insert(TaskEvidence(language: pack.language, taskID: task.id, level: task.level,
                                        obstacle: session.taskObstacle ?? 0, at: date, achieved: outcome.achieved,
                                        reason: outcome.reason, sessionKey: session.key))
        }
        try recordProduction(uses: review.objectiveUses, lemmas: review.lemmasProduced, objectiveID: session.objectiveID,
                             source: ObjectiveEvidence.Source.conversation, pack: pack, at: date, in: context)
        // Les mots cherchés (étape 6c) deviennent des cartes du lexique.
        try SearchedWords.record(review.searched ?? [], language: pack.language, ranks: pack.ranks, at: date, in: context)
        StudySessionProgress.markPart(part, in: session, at: date)
    }

    /// Une production jugée (une conversation, un écrit) : ses emplois de l'objectif au
    /// journal, une réussite au plus ; ses lemmes, produits.
    static func recordProduction(uses: [ObjectiveUse]?, lemmas: [String]?, objectiveID: String?, source: String,
                                 pack: CurriculumPack, at date: Date, in context: ModelContext) throws {
        if let objectiveID, let uses, !uses.isEmpty {
            let progress = try ObjectiveTracker.progress(language: pack.language, objectiveID: objectiveID,
                                                         at: date, in: context)
            let evidences = uses.map {
                ObjectiveEvidence(objectiveKey: progress.key, at: date, source: source,
                                  valid: $0.valid, said: $0.said, analysis: $0.analysis)
            }
            ObjectiveTracker.recordProduction(evidences, on: progress, in: context)
        }
        try KnownVocabulary.recordProduction(lemmas ?? [], language: pack.language, ranks: pack.ranks,
                                             source: source, at: date, in: context)
    }

    /// Le bilan du cycle : les emplois de l'objectif en conversation depuis le début du
    /// cycle, réussis et tentés.
    static func tally(for session: StudySession, language: String,
                      in context: ModelContext) -> (valid: Int, total: Int) {
        guard let objectiveID = session.objectiveID else { return (0, 0) }
        let key = AdaptiveKey.make(language: language, objectiveID)
        let since = session.startedAt
        let source = ObjectiveEvidence.Source.conversation
        let evidences = (try? context.fetch(FetchDescriptor<ObjectiveEvidence>(
            predicate: #Predicate { $0.objectiveKey == key && $0.at >= since && $0.source == source }))) ?? []
        return (evidences.filter(\.valid).count, evidences.count)
    }
}
