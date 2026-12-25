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

/// Búsqueda por internet: catálogo de Apple (todo, para escuchar) e Internet Archive (música libre, para descargar).
enum Catalog {
    static var region: String { (Locale.current.region?.identifier ?? "MX").lowercased() }

    static func songs(_ term: String) async throws -> [Song] {
        try await apple("search", ["term": term, "entity": "song", "limit": "40"]).compactMap(song)
    }

    static func albums(_ term: String) async throws -> [CatalogAlbum] {
        try await apple("search", ["term": term, "entity": "album", "limit": "30"]).compactMap(album)
    }

    static func artists(_ term: String) async throws -> [CatalogArtist] {
        try await apple("search", ["term": term, "entity": "musicArtist", "limit": "20"]).compactMap { item in
            guard let id = item["artistId"] as? Int, let name = item["artistName"] as? String else { return nil }
            return CatalogArtist(id: String(id), name: name, genre: item["primaryGenreName"] as? String ?? "")
        }
    }

    static func tracks(ofAlbum id: String) async throws -> [Song] {
        if id.hasPrefix("ia:") { return try await freeTracks(String(id.dropFirst(3))) }
        return try await apple("lookup", ["id": id, "entity": "song", "limit": "200"]).compactMap(song)
    }

    static func albums(ofArtist id: String) async throws -> [CatalogAlbum] {
        try await apple("lookup", ["id": id, "entity": "album", "limit": "200"]).compactMap(album)
    }

    static func topSongs(ofArtist id: String) async throws -> [Song] {
        try await apple("lookup", ["id": id, "entity": "song", "limit": "50"]).compactMap(song)
    }

    /// Busca en el catálogo una canción que vino de Spotify o de un archivo.
    static func match(_ wanted: Song) async -> Song? {
        let artist = wanted.artistList.first ?? wanted.artist
        guard let found = try? await songs("\(artist) \(wanted.title)") else { return nil }
        let title = matchKey(wanted.title)
        let name = matchKey(artist)
        return found.first { candidate in
            let a = matchKey(candidate.artist)
            return matchKey(candidate.title) == title && (a.contains(name) || name.contains(a))
        }
    }

    private static func apple(_ path: String, _ query: [String: String]) async throws -> [[String: Any]] {
        var components = URLComponents(string: "https://itunes.apple.com/\(path)")!
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } + [URLQueryItem(name: "country", value: region)]
        let json = try await object(components.url!)
        return json["results"] as? [[String: Any]] ?? []
    }

    private static func object(_ url: URL) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw ImportError(message: status == 403 || status == 429 ? "Demasiadas búsquedas seguidas. Espera un minuto." : "El servicio respondió con un error (\(status)).")
        }
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private static func song(_ item: [String: Any]) -> Song? {
        guard item["wrapperType"] as? String == "track", item["kind"] as? String == "song",
              let id = item["trackId"] as? Int, let title = item["trackName"] as? String else { return nil }
        var ref = RemoteRef()
        ref.storeId = String(id)
        ref.preview = item["previewUrl"] as? String
        ref.artwork = (item["artworkUrl100"] as? String)?.replacingOccurrences(of: "100x100bb", with: "600x600bb")
        var song = Song.online(id: "apple-\(id)", title: title, artist: item["artistName"] as? String ?? Song.unknownArtist,
                               album: item["collectionName"] as? String,
                               duration: Double(item["trackTimeMillis"] as? Int ?? 0) / 1000, origin: "Apple Music", remote: ref)
        song.genre = item["primaryGenreName"] as? String
        return song
    }

    private static func album(_ item: [String: Any]) -> CatalogAlbum? {
        guard item["wrapperType"] as? String == "collection", let id = item["collectionId"] as? Int,
              let name = item["collectionName"] as? String else { return nil }
        return CatalogAlbum(id: String(id), name: name, artist: item["artistName"] as? String ?? "",
                            artwork: (item["artworkUrl100"] as? String)?.replacingOccurrences(of: "100x100bb", with: "600x600bb"),
                            year: String((item["releaseDate"] as? String ?? "").prefix(4)), tracks: item["trackCount"] as? Int ?? 0)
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
