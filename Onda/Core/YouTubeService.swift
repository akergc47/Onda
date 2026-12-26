import Foundation

struct YTVideo: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let channel: String
    let thumbnail: String

    var watchURL: URL { URL(string: "https://www.youtube.com/watch?v=\(id)")! }
    var musicURL: URL { URL(string: "https://music.youtube.com/watch?v=\(id)")! }
    var shortURL: String { "https://youtu.be/\(id)" }
    var thumbnailURL: URL? { URL(string: thumbnail) }
}

struct YTSection: Identifiable, Codable, Hashable {
    var id: String { title }
    let title: String
    let subtitle: String
    let videos: [YTVideo]
}

private struct YTCache: Codable {
    let date: Date
    let artists: [String]
    let sections: [YTSection]
}

/// Playlist pública de YouTube.
struct YTPlaylist: Identifiable, Hashable {
    let id: String
    let title: String
    let channel: String
    let thumbnail: String
    var count: Int = 0
    var url: String { "https://www.youtube.com/playlist?list=\(id)" }
}

struct YTError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Búsqueda y recomendaciones con la API oficial de YouTube (YouTube Data API v3).
@MainActor
final class YouTubeService: ObservableObject {
    static let shared = YouTubeService()

    @Published var apiKey: String {
        didSet { UserDefaults.standard.set(apiKey.trimmed, forKey: Pref.ytApiKey) }
    }
    @Published private(set) var sections: [YTSection] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?
    @Published private(set) var saved: [YTVideo] = []
    @Published private(set) var lastUpdated: Date?

    var hasKey: Bool { apiKey.trimmed.count > 20 }

    private init() {
        apiKey = UserDefaults.standard.string(forKey: Pref.ytApiKey) ?? ""
        if let data = UserDefaults.standard.data(forKey: "yt.saved"),
           let list = try? JSONDecoder().decode([YTVideo].self, from: data) {
            saved = list
        }
        if let data = try? Data(contentsOf: Paths.youtubeCacheFile),
           let cache = try? JSONDecoder().decode(YTCache.self, from: data) {
            sections = cache.sections
            lastUpdated = cache.date
        }
    }

    // MARK: - Guardados

    func isSaved(_ video: YTVideo) -> Bool { saved.contains { $0.id == video.id } }

    func toggleSaved(_ video: YTVideo) {
        if isSaved(video) {
            saved.removeAll { $0.id == video.id }
            AppState.shared.showToast("Quitado de «Guardados»")
        } else {
            saved.insert(video, at: 0)
            AppState.shared.showToast("Guardado para después")
        }
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: "yt.saved") }
    }

    // MARK: - Búsqueda

    func search(_ query: String) async throws -> [YTVideo] {
        guard hasKey else { throw YTError(message: "Agrega tu clave de YouTube en Configuración › YouTube.") }
        return try await YouTubeService.searchVideos(query: query, key: apiKey.trimmed, max: 25)
    }

    /// Lo más visto hoy en música en tu país (para la pestaña Descubrir).
    func trending() async throws -> [YTVideo] {
        guard hasKey else { throw YTError(message: "Agrega tu clave de YouTube en Configuración › YouTube.") }
        let region = UserDefaults.standard.string(forKey: Pref.ytRegion) ?? "MX"
        return try await YouTubeService.trendingMusic(region: region, key: apiKey.trimmed)
    }

    /// Primer video que coincide con la búsqueda (para enviar el enlace exacto).
    func firstVideo(for query: String) async -> YTVideo? {
        guard hasKey else { return nil }
        return try? await YouTubeService.searchVideos(query: query, key: apiKey.trimmed, max: 1).first
    }

    // MARK: - Recomendaciones

    /// Recomendaciones según los artistas que más escuchaste este mes (se guardan 12 horas para no gastar cuota).
    func loadRecommendations(force: Bool = false) async {
        guard hasKey, !isLoading else { return }
        let artists = LibraryStore.shared.monthlyTopArtists(limit: 4)
        if !force, let cache = readCache(), Date().timeIntervalSince(cache.date) < 12 * 3600, cache.artists == artists, !cache.sections.isEmpty {
            sections = cache.sections
            lastUpdated = cache.date
            return
        }
        isLoading = true
        lastError = nil
        defer { isLoading = false }

        let key = apiKey.trimmed
        let region = UserDefaults.standard.string(forKey: Pref.ytRegion) ?? "MX"
        let known = Set(LibraryStore.shared.library.map { Song.normalizeTitle($0.title) })
        var result: [YTSection] = []
        var seenIds = Set<String>()

        for artist in artists {
            do {
                let videos = try await YouTubeService.searchVideos(query: artist, key: key, max: 15)
                let fresh = videos.filter { video in
                    let normalized = Song.normalizeTitle(video.title)
                    let alreadyHave = known.contains { !$0.isEmpty && normalized.contains($0) && $0.count > 3 }
                    return !alreadyHave && seenIds.insert(video.id).inserted
                }
                if !fresh.isEmpty {
                    result.append(YTSection(title: "Porque escuchas a \(artist)", subtitle: "Basado en lo que más escuchaste este mes", videos: fresh))
                }
            } catch {
                lastError = error.localizedDescription
                if (error as? YTError)?.message.contains("cuota") == true { break }
            }
        }

        do {
            let trending = try await YouTubeService.trendingMusic(region: region, key: key)
            let fresh = trending.filter { seenIds.insert($0.id).inserted }
            if !fresh.isEmpty {
                result.append(YTSection(title: "Tendencias de música", subtitle: "Lo más visto hoy en tu país", videos: fresh))
            }
        } catch {
            if lastError == nil { lastError = error.localizedDescription }
        }

        if !result.isEmpty {
            sections = result
            lastUpdated = Date()
            writeCache(YTCache(date: Date(), artists: artists, sections: result))
        }
    }

    private func readCache() -> YTCache? {
        guard let data = try? Data(contentsOf: Paths.youtubeCacheFile) else { return nil }
        return try? JSONDecoder().decode(YTCache.self, from: data)
    }

    private func writeCache(_ cache: YTCache) {
        if let data = try? JSONEncoder().encode(cache) {
            try? data.write(to: Paths.youtubeCacheFile, options: .atomic)
        }
    }

    // MARK: - API

    private nonisolated static func searchVideos(query: String, key: String, max: Int) async throws -> [YTVideo] {
        let items = [
            URLQueryItem(name: "part", value: "snippet"),
            URLQueryItem(name: "type", value: "video"),
            URLQueryItem(name: "videoCategoryId", value: "10"),
            URLQueryItem(name: "maxResults", value: String(max)),
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "key", value: key),
        ]
        let json = try await get(path: "/youtube/v3/search", items: items)
        let list = json["items"] as? [TDObject] ?? []
        return list.compactMap { item in
            guard let videoId = item.obj("id")?.str("videoId"), !videoId.isEmpty, let snippet = item.obj("snippet") else { return nil }
            return makeVideo(id: videoId, snippet: snippet)
        }
    }

    private nonisolated static func trendingMusic(region: String, key: String) async throws -> [YTVideo] {
        let items = [
            URLQueryItem(name: "part", value: "snippet"),
            URLQueryItem(name: "chart", value: "mostPopular"),
            URLQueryItem(name: "videoCategoryId", value: "10"),
            URLQueryItem(name: "regionCode", value: region),
            URLQueryItem(name: "maxResults", value: "25"),
            URLQueryItem(name: "key", value: key),
        ]
        let json = try await get(path: "/youtube/v3/videos", items: items)
        let list = json["items"] as? [TDObject] ?? []
        return list.compactMap { item in
            let videoId = item.str("id")
            guard !videoId.isEmpty, let snippet = item.obj("snippet") else { return nil }
            return makeVideo(id: videoId, snippet: snippet)
        }
    }

    // MARK: Playlists

    func searchPlaylists(_ query: String) async throws -> [YTPlaylist] {
        guard hasKey else { return [] }
        let key = apiKey.trimmed
        let json = try await Self.get(path: "/youtube/v3/search", items: [
            URLQueryItem(name: "part", value: "snippet"),
            URLQueryItem(name: "type", value: "playlist"),
            URLQueryItem(name: "maxResults", value: "12"),
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "key", value: key),
        ])
        var found: [YTPlaylist] = []
        for item in (json["items"] as? [Any] ?? []).compactMap({ $0 as? TDObject }) {
            let id = item.obj("id")?.str("playlistId") ?? ""
            guard !id.isEmpty, let snippet = item.obj("snippet") else { continue }
            found.append(Self.makePlaylist(id: id, snippet: snippet, count: 0))
        }
        guard !found.isEmpty else { return found }
        // Cuántas canciones tiene cada una (una sola consulta para todas).
        if let details = try? await Self.get(path: "/youtube/v3/playlists", items: [
            URLQueryItem(name: "part", value: "contentDetails"),
            URLQueryItem(name: "id", value: found.map(\.id).joined(separator: ",")),
            URLQueryItem(name: "key", value: key),
        ]) {
            var counts: [String: Int] = [:]
            for item in (details["items"] as? [Any] ?? []).compactMap({ $0 as? TDObject }) {
                counts[item.str("id")] = item.obj("contentDetails")?.int("itemCount") ?? 0
            }
            for i in found.indices { found[i].count = counts[found[i].id] ?? 0 }
        }
        return found
    }

    func playlistInfo(_ id: String) async throws -> YTPlaylist? {
        guard hasKey else { throw YTError(message: "Para leer playlists de YouTube agrega tu clave en Configuración › YouTube.") }
        let json = try await Self.get(path: "/youtube/v3/playlists", items: [
            URLQueryItem(name: "part", value: "snippet,contentDetails"),
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "key", value: apiKey.trimmed),
        ])
        guard let item = (json["items"] as? [Any])?.first as? TDObject, let snippet = item.obj("snippet") else { return nil }
        return Self.makePlaylist(id: id, snippet: snippet, count: item.obj("contentDetails")?.int("itemCount") ?? 0)
    }

    /// Videos de una playlist (hasta `max`); se omiten los privados y los borrados.
    func playlistVideos(_ id: String, max: Int = 200) async throws -> [YTVideo] {
        guard hasKey else { throw YTError(message: "Para leer playlists de YouTube agrega tu clave en Configuración › YouTube.") }
        var result: [YTVideo] = []
        var pageToken: String?
        while result.count < max {
            var items = [
                URLQueryItem(name: "part", value: "snippet"),
                URLQueryItem(name: "playlistId", value: id),
                URLQueryItem(name: "maxResults", value: "50"),
                URLQueryItem(name: "key", value: apiKey.trimmed),
            ]
            if let pageToken { items.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let json = try await Self.get(path: "/youtube/v3/playlistItems", items: items)
            for item in (json["items"] as? [Any] ?? []).compactMap({ $0 as? TDObject }) {
                guard let snippet = item.obj("snippet") else { continue }
                let videoId = snippet.obj("resourceId")?.str("videoId") ?? ""
                let title = snippet.str("title")
                guard !videoId.isEmpty, title != "Deleted video", title != "Private video" else { continue }
                let thumbs = snippet.obj("thumbnails")
                let thumb = thumbs?.obj("high")?.str("url").nilIfEmpty ?? thumbs?.obj("medium")?.str("url").nilIfEmpty ?? "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"
                result.append(YTVideo(
                    id: videoId,
                    title: title.htmlDecoded,
                    channel: snippet.str("videoOwnerChannelTitle").replacingOccurrences(of: " - Topic", with: "").htmlDecoded,
                    thumbnail: thumb
                ))
            }
            let next = json.str("nextPageToken")
            if next.isEmpty { break }
            pageToken = next
        }
        return Array(result.prefix(max))
    }

    private nonisolated static func makePlaylist(id: String, snippet: TDObject, count: Int) -> YTPlaylist {
        let thumbs = snippet.obj("thumbnails")
        let thumb = thumbs?.obj("high")?.str("url").nilIfEmpty ?? thumbs?.obj("medium")?.str("url") ?? ""
        return YTPlaylist(
            id: id,
            title: snippet.str("title").htmlDecoded,
            channel: snippet.str("channelTitle").replacingOccurrences(of: " - Topic", with: "").htmlDecoded,
            thumbnail: thumb,
            count: count
        )
    }

    private nonisolated static func makeVideo(id: String, snippet: TDObject) -> YTVideo {
        let thumbs = snippet.obj("thumbnails")
        let thumb = thumbs?.obj("high")?.str("url").nilIfEmpty
            ?? thumbs?.obj("medium")?.str("url").nilIfEmpty
            ?? "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"
        return YTVideo(
            id: id,
            title: snippet.str("title").htmlDecoded,
            channel: snippet.str("channelTitle").replacingOccurrences(of: " - Topic", with: "").htmlDecoded,
            thumbnail: thumb
        )
    }

    private nonisolated static func get(path: String, items: [URLQueryItem]) async throws -> TDObject {
        var components = URLComponents(string: "https://www.googleapis.com")
        components?.path = path
        components?.queryItems = items
        guard let url = components?.url else { throw YTError(message: "Búsqueda inválida.") }
        let result: (Data, URLResponse)
        do {
            result = try await URLSession.shared.data(from: url)
        } catch {
            throw YTError(message: "Sin conexión a internet.")
        }
        let (data, response) = result
        let json = (try? JSONSerialization.jsonObject(with: data)) as? TDObject ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let errorInfo = json.obj("error")
            let reason = (errorInfo?["errors"] as? [TDObject])?.first?.str("reason") ?? ""
            if reason.contains("quota") {
                throw YTError(message: "Se acabó la cuota diaria de YouTube (se reinicia cada día). Intenta mañana.")
            }
            if reason.contains("keyInvalid") || status == 400 {
                throw YTError(message: "La clave de YouTube no es válida. Revísala en Configuración › YouTube.")
            }
            if reason.contains("accessNotConfigured") || status == 403 {
                throw YTError(message: "Activa «YouTube Data API v3» en tu proyecto de Google Cloud.")
            }
            throw YTError(message: errorInfo?.str("message").nilIfEmpty ?? "YouTube respondió con un error (\(status)).")
        }
        return json
    }
}
