import Foundation

/// Les corrections d'un récapitulatif ou d'un écrit, partagées entre celles qu'on montre
/// et celles qu'on replie (chantier 1 de la revue du 2026-12-07) : dix corrections
/// dont huit détails noient les deux qui comptent.
///
/// Le rang vient de la gravité donnée par le serveur (compréhension, objectif, faute,
/// détail), puis, à gravité égale, d'une faute qui revient (`ErrorPatterns`), puis de
/// l'ordre du serveur. Trois au plus sont montrées, une seule par point (`tag`), et les
/// détails seulement quand il n'y a rien d'autre.
struct CorrectionPriority: Equatable {
    static let shownAtMost = 3

    let shown: [ConversationCorrection]
    let folded: [ConversationCorrection]

    init(_ corrections: [ConversationCorrection], earlier: ErrorPatterns = ErrorPatterns()) {
        // Des corrections d'avant la gravité : rien pour les trier honnêtement, tout se montre.
        guard corrections.contains(where: { $0.severity != nil }) else {
            shown = corrections
            folded = []
            return
        }
        // Les positions d'origine, rangées : deux corrections identiques restent deux.
        let ranked = corrections.indices.sorted {
            Self.rank(corrections[$0], $0, earlier).lexicographicallyPrecedes(Self.rank(corrections[$1], $1, earlier))
        }
        var picked = Self.pick(ranked.filter { Self.severity(of: corrections[$0]) != .detail }, in: corrections)
        if picked.isEmpty { picked = Self.pick(ranked, in: corrections) }
        shown = ranked.filter(picked.contains).map { corrections[$0] }
        folded = ranked.filter { !picked.contains($0) }.map { corrections[$0] }
    }

    /// Sans gravité, une correction compte comme une faute.
    static func severity(of correction: ConversationCorrection) -> ConversationCorrection.Severity {
        correction.severity ?? .fault
    }

    /// Les fautes repliées sont-elles toutes des détails ?
    var foldedAreDetails: Bool {
        !folded.isEmpty && folded.allSatisfy { Self.severity(of: $0) == .detail }
    }

    private static func rank(_ correction: ConversationCorrection, _ offset: Int,
                             _ earlier: ErrorPatterns) -> [Int] {
        let order = ConversationCorrection.Severity.allCases.firstIndex(of: severity(of: correction)) ?? 0
        let recurs = (earlier.pattern(for: correction)?.productions ?? 0) >= ErrorPatterns.watchThreshold
        return [order, recurs ? 0 : 1, offset]
    }

    /// Trois positions au plus, une par point, dans l'ordre des candidates.
    private static func pick(_ candidates: [Int], in corrections: [ConversationCorrection]) -> Set<Int> {
        var seen = Set<String>()
        var picked = Set<Int>()
        for index in candidates where picked.count < shownAtMost {
            if let key = corrections[index].tag.flatMap(ErrorPatterns.key) {
                guard seen.insert(key).inserted else { continue }
            }
            picked.insert(index)
        }
        return picked
    }
}
