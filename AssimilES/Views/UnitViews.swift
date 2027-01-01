import SwiftUI
import SwiftData

/// L'onglet Parcours par unités : la carte du niveau, chaque unité avec ses leçons.
struct UnitPathView: View {
    @Query private var progress: [UnitLessonProgress]

    private var entries: [UnitCatalog.Entry] { UnitCatalog.playable() }
    private var units: [LearningUnit] { UnitCatalog.all.filter { unit in entries.contains { $0.unit.id == unit.id } } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    let done = units.filter { lessonsDone($0) == lessons($0).count }.count
                    TabTitle("Parcours \(units.last?.level ?? "")")
                    Text("\(done) unité\(done > 1 ? "s" : "") finie\(done > 1 ? "s" : "") sur \(units.count)")
                        .font(.sans(.footnote))
                        .foregroundStyle(StudyStyle.secondary)
                        .padding(.top, 4)
                    ThinBar(value: Double(done) / Double(max(1, units.count)))
                        .padding(.top, 16)
                        .padding(.bottom, 12)
                    ForEach(units) { unit in
                        if unit.id != units.first?.id { Hairline() }
                        NavigationLink(value: unit.id) { row(unit) }
                            .buttonStyle(ProgramRowStyle())
                            .accessibilityIdentifier("unit-\(unit.id)")
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 32)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .background(StudyStyle.canvas)
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in
                if let unit = units.first(where: { $0.id == id }) {
                    UnitView(unit: unit).toolbar(.hidden, for: .tabBar)
                }
            }
        }
    }

    private func lessons(_ unit: LearningUnit) -> [UnitCatalog.Entry] { entries.filter { $0.unit.id == unit.id } }
    private func lessonsDone(_ unit: LearningUnit) -> Int {
        lessons(unit).filter { LessonPath.isDone($0, progress: progress) }.count
    }

    private func row(_ unit: LearningUnit) -> some View {
        let done = lessonsDone(unit), count = lessons(unit).count
        let known = LessonPath.isKnown(unit, progress: progress)
        return ProgramRow(dot: done == count ? StudyStyle.sage : done > 0 ? StudyStyle.accent : StudyStyle.ochre,
                          title: "\(unit.number). \(unit.title)", detail: unit.canDo,
                          meta: known ? "su" : "\(done) / \(count)", chevron: true, detailLines: 2)
    }
}

/// Une unité : ses leçons, et son test final pour qui la sait déjà.
struct UnitView: View {
    let unit: LearningUnit

    @Environment(\.modelContext) private var context
    @Query private var progress: [UnitLessonProgress]
    @State private var opened: UnitCatalog.Entry?
    @State private var testing = false

    private var entries: [UnitCatalog.Entry] { UnitCatalog.playable(in: [unit]) }
    private var test: [String] { entries.compactMap(\.lesson.test).first ?? [] }
    private var isDone: Bool { entries.allSatisfy { LessonPath.isDone($0, progress: progress) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    SectionCaption("\(unit.level) · Unité \(unit.number)")
                    Text(unit.title).font(.serif()).accessibilityAddTraits(.isHeader)
                    Text(unit.canDo)
                        .font(.sans(.subheadline))
                        .foregroundStyle(StudyStyle.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 0) {
                    ForEach(entries) { entry in
                        Hairline()
                        let item = progress.first { $0.key == entry.id }
                        Button { opened = entry } label: {
                            ProgramRow(dot: LessonPath.isDone(entry, progress: progress) ? StudyStyle.sage : StudyStyle.accent,
                                       title: entry.lesson.title, detail: entry.lesson.goal,
                                       meta: item.map { "\($0.doneSteps.count) / \(LessonStep.steps(of: entry.lesson).count)" },
                                       chevron: true, detailLines: 2)
                        }
                        .buttonStyle(ProgramRowStyle())
                        .accessibilityIdentifier("lesson-\(entry.id)")
                    }
                    Hairline()
                }
                if !isDone, !test.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Tu sais déjà faire tout ça ? Réussis le test final, et l'unité est finie.")
                            .font(.sans(.subheadline))
                            .foregroundStyle(StudyStyle.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Passer le test") { testing = true }
                            .buttonStyle(StudySecondaryButtonStyle(fullWidth: true))
                            .accessibilityIdentifier("unit-test")
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .background(StudyStyle.canvas)
        .sessionChrome("Unité \(unit.number)")
        .navigationDestination(item: $opened) { LessonView(entry: $0) }
        .navigationDestination(isPresented: $testing) {
            UnitTestView(unit: unit, parts: test) { passed in
                if passed {
                    let known = UnitLessonProgress.of(LessonPath.knownKey(unit.id), in: context)
                    known.updatedAt = DayClock.systemNow()
                    known.completedAt = known.completedAt ?? known.updatedAt
                    try? context.save()
                }
                testing = false
            }
            .background(StudyStyle.canvas)
            .sessionChrome("Test final")
        }
    }
}

/// Le test final : un dialogue et un texte jamais vus, trois questions chacun. Pas de
/// traduction ni de texte du dialogue : c'est une mesure.
struct UnitTestView: View {
    let unit: LearningUnit
    /// Les identifiants des textes, dans l'ordre : un dialogue ou une lecture.
    let parts: [String]
    let onDone: (_ passed: Bool) -> Void

    @State private var part = 0
    @State private var heard = false
    /// Par texte, puis par question.
    @State private var answers: [Int: [Int: Int]] = [:]
    @State private var player = LessonPlayer()

    private func questions(_ n: Int) -> [LearningUnit.Question] {
        unit.dialogue(parts[n])?.questions ?? unit.reading(parts[n])?.questions ?? []
    }
    private var total: Int { parts.indices.reduce(0) { $0 + questions($1).count } }
    private var right: Int {
        parts.indices.reduce(0) { sum, n in
            sum + questions(n).enumerated().filter { answers[n]?[$0.offset] == $0.element.answer }.count
        }
    }
    private var passed: Bool { LessonPath.passes(right, of: total) }

    var body: some View {
        LessonPage {
            if part >= parts.count {
                LessonInstruction(title: passed ? "Test réussi" : "Pas encore",
                                  detail: passed ? unit.canDo
                                      : "Il faut 5 bonnes réponses sur 6. Refais les leçons qui t'ont gêné, puis reviens.")
                Text("\(right) sur \(total)")
                    .font(.serif(.largeTitle))
                    .foregroundStyle(passed ? StudyStyle.sage : StudyStyle.accent)
                    .accessibilityIdentifier("test-score")
            } else if let dialogue = unit.dialogue(parts[part]) {
                LessonInstruction(title: "Écoute, puis réponds", detail: "Tu peux réécouter autant que tu veux.")
                listen(dialogue)
                if heard { choices }
            } else if let reading = unit.reading(parts[part]) {
                LessonInstruction(title: reading.title, detail: "Lis, puis réponds.")
                LessonTextCard(text: reading.text)
                choices
            }
        } action: {
            if part >= parts.count {
                Button("J'ai fini") { onDone(passed) }
                    .buttonStyle(StudyPrimaryButtonStyle())
                    .accessibilityIdentifier("lesson-next")
                if !passed {
                    Button("Recommencer le test") { answers = [:]; heard = false; withAnimation { part = 0 } }
                        .buttonStyle(StudySecondaryButtonStyle(fullWidth: true))
                }
            } else if (answers[part]?.count ?? 0) == questions(part).count {
                Button("Continuer") { player.stop(); withAnimation { part += 1 } }
                    .buttonStyle(StudyPrimaryButtonStyle())
                    .accessibilityIdentifier("lesson-next")
            }
        }
        .id(part)
        .onDisappear { player.stop() }
    }

    @ViewBuilder
    private var choices: some View {
        let current = part
        ForEach(questions(current).indices, id: \.self) { n in
            let question = questions(current)[n]
            LessonChoice(question: question.q, options: question.options, answer: question.answer, why: question.why,
                         chosen: Binding(get: { answers[current]?[n] }, set: { answers[current, default: [:]][n] = $0 }))
        }
    }

    private func listen(_ dialogue: LearningUnit.Dialogue) -> some View {
        let playing = player.playing != nil
        let audio = UnitAudio(unitID: unit.id)
        return Button {
            if playing { return player.stop() }
            player.play(dialogue.lines.indices.map { audio.line(dialogue.id, $0) }, id: dialogue.id) { heard = true }
            #if DEBUG
            if AppEnvironment.fakeServer { heard = true }
            #endif
        } label: {
            Label(playing ? "Arrêter" : heard ? "Réécouter" : "Écouter", systemImage: playing ? "stop.fill" : "play.fill")
        }
        .buttonStyle(StudySecondaryButtonStyle(fullWidth: true))
        .accessibilityIdentifier("lesson-play")
    }
}
