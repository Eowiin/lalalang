import Foundation
import Testing
@testable import AssimilES

/// Un hasard rejouable : le même germe donne toujours le même tirage.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}

@Suite("Prononciation : les sons repérés à l'orthographe")
struct SpanishTargetTests {

    @Test("θ : z, ce, ci")
    func theta() {
        #expect(PronunciationDrill.targets(in: "La cena") == [.theta])
        #expect(PronunciationDrill.targets(in: "Cinco") == [.theta])
        #expect(PronunciationDrill.targets(in: "Azul") == [.theta])
        // « ca », « co » se disent [k].
        #expect(PronunciationDrill.targets(in: "Casa, cosa") == [])
    }

    @Test("Jota : j, ge, gi ; pas gue, gui")
    func jota() {
        #expect(PronunciationDrill.targets(in: "La gente") == [.jota])
        #expect(PronunciationDrill.targets(in: "Jamón") == [.jota])
        #expect(PronunciationDrill.targets(in: "Gigante") == [.jota])
        #expect(PronunciationDrill.targets(in: "Sigue la guía") == [])
    }

    @Test("r et rr, v ; le b écrit ne compte pas")
    func rAndV() {
        #expect(PronunciationDrill.targets(in: "El perro") == [.r])
        #expect(PronunciationDrill.targets(in: "Un vaso") == [.v])
        #expect(PronunciationDrill.targets(in: "Bueno, bien") == [])
    }

    @Test("Accents et majuscules ne changent rien, et deux mots ne se lient pas")
    func folding() {
        #expect(PronunciationDrill.targets(in: "¡CÉNIT!") == [.theta])
        // Le « c » de « tic » et le « e » de « el » sont dans deux mots.
        #expect(PronunciationDrill.targets(in: "tic el") == [])
    }

    @Test("Un tiret de dialogue n'est pas un mot")
    func wordCount() {
        #expect(PronunciationDrill.wordCount("– ¡Hola, Laura! ¿Qué tal?") == 4)
    }
}

@Suite("Shadowing : les phrases du texte du jour")
struct PronunciationDrillTests {

    private func text(_ sentences: [String], objective: [Int]?) -> AbsorptionText {
        AbsorptionText(text: sentences.joined(separator: " "), sentences: sentences.map { .init(es: $0, fr: "") },
                       coverage: 1, unknownLemmas: [], newUsed: [], objectiveHits: objective, attempts: 1,
                       newOccurrences: nil)
    }

    /// La voix de chaque phrase, sauf celles de `missing`.
    private func audio(missing: Set<Int> = []) -> (Int) -> URL? {
        { missing.contains($0) ? nil : URL(fileURLWithPath: "/absorption/s/\($0).m4a") }
    }

    private let sentences = [
        "Hola.",                                            // 0 : trop courte
        "Mañana tomo un café con mi madre.",                // 1 : objectif ; r
        "Mañana tomo un café con mi madre.",                // 2 : doublon de 1
        "Ella me dice que la ciudad es bonita.",            // 3 : objectif ; θ
        "Después vamos al mercado nuevo del barrio.",       // 4 : objectif ; r, v
        "Hay mucha gente los domingos por la tarde.",       // 5 : jota, r
        "Compramos un vaso de vino para la cena.",          // 6 : θ, r, v
        "Es una ciudad muy bonita y muy tranquila hoy, con su playa, su puerto y sus calles.",  // 7 : trop longue
        "La casa de Ana tiene un patio azul.",              // 8 : θ
        "Ana come pan y queso.",                            // 9 : aucun son
        "Juan lleva su mochila roja.",                      // 10 : jota, r
    ]

    @Test("Deux phrases de l'objectif, puis trois sur les sons faibles, dans l'ordre du texte")
    func objectiveThenWeak() {
        for seed in 0..<30 {
            var generator = SeededGenerator(state: UInt64(seed))
            let picked = PronunciationDrill.shadowing(text: text(sentences, objective: [1, 3, 4]),
                                                      focus: [.jota], audio: audio(), using: &generator)
            #expect(picked.count == 5)
            let objectives = picked.count(where: \.objective)
            #expect(objectives >= 2)
            let indexes = Set(picked.map(\.index))
            #expect(indexes.isSuperset(of: [5, 10]), "les deux phrases à jota")
            #expect(picked.map(\.index) == picked.map(\.index).sorted())
            #expect(Set(picked.map(\.index)).isDisjoint(with: [0, 2, 7, 9]), "trop courte, doublon, trop longue, sans son")
        }
    }

    @Test("Sans profil : les sons absents d'abord, puis n'importe quel son")
    func withoutFocus() {
        for seed in 0..<30 {
            var generator = SeededGenerator(state: UInt64(seed))
            let picked = PronunciationDrill.shadowing(text: text(sentences, objective: nil),
                                                      focus: [], audio: audio(), using: &generator)
            #expect(picked.count == 5)
            for target in SpanishTarget.allCases {
                let covered = picked.contains { $0.targets.contains(target) }
                #expect(covered, "\(target)")
            }
            let anyObjective = picked.contains(where: \.objective)
            #expect(!anyObjective)
        }
    }

    @Test("Une phrase de l'objectif sans son à travailler compte quand même")
    func objectiveWithoutTarget() {
        var generator = SeededGenerator(state: 3)
        let picked = PronunciationDrill.shadowing(text: text(sentences, objective: [9]),
                                                  focus: [], audio: audio(), using: &generator)
        let nine = picked.first { $0.index == 9 }
        #expect(nine?.objective == true)
    }

    @Test("Une phrase sans voix est écartée ; moins de candidates, moins de phrases")
    func fewer() {
        var generator = SeededGenerator(state: 1)
        let picked = PronunciationDrill.shadowing(text: text(Array(sentences.prefix(5)), objective: [1, 3, 4]),
                                                  focus: [.theta], audio: audio(missing: [4]), using: &generator)
        #expect(picked.map(\.index) == [1, 3])
        #expect(picked.first?.audio?.lastPathComponent == "1.m4a")
        #expect(PronunciationDrill.shadowing(text: text(["Hola."], objective: [0]), focus: [], audio: audio()).isEmpty)
    }

    @Test("Le même germe, le même tirage")
    func deterministic() {
        var a = SeededGenerator(state: 42), b = SeededGenerator(state: 42)
        let source = text(sentences, objective: [1, 3, 4])
        #expect(PronunciationDrill.shadowing(text: source, focus: [.v], audio: audio(), using: &a).map(\.id)
                == PronunciationDrill.shadowing(text: source, focus: [.v], audio: audio(), using: &b).map(\.id))
    }

    @Test("Un son visé sans phrase n'est pas annoncé")
    func announced() {
        let jotaOnly = [DrillSentence(index: 0, text: "La gente", audio: nil, targets: [.jota])]
        #expect(PronunciationDrill.announced([.theta, .jota], in: jotaOnly) == [.jota])
        #expect(PronunciationDrill.announced([], in: jotaOnly).isEmpty)
    }
}
