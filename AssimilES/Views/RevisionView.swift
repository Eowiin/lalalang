import SwiftUI
import SwiftData

/// L'onglet Révision : le seul bloc teinté de l'app (le compte du jour et « Lancer la
/// révision »), puis les familles de cartes en liste ouverte, avec leur rétention.
struct RevisionView: View {
    @EnvironmentObject private var clock: DayClock
    @Environment(ServerStatus.self) private var server
    /// Toutes les cartes, inactives comprises : un mot retiré ne doit pas revenir
    /// parmi les nouveaux.
    @Query private var cards: [Card]
    /// Les mots du texte du bloc 2 ont leurs cartes dans la même file.
    @Query private var lexemes: [LexemeState]
    @Query private var objectives: [ObjectiveProgress]
    @Query(sort: \ReviewLog.reviewedAt, order: .reverse) private var logs: [ReviewLog]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    TabTitle("Révision")
                        .padding(.bottom, 20)
                    let counts = Self.counts(cards: cards, lexicon: LexiconWords(states: lexemes), today: clock.today)
                    todayBlock(counts)
                    families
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
    static func counts(cards: [Card], lexicon: LexiconWords, today: Date) -> (due: Int, new: Int) {
        let now = DayClock.systemNow()
        let new = VocabStudy.newCards(lexicon: lexicon, cards: cards,
                                      limit: VocabStudy.newRemaining(cards, now: now)).count
        return (VocabStudy.due(cards, in: lexicon, now: now).count, new)
    }

    /// Une estimation honnête : une dizaine de secondes par carte revue, une trentaine par
    /// carte nouvelle (recto, verso, phrase).
    static func minutes(due: Int, new: Int) -> Int {
        max(1, Int((Double(due) * 10 + Double(new) * 30) / 60 + 0.5))
    }

    // MARK: Le bloc du jour

    /// Le seul bloc teinté de l'app, comme dans la maquette.
    private func todayBlock(_ counts: (due: Int, new: Int)) -> some View {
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
                    Text(AppVariant.learnsByLessons ? "Les mots des leçons et ceux cherchés en conversation arrivent ici."
                         : "Les mots des textes lus et ceux cherchés en conversation arrivent ici.")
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
                    VocabReviewView()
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
    private var families: some View {
        let lexicon = LexiconWords(states: lexemes)
        let due = VocabStudy.due(cards, in: lexicon, now: DayClock.systemNow()).count
        let total = cards.filter { $0.isActive && VocabStudy.isLexicon($0) }.count
        let retention = Self.retention(logs: logs, cards: cards, since: clock.today.addingTimeInterval(-30 * 86_400))
        let reinject = objectives.filter { $0.status == ObjectiveProgress.Status.toReinject }.count
        return VStack(alignment: .leading, spacing: 0) {
            SectionCaption("Catégories actives")
                .padding(.bottom, 4)
            categoryRow(title: AppVariant.learnsByLessons ? "Mots des leçons" : "Mots des textes",
                        count: "\(total) carte\(total > 1 ? "s" : "")" + (due > 0 ? " · \(due) dues" : ""),
                        retention: retention)
            // Les objectifs se reprennent dans l'écrit de la séance, qui ne se montre plus.
            if !AppVariant.learnsByLessons {
                Hairline()
                categoryRow(title: "Objectifs à reprendre",
                            count: "\(reinject) objectif\(reinject > 1 ? "s" : "")", retention: nil,
                            note: reinject == 0 ? "Aucun pour l'instant" : "Repris dans l'écrit de la séance")
            }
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
        if let service = server.conversation {
            VStack(alignment: .leading, spacing: 0) {
                SectionCaption("S'entraîner")
                    .padding(.bottom, 4)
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

    /// La part des révisions notées réussies (« Difficile » ou mieux) depuis `since`.
    /// Nil sans aucune révision.
    static func retention(logs: [ReviewLog], cards: [Card], since: Date) -> Double? {
        let keys = Set(cards.filter(VocabStudy.isLexicon).map(\.key))
        let ratings = logs
            .filter { $0.reviewedAt >= since && $0.context == ReviewLog.Context.graded && keys.contains($0.cardKey) }
            .compactMap(\.rating)
        guard !ratings.isEmpty else { return nil }
        return Double(ratings.filter { $0 > FSRS.Rating.again.rawValue }.count) / Double(ratings.count)
    }
}
