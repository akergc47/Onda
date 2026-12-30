import Foundation
import ImageIO
import UIKit

/// Imágenes de internet (Descubrir, YouTube, playlists) guardadas en el iPhone para no volver a bajarlas.
final class RemoteImageCache: @unchecked Sendable {
    static let shared = RemoteImageCache()

    private let memory = NSCache<NSString, UIImage>()
    private let directory: URL

    private init() {
        memory.countLimit = 200
        directory = Paths.caches.appendingPathComponent("imagenes", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func fileURL(for url: URL) -> URL {
        directory.appendingPathComponent(ondaHash(Data(url.absoluteString.utf8)) + ".img")
    }

    func cached(_ url: URL) -> UIImage? { memory.object(forKey: url.absoluteString as NSString) }

    func image(for url: URL) async -> UIImage? {
        if let hit = cached(url) { return hit }
        let file = fileURL(for: url)
        if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
            memory.setObject(image, forKey: url.absoluteString as NSString)
            return image
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        guard let result = try? await URLSession.onda.data(for: request),
              (result.1 as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
              let image = UIImage(data: result.0) else { return nil }
        try? result.0.write(to: file, options: .atomic)
        memory.setObject(image, forKey: url.absoluteString as NSString)
        return image
    }

    /// Imagen ya guardada en el iPhone, sin usar internet.
    func stored(_ url: URL) -> UIImage? {
        if let hit = cached(url) { return hit }
        return (try? Data(contentsOf: fileURL(for: url))).flatMap { UIImage(data: $0) }
    }

    var size: Int64 { Paths.directorySize(directory) }

    func clear() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Si pasa de 120 MB, borra las más viejas.
    func prune(maxBytes: Int64 = 120 * 1024 * 1024) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { return }
        var entries: [(url: URL, date: Date, size: Int64)] = files.compactMap { url in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return (url, values?.contentModificationDate ?? .distantPast, Int64(values?.fileSize ?? 0))
        }
        var total = entries.reduce(0) { $0 + $1.size }
        guard total > maxBytes else { return }
        entries.sort { $0.date < $1.date }
        for entry in entries {
            if total <= maxBytes * 8 / 10 { break }
            try? fm.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}

/// Portadas de tu biblioteca: si una canción no tiene portada (o es muy chica), busca una buena en internet.
/// Se guardan en 640 px JPEG: nítidas en el reproductor y ligeras (~50 KB).
@MainActor
final class CoverService: ObservableObject {
    static let shared = CoverService()

    @Published private(set) var bulkRunning = false
    @Published private(set) var bulkDone = 0
    @Published private(set) var bulkTotal = 0
    @Published private(set) var bulkFound = 0

    private var registry: [String: [String: Double]] = [:]   // id → ["s": 0 ok / 1 hq / 2 ninguna, "t": fecha]
    private var inFlight: [String: Task<UIImage?, Never>] = [:]   // clave de álbum (o id de canción)
    private var urlOwners: [String: String] = [:]                 // dirección ya bajada → canción que la guarda
    private var albumKeys: [String: String] = [:]                 // id → clave de álbum
    private var albumIndex: (revision: Int, songs: [String: [String]])?
    private var active = 0
    private var waiting: [(key: String, continuation: CheckedContinuation<Void, Never>)] = []
    private var urgent = Set<String>()
    private var lastStart = Date.distantPast
    private var pausedUntil = Date.distantPast
    private var cancel = false
    private var saveTask: Task<Void, Never>?
    private var bulkSongs: [Song] = []
    private var bulkNext = 0

    private var fileURL: URL { Paths.support.appendingPathComponent("portadas.json") }
    private var urlsFile: URL { Paths.support.appendingPathComponent("portadas-url.json") }
    var auto: Bool { UserDefaults.standard.bool(forKey: Pref.coversAuto) }
    var improvedCount: Int { registry.values.filter { $0["s"] == 1 }.count }

    private init() {
        if let data = try? Data(contentsOf: fileURL), let saved = try? JSONDecoder().decode([String: [String: Double]].self, from: data) {
            registry = saved
        }
        if let data = try? Data(contentsOf: urlsFile), let saved = try? JSONDecoder().decode([String: String].self, from: data) {
            urlOwners = saved
        }
        Task.detached(priority: .background) { RemoteImageCache.shared.prune() }
    }

    private func mark(_ id: String, _ status: Double) {
        registry[id] = ["s": status, "t": Date().timeIntervalSince1970]
        scheduleSave()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, let data = try? JSONEncoder().encode(self.registry) else { return }
            try? data.write(to: self.fileURL, options: .atomic)
            if let urls = try? JSONEncoder().encode(self.urlOwners) {
                try? urls.write(to: self.urlsFile, options: .atomic)
            }
        }
    }

    private func shouldTry(_ song: Song) -> Bool {
        guard song.artist != Song.unknownArtist, !song.title.trimmed.isEmpty else { return false }
        if let entry = registry[song.id], let status = entry["s"] {
            // Si la portada se borró del iPhone, se vuelve a buscar.
            if status == 0 || status == 1 { return !ArtworkCache.shared.hasFile(song.id) }
            if status == 2, Date().timeIntervalSince1970 - (entry["t"] ?? 0) < 14 * 86400 { return false }
        }
        return true
    }

    /// Para una portada que se ve en pantalla: busca una mejor si hace falta. Devuelve la nueva o nil.
    /// `priority` es para lo que se está reproduciendo: pasa por delante de todas las demás.
    func improve(_ song: Song, force: Bool = false, priority: Bool = false) async -> UIImage? {
        if let stored = await reuseStored(song) { return stored }
        let key = albumKey(song) ?? song.id
        // Si ya se está buscando la de este álbum, se espera esa en vez de bajarla otra vez.
        while let running = inFlight[key] {
            if priority { jump(key) }
            let image = await running.value
            if let stored = await reuseStored(song) { return stored }
            if image != nil, ArtworkCache.shared.hasFile(song.id) { return ArtworkCache.shared.cached(song.id) }
        }
        guard force || auto, shouldTry(song), NetworkMonitor.shared.canStream else { return nil }
        let task = Task { () -> UIImage? in
            let image = await self.fetch(song, key: key, force: force, priority: priority)
            self.inFlight[key] = nil
            return image
        }
        inFlight[key] = task
        return await task.value
    }

    private func fetch(_ song: Song, key: String, force: Bool, priority: Bool) async -> UIImage? {
        if ArtworkCache.shared.hasFile(song.id), Self.isLarge(ArtworkCache.shared.diskURL(song.id)) {
            mark(song.id, 0)
            return nil
        }
        guard await acquire(key, bulk: force, priority: priority) else { return nil }
        defer { release() }
        guard let url = await findCoverURL(song) else {
            mark(song.id, 2)
            return nil
        }
        // La misma imagen ya está en el iPhone (de otra canción o de Descubrir): no se vuelve a bajar.
        if let owner = urlOwners[url.absoluteString], copyCover(from: owner, to: song.id) {
            return await applied(song.id, status: 1)
        }
        var image = RemoteImageCache.shared.stored(url)
        if image == nil, let result = try? await URLSession.onda.data(from: url), result.0.count > 2000 {
            image = UIImage(data: result.0)
        }
        guard let image else { return nil }
        ArtworkCache.shared.store(image, for: song.id)
        urlOwners[url.absoluteString] = song.id
        return await applied(song.id, status: 1) ?? image
    }

    /// Aplica una portada que ya está guardada: la de la propia canción o la de otra del mismo álbum.
    /// Devuelve nil si no había nada nuevo que poner.
    func reuseStored(_ song: Song) async -> UIImage? {
        let cache = ArtworkCache.shared
        let hasOwn = cache.hasFile(song.id)
        if hasOwn, Self.isLarge(cache.diskURL(song.id)) {
            guard LibraryStore.shared.song(song.id)?.hasCover == false else { return nil }
            return await applied(song.id, status: 0)
        }
        if let key = albumKey(song), let donor = songsByAlbum()[key]?.first(where: {
            $0 != song.id && cache.hasFile($0) && Self.isLarge(cache.diskURL($0))
        }), copyCover(from: donor, to: song.id) {
            return await applied(song.id, status: 1)
        }
        if hasOwn, LibraryStore.shared.song(song.id)?.hasCover == false {
            LibraryStore.shared.markHasCover(song.id)
            return await cache.load(song.id)
        }
        return nil
    }

    private func applied(_ id: String, status: Double) async -> UIImage? {
        LibraryStore.shared.markHasCover(id)
        mark(id, status)
        return await ArtworkCache.shared.load(id)
    }

    private func copyCover(from donor: String, to id: String) -> Bool {
        let cache = ArtworkCache.shared
        guard donor != id, cache.hasFile(donor) else { return false }
        Paths.ensure(Paths.coversDir)
        let source = cache.diskURL(donor)
        let destination = cache.diskURL(id)
        try? FileManager.default.removeItem(at: destination)
        // Enlace al mismo archivo: no ocupa espacio dos veces.
        if (try? FileManager.default.linkItem(at: source, to: destination)) == nil,
           (try? FileManager.default.copyItem(at: source, to: destination)) == nil { return false }
        cache.forget(id)
        return true
    }

    /// Mismo artista y mismo álbum = misma portada. Sin álbum, mismo artista y título.
    private func albumKey(_ song: Song) -> String? {
        if let key = albumKeys[song.id] { return key.isEmpty ? nil : key }
        var key = ""
        if song.artist != Song.unknownArtist {
            let artist = matchKey(song.artistList.first ?? song.artist)
            let album = matchKey(song.album ?? "")
            let title = matchKey(song.title)
            if !artist.isEmpty, !album.isEmpty {
                key = "a|\(artist)|\(album)"
            } else if !artist.isEmpty, !title.isEmpty, song.title != Song.untitled {
                key = "t|\(artist)|\(title)"
            }
        }
        albumKeys[song.id] = key
        return key.isEmpty ? nil : key
    }

    private func songsByAlbum() -> [String: [String]] {
        let revision = LibraryStore.shared.revision
        if let index = albumIndex, index.revision == revision { return index.songs }
        var songs: [String: [String]] = [:]
        for song in LibraryStore.shared.library {
            if let key = albumKey(song) { songs[key, default: []].append(song.id) }
        }
        albumIndex = (revision, songs)
        return songs
    }

    // MARK: Descarga de todas las portadas

    func downloadAll() async {
        guard !bulkRunning else { return }
        bulkRunning = true
        cancel = false
        bulkSongs = LibraryStore.shared.library
        bulkNext = 0
        bulkTotal = bulkSongs.count
        bulkDone = 0
        bulkFound = 0
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<3 {
                group.addTask { @MainActor in
                    while !self.cancel, self.bulkNext < self.bulkSongs.count {
                        let song = self.bulkSongs[self.bulkNext]
                        self.bulkNext += 1
                        if await self.improve(song, force: true) != nil {
                            self.bulkFound += 1
                        } else if !song.hasCover, song.thumbFileId != nil, TelegramService.shared.isReady,
                                  await TelegramService.shared.fetchCover(for: song) != nil {
                            self.bulkFound += 1
                        }
                        self.bulkDone += 1
                    }
                }
            }
        }
        bulkRunning = false
        bulkSongs = []
        AppState.shared.showToast(cancel ? "Se detuvo la descarga de portadas" : (bulkFound > 0 ? "Listo: \(bulkFound) portadas nuevas o mejores" : "Tus portadas ya estaban al día"))
    }

    func cancelBulk() { cancel = true }

    /// Vuelve a buscar las que antes no se encontraron.
    func retryMissing() {
        registry = registry.filter { $0.value["s"] != 2 }
        scheduleSave()
    }

    // MARK: Turnos (máximo 3 a la vez y sin saturar a Deezer)

    private func acquire(_ key: String, bulk: Bool, priority: Bool) async -> Bool {
        if priority {
            active += 1
            return true
        }
        if !bulk && waiting.count > 24 { return false }
        if active >= 3 {
            await withCheckedContinuation { continuation in waiting.append((key, continuation)) }
        }
        active += 1
        if urgent.remove(key) != nil { return true }
        let now = Date()
        var start = max(lastStart.addingTimeInterval(0.18), now)
        if pausedUntil > start { start = pausedUntil }
        lastStart = start
        let wait = start.timeIntervalSince(now)
        if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        return true
    }

    private func release() {
        active -= 1
        if active < 3, !waiting.isEmpty { waiting.removeFirst().continuation.resume() }
    }

    /// Lo que empezó a sonar deja de hacer fila.
    private func jump(_ key: String) {
        guard let i = waiting.firstIndex(where: { $0.key == key }) else { return }
        urgent.insert(key)
        waiting.remove(at: i).continuation.resume()
    }

    private nonisolated static func isLarge(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return false }
        return min(width, height) >= 480
    }

    // MARK: Búsqueda de la portada

    private func findCoverURL(_ song: Song) async -> URL? {
        let artist = song.artistList.first ?? song.artist
        let title = song.title.replacingOccurrences(of: #"\s*[\(\[].*?[\)\]]"#, with: "", options: .regularExpression).trimmed
        guard !title.isEmpty else { return nil }
        let wantedTitle = matchKey(title)
        let wantedArtist = matchKey(artist)
        func same(_ t: String, _ a: String) -> Bool {
            let kt = matchKey(t)
            let ka = matchKey(a)
            let titleOk = kt == wantedTitle || (wantedTitle.count >= 4 && (kt.contains(wantedTitle) || wantedTitle.contains(kt)))
            let artistOk = wantedArtist.isEmpty || ka.contains(wantedArtist) || (ka.count >= 3 && wantedArtist.contains(ka))
            return titleOk && artistOk
        }
        for query in ["artist:\"\(artist)\" track:\"\(title)\"", "\(artist) \(title)"] {
            for track in await deezerSearch(query) {
                guard let cover = track.album?.cover_big ?? track.album?.cover_medium,
                      same(track.title_short ?? track.title, track.artist?.name ?? "") else { continue }
                let light = cover.replacingOccurrences(of: #"/\d+x\d+-000000-\d+-0-0\.jpg"#, with: "/640x640-000000-72-0-0.jpg", options: .regularExpression)
                return URL(string: light)
            }
        }
        var components = URLComponents(string: "https://itunes.apple.com/search")
        let region = (UserDefaults.standard.string(forKey: Pref.ytRegion) ?? "MX").lowercased()
        components?.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(title)"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "6"),
            URLQueryItem(name: "country", value: region),
        ]
        if let url = components?.url, let result = try? await URLSession.onda.data(from: url),
           let json = try? JSONSerialization.jsonObject(with: result.0) as? [String: Any] {
            for case let item as [String: Any] in json["results"] as? [Any] ?? [] {
                guard let art = item["artworkUrl100"] as? String,
                      same(item["trackName"] as? String ?? "", item["artistName"] as? String ?? "") else { continue }
                return URL(string: art.replacingOccurrences(of: "100x100bb", with: "640x640bb"))
            }
        }
        return nil
    }

    private func deezerSearch(_ query: String) async -> [DZTrack] {
        for _ in 0..<2 {
            do {
                return try await DiscoverService.deezerList(path: "/search", items: [URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: "6")])
            } catch {
                guard error.localizedDescription.contains("Demasiadas") else { return [] }
                pausedUntil = Date().addingTimeInterval(6)
                try? await Task.sleep(nanoseconds: 6_000_000_000)
            }
        }
        return []
    }
}
