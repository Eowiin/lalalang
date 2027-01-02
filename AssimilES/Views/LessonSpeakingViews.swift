import SwiftData
import SwiftUI
import Translation

// Les étapes où l'on parle : elles demandent le PC.

@MainActor
private func lessonSound(rate: Float = 1) -> any ConversationSound {
    #if DEBUG
    if AppEnvironment.fakeServer { return SilentSound() }
    #endif
    return ConversationAudio(rate: rate)
}

/// Le micro rond : un appui écoute, un second envoie.
private struct LessonMic: View {
    let recording: Bool
    let busy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if busy { ProgressView().tint(.white) } else {
                    Image(systemName: recording ? "arrow.up" : "mic.fill").font(.system(size: 22, weight: .semibold))
                }
            }
            .foregroundStyle(.white)
            .frame(width: 58, height: 58)
            .background(StudyStyle.button.opacity(busy ? 0.5 : 1), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .sensoryFeedback(.start, trigger: recording)
        .accessibilityLabel(recording ? "Envoyer" : "Parler")
        .accessibilityIdentifier("lesson-mic")
    }
}

private let micRefused = "Le micro est refusé : autorise-le dans Réglages › \(AppVariant.isBeta ? "lalalang β" : "lalalang")"

/// Répéter, redire de mémoire, changer un élément.
struct LessonSayView: View {
    let entry: UnitCatalog.Entry
    let onDone: () -> Void
    @Environment(\.modelContext) private var context
    @State private var drill: PhraseDrill
    @State private var sound: any ConversationSound
    @State private var playing = false

    init(entry: UnitCatalog.Entry, service: any LessonService, pronunciation: (any PronunciationService)?,
         onDone: @escaping () -> Void) {
        self.entry = entry
        self.onDone = onDone
        let sound = lessonSound()
        _sound = State(initialValue: sound)
        _drill = State(initialValue: PhraseDrill(phrases: entry.lesson.phrases, service: service,
                                                 pronunciation: pronunciation, sound: sound))
    }

    var body: some View {
        LessonPage {
            if let phrase = drill.phrase, let expected = drill.expected {
                Text("Phrase \(drill.index + 1) sur \(drill.phrases.count)")
                    .font(.mono(.caption, .medium)).foregroundStyle(StudyStyle.secondary)
                switch drill.stage {
                case .repeat: LessonInstruction(title: "Écoute, puis répète")
                case .recall: LessonInstruction(title: "Redis-la de mémoire", detail: "Sans la lire ni la réécouter.")
                case .swap:
                    LessonInstruction(title: "Change un élément", detail: "Tu viens de dire : « \(phrase.es) » Dis maintenant :")
                }
                VStack(alignment: .leading, spacing: 8) {
                    if drill.showsSpanish {
                        HStack(alignment: .top) {
                            Text(expected.es)
                                .font(.serif(.title2))
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("drill-es")
                            Spacer(minLength: 8)
                            LessonSpeaker(label: expected.es, isPlaying: playing) { play(expected.es) }
                        }
                    }
                    Text(expected.fr)
                        .font(drill.showsSpanish ? .sans(.subheadline) : .serif(.title2))
                        .foregroundStyle(drill.showsSpanish ? StudyStyle.secondary : StudyStyle.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                outcome
            } else {
                LessonInstruction(title: "C'est dit !", detail: "Il reste à l'écrire, puis à t'en servir pour de vrai.")
            }
        } action: {
            if drill.isFinished {
                Button("J'ai fini", action: onDone)
                    .buttonStyle(StudyPrimaryButtonStyle())
                    .accessibilityIdentifier("lesson-next")
            } else { controls }
        }
        .onAppear {
            sound.begin()
            drill.onJudged = { keep($0) }
        }
        .onDisappear {
            _ = sound.stopRecording()
            sound.end()
        }
    }

    @ViewBuilder
    private var outcome: some View {
        switch drill.phase {
        case .judged(let feedback):
            VStack(alignment: .leading, spacing: 8) {
                if feedback.missing.isEmpty {
                    Label("Bien compris", systemImage: "checkmark").foregroundStyle(StudyStyle.sage)
                } else {
                    Text("J'ai entendu : « \(feedback.heard) »")
                    Text("Pas entendu : \(feedback.missing.joined(separator: ", "))").foregroundStyle(StudyStyle.accent)
                }
                if let tip = feedback.tip { Text(tip).marginNote() }
            }
            .font(.sans(.subheadline))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("drill-feedback")
        case .failed(let reason):
            VStack(alignment: .leading, spacing: 10) {
                Text(reason).font(.sans(.subheadline)).foregroundStyle(.red)
                HStack {
                    Button("Redire") { drill.restart() }.buttonStyle(StudySecondaryButtonStyle())
                    Button("Renvoyer") { Task { await drill.resend() } }.buttonStyle(StudySecondaryButtonStyle())
                }
            }
        case .micDenied:
            Text(micRefused).font(.sans(.subheadline)).foregroundStyle(.red)
        case .ready, .recording, .judging:
            EmptyView()
        }
    }

    @ViewBuilder
    private var controls: some View {
        if case .judged = drill.phase {
            Button("Suivant") { stopAudio(); withAnimation { drill.next() } }
                .buttonStyle(StudyPrimaryButtonStyle())
                .accessibilityIdentifier("lesson-next")
            if drill.canRetry {
                Button("Réessayer une fois") { stopAudio(); Task { await drill.toggleMic() } }
                    .buttonStyle(StudySecondaryButtonStyle(fullWidth: true))
            }
        } else {
            VoiceWaves(live: drill.phase == .recording).frame(width: 176, height: 24)
            LessonMic(recording: drill.phase == .recording, busy: drill.phase == .judging) {
                stopAudio()
                Task { await drill.toggleMic() }
            }
            Text(drill.phase == .recording ? "Je t'écoute… touche pour envoyer"
                 : drill.phase == .judging ? "J'écoute ta phrase…" : "Touche le micro pour parler")
                .font(.sans(.caption)).foregroundStyle(StudyStyle.secondary)
            Button("Passer") { stopAudio(); drill.next() }
                .font(.sans(.footnote, .semibold))
                .foregroundStyle(StudyStyle.secondary)
                .disabled(drill.phase == .recording || drill.phase == .judging)
                .accessibilityIdentifier("drill-skip")
        }
    }

    /// Les sons jugés, et les mots dits sans les lire.
    private func keep(_ judged: PhraseDrill.Judged) {
        let now = DayClock.systemNow()
        if let result = judged.sounds {
            context.insert(PronunciationRecord(judgedAt: now, lesson: PronunciationRecord.unitLesson, sentence: judged.index + 1,
                                               text: judged.text, attempt: judged.attempt, result: result))
            try? context.save()
        }
        if judged.stage != .repeat, judged.isComplete {
            LessonWords.recordProduced(judged.text, unit: entry.unit, at: now, in: context)
        }
    }

    private func play(_ text: String) {
        if playing { return stopAudio() }
        guard drill.phase != .recording, let url = UnitAudio(unitID: entry.unit.id).phrase(text),
              let data = try? Data(contentsOf: url) else { return }
        playing = true
        sound.play(data) { playing = false }
    }

    private func stopAudio() {
        sound.stopPlayback()
        playing = false
    }
}

/// La mission : la consigne d'abord, puis la scène, puis le bilan.
struct LessonMissionView: View {
    let entry: UnitCatalog.Entry
    let onDone: () -> Void
    private let service: any LessonService

    @Environment(\.modelContext) private var context
    @State private var session: MissionSession
    @State private var sound: any ConversationSound
    @State private var started = false
    /// La consigne rouverte pendant la scène.
    @State private var showsBrief = false
    @State private var player = LessonPlayer()
    @State private var translations: [ConversationLine.ID: String] = [:]
    @State private var translating: ConversationLine?
    @State private var translation: TranslationSession.Configuration?

    init(entry: UnitCatalog.Entry, service: any LessonService, onDone: @escaping () -> Void) {
        self.entry = entry
        self.onDone = onDone
        self.service = service
        // La voix de la conversation parle plus vite que celles de l'unité : même ralenti qu'en conversation.
        let sound = lessonSound(rate: LearnerLevel.playbackRate(entry.unit.level))
        _sound = State(initialValue: sound)
        _session = State(initialValue: MissionSession(mission: entry.lesson.mission, level: entry.unit.level,
                                                      service: service, sound: sound))
    }

    private var mission: LearningUnit.Mission { entry.lesson.mission }

    var body: some View {
        Group {
            if !started {
                brief {
                    Button("Commencer la scène") { start() }
                        .buttonStyle(StudyPrimaryButtonStyle())
                        .accessibilityIdentifier("mission-start")
                }
            }
            else if case .ended(let end) = session.phase { outcome(end) }
            else { scene }
        }
        .onChange(of: session.phase) {
            guard case .ended = session.phase else { return }
            let said = session.lines.filter { $0.speaker == .learner }.map(\.text).joined(separator: ". ")
            LessonWords.recordProduced(said, unit: entry.unit, at: DayClock.systemNow(), in: context)
        }
        .onDisappear {
            player.stop()
            session.cancelRecording()
            session.stopPlayback()
            if started { sound.end() }
        }
    }

    // MARK: La consigne, avant la scène et pendant

    private func brief(@ViewBuilder action: () -> some View) -> some View {
        LessonPage {
            LessonInstruction(title: "Ta mission", detail: mission.brief)
            card
            VStack(alignment: .leading, spacing: 8) {
                SectionCaption("À faire, dans l'ordre que tu veux")
                ForEach(mission.boxes.indices, id: \.self) { box($0) }
            }
            VStack(alignment: .leading, spacing: 6) {
                SectionCaption("Si tu es perdu, tu peux dire")
                ForEach(entry.unit.rescue ?? [], id: \.es) { phrase in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(phrase.es).font(.serif(.body, .medium))
                            Text(phrase.fr).font(.sans(.footnote)).foregroundStyle(StudyStyle.secondary)
                        }
                        Spacer()
                        LessonSpeaker(label: phrase.es, isPlaying: player.playing == phrase.es) {
                            player.toggle([UnitAudio(unitID: entry.unit.id).phrase(phrase.es)], id: phrase.es)
                        }
                    }
                }
            }
            Text("La scène se termine toute seule quand tout est coché.")
                .font(.sans(.subheadline)).foregroundStyle(StudyStyle.secondary)
        } action: {
            action()
        }
    }

    /// Relire la consigne sans perdre la scène : la prise en cours est oubliée, rien d'autre.
    private func openBrief() {
        session.cancelRecording()
        session.stopPlayback()
        showsBrief = true
    }

    private func start() {
        player.stop()
        sound.begin()
        started = true
        Task { await session.open() }
    }

    private var card: some View {
        Text(session.visible)
            .font(.sans(.subheadline, .medium))
            .lineSpacing(4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(StudyStyle.surface, in: RoundedRectangle(cornerRadius: 14))
            .accessibilityIdentifier("mission-card")
    }

    private func box(_ n: Int) -> some View {
        let done = session.filled.contains(n)
        return Label(mission.boxes[n].label, systemImage: done ? "checkmark.circle.fill" : "circle")
            .font(.sans(.subheadline, .semibold))
            .foregroundStyle(done ? StudyStyle.sage : StudyStyle.ink)
            .accessibilityValue(done ? "Fait" : "À faire")
            .accessibilityIdentifier("mission-box-\(n)")
    }

    // MARK: Pendant

    private var scene: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                card
                WordFlow { ForEach(mission.boxes.indices, id: \.self) { box($0).padding(.trailing, 14) } }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            Hairline()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(session.lines) { bubble($0).id($0.id) }
                        if session.phase == .opening || session.phase == .waiting {
                            ProgressView().padding(.leading, 8).id("wait")
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: session.lines.count) { withAnimation { proxy.scrollTo(session.lines.last?.id, anchor: .bottom) } }
                .onChange(of: session.phase) { if session.phase == .waiting { withAnimation { proxy.scrollTo("wait", anchor: .bottom) } } }
            }
            controls
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { openBrief() } label: { Image(systemName: "questionmark.circle") }
                    .disabled(session.phase == .waiting || session.phase == .opening)
                    .accessibilityLabel("Revoir la mission")
                    .accessibilityIdentifier("mission-brief")
            }
        }
        .sheet(isPresented: $showsBrief, onDismiss: { player.stop() }) {
            brief {
                Button("Reprendre la scène") { showsBrief = false }
                    .buttonStyle(StudyPrimaryButtonStyle())
                    .accessibilityIdentifier("mission-resume")
            }
            .background(StudyStyle.canvas)
            .presentationDragIndicator(.visible)
        }
        .translationTask(translation) { translator in
            guard let line = translating else { return }
            if let response = try? await translator.translate(line.text) { translations[line.id] = response.targetText }
            translating = nil
        }
    }

    private func bubble(_ line: ConversationLine) -> some View {
        let mine = line.speaker == .learner
        return HStack {
            if mine { Spacer(minLength: 48) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 6) {
                Text(line.text)
                    .font(.sans())
                    .foregroundStyle(mine ? StudyStyle.heroInk : StudyStyle.ink)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(mine ? StudyStyle.heroStart : StudyStyle.surface, in: RoundedRectangle(cornerRadius: 18))
                    .accessibilityLabel((mine ? "Toi : " : "") + line.text)
                if mine, session.canUndo, line.id == session.lines.last(where: { $0.speaker == .learner })?.id {
                    Button("Ce n'est pas ce que j'ai dit") { withAnimation { session.undo() } }
                        .buttonStyle(.plain)
                        .font(.sans(.caption, .semibold)).foregroundStyle(StudyStyle.accent)
                        .frame(minHeight: 32)
                        .accessibilityIdentifier("mission-undo")
                }
                if !mine {
                    if let french = translations[line.id] {
                        Text(french).font(.sans(.footnote)).foregroundStyle(StudyStyle.secondary).marginNote()
                    }
                    HStack(spacing: 18) {
                        Button(session.playingLine == line.id ? "Arrêter" : "Réécouter") { session.replay(line) }
                        if translations[line.id] == nil { Button("Traduire") { translate(line) } }
                    }
                    .buttonStyle(.plain)
                    .font(.sans(.caption, .semibold)).foregroundStyle(StudyStyle.accent)
                    .frame(minHeight: 32)
                }
            }
            if !mine { Spacer(minLength: 40) }
        }
    }

    private func translate(_ line: ConversationLine) {
        translating = line
        if translation == nil {
            translation = .init(source: Locale.Language(identifier: "es"), target: Locale.Language(identifier: "fr"))
        } else {
            translation?.invalidate()
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            if let help = session.help {
                let box = mission.boxes[help.box]
                VStack(alignment: .leading, spacing: 4) {
                    Text(box.hint).font(.sans(.subheadline))
                    if help.showsModel { Text("« \(box.model) »").font(.serif(.body, .medium)) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .marginNote()
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("mission-help-text")
            }
            HStack {
                Group {
                    if session.phase == .recording {
                        Button("Annuler") { session.cancelRecording() }
                    } else {
                        Button(session.help?.showsModel == false ? "Le modèle" : "Aide") { withAnimation { session.askHelp() } }
                            .disabled(session.help?.showsModel == true)
                            .accessibilityIdentifier("mission-help")
                    }
                }
                .font(.sans(.subheadline, .semibold))
                .frame(width: 90, alignment: .leading)
                Spacer()
                LessonMic(recording: session.phase == .recording,
                          busy: session.phase == .waiting || session.phase == .opening) {
                    Task { await session.toggleMic() }
                }
                Spacer()
                Color.clear.frame(width: 90, height: 1)
            }
            status
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Hairline() }
    }

    @ViewBuilder
    private var status: some View {
        switch session.phase {
        case .failed(let reason):
            Text(reason).font(.sans(.subheadline)).foregroundStyle(.red).multilineTextAlignment(.center)
            HStack {
                if !session.lines.isEmpty {
                    Button("Redire") { session.speakAgain() }.buttonStyle(StudySecondaryButtonStyle())
                }
                Button("Réessayer") { Task { await session.retry() } }.buttonStyle(StudySecondaryButtonStyle())
            }
        case .micDenied:
            Text(micRefused).font(.sans(.caption)).foregroundStyle(.red)
        case .recording:
            Text("Je t'écoute… touche pour envoyer").font(.sans(.caption)).foregroundStyle(StudyStyle.secondary)
        case .ready:
            Text("Touche le micro et réponds en espagnol").font(.sans(.caption)).foregroundStyle(StudyStyle.secondary)
        case .opening, .waiting, .ended:
            Text(" ").font(.sans(.caption))
        }
    }

    // MARK: Après

    private func outcome(_ end: MissionReply.End) -> some View {
        LessonPage {
            LessonInstruction(title: end == .success ? "Mission réussie" : "Presque !",
                              detail: end == .success ? entry.lesson.goal.replacingOccurrences(of: "Tu sauras", with: "Tu sais")
                                  : "La scène est finie, mais il manque quelque chose.")
            ForEach(mission.boxes.indices, id: \.self) { n in
                VStack(alignment: .leading, spacing: 4) {
                    box(n)
                    if !session.filled.contains(n) {
                        Text("Tu pouvais dire : « \(mission.boxes[n].model) »").font(.sans(.subheadline)).marginNote()
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                SectionCaption("La scène")
                ForEach(session.lines) { line in
                    Text((line.speaker == .learner ? "Toi : " : "— ") + line.text)
                        .font(.sans(.subheadline))
                        .foregroundStyle(line.speaker == .learner ? StudyStyle.ink : StudyStyle.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .studySection()
        } action: {
            Button("J'ai fini", action: onDone)
                .buttonStyle(StudyPrimaryButtonStyle())
                .accessibilityIdentifier("lesson-next")
            Button("Rejouer la scène") { replay() }
                .buttonStyle(StudySecondaryButtonStyle(fullWidth: true))
        }
    }

    private func replay() {
        session.stopPlayback()
        translations = [:]
        session = MissionSession(mission: mission, level: entry.unit.level, service: service, sound: sound)
        Task { await session.open() }
    }
}
