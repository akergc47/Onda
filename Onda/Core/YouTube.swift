import Foundation

/// Canciones completas con YouTube: se ven en su reproductor oficial (nada se descarga).
enum YouTube {
    static let keyPref = "youtube.apiKey"
    private static let cacheKey = "youtube.videos"

    static var apiKey: String { (UserDefaults.standard.string(forKey: keyPref) ?? "").trimmed }

    static func searchURL(for song: Song) -> URL {
        var components = URLComponents(string: "https://m.youtube.com/results")!
        components.queryItems = [URLQueryItem(name: "search_query", value: "\(song.artist) \(song.title)")]
        return components.url!
    }

    /// El video de una canción (con tu clave gratuita). Se recuerda para no repetir la búsqueda.
    static func videoId(for song: Song) async -> String? {
        var cache = UserDefaults.standard.dictionary(forKey: cacheKey) as? [String: String] ?? [:]
        let id = matchKey("\(song.artist) \(song.title)")
        if let found = cache[id] { return found }
        let key = apiKey
        guard !key.isEmpty else { return nil }
        var components = URLComponents(string: "https://www.googleapis.com/youtube/v3/search")!
        components.queryItems = [
            URLQueryItem(name: "part", value: "snippet"),
            URLQueryItem(name: "type", value: "video"),
            URLQueryItem(name: "videoEmbeddable", value: "true"),
            URLQueryItem(name: "videoCategoryId", value: "10"),
            URLQueryItem(name: "maxResults", value: "1"),
            URLQueryItem(name: "q", value: "\(song.artist) \(song.title)"),
            URLQueryItem(name: "key", value: key),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue(Bundle.main.bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (json["items"] as? [[String: Any]])?.first,
              let video = (first["id"] as? [String: Any])?["videoId"] as? String,
              video.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
        cache[id] = video
        UserDefaults.standard.set(cache, forKey: cacheKey)
        return video
    }
}
