import Foundation

struct CatalogAlbum: Identifiable, Hashable {
    let id: String
    let name: String
    let artist: String
    let artwork: String?
    let year: String
    let tracks: Int
}

struct CatalogArtist: Identifiable, Hashable {
    let id: String
    let name: String
    let genre: String
}

/// Búsqueda por internet: catálogo de Deezer (datos y portadas) e Internet Archive (música libre, para descargar).
enum Catalog {
    static func songs(_ term: String) async throws -> [Song] {
        try await deezer("search", ["q": term, "limit": "40"]).compactMap { song($0) }
    }

    static func albums(_ term: String) async throws -> [CatalogAlbum] {
        try await deezer("search/album", ["q": term, "limit": "30"]).compactMap { album($0) }
    }

    static func artists(_ term: String) async throws -> [CatalogArtist] {
        try await deezer("search/artist", ["q": term, "limit": "20"]).compactMap { item in
            guard let id = item["id"] as? Int, let name = item["name"] as? String else { return nil }
            return CatalogArtist(id: String(id), name: name, genre: "Artista")
        }
    }

    static func tracks(of album: CatalogAlbum) async throws -> [Song] {
        if album.id.hasPrefix("ia:") { return try await freeTracks(String(album.id.dropFirst(3))) }
        return try await deezer("album/\(album.id)/tracks", ["limit": "200"]).compactMap { song($0, album: album) }
    }

    static func albums(of artist: CatalogArtist) async throws -> [CatalogAlbum] {
        try await deezer("artist/\(artist.id)/albums", ["limit": "100"]).compactMap { album($0, artist: artist.name) }
    }

    static func topSongs(of artist: CatalogArtist) async throws -> [Song] {
        try await deezer("artist/\(artist.id)/top", ["limit": "50"]).compactMap { song($0) }
    }

    private static func deezer(_ path: String, _ query: [String: String]) async throws -> [[String: Any]] {
        var components = URLComponents(string: "https://api.deezer.com/\(path)")!
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        let json = try await object(components.url!)
        if let error = json["error"] as? [String: Any] {
            throw ImportError(message: error["code"] as? Int == 4 ? "Demasiadas búsquedas seguidas. Espera unos segundos." : "Deezer no pudo responder.")
        }
        return json["data"] as? [[String: Any]] ?? []
    }

    private static func object(_ url: URL) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw ImportError(message: "El servicio respondió con un error (\(status)).") }
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private static func song(_ item: [String: Any], album fallback: CatalogAlbum? = nil) -> Song? {
        guard let id = item["id"] as? Int, let title = item["title"] as? String else { return nil }
        let album = item["album"] as? [String: Any]
        var ref = RemoteRef()
        ref.artwork = album?["cover_big"] as? String ?? fallback?.artwork
        return Song.online(id: "deezer-\(id)", title: title,
                           artist: (item["artist"] as? [String: Any])?["name"] as? String ?? fallback?.artist ?? Song.unknownArtist,
                           album: album?["title"] as? String ?? fallback?.name,
                           duration: Double(item["duration"] as? Int ?? 0), origin: "Deezer", remote: ref)
    }

    private static func album(_ item: [String: Any], artist: String? = nil) -> CatalogAlbum? {
        guard let id = item["id"] as? Int, let name = item["title"] as? String else { return nil }
        return CatalogAlbum(id: String(id), name: name,
                            artist: (item["artist"] as? [String: Any])?["name"] as? String ?? artist ?? "",
                            artwork: item["cover_big"] as? String,
                            year: String((item["release_date"] as? String ?? "").prefix(4)), tracks: item["nb_tracks"] as? Int ?? 0)
    }

    // MARK: Música libre (sellos con licencia Creative Commons en Internet Archive)

    static func freeAlbums(_ term: String) async throws -> [CatalogAlbum] {
        let words = term.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty && !["AND", "OR", "NOT"].contains($0) }
        guard !words.isEmpty else { return [] }
        var components = URLComponents(string: "https://archive.org/advancedsearch.php")!
        components.queryItems = [
            URLQueryItem(name: "q", value: "(\(words.joined(separator: " "))) AND collection:netlabels AND mediatype:audio"),
            URLQueryItem(name: "fl[]", value: "identifier"),
            URLQueryItem(name: "fl[]", value: "title"),
            URLQueryItem(name: "fl[]", value: "creator"),
            URLQueryItem(name: "sort[]", value: "downloads desc"),
            URLQueryItem(name: "rows", value: "30"),
            URLQueryItem(name: "output", value: "json"),
        ]
        let json = try await object(components.url!)
        let docs = (json["response"] as? [String: Any])?["docs"] as? [[String: Any]] ?? []
        return docs.compactMap { item in
            guard let id = item["identifier"] as? String else { return nil }
            return CatalogAlbum(id: "ia:\(id)", name: text(item["title"]) ?? id, artist: text(item["creator"]) ?? Song.unknownArtist,
                                artwork: "https://archive.org/services/img/\(id)", year: "Libre", tracks: 0)
        }
    }

    private static func freeTracks(_ id: String) async throws -> [Song] {
        guard let url = URL(string: "https://archive.org/metadata/\(id)") else { return [] }
        let json = try await object(url)
        let info = json["metadata"] as? [String: Any]
        let files = (json["files"] as? [[String: Any]] ?? [])
            .filter { ($0["name"] as? String)?.lowercased().hasSuffix(".mp3") == true }
        // Si hay varias copias de una canción, se queda la original.
        let originals = files.filter { $0["source"] as? String == "original" }
        return (originals.isEmpty ? files : originals)
            .sorted { ($0["name"] as? String ?? "") < ($1["name"] as? String ?? "") }
            .compactMap { file -> Song? in
                guard let name = file["name"] as? String,
                      let path = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
                var ref = RemoteRef()
                ref.url = "https://archive.org/download/\(id)/\(path)"
                ref.artwork = "https://archive.org/services/img/\(id)"
                let length = (file["length"] as? String ?? "").split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
                return Song.online(id: "libre-\(id)/\(name)",
                                   title: text(file["title"]) ?? (name as NSString).deletingPathExtension,
                                   artist: text(file["artist"]) ?? text(file["creator"]) ?? text(info?["creator"]) ?? Song.unknownArtist,
                                   album: text(info?["title"]), duration: length, origin: "Música libre", remote: ref)
            }
    }

    private static func text(_ value: Any?) -> String? {
        (value as? String) ?? (value as? [String])?.first
    }
}
