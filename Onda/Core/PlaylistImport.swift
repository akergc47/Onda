import Foundation

/// Playlist encontrada en internet (o pegada como enlace).
struct ImportedPlaylist: Identifiable, Hashable {
    enum Source: String {
        case deezer, youtube, spotify, apple

        var label: String {
            switch self {
            case .deezer: return "Deezer"
            case .youtube: return "YouTube"
            case .spotify: return "Spotify"
            case .apple: return "Apple Music"
            }
        }
    }

    let id: String
    let source: Source
    var title: String
    var owner: String = ""
    var artwork: String?
    var url: String = ""
    var count: Int = 0

    var artworkURL: URL? { artwork.flatMap { URL(string: $0) } }
}

struct PlaylistImportError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private struct DZPlaylistInfo: Decodable {
    let id: Int
    let title: String?
    let picture_medium: String?
    let picture_big: String?
    let nb_tracks: Int?
    let link: String?
    let user: DZOwner?
    let creator: DZOwner?
}

private struct DZOwner: Decodable {
    let name: String?
}

/// Busca playlists (Deezer y YouTube) y lee las de enlaces de Spotify, Apple Music, YouTube y Deezer.
@MainActor
enum PlaylistImport {
    private static let agent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    // MARK: Búsqueda

    /// YouTube gasta cuota de tu clave: mientras escribes solo se busca en Deezer.
    static func search(_ query: String, includeYouTube: Bool = true) async throws -> [ImportedPlaylist] {
        let q = query.trimmed
        guard !q.isEmpty else { return [] }
        var deezer: [ImportedPlaylist] = []
        var youtube: [ImportedPlaylist] = []
        var firstError: Error?
        do {
            let list: [DZPlaylistInfo] = try await DiscoverService.deezerList(path: "/search/playlist", items: [URLQueryItem(name: "q", value: q), URLQueryItem(name: "limit", value: "20")])
            deezer = list.map { (p: DZPlaylistInfo) -> ImportedPlaylist in
                let id: String = String(p.id)
                let title: String = p.title ?? "Playlist"
                let owner: String = p.user?.name ?? ""
                let artwork: String? = p.picture_medium ?? p.picture_big
                let link: String = p.link ?? ("https://www.deezer.com/playlist/" + id)
                let count: Int = p.nb_tracks ?? 0
                return ImportedPlaylist(id: id, source: .deezer, title: title, owner: owner, artwork: artwork, url: link, count: count)
            }
        } catch {
            firstError = error
        }
        if includeYouTube && YouTubeService.shared.hasKey {
            do {
                youtube = try await YouTubeService.shared.searchPlaylists(q).map {
                    ImportedPlaylist(id: $0.id, source: .youtube, title: $0.title, owner: $0.channel, artwork: $0.thumbnail, url: $0.url, count: $0.count)
                }
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if deezer.isEmpty, youtube.isEmpty, let firstError { throw firstError }
        // Intercaladas para que se vean las dos fuentes.
        var out: [ImportedPlaylist] = []
        for i in 0..<max(deezer.count, youtube.count) {
            if i < deezer.count { out.append(deezer[i]) }
            if i < youtube.count { out.append(youtube[i]) }
        }
        return out
    }

    // MARK: Enlaces

    /// ¿El texto es un enlace de playlist? Devuelve la playlist (todavía sin canciones).
    static func fromLink(_ text: String) throws -> ImportedPlaylist? {
        let t = text.trimmed
        guard t.contains("http") || t.contains(".com") || t.contains(".page") else { return nil }
        if let id = firstGroup(#"open\.spotify\.com/(?:intl-[a-z-]+/)?(?:embed/)?playlist/([A-Za-z0-9]+)"#, in: t) {
            return ImportedPlaylist(id: id, source: .spotify, title: "Playlist de Spotify", url: "https://open.spotify.com/playlist/\(id)")
        }
        if let id = firstGroup(#"music\.apple\.com/\S*playlist/\S*?(pl\.[A-Za-z0-9.-]+)"#, in: t) {
            let url = firstGroup(#"(https?://music\.apple\.com/\S+)"#, in: t)?.components(separatedBy: "?").first ?? "https://music.apple.com/playlist/\(id)"
            return ImportedPlaylist(id: id, source: .apple, title: "Playlist de Apple Music", url: url)
        }
        if let id = firstGroup(#"(?:youtube\.com|youtu\.be)/\S*[?&]list=([A-Za-z0-9_-]+)"#, in: t) {
            return ImportedPlaylist(id: id, source: .youtube, title: "Playlist de YouTube", url: "https://www.youtube.com/playlist?list=\(id)")
        }
        if let id = firstGroup(#"deezer\.com/(?:[a-z]{2}/)?playlist/(\d+)"#, in: t) {
            return ImportedPlaylist(id: id, source: .deezer, title: "Playlist de Deezer", url: "https://www.deezer.com/playlist/\(id)")
        }
        if t.contains("link.deezer.com") || t.contains("deezer.page.link") || t.contains("spotify.link") {
            throw PlaylistImportError(message: "Ese es un enlace corto. Ábrelo en el navegador y copia el enlace completo de la playlist.")
        }
        return nil
    }

    private static func firstGroup(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), match.numberOfRanges > 1 else { return nil }
        let range = match.range(at: 1)
        guard range.location != NSNotFound else { return nil }
        return ns.substring(with: range)
    }

    // MARK: Canciones

    static func load(_ playlist: ImportedPlaylist) async throws -> (ImportedPlaylist, [DiscoverTrack]) {
        switch playlist.source {
        case .deezer: return try await loadDeezer(playlist)
        case .youtube: return try await loadYouTube(playlist)
        case .spotify: return try await loadSpotify(playlist)
        case .apple: return try await loadApple(playlist)
        }
    }

    private static func loadDeezer(_ playlist: ImportedPlaylist) async throws -> (ImportedPlaylist, [DiscoverTrack]) {
        var info = playlist
        if let url = URL(string: "https://api.deezer.com/playlist/\(playlist.id)"),
           let result = try? await URLSession.shared.data(from: url),
           let json = try? JSONDecoder().decode(DZPlaylistInfo.self, from: result.0) {
            info.title = json.title ?? info.title
            info.owner = json.creator?.name ?? info.owner
            info.artwork = json.picture_big ?? json.picture_medium ?? info.artwork
            info.count = json.nb_tracks ?? info.count
        }
        var tracks: [DiscoverTrack] = []
        var index = 0
        while index < 400 {
            let page: [DZTrack] = try await DiscoverService.deezerList(path: "/playlist/\(playlist.id)/tracks", items: [
                URLQueryItem(name: "limit", value: "100"), URLQueryItem(name: "index", value: String(index)),
            ])
            tracks.append(contentsOf: page.map(DiscoverService.makeTrack))
            if page.count < 100 { break }
            index += 100
        }
        guard !tracks.isEmpty else { throw PlaylistImportError(message: "Esta playlist de Deezer está vacía o es privada.") }
        return (info, tracks)
    }

    private static func loadYouTube(_ playlist: ImportedPlaylist) async throws -> (ImportedPlaylist, [DiscoverTrack]) {
        var info = playlist
        if playlist.title.hasPrefix("Playlist de ") || playlist.count == 0, let details = try await YouTubeService.shared.playlistInfo(playlist.id) {
            info.title = details.title
            info.owner = details.channel
            info.artwork = details.thumbnail
            info.count = details.count
        }
        let videos = try await YouTubeService.shared.playlistVideos(playlist.id)
        guard !videos.isEmpty else { throw PlaylistImportError(message: "Esta playlist de YouTube está vacía o es privada.") }
        return (info, videos.map(trackFromVideo))
    }

    /// Un video de YouTube como canción ("Artista - Título" se separa).
    static func trackFromVideo(_ video: YTVideo) -> DiscoverTrack {
        var title = video.title
        var artist = video.channel
        if let range = title.range(of: #"\s[-–—]\s"#, options: .regularExpression) {
            let left = title[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
            let right = title[range.upperBound...].trimmingCharacters(in: .whitespaces)
            if !left.isEmpty && !right.isEmpty {
                artist = left
                title = right
            }
        }
        title = title.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*(official|oficial|video|audio|lyric|letra|visualizer)[^\)\]]*[\)\]]"#, with: "", options: [.regularExpression, .caseInsensitive]).trimmed
        return DiscoverTrack(
            id: "yt-\(video.id)",
            source: .youtube,
            title: title.isEmpty ? video.title : title,
            artist: artist,
            artwork: video.thumbnail,
            link: video.shortURL
        )
    }

    private static func page(_ url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        request.setValue("es-MX,es;q=0.9", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await URLSession.shared.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 404 { throw PlaylistImportError(message: "No existe esa playlist (o es privada).") }
        return String(decoding: data, as: UTF8.self)
    }

    private static func loadSpotify(_ playlist: ImportedPlaylist) async throws -> (ImportedPlaylist, [DiscoverTrack]) {
        guard let url = URL(string: "https://open.spotify.com/embed/playlist/\(playlist.id)") else { throw PlaylistImportError(message: "Enlace inválido.") }
        let html = try await page(url)
        guard let raw = firstGroupDotAll(#"<script id="__NEXT_DATA__" type="application/json">(.*?)</script>"#, in: html),
              let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) else {
            throw PlaylistImportError(message: "Spotify no dejó leer esta playlist. Revisa que sea pública.")
        }
        let entity = findKey(json, "entity") as? [String: Any]
        let rawList = (entity?["trackList"] as? [Any]) ?? (findKey(json, "trackList") as? [Any]) ?? []
        var tracks: [DiscoverTrack] = []
        for case let item as [String: Any] in rawList {
            let title = (item["title"] as? String ?? "").trimmed
            guard !title.isEmpty else { continue }
            let uri = item["uri"] as? String ?? ""
            let trackId = uri.hasPrefix("spotify:track:") ? String(uri.dropFirst("spotify:track:".count)) : ""
            tracks.append(DiscoverTrack(
                id: "sp-\(trackId.isEmpty ? String(tracks.count) : trackId)",
                source: .spotify,
                title: title,
                artist: (item["subtitle"] as? String ?? "").replacingOccurrences(of: "\u{00a0}", with: " ").trimmed,
                link: trackId.isEmpty ? nil : "https://open.spotify.com/track/\(trackId)",
                duration: (item["duration"] as? NSNumber).map { $0.intValue / 1000 }
            ))
        }
        guard !tracks.isEmpty else { throw PlaylistImportError(message: "No se encontraron canciones en esta playlist de Spotify.") }
        var info = playlist
        if let entity {
            info.title = (entity["name"] as? String) ?? (entity["title"] as? String) ?? info.title
            info.owner = (entity["subtitle"] as? String) ?? info.owner
            if let coverArt = entity["coverArt"] as? [String: Any], let first = (coverArt["sources"] as? [Any])?.first as? [String: Any] {
                info.artwork = first["url"] as? String
            } else if let visual = entity["visualIdentity"] as? [String: Any], let last = (visual["image"] as? [Any])?.last as? [String: Any] {
                info.artwork = last["url"] as? String
            }
            info.count = tracks.count
        }
        return (info, tracks)
    }

    private static func loadApple(_ playlist: ImportedPlaylist) async throws -> (ImportedPlaylist, [DiscoverTrack]) {
        guard let url = URL(string: playlist.url) else { throw PlaylistImportError(message: "Enlace inválido.") }
        let html = try await page(url)
        func meta(_ property: String) -> String? {
            firstGroup("<meta[^>]+(?:property|name)=\"\(property)\"[^>]+content=\"([^\"]*)\"", in: html)?.htmlDecoded
        }
        var tracks: [DiscoverTrack] = []
        var seen = Set<String>()
        func add(_ title: String, _ artist: String, _ artwork: String?) {
            let key = matchKey(title) + "|" + matchKey(artist)
            guard !title.isEmpty, seen.insert(key).inserted else { return }
            tracks.append(DiscoverTrack(id: "am-\(tracks.count)", source: .apple, title: title, artist: artist, artwork: artwork))
        }
        func walk(_ node: Any) {
            guard tracks.count < 400 else { return }
            if let dict = node as? [String: Any] {
                if let title = dict["title"] as? String, let artist = dict["artistName"] as? String {
                    var art: String?
                    if let artwork = dict["artwork"] as? [String: Any] {
                        let template = ((artwork["dictionary"] as? [String: Any])?["url"] as? String) ?? (artwork["url"] as? String)
                        art = template?
                            .replacingOccurrences(of: "{w}", with: "300").replacingOccurrences(of: "{h}", with: "300")
                            .replacingOccurrences(of: "{f}", with: "jpg").replacingOccurrences(of: "{c}", with: "bb")
                    }
                    add(title.trimmed, artist.trimmed, art)
                }
                for value in dict.values { walk(value) }
            } else if let list = node as? [Any] {
                for value in list { walk(value) }
            }
        }
        if let raw = firstGroupDotAll(#"<script[^>]*id="serialized-server-data"[^>]*>(.*?)</script>"#, in: html),
           let data = raw.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) {
            walk(json)
        }
        if tracks.isEmpty, let raw = firstGroupDotAll(#"<script[^>]*type="application/ld\+json"[^>]*>(.*?)</script>"#, in: html),
           let data = raw.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let list = json["track"] as? [Any] {
            for case let item as [String: Any] in list {
                var artist = ""
                if let by = item["byArtist"] as? [String: Any] { artist = by["name"] as? String ?? "" }
                if let by = item["byArtist"] as? [Any], let first = by.first as? [String: Any] { artist = first["name"] as? String ?? "" }
                add((item["name"] as? String ?? "").trimmed, artist.trimmed, nil)
            }
        }
        let ogTitle = meta("og:title") ?? playlist.title
        tracks.removeAll { $0.title == ogTitle && $0.artist.isEmpty }
        guard !tracks.isEmpty else { throw PlaylistImportError(message: "Apple Music no dejó leer esta playlist. Revisa que sea pública.") }
        var info = playlist
        info.title = ogTitle.replacingOccurrences(of: #"\s+(en|on) Apple Music$"#, with: "", options: .regularExpression)
        info.owner = meta("apple:creator") ?? meta("music:creator") ?? "Apple Music"
        info.artwork = meta("og:image")
        info.count = tracks.count
        return (info, tracks)
    }

    private static func firstGroupDotAll(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), match.numberOfRanges > 1 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    private static func findKey(_ node: Any, _ key: String) -> Any? {
        if let dict = node as? [String: Any] {
            if let value = dict[key] { return value }
            for value in dict.values {
                if let found = findKey(value, key) { return found }
            }
        } else if let list = node as? [Any] {
            for value in list {
                if let found = findKey(value, key) { return found }
            }
        }
        return nil
    }
}
