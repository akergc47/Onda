import Foundation

// MARK: - Modelos

/// Una canción encontrada en internet (Deezer o Apple Music).
struct DiscoverTrack: Identifiable, Codable, Hashable {
    enum Source: String, Codable { case deezer, apple, spotify, youtube }

    let id: String
    let source: Source
    let title: String
    let artist: String
    var album: String? = nil
    var artwork: String? = nil
    var preview: String? = nil
    var link: String? = nil
    var duration: Int? = nil
    var artistId: Int? = nil

    var artworkURL: URL? { artwork.flatMap { URL(string: $0) } }
    var previewURL: URL? { preview.flatMap { $0.isEmpty ? nil : URL(string: $0) } }
    var searchText: String { "\(artist) \(title)" }

    /// Imagen más grande (para el carrusel y la ficha).
    var largeArtworkURL: URL? {
        guard let artwork else { return nil }
        // Grande pero ligera: 640 px con la compresión del propio servidor.
        let big = artwork
            .replacingOccurrences(of: #"/\d+x\d+-000000-\d+-0-0\.jpg"#, with: "/640x640-000000-75-0-0.jpg", options: .regularExpression)
            .replacingOccurrences(of: "100x100bb", with: "640x640bb")
            .replacingOccurrences(of: "300x300bb", with: "640x640bb")
            .replacingOccurrences(of: "600x600bb", with: "640x640bb")
        return URL(string: big)
    }
}

struct DiscoverArtist: Identifiable, Codable, Hashable {
    let id: Int
    let name: String
    var picture: String? = nil
    var fans: Int? = nil
    var link: String? = nil
    var pictureURL: URL? { picture.flatMap { URL(string: $0) } }
}

struct DiscoverSection: Identifiable, Codable, Hashable {
    enum Kind: String, Codable { case genre, forYou, moreFromArtists, trendingCountry, tiktok, reels, global }
    let kind: Kind
    let title: String
    let subtitle: String
    let tracks: [DiscoverTrack]
    var id: String { kind.rawValue }
}

/// Géneros que se pueden elegir en Descubrir.
struct DiscoverGenre: Identifiable, Hashable {
    let id: String
    let name: String
    let icon: String
    /// Lista de éxitos del género en Deezer.
    var chartId: Int? = nil
    /// Si el género no tiene lista propia en Deezer, se busca una playlist con este nombre.
    var playlistQuery: String? = nil

    static let all: [DiscoverGenre] = [
        DiscoverGenre(id: "regional", name: "Regional Mexicano", icon: "guitars.fill", playlistQuery: "Regional Mexicano"),
        DiscoverGenre(id: "corridos", name: "Corridos", icon: "guitars", playlistQuery: "Corridos Tumbados"),
        DiscoverGenre(id: "banda", name: "Banda", icon: "music.quarternote.3", playlistQuery: "Banda Sinaloense"),
        DiscoverGenre(id: "norteno", name: "Norteño", icon: "music.note.list", playlistQuery: "Norteño"),
        DiscoverGenre(id: "cumbia", name: "Cumbia", icon: "figure.dance", playlistQuery: "Cumbia"),
        DiscoverGenre(id: "reggaeton", name: "Reggaetón", icon: "flame.fill", playlistQuery: "Reggaeton"),
        DiscoverGenre(id: "latina", name: "Latina", icon: "globe.americas.fill", chartId: 197),
        DiscoverGenre(id: "pop", name: "Pop", icon: "star.fill", chartId: 132),
        DiscoverGenre(id: "rock", name: "Rock", icon: "bolt.fill", chartId: 152),
        DiscoverGenre(id: "rap", name: "Rap / Hip-Hop", icon: "mic.fill", chartId: 116),
        DiscoverGenre(id: "electro", name: "Electrónica", icon: "waveform", chartId: 106),
        DiscoverGenre(id: "dance", name: "Dance", icon: "sparkles", chartId: 113),
        DiscoverGenre(id: "rnb", name: "R&B", icon: "heart.fill", chartId: 165),
        DiscoverGenre(id: "alternativo", name: "Alternativo", icon: "headphones", chartId: 85),
        DiscoverGenre(id: "metal", name: "Metal", icon: "hand.raised.fill", chartId: 464),
        DiscoverGenre(id: "bachata", name: "Bachata", icon: "music.mic", playlistQuery: "Bachata"),
        DiscoverGenre(id: "salsa", name: "Salsa", icon: "music.note", playlistQuery: "Salsa"),
        DiscoverGenre(id: "reggae", name: "Reggae", icon: "sun.max.fill", chartId: 144),
        DiscoverGenre(id: "jazz", name: "Jazz", icon: "music.note.house.fill", chartId: 129),
        DiscoverGenre(id: "clasica", name: "Clásica", icon: "pianokeys", chartId: 98),
        DiscoverGenre(id: "country", name: "Country", icon: "leaf.fill", chartId: 84),
    ]

    static func byId(_ id: String) -> DiscoverGenre? { all.first { $0.id == id } }

    /// Traduce el género que traen tus archivos ("Regional Mexicano", "Hip-Hop", "Banda"…).
    static func detect(_ label: String) -> DiscoverGenre? {
        let g = label.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
        let rules: [(String, [String])] = [
            ("corridos", ["corrido"]),
            ("banda", ["banda", "sinaloense", "tambora"]),
            ("norteno", ["norte", "tejano", "grupero"]),
            ("regional", ["regional", "mexican", "ranchera", "mariachi", "sierreno"]),
            ("cumbia", ["cumbia"]),
            ("reggaeton", ["reggaeton", "regueton", "reguet", "urbano", "dembow", "latin urban"]),
            ("bachata", ["bachata"]),
            ("salsa", ["salsa", "tropical", "merengue"]),
            ("latina", ["latin", "latina", "latino"]),
            ("rap", ["rap", "hip", "trap"]),
            ("metal", ["metal"]),
            ("pop", ["pop"]),
            ("rock", ["rock", "punk"]),
            ("electro", ["electr", "house", "techno", "edm", "trance"]),
            ("dance", ["dance", "disco"]),
            ("rnb", ["r&b", "rnb", "soul", "funk"]),
            ("alternativo", ["altern", "indie"]),
            ("reggae", ["reggae", "ska"]),
            ("jazz", ["jazz"]),
            ("clasica", ["clasic", "classic", "orquest"]),
            ("country", ["country"]),
        ]
        for (id, words) in rules where words.contains(where: { g.contains($0) }) {
            return byId(id)
        }
        return nil
    }

    static func fromDeezer(genreId: Int) -> DiscoverGenre? { all.first { $0.chartId == genreId } }
}

private struct DiscoverCache: Codable {
    let date: Date
    let key: String
    let sections: [DiscoverSection]
    let youtube: [YTVideo]
    let detectedGenre: String?
    let basedOn: [String]
}

struct DiscoverError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - Servicio

/// Pestaña Descubrir: tu género, recomendaciones y tendencias (Deezer, Apple Music y YouTube).
@MainActor
final class DiscoverService: ObservableObject {
    static let shared = DiscoverService()

    @Published private(set) var sections: [DiscoverSection] = []
    @Published private(set) var youtubeTrending: [YTVideo] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var detectedGenre: DiscoverGenre?
    @Published private(set) var basedOnArtists: [String] = []
    /// Canciones que ya tienes ("título|artista"), para marcarlas con ✓.
    @Published private(set) var owned: Set<String> = []

    nonisolated static let genrePref = "discover.genre"
    nonisolated static let linkPref = "discover.linkKind"

    private static let cacheFile = Paths.caches.appendingPathComponent("discover.json")
    private static let cacheHours: Double = 6

    private init() {
        if let data = try? Data(contentsOf: Self.cacheFile),
           let cache = try? JSONDecoder().decode(DiscoverCache.self, from: data) {
            sections = cache.sections
            youtubeTrending = cache.youtube
            lastUpdated = cache.date
            detectedGenre = cache.detectedGenre.flatMap(DiscoverGenre.byId)
            basedOnArtists = cache.basedOn
        }
    }

    /// Género elegido en el menú, o el que más escuchas.
    var currentGenre: DiscoverGenre {
        let chosen = UserDefaults.standard.string(forKey: Self.genrePref) ?? ""
        return DiscoverGenre.byId(chosen) ?? detectedGenre ?? DiscoverGenre.byId("latina")!
    }

    var isGenreAutomatic: Bool { (UserDefaults.standard.string(forKey: Self.genrePref) ?? "").isEmpty }

    func setGenre(_ genre: DiscoverGenre?) {
        UserDefaults.standard.set(genre?.id ?? "", forKey: Self.genrePref)
        objectWillChange.send()
        Task { await reloadGenreSection() }
    }

    func section(_ kind: DiscoverSection.Kind) -> DiscoverSection? { sections.first { $0.kind == kind } }

    func isOwned(_ track: DiscoverTrack) -> Bool { Self.isOwned(track, in: owned) }

    /// Vuelve a revisar qué canciones ya tienes (al abrir la pestaña).
    func refreshOwned() {
        let keys = Self.ownedKeys()
        if keys != owned { owned = keys }
    }

    // MARK: Cargar todo

    func load(force: Bool = false) async {
        guard !isLoading else { return }
        let topArtists = LibraryStore.shared.monthlyTopArtists(limit: 3)
        let region = (UserDefaults.standard.string(forKey: Pref.ytRegion) ?? "MX").lowercased()
        let key = ([region, UserDefaults.standard.string(forKey: Self.genrePref) ?? ""] + topArtists).joined(separator: "|")
        if !force, let date = lastUpdated, Date().timeIntervalSince(date) < Self.cacheHours * 3600, !sections.isEmpty,
           let cache = readCache(), cache.key == key {
            return
        }
        isLoading = true
        lastError = nil
        defer { isLoading = false }

        // Tu género: el que eliges o el que más escuchas.
        let detected = await detectFavoriteGenre(topArtists: topArtists)
        detectedGenre = detected
        let genre = currentGenre

        let owned = Self.ownedKeys()
        self.owned = owned
        async let genreTracks = Self.tracks(for: genre)
        async let forYou = Self.recommendations(for: topArtists, owned: owned)
        async let more = Self.moreFrom(artists: topArtists, owned: owned)
        async let country = Self.appleMostPlayed(country: region, limit: 40)
        async let tiktok = Self.playlistTracks(queries: ["TikTok Viral", "Virales TikTok", "TikTok Hits"])
        async let reels = Self.playlistTracks(queries: ["Instagram Reels", "Reels Hits", "Reels"])
        async let global = Self.deezerChart(genreId: 0, limit: 40)
        async let youtube = Self.youtubeTrending()

        var result: [DiscoverSection] = []
        var errors: [String] = []
        func add(_ kind: DiscoverSection.Kind, _ title: String, _ subtitle: String, _ outcome: Result<[DiscoverTrack], Error>) {
            switch outcome {
            case .success(let tracks) where !tracks.isEmpty:
                result.append(DiscoverSection(kind: kind, title: title, subtitle: subtitle, tracks: tracks))
            case .failure(let error):
                errors.append(error.localizedDescription)
            default:
                break
            }
        }

        add(.genre, "Lo mejor de \(genre.name)", isGenreAutomatic ? "Tu género favorito" : "El género que elegiste", await genreTracks)
        let artistsText = Self.joinNames(topArtists)
        add(.forYou, "Te podría interesar", topArtists.isEmpty ? "Artistas populares parecidos a lo que escuchas" : "Porque escuchas a \(artistsText)", await forYou)
        add(.moreFromArtists, "Más de tus artistas", "Canciones que aún no tienes", await more)
        add(.trendingCountry, "Tendencia en \(Self.countryName(region))", "Lo más escuchado hoy (Apple Music)", await country)
        add(.tiktok, "Virales en TikTok", "Lo que más suena en TikTok", await tiktok)
        add(.reels, "Lo que suena en Instagram", "Canciones de moda en Reels", await reels)
        add(.global, "Top en Deezer", "Lo más escuchado hoy en Deezer", await global)
        let videos = (try? await youtube.get()) ?? []

        if result.isEmpty && videos.isEmpty {
            lastError = errors.first ?? "No se pudo cargar Descubrir. Revisa tu conexión a internet."
            return
        }
        sections = result
        youtubeTrending = videos
        basedOnArtists = topArtists
        lastUpdated = Date()
        writeCache(DiscoverCache(date: Date(), key: key, sections: result, youtube: videos, detectedGenre: detected?.id, basedOn: topArtists))
    }

    /// Recarga solo la sección del género (al cambiarlo en el menú).
    func reloadGenreSection() async {
        let genre = currentGenre
        let outcome = await Self.tracks(for: genre)
        guard case .success(let tracks) = outcome, !tracks.isEmpty else {
            if case .failure(let error) = outcome { AppState.shared.showToast(error.localizedDescription, isError: true) }
            return
        }
        let section = DiscoverSection(kind: .genre, title: "Lo mejor de \(genre.name)", subtitle: isGenreAutomatic ? "Tu género favorito" : "El género que elegiste", tracks: tracks)
        if let index = sections.firstIndex(where: { $0.kind == .genre }) {
            sections[index] = section
        } else {
            sections.insert(section, at: 0)
        }
        let region = (UserDefaults.standard.string(forKey: Pref.ytRegion) ?? "MX").lowercased()
        let key = ([region, UserDefaults.standard.string(forKey: Self.genrePref) ?? ""] + basedOnArtists).joined(separator: "|")
        writeCache(DiscoverCache(date: lastUpdated ?? Date(), key: key, sections: sections, youtube: youtubeTrending, detectedGenre: detectedGenre?.id, basedOn: basedOnArtists))
    }

    // MARK: Búsqueda

    func search(_ query: String) async throws -> (tracks: [DiscoverTrack], artists: [DiscoverArtist]) {
        let q = query.trimmed
        guard !q.isEmpty else { return ([], []) }
        async let tracks: [DZTrack] = Self.deezerList(path: "/search", items: [URLQueryItem(name: "q", value: q), URLQueryItem(name: "limit", value: "50")])
        async let artists: [DZArtist] = Self.deezerList(path: "/search/artist", items: [URLQueryItem(name: "q", value: q), URLQueryItem(name: "limit", value: "8")])
        let foundTracks = try await tracks.map(Self.makeTrack)
        let foundArtists = ((try? await artists) ?? []).map(Self.makeArtist)
        return (foundTracks, foundArtists)
    }

    func artistTop(_ artistId: Int) async throws -> [DiscoverTrack] {
        let list: [DZTrack] = try await Self.deezerList(path: "/artist/\(artistId)/top", items: [URLQueryItem(name: "limit", value: "30")])
        return list.map(Self.makeTrack)
    }

    func relatedArtists(_ artistId: Int) async throws -> [DiscoverArtist] {
        let list: [DZArtist] = try await Self.deezerList(path: "/artist/\(artistId)/related", items: [URLQueryItem(name: "limit", value: "12")])
        return list.map(Self.makeArtist)
    }

    /// Las canciones de Apple Music no traen adelanto: se busca en iTunes cuando lo pides.
    func previewURL(for track: DiscoverTrack, forceFresh: Bool = false) async -> URL? {
        if track.source == .deezer, let url = track.previewURL {
            // Los adelantos de Deezer caducan: si el enlace guardado ya venció, se pide uno nuevo.
            if !forceFresh && !Self.isExpired(url) { return url }
            if let fresh = await Self.freshDeezerPreview(track.id) { return fresh }
        } else if let url = track.previewURL {
            return url
        }
        if track.source == .apple, let id = track.id.split(separator: "-").last {
            let region = (UserDefaults.standard.string(forKey: Pref.ytRegion) ?? "MX").lowercased()
            if let url = URL(string: "https://itunes.apple.com/lookup?id=\(id)&country=\(region)") {
                do {
                    let (data, _) = try await URLSession.shared.data(from: url)
                    if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let first = (json["results"] as? [[String: Any]])?.first,
                       let preview = first["previewUrl"] as? String,
                       let previewURL = URL(string: preview) {
                        return previewURL
                    }
                } catch {}
            }
        }
        // Último recurso: la misma canción en Deezer.
        do {
            let found = try await search("\(track.artist) \(track.title)")
            return found.tracks.first(where: { $0.previewURL != nil })?.previewURL
        } catch {
            return nil
        }
    }

    // MARK: Enlaces para compartir

    enum LinkKind: String, CaseIterable, Identifiable {
        case youtube, youtubeMusic, deezer, spotify, appleMusic
        var id: String { rawValue }
        var label: String {
            switch self {
            case .youtube: return "YouTube"
            case .youtubeMusic: return "YouTube Music"
            case .deezer: return "Deezer"
            case .spotify: return "Spotify"
            case .appleMusic: return "Apple Music"
            }
        }
        var icon: String {
            switch self {
            case .youtube: return "play.rectangle.fill"
            case .youtubeMusic: return "music.note"
            case .deezer: return "waveform"
            case .spotify: return "dot.radiowaves.left.and.right"
            case .appleMusic: return "applelogo"
            }
        }
    }

    /// Enlace de la canción en el servicio elegido. En YouTube busca el video exacto si tienes clave.
    func link(for track: DiscoverTrack, kind: LinkKind) async -> URL {
        let text = track.searchText
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?/#")
        let encoded = text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
        let region = (UserDefaults.standard.string(forKey: Pref.ytRegion) ?? "MX").lowercased()
        switch kind {
        case .youtube, .youtubeMusic:
            if track.source == .youtube, let own = track.link {
                let value = kind == .youtube ? own : own.replacingOccurrences(of: "https://youtu.be/", with: "https://music.youtube.com/watch?v=")
                if let url = URL(string: value) { return url }
            }
            if let video = await YouTubeService.shared.firstVideo(for: text) {
                return kind == .youtube ? (URL(string: video.shortURL) ?? video.watchURL) : video.musicURL
            }
            return URL(string: kind == .youtube
                ? "https://www.youtube.com/results?search_query=\(encoded)"
                : "https://music.youtube.com/search?q=\(encoded)")!
        case .deezer:
            if track.source == .deezer, let link = track.link, let url = URL(string: link) { return url }
            if let url = await Self.deezerTrackLink(title: track.title, artist: track.artist) { return url }
            return URL(string: "https://www.deezer.com/search/\(encoded)")!
        case .spotify:
            if track.source == .spotify, let link = track.link, let url = URL(string: link) { return url }
            return URL(string: "https://open.spotify.com/search/\(encoded)")!
        case .appleMusic:
            if track.source == .apple, let link = track.link, let url = URL(string: link) { return url }
            return URL(string: "https://music.apple.com/\(region)/search?term=\(encoded)")!
        }
    }

    /// Enlace exacto en Deezer de una canción que viene de otro servicio.
    private nonisolated static func deezerTrackLink(title: String, artist: String) async -> URL? {
        struct Hit: Decodable {
            struct Artist: Decodable { let name: String }
            let title: String
            let link: String
            let artist: Artist
        }
        let query = [URLQueryItem(name: "q", value: "\(artist) \(title)"), URLQueryItem(name: "limit", value: "10")]
        guard let hits: [Hit] = try? await deezerList(path: "/search", items: query) else { return nil }
        let wantedTitle = Song.normalizeTitle(title)
        let wantedArtist = Song.normalizeArtist(artist)
        let found = hits.first {
            Song.normalizeTitle($0.title) == wantedTitle && Song.normalizeArtist($0.artist.name) == wantedArtist
        }
        return found.flatMap { URL(string: $0.link) }
    }

    // MARK: Tu género

    private func detectFavoriteGenre(topArtists: [String]) async -> DiscoverGenre? {
        var scores: [String: Int] = [:]
        for song in LibraryStore.shared.library {
            guard let label = song.genre, let genre = DiscoverGenre.detect(label) else { continue }
            scores[genre.id, default: 0] += 1 + song.playCount
        }
        if let best = scores.max(by: { $0.value < $1.value }), best.value >= 3 {
            return DiscoverGenre.byId(best.key)
        }
        // Sin géneros en tus archivos: se usa el género de los álbumes de tu artista más escuchado.
        guard let artist = topArtists.first else { return detectedGenre }
        do {
            let found: [DZArtist] = try await Self.deezerList(path: "/search/artist", items: [URLQueryItem(name: "q", value: artist), URLQueryItem(name: "limit", value: "1")])
            guard let id = found.first?.id else { return detectedGenre }
            let albums: [DZAlbum] = try await Self.deezerList(path: "/artist/\(id)/albums", items: [URLQueryItem(name: "limit", value: "10")])
            var counts: [Int: Int] = [:]
            for album in albums {
                if let g = album.genre_id, g > 0 { counts[g, default: 0] += 1 }
            }
            if let best = counts.max(by: { $0.value < $1.value }) {
                return DiscoverGenre.fromDeezer(genreId: best.key) ?? detectedGenre
            }
        } catch {}
        return detectedGenre
    }

    // MARK: Cache

    private func readCache() -> DiscoverCache? {
        guard let data = try? Data(contentsOf: Self.cacheFile) else { return nil }
        return try? JSONDecoder().decode(DiscoverCache.self, from: data)
    }

    private func writeCache(_ cache: DiscoverCache) {
        if let data = try? JSONEncoder().encode(cache) {
            try? data.write(to: Self.cacheFile, options: .atomic)
        }
    }

    // MARK: - Fuentes (Deezer, Apple Music, YouTube)

    /// Claves "título|artista" de lo que ya tienes, para no recomendártelo.
    static func ownedKeys() -> Set<String> {
        Set(LibraryStore.shared.library.map { Song.normalizeTitle($0.title) + "|" + Song.normalizeArtist($0.artistList.first ?? $0.artist) })
    }

    static func isOwned(_ track: DiscoverTrack, in owned: Set<String>) -> Bool {
        owned.contains(Song.normalizeTitle(track.title) + "|" + Song.normalizeArtist(track.artist))
    }

    private nonisolated static func tracks(for genre: DiscoverGenre) async -> Result<[DiscoverTrack], Error> {
        if let query = genre.playlistQuery {
            let outcome = await playlistTracks(queries: ["Top \(query)", query, "\(query) Éxitos"])
            if case .success(let list) = outcome, !list.isEmpty { return outcome }
        }
        return await deezerChart(genreId: genre.chartId ?? 197, limit: 40)
    }

    private nonisolated static func deezerChart(genreId: Int, limit: Int) async -> Result<[DiscoverTrack], Error> {
        do {
            let list: [DZTrack] = try await deezerList(path: "/chart/\(genreId)/tracks", items: [URLQueryItem(name: "limit", value: String(limit))])
            return .success(list.map(makeTrack))
        } catch {
            return .failure(error)
        }
    }

    /// Busca una playlist (por ejemplo "TikTok Viral") y devuelve sus canciones.
    private nonisolated static func playlistTracks(queries: [String]) async -> Result<[DiscoverTrack], Error> {
        var lastError: Error?
        for query in queries {
            do {
                let playlists: [DZPlaylist] = try await deezerList(path: "/search/playlist", items: [URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: "10")])
                let candidates = playlists.filter { ($0.nb_tracks ?? 0) >= 15 }
                // Se prefieren las playlists que arma el equipo editorial de Deezer.
                let chosen = candidates.first { ($0.user?.name ?? "").localizedCaseInsensitiveContains("deezer") } ?? candidates.first
                guard let playlist = chosen else { continue }
                let tracks: [DZTrack] = try await deezerList(path: "/playlist/\(playlist.id)/tracks", items: [URLQueryItem(name: "limit", value: "40")])
                let list = tracks.map(makeTrack)
                if !list.isEmpty { return .success(list) }
            } catch {
                lastError = error
            }
        }
        if let lastError { return .failure(lastError) }
        return .success([])
    }

    /// Artistas parecidos a los que más escuchas y sus canciones más populares.
    private nonisolated static func recommendations(for artists: [String], owned: Set<String>) async -> Result<[DiscoverTrack], Error> {
        do {
            var seeds: [Int] = []
            for name in artists.prefix(3) {
                let found: [DZArtist] = try await deezerList(path: "/search/artist", items: [URLQueryItem(name: "q", value: name), URLQueryItem(name: "limit", value: "1")])
                if let id = found.first?.id { seeds.append(id) }
            }
            if seeds.isEmpty {
                // Sin historial todavía: canciones populares en general.
                return await deezerChart(genreId: 0, limit: 25)
            }
            var related: [Int] = []
            let seedSet = Set(seeds)
            for seed in seeds {
                let list: [DZArtist] = try await deezerList(path: "/artist/\(seed)/related", items: [URLQueryItem(name: "limit", value: "5")])
                for artist in list.prefix(4) where !seedSet.contains(artist.id) && !related.contains(artist.id) {
                    related.append(artist.id)
                }
            }
            var result: [DiscoverTrack] = []
            var seen = Set<String>()
            for artistId in related.prefix(10) {
                let top: [DZTrack] = try await deezerList(path: "/artist/\(artistId)/top", items: [URLQueryItem(name: "limit", value: "4")])
                for track in top.map(makeTrack).filter({ !isOwnedNonisolated($0, owned) }).prefix(2) where seen.insert(track.id).inserted {
                    result.append(track)
                }
            }
            return .success(result)
        } catch {
            return .failure(error)
        }
    }

    /// Canciones populares de tus artistas que todavía no están en tu biblioteca.
    private nonisolated static func moreFrom(artists: [String], owned: Set<String>) async -> Result<[DiscoverTrack], Error> {
        guard !artists.isEmpty else { return .success([]) }
        do {
            var perArtist: [[DiscoverTrack]] = []
            for name in artists.prefix(3) {
                let found: [DZArtist] = try await deezerList(path: "/search/artist", items: [URLQueryItem(name: "q", value: name), URLQueryItem(name: "limit", value: "1")])
                guard let id = found.first?.id else { continue }
                let top: [DZTrack] = try await deezerList(path: "/artist/\(id)/top", items: [URLQueryItem(name: "limit", value: "15")])
                perArtist.append(top.map(makeTrack).filter { !isOwnedNonisolated($0, owned) })
            }
            // Se intercalan para que no salgan todas del mismo artista seguidas.
            var result: [DiscoverTrack] = []
            var seen = Set<String>()
            var round = 0
            while result.count < 24, perArtist.contains(where: { $0.count > round }) {
                for list in perArtist where list.count > round {
                    let track = list[round]
                    if seen.insert(Song.normalizeTitle(track.title)).inserted { result.append(track) }
                }
                round += 1
            }
            return .success(result)
        } catch {
            return .failure(error)
        }
    }

    private nonisolated static func isOwnedNonisolated(_ track: DiscoverTrack, _ owned: Set<String>) -> Bool {
        owned.contains(Song.normalizeTitle(track.title) + "|" + Song.normalizeArtist(track.artist))
    }

    /// Lo más escuchado del país en Apple Music.
    private nonisolated static func appleMostPlayed(country: String, limit: Int) async -> Result<[DiscoverTrack], Error> {
        guard let url = URL(string: "https://rss.marketingtools.apple.com/api/v2/\(country)/music/most-played/\(limit)/songs.json") else {
            return .success([])
        }
        do {
            let (data, _) = try await fetch(url)
            let feed = try JSONDecoder().decode(AppleFeed.self, from: data)
            let list = feed.feed.results.map { item in
                DiscoverTrack(
                    id: "am-\(item.id)",
                    source: .apple,
                    title: item.name,
                    artist: item.artistName,
                    artwork: item.artworkUrl100?.replacingOccurrences(of: "100x100bb", with: "300x300bb"),
                    link: item.url
                )
            }
            return .success(list)
        } catch {
            return .failure(error)
        }
    }

    private nonisolated static func youtubeTrending() async -> Result<[YTVideo], Error> {
        do {
            return .success(try await YouTubeService.shared.trending())
        } catch {
            return .failure(error)
        }
    }

    // MARK: Red

    /// Los enlaces de adelanto de Deezer traen "exp=<fecha>" y dejan de funcionar después.
    nonisolated static func isExpired(_ url: URL) -> Bool {
        let text = url.absoluteString
        guard let range = text.range(of: "exp=") else { return false }
        let digits = text[range.upperBound...].prefix(while: { $0.isNumber })
        guard let expires = TimeInterval(String(digits)) else { return false }
        return Date().timeIntervalSince1970 > expires - 120
    }

    private nonisolated static func freshDeezerPreview(_ trackId: String) async -> URL? {
        guard let id = trackId.split(separator: "-").last, let url = URL(string: "https://api.deezer.com/track/\(id)") else { return nil }
        do {
            let (data, _) = try await fetch(url)
            let track = try JSONDecoder().decode(DZTrack.self, from: data)
            guard let preview = track.preview, !preview.isEmpty else { return nil }
            return URL(string: preview)
        } catch {
            return nil
        }
    }

    private nonisolated static func fetch(_ url: URL) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        do {
            return try await URLSession.shared.data(for: request)
        } catch {
            throw DiscoverError(message: "Sin conexión a internet.")
        }
    }

    nonisolated static func deezerList<T: Decodable>(path: String, items: [URLQueryItem]) async throws -> [T] {
        var components = URLComponents(string: "https://api.deezer.com")
        components?.path = path
        components?.queryItems = items
        guard let url = components?.url else { throw DiscoverError(message: "Búsqueda inválida.") }
        let (data, response) = try await fetch(url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw DiscoverError(message: "Deezer respondió con un error (\(status)).") }
        let decoded = try JSONDecoder().decode(DZList<T>.self, from: data)
        if let error = decoded.error {
            if error.code == 4 { throw DiscoverError(message: "Demasiadas búsquedas seguidas. Espera unos segundos.") }
            throw DiscoverError(message: error.message ?? "Deezer respondió con un error.")
        }
        return decoded.data ?? []
    }

    nonisolated static func makeTrack(_ t: DZTrack) -> DiscoverTrack {
        DiscoverTrack(
            id: "dz-\(t.id)",
            source: .deezer,
            title: t.title_short?.nilIfEmpty ?? t.title,
            artist: t.artist?.name ?? "Artista desconocido",
            album: t.album?.title,
            artwork: t.album?.cover_medium ?? t.album?.cover_big ?? t.artist?.picture_medium,
            preview: t.preview,
            link: t.link,
            duration: t.duration,
            artistId: t.artist?.id
        )
    }

    private nonisolated static func makeArtist(_ a: DZArtist) -> DiscoverArtist {
        DiscoverArtist(id: a.id, name: a.name, picture: a.picture_medium ?? a.picture_big, fans: a.nb_fan, link: a.link)
    }

    static func joinNames(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " y " + names.last!
        }
    }

    static func countryName(_ code: String) -> String {
        let names = ["mx": "México", "us": "Estados Unidos", "es": "España", "ar": "Argentina", "co": "Colombia", "cl": "Chile",
                     "pe": "Perú", "ve": "Venezuela", "gt": "Guatemala", "do": "República Dominicana", "pr": "Puerto Rico",
                     "ec": "Ecuador", "br": "Brasil"]
        return names[code.lowercased()] ?? code.uppercased()
    }
}

// MARK: - Respuestas de las APIs

private struct DZList<T: Decodable>: Decodable {
    let data: [T]?
    let error: DZError?
}

private struct DZError: Decodable {
    let type: String?
    let message: String?
    let code: Int?
}

struct DZTrack: Decodable {
    let id: Int
    let title: String
    let title_short: String?
    let link: String?
    let preview: String?
    let duration: Int?
    let artist: DZArtistRef?
    let album: DZAlbumRef?
}

struct DZArtistRef: Decodable {
    let id: Int?
    let name: String
    let picture_medium: String?
}

struct DZAlbumRef: Decodable {
    let id: Int?
    let title: String?
    let cover_medium: String?
    let cover_big: String?
}

struct DZArtist: Decodable {
    let id: Int
    let name: String
    let picture_medium: String?
    let picture_big: String?
    let nb_fan: Int?
    let link: String?
}

struct DZPlaylist: Decodable {
    let id: Int
    let title: String
    let nb_tracks: Int?
    let user: DZUser?
}

struct DZUser: Decodable {
    let id: Int?
    let name: String?
}

struct DZAlbum: Decodable {
    let id: Int
    let genre_id: Int?
}

private struct AppleFeed: Decodable {
    struct Feed: Decodable { let results: [Item] }
    struct Item: Decodable {
        let id: String
        let name: String
        let artistName: String
        let artworkUrl100: String?
        let url: String?
    }
    let feed: Feed
}
