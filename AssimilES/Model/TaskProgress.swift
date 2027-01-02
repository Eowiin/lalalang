import Foundation
import SwiftData

/// L'issue d'une tâche « je peux… » jouée au bloc 3 (chantier 5), telle que le
/// récapitulatif l'a jugée. Une ligne par récapitulatif jugé ; rien quand le juge n'a pas
/// répondu (`task_outcome` null).
@Model
final class TaskEvidence {
    #Index<TaskEvidence>([\.taskID])

    var language: String = "es"
    var taskID: String = ""
    /// Le niveau de la tâche (« A2 »), pour compter par niveau sans le paquet.
    var level: String = ""
    /// Le rang de l'obstacle joué dans `obstacles`.
    var obstacle: Int = 0
    var at: Date = Date.now
    var achieved: Bool = false
    /// La phrase du juge, adressée à l'apprenant.
    var reason: String = ""
    /// La séance du bloc (`StudySession.key`), pour sa coche.
    var sessionKey: String?

    init(language: String, taskID: String, level: String, obstacle: Int, at: Date, achieved: Bool,
         reason: String, sessionKey: String?) {
        self.language = language
        self.taskID = taskID
        self.level = level
        self.obstacle = obstacle
        self.at = at
        self.achieved = achieved
        self.reason = reason
        self.sessionKey = sessionKey
    }
}

/// Ce que les tâches disent du niveau (chantier 5). Une tâche est acquise après deux
/// réussites, deux jours différents, sur deux obstacles différents : la seconde réussite
/// ne mesure pas la mémoire de la scène. Un niveau est validé avec 4 tâches acquises sur
/// 6. Le niveau de l'apprenant est le plus haut niveau validé, jamais sous le placement.
enum TaskProgress {

    enum State: Equatable {
        /// Jamais jouée.
        case untried
        /// Jouée, jamais réussie.
        case notYet
        /// Réussie, pas encore deux fois comme il faut.
        case halfway
        case acquired
    }

    /// Les tâches acquises qu'il faut dans un niveau pour le valider.
    static let required = 4

    /// Deux réussites, deux jours différents, sur deux obstacles différents (un seul
    /// obstacle dans le paquet : deux jours différents suffisent).
    static func isAcquired(_ task: CurriculumPack.CanDoTask, evidences: [TaskEvidence],
                           calendar: Calendar = .current) -> Bool {
        let successes = evidences.filter { $0.taskID == task.id && $0.achieved }
            .map { (day: calendar.startOfDay(for: $0.at), obstacle: $0.obstacle) }
        let needsTwoObstacles = task.obstacles.count > 1
        for (i, a) in successes.enumerated() {
            for b in successes[(i + 1)...] where a.day != b.day && (!needsTwoObstacles || a.obstacle != b.obstacle) {
                return true
            }
        }
        return false
    }

    static func state(of task: CurriculumPack.CanDoTask, evidences: [TaskEvidence],
                      calendar: Calendar = .current) -> State {
        let own = evidences.filter { $0.taskID == task.id }
        if own.isEmpty { return .untried }
        if isAcquired(task, evidences: own, calendar: calendar) { return .acquired }
        return own.contains(where: \.achieved) ? .halfway : .notYet
    }

    /// Les tâches acquises d'un niveau, et combien il en a.
    static func count(level: String, pack: CurriculumPack, evidences: [TaskEvidence],
                      calendar: Calendar = .current) -> (acquired: Int, total: Int) {
        let tasks = pack.tasks.filter { $0.level == level }
        return (tasks.filter { isAcquired($0, evidences: evidences, calendar: calendar) }.count, tasks.count)
    }

    /// Validé : 4 tâches acquises (toutes, s'il y en a moins). Un niveau sans tâche ne
    /// l'est jamais.
    static func isValidated(_ level: String, pack: CurriculumPack, evidences: [TaskEvidence],
                            calendar: Calendar = .current) -> Bool {
        let count = count(level: level, pack: pack, evidences: evidences, calendar: calendar)
        return count.total > 0 && count.acquired >= min(required, count.total)
    }

    /// Le plus haut niveau validé par les tâches.
    static func validatedLevel(pack: CurriculumPack, evidences: [TaskEvidence],
                               calendar: Calendar = .current) -> String? {
        CurriculumPack.levels.last { isValidated($0, pack: pack, evidences: evidences, calendar: calendar) }
    }

    /// Le niveau de l'apprenant : le plus haut des trois, le placement, les tâches et les
    /// unités (`units` : `LessonPath.validatedLevel`).
    static func level(placement: String?, pack: CurriculumPack, evidences: [TaskEvidence], units: String? = nil,
                      calendar: Calendar = .current) -> String? {
        let validated = validatedLevel(pack: pack, evidences: evidences, calendar: calendar)
        return [placement, validated, units].compactMap { $0 }.max { rank($0) < rank($1) }
    }

    /// Le niveau où l'on joue des tâches : le premier, à partir de celui de l'apprenant,
    /// qui en a et n'est pas validé. Nil au-delà du B2 (pas de tâche en C1-C2).
    static func workingLevel(from level: String?, pack: CurriculumPack, evidences: [TaskEvidence],
                             calendar: Calendar = .current) -> String? {
        let start = rank(level ?? "A0")
        return CurriculumPack.levels.first { candidate in
            rank(candidate) >= start && pack.tasks.contains { $0.level == candidate }
                && !isValidated(candidate, pack: pack, evidences: evidences, calendar: calendar)
        }
    }

    static func rank(_ level: String) -> Int { CurriculumPack.levels.firstIndex(of: level) ?? -1 }

    /// Les issues d'une langue.
    @MainActor
    static func evidences(language: String, in context: ModelContext) -> [TaskEvidence] {
        let all = (try? context.fetch(FetchDescriptor<TaskEvidence>(sortBy: [SortDescriptor(\.at)]))) ?? []
        return all.filter { $0.language == language }
    }
}

/// La tâche d'un cycle (chantier 5) : choisie à la première ouverture du bloc 3, gardée
/// dans la séance. Refaire le bloc rejoue la même ; un nouveau cycle en tire une autre.
@MainActor
enum SessionTask {

    /// Une tâche jouée dans un cycle : laquelle, avec quel obstacle, quel jour.
    struct Played: Equatable {
        let taskID: String
        let obstacle: Int
        let day: Date
    }

    /// Une fois sur cinq, une tâche acquise revient : elle doit tenir.
    static let reviewEvery = 5

    /// La tâche du cycle et son obstacle ; nil sans tâche à jouer (le jeu de rôle de
    /// l'objectif, comme avant le chantier 5).
    static func task(for session: StudySession, pack: CurriculumPack,
                     in context: ModelContext) -> (task: CurriculumPack.CanDoTask, obstacle: Int)? {
        if let id = session.taskID {
            return pack.task(id).map { ($0, session.taskObstacle ?? 0) }
        }
        let evidences = TaskProgress.evidences(language: pack.language, in: context)
        let sessions = (try? context.fetch(FetchDescriptor<StudySession>())) ?? []
        let played = sessions.filter { $0.language == pack.language && $0.key != session.key }
            .compactMap { s in s.taskID.map { Played(taskID: $0, obstacle: s.taskObstacle ?? 0, day: s.day) } }
        let level = LearnerLevel.current(pack: pack, in: context)
        guard let pick = pick(pack: pack, level: level, objectiveID: session.objectiveID, evidences: evidences,
                              played: played, today: session.day) else { return nil }
        session.taskID = pick.task.id
        session.taskObstacle = pick.obstacle
        try? context.save()
        return pick
    }

    /// Le choix, sans état :
    /// - le niveau de travail (`TaskProgress.workingLevel`) ;
    /// - une fois sur cinq, la tâche acquise la plus anciennement jouée (pas dans la
    ///   semaine) ;
    /// - sinon une tâche non acquise du niveau, pas jouée aujourd'hui ni hier : celle de
    ///   l'objectif du jour d'abord, puis la moins récemment jouée, puis l'ordre du paquet ;
    /// - à défaut, une tâche acquise pas jouée aujourd'hui ni hier.
    static func pick(pack: CurriculumPack, level: String?, objectiveID: String?, evidences: [TaskEvidence],
                     played: [Played], today: Date,
                     calendar: Calendar = .current) -> (task: CurriculumPack.CanDoTask, obstacle: Int)? {
        guard let working = TaskProgress.workingLevel(from: level, pack: pack, evidences: evidences,
                                                      calendar: calendar) else { return nil }
        let startOfToday = calendar.startOfDay(for: today)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: startOfToday) ?? startOfToday
        let last = Dictionary(played.map { ($0.taskID, $0) }, uniquingKeysWith: { $0.day >= $1.day ? $0 : $1 })
        func lastDay(_ task: CurriculumPack.CanDoTask) -> Date { last[task.id]?.day ?? .distantPast }
        func acquired(_ task: CurriculumPack.CanDoTask) -> Bool {
            TaskProgress.isAcquired(task, evidences: evidences, calendar: calendar)
        }
        let order = Dictionary(pack.tasks.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: min)
        let byAge: (CurriculumPack.CanDoTask, CurriculumPack.CanDoTask) -> Bool = {
            lastDay($0) != lastDay($1) ? lastDay($0) < lastDay($1) : order[$0.id, default: 0] < order[$1.id, default: 0]
        }
        // Les tâches acquises jusqu'au niveau de travail.
        let held = pack.tasks.filter { TaskProgress.rank($0.level) <= TaskProgress.rank(working) && acquired($0) }

        if played.count % reviewEvery == reviewEvery - 1,
           let review = held.filter({ lastDay($0) < weekAgo }).min(by: byAge) {
            return (review, obstacle(for: review, evidences: evidences, last: last[review.id]))
        }
        let fresh = pack.tasks.filter { $0.level == working && !acquired($0) && lastDay($0) < yesterday }
        let cites: (CurriculumPack.CanDoTask) -> Bool = { task in objectiveID.map(task.objectives.contains) ?? false }
        if let task = fresh.min(by: { cites($0) != cites($1) ? cites($0) : byAge($0, $1) })
            ?? held.filter({ lastDay($0) < yesterday }).min(by: byAge) {
            return (task, obstacle(for: task, evidences: evidences, last: last[task.id]))
        }
        return nil
    }

    /// L'obstacle : un pas encore réussi, autre que la dernière fois si possible ; sinon
    /// l'autre que la dernière fois.
    static func obstacle(for task: CurriculumPack.CanDoTask, evidences: [TaskEvidence], last: Played?) -> Int {
        let all = Array(task.obstacles.indices)
        let won = Set(evidences.filter { $0.taskID == task.id && $0.achieved }.map(\.obstacle))
        let open = all.filter { !won.contains($0) }
        let notLast = { (i: Int) in i != last?.obstacle }
        return open.first(where: notLast) ?? open.first ?? all.first(where: notLast) ?? 0
    }

    /// La dernière issue jugée de la tâche dans ce cycle, nil s'il n'y en a pas.
    static func outcome(for session: StudySession, in context: ModelContext) -> TaskEvidence? {
        guard session.taskID != nil else { return nil }
        let key: String? = session.key
        let evidences = (try? context.fetch(FetchDescriptor<TaskEvidence>(
            predicate: #Predicate { $0.sessionKey == key }, sortBy: [SortDescriptor(\.at)]))) ?? []
        return evidences.last
    }
}
