import Foundation

struct LyricLine: Identifiable, Hashable {
    let id: Int
    let time: Double
    let text: String
}

struct Lyrics: Equatable {
    var lines: [LyricLine]       // con tiempo (sincronizadas)
    var plain: String            // texto completo
    var isInstrumental: Bool = false

    var isSynced: Bool { !lines.isEmpty }

    /// Índice de la línea que suena en este momento.
    func currentIndex(at time: Double) -> Int? {
        guard !lines.isEmpty else { return nil }
        var low = 0
        var high = lines.count - 1
        var result: Int?
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].time <= time {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }
}

/// Lo que se guarda en disco (comprimido para que pese poco).
private struct StoredLyrics: Codable {
    var s: String?   // letra sincronizada en formato LRC
    var p: String?   // letra simple (solo si no hay sincronizada)
    var i: Bool?     // instrumental
}

private struct LRCLibTrack: Decodable {
    let duration: Double?
    let instrumental: Bool?
    let plainLyrics: String?
    let syncedLyrics: String?
}

/// Letras sincronizadas: se buscan en LRCLIB (base de datos abierta) y se guardan junto con las descargas.
@MainActor
final class LyricsStore: ObservableObject {
    static let shared = LyricsStore()

    /// Canciones con letra guardada en el iPhone.
    @Published private(set) var storedIds: Set<String> = []

    private var memory: [String: Lyrics] = [:]
    private var notFound: Set<String> = []
    private var inFlight: [String: Task<FetchResult, Never>] = [:]

    private enum FetchResult {
        case found(StoredLyrics)
        case notFound
        case failed
    }

    private init() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(atPath: Paths.lyricsDir.path)) ?? []
        var ids = Set<String>()
        for name in files where name.hasSuffix(".lrcz") {
            ids.insert(String(name.dropLast(5)))
        }
        storedIds = ids
    }

    private func fileURL(_ id: String) -> URL { Paths.lyricsDir.appendingPathComponent("\(id).lrcz") }
    private func markerURL(_ id: String) -> URL { Paths.lyricsDir.appendingPathComponent("\(id).none") }

    func hasStored(_ id: String) -> Bool { storedIds.contains(id) }

    // MARK: - Obtener letras

    func lyrics(for song: Song) async -> Lyrics? {
        if let cached = memory[song.id] { return cached }
        if let stored = readStored(song.id) {
            let lyrics = makeLyrics(stored)
            memory[song.id] = lyrics
            return lyrics
        }
        if notFound.contains(song.id) || FileManager.default.fileExists(atPath: markerURL(song.id).path) {
            return nil
        }
        switch await fetch(song) {
        case .found(let stored):
            let lyrics = makeLyrics(stored)
            memory[song.id] = lyrics
            if song.isDownloaded && UserDefaults.standard.bool(forKey: Pref.lyricsWithDownloads) {
                write(stored, for: song.id)
            }
            return lyrics
        case .notFound:
            notFound.insert(song.id)
            return nil
        case .failed:
            return nil
        }
    }

    /// Guarda la letra en el iPhone para verla sin conexión.
    func saveForOffline(_ song: Song) async {
        guard !storedIds.contains(song.id) else { return }
        if FileManager.default.fileExists(atPath: markerURL(song.id).path) { return }
        switch await fetch(song) {
        case .found(let stored):
            write(stored, for: song.id)
            memory[song.id] = makeLyrics(stored)
        case .notFound:
            // Se recuerda que no hay letra para no volver a buscarla sin conexión.
            FileManager.default.createFile(atPath: markerURL(song.id).path, contents: Data())
            notFound.insert(song.id)
        case .failed:
            break
        }
    }

    // MARK: - Borrar

    func delete(_ ids: [String]) {
        let fm = FileManager.default
        for id in ids {
            try? fm.removeItem(at: fileURL(id))
            try? fm.removeItem(at: markerURL(id))
            memory[id] = nil
            notFound.remove(id)
        }
        storedIds.subtract(ids)
    }

    func deleteAll(except keep: Set<String> = []) {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(atPath: Paths.lyricsDir.path)) ?? []
        var removed: [String] = []
        for name in files {
            let id = (name as NSString).deletingPathExtension
            if keep.contains(id) { continue }
            try? fm.removeItem(at: Paths.lyricsDir.appendingPathComponent(name))
            removed.append(id)
        }
        for id in removed { memory[id] = nil }
        notFound.removeAll()
        storedIds.subtract(removed)
    }

    func totalSize() async -> Int64 {
        let url = Paths.lyricsDir
        return await Task.detached(priority: .utility) { Paths.directorySize(url) }.value
    }

    // MARK: - Disco

    private func write(_ stored: StoredLyrics, for id: String) {
        guard let json = try? JSONEncoder().encode(stored) else { return }
        let compressed = (try? (json as NSData).compressed(using: .lzfse)) as Data?
        try? (compressed ?? json).write(to: fileURL(id), options: .atomic)
        storedIds.insert(id)
        try? FileManager.default.removeItem(at: markerURL(id))
    }

    private func readStored(_ id: String) -> StoredLyrics? {
        guard storedIds.contains(id), let data = try? Data(contentsOf: fileURL(id)) else { return nil }
        let json = ((try? (data as NSData).decompressed(using: .lzfse)) as Data?) ?? data
        return try? JSONDecoder().decode(StoredLyrics.self, from: json)
    }

    private func makeLyrics(_ stored: StoredLyrics) -> Lyrics {
        if let synced = stored.s, !synced.isEmpty {
            let lines = LyricsStore.parseLRC(synced)
            let plain = lines.map(\.text).joined(separator: "\n")
            return Lyrics(lines: lines, plain: stored.p ?? plain, isInstrumental: stored.i ?? false)
        }
        return Lyrics(lines: [], plain: stored.p ?? "", isInstrumental: stored.i ?? false)
    }

    // MARK: - Red (LRCLIB)

    private func fetch(_ song: Song) async -> FetchResult {
        if let running = inFlight[song.id] { return await running.value }
        let title = LyricsStore.cleanTitle(song.title)
        let artist = song.artist == Song.unknownArtist ? "" : (song.artistList.first ?? song.artist)
        let album = song.album
        let duration = song.duration
        let task = Task.detached(priority: .utility) { () -> FetchResult in
            await LyricsStore.fetchRemote(title: title, artist: artist, album: album, duration: duration)
        }
        inFlight[song.id] = task
        let result = await task.value
        inFlight[song.id] = nil
        return result
    }

    private nonisolated static func fetchRemote(title: String, artist: String, album: String?, duration: Double) async -> FetchResult {
        guard !title.isEmpty else { return .notFound }

        // 1) Coincidencia exacta.
        if !artist.isEmpty {
            var items = [
                URLQueryItem(name: "track_name", value: title),
                URLQueryItem(name: "artist_name", value: artist),
            ]
            if let album, !album.isEmpty { items.append(URLQueryItem(name: "album_name", value: album)) }
            if duration > 0 { items.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
            switch await request(path: "/api/get", items: items) {
            case .success(let data):
                if let track = try? JSONDecoder().decode(LRCLibTrack.self, from: data), let lyricsData = makeStored(from: track) {
                    return .found(lyricsData)
                }
            case .notFound:
                break
            case .failure:
                break
            }
        }

        // 2) Búsqueda por título y artista, eligiendo la de duración más parecida.
        var searchItems = [URLQueryItem(name: "track_name", value: title)]
        if !artist.isEmpty { searchItems.append(URLQueryItem(name: "artist_name", value: artist)) }
        switch await request(path: "/api/search", items: searchItems) {
        case .success(let data):
            let tracks = (try? JSONDecoder().decode([LRCLibTrack].self, from: data)) ?? []
            let candidates = tracks.filter { track in
                guard duration > 0, let d = track.duration else { return true }
                return abs(d - duration) <= 4
            }
            let best = candidates.first { !($0.syncedLyrics ?? "").isEmpty } ?? candidates.first
            if let best, let lyricsData = makeStored(from: best) { return .found(lyricsData) }
            return .notFound
        case .notFound:
            return .notFound
        case .failure:
            return .failed
        }
    }

    private nonisolated static func makeStored(from track: LRCLibTrack) -> StoredLyrics? {
        if track.instrumental == true { return StoredLyrics(s: nil, p: nil, i: true) }
        if let synced = track.syncedLyrics, !synced.trimmed.isEmpty { return StoredLyrics(s: synced, p: nil, i: nil) }
        if let plain = track.plainLyrics, !plain.trimmed.isEmpty { return StoredLyrics(s: nil, p: plain, i: nil) }
        return nil
    }

    private enum RequestResult {
        case success(Data)
        case notFound
        case failure
    }

    private nonisolated static func request(path: String, items: [URLQueryItem]) async -> RequestResult {
        var components = URLComponents(string: "https://lrclib.net")
        components?.path = path
        components?.queryItems = items
        guard let url = components?.url else { return .failure }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Onda/1.0 (reproductor de música para iPhone)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 404 { return .notFound }
            return (200..<300).contains(status) ? .success(data) : .failure
        } catch {
            return .failure
        }
    }

    // MARK: - Utilidades

    /// Quita "(Video Oficial)", "[Lyrics]", etc. del título para buscar la letra.
    nonisolated static func cleanTitle(_ title: String) -> String {
        var text = title
        if let regex = try? NSRegularExpression(pattern: "[\\(\\[][^\\)\\]]*(official|oficial|video|audio|lyric|letra|hd|hq|visualizer|remaster|explicit)[^\\)\\]]*[\\)\\]]", options: [.caseInsensitive]) {
            text = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "")
        }
        return text.trimmed
    }

    /// Convierte texto LRC ("[01:23.45] línea") en líneas con tiempo.
    nonisolated static func parseLRC(_ text: String) -> [LyricLine] {
        var entries: [(Double, String)] = []
        var offset = 0.0
        for rawLine in text.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            var times: [Double] = []
            while line.hasPrefix("["), let close = line.firstIndex(of: "]") {
                let tag = String(line[line.index(after: line.startIndex)..<close])
                line = String(line[line.index(after: close)...])
                if let time = parseTime(tag) {
                    times.append(time)
                } else if tag.lowercased().hasPrefix("offset:") {
                    let value = tag.dropFirst(7).trimmingCharacters(in: .whitespaces)
                    offset = (Double(value) ?? 0) / 1000
                }
            }
            let content = line.trimmingCharacters(in: .whitespaces)
            for time in times { entries.append((time, content)) }
        }
        entries.sort { $0.0 < $1.0 }
        return entries.enumerated().map { index, entry in
            LyricLine(id: index, time: max(0, entry.0 - offset), text: entry.1)
        }
    }

    private nonisolated static func parseTime(_ tag: String) -> Double? {
        let parts = tag.split(separator: ":")
        guard parts.count == 2,
              let minutes = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let seconds = Double(parts[1].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) else { return nil }
        return minutes * 60 + seconds
    }
}
