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

/// Búsqueda por internet: catálogo de Apple (todo, para escuchar) y Openverse (música libre, para descargar).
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
        try await apple("lookup", ["id": id, "entity": "song", "limit": "200"]).compactMap(song)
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

    // MARK: Música libre (licencias Creative Commons)

    static func freeSongs(_ term: String) async throws -> [Song] {
        var components = URLComponents(string: "https://api.openverse.org/v1/audio/")!
        components.queryItems = [
            URLQueryItem(name: "q", value: term),
            URLQueryItem(name: "page_size", value: "20"),
            URLQueryItem(name: "category", value: "music"),
        ]
        let json = try await object(components.url!)
        return (json["results"] as? [[String: Any]] ?? []).compactMap { item in
            guard let id = item["id"] as? String, let title = item["title"] as? String, let url = item["url"] as? String else { return nil }
            var ref = RemoteRef()
            ref.url = url
            ref.artwork = item["thumbnail"] as? String
            return Song.online(id: "libre-\(id)", title: title, artist: item["creator"] as? String ?? Song.unknownArtist,
                               album: nil, duration: Double(item["duration"] as? Int ?? 0) / 1000, origin: "Música libre", remote: ref)
        }
    }
}
