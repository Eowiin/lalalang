import Foundation
import SwiftData

/// Une prise jugée par le serveur, gardée sur l'iPhone pour le profil d'apprenant
/// (décision 2 du plan de la prononciation). Chaque tentative a sa ligne : on verra
/// ainsi si une faute se corrige au second essai.
@Model
final class PronunciationRecord {
    #Index<PronunciationRecord>([\.judgedAt])

    var judgedAt: Date = Date.now
    var language: String = "es"
    /// D'où vient la phrase : `absorptionLesson` pour le texte du bloc 2, `placementLesson`
    /// pour le placement, un numéro de leçon d'Assimil pour les prises d'avant 2026-12 ;
    /// puis le numéro de la phrase, à partir de 1.
    var lesson: Int = 0
    var sentence: Int = 0
    var text: String = ""
    /// 1 pour la première prise de la phrase dans la séance, 2 pour la suivante…
    var attempt: Int = 1
    /// Les sons fautifs, par symbole (`r`, `θ`…), pour compter sans tout décoder.
    var faultSymbols: [String] = []
    /// Le jugement complet, en JSON, dans la forme où il arrive du serveur.
    var judgement: Data = Data()

    convenience init(judgedAt: Date, sentence: DrillSentence, attempt: Int, result: PronunciationResult) {
        self.init(judgedAt: judgedAt, lesson: Self.absorptionLesson, sentence: sentence.index + 1, text: sentence.text,
                  attempt: attempt, result: result)
    }

    /// Une prise hors des leçons : le diagnostic des sons du placement est la leçon 0
    /// (`placementLesson`), ses phrases numérotées à partir de 1.
    init(judgedAt: Date, lesson: Int, sentence: Int, text: String, attempt: Int, result: PronunciationResult) {
        self.judgedAt = judgedAt
        self.lesson = lesson
        self.sentence = sentence
        self.text = text
        self.attempt = attempt
        self.faultSymbols = result.words.flatMap(\.phonemes).filter(\.fault).map(\.expected)
        self.judgement = (try? JSONEncoder().encode(result)) ?? Data()
    }

    static let placementLesson = 0
    /// Le shadowing du bloc 2 : une phrase du texte du jour.
    static let absorptionLesson = -1
    /// L'étape « Dire » d'une leçon d'unité.
    static let unitLesson = -2

    var result: PronunciationResult? {
        try? JSONDecoder().decode(PronunciationResult.self, from: judgement)
    }
}
