import SwiftUI

/// Le récapitulatif d'une conversation : chaque phrase fautive, sa correction, mot
/// changé en couleur, et la règle en une phrase. Rien n'a coupé l'échange avant.
struct ConversationRecapView: View {
    let review: ConversationSession.Review
    /// Les phrases où l'objectif a été tenté, jugées. Nil : aucun objectif demandé.
    var objectiveUses: [ObjectiveUse]? = nil
    /// Un écrit : le texte entier corrigé, montré sous les phrases. Nil : une conversation.
    var correctedText: String? = nil
    /// Les fautes des conversations et des écrits d'avant : une faute qui revient le dit.
    var earlier = ErrorPatterns()
    /// Les temps de réaction d'une rafale. Nil : une autre conversation.
    var reflex: ReflexMeter? = nil
    /// Les mots que l'apprenant a cherchés (étape 6c). Nil ou vide : pas de section.
    var searched: [SearchedWord]? = nil
    /// Les mots cherchés deviennent des cartes (le jeu de rôle, la rafale) : on le dit.
    var searchedBecomeCards = false
    /// L'issue de la tâche jouée (chantier 5). Nil : pas de tâche, ou le juge n'a pas
    /// répondu ; rien ne s'affiche.
    var taskOutcome: TaskOutcome? = nil
    let retry: () async -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let reflex, let average = reflex.averageLabel {
                    reflexSummary(reflex, average: average)
                }
                content
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// La vitesse de la rafale : arrivée sans attendre l'IA, elle passe en premier.
    private func reflexSummary(_ reflex: ReflexMeter, average: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Réflexe", systemImage: "bolt.fill")
                .font(.sans(.headline))
                .foregroundStyle(StudyStyle.accent)
            Text(average)
                .accessibilityIdentifier("reflex-average")
            Text(reflex.bestStreakLabel)
                .font(.sans(.subheadline))
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("reflex-best")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studySection()
    }

    @ViewBuilder
    private var content: some View {
        switch review {
        case .notStarted, .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text("L'IA relit tes phrases…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 200)
        case .failed(let reason):
            VStack(spacing: 12) {
                Text(reason)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                Button("Réessayer", systemImage: "arrow.clockwise") { Task { await retry() } }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("recap-retry")
                Text("La conversation est gardée sur l'iPhone, même sans récapitulatif.")
                    .font(.sans(.footnote))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 200)
        case .done(let corrections):
            if let taskOutcome { task(taskOutcome) }
            if let objectiveUses { objective(objectiveUses) }
            if let searched, !searched.isEmpty { searchedWords(searched) }
            if corrections.isEmpty { clean } else { list(corrections) }
            if let correctedText, !corrections.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Ton texte corrigé")
                        .font(.serif(.title3))
                    Text(correctedText)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("recap-corrected-text")
                }
                .studySection()
            }
        }
    }

    private var clean: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 44))
                .foregroundStyle(StudyStyle.accent)
            Text("Aucune faute relevée")
                .font(.serif(.title3))
                .accessibilityIdentifier("recap-clean")
            Text(correctedText == nil ? "Tout ce que tu as dit était correct." : "Tout ce que tu as écrit était correct.")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 240)
    }

    /// Les plus graves d'abord, trois au plus ; le reste replié (`CorrectionPriority`).
    @ViewBuilder
    private func list(_ corrections: [ConversationCorrection]) -> some View {
        let priority = CorrectionPriority(corrections, earlier: earlier)
        Text(Self.title(priority))
            .font(.serif(.title3))
            .accessibilityIdentifier("recap-count")
        ForEach(Array(priority.shown.enumerated()), id: \.offset) { _, correction in
            card(correction)
        }
        if let label = Self.foldedLabel(priority) {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(priority.folded.enumerated()), id: \.offset) { _, correction in
                        card(correction)
                    }
                }
                .padding(.top, 12)
            } label: {
                Text(label)
                    .font(.sans(.subheadline, .medium))
            }
            .tint(StudyStyle.accent)
            .accessibilityIdentifier("recap-folded")
        }
    }

    static func title(_ priority: CorrectionPriority) -> String {
        let count = priority.shown.count
        let phrases = count == 1 ? "Une phrase à reprendre" : "\(count) phrases à reprendre"
        return priority.folded.isEmpty ? phrases : phrases + " en priorité"
    }

    static func foldedLabel(_ priority: CorrectionPriority) -> String? {
        let count = priority.folded.count
        guard count > 0 else { return nil }
        if priority.foldedAreDetails { return count == 1 ? "Un détail" : "\(count) détails" }
        return count == 1 ? "Une autre correction" : "\(count) autres corrections"
    }

    /// La tâche : « Réussie » ou « Pas encore », et la phrase du juge. Seule une réussite
    /// compte pour le niveau ; le reste n'est pas un échec, c'est « pas encore ».
    private func task(_ outcome: TaskOutcome) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(outcome.achieved ? "Réussie" : "Pas encore",
                  systemImage: outcome.achieved ? "checkmark.seal.fill" : "circle.dashed")
                .font(.serif(.title3))
                .foregroundStyle(outcome.achieved ? StudyStyle.sage : StudyStyle.ochre)
            Text(outcome.reason)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studySection()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("recap-task")
    }

    /// L'objectif du jour : chaque phrase où il a été tenté, réussie ou non, et le mot
    /// du correcteur. Une conversation ne compte qu'une réussite au plus.
    private func objective(_ uses: [ObjectiveUse]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(correctedText == nil ? "Objectif du jour" : "Objectif rappelé")
                .font(.serif(.title3))
            if uses.isEmpty {
                Text("Tu ne l'as pas employé cette fois.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("recap-objective-none")
            }
            ForEach(Array(uses.enumerated()), id: \.offset) { _, use in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: use.valid ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(use.valid ? StudyStyle.accent : .red)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(use.said)
                        Text(use.analysis)
                            .font(.sans(.subheadline))
                            .foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("recap-objective-use")
            }
        }
        .studySection()
    }

    /// Ce qu'on a dit en français ou demandé, et comment ça se dit : une phrase rendue en
    /// espagnol une fois, quel que soit le nombre de mots qu'on en tire.
    private func searchedWords(_ words: [SearchedWord]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ce que tu as dit en français")
                .font(.serif(.title3))
            ForEach(Array(SearchedWord.shown(words).enumerated()), id: \.offset) { _, word in
                VStack(alignment: .leading, spacing: 2) {
                    Text(word.es)
                        .font(.serif(.body))
                    Text(word.fr)
                        .font(.sans(.subheadline))
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("recap-searched-word")
            }
            if searchedBecomeCards {
                Label("Ils rejoignent tes révisions de vocabulaire.", systemImage: "rectangle.stack.badge.plus")
                    .font(.sans(.caption))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studySection()
    }

    private func card(_ correction: ConversationCorrection) -> some View {
        let written = correctedText != nil
        let diff = WordDiff.compare(said: correction.said, corrected: correction.corrected, accents: written)
        return VStack(alignment: .leading, spacing: 10) {
            line(label: written ? "Tu as écrit" : "Tu as dit", words: diff.said, mark: .removed)
            line(label: "Correct", words: diff.corrected, mark: .added)
            Text(correction.explanation)
                .font(.sans(.subheadline))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let text = Self.recurrence(of: correction, in: earlier) {
                Label(text, systemImage: "arrow.counterclockwise")
                    .font(.sans(.caption, .medium))
                    .foregroundStyle(StudyStyle.accent)
                    .accessibilityIdentifier("recap-recurring")
            }
        }
        .studySection()
        .accessibilityElement(children: .combine)
    }

    /// « ser/estar — déjà relevé dans 2 conversations et un écrit ». Chaque partie
    /// est omise si elle vaut zéro. Rien pour une première faute (décision 4 de
    /// `docs/module-profil.md`).
    static func recurrence(of correction: ConversationCorrection, in earlier: ErrorPatterns) -> String? {
        guard let tag = correction.tag, let pattern = earlier.pattern(for: correction),
              pattern.productions > 0 else { return nil }
        let parts = [
            count(pattern.conversations, one: "une conversation", many: "conversations"),
            count(pattern.writings, one: "un écrit", many: "écrits"),
        ].compactMap { $0 }
        return "\(tag) — déjà relevé dans \(parts.joined(separator: " et "))"
    }

    private static func count(_ n: Int, one: String, many: String) -> String? {
        n == 0 ? nil : n == 1 ? one : "\(n) \(many)"
    }

    private enum Mark { case removed, added }

    private func line(label: String, words: [WordDiff.Word], mark: Mark) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.sans(.caption, .medium))
                .foregroundStyle(.secondary)
            styled(words, mark: mark)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Les mots changés : barrés en rouge dans la phrase dite, en gras dans la
    /// corrigée.
    private func styled(_ words: [WordDiff.Word], mark: Mark) -> Text {
        var text = AttributedString()
        for (index, word) in words.enumerated() {
            var piece = AttributedString(word.text)
            if word.changed {
                switch mark {
                case .removed:
                    piece.foregroundColor = .red
                    piece.strikethroughStyle = .single
                case .added:
                    piece.foregroundColor = StudyStyle.accent
                    piece.inlinePresentationIntent = .stronglyEmphasized
                }
            }
            text += piece
            if index < words.count - 1 { text += AttributedString(" ") }
        }
        return Text(text)
    }
}
