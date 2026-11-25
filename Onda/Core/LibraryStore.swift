import Foundation
import AVFoundation
import UIKit
import SwiftUI

private struct LibraryFile: Codable {
    var songs: [Song]
    var playlists: [Playlist]
    var sources: [SourceChat]
    var recent: [String]
}

/// Biblioteca local: canciones, playlists, chats de origen y descargas sin conexión.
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

    private var index: [String: Int] = [:]
    private var saveTask: Task<Void, Never>?
    private var pendingDownloads: [String] = []
    private var activeDownloads = 0
    private let maxConcurrentDownloads = 2

    private init() {
        UserDefaults.standard.register(defaults: [
            "settings.autoSync": true,
            "settings.saveOnPlay": false,
        ])
        load()
    }

    // MARK: - Persistencia

    private func load() {
        guard let data = try? Data(contentsOf: Paths.libraryFile),
              let file = try? JSONDecoder().decode(LibraryFile.self, from: data) else { return }
        var loaded = file.songs
        // Verifica que las descargas sigan en el iPhone.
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
        sources = file.sources
        recent = file.recent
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
        let snapshot = LibraryFile(songs: songs, playlists: playlists, sources: sources, recent: recent)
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
    }

    // MARK: - Consultas

    func song(_ id: String) -> Song? {
        guard let i = index[id], songs.indices.contains(i) else { return nil }
        return songs[i]
    }

    var recentlyAdded: [Song] { songs.sorted { $0.dateAdded > $1.dateAdded } }

    var recentlyPlayed: [Song] { recent.compactMap { song($0) } }

    var downloadedSongs: [Song] { songs.filter { $0.isDownloaded }.sorted { $0.dateAdded > $1.dateAdded } }

    var mostPlayed: [Song] {
        songs.filter { $0.playCount > 0 }.sorted { $0.playCount > $1.playCount }
    }

    var artists: [ArtistGroup] {
        Dictionary(grouping: songs, by: { $0.artist })
            .map { ArtistGroup(name: $0.key, songs: SongSort.title.sort($0.value)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var albums: [AlbumGroup] {
        let withAlbum = songs.filter { ($0.album?.trimmed.isEmpty == false) }
        return Dictionary(grouping: withAlbum, by: { $0.album ?? "" })
            .map { (entry) -> AlbumGroup in
                let list = entry.value
                let counts = Dictionary(grouping: list, by: { $0.artist }).mapValues { $0.count }
                let artist = counts.max(by: { $0.value < $1.value })?.key ?? Song.unknownArtist
                return AlbumGroup(name: entry.key, artist: artist, songs: SongSort.title.sort(list))
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func songs(in playlist: Playlist) -> [Song] {
        playlist.songIds.compactMap { song($0) }
    }

    func songs(fromChat chatId: Int64) -> [Song] {
        songs.filter { $0.chatId == chatId }.sorted { $0.dateAdded > $1.dateAdded }
    }

    func countBySource() -> [Int64: Int] {
        var counts: [Int64: Int] = [:]
        for s in songs { counts[s.chatId, default: 0] += 1 }
        return counts
    }

    // MARK: - Sincronización

    /// Agrega canciones nuevas y actualiza las existentes. Devuelve cuántas fueron nuevas.
    @discardableResult
    func merge(_ incoming: [Song]) -> Int {
        var list = songs
        var idx = index
        var added = 0
        for s in incoming {
            if let i = idx[s.id] {
                var existing = list[i]
                existing.fileId = s.fileId
                existing.thumbFileId = s.thumbFileId
                existing.size = s.size
                existing.sourceTitle = s.sourceTitle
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
                added += 1
            }
        }
        songs = list
        scheduleSave()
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
        scheduleSave()
    }

    private func update(_ id: String, _ change: (inout Song) -> Void) {
        guard let i = index[id], songs.indices.contains(i) else { return }
        var copy = songs[i]
        change(&copy)
        songs[i] = copy
        scheduleSave()
    }

    func removeSong(_ id: String) {
        removeDownload(id)
        ArtworkCache.shared.remove(id)
        songs.removeAll { $0.id == id }
        for i in playlists.indices { playlists[i].songIds.removeAll { $0 == id } }
        recent.removeAll { $0 == id }
        scheduleSave()
    }

    // MARK: - Chats de origen

    func isSource(_ chatId: Int64) -> Bool { sources.contains { $0.id == chatId } }

    func addSource(_ chat: TGChat) {
        guard !isSource(chat.id) else { return }
        sources.append(SourceChat(id: chat.id, title: chat.title, kind: chat.kind))
        scheduleSave()
    }

    func removeSource(_ chatId: Int64, removeSongs: Bool) {
        sources.removeAll { $0.id == chatId }
        if removeSongs {
            let ids = songs.filter { $0.chatId == chatId && !$0.isDownloaded }.map(\.id)
            let idSet = Set(ids)
            songs.removeAll { idSet.contains($0.id) }
            for i in playlists.indices { playlists[i].songIds.removeAll { idSet.contains($0) } }
            recent.removeAll { idSet.contains($0) }
        }
        scheduleSave()
    }

    func toggleSource(_ chat: TGChat) {
        if isSource(chat.id) { removeSource(chat.id, removeSongs: false) } else { addSource(chat) }
    }

    // MARK: - Playlists

    @discardableResult
    func createPlaylist(name: String, details: String = "", songIds: [String] = []) -> Playlist {
        let now = Date()
        let playlist = Playlist(id: UUID(), name: name.trimmed, details: details.trimmed, songIds: uniqued(songIds), createdAt: now, updatedAt: now)
        playlists.insert(playlist, at: 0)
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

    func deletePlaylist(_ id: UUID) {
        playlists.removeAll { $0.id == id }
        scheduleSave()
    }

    func deletePlaylists(at offsets: IndexSet) {
        playlists.remove(atOffsets: offsets)
        scheduleSave()
    }

    /// Agrega canciones a una playlist, sin duplicados. Devuelve cuántas se agregaron.
    @discardableResult
    func addSongs(_ ids: [String], to playlistId: UUID) -> Int {
        guard let i = playlists.firstIndex(where: { $0.id == playlistId }) else { return 0 }
        let existing = Set(playlists[i].songIds)
        let toAdd = uniqued(ids).filter { !existing.contains($0) }
        playlists[i].songIds.append(contentsOf: toAdd)
        playlists[i].updatedAt = Date()
        scheduleSave()
        return toAdd.count
    }

    func removeFromPlaylist(_ playlistId: UUID, at offsets: IndexSet) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        // Los índices se refieren a las canciones visibles (las que existen en la biblioteca).
        let visibleIds = songs(in: playlists[i]).map(\.id)
        let toRemove = Set(offsets.compactMap { visibleIds.indices.contains($0) ? visibleIds[$0] : nil })
        playlists[i].songIds.removeAll { toRemove.contains($0) }
        playlists[i].updatedAt = Date()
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
        AppState.shared.showToast("Descargando \(songCountText(candidates.count))…")
    }

    func downloadAll() { download(songs) }

    func cancelAllDownloads() {
        for id in pendingDownloads { downloadProgress[id] = nil }
        pendingDownloads.removeAll()
    }

    private func pumpDownloads() {
        while activeDownloads < maxConcurrentDownloads, !pendingDownloads.isEmpty {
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
            let source = try await TelegramService.shared.fetchAudioFile(for: s) { progress in
                if self.downloadProgress[s.id] != nil { self.downloadProgress[s.id] = progress }
            }
            try saveOffline(songId: s.id, from: source)
        } catch {
            AppState.shared.showToast("No se pudo descargar «\(s.title)»: \(error.localizedDescription)", isError: true)
        }
        downloadProgress[s.id] = nil
    }

    /// Copia el archivo a "Música sin conexión" para escucharlo sin internet.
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
        Task { await self.enrichMetadata(id: songId, url: destination) }
    }

    func removeDownload(_ id: String) {
        guard let s = song(id), let name = s.localFileName else { return }
        try? FileManager.default.removeItem(at: Paths.offlineDir.appendingPathComponent(name))
        update(id) { $0.localFileName = nil }
    }

    func removeAllDownloads() {
        for s in songs where s.isDownloaded { removeDownload(s.id) }
    }

    func offlineSize() async -> Int64 {
        let url = Paths.offlineDir
        return await Task.detached(priority: .utility) { Paths.directorySize(url) }.value
    }

    /// Lee las etiquetas del archivo (álbum, portada, duración real).
    private func enrichMetadata(id: String, url: URL) async {
        let asset = AVURLAsset(url: url)
        var title: String?
        var artist: String?
        var album: String?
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
        let duration = try? await asset.load(.duration)

        update(id) { s in
            if let album, !album.trimmed.isEmpty { s.album = album.trimmed }
            if s.title == Song.untitled, let title, !title.trimmed.isEmpty { s.title = title.trimmed }
            if s.artist == Song.unknownArtist, let artist, !artist.trimmed.isEmpty { s.artist = artist.trimmed }
            if let duration, duration.seconds.isFinite, duration.seconds > 0 { s.duration = duration.seconds }
        }
        if let artwork, let image = UIImage(data: artwork) {
            ArtworkCache.shared.store(image, for: id)
            update(id) { $0.hasCover = true }
        }
    }
}
