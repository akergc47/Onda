import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

/// Lo que se leyó de una biblioteca (app Música, Spotify o un archivo).
struct ImportedLibrary {
    struct Group: Identifiable {
        let id = UUID()
        let name: String
        let detail: String
        let songs: [Song]
    }
    var songs: [Song] = []
    var albums: [Group] = []
    var playlists: [Group] = []
    var artists: [String] = []

    /// Arma álbumes y artistas a partir de una lista de canciones.
    static func grouped(songs: [Song], playlists: [Group] = []) -> ImportedLibrary {
        var library = ImportedLibrary(songs: songs, playlists: playlists)
        let albums = Dictionary(grouping: songs.filter { !($0.album ?? "").isEmpty }, by: { "\($0.album ?? "")\u{1}\($0.artistList.first ?? $0.artist)" })
        library.albums = albums.values.map { Group(name: $0[0].album ?? "", detail: $0[0].artistList.first ?? $0[0].artist, songs: $0) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        library.artists = Set(songs.map { $0.artistList.first ?? $0.artist }).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return library
    }
}

/// Lee tu biblioteca de Spotify: con tu propia «app» de desarrollador (PKCE) o con un CSV de Exportify.
@MainActor
final class SpotifyImport: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = SpotifyImport()
    static let clientKey = "spotify.clientId"
    static let redirect = "onda://spotify"

    @Published private(set) var status = ""
    @Published private(set) var isReading = false
    private var session: ASWebAuthenticationSession?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }

    func read(clientId: String) async throws -> ImportedLibrary {
        isReading = true
        defer { isReading = false; status = "" }
        status = "Iniciando sesión en Spotify…"
        let token = try await authorize(clientId.trimmed)

        status = "Leyendo canciones…"
        var songs = try await pages("https://api.spotify.com/v1/me/tracks?limit=50", token).compactMap { song($0["track"]) }
        var seen = Set(songs.map(\.id))
        func add(_ new: [Song]) { for s in new where seen.insert(s.id).inserted { songs.append(s) } }

        status = "Leyendo álbumes…"
        for entry in try await pages("https://api.spotify.com/v1/me/albums?limit=50", token) {
            guard let album = entry["album"] as? [String: Any],
                  let items = (album["tracks"] as? [String: Any])?["items"] as? [[String: Any]] else { continue }
            add(items.compactMap { song($0, album: album) })
        }

        status = "Leyendo playlists…"
        var playlists: [ImportedLibrary.Group] = []
        for entry in try await pages("https://api.spotify.com/v1/me/playlists?limit=50", token) {
            guard let id = entry["id"] as? String, let name = entry["name"] as? String,
                  let items = try? await pages("https://api.spotify.com/v1/playlists/\(id)/items?limit=50", token) else { continue }
            let list = items.compactMap { song($0["item"] ?? $0["track"]) }
            guard !list.isEmpty else { continue }
            playlists.append(.init(name: name, detail: songCountText(list.count), songs: list))
            add(list)
        }

        var library = ImportedLibrary.grouped(songs: songs, playlists: playlists)
        status = "Leyendo artistas…"
        var after: String?
        var followed: [String] = []
        repeat {
            var url = "https://api.spotify.com/v1/me/following?type=artist&limit=50"
            if let after { url += "&after=\(after)" }
            guard let page = try await get(url, token)["artists"] as? [String: Any] else { break }
            followed += (page["items"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            after = (page["cursors"] as? [String: Any])?["after"] as? String
        } while after != nil
        library.artists = Set(library.artists + followed).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return library
    }

    // MARK: Inicio de sesión

    private func authorize(_ clientId: String) async throws -> String {
        let verifier = (0..<64).map { _ in String("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".randomElement()!) }.joined()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let state = UUID().uuidString
        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirect),
            URLQueryItem(name: "scope", value: "user-library-read playlist-read-private user-follow-read"),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "state", value: state),
        ]
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: components.url!, callbackURLScheme: "onda") { url, error in
                if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: error ?? ImportError(message: "Se canceló el inicio de sesión.")) }
            }
            session.presentationContextProvider = self
            self.session = session
            session.start()
        }
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == state,
              let code = items.first(where: { $0.name == "code" })?.value else {
            throw ImportError(message: "Spotify no autorizó el acceso.")
        }
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = [
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "redirect_uri", value: Self.redirect),
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "code_verifier", value: verifier),
        ]
        request.httpBody = body.percentEncodedQuery?.data(using: .utf8)
        let (data, _) = try await URLSession.shared.data(for: request)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let token = json?["access_token"] as? String else { throw ImportError(message: "Spotify no entregó el acceso. Revisa el Client ID.") }
        return token
    }

    // MARK: Lectura

    private func get(_ url: String, _ token: String) async throws -> [String: Any] {
        guard let address = URL(string: url), address.host == "api.spotify.com" else { throw ImportError(message: "Dirección inesperada.") }
        var request = URLRequest(url: address)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        for _ in 0..<4 {
            let (data, response) = try await URLSession.shared.data(for: request)
            let http = response as? HTTPURLResponse
            if http?.statusCode == 429 {
                let wait = min(30, Int(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 3)
                try await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000)
                continue
            }
            guard let code = http?.statusCode, (200..<300).contains(code) else {
                throw ImportError(message: "Spotify respondió con un error (\(http?.statusCode ?? 0)). Se necesita Premium en la cuenta que creó el Client ID.")
            }
            return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        }
        throw ImportError(message: "Spotify pide esperar. Intenta más tarde.")
    }

    private func pages(_ first: String, _ token: String) async throws -> [[String: Any]] {
        var next: String? = first
        var all: [[String: Any]] = []
        while let url = next {
            let page = try await get(url, token)
            all += page["items"] as? [[String: Any]] ?? []
            next = page["next"] as? String
        }
        return all
    }

    private func song(_ value: Any?, album fallback: [String: Any]? = nil) -> Song? {
        guard let track = value as? [String: Any], let id = track["id"] as? String, let title = track["name"] as? String else { return nil }
        let album = track["album"] as? [String: Any] ?? fallback
        let artists = (track["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.joined(separator: ", ")
        var ref = RemoteRef()
        let images = album?["images"] as? [[String: Any]] ?? []
        // La imagen de 300 px pesa poco y alcanza para la lista.
        ref.artwork = (images.count > 1 ? images[0] : images.first)?["url"] as? String
        return Song.online(id: "spotify-\(id)", title: title, artist: artists.isEmpty ? Song.unknownArtist : artists,
                           album: album?["name"] as? String, duration: Double(track["duration_ms"] as? Int ?? 0) / 1000,
                           origin: "Spotify", remote: ref)
    }

    // MARK: CSV de Exportify

    static func csv(_ url: URL) throws -> ImportedLibrary {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let rows = parse(try String(contentsOf: url, encoding: .utf8))
        guard let header = rows.first?.map({ $0.lowercased().replacingOccurrences(of: "\u{FEFF}", with: "") }) else {
            throw ImportError(message: "El archivo está vacío.")
        }
        func column(_ names: [String]) -> Int? { names.compactMap { header.firstIndex(of: $0) }.first }
        guard let title = column(["track name", "title", "nombre"]), let artist = column(["artist name(s)", "artist name", "artist", "artista"]) else {
            throw ImportError(message: "No encontré las columnas de canción y artista.")
        }
        let album = column(["album name", "album"])
        let cover = column(["album image url"])
        let songs = rows.dropFirst().compactMap { row -> Song? in
            func cell(_ i: Int?) -> String { i.flatMap { row.indices.contains($0) ? row[$0].trimmed : nil } ?? "" }
            guard !cell(title).isEmpty else { return nil }
            var ref = RemoteRef()
            ref.artwork = cell(cover).isEmpty ? nil : cell(cover)
            let name = cell(artist).replacingOccurrences(of: ";", with: ", ")
            return Song.online(id: "csv-\(ondaHash(Data("\(cell(title))|\(name)".utf8)))", title: cell(title), artist: name,
                               album: cell(album).isEmpty ? nil : cell(album), duration: 0, origin: "Spotify", remote: ref)
        }
        let list = ImportedLibrary.Group(name: url.deletingPathExtension().lastPathComponent, detail: songCountText(songs.count), songs: songs)
        return ImportedLibrary.grouped(songs: songs, playlists: [list])
    }

    private static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var i = text.unicodeScalars.startIndex
        let scalars = text.unicodeScalars
        while i < scalars.endIndex {
            let c = scalars[i]
            let next = scalars.index(after: i)
            if quoted {
                if c == "\"" {
                    if next < scalars.endIndex && scalars[next] == "\"" { field.append("\""); i = next }
                    else { quoted = false }
                } else { field.unicodeScalars.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == "," { row.append(field); field = "" }
            else if c == "\n" { row.append(field); rows.append(row); row = []; field = "" }
            else if c != "\r" { field.unicodeScalars.append(c) }
            i = scalars.index(after: i)
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }
}
