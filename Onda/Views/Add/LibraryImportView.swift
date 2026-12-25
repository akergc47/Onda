import SwiftUI
import UniformTypeIdentifiers

/// Muestra lo leído de una biblioteca para agregarlo a Onda.
struct ImportedLibraryView: View {
    let library: ImportedLibrary
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayer

    var body: some View {
        Section {
            Button {
                let added = store.addOnline(library.songs)
                for list in library.playlists { store.addPlaylist(named: list.name, songs: list.songs) }
                AppState.shared.showToast("Se agregaron \(songCountText(added))")
            } label: {
                Label("Agregar todo a mi biblioteca", systemImage: "plus.circle.fill")
            }
            .disabled(library.songs.isEmpty)
            NavigationLink("Canciones (\(library.songs.count))") {
                List(library.songs) { OnlineRow(song: $0, list: library.songs) }.listStyle(.plain).navigationTitle("Canciones")
            }
            NavigationLink("Álbumes (\(library.albums.count))") { groups(library.albums, title: "Álbumes", playlist: false) }
            NavigationLink("Playlists (\(library.playlists.count))") { groups(library.playlists, title: "Playlists", playlist: true) }
            NavigationLink("Artistas (\(library.artists.count))") {
                List(library.artists, id: \.self) { name in
                    NavigationLink(name) { ArtistLookup(name: name) }
                }
                .listStyle(.plain)
                .navigationTitle("Artistas")
            }
        } header: {
            Text("Encontrado")
        } footer: {
            Text("Se agregan para escuchar en línea; no ocupan espacio, solo sus portadas. En Artistas puedes buscar toda su música.")
        }
    }

    private func groups(_ list: [ImportedLibrary.Group], title: String, playlist: Bool) -> some View {
        List(list) { group in
            HStack(spacing: 12) {
                Thumb(url: group.songs.first?.remote?.artwork)
                NavigationLink {
                    List(group.songs) { OnlineRow(song: $0, list: group.songs) }.listStyle(.plain).navigationTitle(group.name)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.name).lineLimit(1)
                        Text(group.detail).font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1)
                    }
                }
                Button {
                    let added = store.addOnline(group.songs)
                    if playlist { store.addPlaylist(named: group.name, songs: group.songs) }
                    AppState.shared.showToast("Se agregaron \(songCountText(added))")
                } label: {
                    Image(systemName: "plus.circle").font(.title3)
                }
                .buttonStyle(.borderless)
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
    }
}

/// Configuración › Agregar música › Spotify.
struct SpotifyView: View {
    @ObservedObject private var spotify = SpotifyImport.shared
    @AppStorage(SpotifyImport.clientKey) private var clientId = ""
    @State private var library: ImportedLibrary?
    @State private var picking = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                TextField("Client ID", text: $clientId)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    UIPasteboard.general.string = SpotifyImport.redirect
                    AppState.shared.showToast("Copiado: \(SpotifyImport.redirect)")
                } label: {
                    Label("Copiar Redirect URI", systemImage: "doc.on.doc")
                }
                Link(destination: URL(string: "https://developer.spotify.com/dashboard")!) {
                    Label("Abrir panel de Spotify", systemImage: "safari")
                }
                Button {
                    read()
                } label: {
                    HStack {
                        Label("Leer mi biblioteca", systemImage: "arrow.down.doc")
                        if spotify.isReading { Spacer(); ProgressView() }
                    }
                }
                .disabled(clientId.trimmed.isEmpty || spotify.isReading)
                if !spotify.status.isEmpty { Text(spotify.status).font(.footnote).foregroundStyle(Color.secondary) }
            } header: {
                Text("Conectar mi cuenta")
            } footer: {
                Text("Requiere Premium. En el panel crea una app, pega el Redirect URI, marca «Web API» y copia aquí el Client ID.")
            }

            Section {
                Button {
                    picking = true
                } label: {
                    Label("Elegir archivo CSV", systemImage: "tablecells")
                }
                Link(destination: URL(string: "https://exportify.net")!) {
                    Label("Exportar con Exportify", systemImage: "safari")
                }
            } header: {
                Text("Sin Premium: desde un archivo")
            }

            if let error { Text(error).font(.footnote).foregroundStyle(Color.red) }
            if let library { ImportedLibraryView(library: library) }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Spotify")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            do {
                library = try SpotifyImport.csv(try result.get())
                error = nil
            } catch { self.error = error.localizedDescription }
        }
    }

    private func read() {
        error = nil
        Task {
            do { library = try await spotify.read(clientId: clientId) }
            catch { self.error = error.localizedDescription }
        }
    }
}
