import UIKit
import Foundation
import SwiftData
import Testing
@testable import AssimilES

/// Un serveur de leçons qui rend ce qu'on lui a préparé, et note ce qu'il reçoit.
private final class StubLessons: LessonService, @unchecked Sendable {
    var turns: [Result<MissionReply, any Error>] = []
    var listened: [Result<Listened, any Error>] = []
    var states: [JSONValue] = []
    var histories: [[ConversationMessage]] = []

    func turn(audio: Data, mission: JSONValue, state: JSONValue, history: [ConversationMessage],
              level: String) async throws -> MissionReply {
        states.append(state)
        histories.append(history)
        return try turns.removeFirst().get()
    }
    func listen(audio: Data, text: String) async throws -> Listened { try listened.removeFirst().get() }
    func review(text: String, writing: LearningUnit.Writing, visible: String, phrases: [String],
                level: String) async throws -> LessonWritingReview { throw ServerError.server("inutile ici") }
    func say(_ text: String) async throws -> Data { Data() }
}

private struct StubPronunciation: PronunciationService {
    let faults: [String]
    func judge(audio: Data, text: String) async throws -> PronunciationResult {
        let phones = faults.map {
            """
            {"expected":"\($0)","heard":"s","fault":true,"hint":false,"tip":"conseil \($0)"}
            """
        }.joined(separator: ",")
        let json = #"{"words":[{"text":"cerveza","fault":true,"phonemes":["# + phones + #"]}],"heard":"","seconds":0}"#
        return try JSONDecoder().decode(PronunciationResult.self, from: Data(json.utf8))
    }
}

@Suite("Les leçons des unités")
@MainActor
struct LessonTests {
    private let entry: UnitCatalog.Entry

    init() throws { entry = try #require(UnitCatalog.playable().first { $0.id == "a1_manger_dehors/l1" }) }

    @Test("Les unités embarquées se lisent toutes ; la leçon du bar est la première jouable")
    func catalog() throws {
        #expect(UnitCatalog.all.count == 14)
        #expect(UnitCatalog.playable().filter { $0.unit.id == "a1_manger_dehors" }.map(\.lesson.id) == ["l1", "l2", "l3", "l4", "l5"])
        let lesson = entry.lesson
        #expect(entry.unit.words(of: lesson).count == lesson.words.count)
        #expect(entry.unit.dialogue(lesson.co) != nil && entry.unit.grammar(lesson.grammar) != nil)
    }

    @Test("Chaque mot, phrase et réplique de la leçon a sa voix")
    func everyVoiceIsThere() throws {
        for entry in UnitCatalog.playable() { try checkVoices(entry) }
    }

    private func checkVoices(_ entry: UnitCatalog.Entry) throws {
        let audio = UnitAudio(unitID: entry.unit.id), lesson = entry.lesson
        var texts = entry.unit.words(of: lesson).flatMap { [$0.es, $0.example.es] }
        texts += lesson.phrases.flatMap { [$0.es, $0.swap.es] } + lesson.recognise.map(\.es)
        texts += lesson.writing.complete.map(\.full) + (entry.unit.rescue ?? []).map(\.es)
        texts += entry.unit.grammar(lesson.grammar)?.examples.map(\.es) ?? []
        #expect(texts.filter { audio.phrase($0) == nil } == [])
        for id in [lesson.co].compactMap({ $0 }) + (lesson.test ?? []) {
            guard let dialogue = entry.unit.dialogue(id) else { #expect(entry.unit.reading(id) != nil); continue }
            #expect(dialogue.lines.indices.allSatisfy { audio.line(dialogue.id, $0) != nil })
            if id == lesson.co { #expect(dialogue.linesFR?.count == dialogue.lines.count) }
        }
    }

    @Test("Le nom d'un fichier est celui du script")
    func audioName() {
        #expect(UnitAudio.name("¿Cuánto es?") == "cuanto-es")
        #expect(UnitAudio.name("Mañana, señor.") == "manana-senor")
    }

    @Test("La mission part au serveur sans rien perdre, prix compris")
    func missionKeepsEverything() throws {
        let raw = entry.lesson.mission.raw
        guard case .object(let fields) = raw, case .array(let boxes) = fields["boxes"], case .object(let box) = boxes[0]
        else { Issue.record("mission illisible"); return }
        #expect(box["choices"] == .object(["café": .int(2), "té": .int(2), "agua": .int(2)]))
        #expect(boxes.count == 3 && fields["total"] == .string("choices"))
        let holed = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"martes":null,"formal":false}"#.utf8))
        #expect(holed.text == #"{"formal":false,"martes":null}"#)
    }

    @Test("Un mot raté revient ; c'est fini quand chacun a été retrouvé")
    func wordQuiz() throws {
        let words = entry.unit.words(of: entry.lesson)
        var quiz = WordQuiz(words: words)
        let first = try #require(quiz.current)
        #expect(quiz.options.count == 3 && quiz.options.contains(first))
        quiz.choose(try #require(quiz.options.first { $0 != first }))
        #expect(quiz.wrong != nil)
        quiz.next()
        #expect(quiz.found == 0 && quiz.queue.last == first)
        var turns = 0
        while let word = quiz.current, turns < 50 { quiz.choose(word); quiz.next(); turns += 1 }
        #expect(turns == words.count && quiz.found == words.count)
    }

    @Test("À compléter : la casse ne compte pas, l'article si")
    func blanks() {
        let blank = entry.lesson.writing.complete[1]
        #expect(blank.full == "Una cerveza, por favor.")
        #expect(blank.accepts(" una ") && !blank.accepts("Un"))
    }

    @Test("Une phrase : deux essais au plus, puis de mémoire, puis la variante")
    func drill() async throws {
        let service = StubLessons()
        let miss = Listened(heard: "Un café", missing: ["por", "favor"])
        service.listened = [.success(miss), .success(miss), .failure(ServerError.network("Pas de réseau")),
                            .success(Listened(heard: "Un café con leche, por favor.", missing: []))]
        let drill = PhraseDrill(phrases: entry.lesson.phrases, service: service, pronunciation: nil, sound: SilentSound())
        #expect(drill.showsSpanish)
        await drill.toggleMic(); await drill.toggleMic()
        #expect(drill.canRetry)
        await drill.toggleMic(); await drill.toggleMic()
        #expect(!drill.canRetry)
        drill.next()
        #expect(drill.stage == .recall && !drill.showsSpanish)
        await drill.toggleMic(); await drill.toggleMic()
        #expect(drill.phase == .failed("Pas de réseau") && drill.attempts == 0)
        await drill.resend()
        #expect(drill.showsSpanish && !drill.canRetry)
        drill.next()
        #expect(drill.expected == entry.lesson.phrases[0].swap)
        drill.next()
        #expect(drill.index == 1 && drill.stage == .repeat)
        for _ in 0..<9 { drill.next() }
        #expect(drill.isFinished)
    }

    @Test("La prononciation : un seul conseil, sur les sons de la phrase", arguments: [
        (["x", "β", "θ"], "« cerveza » : conseil β"), (["ɾ"], "« cerveza » : conseil ɾ"), (["x", "s"], nil)])
    func tip(faults: [String], expected: String?) async throws {
        let result = try await StubPronunciation(faults: faults).judge(audio: Data(), text: "")
        #expect(PhraseDrill.tip(result, sounds: ["θ", "r", "v"]) == expected)
    }

    private func reply(_ heard: String, _ filled: [Int], state: Int, end: MissionReply.End? = nil) -> Result<MissionReply, any Error> {
        .success(MissionReply(heard: heard, reply: "Muy bien.", audio: Data(), state: .int(state), filled: filled, end: end))
    }

    @Test("La mission : l'état repart à chaque tour, un tour mal entendu se reprend, la fin vient du serveur")
    func mission() async {
        let service = StubLessons()
        service.turns = [reply("Un pé", [], state: 1), reply("Un té", [0], state: 2), .failure(ServerError.network("Pas de réseau")),
                         reply("Tortilla. ¿Cuánto es?", [1, 2], state: 3, end: .success)]
        let session = MissionSession(mission: entry.lesson.mission, level: "A1", service: service, sound: SilentSound())
        await session.open()
        #expect(session.phase == .ready && session.lines.count == 1 && !session.canUndo)
        await session.toggleMic(); await session.toggleMic()
        #expect(session.lines.count == 3 && session.canUndo)
        session.undo()
        #expect(session.lines.count == 1 && !session.canUndo)
        session.askHelp()
        #expect(session.help?.box == 0 && session.help?.showsModel == false)
        session.askHelp()
        #expect(session.help?.showsModel == true)
        await session.toggleMic(); await session.toggleMic()
        #expect(session.filled == [0] && session.help == nil && session.nextBox == 1)
        await session.toggleMic(); await session.toggleMic()
        #expect(session.phase == .failed("Pas de réseau") && session.lines.count == 3)
        await session.retry()
        #expect(session.phase == .ended(.success) && session.missed.isEmpty)
        // Après la reprise, l'état vide d'avant ; après l'échec, le même que la première fois.
        #expect(service.states == [.object([:]), .object([:]), .int(2), .int(2)])
        #expect(service.histories.map(\.count) == [1, 1, 3, 3])
    }

    @Test("Les étapes finies sont gardées, et la leçon se finit avec la dernière")
    func progress() throws {
        let container = try Fixture.container(at: Fixture.storeURL())
        let context = container.mainContext
        let progress = UnitLessonProgress.of(entry.id, in: context)
        let steps = LessonStep.steps(of: entry.lesson)
        #expect(steps == [.listen, .understand, .say, .write, .mission])
        progress.finish(.listen, of: steps)
        progress.finish(.listen, of: steps)
        #expect(progress.doneSteps == [0] && progress.next(in: steps) == .understand)
        #expect(UnitLessonProgress.of(entry.id, in: context) === progress)
        steps.forEach { progress.finish($0, of: steps) }
        #expect(progress.next(in: steps) == nil && progress.completedAt != nil)
    }

    @Test("Le menu du jour : on lit après avoir compris, et la carte sert aussi à écrire")
    func readingStep() throws {
        let menu = try #require(UnitCatalog.playable().first { $0.id == "a1_manger_dehors/l2" })
        #expect(LessonStep.steps(of: menu.lesson) == [.listen, .understand, .read, .say, .write, .mission])
        let reading = try #require(menu.unit.reading(menu.lesson.ce))
        #expect(reading.questions.count == 3 && reading.textFR != nil)
        #expect(menu.unit.reading(menu.lesson.writing.source)?.text == reading.text)
        #expect(menu.unit.words(of: menu.lesson).count == 14)
    }

    private func lesson(_ id: String) throws -> UnitCatalog.Entry {
        try #require(UnitCatalog.playable().first { $0.id == "a1_manger_dehors/" + id })
    }

    @Test("Les étapes suivent les données : sans petit texte, sans dialogue, avec le test final")
    func stepsFollowTheData() throws {
        let tastes = try lesson("l3").lesson, meal = try lesson("l5").lesson
        #expect(LessonStep.steps(of: tastes) == [.listen, .understand, .read, .say, .write, .mission])
        #expect(LessonStep.steps(of: meal) == [.read, .write, .mission, .test])
        #expect(!LessonStep.mission.needsServer(in: tastes) && LessonStep.mission.needsServer(in: meal))
        let writing = LearningUnit.Writing(mission: tastes.mission)
        #expect(writing.checks.count == 3 && writing.checks[1] == "Un restaurant : Choisis Casa Rosa ou El Mar.")
        #expect(tastes.mission.reading?.textFR != nil && !writing.model.isEmpty)
    }

    @Test("La suite : l'unité travaillée en dernier, puis l'ordre de la carte ; une unité sue est finie")
    func path() throws {
        let entries = UnitCatalog.playable(), first = try #require(entries.first)
        #expect(LessonPath.next(in: entries, progress: [])?.id == first.id)
        let done = UnitLessonProgress(key: entry.id)
        done.completedAt = .now
        #expect(LessonPath.next(in: entries, progress: [done])?.id == "a1_manger_dehors/l2")
        let known = UnitLessonProgress(key: LessonPath.knownKey(entry.unit.id))
        known.completedAt = .now
        #expect(LessonPath.next(in: entries, progress: [known])?.unit.id != entry.unit.id)
        #expect(LessonPath.passes(5, of: 6) && !LessonPath.passes(4, of: 6) && !LessonPath.passes(0, of: 0))
    }

    @Test("La fiche d'une unité : commencer ou passer le test, puis seulement continuer")
    func offer() throws {
        let unit = UnitCatalog.playable(in: [entry.unit])
        func item(_ key: String, _ steps: [LessonStep], done: Bool = false) -> UnitLessonProgress {
            let item = UnitLessonProgress(key: key)
            item.doneSteps = steps.map(\.rawValue)
            item.completedAt = done ? .now : nil
            return item
        }
        let fresh = try #require(LessonPath.offer(unit, touched: nil, progress: []))
        #expect(fresh.entry == unit[0] && fresh.title == "Commencer cette unité" && fresh.test)
        #expect(LessonPath.offer(unit, touched: unit[3].id, progress: [])?.title == "Commencer la leçon 4")

        // La leçon 3 commencée passe devant la 2, et le test s'en va.
        let begun = [item(unit[0].id, [.listen], done: true), item(unit[2].id, [.listen])]
        #expect(LessonPath.offer(unit, touched: nil, progress: begun) == .init(entry: unit[2], title: "Continuer", test: false))
        // Toucher une leçon faite propose la suite de l'unité.
        #expect(LessonPath.offer(unit, touched: unit[0].id, progress: begun)?.entry == unit[2])
        #expect(LessonPath.offer(unit, touched: unit[1].id, progress: begun)?.title == "Commencer la leçon 2")
        // Ouverte sans finir d'étape, une leçon n'est pas commencée.
        #expect(LessonPath.offer(unit, touched: nil, progress: [item(unit[0].id, [])])?.test == true)
        #expect(LessonPath.offer(unit, touched: nil, progress: unit.map { item($0.id, [.listen], done: true) }) == nil)
    }

    @Test("Chaque unité a ses dessins, et le système les connaît")
    func symbols() {
        for unit in UnitCatalog.all {
            #expect(unit.symbols?.count == 2, "\(unit.id)")
            for symbol in unit.symbols ?? [] { #expect(UIImage(systemName: symbol) != nil, "\(symbol)") }
        }
    }

    @Test("Le rappel de révision dit ce qui attend, ou se tait")
    func reminder() {
        #expect(PathView.reminder(due: 0, new: 0) == nil)
        #expect(PathView.reminder(due: 9, new: 3) == "12 mots à revoir" && PathView.reminder(due: 1, new: 0) == "1 mot à revoir")
        #expect(PathView.reminder(due: 0, new: 1) == "1 nouveau mot" && PathView.reminder(due: 0, new: 5) == "5 nouveaux mots")
    }

    @Test("Les mots d'une leçon finie entrent en révision, une seule fois, avec leur phrase")
    func wordsBecomeCards() throws {
        #expect(LessonWords.lemma("el camarero, la camarera") == "camarero" && LessonWords.lemma("hola") == "hola")
        let container = try Fixture.container(at: Fixture.storeURL())
        let context = container.mainContext
        let progress = UnitLessonProgress.of(entry.id, in: context)
        LessonWords.recordFinished([progress], in: context)
        #expect(try context.fetch(FetchDescriptor<LexemeState>()).isEmpty)
        progress.finish(.understand, of: LessonStep.steps(of: entry.lesson))
        LessonWords.recordFinished([progress], in: context)
        LessonWords.recordFinished([progress], in: context)
        let states = try context.fetch(FetchDescriptor<LexemeState>())
        #expect(states.count == entry.lesson.words.count && states.allSatisfy { $0.hasContext && $0.seenCount == 1 })
        let lexicon = LexiconWords(states: states)
        #expect(lexicon.words.allSatisfy { $0.fromLesson && $0.cloze != nil })
        #expect(VocabStudy.newCards(lexicon: lexicon, cards: [], limit: 50).count == states.count)
    }

    @Test("Les Progrès suivent les unités : le compte, le niveau, la grammaire vue")
    func progressFollowsUnits() throws {
        let entries = UnitCatalog.playable()
        func finished(_ entries: [UnitCatalog.Entry]) -> [UnitLessonProgress] {
            entries.map { let item = UnitLessonProgress(key: $0.id); item.completedAt = .now; return item }
        }
        #expect(LessonPath.count(level: "A1", in: entries, progress: []) == (0, 14))
        #expect(LessonPath.validatedLevel(in: entries, progress: []) == nil)
        let unit = finished(UnitCatalog.playable(in: [entry.unit]))
        #expect(LessonPath.count(level: "A1", in: entries, progress: Array(unit.dropLast())).done == 0)
        #expect(LessonPath.count(level: "A1", in: entries, progress: unit).done == 1)
        #expect(LessonPath.validatedLevel(in: entries, progress: finished(entries)) == "A1")
        #expect(LessonPath.count(level: "A2", in: entries, progress: finished(entries)).total == 0)

        let pack = try #require(CurriculumStore.spanish)
        #expect(TaskProgress.level(placement: "A0", pack: pack, evidences: [], units: "A1") == "A1")
        #expect(TaskProgress.level(placement: "B1", pack: pack, evidences: [], units: "A1") == "B1")

        let started = UnitLessonProgress(key: entry.id)
        #expect(LessonPath.grammar(level: "A1", in: entries, progress: [started]).seen == 0)
        started.finish(.understand, of: LessonStep.steps(of: entry.lesson))
        #expect(LessonPath.grammar(level: "A1", in: entries, progress: [started]).seen == 1)
        let all = LessonPath.grammar(level: "A1", in: entries, progress: finished(entries))
        #expect(all.seen == all.total && all.total > 14)
    }

    @Test("Un mot dit deux jours différents est produit ; un mot absent ou à moitié là, non")
    func producedWords() throws {
        let unit = entry.unit
        let used = LessonWords.used(in: "¡Hola! Una mesa para dos, y la CUENTA por favor.", unit: unit).map(\.es)
        #expect(used.contains("la mesa") && used.contains("la cuenta") && !used.contains("el bar"))
        #expect(!LessonWords.used(in: "Barcelona", unit: unit).contains { $0.es == "el bar" })
        #expect(LessonWords.used(in: "La camarera", unit: unit).map(\.es) == ["el camarero, la camarera"])
        #expect(LessonWords.used(in: "", unit: unit).isEmpty)

        let container = try Fixture.container(at: Fixture.storeURL())
        let context = container.mainContext
        func state() throws -> LexemeState? { try context.fetch(FetchDescriptor<LexemeState>()).first { $0.lemma == "cuenta" } }
        LessonWords.recordProduced("La cuenta, por favor.", unit: unit, at: Fixture.date(day: 8), in: context)
        LessonWords.recordProduced("La cuenta.", unit: unit, at: Fixture.date(day: 8, hour: 20), in: context)
        #expect(try state()?.status == LexemeState.Status.recognized)
        LessonWords.recordProduced("¿La cuenta?", unit: unit, at: Fixture.date(day: 9), in: context)
        #expect(try state()?.status == LexemeState.Status.produced)
    }

    @Test("Une phrase jugée est transmise, avec ses sons seulement quand ils ont été jugés")
    func judgedPhrases() async throws {
        let service = StubLessons()
        let good = Listened(heard: "Un café", missing: [])
        service.listened = [.success(Listened(heard: "", missing: ["café"])), .success(good), .success(good)]
        let drill = PhraseDrill(phrases: entry.lesson.phrases, service: service,
                                pronunciation: StubPronunciation(faults: ["θ"]), sound: SilentSound())
        var judged: [PhraseDrill.Judged] = []
        drill.onJudged = { judged.append($0) }
        for _ in 0..<2 { await drill.toggleMic(); await drill.toggleMic() }
        drill.next()
        await drill.toggleMic(); await drill.toggleMic()
        #expect(judged.map(\.attempt) == [1, 2, 1] && judged.map(\.isComplete) == [false, true, true])
        #expect(judged.map { $0.sounds != nil } == [false, entry.lesson.phrases[0].sounds != nil, false])
        #expect(judged[2].stage == .recall && judged[2].text == entry.lesson.phrases[0].es)
    }

    @Test("Le temps d'une étape : un long silence compte deux minutes, l'arrêt ne compte plus rien")
    func lessonClock() {
        let clock = LessonClock(), start = Date(timeIntervalSince1970: 0)
        clock.touch(at: start)
        clock.touch(at: start + 30)
        #expect(clock.stop(at: start + 1_030) == 150)
        #expect(clock.stop(at: start + 2_000) == 0)
        clock.touch(at: start + 3_000)
        #expect(clock.stop(at: start + 3_010) == 10)
    }

    @Test("Le client envoie au correcteur ce que l'élève a sous les yeux")
    func reviewSendsTheCard() async throws {
        let session = StubProtocol.session(host: "ecrits.test") { request in
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            #expect(body.contains(#""visible":"CASA PEPE""#))
            return (200, Data(#"{"corrections":[],"corrected_text":"Una sopa.","present":[true]}"#.utf8))
        }
        let client = LessonClient(baseURL: try #require(URL(string: "https://ecrits.test")), session: session)
        let review = try await client.review(text: "Una sopa.", writing: entry.lesson.writing, visible: "CASA PEPE",
                                             phrases: [], level: "A1")
        #expect(review.isClean)
    }

    @Test("Le client : le formulaire d'un tour, et la réponse lue")
    func client() async throws {
        let session = StubProtocol.session(host: "lecons.test") { request in
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            #expect(request.url?.path() == "/mission/turn")
            for part in ["name=\"mission\"", "name=\"state\"", "name=\"history\"", "name=\"audio\"", #""total":"choices""#] {
                #expect(body.contains(part))
            }
            return (200, Data("""
                {"heard":"Un té","reply":"Té, muy bien.","audio":"bTRh","timings":{"listen":0.2,"think":1,"speak":1},
                 "state":{"remplies":{"0":"té"},"immobile":0},"filled":[0],"refused":null,"end":"missed"}
                """.utf8))
        }
        let client = LessonClient(baseURL: try #require(URL(string: "https://lecons.test")), session: session)
        let reply = try await client.turn(audio: Data("a".utf8), mission: entry.lesson.mission.raw, state: .object([:]),
                                          history: [ConversationMessage(role: .assistant, content: "Hola")], level: "A1")
        #expect(reply.audio == Data("m4a".utf8) && reply.filled == [0] && reply.end == .missed)
        #expect(reply.state.text == #"{"immobile":0,"remplies":{"0":"té"}}"#)
    }
}
