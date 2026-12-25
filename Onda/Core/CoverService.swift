import Foundation
import ImageIO
import UIKit

/// Imágenes de internet (portadas) guardadas en el iPhone para no volver a bajarlas.
final class RemoteImageCache: @unchecked Sendable {
    static let shared = RemoteImageCache()

    private let memory = NSCache<NSString, UIImage>()
    private let directory: URL

    private init() {
        memory.countLimit = 400
        memory.totalCostLimit = 60 * 1024 * 1024
        directory = Paths.caches.appendingPathComponent("imagenes", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func fileURL(for url: URL) -> URL {
        directory.appendingPathComponent(ondaHash(Data(url.absoluteString.utf8)) + ".img")
    }

    func cached(_ url: URL) -> UIImage? { memory.object(forKey: url.absoluteString as NSString) }

    private let flights = Flights()

    private actor Flights {
        private var running: [URL: Task<UIImage?, Never>] = [:]

        func run(_ url: URL, _ work: @escaping @Sendable () async -> UIImage?) async -> UIImage? {
            if let task = running[url] { return await task.value }
            let task = Task { await work() }
            running[url] = task
            let image = await task.value
            running[url] = nil
            return image
        }
    }

    private func remember(_ image: UIImage, _ url: URL) -> UIImage {
        let ready = image.preparingForDisplay() ?? image
        let cost = Int(ready.size.width * ready.size.height * ready.scale * ready.scale) * 4
        memory.setObject(ready, forKey: url.absoluteString as NSString, cost: cost)
        return ready
    }

    func image(for url: URL) async -> UIImage? {
        if let hit = cached(url) { return hit }
        return await flights.run(url) { await self.fetch(url) }
    }

    private func fetch(_ url: URL) async -> UIImage? {
        let file = fileURL(for: url)
        if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
            return remember(image, url)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
              let image = UIImage(data: result.0) else { return nil }
        try? result.0.write(to: file, options: .atomic)
        return remember(image, url)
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
    private var inFlight = Set<String>()
    private var active = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var lastStart = Date.distantPast
    private var pausedUntil = Date.distantPast
    private var cancel = false
    private var saveTask: Task<Void, Never>?
    private var bulkSongs: [Song] = []
    private var bulkNext = 0

    private var fileURL: URL { Paths.support.appendingPathComponent("portadas.json") }
    var auto: Bool { UserDefaults.standard.bool(forKey: Pref.coversAuto) }
    var improvedCount: Int { registry.values.filter { $0["s"] == 1 }.count }

    private init() {
        if let data = try? Data(contentsOf: fileURL), let saved = try? JSONDecoder().decode([String: [String: Double]].self, from: data) {
            registry = saved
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
        }
    }

    private func shouldTry(_ song: Song) -> Bool {
        guard song.remote?.artwork != nil || (song.artist != Song.unknownArtist && !song.title.trimmed.isEmpty) else { return false }
        if let entry = registry[song.id], let status = entry["s"] {
            if status == 0 || status == 1 { return false }
            if status == 2, Date().timeIntervalSince1970 - (entry["t"] ?? 0) < 14 * 86400 { return false }
        }
        return true
    }

    /// Para una portada que se ve en pantalla: busca una mejor si hace falta. Devuelve la nueva o nil.
    func improve(_ song: Song, force: Bool = false) async -> UIImage? {
        guard force || auto, shouldTry(song), !inFlight.contains(song.id) else { return nil }
        inFlight.insert(song.id)
        defer { inFlight.remove(song.id) }
        if song.hasCover, ArtworkCache.shared.hasFile(song.id), Self.isLarge(ArtworkCache.shared.diskURL(song.id)) {
            mark(song.id, 0)
            return nil
        }
        guard await acquire(bulk: force) else { return nil }
        defer { release() }
        guard let url = await findCoverURL(song) else {
            mark(song.id, 2)
            return nil
        }
        guard let result = try? await URLSession.shared.data(from: url), result.0.count > 2000, let image = UIImage(data: result.0) else {
            return nil
        }
        ArtworkCache.shared.store(image, for: song.id)
        LibraryStore.shared.markHasCover(song.id)
        mark(song.id, 1)
        return ArtworkCache.shared.cached(song.id) ?? image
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

    private func acquire(bulk: Bool) async -> Bool {
        if !bulk && waiting.count > 24 { return false }
        if active >= 3 {
            await withCheckedContinuation { continuation in waiting.append(continuation) }
        }
        active += 1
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
        if !waiting.isEmpty { waiting.removeFirst().resume() }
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
        if let art = song.remote?.artwork, let url = URL(string: art) { return url }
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
        let region = (Locale.current.region?.identifier ?? "MX").lowercased()
        components?.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(title)"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "6"),
            URLQueryItem(name: "country", value: region),
        ]
        if let url = components?.url, let result = try? await URLSession.shared.data(from: url),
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
        var components = URLComponents(string: "https://api.deezer.com/search")
        components?.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: "6")]
        guard let url = components?.url else { return [] }
        for _ in 0..<2 {
            guard let result = try? await URLSession.shared.data(from: url),
                  let reply = try? JSONDecoder().decode(DZReply.self, from: result.0) else { return [] }
            guard reply.error?.code == 4 else { return reply.data ?? [] }
            // Demasiadas búsquedas seguidas: espera y vuelve a intentar.
            pausedUntil = Date().addingTimeInterval(6)
            try? await Task.sleep(nanoseconds: 6_000_000_000)
        }
        return []
    }
}

private struct DZReply: Decodable {
    struct Failure: Decodable { let code: Int? }
    let data: [DZTrack]?
    let error: Failure?
}

private struct DZTrack: Decodable {
    struct Artist: Decodable { let name: String }
    struct Album: Decodable {
        let cover_medium: String?
        let cover_big: String?
    }
    let title: String
    let title_short: String?
    let artist: Artist?
    let album: Album?
}
