import Foundation
import Security
import Observation

/// Ce que renvoie le lanceur du PC (`server/lanceur/lanceur.py`).
struct LauncherState: Decodable, Equatable {
    /// `lance` ou `arrete`.
    let serveur: String
    /// La fin du journal d'un serveur qui s'est arrêté seul.
    let erreur: String?

    var isRunning: Bool { serveur == "lance" }
}

/// Allumer le serveur à la demande (#123). Le serveur ne démarre jamais tout seul :
/// le PC sert aussi à autre chose.
///
/// - Le **réveil** passe par UpSnap, sur le NAS : il envoie le paquet Wake-on-LAN.
///   L'iPhone ne peut pas : le paquet ne traverse pas Tailscale, et iOS bloque la diffusion.
/// - Le **lanceur**, sur le PC (`server/lanceur`), tourne dès que Windows démarre, sans
///   rien charger. `tailscale serve` le sert sous `/lanceur`, à l'adresse du serveur.
enum ServerPower {

    /// Le port d'UpSnap par défaut (PocketBase).
    static let defaultUpSnapPort = 8090

    static func launcherURL(base: URL) -> URL {
        base.appending(path: "lanceur")
    }

    /// L'adresse d'UpSnap. Le NAS se joint par son nom Tailscale, en HTTP simple : iOS
    /// l'accepte pour `*.ts.net` (Info.plist), pas pour une adresse IP. `nas.x.ts.net`
    /// devient `http://nas.x.ts.net:8090`.
    static func upSnapURL(from input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else { return nil }
        if components.port == nil && scheme == "http" { components.port = defaultUpSnapPort }
        return components.url
    }
}

/// Le compte UpSnap qui réveille le PC. Le mot de passe vit dans le trousseau.
struct UpSnapAccount: Equatable, Sendable {
    var address: String
    var user: String
    var password: String
    /// Le nom de l'appareil dans UpSnap. Vide : le seul appareil que le compte voit.
    var device: String

    var isSet: Bool {
        ServerPower.upSnapURL(from: address) != nil && !user.trimmingCharacters(in: .whitespaces).isEmpty
            && !password.isEmpty
    }
}

/// Réveiller le PC par l'API d'UpSnap : connexion, appareil, réveil.
enum UpSnap {

    struct Failure: LocalizedError, Equatable {
        let reason: String
        var errorDescription: String? { reason }
    }

    private struct Auth: Decodable { let token: String }
    private struct Devices: Decodable {
        struct Device: Decodable { let id: String; let name: String }
        let items: [Device]
    }

    /// Envoie le paquet de réveil. Ne bloque pas jusqu'au réveil du PC : on attend son
    /// lanceur ensuite.
    static func wake(_ account: UpSnapAccount, session: URLSession) async throws {
        guard let base = ServerPower.upSnapURL(from: account.address) else {
            throw Failure(reason: "Adresse d'UpSnap invalide")
        }
        let token = try await login(account, base: base, session: session)
        let id = try await deviceID(account, base: base, token: token, session: session)
        var components = URLComponents(url: base.appending(path: "api/upsnap/wake/\(id)"),
                                       resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "async", value: "true")]
        let (code, _) = try await send(URLRequest(url: components.url!, timeoutInterval: 10), token: token,
                                       session: session)
        guard code == 200 else {
            throw Failure(reason: code == 403 ? "Ce compte UpSnap n'a pas le droit d'allumer le PC"
                                              : "UpSnap refuse le réveil (code \(code))")
        }
    }

    /// Un compte ordinaire, sinon l'administrateur : UpSnap a les deux.
    private static func login(_ account: UpSnapAccount, base: URL, session: URLSession) async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["identity": account.user.trimmingCharacters(in: .whitespaces),
                                                               "password": account.password])
        for collection in ["users", "_superusers"] {
            var request = URLRequest(url: base.appending(path: "api/collections/\(collection)/auth-with-password"),
                                     timeoutInterval: 8)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            let (code, data) = try await send(request, token: nil, session: session)
            if code == 200, let auth = try? JSONDecoder().decode(Auth.self, from: data) { return auth.token }
        }
        throw Failure(reason: "UpSnap refuse l'identifiant ou le mot de passe")
    }

    private static func deviceID(_ account: UpSnapAccount, base: URL, token: String,
                                 session: URLSession) async throws -> String {
        var components = URLComponents(url: base.appending(path: "api/collections/devices/records"),
                                       resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "perPage", value: "200")]
        let (code, data) = try await send(URLRequest(url: components.url!, timeoutInterval: 8), token: token,
                                          session: session)
        guard code == 200, let devices = try? JSONDecoder().decode(Devices.self, from: data) else {
            throw Failure(reason: "UpSnap ne donne pas la liste des appareils (code \(code))")
        }
        let wanted = account.device.trimmingCharacters(in: .whitespaces)
        if wanted.isEmpty {
            if devices.items.count == 1 { return devices.items[0].id }
            guard !devices.items.isEmpty else { throw Failure(reason: "Ce compte UpSnap ne voit aucun appareil") }
            throw Failure(reason: "Plusieurs appareils dans UpSnap (\(devices.items.map(\.name).joined(separator: ", "))) : "
                          + "indique lequel dans les Réglages")
        }
        guard let device = devices.items.first(where: { $0.name.localizedCaseInsensitiveCompare(wanted) == .orderedSame })
        else { throw Failure(reason: "Aucun appareil « \(wanted) » dans UpSnap") }
        return device.id
    }

    private static func send(_ request: URLRequest, token: String?, session: URLSession) async throws -> (Int, Data) {
        var request = request
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        do {
            let (data, response) = try await session.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch let error as URLError {
            throw Failure(reason: "NAS injoignable : \(HomeServer.message(for: error))")
        }
    }
}

/// Le mot de passe d'UpSnap, dans le trousseau plutôt que dans les réglages.
enum UpSnapPassword {
    private static let service = "lalang.upsnap"

    static func read() -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ password: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        SecItemDelete(query as CFDictionary)
        guard !password.isEmpty else { return }
        var item = query
        item[kSecValueData as String] = Data(password.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }
}

/// Les étapes de « Allumer le serveur », pour les Réglages.
@Observable
@MainActor
final class ServerStarter {

    enum Phase: Equatable {
        case idle
        case contacting
        case waking
        case waitingForPC
        case starting
        case waitingForServer
        case stopping
        case shuttingDown
        case failed(String)

        var label: String? {
            switch self {
            case .idle, .failed: nil
            case .contacting: "Contact du PC…"
            case .waking: "Réveil du PC…"
            case .waitingForPC: "Démarrage du PC…"
            case .starting: "Lancement du serveur…"
            case .waitingForServer: "Chargement des modèles…"
            case .stopping: "Arrêt du serveur…"
            case .shuttingDown: "Extinction du PC…"
            }
        }
    }

    private(set) var phase: Phase = .idle
    private let session: URLSession
    private let pollInterval: Duration
    private let pcTimeout: Duration
    private let serverTimeout: Duration

    /// Windows démarre en une minute ou deux ; le serveur charge ses modèles en vingt
    /// secondes, plus au premier lancement.
    init(session: URLSession = .shared, pollInterval: Duration = .seconds(3),
         pcTimeout: Duration = .seconds(240), serverTimeout: Duration = .seconds(240)) {
        self.session = session
        self.pollInterval = pollInterval
        self.pcTimeout = pcTimeout
        self.serverTimeout = serverTimeout
    }

    var isBusy: Bool {
        switch phase {
        case .idle, .failed: false
        default: true
        }
    }

    /// Ce que dit le lanceur, ou pourquoi il ne dit rien.
    private enum Reach {
        case launcher(LauncherState)
        /// `tailscale serve` répond 502 : Windows est là, le lanceur pas (encore).
        case pcWithoutLauncher
        case unreachable
    }

    func start(serverAddress: String, upSnap: UpSnapAccount, status: ServerStatus) async {
        guard !isBusy else { return }
        guard AppVariant.controlsServerPower else {
            // La β : le lanceur ne sert que la prod. On regarde seulement si le serveur dev répond.
            phase = .contacting
            await status.check(address: serverAddress)
            return phase = status.isOnline ? .idle : .failed(AppVariant.manualServerHint)
        }
        guard let base = HomeServer.baseURL(from: serverAddress) else {
            return phase = .failed("Adresse du serveur invalide")
        }
        let launcher = ServerPower.launcherURL(base: base)
        phase = .contacting
        var state: LauncherState
        switch await reach(launcher) {
        case .launcher(let found):
            state = found
        case .pcWithoutLauncher:
            phase = .waitingForPC
            switch await waitForLauncher(launcher, wakeAgain: nil, serverAddress: serverAddress, status: status) {
            case .launcher(let found): state = found
            case .serverOnline: return phase = .idle
            case nil:
                return phase = .failed("Le PC est allumé, mais le lanceur ne répond pas. Lance le serveur à la main, "
                                       + "ou installe le lanceur (tâche planifiée)")
            }
        case .unreachable:
            guard upSnap.isSet else {
                return phase = .failed("Le PC ne répond pas, et UpSnap n'est pas réglé pour le réveiller")
            }
            phase = .waking
            if let error = await wake(upSnap) { return phase = .failed(error) }
            phase = .waitingForPC
            switch await waitForLauncher(launcher, wakeAgain: upSnap, serverAddress: serverAddress, status: status) {
            case .launcher(let found): state = found
            case .serverOnline: return phase = .idle
            case nil:
                return phase = .failed("Le PC ne répond pas après le réveil : le Wake-on-LAN est-il activé ?")
            }
        }
        if !state.isRunning {
            phase = .starting
            do {
                state = try await HomeServer.post("demarrer", base: launcher, body: Data(), contentType: "application/json",
                                                  timeout: 10, session: session, as: LauncherState.self)
            } catch {
                return phase = .failed(error.localizedDescription)
            }
            guard state.isRunning else {
                return phase = .failed(state.erreur ?? "Le serveur n'a pas démarré")
            }
        }
        phase = .waitingForServer
        let clock = ContinuousClock()
        let deadline = clock.now + serverTimeout
        var round = 0
        while clock.now < deadline {
            await status.check(address: serverAddress)
            if status.isOnline { return phase = .idle }
            round += 1
            // Un serveur qui tombe au chargement (clé manquante, CUDA) : inutile d'attendre.
            if round.isMultiple(of: 3), case .launcher(let current) = await reach(launcher), !current.isRunning {
                return phase = .failed(current.erreur ?? "Le serveur s'est arrêté")
            }
            guard (try? await Task.sleep(for: pollInterval)) != nil else { return phase = .idle }
        }
        phase = .failed("Le serveur ne répond toujours pas après quatre minutes")
    }

    func stop(serverAddress: String, status: ServerStatus) async {
        guard AppVariant.controlsServerPower, !isBusy, let base = HomeServer.baseURL(from: serverAddress) else { return }
        phase = .stopping
        do {
            _ = try await HomeServer.post("arreter", base: ServerPower.launcherURL(base: base), body: Data(),
                                          contentType: "application/json", timeout: 30, session: session,
                                          as: LauncherState.self)
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
        }
        await status.check(address: serverAddress)
    }

    /// Éteindre le PC : le lanceur arrête le serveur, puis Windows. Le PC ne répond
    /// plus quelques secondes après.
    func shutDownPC(serverAddress: String, status: ServerStatus) async {
        guard AppVariant.controlsServerPower, !isBusy, let base = HomeServer.baseURL(from: serverAddress) else { return }
        struct Off: Decodable { let eteint: Bool }
        phase = .shuttingDown
        do {
            _ = try await HomeServer.post("eteindre", base: ServerPower.launcherURL(base: base), body: Data(),
                                          contentType: "application/json", timeout: 30, session: session,
                                          as: Off.self)
            phase = .idle
        } catch ServerError.network {
            phase = .failed("Le PC ne répond pas : il est peut-être déjà éteint")
        } catch {
            phase = .failed(error.localizedDescription)
        }
        await status.check(address: serverAddress)
    }

    private func reach(_ launcher: URL) async -> Reach {
        let request = URLRequest(url: launcher.appending(path: "etat"), timeoutInterval: 5)
        guard let (data, response) = try? await session.data(for: request) else { return .unreachable }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 200, let state = try? JSONDecoder().decode(LauncherState.self, from: data) {
            return .launcher(state)
        }
        return code == 502 ? .pcWithoutLauncher : .unreachable
    }

    /// Nil si tout va bien, sinon ce qu'il faut afficher.
    private func wake(_ account: UpSnapAccount) async -> String? {
        do {
            try await UpSnap.wake(account, session: session)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private enum Awaited {
        case launcher(LauncherState)
        /// Le serveur répond déjà, lancé à la main pendant l'attente : plus rien à faire.
        case serverOnline
    }

    /// Attend que le lanceur réponde, ou le serveur lui-même. Le paquet magique est de
    /// l'UDP : il est renvoyé une fois par minute tant que le PC dort.
    private func waitForLauncher(_ launcher: URL, wakeAgain account: UpSnapAccount?, serverAddress: String,
                                 status: ServerStatus) async -> Awaited? {
        let clock = ContinuousClock()
        let start = clock.now
        var lastWake = start
        while clock.now - start < pcTimeout {
            guard (try? await Task.sleep(for: pollInterval)) != nil else { return nil }
            switch await reach(launcher) {
            case .launcher(let state):
                return .launcher(state)
            case .pcWithoutLauncher:
                await status.check(address: serverAddress)
                if status.isOnline { return .serverOnline }
            case .unreachable:
                if let account, clock.now - lastWake >= .seconds(60) {
                    lastWake = clock.now
                    _ = await wake(account)
                }
            }
        }
        return nil
    }
}
