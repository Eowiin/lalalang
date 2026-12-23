import Foundation
import SwiftData
import Testing
@testable import AssimilES

@Suite("Les tâches « je peux… » (chantier 5)")
@MainActor
struct TaskProgressTests {

    static let pack = VocabularyTestTests.pack
    static let calendar = Fixture.calendar

    static func tasks(_ level: String) -> [CurriculumPack.CanDoTask] { pack.tasks.filter { $0.level == level } }

    static func evidence(_ task: CurriculumPack.CanDoTask, day: Int, obstacle: Int = 0, achieved: Bool = true,
                         session: String? = nil) -> TaskEvidence {
        TaskEvidence(language: "es", taskID: task.id, level: task.level, obstacle: obstacle,
                     at: Fixture.date(day: day), achieved: achieved, reason: "—", sessionKey: session)
    }

    /// Une tâche acquise : réussie deux jours différents, sur ses deux obstacles.
    static func acquired(_ task: CurriculumPack.CanDoTask, from day: Int = 1) -> [TaskEvidence] {
        [evidence(task, day: day, obstacle: 0), evidence(task, day: day + 1, obstacle: 1)]
    }

    @Test("Le paquet : 24 tâches, 6 par niveau de A1 à B2, chacune avec sa situation et deux obstacles")
    func pack() {
        #expect(Self.pack.tasks.count == 24)
        for level in ["A1", "A2", "B1", "B2"] { #expect(Self.tasks(level).count == 6) }
        #expect(Self.pack.tasks.allSatisfy { !$0.brief.isEmpty && $0.obstacles.count == 2 })
    }

    @Test("Acquise : deux réussites, deux jours différents, sur deux obstacles différents")
    func acquisition() throws {
        let task = try #require(Self.tasks("A2").first)
        let sameDay = [Self.evidence(task, day: 1, obstacle: 0), Self.evidence(task, day: 1, obstacle: 1)]
        #expect(!TaskProgress.isAcquired(task, evidences: sameDay, calendar: Self.calendar))
        let sameObstacle = [Self.evidence(task, day: 1, obstacle: 0), Self.evidence(task, day: 3, obstacle: 0)]
        #expect(!TaskProgress.isAcquired(task, evidences: sameObstacle, calendar: Self.calendar))
        let failed = [Self.evidence(task, day: 1, obstacle: 0), Self.evidence(task, day: 3, obstacle: 1, achieved: false)]
        #expect(!TaskProgress.isAcquired(task, evidences: failed, calendar: Self.calendar))
        #expect(TaskProgress.isAcquired(task, evidences: Self.acquired(task), calendar: Self.calendar))

        #expect(TaskProgress.state(of: task, evidences: [], calendar: Self.calendar) == .untried)
        #expect(TaskProgress.state(of: task, evidences: [Self.evidence(task, day: 1, achieved: false)],
                                   calendar: Self.calendar) == .notYet)
        #expect(TaskProgress.state(of: task, evidences: sameObstacle, calendar: Self.calendar) == .halfway)
        #expect(TaskProgress.state(of: task, evidences: Self.acquired(task), calendar: Self.calendar) == .acquired)
    }

    @Test("Un niveau validé à 4 tâches sur 6 ; le niveau, jamais sous le placement")
    func level() {
        let three = Self.tasks("A2").prefix(3).flatMap { Self.acquired($0) }
        let four = Self.tasks("A2").prefix(4).flatMap { Self.acquired($0) }
        #expect(!TaskProgress.isValidated("A2", pack: Self.pack, evidences: three, calendar: Self.calendar))
        #expect(TaskProgress.isValidated("A2", pack: Self.pack, evidences: four, calendar: Self.calendar))
        #expect(!TaskProgress.isValidated("C1", pack: Self.pack, evidences: four, calendar: Self.calendar),
                "un niveau sans tâche ne se valide pas")

        #expect(TaskProgress.level(placement: "A1", pack: Self.pack, evidences: three, calendar: Self.calendar) == "A1")
        #expect(TaskProgress.level(placement: "A1", pack: Self.pack, evidences: four, calendar: Self.calendar) == "A2")
        #expect(TaskProgress.level(placement: "B1", pack: Self.pack, evidences: four, calendar: Self.calendar) == "B1")
        #expect(TaskProgress.level(placement: nil, pack: Self.pack, evidences: [], calendar: Self.calendar) == nil)
    }

    @Test("Le niveau de travail : le premier, à partir de l'apprenant, qui a des tâches et n'est pas validé")
    func workingLevel() {
        let a2 = Self.tasks("A2").prefix(4).flatMap { Self.acquired($0) }
        #expect(TaskProgress.workingLevel(from: "A0", pack: Self.pack, evidences: [], calendar: Self.calendar) == "A1")
        #expect(TaskProgress.workingLevel(from: "A2", pack: Self.pack, evidences: [], calendar: Self.calendar) == "A2")
        #expect(TaskProgress.workingLevel(from: "A2", pack: Self.pack, evidences: a2, calendar: Self.calendar) == "B1")
        #expect(TaskProgress.workingLevel(from: "C1", pack: Self.pack, evidences: [], calendar: Self.calendar) == nil)
    }

    @Test("Le choix : la tâche de l'objectif du jour d'abord, pas celle d'hier, puis la moins récente")
    func pick() throws {
        let a2 = Self.tasks("A2")
        let cited = try #require(a2.last)
        let objective = try #require(cited.objectives.first)
        let today = Fixture.date(day: 10)
        func pick(_ played: [SessionTask.Played], evidences: [TaskEvidence] = []) -> String? {
            SessionTask.pick(pack: Self.pack, level: "A2", objectiveID: objective, evidences: evidences,
                             played: played, today: today, calendar: Self.calendar)?.task.id
        }
        // Celle qui cite l'objectif, même au bout du paquet.
        #expect(pick([]) == cited.id)
        // Jouée hier : on passe à la moins récente, puis à l'ordre du paquet.
        let yesterday = SessionTask.Played(taskID: cited.id, obstacle: 0, day: Fixture.date(day: 9))
        let first = a2.first { $0.id != cited.id && !$0.objectives.contains(objective) }
        #expect(pick([yesterday]) == first?.id)
        let old = SessionTask.Played(taskID: first!.id, obstacle: 0, day: Fixture.date(day: 2))
        #expect(pick([yesterday, old]) != first?.id)
        // Acquise : elle sort de la rotation.
        #expect(pick([], evidences: Self.acquired(cited)) != cited.id)
    }

    @Test("Une fois sur cinq, une tâche acquise revient, si elle n'a pas été jouée de la semaine")
    func review() throws {
        let a2 = Self.tasks("A2")
        let held = try #require(a2.first)
        let evidences = Self.acquired(held)
        let played = (1...4).map { SessionTask.Played(taskID: a2[$0].id, obstacle: 0, day: Fixture.date(day: $0)) }
        let today = Fixture.date(day: 20)
        let picked = SessionTask.pick(pack: Self.pack, level: "A2", objectiveID: nil, evidences: evidences,
                                      played: played, today: today, calendar: Self.calendar)
        #expect(picked?.task.id == held.id)
        let notYet = SessionTask.pick(pack: Self.pack, level: "A2", objectiveID: nil, evidences: evidences,
                                      played: Array(played.prefix(3)), today: today, calendar: Self.calendar)
        #expect(notYet?.task.id != held.id)
    }

    @Test("L'obstacle : celui pas encore réussi, sinon l'autre que la dernière fois")
    func obstacle() throws {
        let task = try #require(Self.tasks("B1").first)
        let won0 = [Self.evidence(task, day: 1, obstacle: 0)]
        #expect(SessionTask.obstacle(for: task, evidences: [], last: nil) == 0)
        #expect(SessionTask.obstacle(for: task, evidences: won0, last: nil) == 1)
        let last1 = SessionTask.Played(taskID: task.id, obstacle: 1, day: Fixture.date(day: 1))
        #expect(SessionTask.obstacle(for: task, evidences: [], last: last1) == 0)
        #expect(SessionTask.obstacle(for: task, evidences: Self.acquired(task), last: last1) == 0)
    }

    @Test("La tâche du cycle : choisie une fois, gardée ; envoyée avec un seul obstacle")
    func sessionTask() throws {
        let container = try Fixture.container()
        let context = container.mainContext
        _ = try DailyPlannerTests.placed(in: context)
        let session = AbsorptionTests.session(in: context)
        let chosen = try #require(SessionTask.task(for: session, pack: Self.pack, in: context))
        #expect(chosen.task.level == "B1", "le niveau du placement")
        #expect(session.taskID == chosen.task.id && session.taskObstacle == chosen.obstacle)
        #expect(SessionTask.task(for: session, pack: Self.pack, in: context)?.task.id == chosen.task.id)

        let profile = try #require(SessionConversation.profile(for: session, pack: Self.pack, in: context))
        #expect(profile.mode == "roleplay")
        #expect(profile.task?.id == chosen.task.id)
        #expect(profile.task?.obstacle == chosen.task.obstacles[chosen.obstacle])
    }

    @Test("Le récapitulatif : l'issue de la tâche du cycle gardée, rien sans issue ni pour une autre tâche")
    func record() throws {
        let container = try Fixture.container()
        let context = container.mainContext
        _ = try DailyPlannerTests.placed(in: context)
        let session = AbsorptionTests.session(in: context)
        let task = try #require(SessionTask.task(for: session, pack: Self.pack, in: context)).task
        func evidences() throws -> [TaskEvidence] { try context.fetch(FetchDescriptor<TaskEvidence>()) }

        try SessionConversation.record(ConversationReview(corrections: []), in: session, pack: Self.pack,
                                       at: Fixture.date(day: 2), in: context)
        #expect(try evidences().isEmpty)
        let other = TaskOutcome(taskID: "task_a1_cafe", achieved: true, reason: "—")
        try SessionConversation.record(ConversationReview(corrections: [], taskOutcome: other), in: session,
                                       pack: Self.pack, at: Fixture.date(day: 2), in: context)
        #expect(try evidences().isEmpty)
        // La rafale du bloc 4 ne juge pas de tâche.
        let outcome = TaskOutcome(taskID: task.id, achieved: false, reason: "Le prix n'a pas été demandé.")
        try SessionConversation.record(ConversationReview(corrections: [], taskOutcome: outcome), in: session,
                                       pack: Self.pack, part: "automation.speed", at: Fixture.date(day: 2), in: context)
        #expect(try evidences().isEmpty)

        try SessionConversation.record(ConversationReview(corrections: [], taskOutcome: outcome), in: session,
                                       pack: Self.pack, at: Fixture.date(day: 2), in: context)
        let saved = try #require(try evidences().first)
        #expect(saved.taskID == task.id && !saved.achieved && saved.reason == outcome.reason)
        #expect(saved.level == task.level && saved.obstacle == session.taskObstacle)
        #expect(SessionTask.outcome(for: session, in: context)?.taskID == task.id)
    }

    @Test("Le niveau de l'apprenant monte avec les tâches validées")
    func learnerLevel() throws {
        let container = try Fixture.container()
        let context = container.mainContext
        _ = try DailyPlannerTests.placed(in: context)
        #expect(LearnerLevel.current(pack: Self.pack, in: context) == "B1")
        for evidence in Self.tasks("B1").prefix(4).flatMap({ Self.acquired($0) }) { context.insert(evidence) }
        #expect(LearnerLevel.current(pack: Self.pack, in: context) == "B1", "B1 validé : on reste B1")
        for evidence in Self.tasks("B2").prefix(4).flatMap({ Self.acquired($0) }) { context.insert(evidence) }
        #expect(LearnerLevel.current(pack: Self.pack, in: context) == "B2")
    }

    @Test("Ce qui part et revient : la tâche avec un obstacle, l'issue lue, ou absente")
    func coding() throws {
        let task = try #require(Self.tasks("A2").first)
        let sent = ConversationTask(task, obstacle: 1)
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(sent)) as? [String: Any])
        #expect(Set(json.keys) == ["id", "level", "can_do", "scene", "obstacle", "success", "formal"])
        #expect(json["obstacle"] as? String == task.obstacles[1])
        #expect(ConversationTask(task, obstacle: 9).obstacle == task.obstacles.last)

        let profile = ConversationProfile(level: "A2", mode: "roleplay", task: sent)
        #expect(try JSONDecoder().decode(ConversationProfile.self, from: JSONEncoder().encode(profile)) == profile)
        #expect(!ConversationProfile(task: sent).isEmpty)

        let with = #"{"corrections":[],"task_outcome":{"task_id":"task_a2_medecin","achieved":true,"reason":"Bien."}}"#
        let review = try JSONDecoder().decode(ConversationReview.self, from: Data(with.utf8))
        #expect(review.taskOutcome == TaskOutcome(taskID: "task_a2_medecin", achieved: true, reason: "Bien."))
        let null = #"{"corrections":[],"task_outcome":null}"#
        #expect(try JSONDecoder().decode(ConversationReview.self, from: Data(null.utf8)).taskOutcome == nil)
        #expect(try JSONDecoder().decode(ConversationReview.self, from: Data(#"{"corrections":[]}"#.utf8)).taskOutcome == nil)
    }
}
