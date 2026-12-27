import SwiftUI

// MARK: - Lista de canciones (todas, por artista, por álbum, por chat…)

struct SongsListView: View {
    let title: String
    var filter: ((Song) -> Bool)? = nil
    var defaultSort: SongSort? = nil
    var initialFilter: SongFilter = .all
    var showsFilters = true

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayer
    @AppStorage(Pref.songsSort) private var sortRaw = SongSort.recent.rawValue
    @State private var localSort: SongSort? = nil
    @State private var query = ""
    @State private var activeFilter: SongFilter? = nil
    @State private var selecting = false
    @State private var selection: Set<String> = []

    private var sort: SongSort { localSort ?? defaultSort ?? SongSort(rawValue: sortRaw) ?? .recent }
    private var currentFilter: SongFilter { activeFilter ?? initialFilter }

    private var sortBinding: Binding<SongSort> {
        Binding(
            get: { sort },
            set: { newValue in
                if defaultSort == nil { sortRaw = newValue.rawValue } else { localSort = newValue }
            }
        )
    }

    private var filterBinding: Binding<SongFilter> {
        Binding(get: { currentFilter }, set: { activeFilter = $0 })
    }

    private var baseSongs: [Song] {
        if currentFilter == .duplicates {
            let ids = store.duplicateSongIds
            var list = store.songs.filter { ids.contains($0.id) }
            if let filter { list = list.filter(filter) }
            return list
        }
        var list = store.library
        if let filter { list = list.filter(filter) }
        switch currentFilter {
        case .favorites: list = list.filter { store.isFavorite($0.id) }
        case .downloaded: list = list.filter { $0.isDownloaded }
        case .unplayed: list = list.filter { $0.playCount == 0 }
        default: break
        }
        return list
    }

    var body: some View {
        let songs = sort.sort(baseSongs.filter { $0.matches(query) })
        let sections = makeSections(songs)
        List {
            if songs.isEmpty {
                EmptyStateView(
                    icon: query.isEmpty ? currentFilter.icon : "magnifyingglass",
                    title: query.isEmpty ? emptyTitle : "Sin resultados",
                    message: query.isEmpty ? emptyMessage : "Prueba con otro nombre o artista."
                )
                .listRowSeparator(.hidden)
            } else {
                if !selecting {
                    PlayShuffleButtons(
                        onPlay: { player.play(songs: songs) },
                        onShuffle: { player.play(songs: songs, shuffled: true) }
                    )
                    .listRowSeparator(.hidden)
                    .padding(.vertical, 4)
                }

                if sections.isEmpty {
                    ForEach(songs) { song in
                        row(song, in: songs)
                    }
                } else {
                    ForEach(sections) { section in
                        Section {
                            ForEach(section.songs) { song in
                                row(song, in: songs)
                            }
                        } header: {
                            Text(section.title)
                                .font(.subheadline.weight(.semibold))
                        }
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
        .navigationTitle(selecting ? "\(selection.count) seleccionadas" : title)
        .navigationBarTitleDisplayMode(selecting ? .inline : .large)
        .searchable(text: $query, prompt: "Buscar canciones")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if selecting {
                    Button(selection.count == songs.count ? "Ninguna" : "Todas") {
                        selection = selection.count == songs.count ? [] : Set(songs.map(\.id))
                    }
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if selecting {
                    Button("OK") { finishSelection() }
                        .fontWeight(.semibold)
                } else {
                    Menu {
                        if showsFilters {
                            Picker("Mostrar", selection: filterBinding) {
                                ForEach(SongFilter.allCases, id: \.self) { option in
                                    Label(option.label, systemImage: option.icon).tag(option)
                                }
                            }
                            Divider()
                        }
                        Picker("Ordenar por", selection: sortBinding) {
                            ForEach(SongSort.allCases) { option in
                                Label(option.label, systemImage: option.icon).tag(option)
                            }
                        }
                        Divider()
                        Button {
                            store.download(songs)
                        } label: {
                            Label("Descargar estas canciones", systemImage: "arrow.down.circle")
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease")
                    }
                    Menu {
                        Button {
                            withAnimation { selecting = true }
                        } label: {
                            Label("Seleccionar", systemImage: "checkmark.circle")
                        }
                        Button {
                            store.download(songs)
                        } label: {
                            Label("Descargar estas canciones", systemImage: "arrow.down.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .disabled(songs.isEmpty)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selecting {
                SongSelectionBar(songs: songs.filter { selection.contains($0.id) }) { finishSelection() }
            }
        }
    }

    @ViewBuilder
    private func row(_ song: Song, in songs: [Song]) -> some View {
        SongRow(song: song, selected: selecting ? selection.contains(song.id) : nil)
            .onTapGesture {
                if selecting {
                    if selection.contains(song.id) { selection.remove(song.id) } else { selection.insert(song.id) }
                } else {
                    let position = songs.firstIndex(where: { $0.id == song.id }) ?? 0
                    player.play(songs: songs, startAt: position)
                }
            }
            .contextMenu {
                if !selecting { SongMenuItems(song: song) }
            }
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
                    store.toggleFavorite(song)
                } label: {
                    Label("Me gusta", systemImage: store.isFavorite(song.id) ? "heart.slash" : "heart")
                }
                .tint(Color.pink)
                Button {
                    player.playNext(song)
                } label: {
                    Label("A continuación", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                .tint(Color.indigo)
            }
    }

    private func makeSections(_ songs: [Song]) -> [SongGroup] {
        if currentFilter == .duplicates {
            let visible = Set(songs.map(\.id))
            return store.duplicateGroups.compactMap { group -> SongGroup? in
                let members = group.filter { visible.contains($0.id) }
                guard let first = members.first else { return nil }
                return SongGroup(title: "\(first.title) · \(members.count) copias", songs: members)
            }
        }
        guard sort.groupsIntoSections else { return [] }
        var result: [SongGroup] = []
        var currentTitle: String?
        var bucket: [Song] = []
        for song in songs {
            let sectionTitle = sort.sectionTitle(for: song)
            if sectionTitle != currentTitle {
                if let currentTitle, !bucket.isEmpty { result.append(SongGroup(title: currentTitle, songs: bucket)) }
                currentTitle = sectionTitle
                bucket = []
            }
            bucket.append(song)
        }
        if let currentTitle, !bucket.isEmpty { result.append(SongGroup(title: currentTitle, songs: bucket)) }
        return result
    }

    private var emptyTitle: String {
        switch currentFilter {
        case .favorites: return "Aún no tienes favoritas"
        case .downloaded: return "Nada descargado"
        case .duplicates: return "Sin duplicados"
        case .unplayed: return "Ya escuchaste todo"
        case .all: return "Sin canciones"
        }
    }

    private var emptyMessage: String {
        switch currentFilter {
        case .favorites: return "Toca ♡ en cualquier canción. Se creará tu playlist «Favoritas» y se descargarán para escucharlas sin conexión."
        case .downloaded: return "Descarga canciones para escucharlas sin internet."
        case .duplicates: return "No hay canciones repetidas en tus chats."
        case .unplayed: return "Todas tus canciones ya sonaron al menos una vez."
        case .all: return "Sincroniza tu chat de Telegram para ver tus canciones aquí."
        }
    }

    private func finishSelection() {
        withAnimation {
            selecting = false
            selection = []
        }
    }
}

/// Filtros rápidos en forma de "chips".
struct FilterChips: View {
    let selected: SongFilter
    let duplicateCount: Int
    let onSelect: (SongFilter) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SongFilter.allCases) { option in
                    let isOn = option == selected
                    Button {
                        onSelect(option)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: option.icon).font(.caption)
                            Text(option.label)
                            if option == .duplicates && duplicateCount > 0 {
                                Text("\(duplicateCount)")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(isOn ? Color.white.opacity(0.25) : Theme.accent.opacity(0.15), in: Capsule())
                            }
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(isOn ? Theme.accent : Color(.secondarySystemFill), in: Capsule())
                        .foregroundStyle(isOn ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

// MARK: - Artistas

struct ArtistsView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.compactUI) private var compact
    @State private var query = ""
    @State private var selecting = false
    @State private var selection: Set<String> = []

    var body: some View {
        let artists = store.artists.filter { query.trimmed.isEmpty || $0.name.localizedStandardContains(query.trimmed) }
        let side: CGFloat = compact ? 42 : 54
        List(artists) { artist in
            if selecting {
                HStack(spacing: 14) {
                    SelectionCircle(selected: selection.contains(artist.name))
                    ArtworkView(song: artist.songs.first, size: side, cornerRadius: side / 2)
                    Text(artist.name).lineLimit(1)
                    Spacer()
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    if selection.contains(artist.name) { selection.remove(artist.name) } else { selection.insert(artist.name) }
                }
            } else {
                NavigationLink {
                    SongsListView(title: artist.name, filter: { $0.artist == artist.name }, defaultSort: .title, showsFilters: false)
                } label: {
                    HStack(spacing: 14) {
                        ArtworkView(song: artist.songs.first, size: side, cornerRadius: side / 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(artist.name).lineLimit(1)
                            Text(songCountText(artist.songs.count))
                                .font(.subheadline)
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
                .sendMenu(artist.songs)
            }
        }
        .listStyle(.plain)
        .overlay {
            if store.library.isEmpty {
                ContentUnavailableView("Sin artistas", systemImage: "music.mic", description: Text("Aparecerán cuando sincronices tu música."))
            }
        }
        .navigationTitle(selecting ? "\(selection.count) seleccionados" : "Artistas")
        .searchable(text: $query, prompt: "Buscar artistas")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selecting ? "OK" : "Seleccionar") {
                    withAnimation {
                        selecting.toggle()
                        selection = []
                    }
                }
                .fontWeight(selecting ? .semibold : .regular)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selecting {
                SongSelectionBar(songs: artists.filter { selection.contains($0.name) }.flatMap(\.songs)) {
                    withAnimation {
                        selecting = false
                        selection = []
                    }
                }
            }
        }
    }
}

// MARK: - Álbumes

struct AlbumsView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var selecting = false
    @State private var selection: Set<String> = []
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
                        if selecting {
                            albumCard(album)
                                .overlay(alignment: .topTrailing) {
                                    SelectionCircle(selected: selection.contains(album.id))
                                        .background(Circle().fill(Color.black.opacity(0.3)).padding(1))
                                        .padding(8)
                                }
                                .onTapGesture {
                                    if selection.contains(album.id) { selection.remove(album.id) } else { selection.insert(album.id) }
                                }
                        } else {
                            NavigationLink {
                                SongsListView(title: album.name, filter: { $0.album == album.name }, defaultSort: .title, showsFilters: false)
                            } label: {
                                albumCard(album)
                            }
                            .buttonStyle(.plain)
                            .sendMenu(album.songs)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
        }
        .navigationTitle(selecting ? "\(selection.count) seleccionados" : "Álbumes")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selecting ? "OK" : "Seleccionar") {
                    withAnimation {
                        selecting.toggle()
                        selection = []
                    }
                }
                .fontWeight(selecting ? .semibold : .regular)
                .disabled(albums.isEmpty)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selecting {
                SongSelectionBar(songs: albums.filter { selection.contains($0.id) }.flatMap(\.songs)) {
                    withAnimation {
                        selecting = false
                        selection = []
                    }
                }
            }
        }
    }

    private func albumCard(_ album: AlbumGroup) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ArtworkView(song: album.songs.first, cornerRadius: 10)
                .shadow(color: Color.black.opacity(0.12), radius: 6, y: 3)
            Text(album.name).font(.subheadline.weight(.medium)).lineLimit(1)
            Text(album.artist).font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1)
        }
        .opacity(selecting && !selection.contains(album.id) ? 0.7 : 1)
        .contentShape(Rectangle())
    }
}

// MARK: - Géneros

struct GenresView: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        let genres = store.genres
        List {
            Section {
                ForEach(genres) { genre in
                    NavigationLink {
                        SongsListView(title: genre.title, filter: { ($0.genre ?? "Sin género") == genre.title }, defaultSort: .artist, showsFilters: false)
                    } label: {
                        HStack(spacing: 14) {
                            ZStack {
                                LinearGradient(colors: Theme.palette(for: genre.title), startPoint: .topLeading, endPoint: .bottomTrailing)
                                Image(systemName: genre.title == "Sin género" ? "questionmark" : "guitars")
                                    .font(.headline)
                                    .foregroundStyle(Color.white)
                            }
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(genre.title).lineLimit(1)
                                Text(songCountText(genre.songs.count)).font(.subheadline).foregroundStyle(Color.secondary)
                            }
                        }
                    }
                    .sendMenu(genre.songs)
                }
            } footer: {
                Text("El género se toma de las etiquetas del archivo cuando descargas la canción.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Géneros")
    }
}

// MARK: - Descargas

struct DownloadsView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayer
    @AppStorage(Pref.saveOnPlay) private var saveOnPlay = false
    @State private var usedSpace: Int64 = 0
    @State private var confirmDeleteAll = false
    @State private var selecting = false
    @State private var selection: Set<String> = []

    var body: some View {
        let downloaded = store.downloadedSongs
        let inProgress = store.downloadProgress.keys.compactMap { store.song($0) }.sorted { $0.title < $1.title }
        List {
            if !selecting {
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
            }

            Section {
                if downloaded.isEmpty {
                    Text("Aún no has descargado canciones. Toca «…» en cualquier canción y elige Descargar, o usa «Descargar todo».")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                } else {
                    if !selecting {
                        PlayShuffleButtons(
                            onPlay: { player.play(songs: downloaded) },
                            onShuffle: { player.play(songs: downloaded, shuffled: true) }
                        )
                        .listRowSeparator(.hidden)
                    }
                    ForEach(Array(downloaded.enumerated()), id: \.element.id) { position, song in
                        SongRow(song: song, selected: selecting ? selection.contains(song.id) : nil)
                            .onTapGesture {
                                if selecting {
                                    if selection.contains(song.id) { selection.remove(song.id) } else { selection.insert(song.id) }
                                } else {
                                    player.play(songs: downloaded, startAt: position)
                                }
                            }
                            .contextMenu { SongMenuItems(song: song) }
                    }
                    .onDelete { offsets in
                        for i in offsets { store.removeDownload(downloaded[i].id) }
                    }
                }
            }

            if !selecting {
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
                    NavigationLink {
                        ManageContentView(kind: .downloads)
                    } label: {
                        Label("Eliminar por grupo o una por una", systemImage: "square.stack.3d.down.right")
                    }
                } footer: {
                    Text("Las canciones descargadas se reproducen sin internet, sin Wi‑Fi ni datos móviles. También las verás en la app Archivos › Onda.")
                }
            }

        }
        .listStyle(.plain)
        .navigationTitle(selecting ? "\(selection.count) seleccionadas" : "Descargas")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if selecting {
                    Button("OK") {
                        withAnimation {
                            selecting = false
                            selection = []
                        }
                    }
                    .fontWeight(.semibold)
                } else {
                    Button {
                        withAnimation { selecting = true }
                    } label: {
                        Image(systemName: "checkmark.circle")
                    }
                    .disabled(downloaded.isEmpty)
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
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selecting {
                SongSelectionBar(songs: downloaded.filter { selection.contains($0.id) }) {
                    withAnimation {
                        selecting = false
                        selection = []
                    }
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
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var app: AppState
    @Environment(\.openURL) private var openURL

    var body: some View {
        let counts = store.countBySource()
        List {
            if store.sources.isEmpty {
                EmptyStateView(
                    icon: "paperplane",
                    title: "Sin chats conectados",
                    message: "Ve a Configuración › Telegram y elige el chat o canal donde guardas tus canciones.",
                    buttonTitle: "Ir a Telegram",
                    action: { app.openSettings(.telegram) }
                )
                .listRowSeparator(.hidden)
            }
            ForEach(store.sources) { source in
                NavigationLink {
                    SongsListView(title: source.title, filter: { $0.chatId == source.id })
                } label: {
                    HStack(spacing: 14) {
                        ChatAvatar(chatId: source.id, title: source.title, photoFileId: source.photoFileId, isSavedMessages: source.isSavedMessages ?? (source.title == "Mensajes guardados"), size: 46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.title).lineLimit(1)
                            Text("\(source.kind) · \(songCountText(counts[source.id] ?? 0))")
                                .font(.subheadline)
                                .foregroundStyle(Color.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .contextMenu {
                    Button {
                        Task {
                            if let url = await telegram.chatLink(for: source.id) { openURL(url) }
                        }
                    } label: {
                        Label("Abrir en Telegram", systemImage: "paperplane")
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Chats de Telegram")
    }
}
