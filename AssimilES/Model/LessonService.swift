import Foundation

/// Un tour de mission, jugé par le serveur (`POST /mission/turn`).
struct MissionReply: Decodable, Equatable, Sendable {
    enum End: String, Decodable, Sendable { case success, missed }
    let heard: String
    let reply: String
    let audio: Data
    /// L'état de la scène, que l'app garde et renvoie sans le lire.
    let state: JSONValue
    /// Les cases que cette phrase vient de remplir.
    let filled: [Int]
    let end: End?
}

/// Une phrase redite (`POST /lesson/listen`) : les mots attendus qu'on n'a pas entendus.
struct Listened: Decodable, Equatable, Sendable {
    let heard: String
    let missing: [String]
}

/// Un texte corrigé (`POST /lesson/writing`).
struct LessonWritingReview: Decodable, Equatable, Sendable {
    let corrections: [ConversationCorrection]
    let correctedText: String
    /// Pour chaque élément demandé, s'il y est.
    let present: [Bool]

    var isClean: Bool { corrections.isEmpty && present.allSatisfy { $0 } }

    private enum CodingKeys: String, CodingKey { case corrections, correctedText = "corrected_text", present }
}

/// Ce que les leçons attendent du serveur. `LessonClient` le joint ; les tests, un faux.
protocol LessonService: Sendable {
    func turn(audio: Data, mission: JSONValue, state: JSONValue, history: [ConversationMessage],
              level: String) async throws -> MissionReply
    func listen(audio: Data, text: String) async throws -> Listened
    func review(text: String, writing: LearningUnit.Writing, visible: String, phrases: [String],
                level: String) async throws -> LessonWritingReview
    /// Une réplique, avec la voix de la conversation (`POST /tts`).
    func say(_ text: String) async throws -> Data
}

struct LessonClient: LessonService {
    let baseURL: URL
    var session: URLSession = .shared

    static let timeout: TimeInterval = 60

    private struct WritingBody: Encodable {
        let text: String
        let brief: String
        let checks: [String]
        /// Ce que l'élève a sous les yeux.
        let visible: String
        let phrases: [String]
        let level: String
    }

    private struct SpeechBody: Encodable { let sentences: [String] }
    private struct Speech: Decodable {
        struct Item: Decodable { let audio: Data }
        let audios: [Item]
    }

    func turn(audio: Data, mission: JSONValue, state: JSONValue, history: [ConversationMessage],
              level: String) async throws -> MissionReply {
        var form = MultipartForm()
        form.field("mission", mission.text)
        form.field("state", state.text)
        form.field("history", String(decoding: try JSONEncoder().encode(history), as: UTF8.self))
        form.field("level", level)
        form.audio("audio", filename: "tour.m4a", audio)
        return try await post("mission/turn", form.finished())
    }

    func listen(audio: Data, text: String) async throws -> Listened {
        var form = MultipartForm()
        form.field("text", text)
        form.audio("audio", filename: "phrase.m4a", audio)
        return try await post("lesson/listen", form.finished())
    }

    func review(text: String, writing: LearningUnit.Writing, visible: String, phrases: [String],
                level: String) async throws -> LessonWritingReview {
        try await post("lesson/writing", json(WritingBody(text: text, brief: writing.brief, checks: writing.checks,
                                                          visible: visible, phrases: phrases, level: level)))
    }

    func say(_ text: String) async throws -> Data {
        let speech: Speech = try await post("tts", json(SpeechBody(sentences: [text])))
        guard let audio = speech.audios.first?.audio else { throw ServerError.server("Le serveur n'a pas rendu de voix") }
        return audio
    }

    private func json(_ body: some Encodable) throws -> (body: Data, contentType: String) {
        (try JSONEncoder().encode(body), "application/json")
    }

    private func post<T: Decodable>(_ path: String, _ content: (body: Data, contentType: String)) async throws -> T {
        try await HomeServer.post(path, base: baseURL, body: content.body, contentType: content.contentType,
                                  timeout: Self.timeout, session: session, as: T.self)
    }
}

#if DEBUG
/// Le serveur imaginaire des tests d'interface : chaque phrase remplit la case suivante.
struct FakeLessonService: LessonService {
    func turn(audio: Data, mission: JSONValue, state: JSONValue, history: [ConversationMessage],
              level: String) async throws -> MissionReply {
        let done = history.filter { $0.role == .user }.count
        guard case .object(let fields) = mission, case .array(let boxes) = fields["boxes"],
              case .object(let box) = boxes[min(done, boxes.count - 1)], case .string(let model) = box["model"]
        else { throw ServerError.server("Mission illisible") }
        let last = done + 1 >= boxes.count
        return MissionReply(heard: model, reply: last ? "¡Gracias! Hasta luego." : "Muy bien. ¿Algo más?", audio: Data(),
                            state: .object(["tour": .int(done + 1)]), filled: [done], end: last ? .success : nil)
    }

    func listen(audio: Data, text: String) async throws -> Listened { Listened(heard: text, missing: []) }

    func review(text: String, writing: LearningUnit.Writing, visible: String, phrases: [String],
                level: String) async throws -> LessonWritingReview {
        // Un premier texte avec « una té » : une faute ; le texte repris : rien.
        let wrong = text.lowercased().contains("una té")
        return LessonWritingReview(
            corrections: wrong ? [ConversationCorrection(said: text, corrected: writing.model,
                                                         explanation: "« Té » est masculin : on dit « un té ».",
                                                         category: .grammar, tag: "genre")] : [],
            correctedText: wrong ? writing.model : text, present: writing.checks.map { _ in true })
    }

    func say(_ text: String) async throws -> Data { Data() }
}
#endif
