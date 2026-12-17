import Foundation

/// Les sons qu'un francophone rate, et que le serveur repère (#44).
enum SpanishTarget: String, CaseIterable, Hashable, Sendable {
    /// `z`, `ce`, `ci` : le th anglais, souvent dit [s].
    case theta
    /// `j`, `ge`, `gi` : souvent dite comme un r français.
    case jota
    /// `r` et `rr` : souvent dits au fond de la gorge.
    case r
    /// `v` : un b en espagnol, souvent dit [v]. Le `b` écrit, lui, n'est jamais dit
    /// [v] par un francophone : il n'y a rien à y travailler.
    case v
}

/// Une phrase du texte du jour à répéter, avec la voix d'Elena.
struct DrillSentence: Identifiable, Hashable {
    /// La place de la phrase dans le texte du jour, à partir de 0.
    let index: Int
    let text: String
    /// La voix de la phrase (`absorption/<séance>/NN.m4a`).
    let audio: URL?
    let targets: Set<SpanishTarget>
    /// La phrase emploie l'objectif du jour (`objective_hits`).
    var objective = false

    var id: Int { index }
}

/// Le choix des phrases du shadowing, au bloc 2 : après l'écoute du texte du jour, on en
/// répète quelques phrases (décidé le 2026-12-16, `docs/moteur-adaptatif.md`).
enum PronunciationDrill {

    /// Cinq phrases au plus : deux de l'objectif, trois sur les sons faibles.
    static let size = 5
    static let objectiveQuota = 2
    /// Plus court, il y a peu à juger. Plus long, la prise devient une lecture, et
    /// l'erreur se perd.
    static let wordRange = 4...12

    /// Les sons à travailler dans une phrase, repérés à l'orthographe, sans le serveur.
    static func targets(in text: String) -> Set<SpanishTarget> {
        // Mot par mot, minuscules et sans accents : « cénit » vaut « cenit », et le
        // « c » final d'un mot ne se lie pas au « e » du suivant.
        let words = SpanishMatch.words(in: text).map { String(SpanishMatch.fold(String(text[$0])).folded) }
        var found = Set<SpanishTarget>()
        for word in words {
            if word.contains("z") || word.contains("ce") || word.contains("ci") { found.insert(.theta) }
            if word.contains("j") || word.contains("ge") || word.contains("gi") { found.insert(.jota) }
            if word.contains("r") { found.insert(.r) }
            if word.contains("v") { found.insert(.v) }
        }
        return found
    }

    /// Le nombre de mots à dire : un tiret de dialogue n'en est pas un.
    static func wordCount(_ text: String) -> Int {
        SpanishMatch.words(in: text).filter { !SpanishMatch.fold(String(text[$0])).folded.isEmpty }.count
    }

    /// Les phrases du texte du jour à répéter, dans l'ordre du texte.
    ///
    /// - d'abord deux phrases de l'objectif (`objective_hits`), avec ou sans son à travailler ;
    /// - puis des phrases qui contiennent les sons les plus ratés (`focus`, le plus raté
    ///   d'abord, chacun au moins une fois s'il le peut) ;
    /// - puis, jusqu'à cinq, des phrases qui contiennent n'importe quel son à travailler,
    ///   en couvrant d'abord les sons absents.
    ///
    /// Seules comptent les phrases de 4 à 12 mots qui ont leur voix ; une phrase écrite
    /// deux fois n'est prise qu'une fois. Moins de candidates : moins de phrases.
    static func shadowing<G: RandomNumberGenerator>(text: AbsorptionText, focus: [SpanishTarget],
                                                    audio: (Int) -> URL?,
                                                    using generator: inout G) -> [DrillSentence] {
        var seen = Set<String>()
        var pool: [DrillSentence] = []
        for (index, sentence) in text.sentences.enumerated() {
            guard wordRange.contains(wordCount(sentence.es)), let url = audio(index),
                  seen.insert(String(SpanishMatch.fold(sentence.es).folded)).inserted
            else { continue }
            pool.append(DrillSentence(index: index, text: sentence.es, audio: url,
                                      targets: targets(in: sentence.es), objective: text.isObjectiveHit(index)))
        }
        pool.shuffle(using: &generator)

        var picked: [DrillSentence] = []
        func take(where match: (DrillSentence) -> Bool) -> Bool {
            guard picked.count < size, let index = pool.firstIndex(where: match) else { return false }
            picked.append(pool.remove(at: index))
            return true
        }
        // L'objectif d'abord.
        while picked.count < objectiveQuota, take(where: \.objective) {}
        // Chacun des sons faibles, puis d'autres phrases qui en contiennent un.
        for target in focus { _ = take { $0.targets.contains(target) } }
        while take(where: { !$0.targets.isDisjoint(with: focus) }) {}
        // Le reste : les sons pas encore présents, les plus rares d'abord, puis n'importe lequel.
        let rarestFirst = SpanishTarget.allCases.sorted { a, b in
            let (ca, cb) = (pool.count { $0.targets.contains(a) }, pool.count { $0.targets.contains(b) })
            return ca != cb ? ca < cb : a.rawValue < b.rawValue
        }
        for target in rarestFirst where !picked.contains(where: { $0.targets.contains(target) }) {
            _ = take { $0.targets.contains(target) }
        }
        while take(where: { !$0.targets.isEmpty }) {}
        return picked.sorted { $0.index < $1.index }
    }

    static func shadowing(text: AbsorptionText, focus: [SpanishTarget], audio: (Int) -> URL?) -> [DrillSentence] {
        var generator = SystemRandomNumberGenerator()
        return shadowing(text: text, focus: focus, audio: audio, using: &generator)
    }

    /// Les sons de `focus` que les phrases travaillent vraiment : un son sans phrase
    /// n'est pas annoncé.
    static func announced(_ focus: [SpanishTarget], in sentences: [DrillSentence]) -> [SpanishTarget] {
        focus.filter { target in sentences.contains { $0.targets.contains(target) } }
    }
}
