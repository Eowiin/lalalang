import SwiftUI
import SwiftData

/// La révision des mots, à la Anki : le recto (la phrase où le mot a été vu, le mot en
/// gras), « Voir la réponse », le verso (sa traduction), puis une note parmi quatre. La
/// règle vit dans `VocabStudy` et `CardReview.grade` ; l'écran affiche et transmet.
struct VocabReviewView: View {
    /// Le plafond de cartes de la séance (`VocabStudy.perCycle` au bloc 1), nil sinon.
    var limit: Int? = nil
    /// La dernière carte de la séance vient d'être notée.
    var onFinished: (() -> Void)? = nil

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query private var cards: [Card]

    @State private var session: VocabSession?
    /// Les mots du texte du bloc 2 qui ont leur phrase.
    @State private var lexicon = LexiconWords.empty
    @State private var ranks: [String: Int] = [:]
    @State private var showAnswer = false
    /// La voix de la phrase d'un mot du lexique (`VoiceCache`, étape 5c).
    @State private var voicePlayer = VoicePlayer()
    @State private var shownAt = DayClock.systemNow()
    /// Secondes d'étude pas encore inscrites (`StudyTime`).
    @State private var unrecorded: Double = 0
    /// Une carte au moins a été notée : vider la file en retirant des mots n'est pas réviser.
    @State private var graded = false

    /// Une carte regardée plus d'une minute compte pour une minute : le téléphone
    /// posé ne fait pas du temps d'étude (même plafond qu'Anki).
    private static let maxSecondsPerCard: Double = 60

    var body: some View {
        Group {
            if let session, let entry = session.current, let item = entry.item,
               let word = lexicon.word(item.lemma) {
                card(entry, word: word)
            } else if session != nil {
                done
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyStyle.paper)
        // Comme pendant une séance : les notes sont au pouce, la barre d'onglets
        // les serrerait.
        .sessionChrome("Vocabulaire")
        .toolbar { toolbar }
        .onAppear {
            voicePlayer.rate = LearnerLevel.voiceRate(in: context)
            start()
        }
        .onDisappear {
            voicePlayer.stop()
            recordTime()
        }
        .onChange(of: scenePhase) {
            if scenePhase == .background { recordTime() }
            if scenePhase == .active { shownAt = DayClock.systemNow() }
        }
    }

    // MARK: - La carte

    /// `recognize` : la phrase espagnole au recto, sa traduction au
    /// verso. `recall`, la carte à trou : la traduction et la phrase au mot masqué ; le
    /// verso rend la phrase entière, et sa voix (au recto, elle donnerait le mot).
    private func card(_ entry: VocabSession.Entry, word: LexiconWords.Word) -> some View {
        let recall = entry.angle == Card.Angle.recall
        let forms = [word.form ?? word.lemma]
        return VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 22) {
                    Text(recall ? "Quel mot manque ?" : "Que veut dire… ?")
                        .font(.sans(.subheadline))
                        .foregroundStyle(.secondary)
                        .padding(.top, 28)
                    if recall {
                        Text(word.translation)
                            .font(.sans(.callout))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Text(showAnswer ? AbsorptionBlockContent.highlighted(word.sentence, forms: forms)
                             : AttributedString(word.cloze ?? word.translation))
                            .font(.serif())
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("vocab-front")
                        if showAnswer {
                            VoiceButton(text: word.sentence, player: voicePlayer)
                        }
                    } else {
                        Text(AbsorptionBlockContent.highlighted(word.sentence, forms: forms))
                            .font(.serif())
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("vocab-front")
                        VoiceButton(text: word.sentence, player: voicePlayer)
                    }
                    if case .new = entry {
                        Text(recall ? "Nouveau · à retrouver"
                             : word.searched ? "Nouveau · mot cherché" : word.fromLesson ? "Nouveau · leçon" : "Nouveau · texte du jour")
                            .font(.sans(.caption, .semibold))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(StudyStyle.surface, in: Capsule())
                    }
                    if showAnswer {
                        Divider().padding(.horizontal, 40)
                        VStack(spacing: 10) {
                            Text(recall ? (word.form ?? word.lemma) : word.translation)
                                .font(recall ? .serif(.title, .medium) : .serif(.title3))
                                .multilineTextAlignment(.center)
                                .accessibilityIdentifier("vocab-back")
                            if let form = word.form, form != word.lemma {
                                Text("\(form) → \(word.lemma)")
                                    .font(.sans(.callout))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            controls(entry)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .animation(.default, value: showAnswer)
    }

    @ViewBuilder
    private func controls(_ entry: VocabSession.Entry) -> some View {
        if showAnswer {
            let preview = previewDates(entry)
            HStack(spacing: 8) {
                ForEach(FSRS.Rating.allCases, id: \.self) { rating in
                    Button { grade(entry, rating) } label: {
                        VStack(spacing: 2) {
                            Text(Self.label(rating)).font(.sans(.subheadline, .semibold))
                            if let date = preview[rating] {
                                Text(Self.delay(from: DayClock.systemNow(), to: date))
                                    .font(.sans(.caption2)).monospacedDigit()
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(StudySecondaryButtonStyle(compact: true))
                    .tint(rating == .again ? .orange : StudyStyle.accent)
                    .accessibilityIdentifier("vocab-rate-\(rating.rawValue)")
                }
            }
        } else {
            Button { showAnswer = true } label: {
                Text("Voir la réponse").frame(maxWidth: .infinity)
            }
            .buttonStyle(StudyPrimaryButtonStyle())
            .accessibilityIdentifier("vocab-show")
        }
    }

    private var done: some View {
        ContentUnavailableView {
            Label("C'est tout pour aujourd'hui", systemImage: "checkmark.circle")
        } description: {
            Text("Les mots reviendront quand il sera temps de les revoir.")
        }
        .accessibilityIdentifier("vocab-done")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let session, session.current != nil {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(role: .destructive) { retireCurrent() } label: {
                        Label("Retirer ce mot", systemImage: "minus.circle")
                    }
                } label: {
                    Label("\(session.remaining)", systemImage: "ellipsis.circle")
                }
                .accessibilityIdentifier("vocab-menu")
                .accessibilityLabel("\(session.remaining) cartes restantes, options")
            }
        }
    }

    // MARK: - Gestes

    private func start() {
        shownAt = DayClock.systemNow()
        guard session == nil else { return }
        let now = DayClock.systemNow()
        lexicon = LexiconWords(states: (try? context.fetch(FetchDescriptor<LexemeState>())) ?? [])
        ranks = CurriculumStore.spanish?.ranks ?? [:]
        let new = VocabStudy.newCards(lexicon: lexicon, cards: cards,
                                      limit: VocabStudy.newRemaining(cards, now: now))
        var s = VocabSession(due: VocabStudy.due(cards, in: lexicon, now: now), new: new,
                             soon: VocabStudy.dueSoon(cards, in: lexicon, now: now),
                             limit: limit)
        s.advance(now: now)
        session = s
    }

    private func grade(_ entry: VocabSession.Entry, _ rating: FSRS.Rating) {
        let now = DayClock.systemNow()
        let seconds = min(now.timeIntervalSince(shownAt), Self.maxSecondsPerCard)
        let card: Card
        switch entry {
        case .card(let existing): card = existing
        case .new(let new): card = VocabStudy.introduce(new, at: now, in: context)
        }
        CardReview.grade(card, rating, at: now, durationMs: Int(seconds * 1000), in: context)
        VocabStudy.noteKnowledge(of: card, ranks: ranks, at: now, in: context)
        try? context.save()
        unrecorded += seconds
        graded = true
        next(after: card, now: now)
    }

    private func retireCurrent() {
        guard let entry = session?.current, let item = entry.item else { return }
        let now = DayClock.systemNow()
        VocabStudy.retire(item, cards: cards, at: now, in: context)
        try? context.save()
        session?.drop(item)
        next(after: nil, now: now)
    }

    private func next(after card: Card?, now: Date) {
        voicePlayer.stop()
        showAnswer = false
        session?.finishCurrent(with: card, now: now)
        shownAt = now
        if session?.current == nil {
            if graded {
                StudyTime.record(max(1, unrecorded), as: .vocabDone, in: context, now: now)
                unrecorded = 0
                graded = false
                try? context.save()
            }
            onFinished?()
        }
    }

    private func previewDates(_ entry: VocabSession.Entry) -> [FSRS.Rating: Date] {
        let now = DayClock.systemNow()
        switch entry {
        case .card(let card):
            return CardReview.preview(card, at: now)
        case .new:
            return Dictionary(uniqueKeysWithValues: FSRS.Rating.allCases.map {
                ($0, FSRS.review(.new(at: now), rating: $0, at: now).due)
            })
        }
    }

    /// Le temps de l'écran, plafonné par carte.
    private func recordTime() {
        StudyTime.record(unrecorded, as: .vocab, in: context, now: DayClock.systemNow())
        unrecorded = 0
        try? context.save()
    }

    // MARK: - Libellés

    static func label(_ rating: FSRS.Rating) -> String {
        switch rating {
        case .again: "À revoir"
        case .hard: "Difficile"
        case .good: "Bien"
        case .easy: "Facile"
        }
    }

    /// « 1 min », « 10 min », « 3 j », « 2 mois », « 1 an » : l'ordre de grandeur,
    /// comme sous les boutons d'Anki.
    static func delay(from now: Date, to date: Date) -> String {
        let seconds = max(0, date.timeIntervalSince(now))
        let minutes = Int((seconds / 60).rounded())
        let days = Int((seconds / 86_400).rounded())
        switch seconds {
        case ..<3600: return "\(max(1, minutes)) min"
        case ..<86_400: return "\(Int((seconds / 3600).rounded())) h"
        case ..<(30 * 86_400): return "\(days) j"
        case ..<(365 * 86_400): return "\(Int((Double(days) / 30).rounded())) mois"
        default:
            let years = Double(days) / 365
            return years < 10 ? String(format: "%.1f an", years).replacingOccurrences(of: ".", with: ",")
                : "\(Int(years.rounded())) ans"
        }
    }
}
