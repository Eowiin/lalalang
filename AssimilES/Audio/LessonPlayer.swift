import AVFoundation
import Observation

/// Les voix embarquées d'une unité : un mot, une phrase, ou un dialogue entier, réplique
/// après réplique. Elles sont déjà au débit de l'unité : pas de vitesse à régler.
@Observable
@MainActor
final class LessonPlayer: NSObject, AVAudioPlayerDelegate {
    /// La place de ce qu'on entend dans la suite demandée.
    private(set) var index: Int?
    /// Ce qui joue : l'identifiant donné à `play`.
    private(set) var playing: String?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var queue: [URL?] = []
    @ObservationIgnored private var pause: Task<Void, Never>?
    @ObservationIgnored private var onFinish: (() -> Void)?

    /// Le silence entre deux répliques.
    private static let gap: Duration = .milliseconds(450)

    /// `onFinish` : à la fin de la suite, pas si on l'arrête.
    func play(_ urls: [URL?], id: String, onFinish: (() -> Void)? = nil) {
        stop()
        guard urls.contains(where: { $0 != nil }) else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        queue = urls
        playing = id
        self.onFinish = onFinish
        start(0)
    }

    func toggle(_ urls: [URL?], id: String) {
        if playing == id { stop() } else { play(urls, id: id) }
    }

    func stop() {
        pause?.cancel()
        player?.stop()
        player = nil
        index = nil
        playing = nil
        onFinish = nil
    }

    private func start(_ position: Int) {
        guard position < queue.count else {
            let done = onFinish
            stop()
            done?()
            return
        }
        guard let url = queue[position], let next = try? AVAudioPlayer(contentsOf: url) else { return start(position + 1) }
        next.delegate = self
        player = next
        index = position
        next.play()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        MainActor.assumeIsolated {
            guard player === self.player, let index else { return }
            if index + 1 >= queue.count { return start(index + 1) }
            pause = Task { [weak self] in
                try? await Task.sleep(for: Self.gap)
                guard !Task.isCancelled else { return }
                self?.start(index + 1)
            }
        }
    }
}
