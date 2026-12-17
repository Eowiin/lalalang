import SwiftUI
import SwiftData

/// Le shadowing du bloc 2 : une phrase du texte du jour, la voix d'Elena, sa prise, puis
/// le son fautif marqué dans le mot et détaillé dessous (`docs/module-prononciation.md`).
/// La règle vit dans `PronunciationSession` ; l'écran affiche et transmet.
struct PronunciationView: View {

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: SessionPlayer

    @State private var session: PronunciationSession
    /// Les sons que la séance vise, d'après les prises passées. Vide sans profil.
    private let focus: [SpanishTarget]
    /// Appelé quand la dernière phrase est jugée (la séance du jour coche sa partie).
    private let onFinished: (() -> Void)?
    /// Secondes d'étude pas encore inscrites (`StudyTime`).
    @State private var unrecorded: Double = 0
    @State private var lastTick = DayClock.systemNow()

    /// Un silence de plus de deux minutes ne compte que pour deux : le téléphone
    /// posé ne fait pas du temps d'étude.
    private static let maxGap: Double = 120

    /// `context` : chaque prise jugée y est gardée (`PronunciationRecord`).
    init(sentences: [DrillSentence], service: any PronunciationService, context: ModelContext,
         focus: [SpanishTarget] = [], onFinished: (() -> Void)? = nil) {
        self.focus = focus
        self.onFinished = onFinished
        _session = State(initialValue: PronunciationSession(
            sentences: sentences, service: service, sound: Self.sound(),
            nativeRate: LearnerLevel.voiceRate(in: context),
            onJudged: { sentence, attempt, result in
                context.insert(PronunciationRecord(judgedAt: DayClock.systemNow(), sentence: sentence,
                                                   attempt: attempt, result: result))
                try? context.save()
            }))
    }

    private static func sound() -> any PronunciationSound {
        #if DEBUG
        if AppEnvironment.fakeServer { return SilentPronunciationSound() }
        #endif
        return PronunciationAudio()
    }

    var body: some View {
        Group {
            if session.phase == .finished {
                summary
            } else {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            header
                            sentence
                            analysis
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 28)
                        .padding(.bottom, 20)
                    }
                    controls
                }
            }
        }
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyStyle.paper)
        .sessionChrome("Répéter", step: session.phase == .finished || session.sentences.isEmpty ? nil
                       : (min(session.index + 1, session.sentences.count), session.sentences.count))
        .toolbar {
            if session.phase == .finished {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fermer") { dismiss() }
                        .accessibilityIdentifier("pronunciation-close")
                }
            }
        }
        .task {
            player.pause()
            lastTick = DayClock.systemNow()
            session.open()
        }
        .onDisappear {
            session.close()
            recordTime()
        }
        .onChange(of: session.phase) {
            tick()
            if session.phase == .finished { onFinished?() }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .background { recordTime() }
            if scenePhase == .active { lastTick = DayClock.systemNow() }
        }
    }

    // MARK: - La phrase

    /// « Phrase 2 sur 5 », et pourquoi ces phrases-là, en petit au-dessus de la phrase.
    private var header: some View {
        VStack(spacing: 4) {
            Text("Phrase \(session.index + 1) sur \(session.sentences.count)")
                .font(.sans(.caption, .semibold))
                .tracking(0.6)
                .foregroundStyle(StudyStyle.secondary)
                .accessibilityIdentifier("pronunciation-progress")
            if session.current?.objective == true {
                Text("Objectif du jour")
                    .font(.sans(.caption2, .semibold))
                    .foregroundStyle(StudyStyle.accent)
                    .accessibilityIdentifier("pronunciation-objective")
            }
            if let text = Self.focusText(focus) {
                Text(text)
                    .font(.sans(.caption))
                    .foregroundStyle(StudyStyle.secondary)
                    .accessibilityIdentifier("pronunciation-focus")
            }
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
    }

    static func focusText(_ focus: [SpanishTarget]) -> String? {
        let names = focus.map(\.spokenName)
        guard let first = names.first else { return nil }
        let list = names.count == 1 ? first : names.dropLast().joined(separator: ", ") + " et " + names.last!
        return "Aujourd'hui : surtout \(list)"
    }

    /// La phrase en Fraunces, centrée. Une fois jugée, les mots qui portent un son
    /// travaillé sont soulignés : sauge s'il est passé, ocre pour un indice, terracotta
    /// pour une faute. On touche un mot à reprendre pour son analyse.
    private var sentence: some View {
        VStack(spacing: 18) {
            WordFlow(spacing: 8, lineSpacing: 10, centered: true) {
                ForEach(session.words) { word in
                    wordButton(word)
                }
            }
            if session.result != nil {
                legend
            }
        }
    }

    private enum Mastery { case none, mastered, refine, priority }

    private func mastery(_ word: DisplayedWord) -> Mastery {
        if word.isFault { return .priority }
        if word.hasHint { return .refine }
        let targets = word.judged?.phonemes.contains { PhonemeStats.target(of: $0.expected) != nil } ?? false
        return targets ? .mastered : .none
    }

    private func color(_ mastery: Mastery) -> Color {
        switch mastery {
        case .priority: StudyStyle.accent
        case .refine: StudyStyle.ochre
        case .mastered: StudyStyle.sage
        case .none: .clear
        }
    }

    private func wordButton(_ word: DisplayedWord) -> some View {
        let level = mastery(word)
        let selected = session.focusWord?.id == word.id && (word.isFault || word.hasHint)
        return Button {
            session.select(word)
        } label: {
            Text(word.text)
                .font(selected ? .custom("Fraunces-SemiBold", size: 22, relativeTo: .title2)
                               : .custom("Fraunces-Medium", size: 22, relativeTo: .title2))
                .foregroundStyle(StudyStyle.ink)
                .padding(.bottom, 3)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(color(level))
                        .frame(height: selected ? 3 : 2)
                }
        }
        .buttonStyle(.plain)
        // Seuls les mots à reprendre ont une analyse à ouvrir.
        .allowsHitTesting(word.isFault || word.hasHint)
        .accessibilityLabel(word.isFault ? "\(word.text), à reprendre" : word.hasHint ? "\(word.text), à affiner" : word.text)
        .accessibilityIdentifier(word.isFault ? "word-fault" : "word")
    }

    private var legend: some View {
        HStack(spacing: 16) {
            legendItem("Maîtrisé", StudyStyle.sage)
            legendItem("À affiner", StudyStyle.ochre)
            legendItem("À reprendre", StudyStyle.accent)
        }
        .font(.sans(.caption2))
        .foregroundStyle(StudyStyle.secondary)
        .accessibilityElement(children: .combine)
    }

    private func legendItem(_ label: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: 10, height: 2.5)
            Text(label)
        }
    }

    // MARK: - L'analyse

    /// Sous un filet, comme la maquette : le mot, son écriture phonétique, le son en
    /// cause, la correction et le conseil, et de quoi réécouter.
    @ViewBuilder
    private var analysis: some View {
        switch session.phase {
        case .judging:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("J'écoute tes sons…").foregroundStyle(StudyStyle.secondary)
            }
            .font(.sans(.subheadline))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 20)
            .overlay(alignment: .top) { Hairline() }
        case .judged:
            Group {
                if let phone = session.focusPhone {
                    phoneAnalysis(phone)
                } else {
                    Label("Bien ! Tous les sons sont passés.", systemImage: "checkmark.circle.fill")
                        .font(.sans(.headline))
                        .foregroundStyle(StudyStyle.sage)
                        .accessibilityIdentifier("pronunciation-good")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 20)
            .overlay(alignment: .top) { Hairline() }
        case .failed(let reason):
            Text(reason)
                .font(.sans(.subheadline))
                .foregroundStyle(StudyStyle.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 20)
                .overlay(alignment: .top) { Hairline() }
        default:
            EmptyView()
        }
    }

    private func phoneAnalysis(_ phone: JudgedPhone) -> some View {
        let tint = phone.fault ? StudyStyle.accent : StudyStyle.ochre
        let word = session.focusWord
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let word {
                    Text(word.text.trimmingCharacters(in: .punctuationCharacters))
                        .font(.custom("Fraunces-SemiBold", size: 21, relativeTo: .title2))
                }
                if let ipa = word?.judged.map({ "/" + $0.phonemes.map(\.expected).joined() + "/" }) {
                    Text(ipa)
                        .font(.mono(.subheadline, .medium))
                        .foregroundStyle(tint)
                }
                Spacer(minLength: 0)
                if let heard = phone.heard {
                    Text("/\(phone.expected)/ → /\(heard == "∅" ? "–" : heard)/")
                        .font(.mono(.caption, .semibold))
                        .foregroundStyle(tint)
                        .accessibilityLabel("entendu \(heard == "∅" ? "rien" : heard) au lieu de \(phone.expected)")
                }
            }
            Text(SpanishSounds.label(phone.expected).capitalizedFirst)
                .font(.sans(.caption, .semibold))
                .foregroundStyle(StudyStyle.secondary)
                .padding(.top, 6)
            PhoneWave(color: tint)
                .frame(height: 28)
                .padding(.vertical, 14)
            Text(SpanishSounds.correction(for: phone))
                .font(.sans(.subheadline))
                .lineSpacing(3)
                .accessibilityIdentifier("pronunciation-correction")
            if let tip = phone.tip {
                Text(tip)
                    .font(.sans(.footnote))
                    .foregroundStyle(StudyStyle.secondary)
                    .marginNote()
                    .padding(.top, 10)
            }
            HStack(spacing: 16) {
                if word?.judged?.timeRange != nil {
                    textButton(session.playing == .word ? "Arrêter" : "Mon mot", active: session.playing == .word) {
                        session.playFocusWord()
                    }
                    .accessibilityIdentifier("pronunciation-word")
                }
                if session.result != nil {
                    textButton(session.playing == .take ? "Arrêter" : "Ma prise", active: session.playing == .take) {
                        session.playTake()
                    }
                    .accessibilityIdentifier("pronunciation-take")
                }
            }
            .padding(.top, 14)
            if session.words.filter(\.isFault).count > 1 {
                Text("Touche un autre mot souligné en terracotta pour voir sa faute.")
                    .font(.sans(.caption))
                    .foregroundStyle(StudyStyle.secondary)
                    .padding(.top, 10)
            }
        }
    }

    private func textButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.sans(.caption, .semibold))
            .foregroundStyle(active ? StudyStyle.ink : StudyStyle.accent)
            .buttonStyle(.plain)
    }

    // MARK: - Les actions

    /// En bas, sous un filet : « Écouter » Elena et « Lire » (le micro), puis la
    /// phrase suivante une fois celle-ci passée.
    private var controls: some View {
        let recording = session.phase == .recording
        let busy = session.phase == .judging || isFailed
        return VStack(spacing: 10) {
            status
            HStack(spacing: 10) {
                if recording {
                    Button { session.cancelRecording() } label: {
                        Label("Annuler", systemImage: "xmark")
                    }
                    .buttonStyle(StudySecondaryButtonStyle(fullWidth: true))
                    .tint(StudyStyle.ink)
                    .accessibilityLabel("Annuler la prise")
                } else {
                    Button { session.playNative() } label: {
                        Label(session.playing == .native ? "Arrêter" : "Écouter",
                              systemImage: session.playing == .native ? "stop.fill" : "speaker.wave.2")
                    }
                    .buttonStyle(StudySecondaryButtonStyle(fullWidth: true))
                    .tint(StudyStyle.ink)
                    .accessibilityIdentifier("pronunciation-native")
                }
                Button {
                    Task { await session.toggleMic() }
                } label: {
                    Label(recording ? "Envoyer" : session.result == nil ? "Lire" : "Répéter",
                          systemImage: recording ? "arrow.up" : "mic.fill")
                }
                .buttonStyle(StudyPrimaryButtonStyle())
                .disabled(busy)
                .sensoryFeedback(.start, trigger: recording)
                .accessibilityLabel(recording ? "Envoyer" : session.result == nil ? "Lire la phrase" : "Réessayer")
                .accessibilityIdentifier("pronunciation-mic")
            }
            nextButton
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .background(StudyStyle.canvas)
        .overlay(alignment: .top) { Hairline() }
    }

    /// « Phrase suivante » une fois la phrase passée ; « Passer » quand le serveur échoue.
    @ViewBuilder
    private var nextButton: some View {
        if session.canAdvance || isFailed {
            Button {
                withAnimation { session.next() }
            } label: {
                HStack(spacing: 6) {
                    Text(isFailed ? "Passer" : session.isLast ? "Terminer" : "Phrase suivante")
                    Image(systemName: session.isLast ? "checkmark" : "arrow.right")
                }
                .font(.sans(.subheadline, .semibold))
                .foregroundStyle(StudyStyle.accent)
                .frame(minHeight: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFailed ? "Passer" : session.isLast ? "Terminer" : "Phrase suivante")
            .accessibilityIdentifier("pronunciation-next")
        }
    }

    private var isFailed: Bool {
        if case .failed = session.phase { return true }
        return false
    }

    @ViewBuilder
    private var status: some View {
        switch session.phase {
        case .ready:
            hint("Écoute Elena, puis touche Lire et répète la phrase")
        case .recording:
            VStack(spacing: 6) {
                VoiceWaves(live: true).frame(width: 176, height: 24)
                hint("Je t'écoute… touche Envoyer")
            }
        case .judged:
            if session.canAdvance {
                hint(session.result?.hasFault == true ? "Réessaie, ou passe à la suite" : "Phrase passée")
            } else {
                hint("Réessaie la phrase en visant ce son")
            }
        case .micDenied:
            hint("Le micro est refusé : autorise-le dans Réglages › Assimil")
        case .failed:
            Button("Renvoyer la prise", systemImage: "arrow.clockwise") {
                Task { await session.retry() }
            }
            .font(.sans(.caption, .semibold))
            .foregroundStyle(StudyStyle.accent)
            .accessibilityIdentifier("pronunciation-retry")
        case .judging, .finished:
            hint(" ")
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.sans(.caption))
            .foregroundStyle(StudyStyle.secondary)
            .multilineTextAlignment(.center)
    }

    // MARK: - Le bilan

    private var summary: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(session.sentences.isEmpty ? "Rien à travailler" : "Séance finie")
                .font(.custom("Fraunces-SemiBold", size: 26, relativeTo: .title))
            if session.sentences.isEmpty {
                Text("Aucune phrase à travailler pour l'instant.")
                    .font(.sans(.subheadline))
                    .foregroundStyle(StudyStyle.secondary)
                    .padding(.top, 6)
            } else if session.summary.isEmpty {
                Text("Aucune faute sur la séance. ¡Muy bien!")
                    .font(.sans(.subheadline))
                    .foregroundStyle(StudyStyle.secondary)
                    .padding(.top, 6)
                    .accessibilityIdentifier("pronunciation-summary")
            } else {
                SectionCaption("Les sons à reprendre")
                    .padding(.top, 24)
                    .padding(.bottom, 4)
                    .accessibilityIdentifier("pronunciation-summary")
                ForEach(Array(session.summary.enumerated()), id: \.element.symbol) { offset, item in
                    if offset > 0 { Hairline() }
                    HStack(alignment: .firstTextBaseline) {
                        Text(SpanishSounds.label(item.symbol).capitalizedFirst)
                            .font(.sans(.subheadline, .semibold))
                        Spacer()
                        Text(item.count == 1 ? "1 fois" : "\(item.count) fois")
                            .font(.mono(.caption))
                            .foregroundStyle(StudyStyle.secondary)
                    }
                    .padding(.vertical, 14)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Temps d'étude

    private func tick() {
        let now = DayClock.systemNow()
        unrecorded += min(max(0, now.timeIntervalSince(lastTick)), Self.maxGap)
        lastTick = now
    }

    private func recordTime() {
        tick()
        StudyTime.record(unrecorded, as: .pronunciation, in: context)
        unrecorded = 0
        try? context.save()
    }
}

extension String {
    /// « le r roulé » → « Le r roulé ».
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Les mots de la phrase, à la ligne quand la place manque.
struct WordFlow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 8
    /// Chaque ligne centrée, comme la phrase de la maquette.
    var centered = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = centered ? (proposal.width ?? rows.map(\.width).max() ?? 0) : (rows.map(\.width).max() ?? 0)
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = centered ? bounds.minX + max(0, (bounds.width - row.width) / 2) : bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : spacing + size.width
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let gap: CGFloat = rows[rows.count - 1].indices.isEmpty ? 0 : spacing
            rows[rows.count - 1].indices.append(index)
            rows[rows.count - 1].width += gap + size.width
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}

/// L'entrée du shadowing : les phrases sont tirées une fois, à l'ouverture, et pas à
/// chaque fois que le bloc se redessine.
struct ShadowingEntry: View {
    let service: any PronunciationService
    let text: AbsorptionText
    let audio: (Int) -> URL?
    var onFinished: (() -> Void)? = nil

    /// Les sons les plus ratés du dernier mois (`PhonemeStats`). Seules les prises
    /// de la fenêtre sont lues.
    static func weakestSounds(in context: ModelContext, now: Date = DayClock.systemNow()) -> [SpanishTarget] {
        let since = now.addingTimeInterval(-PhonemeStats.window)
        let records = (try? context.fetch(FetchDescriptor<PronunciationRecord>(
            predicate: #Predicate { $0.judgedAt >= since && $0.attempt == 1 }))) ?? []
        return PhonemeStats(records: records, now: now).weakest()
    }

    @Environment(\.modelContext) private var context
    @State private var sentences: [DrillSentence]?
    @State private var focus: [SpanishTarget] = []

    var body: some View {
        if let sentences {
            PronunciationView(sentences: sentences, service: service, context: context,
                              focus: focus, onFinished: onFinished)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(StudyStyle.paper)
                .task {
                    let weakest = Self.weakestSounds(in: context)
                    let picked = PronunciationDrill.shadowing(text: text, focus: weakest, audio: audio)
                    focus = PronunciationDrill.announced(weakest, in: picked)
                    sentences = picked
                }
        }
    }
}

/// La forme d'onde de la maquette sous le mot analysé : dix-neuf barres, le milieu plus
/// marqué. Un repère visuel, pas une mesure.
struct PhoneWave: View {
    let color: Color
    private static let heights: [CGFloat] = [6, 14, 22, 10, 26, 18, 28, 12, 24, 16, 26, 19, 10, 24, 17, 11, 20, 13, 7]

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            ForEach(Array(Self.heights.enumerated()), id: \.offset) { index, height in
                Capsule()
                    .fill(color.opacity(index >= 4 && index <= 11 ? 0.95 : 0.32))
                    .frame(width: 4.5, height: height)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }
}
