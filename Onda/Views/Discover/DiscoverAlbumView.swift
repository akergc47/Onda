import SwiftUI
import UIKit

/// Muestra una pantalla encima de la que esté abierta (sirve desde cualquier menú).
@MainActor
func presentOnTop(_ controller: UIViewController) {
    Task { @MainActor in
        // El menú que se acaba de tocar necesita un momento para cerrarse.
        try? await Task.sleep(nanoseconds: 450_000_000)
        var top = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        top?.present(controller, animated: true)
    }
}

private struct DeezerAlbum: Decodable {
    struct Artist: Decodable { let name: String }
    let title: String
    let cover_medium: String?
    let cover_big: String?
    let release_date: String?
    let artist: Artist?
}

/// El álbum de una canción de Descubrir: escucharlo, enviarlo a Telegram y descargarlo.
struct DiscoverAlbumView: View {
    let track: DiscoverTrack

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var artist = ""
    @State private var year = ""
    @State private var artwork: URL?
    @State private var tracks: [DiscoverTrack] = []
    @State private var loading = true
    @State private var failed: String?

    static func open(_ track: DiscoverTrack) {
        presentOnTop(UIHostingController(rootView: DiscoverAlbumView(track: track).withAppEnvironment()))
    }

    /// Canciones de tu biblioteca por "título|artista" (las mismas que llevan ✓).
    private var mine: [String: Song] {
        var result: [String: Song] = [:]
        for song in store.library {
            let key = Self.key(song.title, song.artistList.first ?? song.artist)
            // Si está repetida, se prefiere la que sí tiene audio.
            if let old = result[key], old.isDownloaded || old.chatId != 0 { continue }
            result[key] = song
        }
        return result
    }

    private static func key(_ title: String, _ artist: String) -> String {
        Song.normalizeTitle(title) + "|" + Song.normalizeArtist(artist)
    }

    var body: some View {
        let library = mine
        let matches = tracks.map { library[Self.key($0.title, $0.artist)] }
        let playable = matches.compactMap { $0 }.filter { $0.isDownloaded || $0.chatId != 0 }
        let missing = zip(tracks, matches).filter { _, song in song.map { !$0.isDownloaded && $0.chatId == 0 } ?? true }.map(\.0)
        let toDownload = playable.filter { !$0.isDownloaded }

        NavigationStack {
            List {
                header
                if loading {
                    ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
                } else if let failed {
                    VStack(spacing: 10) {
                        Text(failed).foregroundStyle(Color.secondary).multilineTextAlignment(.center)
                        Button("Reintentar") { Task { await load() } }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                } else {
                    actions(playable: playable, missing: missing, toDownload: toDownload)
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { position, item in
                        row(item, number: position + 1, song: matches[position], playable: playable)
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("Álbum")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .overlay(alignment: .top) { ToastView() }
        .task { await load() }
        .onDisappear { PreviewPlayer.shared.stop() }
    }

    private var header: some View {
        VStack(spacing: 6) {
            RemoteArtwork(url: artwork ?? track.largeArtworkURL, cornerRadius: 12, seed: track.artist, icon: "square.stack")
                .frame(width: 200, height: 200)
                .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
            Text(title.isEmpty ? (track.album ?? track.title) : title)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
            Text(artist.isEmpty ? track.artist : artist).foregroundStyle(Theme.accent)
            if !tracks.isEmpty {
                Text([year, songCountText(tracks.count)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .listRowSeparator(.hidden)
    }

    @ViewBuilder
    private func actions(playable: [Song], missing: [DiscoverTrack], toDownload: [Song]) -> some View {
        PlayShuffleButtons(
            onPlay: { player.play(songs: playable) },
            onShuffle: { player.play(songs: playable, shuffled: true) }
        )
        .disabled(playable.isEmpty)
        .listRowSeparator(.hidden)

        VStack(spacing: 10) {
            HStack(spacing: 14) {
                Menu {
                    Button {
                        LibraryAdder.shared.sendFromAnywhere(tracks: tracks)
                    } label: {
                        Label("Todo el álbum (\(tracks.count))", systemImage: "paperplane")
                    }
                    if !missing.isEmpty, missing.count < tracks.count {
                        Button {
                            LibraryAdder.shared.sendFromAnywhere(tracks: missing)
                        } label: {
                            Label("Solo las que faltan (\(missing.count))", systemImage: "paperplane.circle")
                        }
                    }
                } label: {
                    Label("Telegram", systemImage: "paperplane").frame(maxWidth: .infinity)
                }
                Button {
                    store.download(toDownload)
                } label: {
                    Label("Descargar", systemImage: "arrow.down.circle").frame(maxWidth: .infinity)
                }
                .disabled(toDownload.isEmpty)
            }
            .buttonStyle(PillButtonStyle(tint: Color.primary))
            if !missing.isEmpty {
                Text("Para oír completas o descargar las \(missing.count) que faltan, envíalas a Telegram y espera a que llegue su audio. Mientras, puedes oír el adelanto.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .listRowSeparator(.hidden)
    }

    private func row(_ item: DiscoverTrack, number: Int, song: Song?, playable: [Song]) -> some View {
        let audio = song.flatMap { $0.isDownloaded || $0.chatId != 0 ? $0 : nil }
        return HStack(spacing: 12) {
            Text("\(number)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Color.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .foregroundStyle(audio != nil && player.current?.id == audio?.id ? Theme.accent : Color.primary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if song != nil {
                        Image(systemName: "checkmark.circle.fill").font(.caption2).foregroundStyle(Color.green)
                    }
                    Text(item.artist).font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if let audio, let progress = store.downloadProgress[audio.id] {
                DownloadRing(progress: progress)
            } else if audio?.isDownloaded == true {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.secondary.opacity(0.7))
            }
            if audio == nil {
                PreviewButton(track: item, size: 30)
            }
            Menu {
                rowMenu(item, audio: audio)
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Color.secondary)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if let audio {
                player.playSong(audio, in: playable)
            } else {
                PreviewPlayer.shared.toggle(item)
            }
        }
        .contextMenu { rowMenu(item, audio: audio) }
    }

    @ViewBuilder
    private func rowMenu(_ item: DiscoverTrack, audio: Song?) -> some View {
        Button {
            LibraryAdder.shared.sendFromAnywhere(tracks: [item])
        } label: {
            Label("Enviar a Telegram", systemImage: "paperplane")
        }
        if let audio, !audio.isDownloaded {
            Button {
                store.download(audio)
            } label: {
                Label("Descargar", systemImage: "arrow.down.circle")
            }
        }
    }

    // MARK: Cargar

    private func load() async {
        loading = true
        failed = nil
        defer { loading = false }
        do {
            guard let albumId = await findAlbumId() else {
                failed = "No encontré el álbum de esta canción en Deezer."
                return
            }
            let album: DeezerAlbum = try await Self.get("album/\(albumId)")
            title = album.title
            artist = album.artist?.name ?? track.artist
            year = String((album.release_date ?? "").prefix(4))
            artwork = (album.cover_big ?? album.cover_medium).flatMap { URL(string: $0) }
            let list: [DZTrack] = try await DiscoverService.deezerList(path: "/album/\(albumId)/tracks", items: [URLQueryItem(name: "limit", value: "200")])
            tracks = list.map {
                var item = DiscoverService.makeTrack($0)
                item.album = album.title
                item.artwork = album.cover_medium
                return item
            }
            if tracks.isEmpty { failed = "Deezer no devolvió las canciones de este álbum." }
        } catch {
            failed = "No se pudo cargar el álbum. Revisa tu conexión e inténtalo de nuevo."
        }
    }

    private func findAlbumId() async -> Int? {
        if track.source == .deezer, let id = track.id.split(separator: "-").last,
           let full: DZTrack = try? await Self.get("track/\(id)"), let album = full.album?.id {
            return album
        }
        let query = [URLQueryItem(name: "q", value: "\(track.artist) \(track.title)"), URLQueryItem(name: "limit", value: "10")]
        guard let hits: [DZTrack] = try? await DiscoverService.deezerList(path: "/search", items: query) else { return nil }
        let wanted = Self.key(track.title, track.artist)
        let same = hits.filter { Self.key($0.title, $0.artist?.name ?? "") == wanted }
        let albumName = matchKey(track.album ?? "")
        return (same.first { matchKey($0.album?.title ?? "") == albumName } ?? same.first ?? hits.first)?.album?.id
    }

    private static func get<T: Decodable>(_ path: String) async throws -> T {
        guard let url = URL(string: "https://api.deezer.com/\(path)") else { throw URLError(.badURL) }
        let (data, _) = try await URLSession.shared.data(from: url)
        return try JSONDecoder().decode(T.self, from: data)
    }
}
