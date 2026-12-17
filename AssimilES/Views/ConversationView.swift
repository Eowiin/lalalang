import SwiftUI
import SwiftData
import Translation

/// Une conversation réglée d'avance : celle du calibrage du placement, ou le jeu de
/// rôle de la séance du jour. Un profil fixé (niveau, objectif, lemmes connus), parfois
/// un nombre de réponses, et ce qu'il faut faire du récapitulatif.
struct ConversationSetup {
    let profile: ConversationProfile
    /// Le nombre de réponses au-delà duquel le micro se tait. Nil : sans limite.
    var turns: Int? = nil
    /// La ligne au-dessus des bulles. Nil : le résumé du profil, s'il en a un.
    var intro: String? = nil
    /// À la dernière réponse permise, l'IA conclut la scène (le jeu de rôle, étape 5b).
    var closesScene = false
    /// Ce que dit l'écran une fois les réponses épuisées. Nil : le message du calibrage.
    var limitHint: String? = nil
    /// La vitesse de la voix de l'IA (`LearnerLevel.playbackRate`).
    var playbackRate: Float = 1
    /// La durée visée (la rafale du bloc 4) : un décompte, puis une invitation à
    /// terminer. Rien ne coupe. Nil : pas de durée.
    var targetSeconds: Double? = nil
    /// Le titre de l'écran. Nil : « Conversation ».
    var title: String? = nil
    /// Le sujet de l'ouverture, en espagnol. Nil : l'IA choisit.
    var topic: String? = nil
    /// Mesurer le temps avant chaque réponse, montrer le combo réflexe (la rafale).
    var measuresReflex = false
    /// Le bouton « Le dire en français » (étape 6c, chantier 2) : un débutant (A0-A1), au
    /// jeu de rôle et à la rafale.
    var allowsAsk = false
    /// Une tâche (chantier 5) : « C'est réglé » termine la scène dès l'accord, sans
    /// attendre la dernière réponse permise.
    var settles = false
    /// Le récapitulatif reçu, une fois par conversation (même après « Réessayer »).
    var onReview: ((ConversationReview) -> Void)? = nil
    /// La fin rend la main au lieu de fermer l'écran (« Continuer ») : le récapitulatif
    /// (nil s'il a échoué, ou sans phrase) et le nombre de réponses. Nil : « Fermer ».
    var onDone: ((ConversationReview?, Int) -> Void)? = nil
    /// Posée dans un écran qui a déjà son en-tête de séance (le test de niveau) : la
    /// conversation n'en ajoute pas un deuxième, seulement son titre et ses boutons.
    var embedded = false
}

/// La conversation avec l'IA, en talkie-walkie : elle ouvre, on touche le micro
/// pour parler, on touche à nouveau pour envoyer, elle répond à voix haute.
/// « Terminer » garde la conversation sur l'iPhone et montre le récapitulatif. La
/// règle vit dans `ConversationSession` ; l'écran affiche et transmet.
struct ConversationView: View {

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: SessionPlayer
    @EnvironmentObject private var settings: AppSettings

    @State private var session: ConversationSession
    /// Les répliques de l'IA dont on a demandé le texte, quand il est masqué.
    @State private var revealed: Set<ConversationLine.ID> = []
    /// Les traductions demandées (« Traduire »), faites sur l'iPhone.
    @State private var translations: [ConversationLine.ID: String] = [:]
    @State private var translating: ConversationLine.ID?
    @State private var translationConfig: TranslationSession.Configuration?
    /// Secondes d'étude pas encore inscrites (`StudyTime`).
    @State private var unrecorded: Double = 0
    @State private var lastTick = DayClock.systemNow()
    /// Terminée : l'écran montre le récapitulatif.
    @State private var finished = false
    /// La conversation gardée, complétée par les corrections quand elles arrivent.
    @State private var record: ConversationRecord?
    /// Les fautes des conversations et des écrits d'avant celle-ci, lues en terminant.
    @State private var earlier = ErrorPatterns()

    /// Un silence de plus de deux minutes ne compte que pour deux : le téléphone
    /// posé ne fait pas du temps d'étude.
    private static let maxGap: Double = 120

    /// Le calibrage du placement ou le jeu de rôle de la séance ; nil pour la
    /// conversation libre.
    private let setup: ConversationSetup?
    /// Le récapitulatif a déjà été remis à `setup.onReview`.
    @State private var reviewReported = false

    init(service: any ConversationService, setup: ConversationSetup? = nil) {
        self.setup = setup
        _session = State(initialValue: ConversationSession(service: service,
                                                           sound: Self.sound(rate: setup?.playbackRate ?? 1)))
    }

    private static func sound(rate: Float) -> any ConversationSound {
        #if DEBUG
        if AppEnvironment.fakeServer { return SilentSound() }
        #endif
        return ConversationAudio(rate: rate)
    }

    var body: some View {
        Group {
            if finished {
                ConversationRecapView(review: session.review, objectiveUses: session.lastReview?.objectiveUses,
                                      earlier: earlier,
                                      reflex: session.measuresReflex ? session.reflex : nil,
                                      searched: session.lastReview?.searched,
                                      searchedBecomeCards: setup?.allowsAsk == true,
                                      taskOutcome: session.lastReview?.taskOutcome) { await review() }
            } else {
                VStack(spacing: 0) {
                    transcript
                    controls
                }
            }
        }
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyStyle.paper)
        .modifier(ConversationChrome(title: finished ? "Récapitulatif" : setup?.title ?? "Conversation",
                                     embedded: setup?.embedded == true))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if finished, let onDone = setup?.onDone {
                    Button("Continuer") { onDone(session.lastReview, session.learnerTurns) }
                        .disabled(session.review == .loading)
                        .accessibilityIdentifier("calibration-continue")
                } else if finished {
                    Button("Fermer") { dismiss() }
                        .accessibilityIdentifier("recap-close")
                } else {
                    Button("Terminer") { finish() }
                        .accessibilityIdentifier("conversation-end")
                }
            }
        }
        .task {
            player.pause()
            lastTick = DayClock.systemNow()
            if let setup {
                session.profile = setup.profile
                session.turnLimit = setup.turns
                session.closesScene = setup.closesScene
                session.topic = setup.topic
                session.measuresReflex = setup.measuresReflex
                session.allowsAsk = setup.allowsAsk
            } else if session.profile == nil {
                session.profile = Self.profile(in: context)
            }
            await session.open()
        }
        .onDisappear {
            session.close()
            // Partie par le bouton retour : la conversation est gardée quand même,
            // sans récapitulatif.
            save()
            recordTime()
        }
        .onChange(of: session.phase) { tick() }
        .onChange(of: scenePhase) {
            if scenePhase == .background { recordTime() }
            if scenePhase == .active { lastTick = DayClock.systemNow() }
        }
    }

    // MARK: - Les bulles

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if let intro = setup?.intro {
                        Text(intro)
                            .font(.sans(.footnote))
                            .foregroundStyle(StudyStyle.secondary)
                            .accessibilityIdentifier("conversation-intro")
                    } else if let summary = session.profile?.summary {
                        // Ce que le partenaire a reçu : on voit ce qu'il cherche à faire
                        // pratiquer, et qu'il a bien reçu quelque chose.
                        Text(summary)
                            .font(.sans(.footnote))
                            .foregroundStyle(StudyStyle.secondary)
                            .accessibilityIdentifier("conversation-profile")
                    }
                    ForEach(session.lines) { line in
                        bubble(line).id(line.id)
                    }
                    if session.phase == .opening || session.phase == .waiting {
                        thinking.id("thinking")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 20)
            }
            .onChange(of: session.lines.count) {
                withAnimation { proxy.scrollTo(session.lines.last?.id, anchor: .bottom) }
            }
            .onChange(of: session.phase) {
                if session.phase == .waiting { withAnimation { proxy.scrollTo("thinking", anchor: .bottom) } }
            }
        }
        // La traduction d'une réplique, sur l'iPhone (Translation d'Apple) : elle part
        // quand on touche « Traduire ».
        .translationTask(translationConfig) { translator in
            guard let id = translating, let line = session.lines.first(where: { $0.id == id }) else { return }
            if let response = try? await translator.translate(line.text) {
                translations[id] = response.targetText
            }
            translating = nil
        }
    }

    @ViewBuilder
    private func bubble(_ line: ConversationLine) -> some View {
        switch line.speaker {
        case .learner where line.ask:
            // Une prise en français : elle se distingue d'une réponse. Dessous, la phrase
            // espagnole à répéter (chantier 2).
            VStack(alignment: .trailing, spacing: 10) {
                HStack {
                    Spacer(minLength: 48)
                    VStack(alignment: .trailing, spacing: 4) {
                        Label("En français", systemImage: "text.bubble")
                            .font(.sans(.caption, .semibold))
                            .foregroundStyle(StudyStyle.secondary)
                        Text(line.text)
                            .font(.sans(.subheadline))
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .overlay(UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18,
                                                    bottomTrailingRadius: 5, topTrailingRadius: 18)
                        .strokeBorder(StudyStyle.ochre, lineWidth: 1.5))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("En français : \(line.text)")
                    .accessibilityIdentifier("learner-ask")
                }
                if let recast = line.recast {
                    recastCard(recast, line: line)
                }
            }
        case .learner:
            HStack {
                Spacer(minLength: 48)
                Text(line.text)
                    .font(.sans(.subheadline))
                    .lineSpacing(3)
                    .foregroundStyle(StudyStyle.heroInk)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(StudyStyle.heroStart,
                                in: UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18,
                                                           bottomTrailingRadius: 5, topTrailingRadius: 18))
                    .accessibilityLabel("Toi : \(line.text)")
            }
        case .partner:
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    partnerText(line)
                        .font(.sans(.subheadline))
                        .lineSpacing(3)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .background(StudyStyle.surface,
                                    in: UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 5,
                                                               bottomTrailingRadius: 18, topTrailingRadius: 18))
                    if let french = translations[line.id] {
                        Text(french)
                            .font(.sans(.footnote))
                            .foregroundStyle(StudyStyle.secondary)
                            .marginNote()
                            .padding(.top, 2)
                    }
                    lineActions(line)
                }
                Spacer(minLength: 40)
            }
        }
    }

    /// La phrase espagnole d'une prise en français : à lire, à réécouter, à répéter. Elle
    /// se montre même quand le texte des répliques est masqué : c'est une aide.
    private func recastCard(_ recast: String, line: ConversationLine) -> some View {
        HStack {
            Spacer(minLength: 32)
            VStack(alignment: .leading, spacing: 6) {
                Text("En espagnol")
                    .font(.sans(.caption, .semibold))
                    .foregroundStyle(StudyStyle.ochre)
                Text(recast)
                    .font(.serif(.body))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("recast-text")
                if line.audio?.isEmpty == false {
                    Button(session.playingLine == line.id ? "Arrêter" : "Écouter") {
                        session.replay(line)
                    }
                    .buttonStyle(.plain)
                    .font(.sans(.caption, .medium))
                    .foregroundStyle(StudyStyle.secondary)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(StudyStyle.ochre.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("recast")
        }
    }

    /// Sous une réplique de l'IA : « Traduire » et « Écouter », en petit, comme la maquette.
    private func lineActions(_ line: ConversationLine) -> some View {
        HStack(spacing: 16) {
            if settings.conversationShowsText || revealed.contains(line.id) {
                Button {
                    if translations[line.id] != nil {
                        translations[line.id] = nil
                    } else {
                        translating = line.id
                        if translationConfig == nil {
                            translationConfig = .init(source: Locale.Language(identifier: "es"),
                                                      target: Locale.Language(identifier: "fr"))
                        } else {
                            translationConfig?.invalidate()
                        }
                    }
                } label: {
                    Text(translations[line.id] != nil ? "Masquer la traduction"
                         : translating == line.id ? "Traduction…" : "Traduire")
                }
                .font(.sans(.caption, .semibold))
                .foregroundStyle(StudyStyle.accent)
                .accessibilityIdentifier("partner-translate")
            }
            if line.audio?.isEmpty == false {
                Button(session.playingLine == line.id ? "Arrêter" : "Écouter") {
                    session.replay(line)
                }
                .font(.sans(.caption, .medium))
                .foregroundStyle(StudyStyle.secondary)
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, 2)
    }

    /// Le texte masqué se montre d'un appui : on écoute d'abord, on lit si besoin.
    @ViewBuilder
    private func partnerText(_ line: ConversationLine) -> some View {
        if settings.conversationShowsText || revealed.contains(line.id) {
            Text(line.text)
                .accessibilityIdentifier("partner-line")
        } else {
            Button {
                revealed.insert(line.id)
            } label: {
                Label("Afficher le texte", systemImage: "eye")
            }
            .buttonStyle(.plain)
            .foregroundStyle(StudyStyle.secondary)
        }
    }

    private var thinking: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(session.phase == .opening ? "L'IA prépare la conversation…" : "L'IA t'écoute et réfléchit…")
                .font(.sans(.subheadline))
                .foregroundStyle(StudyStyle.secondary)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(StudyStyle.surface,
                    in: UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 5,
                                               bottomTrailingRadius: 18, topTrailingRadius: 18))
    }

    // MARK: - Le micro

    /// La zone basse de la maquette, sous un filet : les ondes, le micro rond de 58 pt,
    /// et ce qu'il faut faire, en petit.
    private var controls: some View {
        VStack(spacing: 10) {
            if !session.currentHints.isEmpty {
                hints(session.currentHints)
            }
            if session.canAsk {
                askButton
            }
            if setup?.settles == true, session.learnerTurns > 0,
               session.phase == .ready || session.phase == .micDenied {
                settledButton
            }
            if session.measuresReflex, let badge = session.reflex.badge {
                reflexBadge(badge)
            }
            if let target = setup?.targetSeconds {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    countdownTime(target, now: context.date)
                }
            }
            VoiceWaves(live: session.phase == .recording)
                .frame(width: 176, height: 24)
            HStack(spacing: 28) {
                if session.phase == .recording {
                    Button("Annuler", systemImage: "xmark") { session.cancelRecording() }
                        .labelStyle(.iconOnly)
                        .font(.sans(.subheadline, .semibold))
                        .foregroundStyle(StudyStyle.secondary)
                        .frame(width: 44, height: 44)
                        .overlay(Circle().strokeBorder(StudyStyle.hairline, lineWidth: 1))
                        .accessibilityLabel("Annuler la prise")
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }
                micButton
                Color.clear.frame(width: 44, height: 44)
            }
            Group {
                if let target = setup?.targetSeconds {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        countdownStatus(target, now: context.date)
                    }
                } else {
                    status
                }
            }
            .font(.sans(.caption))
        }
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .background(StudyStyle.canvas)
        .overlay(alignment: .top) { Hairline() }
    }

    private var micButton: some View {
        let recording = session.phase == .recording
        let busy = session.phase == .opening || session.phase == .waiting
        return Button {
            Task { await session.toggleMic() }
        } label: {
            Image(systemName: recording ? "arrow.up" : "mic.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 58, height: 58)
                // Une demande en français se distingue d'une réponse : le micro passe en ocre.
                .background(recording && session.asking ? StudyStyle.ochre : StudyStyle.button, in: Circle())
                .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .disabled(busy || isFailed || session.reachedLimit)
        .opacity(busy || isFailed || session.reachedLimit ? 0.4 : 1)
        .sensoryFeedback(.start, trigger: recording)
        .accessibilityLabel(recording ? "Envoyer" : "Parler")
        .accessibilityIdentifier("conversation-mic")
    }

    /// « C'est réglé » : l'accord est trouvé, ou l'on renonce. La scène se termine et le
    /// récapitulatif juge la tâche ; rien n'oblige à attendre la dernière réponse.
    private var settledButton: some View {
        Button {
            finish()
        } label: {
            Label("C'est réglé", systemImage: "checkmark")
        }
        .buttonStyle(StudySecondaryButtonStyle())
        .accessibilityHint("Termine la scène et montre le récapitulatif")
        .accessibilityIdentifier("conversation-settled")
    }

    /// « Le dire en français » : un mot qui manque ou toute la réplique, l'app rend l'espagnol.
    private var askButton: some View {
        Button {
            Task { await session.ask() }
        } label: {
            Label("Le dire en français", systemImage: "text.bubble")
        }
        .buttonStyle(StudySecondaryButtonStyle())
        .accessibilityHint("Dis en français ce que tu veux dire : tu reçois la phrase en espagnol, à répéter")
        .accessibilityIdentifier("conversation-ask")
    }

    private var isFailed: Bool {
        if case .failed = session.phase { return true }
        return false
    }

    @ViewBuilder
    private var status: some View {
        switch session.phase {
        case .ready where session.reachedLimit:
            hint(setup?.limitHint ?? "C'est assez pour situer ton niveau : touche Terminer")
        case .ready where session.awaitsRepeat:
            if let limit = session.turnLimit {
                hint("Répète la phrase, ou réponds autrement (\(session.learnerTurns + 1) sur \(limit))")
            } else {
                hint("Répète la phrase, ou réponds autrement")
            }
        case .ready:
            if let limit = session.turnLimit {
                hint("Touche le micro pour répondre (\(session.learnerTurns + 1) sur \(limit))")
            } else {
                hint("Touche le micro pour répondre")
            }
        case .recording where session.asking:
            hint("Dis-le en français… touche pour envoyer")
        case .recording:
            hint("Je t'écoute… touche pour envoyer")
        case .opening, .waiting:
            hint(" ")
        case .micDenied:
            hint("Le micro est refusé : autorise-le dans Réglages › Assimil")
        case .failed(let reason):
            VStack(spacing: 8) {
                Text(reason)
                    .font(.sans(.subheadline))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                Button("Réessayer", systemImage: "arrow.clockwise") {
                    Task { await session.retry() }
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("conversation-retry")
            }
            .padding(.horizontal, 20)
        }
    }

    /// Le temps qui reste, au-dessus des ondes.
    @ViewBuilder
    private func countdownTime(_ target: Double, now: Date) -> some View {
        let left = max(0, target - now.timeIntervalSince(session.startedAt))
        if left > 0 || session.phase != .ready {
            Text("\(Int(left) / 60):\(String(format: "%02d", Int(left) % 60))")
                .font(.mono(.footnote, .semibold))
                .foregroundStyle(StudyStyle.secondary)
                .accessibilityIdentifier("conversation-countdown")
        }
    }

    /// « Touche Terminer » une fois la durée passée, quand c'est à l'apprenant ; sinon
    /// la consigne habituelle.
    @ViewBuilder
    private func countdownStatus(_ target: Double, now: Date) -> some View {
        let left = max(0, target - now.timeIntervalSince(session.startedAt))
        if left == 0, session.phase == .ready {
            hint("C'est \(Int(target / 60)) minutes : touche Terminer")
                .accessibilityIdentifier("conversation-time-up")
        } else {
            status
        }
    }

    /// Le temps de la dernière réponse ; la série, dès deux réflexes d'affilée.
    private func reflexBadge(_ text: String) -> some View {
        let fast = session.reflex.lastWasReflex
        return Label(text, systemImage: fast ? "bolt.fill" : "timer")
            .font(.sans(.subheadline, .semibold))
            .monospacedDigit()
            .foregroundStyle(fast ? StudyStyle.accent : .secondary)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(StudyStyle.surface, in: Capsule())
            .contentTransition(.numericText())
            .animation(.snappy, value: session.reflex)
            .sensoryFeedback(.success, trigger: session.reflex.streak) { old, new in new >= 2 && new > old }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .accessibilityIdentifier("reflex-badge")
    }

    /// Les débuts de réponse d'un débutant : de quoi se lancer, à dire au micro.
    private func hints(_ hints: [ConversationHint]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Pour commencer ta réponse")
                .font(.sans(.caption, .semibold))
                .foregroundStyle(.secondary)
            ForEach(Array(hints.enumerated()), id: \.offset) { _, hint in
                VStack(alignment: .leading, spacing: 1) {
                    Text(hint.es).font(.serif(.body))
                    Text(hint.fr).font(.sans(.caption)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .marginNote()
            }
        }
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("conversation-hints")
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.sans(.caption))
            .foregroundStyle(StudyStyle.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
    }

    /// Le profil envoyé au partenaire : la faute qui revient, les mots à reprendre.
    private static func profile(in context: ModelContext) -> ConversationProfile? {
        let recognize = Card.Angle.recognize, recall = Card.Angle.recall
        let cards = (try? context.fetch(FetchDescriptor<Card>(
            predicate: #Predicate { $0.angle == recognize || $0.angle == recall }))) ?? []
        return ConversationProfile.make(patterns: ErrorPatterns.load(in: context), cards: cards)
    }

    // MARK: - Fin

    /// Sans phrase de l'apprenant, rien à garder ni à corriger : on revient à
    /// l'accueil.
    private func finish() {
        guard session.learnerSpoke else {
            // Le calibrage rend la main au test, qu'il ne faut pas fermer.
            if let onDone = setup?.onDone { return onDone(nil, 0) }
            return dismiss()
        }
        session.close()
        // Avant de garder celle-ci : elle ne compte pas parmi les précédentes.
        earlier = ErrorPatterns.load(in: context)
        save()
        recordTime()
        withAnimation { finished = true }
        Task { await review() }
    }

    private func review() async {
        await session.requestReview()
        if case .done(let corrections) = session.review, let record {
            record.reviewedCorrections = corrections
            try? context.save()
        }
        if !reviewReported, let reviewed = session.lastReview, let onReview = setup?.onReview {
            reviewReported = true
            onReview(reviewed)
        }
    }

    private func save() {
        guard record == nil, session.learnerSpoke else { return }
        let saved = ConversationRecord(startedAt: session.startedAt, endedAt: DayClock.systemNow(),
                                       messages: session.history)
        if session.measuresReflex, !session.reflex.latencies.isEmpty {
            saved.latencies = session.reflex.latencies
        }
        context.insert(saved)
        try? context.save()
        record = saved
    }

    // MARK: - Temps d'étude

    private func tick() {
        let now = DayClock.systemNow()
        unrecorded += min(max(0, now.timeIntervalSince(lastTick)), Self.maxGap)
        lastTick = now
    }

    private func recordTime() {
        tick()
        StudyTime.record(unrecorded, as: .conversation, in: context)
        unrecorded = 0
        try? context.save()
    }
}

/// L'en-tête de séance, sauf quand la conversation est posée dans un écran qui l'a déjà.
private struct ConversationChrome: ViewModifier {
    let title: String
    let embedded: Bool

    func body(content: Content) -> some View {
        if embedded {
            content.navigationTitle(title)
        } else {
            content.sessionChrome(title)
        }
    }
}
