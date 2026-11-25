import SwiftUI

// MARK: - Lista de canciones (todas, por artista, por álbum, por chat…)

struct SongsListView: View {
    let title: String
    var filter: ((Song) -> Bool)? = nil
    var defaultSort: SongSort? = nil

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayer
    @AppStorage("songs.sort") private var sortRaw = SongSort.recent.rawValue
    @State private var query = ""

    private var sort: SongSort { defaultSort ?? SongSort(rawValue: sortRaw) ?? .recent }

    var body: some View {
        let base = filter.map { f in store.songs.filter(f) } ?? store.songs
        let songs = sort.sort(base.filter { $0.matches(query) })
        List {
            if songs.isEmpty {
                EmptyStateView(
                    icon: query.isEmpty ? "music.note" : "magnifyingglass",
                    title: query.isEmpty ? "Sin canciones" : "Sin resultados",
                    message: query.isEmpty ? "Sincroniza tu chat de Telegram para ver tus canciones aquí." : "Prueba con otro nombre o artista."
                )
                .listRowSeparator(.hidden)
            } else {
                PlayShuffleButtons(
                    onPlay: { player.play(songs: songs) },
                    onShuffle: { player.play(songs: songs, shuffled: true) }
                )
                .listRowSeparator(.hidden)
                .padding(.vertical, 4)

                ForEach(Array(songs.enumerated()), id: \.element.id) { position, song in
                    SongRow(song: song)
                        .onTapGesture { player.play(songs: songs, startAt: position) }
                        .contextMenu { SongMenuItems(song: song) }
                        .swipeActions(edge: .trailing) {
                            if song.isDownloaded {
                                Button(role: .destructive) {
                                    store.removeDownload(song.id)
                                } label: {
                                    Label("Eliminar descarga", systemImage: "trash")
                                }
                            } else {
                                Button {
                                    store.download(song)
                                } label: {
                                    Label("Descargar", systemImage: "arrow.down.circle")
                                }
                                .tint(Theme.accent)
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                player.playNext(song)
                            } label: {
                                Label("A continuación", systemImage: "text.line.first.and.arrowtriangle.forward")
                            }
                            .tint(Color.indigo)
                        }
                }
                Text(songCountText(songs.count))
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .searchable(text: $query, prompt: "Buscar canciones")
        .toolbar {
            if defaultSort == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Ordenar por", selection: $sortRaw) {
                            ForEach(SongSort.allCases) { option in
                                Text(option.label).tag(option.rawValue)
                            }
                        }
                        Divider()
                        Button {
                            store.download(songs)
                        } label: {
                            Label("Descargar estas canciones", systemImage: "arrow.down.circle")
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                }
            }
        }
    }
}

// MARK: - Artistas

struct ArtistsView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var query = ""

    var body: some View {
        let artists = store.artists.filter { query.trimmed.isEmpty || $0.name.localizedStandardContains(query.trimmed) }
        List(artists) { artist in
            NavigationLink {
                SongsListView(title: artist.name, filter: { $0.artist == artist.name }, defaultSort: .title)
            } label: {
                HStack(spacing: 14) {
                    ArtworkView(song: artist.songs.first, size: 54, cornerRadius: 27)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(artist.name).lineLimit(1)
                        Text(songCountText(artist.songs.count))
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                    }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if store.songs.isEmpty {
                ContentUnavailableView("Sin artistas", systemImage: "music.mic", description: Text("Aparecerán cuando sincronices tu música."))
            }
        }
        .navigationTitle("Artistas")
        .searchable(text: $query, prompt: "Buscar artistas")
    }
}

// MARK: - Álbumes

struct AlbumsView: View {
    @EnvironmentObject private var store: LibraryStore
    private let columns = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]

    var body: some View {
        let albums = store.albums
        ScrollView {
            if albums.isEmpty {
                ContentUnavailableView(
                    "Sin álbumes",
                    systemImage: "square.stack",
                    description: Text("Los álbumes aparecen cuando descargas canciones que traen esa información en sus etiquetas.")
                )
                .padding(.top, 80)
            } else {
                LazyVGrid(columns: columns, spacing: 22) {
                    ForEach(albums) { album in
                        NavigationLink {
                            SongsListView(title: album.name, filter: { $0.album == album.name }, defaultSort: .title)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                ArtworkView(song: album.songs.first, cornerRadius: 10)
                                    .shadow(color: Color.black.opacity(0.12), radius: 6, y: 3)
                                Text(album.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text(album.artist).font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
        }
        .navigationTitle("Álbumes")
    }
}

// MARK: - Descargas

struct DownloadsView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayer
    @AppStorage("settings.saveOnPlay") private var saveOnPlay = false
    @State private var usedSpace: Int64 = 0
    @State private var confirmDeleteAll = false

    var body: some View {
        let downloaded = store.downloadedSongs
        let inProgress = store.downloadProgress.keys.compactMap { store.song($0) }.sorted { $0.title < $1.title }
        List {
            Section {
                HStack {
                    Label("Espacio usado", systemImage: "internaldrive")
                    Spacer()
                    Text(formatBytes(usedSpace)).foregroundStyle(Color.secondary)
                }
                Toggle(isOn: $saveOnPlay) {
                    Label("Guardar al reproducir", systemImage: "arrow.down.to.line")
                }
                .tint(Theme.accent)
            } footer: {
                Text("Las canciones descargadas se reproducen sin internet, sin Wi‑Fi ni datos móviles. También las verás en la app Archivos › Onda.")
            }

            if !inProgress.isEmpty {
                Section("Descargando (\(inProgress.count))") {
                    ForEach(inProgress) { song in
                        HStack(spacing: 12) {
                            ArtworkView(song: song, size: 40, cornerRadius: 6)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(song.title).lineLimit(1)
                                ProgressView(value: store.downloadProgress[song.id] ?? 0)
                                    .tint(Theme.accent)
                            }
                        }
                    }
                    Button("Cancelar descargas pendientes", role: .destructive) {
                        store.cancelAllDownloads()
                    }
                }
            }

            Section {
                if downloaded.isEmpty {
                    Text("Aún no has descargado canciones. Toca «…» en cualquier canción y elige Descargar, o usa «Descargar todo».")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                } else {
                    PlayShuffleButtons(
                        onPlay: { player.play(songs: downloaded) },
                        onShuffle: { player.play(songs: downloaded, shuffled: true) }
                    )
                    .listRowSeparator(.hidden)
                    ForEach(Array(downloaded.enumerated()), id: \.element.id) { position, song in
                        SongRow(song: song)
                            .onTapGesture { player.play(songs: downloaded, startAt: position) }
                            .contextMenu { SongMenuItems(song: song) }
                    }
                    .onDelete { offsets in
                        for i in offsets { store.removeDownload(downloaded[i].id) }
                    }
                }
            } header: {
                Text("Descargadas (\(downloaded.count))")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Descargas")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        store.downloadAll()
                    } label: {
                        Label("Descargar toda la biblioteca", systemImage: "arrow.down.circle")
                    }
                    Button(role: .destructive) {
                        confirmDeleteAll = true
                    } label: {
                        Label("Eliminar todas las descargas", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
            }
        }
        .confirmationDialog("¿Eliminar todas las descargas?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Eliminar descargas", role: .destructive) {
                store.removeAllDownloads()
                Task { usedSpace = await store.offlineSize() }
            }
        } message: {
            Text("Las canciones seguirán en tu biblioteca y podrás volver a descargarlas desde Telegram.")
        }
        .task(id: downloaded.count) {
            usedSpace = await store.offlineSize()
        }
    }
}

// MARK: - Chats de origen

struct SourcesView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var app: AppState

    var body: some View {
        let counts = store.countBySource()
        List {
            if store.sources.isEmpty {
                EmptyStateView(
                    icon: "paperplane",
                    title: "Sin chats conectados",
                    message: "Ve a la pestaña Telegram y elige el chat o canal donde guardas tus canciones.",
                    buttonTitle: "Ir a Telegram",
                    action: { app.tab = .telegram }
                )
                .listRowSeparator(.hidden)
            }
            ForEach(store.sources) { source in
                NavigationLink {
                    SongsListView(title: source.title, filter: { $0.chatId == source.id })
                } label: {
                    HStack(spacing: 14) {
                        AvatarView(mini: nil, name: source.title, size: 46, systemIcon: source.title == "Mensajes guardados" ? "bookmark.fill" : nil)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.title).lineLimit(1)
                            Text("\(source.kind) · \(songCountText(counts[source.id] ?? 0))")
                                .font(.subheadline)
                                .foregroundStyle(Color.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Chats de Telegram")
    }
}
