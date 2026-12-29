import Foundation
import UIKit

/// «Agregar a biblioteca»: manda el enlace de la canción a tu chat predeterminado de Telegram.
/// Cuando el audio llega a ese chat (tú o tu bot lo guardan ahí), Onda lo agrega al sincronizar.
@MainActor
final class LibraryAdder: ObservableObject {
    static let shared = LibraryAdder()

    enum ChatChoice {
        case ready(SourceChat)
        case needsChoice
        case unavailable
    }

    private struct Job: Codable {
        let track: DiscoverTrack
        let chatId: Int64
        let chatTitle: String
        let playlistId: UUID?
        /// Envíos de playlist: el enlace siempre es de Deezer.
        var deezer: Bool? = nil
    }

    struct PendingItem: Codable {
        let title: String
        let artist: String
        var songId: String?
    }

    struct PendingPlaylist: Codable {
        let id: UUID
        let created: Date
        var items: [PendingItem]
        var arrived: Int { items.filter { $0.songId != nil }.count }
    }

    private struct SavedState: Codable {
        var queue: [Job]
        var pending: [PendingPlaylist]
    }

    @Published private(set) var sentInRun = 0
    @Published private(set) var totalInRun = 0
    @Published private(set) var currentTitle: String?
    @Published private(set) var currentChat: String?
    @Published private var queue: [Job] = []
    private var pending: [PendingPlaylist] = []
    private var running = false

    var isSending: Bool { !queue.isEmpty }
    var remaining: Int { queue.count }

    private var fileURL: URL { Paths.support.appendingPathComponent("agregar-a-biblioteca.json") }

    private init() {
        if let data = try? Data(contentsOf: fileURL), let state = try? JSONDecoder().decode(SavedState.self, from: data) {
            queue = state.queue
            pending = state.pending
            totalInRun = queue.count
        }
    }

    private func save() {
        let state = SavedState(queue: queue, pending: pending)
        if let data = try? JSONEncoder().encode(state) { try? data.write(to: fileURL, options: .atomic) }
    }

    func pendingFor(_ playlistId: UUID) -> PendingPlaylist? { pending.first { $0.id == playlistId } }

    /// Telegram ya está listo: continúa lo que quedó pendiente.
    func resume() {
        if !queue.isEmpty { pump() }
    }

    // MARK: - Chat predeterminado

    /// El chat donde se mandan los enlaces. Avisa si falta conectar Telegram o agregar un chat.
    func resolveChat() -> ChatChoice {
        let store = LibraryStore.shared
        guard TelegramService.shared.isReady else {
            AppState.shared.showToast("Conecta Telegram en Configuración para agregar música", isError: true)
            return .unavailable
        }
        guard !store.sources.isEmpty else {
            AppState.shared.showToast("Primero agrega el chat donde guardas tu música (Configuración › Telegram)", isError: true)
            return .unavailable
        }
        if let chat = store.defaultChat { return .ready(chat) }
        return .needsChoice
    }

    static var destinationText: String {
        let store = LibraryStore.shared
        if store.sources.isEmpty { return "Primero agrega tu chat de música" }
        guard let chat = store.defaultChat else { return "Elige tu chat predeterminado" }
        return "Se envía el enlace a «\(chat.title)»"
    }

    // MARK: - Canciones sueltas

    func addTrack(_ track: DiscoverTrack, to chat: SourceChat) {
        if DiscoverService.shared.isOwned(track) {
            AppState.shared.showToast("«\(track.title)» ya está en tu biblioteca")
            return
        }
        queue.insert(Job(track: track, chatId: chat.id, chatTitle: chat.title, playlistId: nil), at: 0)
        totalInRun += 1
        save()
        AppState.shared.showToast("Agregando «\(track.title)» a tu biblioteca…")
        pump()
    }

    // MARK: - Playlists

    /// Crea la playlist en Onda, acomoda las canciones que ya tienes y manda un enlace por cada una que falta.
    func addPlaylist(name: String, details: String, artworkURL: URL?, tracks: [DiscoverTrack], to chat: SourceChat) async -> (already: Int, toSend: Int) {
        var cover: UIImage?
        if let artworkURL, let result = try? await URLSession.shared.data(from: artworkURL) {
            cover = UIImage(data: result.0)
        }
        let store = LibraryStore.shared
        let playlist = store.createPlaylist(name: name, details: details, songIds: [], cover: cover)
        var items = tracks.map { PendingItem(title: $0.title, artist: $0.artist, songId: nil) }
        var used = Set<String>()
        var already = 0
        let library = store.library
        for i in items.indices {
            if let song = library.first(where: { !used.contains($0.id) && Self.matches($0, title: items[i].title, artist: items[i].artist) }) {
                items[i].songId = song.id
                used.insert(song.id)
                already += 1
            }
        }
        let entry = PendingPlaylist(id: playlist.id, created: Date(), items: items)
        rebuild(entry)
        var toSend = 0
        for (i, item) in items.enumerated() where item.songId == nil {
            queue.append(Job(track: tracks[i], chatId: chat.id, chatTitle: chat.title, playlistId: playlist.id))
            toSend += 1
        }
        if toSend > 0 { pending.append(entry) }
        totalInRun += toSend
        save()
        pump()
        return (already, toSend)
    }

    // MARK: - Enviar una playlist de tu biblioteca

    /// Un mensaje por canción, con su enlace de Deezer.
    func send(_ songs: [Song], of playlistId: UUID?, to chat: SourceChat) {
        var queued = Set(queue.filter { $0.chatId == chat.id }.map(\.track.id))
        var added = 0
        for song in songs where queued.insert("song-\(song.id)").inserted {
            let artist = song.artist == Song.unknownArtist ? "" : song.artist
            let track = DiscoverTrack(id: "song-\(song.id)", source: .apple, title: song.title, artist: artist)
            queue.append(Job(track: track, chatId: chat.id, chatTitle: chat.title, playlistId: playlistId, deezer: true))
            added += 1
        }
        guard added > 0 else {
            return
        }
        totalInRun += added
        save()
        AppState.shared.showToast("Enviando \(songCountText(added)) a «\(chat.title)»…")
        pump()
    }

    /// Canciones de internet que agregas a tu biblioteca (un álbum, por ejemplo).
    func addTracks(_ tracks: [DiscoverTrack]) {
        guard !tracks.isEmpty else { return }
        let group: UUID? = tracks.count > 1 ? UUID() : nil
        withChat { chat in
            var queued = Set(self.queue.filter { $0.chatId == chat.id }.map(\.track.id))
            let jobs = tracks.filter { queued.insert($0.id).inserted }
                .map { Job(track: $0, chatId: chat.id, chatTitle: chat.title, playlistId: group, deezer: true) }
            guard !jobs.isEmpty else {
                AppState.shared.showToast("Esas canciones ya se están agregando")
                return
            }
            self.queue.append(contentsOf: jobs)
            self.totalInRun += jobs.count
            self.save()
            AppState.shared.showToast("Agregando \(songCountText(jobs.count)) a tu biblioteca…")
            self.pump()
        }
    }

    // MARK: - Envío automático

    private static let sentPref = "adder.sentKeys"
    private var sentKeys = Set(UserDefaults.standard.stringArray(forKey: "adder.sentKeys") ?? [])
    private var checkingLibrary = false
    /// Si detienes un envío, no se vuelve a intentar solo hasta que abras la app de nuevo.
    private var paused = false
    private var refreshTask: Task<Void, Never>?

    private static func key(_ title: String, _ artist: String) -> String {
        let name = artist == Song.unknownArtist ? "" : artist
        return "\(Song.normalizeTitle(title))|\(Song.normalizeArtist(name))"
    }

    /// Manda al chat predeterminado todo lo de tu biblioteca que todavía no está en tus chats.
    /// No repite lo ya enviado ni lo que el chat ya tiene.
    func sendNewToChat() async {
        guard !paused, !checkingLibrary, TelegramService.shared.isReady,
              let chat = LibraryStore.shared.defaultChat else { return }
        checkingLibrary = true
        defer { checkingLibrary = false }
        var seen = sentKeys.union(queue.map { Self.key($0.track.title, $0.track.artist) })
        var songs = LibraryStore.shared.songs.filter {
            $0.chatId == 0 && !$0.isDownloaded && seen.insert(Self.key($0.title, $0.artist)).inserted
        }
        guard !songs.isEmpty else { return }
        // Si no se puede leer el chat, mejor no mandar nada que mandar repetidos.
        guard let messages = try? await TelegramService.shared.messages(in: chat.id, filter: "searchMessagesFilterUrl") else { return }
        let inChat = Set(messages.compactMap { ChatLink(message: $0)?.key })
        songs.removeAll { song in
            let artist = song.artist == Song.unknownArtist ? "" : song.artist
            let track = DiscoverTrack(id: "song-\(song.id)", source: .apple, title: song.title, artist: artist)
            let line = Self.message(for: track, url: "").components(separatedBy: "\n")[0]
            guard inChat.contains(line.lowercased()) else { return false }
            sentKeys.insert(Self.key(song.title, song.artist))
            return true
        }
        UserDefaults.standard.set(Array(sentKeys), forKey: Self.sentPref)
        guard !songs.isEmpty, !paused else { return }
        send(songs, of: UUID(), to: chat)
    }

    /// 3 segundos después del último envío se actualiza la biblioteca.
    private func refreshSoon() {
        refreshTask?.cancel()
        refreshTask = Task {
            holdBackground()
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let telegram = TelegramService.shared
            while telegram.isSyncing, !Task.isCancelled { try? await Task.sleep(nanoseconds: 1_000_000_000) }
            guard !Task.isCancelled else { return }
            await telegram.syncAll()
            if !running { releaseBackground() }
        }
    }

    private func withChat(_ action: @escaping @MainActor (SourceChat) -> Void) {
        switch resolveChat() {
        case .ready(let chat):
            action(chat)
        case .needsChoice:
            let alert = UIAlertController(
                title: "¿A qué chat se mandan los enlaces?",
                message: "Será tu chat predeterminado. Puedes cambiarlo en Configuración.",
                preferredStyle: .alert
            )
            for source in LibraryStore.shared.sources {
                alert.addAction(UIAlertAction(title: source.title, style: .default) { _ in
                    MainActor.assumeIsolated {
                        LibraryStore.shared.setDefaultChat(source.id)
                        action(source)
                    }
                })
            }
            alert.addAction(UIAlertAction(title: "Cancelar", style: .cancel))
            presentOnTop(alert)
        case .unavailable:
            break
        }
    }

    /// Detiene lo que falta por enviar.
    func cancelSending() {
        paused = true
        queue = []
        sentInRun = 0
        totalInRun = 0
        currentTitle = nil
        save()
    }

    // MARK: - Envío (uno cada segundo para respetar los límites de Telegram)

    private func pump() {
        guard !running else { return }
        running = true
        refreshTask?.cancel()
        Task {
            var failed = 0
            while let job = queue.first {
                holdBackground()
                let telegram = TelegramService.shared
                guard telegram.isReady else { break }
                currentTitle = job.track.title
                currentChat = job.chatTitle
                do {
                    let preferred = DiscoverService.LinkKind(rawValue: UserDefaults.standard.string(forKey: DiscoverService.linkPref) ?? "") ?? .deezer
                    let kind = job.deezer == true ? DiscoverService.LinkKind.deezer : preferred
                    let url = await DiscoverService.shared.link(for: job.track, kind: kind)
                    try await telegram.sendText(Self.message(for: job.track, url: url.absoluteString), to: job.chatId)
                    drop(job)
                    sentKeys.insert(Self.key(job.track.title, job.track.artist))
                    UserDefaults.standard.set(Array(sentKeys), forKey: Self.sentPref)
                    sentInRun += 1
                    save()
                    if job.playlistId == nil {
                        AppState.shared.showToast("Listo: se envió a «\(job.chatTitle)». La biblioteca se actualiza en unos segundos.")
                    }
                    if !queue.isEmpty { try? await Task.sleep(nanoseconds: 1_000_000_000) }
                } catch {
                    if let wait = Self.retryAfter(error) {
                        try? await Task.sleep(nanoseconds: UInt64(wait + 1) * 1_000_000_000)
                        continue
                    }
                    drop(job)
                    failed += 1
                    save()
                    if job.playlistId == nil || failed == 1 {
                        AppState.shared.showToast("No se pudo enviar «\(job.track.title)» a «\(job.chatTitle)»: \(error.localizedDescription)", isError: true)
                    }
                }
            }
            running = false
            currentTitle = nil
            if queue.isEmpty, sentInRun > 0 { refreshSoon() } else { releaseBackground() }
            if queue.isEmpty {
                if sentInRun > 1 { AppState.shared.showToast("Se enviaron \(songCountText(sentInRun)) a «\(currentChat ?? "tu chat")»") }
                sentInRun = 0
                totalInRun = 0
            }
        }
    }

    private var background: UIBackgroundTaskIdentifier = .invalid

    /// Pide a iOS unos segundos más para seguir enviando si sales de la app.
    private func holdBackground() {
        guard background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask(withName: "OndaEnvio") { [weak self] in
            MainActor.assumeIsolated { self?.releaseBackground() }
        }
    }

    private func releaseBackground() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    /// Quita ese envío (puede que ya no esté si lo detuviste mientras salía).
    private func drop(_ job: Job) {
        if let i = queue.firstIndex(where: { $0.track.id == job.track.id && $0.chatId == job.chatId && $0.playlistId == job.playlistId }) {
            queue.remove(at: i)
        }
    }

    private static func retryAfter(_ error: Error) -> Int? {
        guard let td = error as? TDError else { return nil }
        if let range = td.message.range(of: #"retry after (\d+)"#, options: [.regularExpression, .caseInsensitive]) {
            let digits = td.message[range].filter(\.isNumber)
            return Int(digits)
        }
        return td.code == 429 ? 5 : nil
    }

    static func message(for track: DiscoverTrack, url: String) -> String {
        let artist = track.artist.trimmed
        return artist.isEmpty ? "🎵 \(track.title)\n\(url)" : "🎵 \(track.title) — \(artist)\n\(url)"
    }

    // MARK: - Llegada de canciones

    /// La biblioteca avisa cuando entran canciones nuevas: si alguna era de una playlist importada, se acomoda.
    func songsArrived(_ songs: [Song]) {
        guard !pending.isEmpty, !songs.isEmpty else { return }
        var changed = false
        for p in pending.indices.reversed() {
            guard LibraryStore.shared.playlist(pending[p].id) != nil else {
                pending.remove(at: p)
                changed = true
                continue
            }
            var used = Set(pending[p].items.compactMap(\.songId))
            var touched = false
            for i in pending[p].items.indices where pending[p].items[i].songId == nil {
                let item = pending[p].items[i]
                if let song = songs.first(where: { !used.contains($0.id) && Self.matches($0, title: item.title, artist: item.artist) }) {
                    pending[p].items[i].songId = song.id
                    used.insert(song.id)
                    touched = true
                }
            }
            if touched {
                rebuild(pending[p])
                changed = true
            }
            let done = pending[p].items.allSatisfy { $0.songId != nil }
            if done || Date().timeIntervalSince(pending[p].created) > 30 * 86400 {
                pending.remove(at: p)
                changed = true
            }
        }
        if changed { save() }
    }

    /// Deja la playlist en el orden original (las que agregaste tú a mano quedan al final).
    private func rebuild(_ entry: PendingPlaylist) {
        guard let playlist = LibraryStore.shared.playlist(entry.id) else { return }
        let ordered = entry.items.compactMap(\.songId)
        let orderedSet = Set(ordered)
        let extras = playlist.songIds.filter { !orderedSet.contains($0) }
        LibraryStore.shared.syncSetPlaylistSongs(entry.id, ordered + extras)
    }

    /// ¿Esta canción de tu biblioteca es la de la playlist? Tolera "(Official Video)", "feat." y "Artista - Título".
    static func matches(_ song: Song, title: String, artist: String) -> Bool {
        let wanted = matchKey(title)
        guard !wanted.isEmpty else { return false }
        let songTitle = matchKey(song.title)
        let fileTitle = matchKey((song.fileName as NSString).deletingPathExtension)
        let titleOk = songTitle == wanted
            || (wanted.count >= 4 && songTitle.contains(wanted))
            || (songTitle.count >= 5 && wanted.contains(songTitle))
            || (wanted.count >= 4 && fileTitle.contains(wanted))
        guard titleOk else { return false }
        let firstArtist = artist.components(separatedBy: CharacterSet(charactersIn: ",&")).first ?? artist
        let mainArtist = matchKey(firstArtist.components(separatedBy: " feat").first ?? firstArtist)
        if mainArtist.isEmpty { return true }
        let songArtist = matchKey(song.artist)
        return songArtist.contains(mainArtist)
            || (songArtist.count >= 3 && mainArtist.contains(songArtist))
            || songTitle.contains(mainArtist)
            || fileTitle.contains(mainArtist)
            || song.artist == Song.unknownArtist
    }
}
