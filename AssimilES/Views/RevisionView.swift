import SwiftUI
import SwiftData

/// L'onglet Révision : le seul bloc teinté de l'app (le compte du jour et « Lancer la
/// révision »), puis les familles de cartes en liste ouverte, avec leur rétention.
struct RevisionView: View {
    @EnvironmentObject private var clock: DayClock
    @Environment(ServerStatus.self) private var server
    @Environment(\.manifest) private var manifest
    /// Toutes les cartes, inactives comprises : un mot retiré ne doit pas revenir
    /// parmi les nouveaux.
    @Query private var cards: [Card]
    /// Les mots du texte du bloc 2 ont leurs cartes dans la même file.
    @Query private var lexemes: [LexemeState]
    @Query private var sessions: [DailySession]
    @Query private var anchors: [CourseAnchor]
    @Query private var objectives: [ObjectiveProgress]
    @Query(sort: \ReviewLog.reviewedAt, order: .reverse) private var logs: [ReviewLog]

    /// La révision ne propose plus les mots d'Assimil (2026-12-16) : seulement ceux du
    /// lexique adaptatif. Leurs cartes ont été supprimées (`AssimilCardsRemoval`).
    private let vocabulary = Vocabulary.empty

    /// Les leçons dont les mots sont proposés : validées avant aujourd'hui.
    private var vocabLessons: Set<Int> {
        VocabStudy.availableLessons(sessions: sessions, anchorUnit: anchors.first?.unit,
                                    manifest: manifest, now: clock.today)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    TabTitle("Révision")
                        .padding(.bottom, 20)
                    let counts = Self.counts(cards: cards, vocabulary: vocabulary, lessons: vocabLessons,
                                             lexicon: LexiconWords(states: lexemes), today: clock.today)
                    todayBlock(counts, vocabulary: vocabulary)
                    families(vocabulary)
                        .padding(.top, 28)
                    practice
                        .padding(.top, 28)
                }
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 32)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .background(StudyStyle.canvas)
            .toolbarVisibility(.hidden, for: .navigationBar)
        }
    }

    /// Dues et nouvelles du moment. `today` les fait recalculer au changement de jour ;
    /// l'heure, elle, vient de l'horloge du système (décalée en Debug).
    static func counts(cards: [Card], vocabulary: Vocabulary, lessons: Set<Int>, lexicon: LexiconWords,
                       today: Date) -> (due: Int, new: Int) {
        let now = DayClock.systemNow()
        let new = VocabStudy.newCards(vocabulary: vocabulary, lessons: lessons, cards: cards,
                                      limit: VocabStudy.newRemaining(cards, now: now), lexicon: lexicon).count
        return (VocabStudy.due(cards, in: vocabulary, lexicon: lexicon, now: now).count, new)
    }

    /// Une estimation honnête : une dizaine de secondes par carte revue, une trentaine par
    /// carte nouvelle (recto, verso, phrase).
    static func minutes(due: Int, new: Int) -> Int {
        max(1, Int((Double(due) * 10 + Double(new) * 30) / 60 + 0.5))
    }

    // MARK: Le bloc du jour

    /// Le seul bloc teinté de l'app, comme dans la maquette.
    private func todayBlock(_ counts: (due: Int, new: Int), vocabulary: Vocabulary) -> some View {
        let total = counts.due + counts.new
        return VStack(alignment: .leading, spacing: 0) {
            Text("RÉPÉTITION ESPACÉE")
                .font(.mono(.caption2))
                .tracking(0.8)
                .foregroundStyle(StudyStyle.secondary)
            if total == 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Vocabulaire à jour")
                        .font(.custom("Fraunces-SemiBold", size: 24, relativeTo: .title2))
                    Text("Les mots d'une leçon validée ou d'un texte lu arrivent ici le lendemain.")
                        .font(.sans(.footnote))
                        .foregroundStyle(StudyStyle.secondary)
                }
                .padding(.top, 8)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("vocab-up-to-date")
            } else {
                Text("\(total) carte\(total > 1 ? "s" : "") à revoir · ~\(Self.minutes(due: counts.due, new: counts.new)) min")
                    .font(.custom("Fraunces-SemiBold", size: 24, relativeTo: .title2))
                    .monospacedDigit()
                    .padding(.top, 8)
                Text(TodayView.vocabDetail(due: counts.due, new: counts.new))
                    .font(.sans(.footnote))
                    .foregroundStyle(StudyStyle.secondary)
                    .padding(.top, 6)
                NavigationLink {
                    VocabReviewView(vocabulary: vocabulary, lessons: vocabLessons)
                        .toolbar(.hidden, for: .tabBar)
                } label: {
                    Text("Lancer la révision")
                }
                .buttonStyle(StudyPrimaryButtonStyle())
                .padding(.top, 20)
                .accessibilityLabel("Lancer la révision, " + TodayView.vocabDetail(due: counts.due, new: counts.new))
                .accessibilityIdentifier("start-vocab")
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StudyStyle.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: Les familles

    /// La liste ouverte de la maquette : par famille, le compte de cartes et la rétention
    /// des 30 derniers jours en barre fine (sauge dès 85 %, ocre en dessous).
    private func families(_ vocabulary: Vocabulary) -> some View {
        let lexicon = LexiconWords(states: lexemes)
        let due = VocabStudy.due(cards, in: vocabulary, lexicon: lexicon, now: DayClock.systemNow())
        let retention = Self.retention(logs: logs, cards: cards, since: clock.today.addingTimeInterval(-30 * 86_400))
        let reinject = objectives.filter { $0.status == ObjectiveProgress.Status.toReinject }.count
        return VStack(alignment: .leading, spacing: 0) {
            SectionCaption("Catégories actives")
                .padding(.bottom, 4)
            ForEach(Array(Family.allCases.enumerated()), id: \.element) { offset, family in
                let total = cards.filter { $0.isActive && $0.scheduler == Card.Scheduler.fsrs && Family(card: $0) == family }.count
                let dueCount = due.filter { Family(card: $0) == family }.count
                if offset > 0 { Hairline() }
                categoryRow(title: family.title,
                            count: "\(total) carte\(total > 1 ? "s" : "")" + (dueCount > 0 ? " · \(dueCount) dues" : ""),
                            retention: retention[family])
            }
            Hairline()
            categoryRow(title: "Objectifs à reprendre",
                        count: "\(reinject) objectif\(reinject > 1 ? "s" : "")", retention: nil,
                        note: reinject == 0 ? "Aucun pour l'instant" : "Repris dans l'écrit de la séance")
        }
    }

    private func categoryRow(title: String, count: String, retention: Double?, note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.sans(.subheadline, .semibold))
                Spacer()
                Text(count)
                    .font(.mono(.caption))
                    .foregroundStyle(StudyStyle.secondary)
            }
            if let note {
                Text(note)
                    .font(.sans(.footnote))
                    .foregroundStyle(StudyStyle.secondary)
            } else {
                HStack(spacing: 12) {
                    ThinBar(value: retention ?? 0,
                            color: (retention ?? 0) >= 0.85 ? StudyStyle.sage : StudyStyle.ochre)
                    Text(retention.map { "\(Int(($0 * 100).rounded())) % rét." } ?? "— rét.")
                        .font(.mono(.caption2))
                        .foregroundStyle(StudyStyle.secondary)
                        .frame(width: 64, alignment: .trailing)
                }
            }
        }
        .padding(.vertical, 16)
        .accessibilityElement(children: .combine)
    }

    /// L'entraînement libre, hors séance, quand le PC de la maison l'offre. Sinon rien :
    /// pas de ligne grisée pour une fonction qu'on ne peut pas utiliser.
    @ViewBuilder
    private var practice: some View {
        if server.pronunciation != nil || server.conversation != nil {
            VStack(alignment: .leading, spacing: 0) {
                SectionCaption("S'entraîner")
                    .padding(.bottom, 4)
                if let service = server.pronunciation {
                    NavigationLink {
                        PronunciationEntry(service: service, lessons: PronunciationDrill.lessons(available: vocabLessons))
                            .toolbar(.hidden, for: .tabBar)
                    } label: {
                        LineRow(symbol: "waveform", title: "Prononciation", detail: "Cinq phrases, tes sons corrigés")
                    }
                    .buttonStyle(ProgramRowStyle())
                    .accessibilityIdentifier("start-pronunciation")
                }
                if let service = server.conversation {
                    if server.pronunciation != nil { Hairline() }
                    NavigationLink {
                        ConversationView(service: service)
                            .toolbar(.hidden, for: .tabBar)
                    } label: {
                        LineRow(symbol: "bubble.left.and.text.bubble.right", title: "Conversation libre",
                                detail: "Parler en espagnol avec l'IA")
                    }
                    .buttonStyle(ProgramRowStyle())
                    .accessibilityIdentifier("start-conversation")
                }
            }
        }
    }

    /// La part des révisions notées réussies (« Difficile » ou mieux) depuis `since`, par famille.
    static func retention(logs: [ReviewLog], cards: [Card], since: Date) -> [Family: Double] {
        var familyOfKey: [String: Family] = [:]
        for card in cards { if let family = Family(card: card) { familyOfKey[card.key] = family } }
        var tally: [Family: (passed: Int, total: Int)] = [:]
        for log in logs where log.reviewedAt >= since && log.context == ReviewLog.Context.graded {
            guard let rating = log.rating, let family = familyOfKey[log.cardKey] else { continue }
            var entry = tally[family] ?? (0, 0)
            entry.total += 1
            if rating > FSRS.Rating.again.rawValue { entry.passed += 1 }
            tally[family] = entry
        }
        return tally.compactMapValues { $0.total > 0 ? Double($0.passed) / Double($0.total) : nil }
    }

    /// Les mots d'Assimil et ceux du lexique adaptatif (textes du bloc 2, mots cherchés).
    enum Family: CaseIterable {
        case lessons, lexicon

        init?(card: Card) {
            guard let id = ItemID(card.itemID), VocabItem(id) != nil else { return nil }
            switch id.pack {
            case PackStore.assimilSpanishID: self = .lessons
            case VocabStudy.lexiconPack: self = .lexicon
            default: return nil
            }
        }

        var title: String {
            switch self {
            case .lessons: "Mots des leçons"
            case .lexicon: "Mots des textes"
            }
        }

        var symbol: String {
            switch self {
            case .lessons: "book"
            case .lexicon: "text.alignleft"
            }
        }
    }
}
