import AVFoundation
import Foundation

/// Adelantos de 30 segundos de la pestaña Descubrir.
/// Pausa tu música mientras suena el adelanto y se detiene solo si vuelves a tu música.
@MainActor
final class PreviewPlayer: ObservableObject {
    static let shared = PreviewPlayer()

    @Published private(set) var playingId: String?
    @Published private(set) var loadingId: String?
    @Published private(set) var progress: Double = 0

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?

    private init() {}

    func isPlaying(_ track: DiscoverTrack) -> Bool { playingId == track.id }
    func isLoading(_ track: DiscoverTrack) -> Bool { loadingId == track.id }

    func toggle(_ track: DiscoverTrack) {
        if playingId == track.id || loadingId == track.id {
            stop()
        } else {
            Task { await play(track) }
        }
    }

    func play(_ track: DiscoverTrack, retrying: Bool = false) async {
        stop()
        guard NetworkMonitor.shared.canStream else {
            AppState.shared.showToast("\(NetworkMonitor.shared.shortStatus): los adelantos necesitan internet. Puedes permitir los datos móviles en Configuración.", isError: true)
            return
        }
        loadingId = track.id
        guard let url = await DiscoverService.shared.previewURL(for: track, forceFresh: retrying) else {
            if loadingId == track.id { loadingId = nil }
            AppState.shared.showToast("Esta canción no tiene adelanto disponible", isError: true)
            return
        }
        guard loadingId == track.id else { return }
        AudioPlayer.shared.pause()
        try? AVAudioSession.sharedInstance().setActive(true)

        let item = AVPlayerItem(url: url)
        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.volume = 1
        player = newPlayer
        timeObserver = newPlayer.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self, let item = self.player?.currentItem else { return }
                let total = item.duration.seconds
                let current = time.seconds
                if total.isFinite, total > 0 {
                    self.progress = min(1, max(0, current / total))
                } else {
                    self.progress = min(1, max(0, current / 30))
                }
                if current > 0.05, self.loadingId != nil {
                    self.loadingId = nil
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
        // Si el enlace ya no sirve, se intenta una vez con uno nuevo; si tampoco, se avisa (antes se quedaba cargando).
        statusObservation = item.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in
                guard let self, self.playingId == track.id || self.loadingId == track.id else { return }
                if retrying {
                    self.stop()
                    AppState.shared.showToast("No se pudo reproducir el adelanto", isError: true)
                } else {
                    await self.play(track, retrying: true)
                }
            }
        }
        playingId = track.id
        progress = 0
        newPlayer.play()
    }

    func stop() {
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        statusObservation?.invalidate()
        statusObservation = nil
        player?.pause()
        player = nil
        playingId = nil
        loadingId = nil
        progress = 0
    }
}
