import Foundation
import WidgetKit

/// Qué se puede borrar sin perder nada y cuánto ocupa cada parte de la app.
@MainActor
enum Cleanup {
    static let unheardDays = 30

    /// Descargas que no suenan hace tiempo. No entran las favoritas, la que está sonando
    /// ni las que no están en tus chats (no se podrían volver a bajar).
    static func unheardSongs() -> [(song: Song, size: Int64)] {
        let store = LibraryStore.shared
        let limit = Date().addingTimeInterval(-Double(unheardDays) * 86_400)
        let playing = AudioPlayer.shared.current?.id
        return store.songs.compactMap { song -> (Song, Int64)? in
            guard song.isDownloaded, song.chatId != 0, song.id != playing, !store.isFavorite(song.id),
                  song.playCount == 0 || (song.lastPlayed ?? .distantPast) < limit,
                  let url = store.localURL(for: song.id),
                  let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize else { return nil }
            return (song, Int64(size))
        }
        .sorted { $0.1 > $1.1 }
    }

    /// Portadas de canciones y playlists que ya no existen.
    static func unusedCovers() async -> (files: [URL], size: Int64) {
        let store = LibraryStore.shared
        guard !store.songs.isEmpty else { return ([], 0) }
        let keep = Set(store.songs.map(\.id)).union(store.playlists.compactMap(\.coverKey))
        let folder = Paths.coversDir
        return await Task.detached(priority: .utility) {
            var files: [URL] = []
            var size: Int64 = 0
            let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            for file in all {
                let key = file.deletingPathExtension().lastPathComponent
                guard !keep.contains(key), !key.hasPrefix("chat-") else { continue }
                files.append(file)
                size += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            }
            return (files, size)
        }.value
    }

    static func measure() async -> StorageInfo {
        var info = StorageInfo()
        info.telegram = await TelegramService.shared.telegramCacheSize()
        info.lyrics = await LyricsStore.shared.totalSize()
        let music = Paths.offlineDir
        let covers = Paths.coversDir
        let images = Paths.caches.appendingPathComponent("imagenes", isDirectory: true)
        let database = Paths.tdlibDatabase
        let bundle = Bundle.main.bundleURL
        let sizes = await Task.detached(priority: .utility) {
            (Paths.directorySize(music),
             Paths.directorySize(covers) + Paths.directorySize(images),
             Paths.directorySize(bundle) + Paths.directorySize(database))
        }.value
        (info.music, info.covers, info.app) = sizes
        let unheard = unheardSongs().reduce(Int64(0)) { $0 + $1.size }
        let unused = await unusedCovers().size
        info.freeable = unheard + unused + info.telegram
        return info
    }

    /// Guarda las cifras para los widgets y los vuelve a dibujar si cambiaron.
    static func updateWidgets() async {
        let info = await measure()
        guard info != WidgetStore.loadStorage() else { return }
        WidgetStore.saveStorage(info)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.storageSmallKind)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.storagePanelKind)
    }
}
