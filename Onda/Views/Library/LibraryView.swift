import SwiftUI
import PhotosUI

struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var app: AppState
    @Environment(\.compactUI) private var compact
    @AppStorage(Pref.recentColumns) private var columnsCount = 2

    @State private var showNewPlaylist = false
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var pinchScale: CGFloat = 1

    var body: some View {
        NavigationStack {
            let recent = Array(store.recentlyAdded.prefix(60))
            List {
                if !selecting {
                    NavigationLink { PlaylistsView() } label: { LibraryRowLabel(icon: "music.note.list", title: "Playlists", count: store.playlists.count) }
                    NavigationLink { ArtistsView() } label: { LibraryRowLabel(icon: "music.mic", title: "Artistas") }
                    NavigationLink { AlbumsView() } label: { LibraryRowLabel(icon: "square.stack", title: "Álbumes") }
                    NavigationLink { SongsListView(title: "Canciones") } label: { LibraryRowLabel(icon: "music.note", title: "Canciones", count: store.library.count) }
                    NavigationLink { SongsListView(title: "Favoritas", initialFilter: .favorites) } label: { LibraryRowLabel(icon: "heart", title: "Favoritas", count: store.favorites.count) }
                    NavigationLink { GenresView() } label: { LibraryRowLabel(icon: "guitars", title: "Géneros") }
                    NavigationLink { DownloadsView() } label: { LibraryRowLabel(icon: "arrow.down.circle", title: "Descargas") }
                    NavigationLink { SourcesView() } label: { LibraryRowLabel(icon: "paperplane", title: "Chats de Telegram") }
                }

                if recent.isEmpty {
                    EmptyStateView(
                        icon: "music.note.house",
                        title: "Tu biblioteca está vacía",
                        message: "Conecta tu Telegram y elige el chat donde guardas tus canciones.",
                        buttonTitle: "Conectar Telegram",
                        action: { app.openSettings(.telegram) }
                    )
                    .listRowSeparator(.hidden)
                    .padding(.top, 20)
                } else {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Agregadas recientemente")
                            .font(compact ? .title3.bold() : .title2.bold())
                        Spacer()
                        Text("\(columnsCount) col.")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color(.secondarySystemFill), in: Capsule())
                    }
                    .padding(.top, selecting ? 4 : (compact ? 14 : 22))
                    .listRowSeparator(.hidden)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gridSpacing), count: columnsCount), spacing: gridSpacing + 6) {
                        ForEach(recent) { song in
                            SongCard(
                                song: song,
                                list: recent,
                                compactText: columnsCount >= 3,
                                selected: selecting ? selection.contains(song.id) : nil,
                                onSelect: { toggle(song.id) }
                            )
                        }
                    }
                    .scaleEffect(pinchScale, anchor: .top)
                    .simultaneousGesture(
                        MagnifyGesture()
                            .onChanged { value in
                                pinchScale = min(max(value.magnification, 0.88), 1.12)
                            }
                            .onEnded { value in
                                applyPinch(value.magnification)
                            }
                    )
                    .sensoryFeedback(.selection, trigger: columnsCount)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 24, trailing: 20))

                    if !selecting {
                        Text("Pellizca la cuadrícula para cambiar entre 2 y 4 columnas.")
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                            .frame(maxWidth: .infinity)
                            .listRowSeparator(.hidden)
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle(selecting ? "\(selection.count) seleccionadas" : "Biblioteca")
            .navigationBarTitleDisplayMode(selecting ? .inline : .large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if selecting {
                        Button(selection.count == recent.count ? "Ninguna" : "Todas") {
                            selection = selection.count == recent.count ? [] : Set(recent.map(\.id))
                        }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if selecting {
                        Button("OK") { endSelection() }
                            .fontWeight(.semibold)
                    } else {
                        Button {
                            showNewPlaylist = true
                        } label: {
                            Image(systemName: "text.badge.plus")
                        }
                        Menu {
                            Button {
                                withAnimation { selecting = true }
                            } label: {
                                Label("Seleccionar canciones", systemImage: "checkmark.circle")
                            }
                            Picker("Columnas", selection: $columnsCount) {
                                Text("2 columnas").tag(2)
                                Text("3 columnas").tag(3)
                                Text("4 columnas").tag(4)
                            }
                            Divider()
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
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        Button {
                            app.openSettings()
                        } label: {
                            ProfileAvatar(size: 32)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selecting {
                    SongSelectionBar(songs: recent.filter { selection.contains($0.id) }) { endSelection() }
                }
            }
            .sheet(isPresented: $showNewPlaylist) {
                NewPlaylistSheet().withAppEnvironment()
            }
            .refreshable {
                await telegram.syncAll()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !selecting { MiniPlayerBar() }
        }
    }

    private var gridSpacing: CGFloat {
        switch columnsCount {
        case 4: return 10
        case 3: return 12
        default: return 16
        }
    }

    private func applyPinch(_ magnification: CGFloat) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            if magnification > 1.08 {
                columnsCount = max(2, columnsCount - 1)
            } else if magnification < 0.93 {
                columnsCount = min(4, columnsCount + 1)
            }
            pinchScale = 1
        }
    }

    private func toggle(_ id: String) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    private func endSelection() {
        withAnimation {
            selecting = false
            selection = []
        }
    }
}

/// Tarjeta cuadrada con portada, título y artista.
struct SongCard: View {
    let song: Song
    let list: [Song]
    var width: CGFloat? = nil
    var compactText = false
    var selected: Bool? = nil
    var onSelect: (() -> Void)? = nil

    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        VStack(alignment: .leading, spacing: compactText ? 3 : 6) {
            ArtworkView(song: song, size: width, cornerRadius: compactText ? 8 : 10)
                .shadow(color: Color.black.opacity(0.12), radius: 6, y: 3)
                .overlay(alignment: .topTrailing) {
                    if let selected {
                        SelectionCircle(selected: selected)
                            .background(Circle().fill(Color.black.opacity(0.3)).padding(1))
                            .padding(6)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if selected == nil && store.isFavorite(song.id) {
                        Image(systemName: "heart.fill")
                            .font(.caption2)
                            .foregroundStyle(Color.white)
                            .padding(5)
                            .background(Theme.accent, in: Circle())
                            .padding(6)
                    }
                }
                .opacity(selected == false ? 0.7 : 1)
                .scaleEffect(selected == true ? 0.94 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.7), value: selected)
            Text(song.title)
                .font(compactText ? .caption.weight(.medium) : .subheadline.weight(.medium))
                .lineLimit(1)
            Text(song.artist)
                .font(compactText ? .caption2 : .subheadline)
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .onTapGesture {
            if selected != nil {
                onSelect?()
            } else {
                player.playSong(song, in: list)
            }
        }
        .contextMenu {
            if selected == nil {
                SongMenuItems(song: song)
            }
        }
    }
}

// MARK: - Playlists

struct PlaylistsView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var app: AppState
    @Environment(\.compactUI) private var compact
    @State private var showNew = false
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var confirmDelete = false
    @State private var mergeIds: [String] = []
    @State private var showMerge = false

    var body: some View {
        let side: CGFloat = compact ? 50 : 64
        List {
            if !selecting {
                Button {
                    showNew = true
                } label: {
                    HStack(spacing: 14) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(.secondarySystemFill))
                            .frame(width: side, height: side)
                            .overlay(Image(systemName: "plus").font(.title2.weight(.semibold)).foregroundStyle(Theme.accent))
                        Text("Nueva playlist…")
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
            ForEach(store.playlists) { playlist in
                if selecting {
                    HStack(spacing: 14) {
                        SelectionCircle(selected: selection.contains(playlist.id))
                        PlaylistCover(playlist: playlist, size: side)
                        Text(playlist.name).lineLimit(1)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if selection.contains(playlist.id) { selection.remove(playlist.id) } else { selection.insert(playlist.id) }
                    }
                } else {
                    NavigationLink {
                        PlaylistDetailView(playlistId: playlist.id)
                    } label: {
                        HStack(spacing: 14) {
                            PlaylistCover(playlist: playlist, size: side)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 4) {
                                    if playlist.isFavorites {
                                        Image(systemName: "heart.fill").font(.caption).foregroundStyle(Theme.accent)
                                    }
                                    Text(playlist.name).lineLimit(1)
                                }
                                Text(songCountText(store.songs(in: playlist).count))
                                    .font(.subheadline)
                                    .foregroundStyle(Color.secondary)
                            }
                        }
                    }
                    .sendMenu(store.songs(in: playlist))
                }
            }
            .onDelete { store.deletePlaylists(at: $0) }
        }
        .listStyle(.plain)
        .navigationTitle(selecting ? "\(selection.count) seleccionadas" : "Playlists")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selecting ? "OK" : "Seleccionar") {
                    withAnimation {
                        selecting.toggle()
                        selection = []
                    }
                }
                .fontWeight(selecting ? .semibold : .regular)
                .disabled(store.playlists.isEmpty)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selecting {
                ActionBar {
                    ActionBarButton(title: "Descargar", icon: "arrow.down.circle") {
                        store.download(selectedSongs)
                        finish()
                    }
                    ActionBarButton(title: "Unir", icon: "arrow.triangle.merge") {
                        mergeIds = selectedSongs.map(\.id)
                        showMerge = true
                    }
                    ActionBarButton(title: "Eliminar", icon: "trash", destructive: true) {
                        confirmDelete = true
                    }
                }
                .disabled(selection.isEmpty)
            }
        }
        .confirmationDialog("¿Eliminar \(selection.count) playlist(s)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Eliminar", role: .destructive) {
                store.deletePlaylists(Array(selection))
                finish()
            }
        } message: {
            Text("Las canciones seguirán en tu biblioteca.")
        }
        .sheet(isPresented: $showNew) {
            NewPlaylistSheet().withAppEnvironment()
        }
        .sheet(isPresented: $showMerge) {
            NewPlaylistSheet(initialSongIds: mergeIds, defaultName: "Playlist combinada") { _ in finish() }
                .withAppEnvironment()
        }
    }

    private var selectedSongs: [Song] {
        var seen = Set<String>()
        var result: [Song] = []
        for playlist in store.playlists where selection.contains(playlist.id) {
            for song in store.songs(in: playlist) where seen.insert(song.id).inserted {
                result.append(song)
            }
        }
        return result
    }

    private func finish() {
        withAnimation {
            selecting = false
            selection = []
        }
    }
}

struct NewPlaylistSheet: View {
    var initialSongIds: [String] = []
    var defaultName: String = ""
    var onCreated: ((Playlist) -> Void)? = nil

    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var details = ""
    @State private var cover: UIImage? = nil
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    CoverPickerField(image: $cover)
                }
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
                        let playlist = store.createPlaylist(name: name, details: details, songIds: initialSongIds, cover: cover)
                        AppState.shared.showToast("Playlist «\(playlist.name)» creada")
                        onCreated?(playlist)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(name.trimmed.isEmpty)
                }
            }
            .onAppear {
                if name.isEmpty { name = defaultName }
                focused = defaultName.isEmpty
            }
        }
        .presentationDetents([.large])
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
    @State private var showCoverPicker = false
    @State private var coverItem: PhotosPickerItem? = nil
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @ObservedObject private var adder = LibraryAdder.shared
    @State private var confirmSend = false
    @State private var askChat = false
    @State private var pendingSend: [Song] = []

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
                PlaylistCover(playlist: playlist, cornerRadius: 12, showsName: true)
                    .sendMenu(songs)
                    .frame(width: 250)
                    .shadow(color: Color.black.opacity(0.25), radius: 18, y: 10)
                    .onTapGesture { showCoverPicker = true }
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

            if adder.isSending {
                LibraryAdderBanner()
                    .listRowSeparator(.hidden)
            }

            if songs.isEmpty {
                Button {
                    showAddSongs = true
                } label: {
                    Label("Agregar canciones", systemImage: "plus.circle.fill")
                        .foregroundStyle(Theme.accent)
                }
            }

            ForEach(Array(songs.enumerated()), id: \.element.id) { position, song in
                SongRow(song: song, selected: selecting ? selection.contains(song.id) : nil)
                    .onTapGesture {
                        if selecting {
                            if selection.contains(song.id) { selection.remove(song.id) } else { selection.insert(song.id) }
                        } else {
                            player.play(songs: songs, startAt: position)
                        }
                    }
                    .contextMenu { SongMenuItems(song: song) }
            }
            .onDelete { store.removeFromPlaylist(playlist.id, at: $0) }
            .onMove { store.movePlaylistSongs(playlist.id, from: $0, to: $1) }
        }
        .listStyle(.plain)
        .environment(\.editMode, $editMode)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(selecting ? "\(selection.count) seleccionadas" : "")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if editMode.isEditing || selecting {
                    Button("OK") {
                        withAnimation {
                            editMode = .inactive
                            selecting = false
                            selection = []
                        }
                    }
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
                            confirmSend = true
                        } label: {
                            Label("Enviar a Telegram", systemImage: "paperplane")
                        }
                        .disabled(songs.isEmpty)
                        if adder.isSending {
                            Button(role: .destructive) {
                                adder.cancelSending()
                            } label: {
                                Label("Detener envío", systemImage: "stop.circle")
                            }
                        }
                        Button {
                            withAnimation { selecting = true }
                        } label: {
                            Label("Seleccionar canciones", systemImage: "checkmark.circle")
                        }
                        Button {
                            withAnimation { editMode = .active }
                        } label: {
                            Label("Ordenar canciones", systemImage: "arrow.up.arrow.down")
                        }
                        Button {
                            showCoverPicker = true
                        } label: {
                            Label("Cambiar portada", systemImage: "photo")
                        }
                        if playlist.coverKey != nil {
                            Button {
                                store.setPlaylistCover(playlist.id, image: nil)
                            } label: {
                                Label("Usar portada automática", systemImage: "person.crop.square")
                            }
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
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selecting {
                ActionBar {
                    ActionBarButton(title: "Descargar", icon: "arrow.down.circle") {
                        store.download(songs.filter { selection.contains($0.id) })
                    }
                    ActionBarButton(title: "Me gusta", icon: "heart") {
                        store.setFavorite(Array(selection), true)
                    }
                    ActionBarButton(title: "Quitar", icon: "minus.circle", destructive: true) {
                        store.removeFromPlaylist(playlist.id, ids: Array(selection))
                        selection = []
                    }
                }
                .disabled(selection.isEmpty)
            }
        }
        .photosPicker(isPresented: $showCoverPicker, selection: $coverItem, matching: .images)
        .onChange(of: coverItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    store.setPlaylistCover(playlist.id, image: image)
                    AppState.shared.showToast("Portada actualizada")
                }
                coverItem = nil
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
        .confirmationDialog("Enviar «\(playlist.name)» a Telegram", isPresented: $confirmSend, titleVisibility: .visible) {
            let missing = songs.filter { $0.chatId == 0 && !$0.isDownloaded }
            Button("Enviar todas (\(songs.count))") { send(songs) }
            if !missing.isEmpty && missing.count < songs.count {
                Button("Solo las que no tienen audio (\(missing.count))") { send(missing) }
            }
        } message: {
            Text("Se manda un mensaje por canción con su enlace de Deezer, cada segundo. Si sales de Onda sin música sonando, sigue unos segundos y continúa cuando regreses.")
        }
        .defaultChatDialog(isPresented: $askChat) { chat in
            adder.send(pendingSend, of: playlistId, to: chat)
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

    private func send(_ list: [Song]) {
        switch adder.resolveChat() {
        case .ready(let chat):
            adder.send(list, of: playlistId, to: chat)
        case .needsChoice:
            pendingSend = list
            askChat = true
        case .unavailable:
            break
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
        let results = SongSort.title.sort(store.library.filter { $0.matches(query) })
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
                        if playlist.isFavorites {
                            store.setFavorite(songs.map(\.id), true)
                        } else {
                            let added = store.addSongs(songs.map(\.id), to: playlist.id)
                            let target = songs.count == 1 ? "Agregada" : "\(songCountText(added)) agregadas"
                            AppState.shared.showToast(added > 0 ? "\(target) a «\(playlist.name)»" : "Ya estaba en «\(playlist.name)»")
                        }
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
            .navigationTitle(songs.count == 1 ? "Agregar a playlist" : "Agregar \(songCountText(songs.count))")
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
