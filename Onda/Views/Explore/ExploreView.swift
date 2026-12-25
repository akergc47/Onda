import SwiftUI

/// Pestaña Explorar: busca en internet, escucha en línea, agrega o descarga.
struct ExploreView: View {
    enum Scope: String, CaseIterable {
        case songs = "Canciones", albums = "Álbumes", artists = "Artistas", free = "Libre"
    }

    @State private var query = ""
    @State private var scope = Scope.songs
    @State private var songs: [Song] = []
    @State private var albums: [CatalogAlbum] = []
    @State private var artists: [CatalogArtist] = []
    @State private var loading = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                Picker("Buscar", selection: $scope) {
                    ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)

                if loading { ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden) }
                if let message { Text(message).font(.subheadline).foregroundStyle(Color.secondary).listRowSeparator(.hidden) }

                switch scope {
                case .songs:
                    ForEach(songs) { OnlineRow(song: $0, list: songs) }
                case .albums, .free:
                    ForEach(albums) { AlbumRow(album: $0) }
                case .artists:
                    ForEach(artists) { artist in
                        NavigationLink {
                            ArtistPage(artist: artist)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(artist.name)
                                Text(artist.genre).font(.subheadline).foregroundStyle(Color.secondary)
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("Explorar")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Canciones, álbumes o artistas")
            .task(id: "\(scope.rawValue)|\(query)") { await search() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerBar() }
    }

    private func search() async {
        let term = query.trimmed
        songs = []; albums = []; artists = []; loading = false
        message = term.isEmpty
            ? (scope == .free ? "Discos con licencia libre: se escuchan completos y se pueden descargar." : "Las canciones se escuchan completas con YouTube. Para sin internet, usa «Libre» o tus archivos.")
            : nil
        guard !term.isEmpty else { return }
        // Espera a que termines de escribir para no gastar búsquedas.
        try? await Task.sleep(nanoseconds: 700_000_000)
        guard !Task.isCancelled else { return }
        loading = true
        do {
            var empty = false
            switch scope {
            case .songs: songs = try await Catalog.songs(term); empty = songs.isEmpty
            case .albums: albums = try await Catalog.albums(term); empty = albums.isEmpty
            case .artists: artists = try await Catalog.artists(term); empty = artists.isEmpty
            case .free: albums = try await Catalog.freeAlbums(term); empty = albums.isEmpty
            }
            if empty { message = "Sin resultados." }
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
        if !Task.isCancelled { loading = false }
    }
}

/// Portada pequeña desde internet (200 px: nítida en la lista y muy ligera).
struct Thumb: View {
    let url: String?
    var size: CGFloat = 46
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(.secondarySystemFill)
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Image(systemName: "music.note").foregroundStyle(Color.secondary) }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .task(id: url) {
            let small = url?.replacingOccurrences(of: "600x600bb", with: "200x200bb").replacingOccurrences(of: "500x500", with: "250x250")
            guard let small, let address = URL(string: small) else { image = nil; return }
            image = await RemoteImageCache.shared.image(for: address)
        }
    }
}

struct OnlineRow: View {
    let song: Song
    let list: [Song]
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayer
    @ObservedObject private var importer = Importer.shared

    var body: some View {
        let saved = store.existing(like: song)
        HStack(spacing: 12) {
            Thumb(url: song.remote?.artwork)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).lineLimit(1).foregroundStyle(player.current?.id == (saved?.id ?? song.id) ? Theme.accent : Color.primary)
                Text(song.artist).font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if song.remote?.url != nil && saved?.isDownloaded != true {
                Button {
                    importer.downloadOnline(song)
                } label: {
                    Image(systemName: "arrow.down.circle").font(.title3)
                }
                .buttonStyle(.borderless)
            }
            Button {
                store.addOnline([song])
                AppState.shared.showToast("Agregada a tu biblioteca")
            } label: {
                Image(systemName: saved == nil ? "plus.circle" : "checkmark.circle.fill").font(.title3)
            }
            .buttonStyle(.borderless)
            .disabled(saved != nil)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            let shown = list.map { store.existing(like: $0) ?? $0 }
            player.playSong(saved ?? song, in: shown)
        }
    }
}

struct AlbumRow: View {
    let album: CatalogAlbum

    var body: some View {
        NavigationLink {
            AlbumPage(album: album)
        } label: {
            HStack(spacing: 12) {
                Thumb(url: album.artwork, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(album.name).lineLimit(1)
                    Text("\(album.artist) · \(album.year)").font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1)
                }
            }
        }
    }
}

struct AlbumPage: View {
    let album: CatalogAlbum
    @EnvironmentObject private var store: LibraryStore
    @State private var songs: [Song] = []
    @State private var message: String? = "Cargando…"

    var body: some View {
        List {
            VStack(spacing: 10) {
                Thumb(url: album.artwork, size: 180)
                Text(album.name).font(.title3.bold()).multilineTextAlignment(.center)
                Text(album.artist).foregroundStyle(Color.secondary)
                Button("Agregar álbum a mi biblioteca") {
                    let added = store.addOnline(songs)
                    AppState.shared.showToast("Se agregaron \(songCountText(added))")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(songs.isEmpty)
                if songs.contains(where: { $0.remote?.url != nil }) {
                    Button("Descargar álbum") { Importer.shared.downloadOnline(songs) }
                        .buttonStyle(.borderless)
                }
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            if let message { Text(message).foregroundStyle(Color.secondary) }
            ForEach(songs) { OnlineRow(song: $0, list: songs) }
        }
        .listStyle(.plain)
        .navigationTitle(album.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                songs = try await Catalog.tracks(of: album)
                message = songs.isEmpty ? "Sin canciones." : nil
            } catch { message = error.localizedDescription }
        }
    }
}

struct ArtistPage: View {
    let artist: CatalogArtist
    @State private var songs: [Song] = []
    @State private var albums: [CatalogAlbum] = []
    @State private var message: String? = "Cargando…"

    var body: some View {
        List {
            if let message { Text(message).foregroundStyle(Color.secondary) }
            if !albums.isEmpty {
                Section("Álbumes (\(albums.count))") { ForEach(albums) { AlbumRow(album: $0) } }
            }
            if !songs.isEmpty {
                Section("Canciones destacadas") { ForEach(songs) { OnlineRow(song: $0, list: songs) } }
            }
        }
        .listStyle(.plain)
        .navigationTitle(artist.name)
        .task {
            do {
                albums = try await Catalog.albums(of: artist)
                songs = try await Catalog.topSongs(of: artist)
                message = nil
            } catch { message = error.localizedDescription }
        }
    }
}

/// Busca en el catálogo un artista leído de tu biblioteca.
struct ArtistLookup: View {
    let name: String
    @State private var artist: CatalogArtist?
    @State private var message = "Buscando…"

    var body: some View {
        if let artist {
            ArtistPage(artist: artist)
        } else {
            Text(message).foregroundStyle(Color.secondary)
                .task {
                    do {
                        let found = try await Catalog.artists(name)
                        artist = found.first { matchKey($0.name) == matchKey(name) } ?? found.first
                        if artist == nil { message = "No encontré a \(name)." }
                    } catch { message = error.localizedDescription }
                }
        }
    }
}
