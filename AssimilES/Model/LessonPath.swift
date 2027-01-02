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

    /// Les unités finies d'un niveau, et combien il en a.
    static func count(level: String, in entries: [UnitCatalog.Entry], progress: [UnitLessonProgress]) -> (done: Int, total: Int) {
        let units = Dictionary(grouping: entries.filter { $0.unit.level == level }, by: \.unit.id).values
        return (units.filter { $0.allSatisfy { isDone($0, progress: progress) } }.count, units.count)
    }

    /// Le plus haut niveau dont toutes les unités sont finies.
    static func validatedLevel(in entries: [UnitCatalog.Entry] = UnitCatalog.playable(), progress: [UnitLessonProgress]) -> String? {
        CurriculumPack.levels.last {
            let count = count(level: $0, in: entries, progress: progress)
            return count.total > 0 && count.done == count.total
        }
    }

    /// Les points de grammaire d'un niveau : ceux vus en leçon (« Comprendre » finie), et combien il y en a.
    static func grammar(level: String, in entries: [UnitCatalog.Entry], progress: [UnitLessonProgress]) -> (seen: Int, total: Int) {
        let lessons = entries.filter { $0.unit.level == level && $0.lesson.grammar != nil }
        func key(_ entry: UnitCatalog.Entry) -> String { entry.unit.id + "/" + (entry.lesson.grammar ?? "") }
        let seen = lessons.filter { entry in
            isDone(entry, progress: progress) || progress.contains { $0.key == entry.id && $0.isDone(.understand) }
        }
        return (Set(seen.map(key)).count, Set(lessons.map(key)).count)
    }

    /// Une étape au moins y est faite, ou l'unité est sue.
    static func isStarted(_ unit: LearningUnit, progress: [UnitLessonProgress]) -> Bool {
        isKnown(unit, progress: progress)
            || progress.contains { $0.key.hasPrefix(unit.id + "/") && !$0.doneSteps.isEmpty }
    }

    /// Ce que propose la fiche d'une unité : son bouton, et la leçon qu'il ouvre.
    struct Offer: Equatable {
        let entry: UnitCatalog.Entry
        let title: String
        /// « Passer le test » n'a de sens que pour une unité pas commencée.
        let test: Bool
    }

    /// `touched` : la leçon touchée sur le chemin. Nil quand toute l'unité est faite.
    static func offer(_ entries: [UnitCatalog.Entry], touched: String?, progress: [UnitLessonProgress]) -> Offer? {
        let left = entries.filter { !isDone($0, progress: progress) }
        func begun(_ entry: UnitCatalog.Entry) -> Bool {
            progress.contains { $0.key == entry.id && !$0.doneSteps.isEmpty }
        }
        guard let usual = left.first(where: begun) ?? left.first else { return nil }
        let entry = left.first { $0.id == touched } ?? usual
        let started = isStarted(entry.unit, progress: progress)
        let title = entry == usual ? (started ? "Continuer" : "Commencer cette unité")
            : (begun(entry) ? "Continuer" : "Commencer") + " la leçon \(entry.position)"
        return Offer(entry: entry, title: title, test: !started)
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

    /// Les mots de l'unité présents dans une phrase espagnole : sous leur forme du
    /// dictionnaire, ou celle de leur exemple. Un verbe conjugué autrement n'est pas reconnu :
    /// mieux vaut en oublier un que d'en inventer.
    nonisolated static func used(in text: String, unit: LearningUnit) -> [LearningUnit.Word] {
        func flat(_ text: String) -> String {
            " " + text.lowercased().precomposedStringWithCanonicalMapping
                .split { !$0.isLetter }.joined(separator: " ") + " "
        }
        let said = flat(text)
        return unit.words.filter { word in
            let forms = word.es.split(separator: ",").compactMap { lemma(String($0).trimmingCharacters(in: .whitespaces)) }
            return (forms + [word.example.form]).contains { !$0.isEmpty && said.contains(flat($0)) }
        }
    }

    /// Les mots que l'apprenant vient de dire ou d'écrire de lui-même.
    static func recordProduced(_ text: String, unit: LearningUnit, at date: Date, in context: ModelContext) {
        let lemmas = used(in: text, unit: unit).compactMap { lemma($0.es) }
        guard !lemmas.isEmpty else { return }
        try? KnownVocabulary.recordProduction(lemmas, language: "es", ranks: CurriculumStore.spanish?.ranks ?? [:],
                                              source: source, at: date, in: context)
        try? context.save()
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
