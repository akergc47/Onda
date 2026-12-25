import AVFoundation
import MediaPlayer

/// Reproducción en línea: audio por internet (AVPlayer) o el reproductor de Apple Music.
@MainActor
final class RemoteBackend {
    enum Kind { case none, stream, apple }
    private(set) var kind: Kind = .none
    private var player: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var apple: MPMusicPlayerController { .applicationQueuePlayer }
    var onEnd: (() -> Void)?

    func stream(_ url: URL) {
        stop()
        let item = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: item)
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.onEnd?() }
        }
        kind = .stream
    }

    /// Devuelve false si Apple Music no deja reproducirla (sin suscripción o sin permiso).
    func appleQueue(storeIds: [String]) async -> Bool {
        stop()
        guard await authorized() else { return false }
        apple.repeatMode = .none
        apple.shuffleMode = .off
        apple.setQueue(with: storeIds)
        return await prepare()
    }

    func appleItem(persistentId: UInt64) async -> Bool {
        stop()
        guard await authorized() else { return false }
        let query = MPMediaQuery.songs()
        query.addFilterPredicate(MPMediaPropertyPredicate(value: NSNumber(value: persistentId), forProperty: MPMediaItemPropertyPersistentID))
        guard let items = query.items, !items.isEmpty else { return false }
        apple.repeatMode = .none
        apple.setQueue(with: MPMediaItemCollection(items: items))
        return await prepare()
    }

    private func authorized() async -> Bool {
        if MPMediaLibrary.authorizationStatus() == .authorized { return true }
        return await withCheckedContinuation { continuation in
            MPMediaLibrary.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    private func prepare() async -> Bool {
        let ready: Bool = await withCheckedContinuation { continuation in
            apple.prepareToPlay { error in continuation.resume(returning: error == nil) }
        }
        if ready { kind = .apple }
        return ready
    }

    func play() {
        switch kind {
        case .stream: player?.play()
        case .apple: apple.play()
        case .none: break
        }
    }

    func pause() {
        switch kind {
        case .stream: player?.pause()
        case .apple: apple.pause()
        case .none: break
        }
    }

    func seek(_ seconds: Double) {
        switch kind {
        case .stream: player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        case .apple: apple.currentPlaybackTime = seconds
        case .none: break
        }
    }

    func stop() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player?.pause()
        player = nil
        if kind == .apple { apple.stop() }
        kind = .none
    }

    var time: Double {
        let value = kind == .apple ? apple.currentPlaybackTime : (player?.currentTime().seconds ?? 0)
        return value.isFinite ? max(0, value) : 0
    }

    var streamDuration: Double? {
        guard kind == .stream, let value = player?.currentItem?.duration.seconds, value.isFinite, value > 0 else { return nil }
        return value
    }

    var streamError: String? { player?.currentItem?.error?.localizedDescription }
    var appleStoreId: String? { apple.nowPlayingItem?.playbackStoreID }
    var appleStopped: Bool { apple.playbackState == .stopped || apple.playbackState == .paused }
}
