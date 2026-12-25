import AVFoundation

/// Audio por internet (música libre).
@MainActor
final class RemoteBackend {
    private(set) var isActive = false
    private var player: AVPlayer?
    private var endObserver: NSObjectProtocol?
    var onEnd: (() -> Void)?

    func stream(_ url: URL) {
        stop()
        let item = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: item)
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.onEnd?() }
        }
        isActive = true
    }

    func play() { player?.play() }
    func pause() { player?.pause() }
    func seek(_ seconds: Double) { player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600)) }

    func stop() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player?.pause()
        player = nil
        isActive = false
    }

    var time: Double {
        let value = player?.currentTime().seconds ?? 0
        return value.isFinite ? max(0, value) : 0
    }

    var duration: Double? {
        guard let value = player?.currentItem?.duration.seconds, value.isFinite, value > 0 else { return nil }
        return value
    }

    var error: String? { player?.currentItem?.error?.localizedDescription }
}
