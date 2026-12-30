import Foundation
import AVFoundation
import UIKit
import SwiftUI

private struct LibraryFile: Codable {
    var songs: [Song]
    var playlists: [Playlist]
    var sources: [SourceChat]?
    var recent: [String]
    // Campos nuevos (opcionales para abrir bibliotecas anteriores)
    var favorites: [String]?
    var excluded: [Song]?
    var plays: [PlayEvent]?
    var ignoredDuplicates: [String]?
    /// Canciones que las versiones 2.x apartaron por no estar descargadas.
    var missing: [Song]? = nil
}

/// Resultado del análisis de duplicados.
private struct DuplicateInfo {
    var groups: [[String]] = []          // cada grupo ordenado: el primero es el que se conserva
    var hidden: Set<String> = []         // copias que se ocultan
    var groupKeyById: [String: String] = [:]
}

/// Biblioteca local: canciones, playlists, favoritas, historial, duplicados y descargas.
@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var songs: [Song] = [] {
        didSet { rebuildIndex() }
    }
    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var sources: [SourceChat] = []
    @Published private(set) var recent: [String] = []
    @Published private(set) var downloadProgress: [String: Double] = [:]
    @Published private(set) var favorites: Set<String> = [] {
        didSet { version += 1 }
    }
    @Published private(set) var excluded: [Song] = []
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
    /// Cambia cuando cambia la biblioteca.
    var revision: Int { version }
    /// Mientras carga lo que vas a escuchar, no empiezan descargas nuevas.
    var playbackLoading = false {
        didSet { if !playbackLoading { pumpDownloads() } }
    }
    private var duplicateCache: (version: Int, info: DuplicateInfo)?
    private var libraryCache: (version: Int, songs: [Song])?
    private var normalizedCache: [String: String] = [:]
    private var saveTask: Task<Void, Never>?
    private var pendingDownloads: [String] = []
    private var activeDownloads = 0
    private let maxConcurrentDownloads = 2

    private init() {
        Pref.registerDefaults()
        hideDuplicates = UserDefaults.standard.bool(forKey: Pref.hideDuplicates)
        load()
    }

    // MARK: - Persistencia

    private func load() {
        guard let data = try? Data(contentsOf: Paths.libraryFile),
              let file = try? JSONDecoder().decode(LibraryFile.self, from: data) else { return }
        // Copia única de la biblioteca de las versiones 2.x, por si hiciera falta recuperarla.
        if file.sources == nil {
            try? FileManager.default.copyItem(at: Paths.libraryFile, to: Paths.libraryFile.appendingPathExtension("2x"))
        }
        var loaded = file.songs
        let fm = FileManager.default
        let offline = Paths.offlineDir
        for i in loaded.indices {
            if let name = loaded[i].localFileName,
               !fm.fileExists(atPath: offline.appendingPathComponent(name).path) {
                loaded[i].localFileName = nil
            }
        }
        songs = loaded
        playlists = file.playlists
        sources = file.sources ?? []
        recent = file.recent
        favorites = Set(file.favorites ?? [])
        excluded = file.excluded ?? []
        plays = file.plays ?? []
        ignoredDuplicates = Set(file.ignoredDuplicates ?? [])
        rebuildIndex()
        recoverFromVersion2()
    }

    // MARK: - Recuperación tras las versiones 2.x

    /// Una sola vez: recupera los chats y las canciones de Telegram desde las copias de respaldo.
    private func recoverFromVersion2() {
        let flag = "library.recovered2x"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }

        func read(_ url: URL) -> LibraryFile? {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(LibraryFile.self, from: data)
        }
        let before = read(Paths.support.appendingPathComponent("library-anterior.json"))   // antes de la 2.0
        let last2x = read(Paths.libraryFile.appendingPathExtension("2x"))                 // la última 2.x
        guard before != nil || last2x != nil else { return }

        for source in before?.sources ?? [] where !sources.contains(where: { $0.id == source.id }) {
            sources.append(source)
        }

        var list = songs
        var known = Set(list.map(\.id))
        let skipped = Set(excluded.map(\.id))
        let candidates = (last2x?.missing ?? []) + (last2x?.songs ?? []) + (before?.songs ?? [])
        for var song in candidates where song.chatId != 0 && !known.contains(song.id) && !skipped.contains(song.id) {
            if let name = song.localFileName,
               !FileManager.default.fileExists(atPath: Paths.offlineDir.appendingPathComponent(name).path) {
                song.localFileName = nil
            }
            known.insert(song.id)
            list.append(song)
        }
        // La sesión de Telegram es nueva: los identificadores de archivo guardados ya no sirven.
        for i in list.indices where list[i].chatId != 0 {
            list[i].fileId = 0
            list[i].thumbFileId = nil
        }
        songs = list
        rebuildIndex()
        relinkPlaceholders()
        UserDefaults.standard.set(true, forKey: flag)
        scheduleSaveAfterLaunch()
    }

    private func scheduleSaveAfterLaunch() {
        // Se guarda en la siguiente vuelta: aquí todavía se está creando la biblioteca.
        Task { @MainActor in LibraryStore.shared.scheduleSave() }
    }

    /// Cambia las canciones sin audio (creadas por las 2.x) por su versión de Telegram.
    private func relinkPlaceholders() {
        func key(_ song: Song) -> String {
            "\(Song.normalizeTitle(song.title))|\(Song.normalizeArtist(song.artist))"
        }
        var real: [String: String] = [:]
        for song in songs where song.chatId != 0 { real[key(song)] = song.id }
        var replaced: [String: String] = [:]
        for song in songs where song.chatId == 0 && song.localFileName == nil {
            if let id = real[key(song)] { replaced[song.id] = id }
        }
        guard !replaced.isEmpty else { return }

        func swap(_ ids: [String]) -> [String] {
            var seen = Set<String>()
            return ids.map { replaced[$0] ?? $0 }.filter { seen.insert($0).inserted }
        }
        for i in playlists.indices { playlists[i].songIds = swap(playlists[i].songIds) }
        recent = swap(recent)
        favorites = Set(favorites.map { replaced[$0] ?? $0 })
        plays = plays.map { PlayEvent(s: replaced[$0.s] ?? $0.s, d: $0.d) }
        songs.removeAll { replaced[$0.id] != nil }
        rebuildIndex()
    }

    /// Copias borradas del chat: lo que apuntaba a ellas pasa a la que se conservó.
    func replaceSongs(_ replaced: [String: String]) {
        guard !replaced.isEmpty else { return }
        removeDownloads(Array(replaced.keys))
        var remaining = songs
        // Si la que se conserva aún no estaba en la biblioteca, la copia borrada no se puede cambiar.
        let usable = replaced.filter { index[$0.value] != nil }
        func swap(_ ids: [String]) -> [String] {
            var seen = Set<String>()
            return ids.map { usable[$0] ?? $0 }.filter { seen.insert($0).inserted }
        }
        var lists = playlists
        for i in lists.indices { lists[i].songIds = swap(lists[i].songIds) }
        playlists = lists
        recent = swap(recent)
        favorites = Set(favorites.map { usable[$0] ?? $0 })
        plays = plays.map { PlayEvent(s: usable[$0.s] ?? $0.s, d: $0.d) }
        remaining.removeAll { replaced[$0.id] != nil }
        songs = remaining
        rebuildIndex()
        scheduleSave()
    }

    func scheduleSave() {
        SyncService.shared.libraryChanged()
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
            sources: sources,
            recent: recent,
            favorites: Array(favorites),
            excluded: excluded,
            plays: plays,
            ignoredDuplicates: Array(ignoredDuplicates)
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

    var downloadedSongs: [Song] { library.filter { $0.isDownloaded }.sorted { $0.dateAdded > $1.dateAdded } }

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

    func songs(fromChat chatId: Int64) -> [Song] {
        library.filter { $0.chatId == chatId }.sorted { $0.dateAdded > $1.dateAdded }
    }

    func countBySource() -> [Int64: Int] {
        var counts: [Int64: Int] = [:]
        for s in library { counts[s.chatId, default: 0] += 1 }
        return counts
    }

    /// Agrupa canciones por chat, artista, álbum o playlist.
    func groups(of list: [Song], by kind: GroupKind) -> [SongGroup] {
        switch kind {
        case .chat:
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

    // MARK: - Sincronización

    /// Agrega canciones nuevas y actualiza las existentes. Devuelve cuántas fueron nuevas.
    @discardableResult
    func merge(_ incoming: [Song]) -> Int {
        let excludedIds = Set(excluded.map(\.id))
        var list = songs
        var idx = index
        var added = 0
        var arrived: [Song] = []
        for s in incoming where !excludedIds.contains(s.id) {
            if let i = idx[s.id] {
                var existing = list[i]
                existing.fileId = s.fileId
                existing.thumbFileId = s.thumbFileId
                existing.size = s.size
                existing.sourceTitle = s.sourceTitle
                existing.uniqueId = s.uniqueId ?? existing.uniqueId
                if existing.miniThumb == nil { existing.miniThumb = s.miniThumb }
                if !existing.isDownloaded {
                    existing.title = s.title
                    existing.artist = s.artist
                    if s.duration > 0 { existing.duration = s.duration }
                }
                list[i] = existing
            } else {
                idx[s.id] = list.count
                list.append(s)
                arrived.append(s)
                added += 1
            }
        }
        songs = list
        relinkPlaceholders()
        scheduleSave()
        // Canciones que pediste con «Agregar a biblioteca» y ya llegaron: se acomodan en su playlist.
        if !arrived.isEmpty { LibraryAdder.shared.songsArrived(arrived) }
        return added
    }

    func updateFileIds(songId: String, fileId: Int, thumbFileId: Int?) {
        update(songId) {
            $0.fileId = fileId
            if let thumbFileId { $0.thumbFileId = thumbFileId }
        }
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
        SyncService.shared.recordPlay(id)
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

    /// Artistas más escuchados del mes (para recomendaciones de YouTube).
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
        SyncService.shared.recordReset()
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

    /// Quita canciones de la biblioteca (no se borran de Telegram) y recuerda no volver a agregarlas.
    func removeSongs(_ ids: [String], quiet: Bool = false) {
        let idSet = Set(ids)
        guard !idSet.isEmpty else { return }
        for id in idSet {
            removeDownload(id)
            ArtworkCache.shared.remove(id)
        }
        LyricsStore.shared.delete(Array(idSet))
        let removed = songs.filter { idSet.contains($0.id) }
        excluded.append(contentsOf: removed.map { song -> Song in
            var copy = song
            copy.localFileName = nil
            return copy
        })
        songs.removeAll { idSet.contains($0.id) }
        for i in playlists.indices { playlists[i].songIds.removeAll { idSet.contains($0) } }
        recent.removeAll { idSet.contains($0) }
        favorites.subtract(idSet)
        scheduleSave()
        if !quiet {
            AppState.shared.showToast(removed.count == 1 ? "Se quitó de tu biblioteca" : "Se quitaron \(songCountText(removed.count))")
        }
    }

    func restoreExcluded(_ ids: [String], quiet: Bool = false) {
        let idSet = Set(ids)
        let restored = excluded.filter { idSet.contains($0.id) }
        excluded.removeAll { idSet.contains($0.id) }
        merge(restored)
        if !quiet { AppState.shared.showToast("Se restauraron \(songCountText(restored.count))") }
    }

    func clearExcluded() {
        excluded.removeAll()
        scheduleSave()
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
            let list = ids.compactMap { song($0) }
            if UserDefaults.standard.bool(forKey: Pref.favoritesAutoDownload) {
                for s in list {
                    if s.isDownloaded {
                        Task { await LyricsStore.shared.saveForOffline(s) }
                    } else if TelegramService.shared.isReady {
                        download(s)
                    }
                }
            }
            if wasEmpty {
                AppState.shared.showToast("Se creó tu playlist «Favoritas». Tus favoritas se descargan para escucharlas sin conexión.")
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

    func ensureFavoritesPlaylistForSync() { ensureFavoritesPlaylist() }

    @discardableResult
    private func ensureFavoritesPlaylist() -> UUID {
        if let existing = favoritesPlaylist { return existing.id }
        let now = Date()
        let playlist = Playlist(
            id: UUID(),
            name: "Favoritas",
            details: "Tus canciones con ❤️, listas para escuchar sin conexión.",
            songIds: Array(favorites).filter { song($0) != nil },
            createdAt: now,
            updatedAt: now,
            coverKey: nil,
            kind: PlaylistKind.favorites
        )
        playlists.insert(playlist, at: 0)
        return playlist.id
    }

    // MARK: - Chats de origen

    func isSource(_ chatId: Int64) -> Bool { sources.contains { $0.id == chatId } }

    func addSource(_ chat: TGChat) {
        guard !isSource(chat.id) else { return }
        sources.append(SourceChat(id: chat.id, title: chat.title, kind: chat.kind, photoFileId: chat.photoFileId, isSavedMessages: chat.isSavedMessages))
        scheduleSave()
    }

    func removeSource(_ chatId: Int64, removeSongs: Bool) {
        sources.removeAll { $0.id == chatId }
        if Int64(UserDefaults.standard.integer(forKey: Pref.defaultChat)) == chatId {
            UserDefaults.standard.removeObject(forKey: Pref.defaultChat)
        }
        if removeSongs {
            let ids = songs.filter { $0.chatId == chatId && !$0.isDownloaded }.map(\.id)
            let idSet = Set(ids)
            songs.removeAll { idSet.contains($0.id) }
            for i in playlists.indices { playlists[i].songIds.removeAll { idSet.contains($0) } }
            recent.removeAll { idSet.contains($0) }
            favorites.subtract(idSet)
            LyricsStore.shared.delete(ids)
        }
        scheduleSave()
    }

    func toggleSource(_ chat: TGChat) {
        if isSource(chat.id) { removeSource(chat.id, removeSongs: false) } else { addSource(chat) }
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

    // MARK: - Descargas sin conexión

    func localURL(for id: String) -> URL? {
        guard let name = song(id)?.localFileName else { return nil }
        let url = Paths.offlineDir.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func isDownloading(_ id: String) -> Bool { downloadProgress[id] != nil }

    private var waitingForNetworkNotice = false

    func download(_ song: Song) {
        guard let current = self.song(song.id), !current.isDownloaded, downloadProgress[song.id] == nil else { return }
        downloadProgress[song.id] = 0
        pendingDownloads.append(song.id)
        pumpDownloads()
    }

    func download(_ list: [Song]) {
        let candidates = list.filter { !$0.isDownloaded && downloadProgress[$0.id] == nil }
        guard !candidates.isEmpty else {
            AppState.shared.showToast("Todo ya está descargado")
            return
        }
        guard TelegramService.shared.isReady else {
            AppState.shared.showToast("Conecta Telegram para descargar canciones", isError: true)
            return
        }
        for s in candidates { download(s) }
        if NetworkMonitor.shared.canStream {
            AppState.shared.showToast("Descargando \(songCountText(candidates.count))…")
        } else {
            AppState.shared.showToast("Se descargarán \(songCountText(candidates.count)) cuando te conectes a Wi‑Fi")
        }
    }

    func downloadAll() { download(library) }

    func cancelAllDownloads() {
        for id in pendingDownloads { downloadProgress[id] = nil }
        pendingDownloads.removeAll()
    }

    /// Volvió el Wi‑Fi (o permitiste los datos móviles): siguen las descargas en espera.
    func resumeDownloads() {
        waitingForNetworkNotice = false
        pumpDownloads()
    }

    private func pumpDownloads() {
        // Sin Wi‑Fi (y sin datos móviles permitidos) las descargas esperan en la fila.
        guard NetworkMonitor.shared.canStream else {
            if !pendingDownloads.isEmpty, activeDownloads == 0, !waitingForNetworkNotice {
                waitingForNetworkNotice = true
                AppState.shared.showToast("Las descargas siguen cuando te conectes a Wi‑Fi")
            }
            return
        }
        while !playbackLoading, activeDownloads < maxConcurrentDownloads, !pendingDownloads.isEmpty {
            let id = pendingDownloads.removeFirst()
            guard let s = song(id) else {
                downloadProgress[id] = nil
                continue
            }
            activeDownloads += 1
            Task {
                await self.performDownload(s)
                self.activeDownloads -= 1
                self.pumpDownloads()
            }
        }
    }

    private func performDownload(_ s: Song) async {
        do {
            let source = try await TelegramService.shared.fetchAudioFile(for: s, priority: 8) { progress in
                // Solo avisa cada 2 % para no redibujar la app con cada pedacito descargado.
                if let old = self.downloadProgress[s.id], progress - old >= 0.02 || progress >= 1 {
                    self.downloadProgress[s.id] = progress
                }
            }
            try saveOffline(songId: s.id, from: source)
        } catch {
            AppState.shared.showToast("No se pudo descargar «\(s.title)»: \(error.localizedDescription)", isError: true)
        }
        downloadProgress[s.id] = nil
    }

    /// Copia el archivo a "Música sin conexión" para escucharlo sin internet (y guarda su letra).
    func saveOffline(songId: String, from source: URL) throws {
        guard let s = song(songId) else { return }
        if s.isDownloaded, localURL(for: songId) != nil { return }
        let fm = FileManager.default
        var ext = (s.fileName as NSString).pathExtension.lowercased()
        if ext.isEmpty { ext = source.pathExtension.lowercased() }
        if ext.isEmpty { ext = Song.fileExtension(forMime: s.mimeType) }
        let serverId = abs(s.messageId) >> 20
        let base = Paths.sanitizeFileName("\(s.artist) - \(s.title)")
        let name = "\(base) (\(serverId)).\(ext)"
        Paths.ensure(Paths.offlineDir)
        let destination = Paths.offlineDir.appendingPathComponent(name)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.copyItem(at: source, to: destination)
        update(songId) { $0.localFileName = name }
        Task {
            await self.enrichMetadata(id: songId, url: destination)
            if UserDefaults.standard.bool(forKey: Pref.lyricsWithDownloads), let updated = self.song(songId) {
                await LyricsStore.shared.saveForOffline(updated)
            }
        }
    }

    func removeDownload(_ id: String) {
        guard let s = song(id), let name = s.localFileName else { return }
        try? FileManager.default.removeItem(at: Paths.offlineDir.appendingPathComponent(name))
        update(id) { $0.localFileName = nil }
    }

    func removeDownloads(_ ids: [String]) {
        for id in ids { removeDownload(id) }
    }

    func removeAllDownloads() {
        for s in songs where s.isDownloaded { removeDownload(s.id) }
    }

    func offlineSize() async -> Int64 {
        let url = Paths.offlineDir
        return await Task.detached(priority: .utility) { Paths.directorySize(url) }.value
    }

    /// Libera espacio: caché de Telegram, portadas que ya no se usan y letras de canciones sin descargar.
    func lighten() async -> Int64 {
        let before = await totalAppSize()
        await TelegramService.shared.clearTelegramCache()
        let keep = Set(songs.map(\.id)).union(playlists.compactMap(\.coverKey))
        let coversDir = Paths.coversDir
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            let files = (try? fm.contentsOfDirectory(at: coversDir, includingPropertiesForKeys: nil)) ?? []
            for file in files {
                let key = file.deletingPathExtension().lastPathComponent
                if !keep.contains(key) && !key.hasPrefix("chat-") { try? fm.removeItem(at: file) }
            }
        }.value
        let keepLyrics = Set(songs.filter { $0.isDownloaded || favorites.contains($0.id) }.map(\.id))
        LyricsStore.shared.deleteAll(except: keepLyrics)
        try? FileManager.default.removeItem(at: Paths.youtubeCacheFile)
        let after = await totalAppSize()
        return max(0, before - after)
    }

    /// Borra las portadas guardadas de canciones sin descargar (se vuelven a bajar cuando las veas).
    func clearCoverCache() async {
        let keep = Set(songs.filter { $0.isDownloaded }.map(\.id)).union(playlists.compactMap(\.coverKey))
        let coversDir = Paths.coversDir
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            let files = (try? fm.contentsOfDirectory(at: coversDir, includingPropertiesForKeys: nil)) ?? []
            for file in files {
                let key = file.deletingPathExtension().lastPathComponent
                if !keep.contains(key) { try? fm.removeItem(at: file) }
            }
        }.value
        for id in songs.filter({ !$0.isDownloaded && $0.hasCover }).map(\.id) {
            ArtworkCache.shared.forget(id)
        }
        var list = songs
        for i in list.indices where !list[i].isDownloaded { list[i].hasCover = false }
        songs = list
        scheduleSave()
    }

    func totalAppSize() async -> Int64 {
        let dirs = [Paths.offlineDir, Paths.coversDir, Paths.lyricsDir, Paths.tdlibFiles]
        let telegramCache = await TelegramService.shared.telegramCacheSize()
        let local = await Task.detached(priority: .utility) {
            dirs.dropLast().reduce(Int64(0)) { $0 + Paths.directorySize($1) }
        }.value
        return local + telegramCache
    }

    /// Lee las etiquetas del archivo (álbum, género, portada, duración real).
    private func enrichMetadata(id: String, url: URL) async {
        let asset = AVURLAsset(url: url)
        var title: String?
        var artist: String?
        var album: String?
        var genre: String?
        var artwork: Data?
        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                guard let key = item.commonKey else { continue }
                if key == .commonKeyTitle {
                    title = try? await item.load(.stringValue)
                } else if key == .commonKeyArtist {
                    artist = try? await item.load(.stringValue)
                } else if key == .commonKeyAlbumName {
                    album = try? await item.load(.stringValue)
                } else if key == .commonKeyArtwork {
                    artwork = try? await item.load(.dataValue)
                }
            }
        }
        if genre == nil, let all = try? await asset.load(.metadata) {
            let identifiers: [AVMetadataIdentifier] = [
                .id3MetadataContentType, .iTunesMetadataUserGenre, .quickTimeMetadataGenre,
            ]
            for identifier in identifiers {
                if let item = AVMetadataItem.metadataItems(from: all, filteredByIdentifier: identifier).first,
                   let value = try? await item.load(.stringValue), !value.trimmed.isEmpty {
                    genre = value
                    break
                }
            }
        }
        let duration = try? await asset.load(.duration)

        update(id) { s in
            if let album, !album.trimmed.isEmpty { s.album = album.trimmed }
            if s.title == Song.untitled, let title, !title.trimmed.isEmpty { s.title = title.trimmed }
            if s.artist == Song.unknownArtist, let artist, !artist.trimmed.isEmpty { s.artist = artist.trimmed }
            if let duration, duration.seconds.isFinite, duration.seconds > 0 { s.duration = duration.seconds }
            if let genre, let clean = LibraryStore.cleanGenre(genre) { s.genre = clean }
        }
        if let artwork, let image = UIImage(data: artwork) {
            ArtworkCache.shared.store(image.resized(maxSide: 900), for: id)
            update(id) { $0.hasCover = true }
        }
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

// MARK: - Chat predeterminado, «Agregar a biblioteca» y sincronización

extension LibraryStore {
    /// Chat donde «Agregar a biblioteca» manda los enlaces: el único que tienes o el que elegiste.
    var defaultChat: SourceChat? {
        if sources.count == 1 { return sources.first }
        let chosen = Int64(UserDefaults.standard.integer(forKey: Pref.defaultChat))
        return sources.first { $0.id == chosen }
    }

    var needsDefaultChoice: Bool { sources.count > 1 && defaultChat == nil }

    func setDefaultChat(_ chatId: Int64) {
        UserDefaults.standard.set(Int(chatId), forKey: Pref.defaultChat)
        objectWillChange.send()
        scheduleSave()
    }

    func syncSetSources(_ list: [SourceChat]) { sources = list }
    func syncSetFavorites(_ set: Set<String>) { favorites = set }
    func syncSetIgnored(_ set: Set<String>) { ignoredDuplicates = set }
    func syncSetPlaylists(_ list: [Playlist]) { playlists = list }

    /// Géneros que cambiaste en otro dispositivo (en un solo paso).
    func syncSetGenres(_ changes: [String: String?]) {
        var list = songs
        var changed = false
        for (id, genre) in changes {
            guard let i = index[id], list.indices.contains(i), list[i].genre != genre else { continue }
            list[i].genre = genre
            changed = true
        }
        if changed { songs = list }
    }

    /// Reproducciones sumadas de todos tus dispositivos. Devuelve true si algo cambió.
    @discardableResult
    func syncApplyStats(totals: [String: (count: Int, last: Int)], plays newPlays: [PlayEvent], recent newRecent: [String]) -> Bool {
        var list = songs
        var changed = false
        for i in list.indices {
            let total = totals[list[i].id]
            let count = total?.count ?? 0
            let lastSec = total?.last ?? 0
            if list[i].playCount != count {
                list[i].playCount = count
                changed = true
            }
            let current = Int((list[i].lastPlayed?.timeIntervalSince1970 ?? 0).rounded(.down))
            if current != lastSec {
                list[i].lastPlayed = lastSec > 0 ? Date(timeIntervalSince1970: TimeInterval(lastSec)) : nil
                changed = true
            }
        }
        if changed { songs = list }
        if newPlays.count != plays.count { changed = true }
        plays = newPlays
        if !newRecent.isEmpty { recent = newRecent }
        return changed
    }

    func syncEnsureFavoritesPlaylist() {
        if !favorites.isEmpty && favoritesPlaylist == nil { ensureFavoritesPlaylistForSync() }
    }

    func syncSetPlaylistSongs(_ id: UUID, _ songIds: [String]) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].songIds = songIds
        playlists[i].updatedAt = Date()
        scheduleSave()
    }

    func syncCommit() {
        rebuildIndex()
        objectWillChange.send()
        scheduleSave()
    }
}

