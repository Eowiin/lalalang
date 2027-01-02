import Foundation
import Testing
@testable import AssimilES

/// Un hasard rejouable : le même germe donne toujours le même tirage.
private func phone(_ expected: String, fault: Bool = false, hint: Bool = false) -> JudgedPhone {
    JudgedPhone(expected: expected, heard: fault || hint ? "?" : nil, fault: fault, reason: nil, hint: hint,
                tip: nil, score: nil, threshold: nil, start: nil, end: nil)
}

private func take(_ phones: [JudgedPhone], daysAgo: Double = 1, attempt: Int = 1,
                  now: Date) -> PhonemeStats.Take {
    PhonemeStats.Take(judgedAt: now.addingTimeInterval(-daysAgo * 24 * 3600), attempt: attempt,
                      result: PronunciationResult(words: [JudgedWord(text: "mot", fault: phones.contains(where: \.fault),
                                                                     phonemes: phones)],
                                                  heard: "", seconds: 0.2))
}

@Suite("Profil : les sons les plus ratés")
struct PhonemeStatsTests {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Chaque son attendu compte, ses fautes à part ; un indice n'est pas une faute")
    func counts() {
        let stats = PhonemeStats(takes: [take([phone("θ", fault: true), phone("θ"), phone("x"),
                                               phone("r", hint: true), phone("s", fault: true)], now: now)],
                                 now: now)
        #expect(stats.counts[.theta] == PhonemeStats.Count(expected: 2, faults: 1))
        #expect(stats.counts[.jota] == PhonemeStats.Count(expected: 1, faults: 0))
        #expect(stats.counts[.r] == PhonemeStats.Count(expected: 1, faults: 0))
        // Le s n'est pas un son travaillé : il n'est compté nulle part.
        #expect(stats.counts.count == 3)
    }

    @Test("Les deux r font un son, le b et le β vont vers le v")
    func families() {
        #expect(PhonemeStats.target(of: "r") == .r)
        #expect(PhonemeStats.target(of: "ɾ") == .r)
        #expect(PhonemeStats.target(of: "β") == .v)
        #expect(PhonemeStats.target(of: "b") == .v)
        #expect(PhonemeStats.target(of: "x") == .jota)
        #expect(PhonemeStats.target(of: "θ") == .theta)
        #expect(PhonemeStats.target(of: "a") == nil)
    }

    @Test("Seule la première prise compte, et seulement le dernier mois")
    func window() {
        let stats = PhonemeStats(takes: [
            take([phone("θ", fault: true)], now: now),
            take([phone("θ")], attempt: 2, now: now),          // juste après le conseil
            take([phone("θ", fault: true)], daysAgo: 31, now: now),  // trop ancienne
        ], now: now)
        #expect(stats.counts[.theta] == PhonemeStats.Count(expected: 1, faults: 1))
    }

    @Test("Les plus ratés : assez vus, ratés au moins une fois, le plus fort taux d'abord")
    func weakest() {
        let takes = (0..<6).map { i in
            take([phone("θ", fault: i < 3),     // 3 sur 6
                  phone("x", fault: i < 5),     // 5 sur 6
                  phone("r"),                   // jamais raté
                  ] + (i < 2 ? [phone("β", fault: true)] : []),  // 2 sur 2 : pas assez vu
                 now: now)
        }
        let stats = PhonemeStats(takes: takes, now: now)
        #expect(stats.weakest() == [.jota, .theta])
        #expect(stats.weakest(1) == [.jota])
    }

    @Test("Sans historique, aucun son visé")
    func empty() {
        #expect(PhonemeStats(takes: [], now: now).weakest().isEmpty)
    }
}

@Suite("Profil : la ligne des sons visés")
struct FocusedDrillTests {

    @Test("La ligne de l'écran")
    func focusText() {
        #expect(PronunciationView.focusText([]) == nil)
        #expect(PronunciationView.focusText([.theta]) == "Aujourd'hui : surtout le th anglais")
        #expect(PronunciationView.focusText([.jota, .theta]) == "Aujourd'hui : surtout la jota et le th anglais")
    }
}
