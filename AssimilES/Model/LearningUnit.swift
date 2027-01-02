import Foundation

/// Une unité (`unites/<niveau>/<nom>.json`), embarquée telle quelle avec ses voix. Rien
/// dans l'app ne connaît une unité ni une leçon : les écrans lisent ces données.
struct LearningUnit: Decodable, Identifiable, Sendable {
    let id: String
    let number: Int
    let level: String
    let title: String
    /// « Je peux… » : ce qu'on sait faire à la fin.
    let canDo: String
    /// Les dessins de l'unité sur le chemin (SF Symbols) : le premier est le sien.
    let symbols: [String]?
    let words: [Word]
    let grammar: [Grammar]
    let culture: [String]
    /// « No entiendo », etc. Absent tant que l'unité n'est pas découpée, comme `lessons`.
    let rescue: [Phrase]?
    let lessons: [Lesson]?
    let co: [Dialogue]
    let ce: [Reading]

    private enum CodingKeys: String, CodingKey {
        case id, number, level, title, canDo = "can_do", symbols, words, grammar, culture, rescue, lessons, co, ce
    }

    struct Phrase: Decodable, Equatable, Sendable {
        let es: String
        let fr: String
    }

    struct Word: Decodable, Equatable, Sendable {
        let es: String
        let fr: String
        let note: String?
        let example: Example
    }

    /// La phrase d'un mot ; `form` : le mot tel qu'il y est écrit.
    struct Example: Decodable, Equatable, Sendable {
        let es: String
        let form: String
        let fr: String
    }

    struct Grammar: Decodable, Sendable {
        let title: String
        let lines: [String]
        let examples: [Phrase]
    }

    /// Une question à choix. `why` : l'explication, donnée après la réponse.
    struct Question: Decodable, Equatable, Sendable {
        let q: String
        let options: [String]
        let answer: Int
        let why: String
    }

    struct Dialogue: Decodable, Sendable {
        let id: String
        let title: String
        /// [qui parle, ce qu'il dit].
        let lines: [[String]]
        /// Absent tant que l'unité n'est pas découpée.
        let linesFR: [String]?
        let questions: [Question]

        private enum CodingKeys: String, CodingKey { case id, title, lines, linesFR = "lines_fr", questions }
    }

    /// Un texte à lire : une carte, un message, des avis… Tous passent par le même écran.
    struct Reading: Decodable, Sendable {
        let id: String
        let title: String
        let text: String
        /// Absent tant que l'unité n'est pas découpée.
        let textFR: String?
        let questions: [Question]

        private enum CodingKeys: String, CodingKey { case id, title, text, textFR = "text_fr", questions }
    }

    struct Lesson: Decodable, Identifiable, Sendable {
        let id: String
        let title: String
        let goal: String
        let co: String?
        let ce: String?
        let gist: Question?
        let words: [String]
        let grammar: String?
        let phrases: [Drill]
        let recognise: [Recognition]
        let writing: Writing
        let culture: [Int]
        let mission: Mission
        /// Les textes du test final de l'unité, dans sa dernière leçon.
        let test: [String]?
        /// Pas encore relue ni essayée : elle ne se montre pas, même si l'app sait la jouer.
        let hidden: Bool?

        /// L'app sait jouer toute la leçon.
        var isPlayable: Bool {
            hidden != true && ["oral", "written"].contains(mission.kind) && (co == nil) == (gist == nil)
        }
    }

    /// Une phrase à dire, et sa variante. `sounds` : les sons à faire juger.
    struct Drill: Decodable, Equatable, Sendable {
        let es: String
        let fr: String
        let swap: Phrase
        let sounds: [String]?
    }

    struct Recognition: Decodable, Equatable, Sendable {
        let es: String
        let options: [String]
        let answer: Int
    }

    struct Writing: Decodable, Sendable {
        let complete: [Blank]
        /// Vides quand l'écrit de la leçon est sa mission.
        let brief: String
        let checks: [String]
        let model: String
        /// Le texte à garder sous les yeux pour écrire (la carte où l'on choisit).
        let source: String?

        private enum CodingKeys: String, CodingKey { case complete, brief, checks, model, source }

        /// La mission écrite se corrige comme le petit texte d'une leçon.
        init(mission: Mission) {
            complete = []
            brief = mission.brief
            checks = mission.boxes.map { "\($0.label) : \($0.hint)" }
            model = mission.model ?? ""
            source = nil
        }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            complete = try values.decode([Blank].self, forKey: .complete)
            brief = try values.decodeIfPresent(String.self, forKey: .brief) ?? ""
            checks = try values.decodeIfPresent([String].self, forKey: .checks) ?? []
            model = try values.decodeIfPresent(String.self, forKey: .model) ?? ""
            source = try values.decodeIfPresent(String.self, forKey: .source)
        }
    }

    struct Blank: Decodable, Equatable, Sendable {
        let prompt: String
        let answer: String
        let fr: String

        var full: String { prompt.replacingOccurrences(of: "___", with: answer) }

        /// La casse ne compte pas ; un accent, si.
        func accepts(_ typed: String) -> Bool {
            typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == answer.lowercased()
        }
    }

    /// Ce que l'écran montre d'une mission. `raw` part au serveur tel quel : le moteur en
    /// lit bien plus (`server/app/missions.py`).
    struct Mission: Decodable, Sendable {
        let kind: String
        let brief: String
        let visible: String
        let visibleFR: String?
        let shown: Shown?
        let boxes: [Box]
        let opening: String?
        /// Un exemple de réponse, pour une mission écrite.
        let model: String?
        let raw: JSONValue

        var isWritten: Bool { kind == "written" }
        /// Le message auquel on répond.
        var reading: Reading? {
            visible.isEmpty ? nil : Reading(id: "mission", title: "À lire", text: visible, textFR: visibleFR, questions: [])
        }

        struct Shown: Decodable, Sendable { let after: Int; let text: String }
        struct Box: Decodable, Sendable { let label: String; let hint: String; let model: String }

        private enum CodingKeys: String, CodingKey { case kind, brief, visible, visibleFR = "visible_fr", shown, boxes, opening, model }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            kind = try values.decode(String.self, forKey: .kind)
            brief = try values.decode(String.self, forKey: .brief)
            visible = try values.decode(String.self, forKey: .visible)
            visibleFR = try values.decodeIfPresent(String.self, forKey: .visibleFR)
            model = try values.decodeIfPresent(String.self, forKey: .model)
            shown = try values.decodeIfPresent(Shown.self, forKey: .shown)
            boxes = try values.decode([Box].self, forKey: .boxes)
            opening = try values.decodeIfPresent(String.self, forKey: .opening)
            raw = try JSONValue(from: decoder)
        }
    }

    func dialogue(_ id: String?) -> Dialogue? { co.first { $0.id == id } }
    func reading(_ id: String?) -> Reading? { ce.first { $0.id == id } }
    func grammar(_ title: String?) -> Grammar? { grammar.first { $0.title == title } }
    /// Les mots d'une leçon, dans son ordre.
    func words(of lesson: Lesson) -> [Word] { lesson.words.compactMap { es in words.first { $0.es == es } } }

    /// Toutes les phrases apprises dans l'unité, justes par définition : le correcteur les
    /// reçoit pour ne pas « corriger » une phrase construite comme elles.
    var taughtPhrases: [String] {
        (lessons ?? []).flatMap { $0.phrases.flatMap { [$0.es, $0.swap.es] } } + grammar.flatMap { $0.examples.map(\.es) }
    }
}

/// Les unités du paquet, dans l'ordre de la carte.
enum UnitCatalog {
    static let all: [LearningUnit] = load(from: Bundle.main.resourceURL?.appendingPathComponent("unites"))

    static func load(from folder: URL?) -> [LearningUnit] {
        guard let folder, let levels = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return [] }
        return levels
            .flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            .filter { $0.pathExtension == "json" }
            .compactMap { file in
                do {
                    return try JSONDecoder().decode(LearningUnit.self, from: Data(contentsOf: file))
                } catch {
                    // Les tests comptent les unités : un fichier illisible s'y voit.
                    print("Unité illisible, \(file.lastPathComponent) : \(error)")
                    return nil
                }
            }
            .sorted { $0.number < $1.number }
    }

    /// Une leçon que l'app sait jouer, avec son unité.
    struct Entry: Identifiable, Hashable {
        let unit: LearningUnit
        let lesson: LearningUnit.Lesson
        /// Sa place dans l'unité, à partir de 1.
        let position: Int
        var id: String { unit.id + "/" + lesson.id }
        static func == (a: Entry, b: Entry) -> Bool { a.id == b.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    static func playable(in units: [LearningUnit] = all) -> [Entry] {
        units.flatMap { unit in
            (unit.lessons ?? []).enumerated().filter { $1.isPlayable }.map { Entry(unit: unit, lesson: $1, position: $0 + 1) }
        }
    }
}

/// Les voix d'une unité, embarquées : une réplique par fichier, et une par mot ou phrase.
struct UnitAudio {
    let unitID: String
    var folder: URL? = Bundle.main.resourceURL?.appendingPathComponent("unites/audio")

    /// Le nom de fichier d'une phrase, d'après ses lettres : le même calcul que `nom_audio`
    /// (`server/essais/unite.py`).
    static func name(_ text: String) -> String {
        let plain = text.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars
            .filter { $0.properties.generalCategory != .nonspacingMark }
        return String(String.UnicodeScalarView(plain))
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
            .joined(separator: "-")
    }

    func phrase(_ text: String) -> URL? { existing("phrases/\(Self.name(text)).m4a") }

    func line(_ dialogue: String, _ index: Int) -> URL? {
        existing(String(format: "%@-%02d.m4a", dialogue, index + 1))
    }

    private func existing(_ path: String) -> URL? {
        guard let url = folder?.appendingPathComponent(unitID).appendingPathComponent(path),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }
}

/// Du JSON gardé tel quel, pour le renvoyer sans rien en perdre.
enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), int(Int), double(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let v = try? value.decode(Bool.self) { self = .bool(v) }
        else if let v = try? value.decode(Int.self) { self = .int(v) }
        else if let v = try? value.decode(Double.self) { self = .double(v) }
        else if let v = try? value.decode(String.self) { self = .string(v) }
        else if let v = try? value.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try value.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case .bool(let v): try value.encode(v)
        case .int(let v): try value.encode(v)
        case .double(let v): try value.encode(v)
        case .string(let v): try value.encode(v)
        case .array(let v): try value.encode(v)
        case .object(let v): try value.encode(v)
        }
    }

    /// Clés triées : le même contenu donne toujours le même texte.
    var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
    }
}
