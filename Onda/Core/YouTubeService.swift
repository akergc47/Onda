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
