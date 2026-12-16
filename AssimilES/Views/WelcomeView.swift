import SwiftUI
import AVFAudio
import Speech

/// L'accueil d'une installation neuve : bienvenue, le PC de la maison, la voix. Il se
/// referme sur le test de niveau. Il ne revient jamais une fois passé.
struct WelcomeView: View {
    /// L'accueil est fini : le test de niveau s'ouvre ensuite.
    let onFinish: () -> Void

    @State private var page: Page = .hello

    enum Page: Int {
        case hello, server, voice
    }

    var body: some View {
        Group {
            switch page {
            case .hello:
                WelcomeHello { go(.server) }
            case .server:
                WelcomeServerPage(back: { go(.hello) }, next: { go(.voice) })
            case .voice:
                WelcomeVoicePage(back: { go(.server) }, next: onFinish)
            }
        }
        .transition(.opacity)
    }

    private func go(_ next: Page) {
        withAnimation(.easeInOut(duration: 0.25)) { page = next }
    }

    /// L'accueil ne s'affiche qu'aux nouveaux venus : ni passé, ni test commencé.
    static func isNeeded(done: Bool, hasPlacement: Bool) -> Bool {
        !done && !hasPlacement
    }
}

// MARK: - Bienvenue

private struct WelcomeHello: View {
    let next: () -> Void

    var body: some View {
        ZStack {
            LinearGradient(colors: [StudyStyle.heroStart, StudyStyle.heroEnd],
                           startPoint: UnitPoint(x: 0.29, y: 0), endPoint: UnitPoint(x: 0.71, y: 1))
            HeroWaves()
                .stroke(StudyStyle.heroInk.opacity(0.16), lineWidth: 1.2)
            HeroRings()
                .stroke(StudyStyle.heroInk.opacity(0.16), style: StrokeStyle(lineWidth: 0.9, dash: [3, 5]))
        }
        .ignoresSafeArea()
        .overlay {
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                Text("lalalang")
                    .font(.custom("Fraunces-SemiBold", size: 56, relativeTo: .largeTitle))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("welcome-title")
                Text("L'espagnol, chaque jour, à ton niveau.")
                    .font(.serif(.title3, .regular))
                    .padding(.top, 4)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Une séance par jour, en quatre blocs : réviser, lire et écouter, t'entraîner, parler. "
                         + "Elle suit ce que tu sais et revient sur ce que tu rates.")
                    Text("Pour commencer : deux réglages, puis un test pour situer ton niveau.")
                        .opacity(0.85)
                }
                .font(.sans(.callout))
                .padding(.top, 28)
                Spacer()
                Button(action: next) {
                    HStack(spacing: 8) {
                        Text("C'est parti")
                        Image(systemName: "arrow.right")
                    }
                    .font(.sans(.headline, .semibold))
                    .foregroundStyle(StudyStyle.heroPillInk)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(StudyStyle.heroPill, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("welcome-start")
            }
            .foregroundStyle(StudyStyle.heroInk)
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
            .frame(maxWidth: 600)
        }
    }
}

// MARK: - Cadre des étapes

/// Le cadre des deux étapes : retour, compteur et barre, comme les séances.
private struct WelcomeStep<Content: View, Actions: View>: View {
    let number: Int
    let title: String
    let back: () -> Void
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                HStack {
                    Button(action: back) {
                        Label("Retour", systemImage: "chevron.left")
                            .font(.sans(.footnote, .semibold))
                            .foregroundStyle(StudyStyle.secondary)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("welcome-back")
                    Spacer()
                    Text("\(number) / 2")
                        .font(.mono(.caption, .semibold))
                        .foregroundStyle(StudyStyle.accent)
                        .accessibilityLabel("Étape \(number) sur 2")
                }
                ThinBar(value: Double(number) / 2, color: StudyStyle.accent, height: 3)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(title)
                        .font(.serif(.title))
                        .foregroundStyle(StudyStyle.ink)
                        .accessibilityAddTraits(.isHeader)
                    content
                }
                .padding(20)
                .frame(maxWidth: 600, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            VStack(spacing: 8) { actions }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 16)
                .frame(maxWidth: 600)
        }
        .background(StudyStyle.canvas)
    }
}

// MARK: - Le PC

private struct WelcomeServerPage: View {
    let back: () -> Void
    let next: () -> Void

    @EnvironmentObject private var settings: AppSettings
    @Environment(ServerStatus.self) private var server
    @Environment(ServerStarter.self) private var starter
    @State private var upSnapPassword = UpSnapPassword.read()

    private var noAddress: Bool { settings.serverAddress.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        WelcomeStep(number: 1, title: "Ton PC", back: back) {
            Text("Le PC de la maison corrige tes phrases, fait parler l'IA et écoute tes sons. "
                 + "L'app le joint par Tailscale, chez toi comme dehors.")
                .foregroundStyle(StudyStyle.ink)
            field("Adresse du PC", placeholder: "nom-du-pc.reseau.ts.net", text: $settings.serverAddress,
                  id: "welcome-server-address")
            field("UpSnap · adresse du NAS · facultatif", placeholder: "nas.xxxx.ts.net", text: $settings.upSnapAddress,
                  id: "welcome-upsnap-address")
            HStack(spacing: 10) {
                TextField("Identifiant", text: $settings.upSnapUser)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.username)
                    .padding(12)
                    .background(StudyStyle.surface, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("welcome-upsnap-user")
                SecureField("Mot de passe", text: $upSnapPassword)
                    .textContentType(.password)
                    .padding(12)
                    .background(StudyStyle.surface, in: RoundedRectangle(cornerRadius: 12))
                    .onChange(of: upSnapPassword) { UpSnapPassword.save(upSnapPassword) }
                    .accessibilityIdentifier("welcome-upsnap-password")
            }
            .font(.sans(.callout))
            Text("UpSnap réveille le PC éteint. Sans lui, le serveur ne s'allume que si le PC l'est déjà.")
                .font(.sans(.footnote))
                .foregroundStyle(StudyStyle.secondary)
            status
                .padding(.top, 4)
        } actions: {
            if server.isOnline {
                Button("Continuer", action: next)
                    .buttonStyle(StudyPrimaryButtonStyle())
                    .accessibilityIdentifier("welcome-server-next")
            } else {
                Button(AppVariant.controlsServerPower ? "Allumer le serveur" : "Vérifier le serveur dev",
                       systemImage: "power") { connect() }
                    .buttonStyle(StudyPrimaryButtonStyle())
                    .disabled(noAddress || starter.isBusy || server.state == .checking)
                    .accessibilityIdentifier("welcome-server-start")
                Button("Passer pour l'instant", action: next)
                    .font(.sans(.subheadline, .semibold))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("welcome-server-skip")
                Text("Sans le PC, le test se limite au vocabulaire. Le reste attendra que tu l'allumes.")
                    .font(.sans(.footnote))
                    .foregroundStyle(StudyStyle.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .task {
            if !noAddress && !server.isOnline { await server.check(address: settings.serverAddress) }
        }
    }

    private func field(_ label: String, placeholder: String, text: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionCaption(label)
            TextField(placeholder, text: text)
                .font(.mono(.callout))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.done)
                .padding(12)
                .background(StudyStyle.surface, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        }
    }

    @ViewBuilder
    private var status: some View {
        if let label = starter.phase.label {
            statusLine(label, color: StudyStyle.ochre, busy: true)
        } else if server.isOnline {
            statusLine("Serveur en ligne", color: StudyStyle.sage)
                .accessibilityIdentifier("welcome-server-online")
        } else if case .failed(let reason) = starter.phase {
            statusLine(reason, color: StudyStyle.accent)
        } else if server.state == .checking {
            statusLine("Contact du serveur…", color: StudyStyle.ochre, busy: true)
        } else if case .offline(let reason) = server.state {
            statusLine("Hors ligne · \(reason)", color: StudyStyle.secondary)
        }
    }

    private func statusLine(_ text: String, color: Color, busy: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if busy {
                ProgressView().controlSize(.small).tint(color)
            } else {
                Circle().fill(color).frame(width: 8, height: 8)
            }
            Text(text)
                .font(.sans(.subheadline))
                .foregroundStyle(StudyStyle.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// Un serveur déjà lancé répond tout de suite ; sinon le réveil et le lanceur.
    private func connect() {
        Task {
            await server.check(address: settings.serverAddress)
            guard !server.isOnline else { return }
            await starter.start(serverAddress: settings.serverAddress, upSnap: settings.upSnap,
                                status: server)
        }
    }
}

// MARK: - La voix

private struct WelcomeVoicePage: View {
    let back: () -> Void
    let next: () -> Void

    @State private var access = VoiceAccess.current()
    @State private var asking = false

    var body: some View {
        WelcomeStep(number: 2, title: "Ta voix", back: back) {
            Text("Tu vas beaucoup parler : répondre à voix haute, converser avec l'IA, lire pour tes sons. "
                 + "Il faut le micro, et la reconnaissance vocale, qui tourne sur le téléphone.")
                .foregroundStyle(StudyStyle.ink)
            switch access {
            case .granted:
                Label("Micro et reconnaissance autorisés", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(StudyStyle.sage)
                    .accessibilityIdentifier("welcome-voice-granted")
            case .denied:
                Label("Refusé pour l'instant. Tu pourras l'autoriser dans Réglages › lalalang.",
                      systemImage: "mic.slash")
                    .foregroundStyle(StudyStyle.secondary)
            case .undetermined:
                EmptyView()
            }
            Text("Vient ensuite le test de niveau : ton vocabulaire, puis des phrases à compléter, "
                 + "une courte conversation et quelques phrases à lire.")
                .font(.sans(.footnote))
                .foregroundStyle(StudyStyle.secondary)
                .padding(.top, 8)
        } actions: {
            if access == .undetermined {
                Button("Autoriser le micro") { ask() }
                    .buttonStyle(StudyPrimaryButtonStyle())
                    .disabled(asking)
                    .accessibilityIdentifier("welcome-voice-allow")
            } else {
                Button("Commencer le test", action: next)
                    .buttonStyle(StudyPrimaryButtonStyle())
                    .accessibilityIdentifier("welcome-finish")
            }
        }
    }

    private func ask() {
        asking = true
        Task {
            access = await VoiceAccess.request()
            asking = false
        }
    }
}

/// Le micro et la reconnaissance vocale, demandés ensemble : l'un sans l'autre ne
/// sert à rien dans l'app.
enum VoiceAccess: Equatable {
    case undetermined, granted, denied

    static func current() -> VoiceAccess {
        combine(mic: AVAudioApplication.shared.recordPermission, speech: SFSpeechRecognizer.authorizationStatus())
    }

    static func combine(mic: AVAudioApplication.recordPermission,
                        speech: SFSpeechRecognizerAuthorizationStatus) -> VoiceAccess {
        if mic == .denied || speech == .denied || speech == .restricted { return .denied }
        if mic == .granted && speech == .authorized { return .granted }
        return .undetermined
    }

    static func request() async -> VoiceAccess {
        _ = await AVAudioApplication.requestRecordPermission()
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { _ in continuation.resume() }
            }
        }
        let now = current()
        return now == .undetermined ? .denied : now
    }
}
