import Foundation

/// Una canción guardada en uno de tus chats de Telegram.
struct Song: Identifiable, Codable, Hashable {
    var id: String               // "<chatId>_<messageId>"
    var chatId: Int64
    var messageId: Int64
    var fileId: Int
    var thumbFileId: Int?
    var title: String
    var artist: String
    var album: String?
    var duration: Double
    var fileName: String
    var mimeType: String
    var size: Int64
    var miniThumb: String?       // miniatura JPEG en base64 que manda Telegram
    var dateAdded: Date
    var localFileName: String?   // archivo descargado en "Música sin conexión"
    var sourceTitle: String
    var playCount: Int = 0
    var lastPlayed: Date?
    var hasCover: Bool = false
    // Campos nuevos (opcionales para que la biblioteca anterior siga abriendo)
    var uniqueId: String?        // identificador único del archivo en Telegram (detecta copias exactas)
    var genre: String?

    var isDownloaded: Bool { localFileName != nil }

    static let unknownArtist = "Artista desconocido"
    static let untitled = "Audio sin título"

    // MARK: Formatos

    /// Formatos de audio que el iPhone puede reproducir.
    static let playableExtensions: Set<String> = [
        "mp3", "m4a", "m4b", "m4r", "aac", "adts", "flac", "wav", "wave", "aif", "aiff", "aifc",
        "caf", "alac", "ac3", "eac3", "ec3", "amr", "mp2", "mpga", "3ga",
    ]

    /// Formatos de audio que existen pero el iPhone no reproduce.
    static let unsupportedExtensions: Set<String> = [
        "ogg", "oga", "opus", "wma", "ape", "wv", "mka", "dsf", "dff", "ra", "mpc", "spx",
    ]

    static let unsupportedMimes: Set<String> = [
        "audio/ogg", "audio/opus", "audio/x-ms-wma", "audio/vorbis", "audio/x-ape", "audio/webm",
    ]

    static func fileExtension(forMime mime: String) -> String {
        switch mime.lowercased() {
        case "audio/mpeg", "audio/mp3", "audio/mpeg3", "audio/x-mpeg-3": return "mp3"
        case "audio/mp4", "audio/x-m4a", "audio/m4a", "audio/aac", "audio/aacp", "audio/x-aac": return "m4a"
        case "audio/flac", "audio/x-flac": return "flac"
        case "audio/wav", "audio/x-wav", "audio/wave", "audio/vnd.wave": return "wav"
        case "audio/aiff", "audio/x-aiff": return "aiff"
        case "audio/x-caf": return "caf"
        case "audio/ac3": return "ac3"
        case "audio/amr": return "amr"
        default: return "mp3"
        }
    }

    var fileExtension: String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return ext.isEmpty ? Song.fileExtension(forMime: mimeType) : ext
    }

    var formatLabel: String {
        switch fileExtension {
        case "m4a", "m4b", "aac", "adts": return "AAC"
        case "aif", "aiff", "aifc": return "AIFF"
        case "wav", "wave": return "WAV"
        default: return fileExtension.uppercased()
        }
    }

    var isLossless: Bool {
        ["flac", "wav", "wave", "aif", "aiff", "aifc", "alac"].contains(fileExtension)
    }

    var bitrateKbps: Int? {
        guard duration > 1, size > 0 else { return nil }
        return Int((Double(size) * 8 / duration / 1000).rounded())
    }

    var qualityLabel: String {
        if isLossless { return "\(formatLabel) · sin pérdida" }
        if let kbps = bitrateKbps { return "\(formatLabel) · \(kbps) kbps" }
        return formatLabel
    }

    enum Classification {
        case song(Song)
        case unsupported
        case notAudio
    }

    /// Convierte un mensaje de TDLib en canción. Solo acepta audio; videos, imágenes y otros archivos se ignoran.
    static func classify(message m: TDObject, chatId: Int64, chatTitle: String) -> Classification {
        guard let content = m.obj("content") else { return .notAudio }
        let messageId = m.i64("id")
        let date = Date(timeIntervalSince1970: TimeInterval(m.i64("date")))

        var title = ""
        var artist = ""
        var fileName = ""
        var mime = ""
        var duration = 0.0
        var file: TDObject?
        var mini: String?
        var thumbFile: TDObject?

        switch content.tdType {
        case "messageAudio":
            guard let audio = content.obj("audio") else { return .notAudio }
            title = audio.str("title").trimmed
            artist = audio.str("performer").trimmed
            fileName = audio.str("file_name")
            mime = audio.str("mime_type").lowercased()
            duration = Double(audio.i64("duration"))
            file = audio.obj("audio")
            mini = audio.obj("album_cover_minithumbnail")?.str("data")
            thumbFile = audio.obj("album_cover_thumbnail")?.obj("file")
            let ext = (fileName as NSString).pathExtension.lowercased()
            if unsupportedExtensions.contains(ext) || unsupportedMimes.contains(mime) { return .unsupported }
            if mime.hasPrefix("video/") || mime.hasPrefix("image/") { return .notAudio }
        case "messageDocument":
            guard let doc = content.obj("document") else { return .notAudio }
            fileName = doc.str("file_name")
            mime = doc.str("mime_type").lowercased()
            let ext = (fileName as NSString).pathExtension.lowercased()
            if mime.hasPrefix("video/") || mime.hasPrefix("image/") || mime.hasPrefix("text/") { return .notAudio }
            if unsupportedExtensions.contains(ext) || unsupportedMimes.contains(mime) {
                return mime.hasPrefix("audio/") || unsupportedExtensions.contains(ext) ? .unsupported : .notAudio
            }
            let videoExtensions: Set<String> = ["mp4", "mov", "mkv", "avi", "webm", "m4v", "3gp", "flv", "wmv"]
            var looksLikeAudio = playableExtensions.contains(ext)
            if !looksLikeAudio && mime.hasPrefix("audio/") && !videoExtensions.contains(ext) {
                looksLikeAudio = true
            }
            guard looksLikeAudio else { return .notAudio }
            file = doc.obj("document")
            mini = doc.obj("minithumbnail")?.str("data")
            thumbFile = doc.obj("thumbnail")?.obj("file")
        default:
            return .notAudio
        }

        guard let f = file else { return .notAudio }

        // Si el audio no trae etiquetas, intenta "Artista - Título" desde el nombre del archivo.
        let baseName = (fileName as NSString).deletingPathExtension
            .replacingOccurrences(of: "_", with: " ")
            .trimmed
        if title.isEmpty {
            let parts = baseName.components(separatedBy: " - ")
            if parts.count >= 2 {
                if artist.isEmpty { artist = parts[0].trimmed }
                title = parts.dropFirst().joined(separator: " - ").trimmed
            } else {
                title = baseName
            }
        }
        if title.isEmpty { title = untitled }
        if artist.isEmpty { artist = unknownArtist }
        if fileName.isEmpty { fileName = "audio_\(messageId).\(fileExtension(forMime: mime))" }

        let size = f.i64("size") != 0 ? f.i64("size") : f.i64("expected_size")
        let thumbId = thumbFile.map { $0.int("id") }
        let unique = f.obj("remote")?.str("unique_id").nilIfEmpty

        let song = Song(
            id: "\(chatId)_\(messageId)",
            chatId: chatId,
            messageId: messageId,
            fileId: f.int("id"),
            thumbFileId: (thumbId ?? 0) == 0 ? nil : thumbId,
            title: title,
            artist: artist,
            album: nil,
            duration: duration,
            fileName: fileName,
            mimeType: mime,
            size: size,
            miniThumb: mini?.nilIfEmpty,
            dateAdded: date,
            localFileName: nil,
            sourceTitle: chatTitle,
            uniqueId: unique
        )
        return .song(song)
    }

    static func from(message m: TDObject, chatId: Int64, chatTitle: String) -> Song? {
        if case .song(let song) = classify(message: m, chatId: chatId, chatTitle: chatTitle) { return song }
        return nil
    }

    // MARK: Normalización (para detectar duplicados)

    private static let noiseWords = [
        "official", "oficial", "video", "audio", "lyric", "letra", "hd", "hq", "4k", "visualizer",
        "remaster", "explicit", "clean", "mv", "videoclip", "feat", "ft.", "ft ", "prod", "en vivo", "live",
    ]

    private static let bracketRegex = try? NSRegularExpression(pattern: "[\\(\\[\\{]([^\\)\\]\\}]*)[\\)\\]\\}]", options: [])

    /// Título simplificado: sin acentos, mayúsculas ni textos como "(Video Oficial)".
    static func normalizeTitle(_ text: String) -> String {
        var t = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "es_MX"))
        if let regex = bracketRegex {
            let ns = t as NSString
            let matches = regex.matches(in: t, range: NSRange(location: 0, length: ns.length)).reversed()
            for match in matches {
                let inner = ns.substring(with: match.range(at: 1))
                if noiseWords.contains(where: { inner.contains($0) }) {
                    t = (t as NSString).replacingCharacters(in: match.range, with: " ")
                }
            }
        }
        for marker in [" feat. ", " feat ", " ft. ", " ft "] {
            if let range = t.range(of: marker) { t = String(t[..<range.lowerBound]) }
        }
        return collapse(t)
    }

    /// Artista principal simplificado (sin invitados).
    static func normalizeArtist(_ text: String) -> String {
        var t = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "es_MX"))
        for separator in [" feat", " ft.", " ft ", ",", " & ", " x ", " y ", ";", "/"] {
            if let range = t.range(of: separator) { t = String(t[..<range.lowerBound]) }
        }
        return collapse(t)
    }

    private static func collapse(_ text: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(.whitespaces)
        let filtered = String(String.UnicodeScalarView(text.unicodeScalars.filter { allowed.contains($0) }))
        return filtered.split(separator: " ").joined(separator: " ")
    }

    /// Nombre principal de los artistas (para mostrar "Artista(s)").
    var artistList: [String] {
        var text = artist
        for separator in [" feat. ", " feat ", " ft. ", " ft ", " & ", " x ", ", ", ";"] {
            text = text.replacingOccurrences(of: separator, with: "|")
        }
        return text.split(separator: "|").map { String($0).trimmed }.filter { !$0.isEmpty }
    }
}

struct Playlist: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var details: String
    var songIds: [String]
    var createdAt: Date
    var updatedAt: Date
    var coverKey: String?        // portada subida por ti (en la caché de portadas)
    var kind: String?            // nil = normal, "favorites", "mostPlayed"

    var isFavorites: Bool { kind == PlaylistKind.favorites }
    var isMostPlayed: Bool { kind == PlaylistKind.mostPlayed }
}

enum PlaylistKind {
    static let favorites = "favorites"
    static let mostPlayed = "mostPlayed"
}

/// Chat de Telegram que usas como "disco" de música.
struct SourceChat: Identifiable, Codable, Hashable {
    var id: Int64
    var title: String
    var kind: String
    var photoFileId: Int?
    var isSavedMessages: Bool?
}

/// Cada vez que escuchas una canción (sirve para "lo más escuchado del mes").
struct PlayEvent: Codable, Hashable {
    var s: String   // id de la canción
    var d: Date
}

struct ArtistGroup: Identifiable {
    var id: String { name }
    let name: String
    let songs: [Song]
}

struct AlbumGroup: Identifiable {
    var id: String { "\(name)|\(artist)" }
    let name: String
    let artist: String
    let songs: [Song]
}

struct SongGroup: Identifiable {
    var id: String { "\(title)|\(songs.first?.id ?? "")" }
    let title: String
    let songs: [Song]
}

enum SongSort: String, CaseIterable, Identifiable {
    case recent, oldest, mostPlayed, leastPlayed, title, artist, album, genre, duration
    var id: String { rawValue }

    var label: String {
        switch self {
        case .recent: return "Agregadas recientemente"
        case .oldest: return "Agregadas primero"
        case .mostPlayed: return "Más escuchadas"
        case .leastPlayed: return "Menos escuchadas"
        case .title: return "Título"
        case .artist: return "Artista"
        case .album: return "Álbum"
        case .genre: return "Género"
        case .duration: return "Duración"
        }
    }

    var icon: String {
        switch self {
        case .recent: return "clock"
        case .oldest: return "clock.arrow.circlepath"
        case .mostPlayed: return "flame"
        case .leastPlayed: return "tortoise"
        case .title: return "textformat"
        case .artist: return "music.mic"
        case .album: return "square.stack"
        case .genre: return "guitars"
        case .duration: return "timer"
        }
    }

    /// Orden que se muestra agrupado en secciones.
    var groupsIntoSections: Bool { self == .artist || self == .album || self == .genre }

    func sort(_ songs: [Song]) -> [Song] {
        func byTitle(_ a: Song, _ b: Song) -> Bool {
            a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
        switch self {
        case .recent:
            return songs.sorted { $0.dateAdded > $1.dateAdded }
        case .oldest:
            return songs.sorted { $0.dateAdded < $1.dateAdded }
        case .mostPlayed:
            return songs.sorted { $0.playCount == $1.playCount ? $0.dateAdded > $1.dateAdded : $0.playCount > $1.playCount }
        case .leastPlayed:
            return songs.sorted { $0.playCount == $1.playCount ? byTitle($0, $1) : $0.playCount < $1.playCount }
        case .title:
            return songs.sorted(by: byTitle)
        case .artist:
            return songs.sorted {
                let c = $0.artist.localizedCaseInsensitiveCompare($1.artist)
                return c == .orderedSame ? byTitle($0, $1) : c == .orderedAscending
            }
        case .album:
            return songs.sorted {
                let c = ($0.album ?? "~").localizedCaseInsensitiveCompare($1.album ?? "~")
                return c == .orderedSame ? byTitle($0, $1) : c == .orderedAscending
            }
        case .genre:
            return songs.sorted {
                let c = ($0.genre ?? "~").localizedCaseInsensitiveCompare($1.genre ?? "~")
                return c == .orderedSame ? byTitle($0, $1) : c == .orderedAscending
            }
        case .duration:
            return songs.sorted { $0.duration > $1.duration }
        }
    }

    func sectionTitle(for song: Song) -> String {
        switch self {
        case .artist: return song.artist
        case .album: return song.album ?? "Sin álbum"
        case .genre: return song.genre ?? "Sin género"
        default: return ""
        }
    }
}

enum SongFilter: String, CaseIterable, Identifiable {
    case all, favorites, downloaded, duplicates, unplayed
    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "Todas"
        case .favorites: return "Favoritas"
        case .downloaded: return "Descargadas"
        case .duplicates: return "Duplicadas"
        case .unplayed: return "Sin escuchar"
        }
    }

    var icon: String {
        switch self {
        case .all: return "music.note"
        case .favorites: return "heart.fill"
        case .downloaded: return "arrow.down.circle.fill"
        case .duplicates: return "square.on.square"
        case .unplayed: return "sparkles"
        }
    }
}

/// Forma de agrupar canciones para borrar letras o descargas por grupo.
enum GroupKind: String, CaseIterable, Identifiable {
    case chat, artist, album, playlist
    var id: String { rawValue }
    var label: String {
        switch self {
        case .chat: return "Chat"
        case .artist: return "Artista"
        case .album: return "Álbum"
        case .playlist: return "Playlist"
        }
    }
}

struct TGChat: Identifiable, Hashable {
    let id: Int64
    let title: String
    let kind: String
    let miniThumb: String?
    let isSavedMessages: Bool
    var photoFileId: Int? = nil
}

extension Song {
    func matches(_ query: String) -> Bool {
        let q = query.trimmed
        if q.isEmpty { return true }
        return title.localizedStandardContains(q)
            || artist.localizedStandardContains(q)
            || (album?.localizedStandardContains(q) ?? false)
            || (genre?.localizedStandardContains(q) ?? false)
            || fileName.localizedStandardContains(q)
    }
}
