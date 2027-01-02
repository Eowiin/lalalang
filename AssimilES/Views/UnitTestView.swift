import SwiftUI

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
