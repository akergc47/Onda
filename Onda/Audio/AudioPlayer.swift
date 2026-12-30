import Foundation
import AVFoundation
import MediaPlayer
import UIKit
import SwiftUI

enum RepeatMode: Int {
    case off, all, one
}

/// Tiempo de la canción, separado del reproductor: solo lo observan la barra de progreso y la letra.
/// Así el resto de la app (Inicio, listas, filas) no se vuelve a dibujar varias veces por segundo.
final class PlaybackClock: ObservableObject {
    static let shared = PlaybackClock()
    @Published var time: Double = 0

    func update(_ value: Double) {
        if value == 0 || abs(value - time) >= 0.05 { time = value }
    }
}

/// Reproductor basado en AVAudioEngine con ecualizador de 10 bandas,
/// reproducción en segundo plano y controles en la pantalla bloqueada.
@MainActor
final class AudioPlayer: ObservableObject {
    static let shared = AudioPlayer()

    // Cola
    @Published private(set) var queue: [Song] = [] {
        didSet { UserDefaults.standard.set(queue.map(\.id), forKey: "player.queue") }
    }
    @Published private(set) var index = 0 {
        didSet { UserDefaults.standard.set(index, forKey: "player.index") }
    }
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false {
        didSet { LibraryStore.shared.playbackLoading = isLoading }
    }
    private(set) var currentTime: Double = 0 {
        didSet { PlaybackClock.shared.update(currentTime) }
    }
    @Published private(set) var duration: Double = 0
    @Published private(set) var shuffle = false
    @Published private(set) var repeatMode: RepeatMode = .off

    /// «∞»: cuando se acaba la cola, sigue con canciones parecidas de tu biblioteca.
    @Published private(set) var autoplaySimilar = UserDefaults.standard.bool(forKey: "player.autoplay")
    /// Transición suave: baja el volumen al terminar una canción y lo sube al empezar la siguiente.
    @Published private(set) var smoothTransition = UserDefaults.standard.bool(forKey: "player.transition")
    private var autoAdded = Set<String>()

    // Temporizador para dormir
    @Published private(set) var sleepTimerEnd: Date?
    @Published private(set) var sleepAtTrackEnd = false

    // Ecualizador
    @Published var eqEnabled = false {
        didSet { applyEQ(); persistEQ() }
    }
    @Published var eqGains: [Float] = EQSettings.flat {
        didSet { applyEQ(); persistEQ() }
    }
    @Published var preamp: Float = 0 {
        didSet { applyEQ(); persistEQ() }
    }
    @Published private(set) var eqPresetId: String? = "flat"
    @Published private(set) var customPresets: [EQPreset] = []

    var current: Song? { queue.indices.contains(index) ? queue[index] : nil }

    var upNext: [Song] {
        guard queue.indices.contains(index), index + 1 < queue.count else { return [] }
        return Array(queue[(index + 1)...])
    }

    var allPresets: [EQPreset] { EQPreset.builtIn + customPresets }

    var hasSleepTimer: Bool { sleepTimerEnd != nil || sleepAtTrackEnd }

    // Motor de audio
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let eq = AVAudioUnitEQ(numberOfBands: EQSettings.frequencies.count)
    private var file: AVAudioFile?
    private var connectedFormat: AVAudioFormat?
    private var seekFrame: AVAudioFramePosition = 0
    private var scheduleToken = 0
    private var loadToken = 0
    private var loadTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var sleepTask: Task<Void, Never>?
    private var originalQueue: [Song] = []
    private var wasPlayingBeforeInterruption = false
    private var observers: [NSObjectProtocol] = []
    private var artworkSongId: String?
    private var artworkImage: UIImage?
    private var isRestoringEQ = false

    private init() {
        engine.attach(node)
        engine.attach(eq)
        engine.connect(node, to: eq, format: nil)
        engine.connect(eq, to: engine.mainMixerNode, format: nil)
        configureBands()
        loadEQSettings()
        repeatMode = RepeatMode(rawValue: UserDefaults.standard.integer(forKey: "player.repeat")) ?? .off
        applyEQ()
        configureSession()
        observeSystemEvents()
        configureRemoteCommands()
        engine.prepare()
        restoreQueue()
    }

    // MARK: - Sesión de audio

    private func configureSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
        } catch {
            print("No se pudo configurar la sesión de audio: \(error)")
        }
    }

    private func activateSession() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private func observeSystemEvents() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { @Sendable note in
            let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor in
                AudioPlayer.shared.handleInterruption(typeRaw: typeRaw, optionsRaw: optionsRaw)
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { @Sendable note in
            let reasonRaw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor in
                AudioPlayer.shared.handleRouteChange(reasonRaw: reasonRaw)
            }
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { @Sendable _ in
            Task { @MainActor in
                AudioPlayer.shared.handleEngineConfigurationChange()
            }
        })
    }

    private func handleInterruption(typeRaw: UInt?, optionsRaw: UInt?) {
        guard let typeRaw, let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
        switch type {
        case .began:
            wasPlayingBeforeInterruption = isPlaying
            if isPlaying { pause() }
        case .ended:
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw ?? 0)
            if options.contains(.shouldResume) && wasPlayingBeforeInterruption { play() }
            wasPlayingBeforeInterruption = false
        @unknown default:
            break
        }
    }

    private func handleRouteChange(reasonRaw: UInt?) {
        guard let reasonRaw, let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw) else { return }
        // Se desconectaron los audífonos o la bocina Bluetooth: pausa, como Apple Music.
        if reason == .oldDeviceUnavailable && isPlaying { pause() }
        // Se conectaron audífonos o un dispositivo Bluetooth: volumen cómodo (30 % por defecto).
        HeadphoneVolume.shared.routeChanged(newDevice: reason == .newDeviceAvailable)
    }

    private func handleEngineConfigurationChange() {
        // El sistema detuvo el motor (por ejemplo, al conectar una bocina Bluetooth).
        guard file != nil, isPlaying else { return }
        let position = currentTime
        do {
            try engine.start()
        } catch {
            isPlaying = false
            stopTicker()
            updateNowPlaying()
            return
        }
        scheduleFrom(seconds: position)
        node.play()
    }

    // MARK: - Controles de la pantalla bloqueada / audífonos

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        _ = center.playCommand.addTarget { @Sendable _ in
            Task { @MainActor in AudioPlayer.shared.play() }
            return .success
        }
        _ = center.pauseCommand.addTarget { @Sendable _ in
            Task { @MainActor in AudioPlayer.shared.pause() }
            return .success
        }
        _ = center.togglePlayPauseCommand.addTarget { @Sendable _ in
            Task { @MainActor in AudioPlayer.shared.togglePlay() }
            return .success
        }
        _ = center.nextTrackCommand.addTarget { @Sendable _ in
            Task { @MainActor in AudioPlayer.shared.next() }
            return .success
        }
        _ = center.previousTrackCommand.addTarget { @Sendable _ in
            Task { @MainActor in AudioPlayer.shared.previous() }
            return .success
        }
        _ = center.changePlaybackPositionCommand.addTarget { @Sendable event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = positionEvent.positionTime
            Task { @MainActor in AudioPlayer.shared.seek(to: position) }
            return .success
        }
    }

    // MARK: - Reproducir

    /// Reproduce una lista empezando por la posición indicada.
    func play(songs input: [Song], startAt start: Int = 0, shuffled: Bool = false) {
        guard !input.isEmpty else { return }
        PreviewPlayer.shared.stop()
        // Nunca repite la misma canción aunque esté en varios chats.
        var startId = input.indices.contains(start) ? input[start].id : input[0].id
        var source = input
        // Sin Wi‑Fi (y sin datos móviles permitidos) solo suenan las descargadas.
        if !NetworkMonitor.shared.canStream {
            let offline = source.filter { LibraryStore.shared.localURL(for: $0.id) != nil }
            let startIsOffline = offline.contains { $0.id == startId }
            // Tocaste una canción que no está descargada, o no hay ninguna descargada.
            if offline.isEmpty || (!startIsOffline && start > 0 && !shuffled) {
                AppState.shared.showToast(NetworkMonitor.shared.blockedMessage, isError: true)
                return
            }
            if !startIsOffline {
                startId = offline[0].id
                AppState.shared.showToast("\(NetworkMonitor.shared.shortStatus): se reproducen solo tus descargas")
            }
            source = offline
        }
        var list = source
        if UserDefaults.standard.bool(forKey: Pref.hideDuplicates) {
            var withStartFirst = source
            if let pos = withStartFirst.firstIndex(where: { $0.id == startId }) {
                let chosen = withStartFirst.remove(at: pos)
                withStartFirst.insert(chosen, at: 0)
            }
            let unique = Set(LibraryStore.shared.removingDuplicates(withStartFirst).map(\.id))
            list = source.filter { unique.contains($0.id) }
        }
        guard !list.isEmpty else { return }
        originalQueue = list
        let safeStart = list.firstIndex(where: { $0.id == startId }) ?? 0
        if shuffled {
            queue = list.shuffled()
            index = 0
            shuffle = true
        } else if shuffle {
            var rest = list
            let first = rest.remove(at: safeStart)
            queue = [first] + rest.shuffled()
            index = 0
        } else {
            queue = list
            index = safeStart
        }
        loadCurrent(autoplay: true)
    }

    func playSong(_ song: Song, in list: [Song]) {
        let position = list.firstIndex(where: { $0.id == song.id }) ?? 0
        play(songs: list.isEmpty ? [song] : list, startAt: position)
    }

    func togglePlay() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func play() {
        guard current != nil else { return }
        PreviewPlayer.shared.stop()
        guard file != nil else {
            if !isLoading { loadCurrent(autoplay: true) }
            return
        }
        guard !isPlaying else { return }
        activateSession()
        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                AppState.shared.showToast("No se pudo iniciar el audio: \(error.localizedDescription)", isError: true)
                return
            }
        }
        scheduleFrom(seconds: currentTime)
        node.play()
        isPlaying = true
        startTicker()
        updateNowPlaying()
    }

    func pause() {
        guard isPlaying else { return }
        if let frame = liveFrame, sampleRate > 0 {
            currentTime = min(duration, max(0, Double(frame) / sampleRate))
        }
        node.pause()
        engine.pause()
        isPlaying = false
        stopTicker()
        updateNowPlaying()
    }

    func seek(to seconds: Double) {
        guard file != nil else { return }
        let target = max(0, min(seconds, max(0, duration - 0.3)))
        currentTime = target
        if isPlaying {
            scheduleFrom(seconds: target)
            node.play()
        }
        updateNowPlaying()
    }

    func next() {
        guard !queue.isEmpty else { return }
        if index + 1 < queue.count {
            index += 1
            loadCurrent(autoplay: true)
        } else {
            index = 0
            loadCurrent(autoplay: repeatMode == .all)
        }
    }

    func previous() {
        guard !queue.isEmpty else { return }
        if currentTime > 3 || index == 0 {
            seek(to: 0)
            if !isPlaying { play() }
            return
        }
        index -= 1
        loadCurrent(autoplay: true)
    }

    func toggleShuffle() {
        guard let now = current else {
            shuffle.toggle()
            return
        }
        if shuffle {
            let base = originalQueue.isEmpty ? queue : originalQueue
            queue = base
            index = base.firstIndex(where: { $0.id == now.id }) ?? 0
            shuffle = false
        } else {
            originalQueue = queue
            var rest = queue
            rest.remove(at: index)
            queue = [now] + rest.shuffled()
            index = 0
            shuffle = true
        }
    }

    func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
        UserDefaults.standard.set(repeatMode.rawValue, forKey: "player.repeat")
    }

    // MARK: - Cola

    func playNext(_ song: Song) {
        if queue.isEmpty {
            play(songs: [song])
            return
        }
        queue.insert(song, at: min(index + 1, queue.count))
        originalQueue.append(song)
        AppState.shared.showToast("Se reproducirá a continuación")
    }

    func addToQueue(_ song: Song) {
        if queue.isEmpty {
            play(songs: [song])
            return
        }
        queue.append(song)
        originalQueue.append(song)
        AppState.shared.showToast("Agregada a la cola")
    }

    func jumpToUpNext(_ offset: Int) {
        let target = index + 1 + offset
        guard queue.indices.contains(target) else { return }
        index = target
        loadCurrent(autoplay: true)
    }

    func removeFromUpNext(at offsets: IndexSet) {
        let absolute = IndexSet(offsets.map { $0 + index + 1 }.filter { queue.indices.contains($0) })
        queue.remove(atOffsets: absolute)
    }

    func moveUpNext(from source: IndexSet, to destination: Int) {
        guard queue.indices.contains(index) else { return }
        var upcoming = upNext
        upcoming.move(fromOffsets: source, toOffset: destination)
        queue = Array(queue[...index]) + upcoming
    }

    // MARK: - Autoplay, estación y transiciones

    func toggleAutoplaySimilar() {
        autoplaySimilar.toggle()
        UserDefaults.standard.set(autoplaySimilar, forKey: "player.autoplay")
        if autoplaySimilar {
            fillAutoplay()
        } else if queue.indices.contains(index) {
            queue = Array(queue[...index]) + upNext.filter { !autoAdded.contains($0.id) }
            autoAdded = []
        }
    }

    private func fillAutoplay() {
        guard autoplaySimilar, repeatMode == .off, let now = current, upNext.count < 3 else { return }
        let more = similar(to: now, excluding: Set(queue.map(\.id)), limit: 20)
        queue.append(contentsOf: more)
        autoAdded.formUnion(more.map(\.id))
    }

    /// Canciones parecidas que sí se pueden reproducir: del mismo artista, luego del mismo género y luego al azar.
    private func similar(to song: Song, excluding: Set<String>, limit: Int) -> [Song] {
        let online = TelegramService.shared.isReady && NetworkMonitor.shared.canStream
        let pool = LibraryStore.shared.library.filter {
            !excluding.contains($0.id) && ($0.isDownloaded || (online && $0.chatId != 0))
        }.shuffled()
        let artist = matchKey(song.artistList.first ?? song.artist)
        let genre = matchKey(song.genre ?? "")
        func score(_ other: Song) -> Int {
            if matchKey(other.artistList.first ?? other.artist) == artist { return 0 }
            if !genre.isEmpty, matchKey(other.genre ?? "") == genre { return 1 }
            return 2
        }
        let ranked = pool.enumerated().map { (score($0.element), $0.offset, $0.element) }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }
        return ranked.prefix(limit).map { $0.2 }
    }

    /// «Crear estación»: la canción actual seguida de parecidas.
    func startStation(from song: Song) {
        let list = similar(to: song, excluding: [song.id], limit: 40)
        guard !list.isEmpty else {
            AppState.shared.showToast("No hay canciones parecidas en tu biblioteca")
            return
        }
        if current?.id == song.id {
            queue = [song] + list
            index = 0
            originalQueue = queue
        } else {
            shuffle = false
            play(songs: [song] + list)
        }
        AppState.shared.showToast("Estación creada a partir de «\(song.title)»")
    }

    func toggleSmoothTransition() {
        smoothTransition.toggle()
        UserDefaults.standard.set(smoothTransition, forKey: "player.transition")
        if !smoothTransition { engine.mainMixerNode.outputVolume = 1 }
    }

    private func applyTransition(at time: Double) {
        guard smoothTransition, duration > 12 else {
            engine.mainMixerNode.outputVolume = 1
            return
        }
        let fadeIn = min(1, 0.15 + time / 2)
        let fadeOut = min(1, max(0, (duration - time) / 4))
        engine.mainMixerNode.outputVolume = Float(min(fadeIn, fadeOut))
    }

    // MARK: - Widget

    func jump(toSongId id: String) {
        guard let target = queue.indices.first(where: { $0 > index && queue[$0].id == id })
                ?? queue.firstIndex(where: { $0.id == id }) else { return }
        index = target
        loadCurrent(autoplay: true)
    }

    /// Tiene audio: en el iPhone o en tus chats.
    func isPlayable(_ song: Song) -> Bool { song.isDownloaded || song.chatId != 0 }

    func needsTelegram(for command: WidgetCommand) -> Bool {
        let song: Song?
        switch command {
        case .toggle: song = current
        case .previous: song = queue.indices.contains(index - 1) ? queue[index - 1] : current
        case .next: song = upNext.first ?? queue.first
        case .play(let id): song = queue.first { $0.id == id }
        }
        guard let song else { return false }
        return LibraryStore.shared.localURL(for: song.id) == nil
    }

    func waitUntilLoaded() async {
        await loadTask?.value
    }

    /// La cola se conserva al cerrar la app, para que el widget siga funcionando.
    private func restoreQueue() {
        let defaults = UserDefaults.standard
        let saved = defaults.integer(forKey: "player.index")
        let ids = defaults.stringArray(forKey: "player.queue") ?? []
        let currentId = ids.indices.contains(saved) ? ids[saved] : nil
        let songs = ids.compactMap { LibraryStore.shared.song($0) }
        guard !songs.isEmpty else { return }
        queue = songs
        originalQueue = songs
        index = songs.firstIndex { $0.id == currentId } ?? 0
        duration = current?.duration ?? 0
    }

    // MARK: - Temporizador

    /// minutes: nil = desactivar, 0 = al terminar la canción.
    func setSleepTimer(minutes: Int?) {
        sleepTask?.cancel()
        sleepTimerEnd = nil
        sleepAtTrackEnd = false
        guard let minutes else { return }
        if minutes == 0 {
            sleepAtTrackEnd = true
            AppState.shared.showToast("Se detendrá al terminar la canción")
            return
        }
        sleepTimerEnd = Date().addingTimeInterval(Double(minutes) * 60)
        AppState.shared.showToast("Se detendrá en \(minutes) min")
        sleepTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            self.pause()
            self.sleepTimerEnd = nil
        }
    }

    // MARK: - Carga del archivo

    private func loadCurrent(autoplay: Bool) {
        guard let song = current else { return }
        // Sin Wi‑Fi (y sin datos móviles permitidos): se salta a la siguiente canción descargada.
        if !NetworkMonitor.shared.canStream, LibraryStore.shared.localURL(for: song.id) == nil {
            if let skip = queue.indices.first(where: { $0 > index && LibraryStore.shared.localURL(for: queue[$0].id) != nil }) {
                index = skip
                loadCurrent(autoplay: autoplay)
                return
            }
            loadTask?.cancel()
            loadToken += 1
            scheduleToken += 1
            node.stop()
            file = nil
            isPlaying = false
            isLoading = false
            stopTicker()
            currentTime = 0
            duration = song.duration
            updateNowPlaying()
            if autoplay { AppState.shared.showToast(NetworkMonitor.shared.blockedMessage, isError: true) }
            return
        }
        loadTask?.cancel()
        loadToken += 1
        let token = loadToken
        scheduleToken += 1
        node.stop()
        file = nil
        isPlaying = false
        stopTicker()
        isLoading = true
        fillAutoplay()
        engine.mainMixerNode.outputVolume = smoothTransition ? 0.15 : 1
        currentTime = 0
        duration = song.duration
        updateNowPlaying()
        loadArtwork(for: song)

        loadTask = Task {
            do {
                let url = try await self.resolveURL(for: song)
                guard token == self.loadToken else { return }
                try self.open(url)
                self.isLoading = false
                LibraryStore.shared.markPlayed(song.id)
                if autoplay {
                    self.play()
                } else {
                    self.updateNowPlaying()
                }
            } catch {
                guard token == self.loadToken else { return }
                self.isLoading = false
                self.isPlaying = false
                self.updateNowPlaying()
                AppState.shared.showToast("No se pudo reproducir «\(song.title)». \(error.localizedDescription)", isError: true)
            }
        }
    }

    private func resolveURL(for song: Song) async throws -> URL {
        if let local = LibraryStore.shared.localURL(for: song.id) { return local }
        let url = try await TelegramService.shared.fetchAudioFile(for: song)
        if UserDefaults.standard.bool(forKey: "settings.saveOnPlay") {
            try? LibraryStore.shared.saveOffline(songId: song.id, from: url)
        }
        return url
    }

    private func open(_ url: URL) throws {
        let audioFile: AVAudioFile
        do {
            audioFile = try AVAudioFile(forReading: url)
        } catch {
            throw NSError(domain: "Onda", code: 1, userInfo: [NSLocalizedDescriptionKey: "El formato del archivo no es compatible con iPhone."])
        }
        let format = audioFile.processingFormat
        if connectedFormat == nil || connectedFormat != format {
            engine.stop()
            engine.disconnectNodeOutput(node)
            engine.disconnectNodeOutput(eq)
            engine.connect(node, to: eq, format: format)
            engine.connect(eq, to: engine.mainMixerNode, format: format)
            connectedFormat = format
            engine.prepare()
        }
        file = audioFile
        if format.sampleRate > 0 {
            duration = Double(audioFile.length) / format.sampleRate
        }
    }

    private var sampleRate: Double { file?.processingFormat.sampleRate ?? 0 }

    private var liveFrame: AVAudioFramePosition? {
        guard engine.isRunning,
              let nodeTime = node.lastRenderTime,
              let playerTime = node.playerTime(forNodeTime: nodeTime) else { return nil }
        return seekFrame + playerTime.sampleTime
    }

    private func scheduleFrom(seconds: Double) {
        guard let file else { return }
        scheduleToken += 1
        let token = scheduleToken
        node.stop()
        let total = file.length
        let rate = file.processingFormat.sampleRate
        let start = min(max(0, AVAudioFramePosition(seconds * rate)), total)
        seekFrame = start
        let remaining = total - start
        guard remaining > 0 else { return }
        let frames = AVAudioFrameCount(min(remaining, AVAudioFramePosition(UInt32.max)))
        node.scheduleSegment(file, startingFrame: start, frameCount: frames, at: nil, completionCallbackType: .dataPlayedBack) { @Sendable _ in
            Task { @MainActor in
                AudioPlayer.shared.segmentFinished(token: token)
            }
        }
    }

    private func segmentFinished(token: Int) {
        guard token == scheduleToken, isPlaying else { return }
        trackEnded()
    }

    private func trackEnded() {
        if sleepAtTrackEnd {
            sleepAtTrackEnd = false
            stopAtEnd()
            return
        }
        if repeatMode == .one {
            currentTime = 0
            scheduleFrom(seconds: 0)
            node.play()
            updateNowPlaying()
            return
        }
        if index + 1 < queue.count {
            index += 1
            loadCurrent(autoplay: true)
        } else if repeatMode == .all && !queue.isEmpty {
            index = 0
            loadCurrent(autoplay: true)
        } else {
            stopAtEnd()
        }
    }

    private func stopAtEnd() {
        scheduleToken += 1
        node.stop()
        engine.pause()
        isPlaying = false
        stopTicker()
        currentTime = 0
        updateNowPlaying()
    }

    // MARK: - Tiempo

    private func startTicker() {
        tickTask?.cancel()
        tickTask = Task {
            while !Task.isCancelled {
                self.tick()
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
    }

    private func stopTicker() {
        tickTask?.cancel()
        tickTask = nil
    }

    private func tick() {
        guard isPlaying, let frame = liveFrame, sampleRate > 0 else { return }
        let time = Double(frame) / sampleRate
        if time.isFinite {
            currentTime = min(max(0, time), duration)
            applyTransition(at: currentTime)
        }
    }

    // MARK: - Ecualizador

    private func configureBands() {
        let last = EQSettings.frequencies.count - 1
        for (i, band) in eq.bands.enumerated() {
            band.frequency = EQSettings.frequencies[i]
            band.filterType = i == 0 ? .lowShelf : (i == last ? .highShelf : .parametric)
            band.bandwidth = 1.0
            band.gain = 0
            band.bypass = false
        }
    }

    private func applyEQ() {
        for (i, band) in eq.bands.enumerated() where i < eqGains.count {
            band.gain = eqGains[i]
        }
        // Reserva de volumen automática para evitar que el sonido se sature al subir bandas.
        let maxBoost = max(0, eqGains.max() ?? 0)
        eq.globalGain = preamp - maxBoost * 0.6
        eq.bypass = !eqEnabled
    }

    func applyPreset(_ preset: EQPreset) {
        eqGains = preset.gains
        eqPresetId = preset.id
        if !eqEnabled { eqEnabled = true }
        persistEQ()
    }

    func setGain(_ gain: Float, band: Int) {
        guard eqGains.indices.contains(band) else { return }
        eqGains[band] = gain
        eqPresetId = nil
        persistEQ()
    }

    func resetEQ() {
        eqGains = EQSettings.flat
        preamp = 0
        eqPresetId = "flat"
        persistEQ()
    }

    func saveCustomPreset(named name: String) {
        let clean = name.trimmed
        guard !clean.isEmpty else { return }
        let preset = EQPreset(id: UUID().uuidString, name: clean, gains: eqGains, isCustom: true)
        customPresets.append(preset)
        eqPresetId = preset.id
        persistEQ()
        AppState.shared.showToast("Preset «\(clean)» guardado")
    }

    func deleteCustomPreset(_ id: String) {
        customPresets.removeAll { $0.id == id }
        if eqPresetId == id { eqPresetId = nil }
        persistEQ()
    }

    private func loadEQSettings() {
        // Primero se leen todos los valores y luego se asignan, para no sobrescribirlos al guardar.
        let defaults = UserDefaults.standard
        let savedEnabled = defaults.bool(forKey: "eq.enabled")
        var savedGains = EQSettings.flat
        if let gains = defaults.array(forKey: "eq.gains") as? [Double], gains.count == EQSettings.frequencies.count {
            savedGains = gains.map { Float($0) }
        }
        let savedPreamp = Float(defaults.double(forKey: "eq.preamp"))
        var savedPreset: String? = "flat"
        if let stored = defaults.string(forKey: "eq.preset") {
            savedPreset = stored.isEmpty ? nil : stored
        }
        var savedCustom: [EQPreset] = []
        if let data = defaults.data(forKey: "eq.custom"),
           let presets = try? JSONDecoder().decode([EQPreset].self, from: data) {
            savedCustom = presets
        }

        isRestoringEQ = true
        customPresets = savedCustom
        eqGains = savedGains
        preamp = savedPreamp
        eqEnabled = savedEnabled
        eqPresetId = savedPreset
        isRestoringEQ = false
    }

    // MARK: - Ecualizador compartido entre tus dispositivos

    private static func r2(_ value: Float) -> Double { (Double(value) * 100).rounded() / 100 }

    /// Lo que se manda a tus otros dispositivos (mismo formato que Windows/Android).
    var eqSyncValue: [String: Any] {
        [
            "on": eqEnabled,
            "g": eqGains.map { Self.r2($0) },
            "pre": Self.r2(preamp),
            "p": eqPresetId ?? "",
            "c": customPresets.map { ["id": $0.id, "name": $0.name, "g": $0.gains.map { Self.r2($0) }] as [String: Any] },
        ]
    }

    func applySyncedEQ(_ value: [String: Any]) {
        func numbers(_ raw: Any?) -> [Float] {
            (raw as? [Any] ?? []).compactMap { item -> Float? in
                if let number = item as? NSNumber { return number.floatValue }
                return nil
            }
        }
        isRestoringEQ = true
        let gains = numbers(value["g"])
        if gains.count == EQSettings.frequencies.count { eqGains = gains }
        if let on = value["on"] as? Bool { eqEnabled = on }
        if let pre = value["pre"] as? NSNumber { preamp = pre.floatValue }
        if let preset = value["p"] as? String { eqPresetId = preset.isEmpty ? nil : preset }
        if let custom = value["c"] as? [Any] {
            customPresets = custom.compactMap { item -> EQPreset? in
                guard let dict = item as? [String: Any], let id = dict["id"] as? String, !id.isEmpty else { return nil }
                let presetGains = numbers(dict["g"])
                guard presetGains.count == EQSettings.frequencies.count else { return nil }
                return EQPreset(id: id, name: dict["name"] as? String ?? "Preset", gains: presetGains, isCustom: true)
            }
        }
        isRestoringEQ = false
        applyEQ()
        persistEQ()
    }

    private func persistEQ() {
        guard !isRestoringEQ else { return }
        let defaults = UserDefaults.standard
        defaults.set(eqEnabled, forKey: "eq.enabled")
        defaults.set(eqGains.map { Double($0) }, forKey: "eq.gains")
        defaults.set(Double(preamp), forKey: "eq.preamp")
        defaults.set(eqPresetId ?? "", forKey: "eq.preset")
        if let data = try? JSONEncoder().encode(customPresets) {
            defaults.set(data, forKey: "eq.custom")
        }
    }

    // MARK: - "Reproduciendo ahora" del sistema

    private func loadArtwork(for song: Song) {
        if artworkSongId != song.id {
            artworkSongId = song.id
            artworkImage = ArtworkCache.shared.cached(song.id) ?? ArtworkCache.shared.mini(for: song)
        }
        Task {
            let result = await ArtworkCache.shared.bestImage(for: song)
            guard self.artworkSongId == song.id else { return }
            if let image = result.image {
                self.artworkImage = image
                self.updateNowPlaying()
            }
            // La portada de lo que suena va primero que cualquier otra.
            var better: UIImage?
            if result.image == nil || result.isMini {
                better = await TelegramService.shared.fetchCover(for: song, urgent: true)
            }
            if let large = await CoverService.shared.improve(song, priority: true) { better = large }
            guard self.artworkSongId == song.id, let better else { return }
            self.artworkImage = better
            self.updateNowPlaying()
        }
    }

    func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard let song = current else {
            center.nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let album = song.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if artworkSongId == song.id, let image = artworkImage {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
        }
        center.nowPlayingInfo = info
    }
}
