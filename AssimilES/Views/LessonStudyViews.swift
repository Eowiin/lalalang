import SwiftUI

// Les étapes qui marchent sans le PC : écouter, comprendre, lire, et le début d'écrire.

/// Écouter sans texte, répondre, réécouter, répondre, et seulement ensuite lire.
struct LessonListenView: View {
    let entry: UnitCatalog.Entry
    let onDone: () -> Void

    private enum Part { case gist, details, text }
    @State private var part: Part = .gist
    @State private var heard = false
    @State private var gist: Int?
    @State private var answers: [Int: Int] = [:]
    @State private var translated: Set<Int> = []
    @State private var player = LessonPlayer()

    private var dialogue: LearningUnit.Dialogue? { entry.unit.dialogue(entry.lesson.co) }
    private var audio: UnitAudio { UnitAudio(unitID: entry.unit.id) }

    var body: some View {
        LessonPage {
            if let dialogue {
                switch part {
                case .gist:
                    LessonInstruction(title: "Écoute sans lire", detail: "Tu ne comprendras pas tout, c'est normal. Cherche seulement de quoi ça parle.")
                    listenButton(dialogue)
                    if heard, let question = entry.lesson.gist {
                        LessonChoice(question: question.q, options: question.options, answer: question.answer,
                                     why: question.why, chosen: $gist)
                    }
                case .details:
                    LessonInstruction(title: "Réécoute, puis réponds", detail: "Toujours sans le texte. Tu peux réécouter autant que tu veux.")
                    listenButton(dialogue)
                    ForEach(dialogue.questions.indices, id: \.self) { n in
                        let question = dialogue.questions[n]
                        LessonChoice(question: question.q, options: question.options, answer: question.answer,
                                     why: question.why, chosen: $answers[n])
                    }
                case .text:
                    LessonInstruction(title: "Maintenant, lis le dialogue", detail: "Touche une réplique pour voir la traduction.")
                    listenButton(dialogue)
                    ForEach(dialogue.lines.indices, id: \.self) { line(dialogue, $0) }
                }
            }
        } action: {
            switch part {
            case .gist:
                if gist != nil { button("Continuer") { move(to: .details) } }
            case .details:
                if answers.count == dialogue?.questions.count { button("Lire le dialogue") { move(to: .text) } }
            case .text:
                button("J'ai fini", action: onDone)
            }
        }
        .id(part)
        .onDisappear { player.stop() }
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(StudyPrimaryButtonStyle())
            .accessibilityIdentifier("lesson-next")
    }

    private func move(to next: Part) {
        player.stop()
        withAnimation { part = next }
    }

    private func listenButton(_ dialogue: LearningUnit.Dialogue) -> some View {
        let playing = player.playing == "all"
        return Button {
            if playing { return player.stop() }
            player.play(dialogue.lines.indices.map { audio.line(dialogue.id, $0) }, id: "all") { heard = true }
            // Les questions n'attendent pas la dernière seconde : on peut déjà savoir.
            #if DEBUG
            if AppEnvironment.fakeServer { heard = true }
            #endif
        } label: {
            Label(playing ? "Arrêter" : heard ? "Réécouter le dialogue" : "Écouter le dialogue",
                  systemImage: playing ? "stop.fill" : "play.fill")
        }
        .buttonStyle(StudySecondaryButtonStyle(fullWidth: true))
        .accessibilityIdentifier("lesson-play")
    }

    private func line(_ dialogue: LearningUnit.Dialogue, _ index: Int) -> some View {
        let line = dialogue.lines[index]
        let playing = player.playing == "all" && player.index == index || player.playing == "line-\(index)"
        return HStack(alignment: .top) {
            Button {
                if translated.remove(index) == nil { translated.insert(index) }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(line.first ?? "").font(.sans(.caption, .semibold)).foregroundStyle(StudyStyle.secondary)
                    Text(line.last ?? "")
                        .font(.serif(.body, .medium))
                        .foregroundStyle(playing ? StudyStyle.accent : StudyStyle.ink)
                    if translated.contains(index), let french = dialogue.linesFR, index < french.count {
                        Text(french[index])
                            .font(.sans(.subheadline))
                            .foregroundStyle(StudyStyle.secondary)
                            .marginNote()
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            LessonSpeaker(label: line.last ?? "", isPlaying: playing) {
                player.toggle([audio.line(dialogue.id, index)], id: "line-\(index)")
            }
        }
    }
}

/// Les mots, puis les retrouver ; la grammaire ; les phrases à reconnaître.
struct LessonUnderstandView: View {
    let entry: UnitCatalog.Entry
    let onDone: () -> Void

    private enum Part { case words, quiz, grammar, recognise }
    @State private var part: Part = .words
    @State private var quiz: WordQuiz
    @State private var answers: [Int: Int] = [:]
    @State private var player = LessonPlayer()

    init(entry: UnitCatalog.Entry, onDone: @escaping () -> Void) {
        self.entry = entry
        self.onDone = onDone
        let words = entry.unit.words(of: entry.lesson)
        _quiz = State(initialValue: WordQuiz(words: words))
        _part = State(initialValue: words.isEmpty ? .grammar : .words)
    }

    private var audio: UnitAudio { UnitAudio(unitID: entry.unit.id) }

    var body: some View {
        LessonPage {
            switch part {
            case .words: words
            case .quiz: quizView
            case .grammar: grammar
            case .recognise: recognise
            }
        } action: {
            switch part {
            // Un seul mot ne se retrouve pas parmi d'autres.
            case .words: next("Je les ai lus et écoutés") { part = quiz.count < 2 ? .grammar : .quiz }
            case .quiz:
                if quiz.answered { next("Suivant") { advanceQuiz() } }
            case .grammar: next(entry.lesson.recognise.isEmpty ? "J'ai fini" : "Continuer") {
                if entry.lesson.recognise.isEmpty { onDone() } else { part = .recognise }
            }
            case .recognise:
                if answers.count == entry.lesson.recognise.count { next("J'ai fini", action: onDone) }
            }
        }
        // Une nouvelle partie commence en haut.
        .id(part)
        .onDisappear { player.stop() }
    }

    private func next(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title) { player.stop(); withAnimation { action() } }
            .buttonStyle(StudyPrimaryButtonStyle())
            .accessibilityIdentifier("lesson-next")
    }

    private func speaker(_ text: String) -> some View {
        LessonSpeaker(label: text, isPlaying: player.playing == text) { player.toggle([audio.phrase(text)], id: text) }
    }

    private func phrase(_ phrase: LearningUnit.Phrase) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(phrase.es).font(.serif(.body, .medium))
                Text(phrase.fr).font(.sans(.footnote)).foregroundStyle(StudyStyle.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            speaker(phrase.es)
        }
    }

    @ViewBuilder
    private var words: some View {
        let words = entry.unit.words(of: entry.lesson)
        LessonInstruction(title: words.count > 1 ? "Les \(words.count) mots de la leçon" : "Le mot de la leçon",
                          detail: words.count > 1 ? "Écoute chaque mot et répète-le à voix haute. Juste après, tu devras les retrouver."
                              : "Écoute-le et répète-le à voix haute.")
        ForEach(words, id: \.es) { word in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(word.es).font(.serif(.title3))
                        Text(word.fr).font(.sans(.subheadline)).foregroundStyle(StudyStyle.secondary)
                    }
                    Spacer()
                    speaker(word.es)
                }
                if let note = word.note {
                    Text(note).font(.sans(.footnote)).marginNote()
                }
                phrase(.init(es: word.example.es, fr: word.example.fr))
            }
            .studySection()
        }
    }

    @ViewBuilder
    private var quizView: some View {
        if let word = quiz.current {
            LessonInstruction(title: "Comment dit-on ?", detail: "\(quiz.found) sur \(quiz.count) retrouvés. Un mot raté revient à la fin.")
            Text(word.fr).font(.serif())
                .fixedSize(horizontal: false, vertical: true)
            LessonChoice(question: nil, options: quiz.options.map(\.es), answer: quiz.options.firstIndex(of: word) ?? 0,
                         why: nil, chosen: Binding(
                            get: { quiz.answered ? quiz.options.firstIndex(of: quiz.wrong ?? word) : nil },
                            set: { index in
                                guard let index else { return }
                                quiz.choose(quiz.options[index])
                                player.play([audio.phrase(word.es)], id: word.es)
                            }))
        }
    }

    private func advanceQuiz() {
        quiz.next()
        if quiz.current == nil { part = .grammar }
    }

    @ViewBuilder
    private var grammar: some View {
        if let grammar = entry.unit.grammar(entry.lesson.grammar) {
            LessonInstruction(title: grammar.title)
            ForEach(grammar.lines, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
            ForEach(grammar.examples, id: \.es) { phrase($0) }
        }
        ForEach(entry.lesson.culture.filter(entry.unit.culture.indices.contains), id: \.self) { n in
            VStack(alignment: .leading, spacing: 6) {
                SectionCaption("Bon à savoir")
                Text(entry.unit.culture[n]).font(.sans(.subheadline)).fixedSize(horizontal: false, vertical: true)
            }
            .studySection()
        }
    }

    @ViewBuilder
    private var recognise: some View {
        LessonInstruction(title: "Ce qu'on te dira", detail: "Écoute chaque phrase, puis choisis ce qu'elle veut dire.")
        ForEach(entry.lesson.recognise.indices, id: \.self) { n in
            let item = entry.lesson.recognise[n]
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    player.toggle([audio.phrase(item.es)], id: item.es)
                } label: {
                    Label(answers[n] == nil ? "Écouter la phrase \(n + 1)" : item.es,
                          systemImage: player.playing == item.es ? "stop.fill" : "speaker.wave.2.fill")
                }
                .buttonStyle(StudySecondaryButtonStyle())
                LessonChoice(question: nil, options: item.options, answer: item.answer, why: nil, chosen: $answers[n])
            }
            .studySection()
        }
    }
}

/// Un texte tel qu'on le voit dans la vraie vie, ligne par ligne.
struct LessonTextCard: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.serif(.body, .medium))
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(StudyStyle.surface, in: RoundedRectangle(cornerRadius: 14))
            .accessibilityIdentifier("reading-text")
    }
}

/// Le texte rouvert par-dessus l'étape, sans perdre sa place.
private struct LessonTextSheet: View {
    let reading: LearningUnit.Reading
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        LessonPage {
            LessonInstruction(title: reading.title)
            LessonTextCard(text: reading.text)
        } action: {
            Button("Fermer") { dismiss() }
                .buttonStyle(StudyPrimaryButtonStyle())
                .accessibilityIdentifier("reading-close")
        }
        .background(StudyStyle.canvas)
        .presentationDragIndicator(.visible)
    }
}

/// Lire sans traduction, répondre, et seulement ensuite voir le français.
struct LessonReadView: View {
    let entry: UnitCatalog.Entry
    let onDone: () -> Void

    @State private var answers: [Int: Int] = [:]
    @State private var translated = false
    @State private var showsText = false

    private var reading: LearningUnit.Reading? { entry.unit.reading(entry.lesson.ce) }
    private var answered: Bool { answers.count == reading?.questions.count }

    var body: some View {
        LessonPage {
            if let reading {
                LessonInstruction(title: reading.title,
                                  detail: "Lis, puis réponds. Tu n'as pas besoin de comprendre chaque mot.")
                LessonTextCard(text: reading.text)
                if translated, let french = reading.textFR {
                    Text(french)
                        .font(.sans(.subheadline))
                        .foregroundStyle(StudyStyle.secondary)
                        .lineSpacing(4)
                        .marginNote()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("reading-french")
                }
                if answered, reading.textFR != nil {
                    Button(translated ? "Cacher la traduction" : "Voir la traduction") {
                        withAnimation { translated.toggle() }
                    }
                    .buttonStyle(StudySecondaryButtonStyle(fullWidth: true))
                    .accessibilityIdentifier("reading-translate")
                }
                ForEach(reading.questions.indices, id: \.self) { n in
                    let question = reading.questions[n]
                    LessonChoice(question: question.q, options: question.options, answer: question.answer,
                                 why: question.why, chosen: $answers[n])
                }
            }
        } action: {
            if answered {
                Button("J'ai fini", action: onDone)
                    .buttonStyle(StudyPrimaryButtonStyle())
                    .accessibilityIdentifier("lesson-next")
            } else {
                Button("Revoir le texte") { showsText = true }
                    .buttonStyle(StudySecondaryButtonStyle(fullWidth: true))
                    .accessibilityIdentifier("reading-again")
            }
        }
        .sheet(isPresented: $showsText) { if let reading { LessonTextSheet(reading: reading) } }
    }
}

/// Compléter, puis écrire un petit texte, corrigé par le PC et repris une fois. La mission
/// écrite est le même écran, sans rien à compléter.
struct LessonWriteView: View {
    let entry: UnitCatalog.Entry
    let isMission: Bool
    /// À chaque frappe : écrire longtemps n'est pas un silence.
    let onType: () -> Void
    let onDone: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(ServerStatus.self) private var server
    @State private var typed: [Int: String] = [:]
    @State private var checked: Set<Int> = []
    @State private var writing: Bool
    @State private var translated = false
    @State private var sending = false
    @State private var error: String?
    /// Une correction par version du texte : la première, puis la reprise.
    @State private var reviews: [LessonWritingReview] = []
    @State private var player = LessonPlayer()
    @State private var showsSource = false
    @FocusState private var focused: Bool
    /// Le brouillon survit à la fermeture de l'écran.
    @AppStorage private var text: String

    init(entry: UnitCatalog.Entry, mission: Bool = false, onType: @escaping () -> Void, onDone: @escaping () -> Void) {
        self.entry = entry
        isMission = mission
        _writing = State(initialValue: mission || entry.lesson.writing.complete.isEmpty)
        self.onType = onType
        self.onDone = onDone
        _text = AppStorage(wrappedValue: "", "lesson-draft.\(entry.id)" + (mission ? ".mission" : ""))
    }

    private var content: LearningUnit.Writing { isMission ? .init(mission: entry.lesson.mission) : entry.lesson.writing }
    private var source: LearningUnit.Reading? {
        isMission ? entry.lesson.mission.reading : entry.unit.reading(content.source)
    }
    private var isFinished: Bool { reviews.last?.isClean == true || reviews.count >= 2 }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        LessonPage {
            if writing { compose } else { blanks }
        } action: {
            if !writing {
                if checked.count == content.complete.count {
                    if content.brief.isEmpty {
                        primary("J'ai fini", action: onDone)
                    } else {
                        primary("Continuer") { focused = false; withAnimation { writing = true } }
                    }
                }
            } else if isFinished {
                primary("J'ai fini") {
                    LessonWords.recordProduced(text, unit: entry.unit, at: DayClock.systemNow(), in: context)
                    text = ""
                    onDone()
                }
            } else if server.lessons != nil {
                primary(sending ? "Correction…" : reviews.isEmpty ? "Faire corriger" : "Envoyer la nouvelle version") {
                    Task { await send() }
                }
                .disabled(trimmed.isEmpty || sending)
            }
        }
        .id(writing)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                // Le clavier cache le texte d'où l'on part.
                if writing, source != nil {
                    Button("Revoir le texte") { showsSource = true }.accessibilityIdentifier("writing-source")
                }
                Spacer()
                Button("OK") { focused = false }
            }
        }
        .sheet(isPresented: $showsSource) { if let source { LessonTextSheet(reading: source) } }
        .onChange(of: text) { onType() }
        .onChange(of: typed) { onType() }
        .onDisappear { player.stop() }
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(StudyPrimaryButtonStyle())
            .accessibilityIdentifier("lesson-next")
    }

    // MARK: Compléter

    @ViewBuilder
    private var blanks: some View {
        LessonInstruction(title: "Complète les phrases", detail: "Un seul mot à chaque fois.")
        ForEach(content.complete.indices, id: \.self) { n in
            let blank = content.complete[n]
            let right = blank.accepts(typed[n] ?? "")
            VStack(alignment: .leading, spacing: 10) {
                Text(blank.fr).font(.sans(.subheadline)).foregroundStyle(StudyStyle.secondary)
                Text(checked.contains(n) ? blank.full : blank.prompt)
                    .font(.serif(.title3))
                    .fixedSize(horizontal: false, vertical: true)
                if checked.contains(n) {
                    HStack {
                        Label(right ? "Juste" : "Tu as écrit « \(typed[n] ?? "") » ; il faut « \(blank.answer) »",
                              systemImage: right ? "checkmark" : "arrow.turn.down.right")
                            .font(.sans(.subheadline, .semibold))
                            .foregroundStyle(right ? StudyStyle.sage : StudyStyle.accent)
                        Spacer()
                        LessonSpeaker(label: blank.full, isPlaying: player.playing == blank.full) {
                            player.toggle([UnitAudio(unitID: entry.unit.id).phrase(blank.full)], id: blank.full)
                        }
                    }
                } else {
                    HStack {
                        TextField("Le mot qui manque", text: Binding(get: { typed[n] ?? "" }, set: { typed[n] = $0 }))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focused)
                            .onSubmit { check(n) }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(StudyStyle.surface, in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityIdentifier("blank-\(n)")
                        Button("Vérifier") { check(n) }
                            .buttonStyle(StudySecondaryButtonStyle())
                            .disabled((typed[n] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                            .accessibilityIdentifier("blank-check-\(n)")
                    }
                }
            }
            .studySection()
        }
    }

    private func check(_ n: Int) {
        guard !(typed[n] ?? "").trimmingCharacters(in: .whitespaces).isEmpty else { return }
        checked.insert(n)
    }

    // MARK: Écrire

    @ViewBuilder
    private var compose: some View {
        LessonInstruction(title: isFinished ? finishedTitle : !reviews.isEmpty ? "Reprends ton texte" : isMission ? "Ta mission" : content.brief,
                          detail: isFinished ? nil : reviews.isEmpty ? (isMission ? content.brief : "Avec tes mots, sans modèle. La correction vient après.")
                              : "Corrige toi-même ce qui est signalé plus bas, puis renvoie-le.")
        if let source {
            LessonTextCard(text: source.text)
            // À un vrai message, on ne répond que si on l'a compris.
            if isMission, let french = source.textFR {
                if translated { Text(french).font(.sans(.subheadline)).foregroundStyle(StudyStyle.secondary).marginNote() }
                Button(translated ? "Cacher la traduction" : "Voir la traduction") { withAnimation { translated.toggle() } }
                    .buttonStyle(StudySecondaryButtonStyle())
                    .accessibilityIdentifier("writing-translate")
            }
        }
        if isFinished {
            Text(reviews.last?.correctedText ?? text).font(.serif(.title3)).accessibilityIdentifier("writing-final")
            if reviews.last?.isClean == true {
                Label("Rien à corriger", systemImage: "checkmark").foregroundStyle(StudyStyle.sage)
            }
        } else {
            TextEditor(text: $text)
                .focused($focused)
                .frame(minHeight: 110)
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(StudyStyle.surface, in: RoundedRectangle(cornerRadius: 14))
                .autocorrectionDisabled()
                .disabled(sending)
                .accessibilityIdentifier("lesson-text")
        }
        if let error {
            Text(error).font(.sans(.subheadline)).foregroundStyle(.red)
        }
        checks
        if let review = reviews.last {
            ForEach(Array(review.corrections.enumerated()), id: \.offset) { correction($1) }
        }
        if isFinished {
            VStack(alignment: .leading, spacing: 6) {
                SectionCaption("Un exemple")
                Text(content.model).font(.serif(.body, .medium))
            }
            .studySection()
        } else if server.lessons == nil {
            LessonNoServer().studySection()
        }
    }

    private var finishedTitle: String {
        guard isMission else { return "Ton texte" }
        return reviews.last?.present.allSatisfy { $0 } == true ? "Mission réussie" : "Presque !"
    }

    private var checks: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(content.checks.indices, id: \.self) { n in
                let present = reviews.last.map { n < $0.present.count && $0.present[n] }
                Label(content.checks[n] + (present == false ? " (il manque)" : ""),
                      systemImage: present == true ? "checkmark.circle.fill" : "circle")
                    .font(.sans(.subheadline))
                    .foregroundStyle(present == true ? StudyStyle.sage : present == false ? StudyStyle.accent : StudyStyle.secondary)
            }
        }
    }

    /// À la première version, l'endroit et la raison ; la phrase juste vient à la fin.
    private func correction(_ item: ConversationCorrection) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.said).font(.serif(.body, .medium))
            if isFinished {
                Label(item.corrected, systemImage: "arrow.turn.down.right").foregroundStyle(StudyStyle.sage)
            }
            if !item.explanation.isEmpty {
                Text(item.explanation).font(.sans(.subheadline)).marginNote()
            } else if !isFinished {
                Text("Il y a une faute dans cette phrase.").font(.sans(.subheadline)).marginNote()
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .studySection()
        .accessibilityIdentifier("lesson-correction")
    }

    private func send() async {
        guard let service = server.lessons, !sending else { return }
        focused = false
        sending = true
        error = nil
        defer { sending = false }
        do {
            let review = try await service.review(text: trimmed, writing: content, visible: source?.text ?? "",
                                                  phrases: entry.unit.taughtPhrases, level: entry.unit.level)
            withAnimation { reviews.append(review) }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
