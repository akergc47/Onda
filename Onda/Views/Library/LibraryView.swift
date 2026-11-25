import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var app: AppState
    @State private var showNewPlaylist = false

    private let columns = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]

    var body: some View {
        NavigationStack {
            List {
                NavigationLink { PlaylistsView() } label: { LibraryRowLabel(icon: "music.note.list", title: "Playlists") }
                NavigationLink { ArtistsView() } label: { LibraryRowLabel(icon: "music.mic", title: "Artistas") }
                NavigationLink { AlbumsView() } label: { LibraryRowLabel(icon: "square.stack", title: "Álbumes") }
                NavigationLink { SongsListView(title: "Canciones") } label: { LibraryRowLabel(icon: "music.note", title: "Canciones") }
                NavigationLink { DownloadsView() } label: { LibraryRowLabel(icon: "arrow.down.circle", title: "Descargas") }
                NavigationLink { SourcesView() } label: { LibraryRowLabel(icon: "paperplane", title: "Chats de Telegram") }

                let recent = Array(store.recentlyAdded.prefix(24))
                if recent.isEmpty {
                    EmptyStateView(
                        icon: "music.note.house",
                        title: "Tu biblioteca está vacía",
                        message: "Conecta tu Telegram y elige el chat donde guardas tus canciones.",
                        buttonTitle: "Conectar Telegram",
                        action: { app.tab = .telegram }
                    )
                    .listRowSeparator(.hidden)
                    .padding(.top, 20)
                } else {
                    Text("Agregadas recientemente")
                        .font(.title2.bold())
                        .padding(.top, 22)
                        .listRowSeparator(.hidden)
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(recent) { song in
                            SongCard(song: song, list: recent)
                        }
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 24, trailing: 20))
                }
            }
            .listStyle(.plain)
            .navigationTitle("Biblioteca")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showNewPlaylist = true
                    } label: {
                        Image(systemName: "text.badge.plus")
                    }
                    Menu {
                        Button {
                            Task { await telegram.syncAll() }
                        } label: {
                            Label("Sincronizar con Telegram", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(!telegram.isReady)
                        Button {
                            store.downloadAll()
                        } label: {
                            Label("Descargar toda la biblioteca", systemImage: "arrow.down.circle")
                        }
                        Button {
                            app.tab = .telegram
                        } label: {
                            Label("Cuenta de Telegram", systemImage: "person.crop.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        app.tab = .telegram
                    } label: {
                        AvatarView(mini: telegram.userMini, name: telegram.userName.isEmpty ? "Onda" : telegram.userName, size: 34)
                    }
                    .buttonStyle(.plain)
                }
            }
            .sheet(isPresented: $showNewPlaylist) {
                NewPlaylistSheet().withAppEnvironment()
            }
            .refreshable {
                await telegram.syncAll()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerBar() }
    }
}

/// Tarjeta cuadrada con portada, título y artista.
struct SongCard: View {
    let song: Song
    let list: [Song]
    var width: CGFloat? = nil

    @EnvironmentObject private var player: AudioPlayer

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ArtworkView(song: song, size: width, cornerRadius: 10)
                .shadow(color: Color.black.opacity(0.12), radius: 6, y: 3)
            Text(song.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            Text(song.artist)
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .onTapGesture { player.playSong(song, in: list) }
        .contextMenu { SongMenuItems(song: song) }
    }
}

// MARK: - Playlists

struct PlaylistsView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var showNew = false

    var body: some View {
        List {
            Button {
                showNew = true
            } label: {
                HStack(spacing: 14) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(.secondarySystemFill))
                        .frame(width: 64, height: 64)
                        .overlay(Image(systemName: "plus").font(.title2.weight(.semibold)).foregroundStyle(Theme.accent))
                    Text("Nueva playlist…")
                        .foregroundStyle(Theme.accent)
                }
            }
            ForEach(store.playlists) { playlist in
                NavigationLink {
                    PlaylistDetailView(playlistId: playlist.id)
                } label: {
                    HStack(spacing: 14) {
                        PlaylistCover(playlist: playlist, size: 64)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(playlist.name).lineLimit(1)
                            Text(songCountText(store.songs(in: playlist).count))
                                .font(.subheadline)
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
            }
            .onDelete { store.deletePlaylists(at: $0) }
        }
        .listStyle(.plain)
        .navigationTitle("Playlists")
        .sheet(isPresented: $showNew) {
            NewPlaylistSheet().withAppEnvironment()
        }
    }
}

struct NewPlaylistSheet: View {
    var initialSongIds: [String] = []
    var onCreated: ((Playlist) -> Void)? = nil

    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var details = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nombre de la playlist", text: $name)
                        .font(.title3)
                        .focused($focused)
                    TextField("Descripción (opcional)", text: $details, axis: .vertical)
                        .lineLimit(1...4)
                }
                if !initialSongIds.isEmpty {
                    Section {
                        Label("Se agregará(n) \(songCountText(initialSongIds.count))", systemImage: "music.note")
                            .foregroundStyle(Color.secondary)
                    }
                }
            }
            .navigationTitle("Nueva playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Crear") {
                        let playlist = store.createPlaylist(name: name, details: details, songIds: initialSongIds)
                        AppState.shared.showToast("Playlist «\(playlist.name)» creada")
                        onCreated?(playlist)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(name.trimmed.isEmpty)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }
}

struct PlaylistDetailView: View {
    let playlistId: UUID

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss
    @State private var showAddSongs = false
    @State private var showRename = false
    @State private var newName = ""
    @State private var editMode: EditMode = .inactive
    @State private var confirmDelete = false

    var body: some View {
        if let playlist = store.playlist(playlistId) {
            content(playlist)
        } else {
            ContentUnavailableView("Esta playlist ya no existe", systemImage: "music.note.list")
        }
    }

    private func content(_ playlist: Playlist) -> some View {
        let songs = store.songs(in: playlist)
        let totalDuration = songs.reduce(0.0) { $0 + $1.duration }
        return List {
            VStack(spacing: 16) {
                PlaylistCover(playlist: playlist, cornerRadius: 12)
                    .frame(width: 250)
                    .shadow(color: Color.black.opacity(0.25), radius: 18, y: 10)
                VStack(spacing: 4) {
                    Text(playlist.name)
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    if !playlist.details.isEmpty {
                        Text(playlist.details)
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                            .multilineTextAlignment(.center)
                    }
                    Text(songs.isEmpty ? "Sin canciones" : "\(songCountText(songs.count)) · \(formatTotalDuration(totalDuration))")
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
                PlayShuffleButtons(
                    onPlay: { player.play(songs: songs) },
                    onShuffle: { player.play(songs: songs, shuffled: true) }
                )
                .disabled(songs.isEmpty)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .listRowSeparator(.hidden)

            if songs.isEmpty {
                Button {
                    showAddSongs = true
                } label: {
                    Label("Agregar canciones", systemImage: "plus.circle.fill")
                        .foregroundStyle(Theme.accent)
                }
            }

            ForEach(Array(songs.enumerated()), id: \.element.id) { position, song in
                SongRow(song: song)
                    .onTapGesture { player.play(songs: songs, startAt: position) }
                    .contextMenu { SongMenuItems(song: song) }
            }
            .onDelete { store.removeFromPlaylist(playlist.id, at: $0) }
            .onMove { store.movePlaylistSongs(playlist.id, from: $0, to: $1) }
        }
        .listStyle(.plain)
        .environment(\.editMode, $editMode)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if editMode.isEditing {
                    Button("OK") { withAnimation { editMode = .inactive } }
                        .fontWeight(.semibold)
                } else {
                    Button {
                        showAddSongs = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    Menu {
                        Button {
                            store.download(songs)
                        } label: {
                            Label("Descargar todo", systemImage: "arrow.down.circle")
                        }
                        Button {
                            withAnimation { editMode = .active }
                        } label: {
                            Label("Ordenar o quitar canciones", systemImage: "arrow.up.arrow.down")
                        }
                        Button {
                            newName = playlist.name
                            showRename = true
                        } label: {
                            Label("Renombrar", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Label("Eliminar playlist", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                }
            }
        }
        .sheet(isPresented: $showAddSongs) {
            AddSongsSheet(playlistId: playlist.id).withAppEnvironment()
        }
        .alert("Renombrar playlist", isPresented: $showRename) {
            TextField("Nombre", text: $newName)
            Button("Cancelar", role: .cancel) {}
            Button("Guardar") { store.renamePlaylist(playlist.id, to: newName) }
        }
        .confirmationDialog("¿Eliminar «\(playlist.name)»?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Eliminar playlist", role: .destructive) {
                dismiss()
                store.deletePlaylist(playlist.id)
            }
        } message: {
            Text("Las canciones seguirán en tu biblioteca.")
        }
    }
}

struct AddSongsSheet: View {
    let playlistId: UUID

    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: [String] = []
    @State private var query = ""

    var body: some View {
        let existing = Set(store.playlist(playlistId)?.songIds ?? [])
        let results = SongSort.title.sort(store.songs.filter { $0.matches(query) })
        NavigationStack {
            List(results) { song in
                let already = existing.contains(song.id)
                let isSelected = selected.contains(song.id)
                HStack(spacing: 12) {
                    ArtworkView(song: song, size: 44, cornerRadius: 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).lineLimit(1)
                        Text(song.artist).font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: already || isSelected ? "checkmark.circle.fill" : "plus.circle")
                        .font(.title3)
                        .foregroundStyle(already ? Color.secondary : (isSelected ? Theme.accent : Color.secondary))
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !already else { return }
                    if let i = selected.firstIndex(of: song.id) {
                        selected.remove(at: i)
                    } else {
                        selected.append(song.id)
                    }
                }
                .opacity(already ? 0.5 : 1)
            }
            .listStyle(.plain)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar en tu biblioteca")
            .navigationTitle("Agregar canciones")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(selected.isEmpty ? "Listo" : "Agregar (\(selected.count))") {
                        let added = store.addSongs(selected, to: playlistId)
                        if added > 0 { AppState.shared.showToast("Se agregaron \(songCountText(added))") }
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

struct AddToPlaylistSheet: View {
    let songs: [Song]

    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var showNew = false

    var body: some View {
        NavigationStack {
            List {
                Button {
                    showNew = true
                } label: {
                    HStack(spacing: 14) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(.secondarySystemFill))
                            .frame(width: 54, height: 54)
                            .overlay(Image(systemName: "plus").font(.title3.weight(.semibold)).foregroundStyle(Theme.accent))
                        Text("Nueva playlist…").foregroundStyle(Theme.accent)
                    }
                }
                ForEach(store.playlists) { playlist in
                    Button {
                        let added = store.addSongs(songs.map(\.id), to: playlist.id)
                        AppState.shared.showToast(added > 0 ? "Agregada a «\(playlist.name)»" : "Ya estaba en «\(playlist.name)»")
                        dismiss()
                    } label: {
                        HStack(spacing: 14) {
                            PlaylistCover(playlist: playlist, size: 54)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(playlist.name).foregroundStyle(Color.primary).lineLimit(1)
                                Text(songCountText(playlist.songIds.count)).font(.subheadline).foregroundStyle(Color.secondary)
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("Agregar a playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
            }
            .sheet(isPresented: $showNew) {
                NewPlaylistSheet(initialSongIds: songs.map(\.id)) { _ in
                    dismiss()
                }
                .withAppEnvironment()
            }
        }
        .presentationDetents([.medium, .large])
    }
}
