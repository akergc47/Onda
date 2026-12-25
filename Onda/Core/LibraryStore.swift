import Foundation
import AVFoundation
import UIKit
import SwiftUI

private struct LibraryFile: Codable {
    var songs: [Song]
    var playlists: [Playlist]
    var recent: [String]
    // Campos nuevos (opcionales para abrir bibliotecas anteriores)
    var favorites: [String]?
    var plays: [PlayEvent]?
    var ignoredDuplicates: [String]?
    /// Canciones de una versión anterior que no tenían archivo en el iPhone.
    var missing: [Song]?
}

/// Resultado del análisis de duplicados.
private struct DuplicateInfo {
    var groups: [[String]] = []          // cada grupo ordenado: el primero es el que se conserva
    var hidden: Set<String> = []         // copias que se ocultan
    var groupKeyById: [String: String] = [:]
}

/// Biblioteca local: canciones, playlists, favoritas, historial y duplicados.
@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var songs: [Song] = [] {
        didSet { rebuildIndex() }
    }
    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var recent: [String] = []
    @Published private(set) var favorites: Set<String> = [] {
        didSet { version += 1 }
    }
    private var missing: [Song] = []
    @Published private(set) var plays: [PlayEvent] = []
    @Published private(set) var ignoredDuplicates: Set<String> = [] {
        didSet { version += 1 }
    }
    @Published var hideDuplicates: Bool {
        didSet {
            UserDefaults.standard.set(hideDuplicates, forKey: Pref.hideDuplicates)
            version += 1
        }
    }

    private var index: [String: Int] = [:]
    private var version = 0
    private var duplicateCache: (version: Int, info: DuplicateInfo)?
    private var libraryCache: (version: Int, songs: [Song])?
    private var normalizedCache: [String: String] = [:]
    private var saveTask: Task<Void, Never>?

    private init() {
        Pref.registerDefaults()
        hideDuplicates = UserDefaults.standard.bool(forKey: Pref.hideDuplicates)
        load()
    }

    // MARK: - Persistencia

    private func load() {
        guard let data = try? Data(contentsOf: Paths.libraryFile),
              let file = try? JSONDecoder().decode(LibraryFile.self, from: data) else { return }
        var loaded = file.songs
        let fm = FileManager.default
        let offline = Paths.offlineDir
        for i in loaded.indices {
            if let name = loaded[i].localFileName,
               !fm.fileExists(atPath: offline.appendingPathComponent(name).path) {
                loaded[i].localFileName = nil
            }
        }
        var lost = file.missing ?? []
        let without = loaded.filter { $0.localFileName == nil && $0.remote == nil }
        if !without.isEmpty {
            // Copia de seguridad antes de sacar de la biblioteca lo que no tiene archivo.
            let backup = Paths.support.appendingPathComponent("library-anterior.json")
            if !fm.fileExists(atPath: backup.path) { try? data.write(to: backup) }
            lost.append(contentsOf: without)
            loaded.removeAll { $0.localFileName == nil && $0.remote == nil }
        }
        missing = lost
        songs = loaded
        playlists = file.playlists
        recent = file.recent
        favorites = Set(file.favorites ?? [])
        plays = file.plays ?? []
        ignoredDuplicates = Set(file.ignoredDuplicates ?? [])
        rebuildIndex()
    }

    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            self.writeToDisk(sync: false)
        }
    }

    func saveNow() {
        saveTask?.cancel()
        writeToDisk(sync: true)
    }

    private func writeToDisk(sync: Bool) {
        let snapshot = LibraryFile(
            songs: songs,
            playlists: playlists,
            recent: recent,
            favorites: Array(favorites),
            plays: plays,
            ignoredDuplicates: Array(ignoredDuplicates),
            missing: missing
        )
        let url = Paths.libraryFile
        if sync {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        } else {
            Task.detached(priority: .utility) {
                if let data = try? JSONEncoder().encode(snapshot) {
                    try? data.write(to: url, options: .atomic)
                }
            }
        }
    }

    private func rebuildIndex() {
        var dict: [String: Int] = [:]
        dict.reserveCapacity(songs.count)
        for (i, song) in songs.enumerated() { dict[song.id] = i }
        index = dict
        version += 1
    }

    // MARK: - Consultas

    func song(_ id: String) -> Song? {
        guard let i = index[id], songs.indices.contains(i) else { return nil }
        return songs[i]
    }

    /// Canciones visibles (sin las copias repetidas si "No repetir canciones" está activo).
    var library: [Song] {
        if let cache = libraryCache, cache.version == version { return cache.songs }
        let visible: [Song]
        if hideDuplicates {
            let hidden = duplicateInfo.hidden
            visible = hidden.isEmpty ? songs : songs.filter { !hidden.contains($0.id) }
        } else {
            visible = songs
        }
        libraryCache = (version, visible)
        return visible
    }

    var recentlyAdded: [Song] { library.sorted { $0.dateAdded > $1.dateAdded } }

    var recentlyPlayed: [Song] { recent.compactMap { song($0) } }

    var favoriteSongs: [Song] { library.filter { favorites.contains($0.id) } }

    var mostPlayed: [Song] {
        library.filter { $0.playCount > 0 }.sorted { $0.playCount > $1.playCount }
    }

    /// Canciones escuchadas al menos 6 veces.
    var heavyRotation: [Song] {
        library.filter { $0.playCount >= 6 }.sorted { $0.playCount > $1.playCount }
    }

    var artists: [ArtistGroup] {
        Dictionary(grouping: library, by: { $0.artist })
            .map { ArtistGroup(name: $0.key, songs: SongSort.title.sort($0.value)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var albums: [AlbumGroup] {
        let withAlbum = library.filter { ($0.album?.trimmed.isEmpty == false) }
        return Dictionary(grouping: withAlbum, by: { $0.album ?? "" })
            .map { (entry) -> AlbumGroup in
                let list = entry.value
                let counts = Dictionary(grouping: list, by: { $0.artist }).mapValues { $0.count }
                let artist = counts.max(by: { $0.value < $1.value })?.key ?? Song.unknownArtist
                return AlbumGroup(name: entry.key, artist: artist, songs: SongSort.title.sort(list))
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var genres: [SongGroup] {
        Dictionary(grouping: library, by: { $0.genre ?? "Sin género" })
            .map { SongGroup(title: $0.key, songs: SongSort.title.sort($0.value)) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    func songs(in playlist: Playlist) -> [Song] {
        playlist.songIds.compactMap { song($0) }
    }

    /// Agrupa canciones por origen, artista, álbum o playlist.
    func groups(of list: [Song], by kind: GroupKind) -> [SongGroup] {
        switch kind {
        case .origin:
            return Dictionary(grouping: list, by: { $0.sourceTitle })
                .map { SongGroup(title: $0.key, songs: $0.value) }
                .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .artist:
            return Dictionary(grouping: list, by: { $0.artist })
                .map { SongGroup(title: $0.key, songs: $0.value) }
                .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .album:
            return Dictionary(grouping: list, by: { $0.album ?? "Sin álbum" })
                .map { SongGroup(title: $0.key, songs: $0.value) }
                .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .playlist:
            let ids = Set(list.map(\.id))
            return playlists.compactMap { playlist -> SongGroup? in
                let members = playlist.songIds.filter { ids.contains($0) }.compactMap { song($0) }
                return members.isEmpty ? nil : SongGroup(title: playlist.name, songs: members)
            }
        }
    }

    // MARK: - Duplicados

    private var duplicateInfo: DuplicateInfo {
        if let cache = duplicateCache, cache.version == version { return cache.info }
        let info = computeDuplicates()
        duplicateCache = (version, info)
        return info
    }

    private func normalizedKey(_ song: Song) -> String {
        let cacheKey = "\(song.title)\u{1}\(song.artist)"
        if let cached = normalizedCache[cacheKey] { return cached }
        let key = "\(Song.normalizeTitle(song.title))|\(Song.normalizeArtist(song.artist))"
        normalizedCache[cacheKey] = key
        return key
    }

    private func computeDuplicates() -> DuplicateInfo {
        let count = songs.count
        guard count > 1 else { return DuplicateInfo() }
        var parent = Array(0..<count)
        func find(_ x: Int) -> Int {
            var root = x
            while parent[root] != root { root = parent[root] }
            var node = x
            while parent[node] != root {
                let next = parent[node]
                parent[node] = root
                node = next
            }
            return root
        }
        func union(_ a: Int, _ b: Int) {
            let ra = find(a), rb = find(b)
            if ra != rb { parent[rb] = ra }
        }

        // 1) Mismo archivo exacto (aunque esté en chats distintos).
        var byUnique: [String: Int] = [:]
        for (i, song) in songs.enumerated() {
            guard let unique = song.uniqueId, !unique.isEmpty else { continue }
            if let first = byUnique[unique] { union(first, i) } else { byUnique[unique] = i }
        }

        // 2) Misma canción (título y artista) con duración parecida.
        var byKey: [String: [Int]] = [:]
        for (i, song) in songs.enumerated() {
            let key = normalizedKey(song)
            guard !key.hasPrefix("|"), key != "|" else { continue }
            byKey[key, default: []].append(i)
        }
        for (_, members) in byKey where members.count > 1 {
            let sorted = members.sorted { songs[$0].duration < songs[$1].duration }
            for j in 1..<sorted.count {
                let a = songs[sorted[j - 1]].duration
                let b = songs[sorted[j]].duration
                if a <= 0 || b <= 0 || abs(a - b) <= 4 { union(sorted[j - 1], sorted[j]) }
            }
        }

        var buckets: [Int: [Int]] = [:]
        for i in 0..<count { buckets[find(i), default: []].append(i) }

        var info = DuplicateInfo()
        for (_, members) in buckets where members.count > 1 {
            let ordered = members.map { songs[$0] }.sorted { self.isPreferred($0, $1) }
            let ids = ordered.map(\.id)
            let key = ids.sorted().joined(separator: ",")
            for id in ids { info.groupKeyById[id] = key }
            if ignoredDuplicates.contains(key) { continue }
            info.groups.append(ids)
            for id in ids.dropFirst() { info.hidden.insert(id) }
        }
        info.groups.sort { a, b in
            (song(a[0])?.title ?? "").localizedCaseInsensitiveCompare(song(b[0])?.title ?? "") == .orderedAscending
        }
        return info
    }

    /// La versión preferida: descargada, favorita, mejor calidad y la más antigua.
    private func isPreferred(_ a: Song, _ b: Song) -> Bool {
        if a.isDownloaded != b.isDownloaded { return a.isDownloaded }
        let fa = favorites.contains(a.id), fb = favorites.contains(b.id)
        if fa != fb { return fa }
        if a.isLossless != b.isLossless { return a.isLossless }
        let ka = a.bitrateKbps ?? 0, kb = b.bitrateKbps ?? 0
        if abs(ka - kb) > 16 { return ka > kb }
        return a.dateAdded < b.dateAdded
    }

    var duplicateGroups: [[Song]] {
        duplicateInfo.groups.map { $0.compactMap { song($0) } }.filter { $0.count > 1 }
    }

    var duplicateSongIds: Set<String> {
        Set(duplicateInfo.groups.flatMap { $0 })
    }

    func isHiddenDuplicate(_ id: String) -> Bool { duplicateInfo.hidden.contains(id) }

    /// Quita repeticiones de una lista (misma canción en varios chats).
    func removingDuplicates(_ list: [Song]) -> [Song] {
        let keys = duplicateInfo.groupKeyById
        var seen = Set<String>()
        var result: [Song] = []
        result.reserveCapacity(list.count)
        for song in list {
            let key = keys[song.id] ?? song.id
            if seen.insert(key).inserted { result.append(song) }
        }
        return result
    }

    /// Se queda con una versión y quita las demás de la biblioteca.
    func keepOnly(_ keepId: String, from group: [String]) {
        let others = group.filter { $0 != keepId }
        // La playlist que tenía la copia ahora apunta a la que se conserva.
        for i in playlists.indices {
            var ids = playlists[i].songIds
            var changed = false
            for (pos, id) in ids.enumerated() where others.contains(id) {
                ids[pos] = keepId
                changed = true
            }
            if changed {
                var unique: [String] = []
                for id in ids where !unique.contains(id) { unique.append(id) }
                playlists[i].songIds = unique
            }
        }
        if others.contains(where: { favorites.contains($0) }) { favorites.insert(keepId) }
        removeSongs(others, quiet: true)
    }

    func ignoreDuplicateGroup(_ ids: [String]) {
        ignoredDuplicates.insert(ids.sorted().joined(separator: ","))
        scheduleSave()
    }

    func resetIgnoredDuplicates() {
        ignoredDuplicates.removeAll()
        scheduleSave()
    }

    // MARK: - Música en línea

    /// La canción de tu biblioteca que es la misma que esta (por origen o por título y artista).
    func existing(like other: Song) -> Song? {
        if let found = song(other.id) { return found }
        let wanted = normalizedKey(other)
        return songs.first { normalizedKey($0) == wanted }
    }

    /// Agrega canciones para escuchar en línea. Devuelve cuántas eran nuevas.
    @discardableResult
    func addOnline(_ list: [Song]) -> Int {
        var known = Set(songs.map { normalizedKey($0) })
        var ids = Set(songs.map(\.id))
        var new: [Song] = []
        for var item in list where !known.contains(normalizedKey(item)) && !ids.contains(item.id) {
            known.insert(normalizedKey(item))
            ids.insert(item.id)
            item.dateAdded = Date()
            new.append(item)
        }
        if !new.isEmpty {
            songs.append(contentsOf: new)
            scheduleSave()
        }
        return new.count
    }

    /// Crea (o completa) una playlist importada.
    func addPlaylist(named name: String, songs list: [Song]) {
        addOnline(list)
        let ids = list.compactMap { existing(like: $0)?.id }
        if let found = playlists.first(where: { $0.name == name }) {
            addSongs(ids, to: found.id)
        } else {
            createPlaylist(name: name, songIds: ids)
        }
    }

    /// Recuerda dónde se encontró en línea.
    func setRemote(_ id: String, _ remote: RemoteRef) {
        update(id) { $0.remote = remote }
    }

    // MARK: - Música nueva

    func hasImport(_ identity: String) -> Bool { songs.contains { $0.uniqueId == identity } }

    /// Registra un archivo que ya está en la carpeta de música.
    func addImported(file url: URL, originalName: String, tags: AudioTags, origin: String, identity: String) {
        let base = (originalName as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ").trimmed
        var title = tags.title?.trimmed ?? ""
        var artist = tags.artist?.trimmed ?? ""
        if title.isEmpty {
            let parts = base.components(separatedBy: " - ")
            if parts.count >= 2 {
                if artist.isEmpty { artist = parts[0].trimmed }
                title = parts.dropFirst().joined(separator: " - ").trimmed
            } else {
                title = base
            }
        }
        if title.isEmpty { title = Song.untitled }
        if artist.isEmpty { artist = Song.unknownArtist }
        let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)

        // Si ya la tenías en una playlist o en Favoritas, recupera su lugar.
        let wanted = "\(Song.normalizeTitle(title))|\(Song.normalizeArtist(artist))"
        let previous = missing.firstIndex { "\(Song.normalizeTitle($0.title))|\(Song.normalizeArtist($0.artist))" == wanted }
        // Si ya la tenías para escuchar en línea, pasa a estar descargada.
        let online = songs.firstIndex { !$0.isDownloaded && normalizedKey($0) == wanted }
        var song: Song
        if let online {
            song = songs[online]
        } else if let previous {
            song = missing.remove(at: previous)
        } else {
            song = Song(id: UUID().uuidString, chatId: 0, messageId: 0, fileId: 0, title: title, artist: artist,
                        duration: tags.duration, fileName: originalName, mimeType: "", size: size,
                        dateAdded: Date(), sourceTitle: origin)
        }
        song.localFileName = url.lastPathComponent
        song.fileName = url.lastPathComponent
        song.mimeType = ""
        song.size = size
        song.uniqueId = identity
        song.sourceTitle = origin
        if tags.duration > 0 { song.duration = tags.duration }
        if let album = tags.album?.trimmed, !album.isEmpty { song.album = album }
        if let genre = tags.genre, let clean = LibraryStore.cleanGenre(genre) { song.genre = clean }
        if let data = tags.artwork, let image = UIImage(data: data) {
            ArtworkCache.shared.store(image.resized(maxSide: 640), for: song.id)
            song.hasCover = true
        }
        if let online { songs[online] = song } else { songs.append(song) }
        scheduleSave()
    }

    func markHasCover(_ id: String) {
        guard let s = song(id), !s.hasCover else { return }
        update(id) { $0.hasCover = true }
    }

    func markPlayed(_ id: String) {
        update(id) {
            $0.playCount += 1
            $0.lastPlayed = Date()
        }
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        if recent.count > 40 { recent = Array(recent.prefix(40)) }
        plays.append(PlayEvent(s: id, d: Date()))
        trimPlays()
        scheduleSave()
    }

    private func trimPlays() {
        let limit = Date().addingTimeInterval(-120 * 24 * 3600)
        if let first = plays.first, first.d < limit {
            plays.removeAll { $0.d < limit }
        }
        if plays.count > 8000 { plays = Array(plays.suffix(6000)) }
    }

    // MARK: - "Lo más escuchado del mes" (lista fija)

    private var monthlyTopEntries: [(id: String, count: Int)] = []
    private var monthlyTopDate: Date? = nil
    private static let monthlyTopInterval: TimeInterval = 5 * 3600

    /// La lista de Inicio. Se calcula al abrir la app y luego cada 5 horas,
    /// para que no cambie mientras escuchas música.
    var monthlyTop: [(song: Song, count: Int)] {
        if let date = monthlyTopDate, Date().timeIntervalSince(date) < Self.monthlyTopInterval {
            // Sigue vigente.
        } else {
            recomputeMonthlyTop()
        }
        return monthlyTopEntries.compactMap { entry -> (song: Song, count: Int)? in
            guard let s = song(entry.id) else { return nil }
            return (song: s, count: entry.count)
        }
    }

    private func recomputeMonthlyTop() {
        monthlyTopEntries = topPlayed(days: 30, limit: 5).map { (id: $0.song.id, count: $0.count) }
        monthlyTopDate = Date()
    }

    /// Al abrir la app: vuelve a calcular la lista.
    func refreshMonthlyTop() {
        recomputeMonthlyTop()
        objectWillChange.send()
    }

    /// Mientras la app sigue abierta: la actualiza solo si ya pasaron 5 horas.
    func refreshMonthlyTopIfStale() {
        guard let date = monthlyTopDate, Date().timeIntervalSince(date) >= Self.monthlyTopInterval else { return }
        refreshMonthlyTop()
    }

    /// Lo más escuchado en los últimos `days` días.
    func topPlayed(days: Int = 30, limit: Int = 50) -> [(song: Song, count: Int)] {
        let since = Date().addingTimeInterval(-Double(days) * 24 * 3600)
        var counts: [String: Int] = [:]
        for event in plays where event.d >= since { counts[event.s, default: 0] += 1 }
        return counts
            .compactMap { entry -> (song: Song, count: Int)? in
                guard let s = song(entry.key) else { return nil }
                return (s, entry.value)
            }
            .sorted { $0.count > $1.count }
            .prefix(limit)
            .map { $0 }
    }

    /// Artistas más escuchados del mes (los más escuchados).
    func monthlyTopArtists(limit: Int = 4) -> [String] {
        var counts: [String: Int] = [:]
        for item in topPlayed(days: 30, limit: 500) where item.song.artist != Song.unknownArtist {
            let main = item.song.artistList.first ?? item.song.artist
            counts[main, default: 0] += item.count
        }
        if counts.isEmpty {
            for s in mostPlayed.prefix(40) where s.artist != Song.unknownArtist {
                counts[s.artistList.first ?? s.artist, default: 0] += s.playCount
            }
        }
        return counts.sorted { $0.value > $1.value }.prefix(limit).map { $0.key }
    }

    func resetPlayStats() {
        var list = songs
        for i in list.indices {
            list[i].playCount = 0
            list[i].lastPlayed = nil
        }
        songs = list
        plays = []
        recent = []
        recomputeMonthlyTop()
        scheduleSave()
    }

    private func update(_ id: String, _ change: (inout Song) -> Void) {
        guard let i = index[id], songs.indices.contains(i) else { return }
        var copy = songs[i]
        change(&copy)
        songs[i] = copy
        scheduleSave()
    }

    func setGenre(_ id: String, _ genre: String?) {
        update(id) { $0.genre = genre }
    }

    // MARK: - Quitar y restaurar canciones

    func removeSong(_ id: String) { removeSongs([id]) }

    /// Borra canciones de la biblioteca y sus archivos del iPhone.
    func removeSongs(_ ids: [String], quiet: Bool = false) {
        let idSet = Set(ids)
        guard !idSet.isEmpty else { return }
        for song in songs where idSet.contains(song.id) {
            if let name = song.localFileName {
                try? FileManager.default.removeItem(at: Paths.offlineDir.appendingPathComponent(name))
            }
            ArtworkCache.shared.remove(song.id)
        }
        LyricsStore.shared.delete(Array(idSet))
        let count = songs.filter { idSet.contains($0.id) }.count
        songs.removeAll { idSet.contains($0.id) }
        for i in playlists.indices { playlists[i].songIds.removeAll { idSet.contains($0) } }
        recent.removeAll { idSet.contains($0) }
        favorites.subtract(idSet)
        scheduleSave()
        if !quiet {
            AppState.shared.showToast(count == 1 ? "Canción borrada" : "Se borraron \(songCountText(count))")
        }
    }

    // MARK: - Favoritas

    func isFavorite(_ id: String) -> Bool { favorites.contains(id) }

    var favoritesPlaylist: Playlist? { playlists.first { $0.isFavorites } }

    func toggleFavorite(_ song: Song) {
        setFavorite([song.id], !favorites.contains(song.id))
    }

    func setFavorite(_ ids: [String], _ value: Bool) {
        let idSet = Set(ids)
        guard !idSet.isEmpty else { return }
        if value {
            let wasEmpty = favorites.isEmpty && favoritesPlaylist == nil
            favorites.formUnion(idSet)
            let playlistId = ensureFavoritesPlaylist()
            addSongs(ids, to: playlistId, quiet: true)
            if UserDefaults.standard.bool(forKey: Pref.lyricsWithDownloads) {
                for s in ids.compactMap({ song($0) }) {
                    Task { await LyricsStore.shared.saveForOffline(s) }
                }
            }
            if wasEmpty {
                AppState.shared.showToast("Se creó tu playlist «Favoritas». Ahí verás tus canciones con ❤️.")
            } else {
                AppState.shared.showToast(idSet.count == 1 ? "Agregada a Favoritas" : "\(songCountText(idSet.count)) agregadas a Favoritas")
            }
        } else {
            favorites.subtract(idSet)
            if let i = playlists.firstIndex(where: { $0.isFavorites }) {
                playlists[i].songIds.removeAll { idSet.contains($0) }
                playlists[i].updatedAt = Date()
            }
            AppState.shared.showToast("Quitada de Favoritas")
        }
        scheduleSave()
    }

    @discardableResult
    private func ensureFavoritesPlaylist() -> UUID {
        if let existing = favoritesPlaylist { return existing.id }
        let now = Date()
        let playlist = Playlist(
            id: UUID(),
            name: "Favoritas",
            details: "Tus canciones con ❤️, siempre a la mano.",
            songIds: Array(favorites).filter { song($0) != nil },
            createdAt: now,
            updatedAt: now,
            coverKey: nil,
            kind: PlaylistKind.favorites
        )
        playlists.insert(playlist, at: 0)
        return playlist.id
    }

    // MARK: - Playlists

    @discardableResult
    func createPlaylist(name: String, details: String = "", songIds: [String] = [], cover: UIImage? = nil, kind: String? = nil) -> Playlist {
        let now = Date()
        let id = UUID()
        var coverKey: String?
        if let cover {
            let key = "playlist-\(id.uuidString)"
            ArtworkCache.shared.store(cover.resized(maxSide: 900), for: key)
            coverKey = key
        }
        let playlist = Playlist(id: id, name: name.trimmed, details: details.trimmed, songIds: uniqued(songIds), createdAt: now, updatedAt: now, coverKey: coverKey, kind: kind)
        let insertAt = playlists.first?.isFavorites == true ? 1 : 0
        playlists.insert(playlist, at: min(insertAt, playlists.count))
        scheduleSave()
        return playlist
    }

    func playlist(_ id: UUID) -> Playlist? { playlists.first { $0.id == id } }

    func renamePlaylist(_ id: UUID, to name: String) {
        guard let i = playlists.firstIndex(where: { $0.id == id }), !name.trimmed.isEmpty else { return }
        playlists[i].name = name.trimmed
        playlists[i].updatedAt = Date()
        scheduleSave()
    }

    func setPlaylistCover(_ id: UUID, image: UIImage?) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        let key = "playlist-\(id.uuidString)"
        if let image {
            ArtworkCache.shared.store(image.resized(maxSide: 900), for: key)
            playlists[i].coverKey = key
        } else {
            ArtworkCache.shared.remove(key)
            playlists[i].coverKey = nil
        }
        playlists[i].updatedAt = Date()
        scheduleSave()
    }

    func deletePlaylist(_ id: UUID) {
        deletePlaylists([id])
    }

    func deletePlaylists(_ ids: [UUID]) {
        let idSet = Set(ids)
        for p in playlists where idSet.contains(p.id) {
            if let key = p.coverKey { ArtworkCache.shared.remove(key) }
        }
        playlists.removeAll { idSet.contains($0.id) }
        scheduleSave()
    }

    func deletePlaylists(at offsets: IndexSet) {
        let ids = offsets.compactMap { playlists.indices.contains($0) ? playlists[$0].id : nil }
        deletePlaylists(ids)
    }

    /// Agrega canciones a una playlist, sin duplicados. Devuelve cuántas se agregaron.
    @discardableResult
    func addSongs(_ ids: [String], to playlistId: UUID, quiet: Bool = true) -> Int {
        guard let i = playlists.firstIndex(where: { $0.id == playlistId }) else { return 0 }
        let existing = Set(playlists[i].songIds)
        let toAdd = uniqued(ids).filter { !existing.contains($0) }
        playlists[i].songIds.append(contentsOf: toAdd)
        playlists[i].updatedAt = Date()
        if playlists[i].isFavorites {
            favorites.formUnion(toAdd)
        }
        scheduleSave()
        return toAdd.count
    }

    func removeFromPlaylist(_ playlistId: UUID, at offsets: IndexSet) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        let visibleIds = songs(in: playlists[i]).map(\.id)
        let toRemove = Set(offsets.compactMap { visibleIds.indices.contains($0) ? visibleIds[$0] : nil })
        removeFromPlaylist(playlistId, ids: Array(toRemove))
    }

    func removeFromPlaylist(_ playlistId: UUID, ids: [String]) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        let toRemove = Set(ids)
        playlists[i].songIds.removeAll { toRemove.contains($0) }
        playlists[i].updatedAt = Date()
        if playlists[i].isFavorites { favorites.subtract(toRemove) }
        scheduleSave()
    }

    func movePlaylistSongs(_ playlistId: UUID, from source: IndexSet, to destination: Int) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        var visibleIds = songs(in: playlists[i]).map(\.id)
        visibleIds.move(fromOffsets: source, toOffset: destination)
        playlists[i].songIds = visibleIds
        playlists[i].updatedAt = Date()
        scheduleSave()
    }

    var mostPlayedPlaylist: Playlist? { playlists.first { $0.isMostPlayed } }

    func createMostPlayedPlaylist(name: String, cover: UIImage?) {
        let ids = heavyRotation.map(\.id)
        if let existing = mostPlayedPlaylist {
            deletePlaylists([existing.id])
        }
        let playlist = createPlaylist(name: name.trimmed.isEmpty ? "Mis más escuchadas" : name, details: "Las canciones que más has escuchado.", songIds: ids, cover: cover, kind: PlaylistKind.mostPlayed)
        AppState.shared.showToast("Playlist «\(playlist.name)» creada con \(songCountText(ids.count))")
    }

    func refreshMostPlayedPlaylist() {
        guard let i = playlists.firstIndex(where: { $0.isMostPlayed }) else { return }
        playlists[i].songIds = heavyRotation.map(\.id)
        playlists[i].updatedAt = Date()
        scheduleSave()
        AppState.shared.showToast("Playlist «\(playlists[i].name)» actualizada")
    }

    private func uniqued(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    // MARK: - Archivos

    func localURL(for id: String) -> URL? {
        guard let name = song(id)?.localFileName else { return nil }
        let url = Paths.offlineDir.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func offlineSize() async -> Int64 {
        let url = Paths.offlineDir
        return await Task.detached(priority: .utility) { Paths.directorySize(url) }.value
    }

    /// Libera espacio: portadas y letras de canciones que ya no tienes.
    func lighten() async -> Int64 {
        let before = await totalAppSize()
        let known = songs + missing
        let keep = Set(known.map(\.id)).union(playlists.compactMap(\.coverKey))
        let coversDir = Paths.coversDir
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            let files = (try? fm.contentsOfDirectory(at: coversDir, includingPropertiesForKeys: nil)) ?? []
            for file in files where !keep.contains(file.deletingPathExtension().lastPathComponent) {
                try? fm.removeItem(at: file)
            }
        }.value
        LyricsStore.shared.deleteAll(except: Set(songs.map(\.id)))
        RemoteImageCache.shared.clear()
        let after = await totalAppSize()
        return max(0, before - after)
    }

    func totalAppSize() async -> Int64 {
        let dirs = [Paths.offlineDir, Paths.coversDir, Paths.lyricsDir]
        return await Task.detached(priority: .utility) {
            dirs.reduce(Int64(0)) { $0 + Paths.directorySize($1) }
        }.value
    }

    private static let id3Genres: [Int: String] = [
        0: "Blues", 1: "Classic Rock", 2: "Country", 3: "Dance", 4: "Disco", 5: "Funk", 6: "Grunge", 7: "Hip-Hop",
        8: "Jazz", 9: "Metal", 10: "New Age", 11: "Oldies", 12: "Otro", 13: "Pop", 14: "R&B", 15: "Rap", 16: "Reggae",
        17: "Rock", 18: "Techno", 20: "Alternativo", 24: "Soundtrack", 26: "Ambient", 32: "Clásica", 35: "House",
        52: "Electrónica", 66: "New Wave", 79: "Hard Rock", 86: "Latina", 88: "Celta", 98: "Easy Listening",
        113: "Tango", 114: "Samba", 125: "Dance Hall", 143: "Salsa", 144: "Thrash Metal", 191: "Regional Mexicano",
    ]

    /// Limpia géneros tipo "(13)" o "13" de las etiquetas ID3.
    static func cleanGenre(_ raw: String) -> String? {
        var text = raw.trimmed
        if text.hasPrefix("("), let close = text.firstIndex(of: ")") {
            let number = String(text[text.index(after: text.startIndex)..<close])
            let rest = String(text[text.index(after: close)...]).trimmed
            if !rest.isEmpty { return rest }
            text = number
        }
        if let number = Int(text) { return id3Genres[number] }
        return text.isEmpty ? nil : text
    }
}
