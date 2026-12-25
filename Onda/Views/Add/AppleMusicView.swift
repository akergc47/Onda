import MediaPlayer
import SwiftUI

/// Tu biblioteca de la app Música del iPhone (canciones, álbumes, playlists y artistas).
struct AppleMusicView: View {
    @ObservedObject private var importer = Importer.shared
    @State private var status = MPMediaLibrary.authorizationStatus()
    @State private var library: ImportedLibrary?
    @State private var copyable: [MPMediaItem] = []

    var body: some View {
        List {
            if status == .authorized {
                if let library {
                    ImportedLibraryView(library: library)
                    Section {
                        Button {
                            importer.importFromMusic(copyable)
                        } label: {
                            Label("Descargar en Onda las que se puedan (\(copyable.count))", systemImage: "square.and.arrow.down")
                        }
                        .disabled(copyable.isEmpty || importer.isWorking)
                        if importer.isWorking {
                            ProgressView(value: Double(importer.done), total: Double(max(importer.total, 1))).tint(Theme.accent)
                        }
                    } footer: {
                        Text("Solo las que no están protegidas. Las demás suenan con Apple Music: sin ecualizador.")
                    }
                } else {
                    ProgressView("Leyendo tu biblioteca…").frame(maxWidth: .infinity)
                }
            } else {
                EmptyStateView(
                    icon: "music.note",
                    title: "Permiso para ver tu biblioteca",
                    message: status == .notDetermined
                        ? "Onda necesita tu permiso para leer las canciones de la app Música."
                        : "Actívalo en Ajustes › Onda › Medios y Apple Music.",
                    buttonTitle: status == .notDetermined ? "Permitir" : "Abrir Ajustes",
                    action: { request() }
                )
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("App Música")
        .navigationBarTitleDisplayMode(.inline)
        .task { load() }
    }

    private func request() {
        if status == .notDetermined {
            MPMediaLibrary.requestAuthorization { _ in
                Task { @MainActor in
                    status = MPMediaLibrary.authorizationStatus()
                    load()
                }
            }
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func load() {
        guard status == .authorized, library == nil else { return }
        let items = MPMediaQuery.songs().items ?? []
        copyable = items.filter { $0.assetURL != nil && !$0.hasProtectedAsset }
        let playlists = (MPMediaQuery.playlists().collections ?? []).compactMap { collection -> ImportedLibrary.Group? in
            guard let list = collection as? MPMediaPlaylist, !list.items.isEmpty else { return nil }
            return .init(name: list.name ?? "Playlist", detail: songCountText(list.items.count), songs: list.items.map(Self.song))
        }
        library = .grouped(songs: items.map(Self.song), playlists: playlists)
    }

    private static func song(_ item: MPMediaItem) -> Song {
        var ref = RemoteRef()
        ref.persistentId = String(item.persistentID)
        let store = item.playbackStoreID
        ref.storeId = store.isEmpty || store == "0" ? nil : store
        var song = Song.online(id: "musica-\(item.persistentID)", title: item.title ?? "Sin título",
                               artist: item.artist ?? Song.unknownArtist, album: item.albumTitle,
                               duration: item.playbackDuration, origin: "App Música", remote: ref)
        song.genre = item.genre
        return song
    }
}
