import Foundation
import SwiftData

/// Le chemin à travers les unités : quelle leçon vient ensuite, et quelles unités sont finies.
enum LessonPath {
    /// La réussite du test final : 5 bonnes réponses sur 6.
    static func passes(_ right: Int, of total: Int) -> Bool { total > 0 && right * 6 >= total * 5 }

    /// La clé d'une unité déjà sue : son test final réussi sans faire les leçons.
    static func knownKey(_ unitID: String) -> String { unitID + "/su" }

    static func isKnown(_ unit: LearningUnit, progress: [UnitLessonProgress]) -> Bool {
        progress.contains { $0.key == knownKey(unit.id) && $0.completedAt != nil }
    }

    static func isDone(_ entry: UnitCatalog.Entry, progress: [UnitLessonProgress]) -> Bool {
        isKnown(entry.unit, progress: progress) || progress.contains { $0.key == entry.id && $0.completedAt != nil }
    }

    /// La suite de l'unité travaillée en dernier ; finie, la première leçon à faire dans
    /// l'ordre de la carte.
    static func next(in entries: [UnitCatalog.Entry], progress: [UnitLessonProgress]) -> UnitCatalog.Entry? {
        let left = entries.filter { !isDone($0, progress: progress) }
        let last = progress.max { $0.updatedAt < $1.updatedAt }
        return left.first { last?.key.hasPrefix($0.unit.id + "/") == true } ?? left.first
    }
}

/// Les mots d'une leçon deviennent des cartes de la révision, une fois « Comprendre » fini.
@MainActor
enum LessonWords {
    /// La source d'un mot entré dans l'état par une leçon.
    nonisolated static let source = "lesson"

    /// « el camarero, la camarera » → « camarero » : la forme du dictionnaire, sans article.
    nonisolated static func lemma(_ word: String) -> String? {
        let first = word.split(separator: ",").first.map(String.init) ?? word
        let articles = ["el ", "la ", "los ", "las "]
        let bare = articles.first { first.lowercased().hasPrefix($0) }.map { String(first.dropFirst($0.count)) } ?? first
        return VocabItem.canonical(bare)
    }

    /// Un mot qui a déjà sa phrase garde la sienne : sa carte ne change pas de recto.
    static func record(_ entry: UnitCatalog.Entry, at date: Date, in context: ModelContext) {
        let language = "es"
        let states = (try? context.fetch(FetchDescriptor<LexemeState>())) ?? []
        var known = Dictionary(states.filter { $0.language == language }.map { ($0.lemma, $0) }, uniquingKeysWith: { first, _ in first })
        for word in entry.unit.words(of: entry.lesson) {
            guard let lemma = lemma(word.es), known[lemma]?.hasContext != true else { continue }
            let state = known[lemma] ?? {
                let created = LexemeState(language: language, lemma: lemma, rank: CurriculumStore.spanish?.ranks[lemma],
                                          source: source, at: date)
                context.insert(created)
                known[lemma] = created
                return created
            }()
            state.recordSeen(sentence: word.example.es, form: word.example.form, translation: word.example.fr)
        }
    }

    /// Les leçons faites avant que leurs mots n'entrent en révision.
    static func recordFinished(_ progress: [UnitLessonProgress], in context: ModelContext,
                               entries: [UnitCatalog.Entry] = UnitCatalog.playable()) {
        for item in progress where item.isDone(.understand) {
            guard let entry = entries.first(where: { $0.id == item.key }) else { continue }
            record(entry, at: item.updatedAt, in: context)
        }
        try? context.save()
    }
}
