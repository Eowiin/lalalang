import Foundation
import Observation
import SwiftData

/// Les étapes d'une leçon. Le numéro est celui qu'on garde (`UnitLessonProgress`), pas
/// l'ordre à l'écran : lire est arrivé après les autres, et se place au milieu.
enum LessonStep: Int, CaseIterable, Identifiable {
    case listen = 0, understand, say, write, mission, read, test

    /// Celles de cette leçon, dans l'ordre : seulement ce que ses données contiennent.
    static func steps(of lesson: LearningUnit.Lesson) -> [LessonStep] {
        var steps: [LessonStep] = []
        if lesson.co != nil { steps.append(.listen) }
        if !lesson.words.isEmpty || lesson.grammar != nil { steps.append(.understand) }
        if lesson.ce != nil { steps.append(.read) }
        if !lesson.phrases.isEmpty { steps.append(.say) }
        if !lesson.writing.complete.isEmpty || !lesson.writing.brief.isEmpty { steps.append(.write) }
        steps.append(.mission)
        if lesson.test?.isEmpty == false { steps.append(.test) }
        return steps
    }

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .listen: "Écouter"
        case .understand: "Comprendre"
        case .read: "Lire"
        case .say: "Dire"
        case .write: "Écrire"
        case .mission: "Mission"
        case .test: "Test final"
        }
    }

    func summary(of lesson: LearningUnit.Lesson) -> String {
        switch self {
        case .listen: "Le dialogue, puis quelques questions"
        case .understand: "Les mots et un point de grammaire"
        case .read: "Un texte, puis quelques questions"
        case .say: "Répéter, puis parler de mémoire"
        case .write: lesson.writing.brief.isEmpty ? "Compléter des phrases"
            : lesson.writing.complete.isEmpty ? "Écrire un petit texte" : "Compléter, puis écrire un petit texte"
        case .mission: lesson.mission.isWritten ? "Répondre à un message" : "Parler pour de vrai"
        case .test: "Un dialogue et un texte nouveaux"
        }
    }

    /// L'étape demande le PC. Écrire commence sans lui : seule la correction en a besoin.
    func needsServer(in lesson: LearningUnit.Lesson) -> Bool { self == .say || self == .mission && !lesson.mission.isWritten }
}

/// Où l'on en est d'une leçon. Pas « LessonProgress » : une table d'Assimil portait ce nom.
@Model
final class UnitLessonProgress {
    /// « a1_manger_dehors/l1 ».
    @Attribute(.unique) var key: String = ""
    var doneSteps: [Int] = []
    var updatedAt: Date = Date.now
    var completedAt: Date?

    init(key: String) { self.key = key }

    func isDone(_ step: LessonStep) -> Bool { doneSteps.contains(step.rawValue) }
    func next(in steps: [LessonStep]) -> LessonStep? { steps.first { !isDone($0) } }

    func finish(_ step: LessonStep, of steps: [LessonStep], at now: Date = .now) {
        if !isDone(step) { doneSteps.append(step.rawValue) }
        updatedAt = now
        if next(in: steps) == nil, completedAt == nil { completedAt = now }
    }

    @MainActor
    static func of(_ key: String, in context: ModelContext) -> UnitLessonProgress {
        let found = try? context.fetch(FetchDescriptor<UnitLessonProgress>(predicate: #Predicate { $0.key == key })).first
        if let found { return found }
        let new = UnitLessonProgress(key: key)
        context.insert(new)
        return new
    }
}

/// Le temps passé dans une étape, mesuré entre deux gestes. Une classe : la faire avancer ne
/// redessine pas l'étape.
final class LessonClock {
    /// Un silence plus long ne compte que pour deux minutes : le téléphone posé ne fait pas
    /// du temps d'étude.
    static let maxGap: Double = 120

    private var last: Date?
    private var banked: Double = 0

    /// L'apprenant est là : l'étape s'ouvre, il touche l'écran, il écrit.
    func touch(at now: Date = .now) {
        if let last { banked += min(max(0, now.timeIntervalSince(last)), Self.maxGap) }
        last = now
    }

    /// Le temps pas encore inscrit. L'horloge s'arrête jusqu'au prochain geste.
    func stop(at now: Date = .now) -> Double {
        if last != nil { touch(at: now) }
        last = nil
        defer { banked = 0 }
        return banked
    }
}

/// Les mots à retrouver : le français, trois mots espagnols. Un mot raté revient à la fin ;
/// c'est fini quand chacun a été retrouvé une fois du premier coup.
struct WordQuiz {
    private(set) var queue: [LearningUnit.Word]
    private let all: [LearningUnit.Word]
    private(set) var options: [LearningUnit.Word] = []
    /// Le choix raté de la question en cours.
    private(set) var wrong: LearningUnit.Word?
    private(set) var answered = false

    init(words: [LearningUnit.Word]) {
        all = words
        queue = words.shuffled()
        draw()
    }

    var current: LearningUnit.Word? { queue.first }
    var found: Int { all.count - queue.count }
    var count: Int { all.count }

    mutating func choose(_ word: LearningUnit.Word) {
        guard !answered, let current else { return }
        answered = true
        wrong = word == current ? nil : word
    }

    mutating func next() {
        guard answered else { return }
        let word = queue.removeFirst()
        if wrong != nil { queue.append(word) }
        draw()
    }

    private mutating func draw() {
        answered = false
        wrong = nil
        guard let current else { return options = [] }
        options = (all.filter { $0 != current }.shuffled().prefix(2) + [current]).shuffled()
    }
}

/// Une phrase à dire : la répéter, la redire de mémoire, puis en changer un élément. Deux
/// essais au plus à chaque fois, et on peut toujours passer.
@Observable
@MainActor
final class PhraseDrill {
    enum Stage: Int, CaseIterable { case `repeat`, recall, swap }

    enum Phase: Equatable {
        case ready, recording, judging
        case judged(Feedback)
        case failed(String)
        case micDenied
    }

    struct Feedback: Equatable {
        let heard: String
        let missing: [String]
        /// Un seul conseil de prononciation à la fois.
        let tip: String?
        var isGood: Bool { missing.isEmpty && tip == nil }
    }

    /// Une phrase qui vient d'être jugée. `sounds` : le jugement de la prononciation, s'il y en a un.
    struct Judged {
        let stage: Stage
        let index: Int
        let text: String
        let attempt: Int
        let isComplete: Bool
        let sounds: PronunciationResult?
    }

    static let maxAttempts = 2

    /// Prévenu de chaque phrase jugée, pour garder ce qui nourrit les Progrès.
    var onJudged: ((Judged) -> Void)?

    let phrases: [LearningUnit.Drill]
    private(set) var index = 0
    private(set) var stage: Stage = .repeat
    private(set) var phase: Phase = .ready
    private(set) var attempts = 0

    private let service: any LessonService
    private let pronunciation: (any PronunciationService)?
    private let sound: any ConversationSound
    private var pending: Data?

    init(phrases: [LearningUnit.Drill], service: any LessonService, pronunciation: (any PronunciationService)?,
         sound: any ConversationSound) {
        self.phrases = phrases
        self.service = service
        self.pronunciation = pronunciation
        self.sound = sound
    }

    var phrase: LearningUnit.Drill? { index < phrases.count ? phrases[index] : nil }
    var isFinished: Bool { phrase == nil }
    /// La phrase attendue à ce moment.
    var expected: LearningUnit.Phrase? {
        phrase.map { stage == .swap ? $0.swap : LearningUnit.Phrase(es: $0.es, fr: $0.fr) }
    }
    /// Le texte espagnol est à l'écran : en répétant, et une fois la phrase jugée.
    var showsSpanish: Bool {
        if case .judged = phase { return true }
        return stage == .repeat
    }
    var canRetry: Bool {
        guard case .judged(let feedback) = phase else { return false }
        return !feedback.isGood && attempts < Self.maxAttempts
    }

    func toggleMic() async {
        switch phase {
        case .ready, .micDenied, .judged:
            sound.stopPlayback()
            phase = await sound.startRecording { _ in } ? .recording : .micDenied
        case .recording:
            guard let take = sound.stopRecording(), !take.isEmpty else { return phase = .ready }
            await judge(take)
        case .judging, .failed:
            break
        }
    }

    func resend() async {
        guard case .failed = phase else { return }
        guard let pending else { return phase = .ready }
        await judge(pending)
    }

    /// Redire plutôt que renvoyer la même prise.
    func restart() {
        pending = nil
        phase = .ready
    }

    func next() {
        guard phase != .recording, phase != .judging else { return }
        if let following = Stage(rawValue: stage.rawValue + 1) {
            stage = following
        } else {
            stage = .repeat
            index += 1
        }
        attempts = 0
        pending = nil
        phase = .ready
    }

    private func judge(_ take: Data) async {
        guard let expected else { return }
        pending = take
        phase = .judging
        do {
            let listened = try await service.listen(audio: take, text: expected.es)
            var tip: String?, judgement: PronunciationResult?
            // Les sons ne se jugent que si les bons mots y sont, sur les phrases prévues, en répétant.
            if stage == .repeat, listened.missing.isEmpty, let sounds = phrase?.sounds, let pronunciation {
                // Un conseil qui manque ne fait pas échouer la phrase.
                judgement = try? await pronunciation.judge(audio: take, text: expected.es)
                tip = judgement.flatMap { Self.tip($0, sounds: sounds) }
            }
            attempts += 1
            pending = nil
            phase = .judged(Feedback(heard: listened.heard, missing: listened.missing, tip: tip))
            onJudged?(Judged(stage: stage, index: index, text: expected.es, attempt: attempts,
                             isComplete: listened.missing.isEmpty, sounds: judgement))
        } catch {
            phase = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// Le premier son fautif parmi ceux que la leçon travaille.
    static func tip(_ result: PronunciationResult, sounds: [String]) -> String? {
        // Le contenu écrit « r » et « v » ; le juge attend « ɾ », et « b » ou « β ».
        let families: [String: Set<String>] = ["r": ["r", "ɾ"], "v": ["b", "β"]]
        let watched = sounds.reduce(into: Set<String>()) { $0.formUnion(families[$1] ?? [$1]) }
        for word in result.words {
            if let phone = word.phonemes.first(where: { $0.fault && watched.contains($0.expected) }) {
                return "« \(word.text) » : " + (phone.tip ?? SpanishSounds.correction(for: phone))
            }
        }
        return nil
    }
}

/// La mission orale. Le serveur décide des cases et de la fin ; ici, l'échange, l'aide, et
/// le droit de reprendre une phrase mal entendue.
@Observable
@MainActor
final class MissionSession {
    enum Phase: Equatable {
        case opening, ready, recording, waiting
        case failed(String)
        case micDenied
        case ended(MissionReply.End)
    }

    let mission: LearningUnit.Mission
    let level: String
    private(set) var lines: [ConversationLine] = []
    private(set) var filled: Set<Int> = []
    private(set) var phase: Phase = .opening
    private(set) var playingLine: ConversationLine.ID?
    /// L'aide demandée sur une case : l'indice, puis le modèle.
    private(set) var help: (box: Int, showsModel: Bool)?

    private let service: any LessonService
    private let sound: any ConversationSound
    private var state: JSONValue = .object([:])
    /// D'avant le dernier tour, pour le reprendre.
    private var before: (lines: [ConversationLine], filled: Set<Int>, state: JSONValue)?
    private var pending: Data?

    init(mission: LearningUnit.Mission, level: String, service: any LessonService, sound: any ConversationSound) {
        self.mission = mission
        self.level = level
        self.service = service
        self.sound = sound
    }

    /// Ce que l'écran montre : la carte, puis ce qui s'y ajoute (une addition).
    var visible: String {
        guard let shown = mission.shown, filled.contains(shown.after) else { return mission.visible }
        return mission.visible + "\n" + shown.text
    }
    var nextBox: Int? { mission.boxes.indices.first { !filled.contains($0) } }
    var missed: [LearningUnit.Mission.Box] { mission.boxes.indices.filter { !filled.contains($0) }.map { mission.boxes[$0] } }
    var canUndo: Bool { (phase == .ready || phase == .micDenied) && before != nil }

    func open() async {
        guard lines.isEmpty, let opening = mission.opening else { return }
        phase = .opening
        do {
            let line = ConversationLine(speaker: .partner, text: opening, audio: try await service.say(opening))
            lines = [line]
            phase = .ready
            play(line)
        } catch {
            phase = .failed(Self.message(error))
        }
    }

    func toggleMic() async {
        switch phase {
        case .ready, .micDenied:
            stopPlayback()
            phase = await sound.startRecording { _ in } ? .recording : .micDenied
        case .recording:
            guard let take = sound.stopRecording(), !take.isEmpty else { return phase = .ready }
            await send(take)
        default:
            break
        }
    }

    func cancelRecording() {
        guard phase == .recording else { return }
        _ = sound.stopRecording()
        phase = .ready
    }

    func retry() async {
        guard case .failed = phase else { return }
        if let pending { await send(pending) } else { await open() }
    }

    /// Oublier la prise qui n'est pas passée, et reparler.
    func speakAgain() {
        guard case .failed = phase, !lines.isEmpty else { return }
        pending = nil
        phase = .ready
    }

    /// « Ce n'est pas ce que j'ai dit » : le dernier tour s'efface, la scène reprend juste avant.
    func undo() {
        guard canUndo, let before else { return }
        stopPlayback()
        (lines, filled, state) = before
        self.before = nil
        phase = .ready
    }

    /// Un premier appui donne l'indice de la prochaine case, un second le modèle.
    func askHelp() {
        guard let box = nextBox else { return }
        help = (box, help?.box == box)
    }

    func replay(_ line: ConversationLine) {
        guard phase != .recording else { return }
        if playingLine == line.id { return stopPlayback() }
        play(line)
    }

    func stopPlayback() {
        sound.stopPlayback()
        playingLine = nil
    }

    private func send(_ take: Data) async {
        phase = .waiting
        pending = take
        let history = lines.map { ConversationMessage(role: $0.speaker == .learner ? .user : .assistant, content: $0.text) }
        do {
            let turn = try await service.turn(audio: take, mission: mission.raw, state: state, history: history, level: level)
            before = (lines, filled, state)
            pending = nil
            state = turn.state
            filled.formUnion(turn.filled)
            if let help, filled.contains(help.box) { self.help = nil }
            let line = ConversationLine(speaker: .partner, text: turn.reply, audio: turn.audio)
            lines += [ConversationLine(speaker: .learner, text: turn.heard), line]
            phase = turn.end.map(Phase.ended) ?? .ready
            play(line)
        } catch {
            phase = .failed(Self.message(error))
        }
    }

    private func play(_ line: ConversationLine) {
        guard let audio = line.audio, !audio.isEmpty else { return }
        playingLine = line.id
        sound.play(audio) { [weak self] in
            if self?.playingLine == line.id { self?.playingLine = nil }
        }
    }

    private static func message(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
