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

    var isDownloaded: Bool { localFileName != nil }

    static let unknownArtist = "Artista desconocido"
    static let untitled = "Audio sin título"

    static let audioExtensions: Set<String> = [
        "mp3", "m4a", "aac", "flac", "wav", "aif", "aiff", "aifc", "alac", "caf", "ogg", "oga", "opus", "m4b", "wma", "mp2", "amr"
    ]

    static func fileExtension(forMime mime: String) -> String {
        switch mime.lowercased() {
        case "audio/mpeg", "audio/mp3": return "mp3"
        case "audio/mp4", "audio/x-m4a", "audio/m4a", "audio/aac": return "m4a"
        case "audio/flac", "audio/x-flac": return "flac"
        case "audio/wav", "audio/x-wav", "audio/wave": return "wav"
        case "audio/ogg": return "ogg"
        case "audio/opus": return "opus"
        case "audio/aiff", "audio/x-aiff": return "aiff"
        default: return "mp3"
        }
    }

    /// Convierte un mensaje de TDLib (audio o documento de audio) en una canción.
    static func from(message m: TDObject, chatId: Int64, chatTitle: String) -> Song? {
        guard let content = m.obj("content") else { return nil }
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
            guard let audio = content.obj("audio") else { return nil }
            title = audio.str("title").trimmed
            artist = audio.str("performer").trimmed
            fileName = audio.str("file_name")
            mime = audio.str("mime_type")
            duration = Double(audio.i64("duration"))
            file = audio.obj("audio")
            mini = audio.obj("album_cover_minithumbnail")?.str("data")
            thumbFile = audio.obj("album_cover_thumbnail")?.obj("file")
        case "messageDocument":
            guard let doc = content.obj("document") else { return nil }
            fileName = doc.str("file_name")
            mime = doc.str("mime_type")
            let ext = (fileName as NSString).pathExtension.lowercased()
            guard mime.lowercased().hasPrefix("audio/") || audioExtensions.contains(ext) else { return nil }
            file = doc.obj("document")
            mini = doc.obj("minithumbnail")?.str("data")
            thumbFile = doc.obj("thumbnail")?.obj("file")
        default:
            return nil
        }

        guard let f = file else { return nil }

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

        return Song(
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
            sourceTitle: chatTitle
        )
    }
}

struct Playlist: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var details: String
    var songIds: [String]
    var createdAt: Date
    var updatedAt: Date
}

/// Chat de Telegram que usas como "disco" de música.
struct SourceChat: Identifiable, Codable, Hashable {
    var id: Int64
    var title: String
    var kind: String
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

enum SongSort: String, CaseIterable, Identifiable {
    case recent, title, artist, mostPlayed
    var id: String { rawValue }
    var label: String {
        switch self {
        case .recent: return "Agregadas recientemente"
        case .title: return "Título"
        case .artist: return "Artista"
        case .mostPlayed: return "Más escuchadas"
        }
    }

    func sort(_ songs: [Song]) -> [Song] {
        switch self {
        case .recent:
            return songs.sorted { $0.dateAdded > $1.dateAdded }
        case .title:
            return songs.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .artist:
            return songs.sorted {
                let c = $0.artist.localizedCaseInsensitiveCompare($1.artist)
                if c == .orderedSame { return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                return c == .orderedAscending
            }
        case .mostPlayed:
            return songs.sorted { $0.playCount == $1.playCount ? $0.dateAdded > $1.dateAdded : $0.playCount > $1.playCount }
        }
    }
}

struct TGChat: Identifiable, Hashable {
    let id: Int64
    let title: String
    let kind: String
    let miniThumb: String?
    let isSavedMessages: Bool
}

extension Song {
    func matches(_ query: String) -> Bool {
        let q = query.trimmed
        if q.isEmpty { return true }
        return title.localizedStandardContains(q)
            || artist.localizedStandardContains(q)
            || (album?.localizedStandardContains(q) ?? false)
            || fileName.localizedStandardContains(q)
    }
}
