import SwiftUI

/// Pestaña Descubrir: busca música en internet, tu género favorito, recomendaciones y tendencias
/// (TikTok, Instagram, YouTube y lo más escuchado del país). Todo se puede enviar a Telegram.
struct DiscoverView: View {
    enum Scope: String, CaseIterable, Identifiable {
        case songs, artists, playlists, youtube
        var id: String { rawValue }
        var label: String {
            switch self {
            case .songs: return "Canciones"
            case .artists: return "Artistas"
            case .playlists: return "Playlists"
            case .youtube: return "YouTube"
            }
        }
    }

    @ObservedObject private var discover = DiscoverService.shared
    @ObservedObject private var youtube = YouTubeService.shared
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.compactUI) private var compact

    @State private var query = ""
    @State private var scope: Scope = .songs
    @State private var tracks: [DiscoverTrack] = []
    @State private var artists: [DiscoverArtist] = []
    @State private var videos: [YTVideo] = []
    @State private var searching = false
    @State private var searchError: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var searchedText = ""
    @State private var selectedTrack: DiscoverTrack?
    @State private var selectedVideo: YTVideo?
    @State private var showYouTube = false
    @State private var heroPage = 0
    @State private var playlists: [ImportedPlaylist] = []
    @State private var playlistsSearched = ""
    @State private var playlistsWithYouTube = false
    @State private var linkedPlaylist: ImportedPlaylist?

    private var cardWidth: CGFloat { compact ? 128 : 150 }

    private var automaticMenuTitle: String {
        if let genre = discover.detectedGenre { return "Automático (\(genre.name))" }
        return "Automático"
    }

    private var automaticChipTitle: String {
        if let genre = discover.detectedGenre { return "Para ti: \(genre.name)" }
        return "Para ti"
    }

    var body: some View {
        NavigationStack {
            Group {
                if query.trimmed.isEmpty {
                    home
                } else {
                    searchResults
                }
            }
            .navigationTitle("Descubrir")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Canciones, artistas, playlists o un enlace")
            .onSubmit(of: .search) {
                if !openLinkIfPlaylist(query) { runSearch(immediate: true) }
            }
            .onChange(of: query) { _, newValue in
                if newValue.trimmed.hasPrefix("http"), openLinkIfPlaylist(newValue) { return }
                if newValue.trimmed.isEmpty {
                    searchTask?.cancel()
                    tracks = []
                    artists = []
                    videos = []
                    playlists = []
                    playlistsSearched = ""
                    searchError = nil
                    searchedText = ""
                } else {
                    runSearch(immediate: false)
                }
            }
            .onChange(of: scope) { _, newValue in
                if newValue == .youtube && videos.isEmpty && !query.trimmed.isEmpty { runSearch(immediate: true) }
                if newValue == .playlists && !query.trimmed.isEmpty && playlistsSearched != query.trimmed { runSearch(immediate: true) }
            }
            .toolbar { toolbarMenu }
            .navigationDestination(for: DiscoverArtist.self) { artist in
                DiscoverArtistView(artist: artist)
            }
            .navigationDestination(for: DiscoverSection.self) { section in
                DiscoverTrackListView(section: section)
            }
            .navigationDestination(for: ImportedPlaylist.self) { playlist in
                PlaylistImportView(playlist: playlist)
            }
            .navigationDestination(item: $linkedPlaylist) { playlist in
                PlaylistImportView(playlist: playlist)
            }
            .task {
                discover.refreshOwned()
                await discover.load()
            }
            .refreshable { await discover.load(force: true) }
            .sheet(item: $selectedTrack) { track in
                DiscoverTrackSheet(track: track).withAppEnvironment()
            }
            .sheet(item: $selectedVideo) { video in
                YouTubePlayerSheet(video: video).withAppEnvironment()
            }
            .sheet(isPresented: $showYouTube) {
                YouTubeView(showsCloseButton: true).withAppEnvironment()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerBar() }
    }

    // MARK: Menú

    @ToolbarContentBuilder
    private var toolbarMenu: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Section("Tu género") {
                    Button {
                        discover.setGenre(nil)
                    } label: {
                        Label(automaticMenuTitle, systemImage: discover.isGenreAutomatic ? "checkmark" : "wand.and.stars")
                    }
                    ForEach(DiscoverGenre.all) { genre in
                        Button {
                            discover.setGenre(genre)
                        } label: {
                            if !discover.isGenreAutomatic && discover.currentGenre.id == genre.id {
                                Label(genre.name, systemImage: "checkmark")
                            } else {
                                Text(genre.name)
                            }
                        }
                    }
                }
                Divider()
                Button {
                    Task { await discover.load(force: true) }
                } label: {
                    Label("Actualizar", systemImage: "arrow.clockwise")
                }
                Button {
                    showYouTube = true
                } label: {
                    Label("Mi YouTube (recomendaciones y guardados)", systemImage: "play.rectangle")
                }
                Button {
                    app.openSettings(.youtube)
                } label: {
                    Label("Ajustes de YouTube", systemImage: "gearshape")
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
        }
    }

    // MARK: Inicio de Descubrir

    private var home: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: compact ? 22 : 28) {
                LibraryAdderBanner()
                if discover.sections.isEmpty && discover.youtubeTrending.isEmpty {
                    if discover.isLoading {
                        VStack(spacing: 12) {
                            ProgressView()
                            Text("Buscando música para ti…").foregroundStyle(Color.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                    } else {
                        EmptyStateView(
                            icon: "sparkles",
                            title: "Descubre música nueva",
                            message: discover.lastError ?? "Desliza hacia abajo para cargar recomendaciones.",
                            buttonTitle: "Cargar",
                            action: { Task { await discover.load(force: true) } }
                        )
                        .padding(.top, 40)
                    }
                } else {
                    hero
                    genreChips
                    ForEach(discover.sections) { section in
                        if section.kind == .trendingCountry || section.kind == .global {
                            chartShelf(section)
                        } else {
                            cardShelf(section)
                        }
                        if section.kind == .reels {
                            youtubeShelf
                        }
                    }
                    if discover.section(.reels) == nil {
                        youtubeShelf
                    }
                    footer
                }
            }
            .padding(.vertical, 12)
        }
    }

    /// Carrusel grande con lo que está en tendencia.
    @ViewBuilder
    private var hero: some View {
        let source = discover.section(.tiktok) ?? discover.section(.trendingCountry) ?? discover.section(.global)
        if let source, !source.tracks.isEmpty {
            let items = Array(source.tracks.prefix(6))
            TabView(selection: $heroPage) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, track in
                    HeroCard(track: track, badge: "Nº \(index + 1) · \(source.title)") {
                        selectedTrack = $0
                    }
                    .tag(index)
                    .padding(.horizontal, 20)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .automatic))
            .frame(height: compact ? 190 : 220)
        }
    }

    /// Chips para cambiar de género rápido.
    private var genreChips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    GenreChip(
                        title: automaticChipTitle,
                        icon: "wand.and.stars",
                        selected: discover.isGenreAutomatic
                    ) { discover.setGenre(nil) }
                    .id("auto")
                    ForEach(DiscoverGenre.all) { genre in
                        GenreChip(title: genre.name, icon: genre.icon, selected: !discover.isGenreAutomatic && discover.currentGenre.id == genre.id) {
                            discover.setGenre(genre)
                        }
                        .id(genre.id)
                    }
                }
                .padding(.horizontal, 20)
            }
            .onAppear {
                if !discover.isGenreAutomatic { proxy.scrollTo(discover.currentGenre.id, anchor: .center) }
            }
        }
    }

    private func header(_ section: DiscoverSection) -> some View {
        HStack(alignment: .center, spacing: 10) {
            SectionIcon(kind: section.kind)
            VStack(alignment: .leading, spacing: 1) {
                Text(section.title).font(compact ? .title3.bold() : .title2.bold()).lineLimit(1)
                Text(section.subtitle).font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            NavigationLink(value: section) {
                Text("Ver todo").font(.subheadline.weight(.semibold))
            }
        }
        .padding(.horizontal, 20)
    }

    private func cardShelf(_ section: DiscoverSection) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(section)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(section.tracks.prefix(20)) { track in
                        DiscoverTrackCard(track: track, width: cardWidth) { selectedTrack = $0 }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20)
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }

    /// Lista tipo "Top" en columnas de 4 que se deslizan de lado.
    private func chartShelf(_ section: DiscoverSection) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(section)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: Array(repeating: GridItem(.fixed(compact ? 52 : 62), spacing: 8), count: 4), spacing: 16) {
                    ForEach(Array(section.tracks.prefix(20).enumerated()), id: \.element.id) { index, track in
                        DiscoverTrackRow(track: track, rank: index + 1) { selectedTrack = $0 }
                            .frame(width: 300)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20)
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }

    @ViewBuilder
    private var youtubeShelf: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SectionIcon(kind: nil)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Tendencias en YouTube").font(compact ? .title3.bold() : .title2.bold())
                    Text("Lo más visto hoy en música").font(.subheadline).foregroundStyle(Color.secondary)
                }
                Spacer()
                if youtube.hasKey {
                    Button("Ver más") { showYouTube = true }.font(.subheadline.weight(.semibold))
                }
            }
            .padding(.horizontal, 20)
            if !youtube.hasKey {
                Button {
                    app.openSettings(.youtube)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "key.fill").foregroundStyle(Color.red)
                        Text("Agrega tu clave gratuita de YouTube para ver lo que está en tendencia.")
                            .font(.subheadline)
                            .foregroundStyle(Color.primary)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Color.secondary)
                    }
                    .padding(14)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)
            } else if discover.youtubeTrending.isEmpty {
                Text("Desliza hacia abajo para actualizar.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, 20)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(discover.youtubeTrending.prefix(20)) { video in
                            VideoCard(video: video, style: .grid)
                                .frame(width: compact ? 200 : 240)
                                .onTapGesture { selectedVideo = video }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 20)
                }
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 4) {
            if let updated = discover.lastUpdated {
                Text("Actualizado \(updated.formatted(.relative(presentation: .named))) · desliza hacia abajo para actualizar")
            }
            Text("Fuentes: Deezer, Apple Music y YouTube. Los adelantos duran 30 segundos.")
        }
        .font(.caption)
        .foregroundStyle(Color.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
    }

    // MARK: Búsqueda

    private var searchResults: some View {
        VStack(spacing: 0) {
            Picker("Buscar en", selection: $scope) {
                ForEach(Scope.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)

            LibraryAdderBanner()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if searching && currentResultsEmpty {
                        ProgressView("Buscando…")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    } else if let searchError, currentResultsEmpty {
                        EmptyStateView(icon: "exclamationmark.triangle", title: "No se pudo buscar", message: searchError)
                    } else {
                        switch scope {
                        case .songs: songResults
                        case .artists: artistResults
                        case .playlists: playlistResults
                        case .youtube: youtubeResults
                        }
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    private var currentResultsEmpty: Bool {
        switch scope {
        case .songs: return tracks.isEmpty
        case .artists: return artists.isEmpty
        case .playlists: return playlists.isEmpty
        case .youtube: return videos.isEmpty
        }
    }

    @ViewBuilder
    private var songResults: some View {
        if tracks.isEmpty {
            if !searchedText.isEmpty {
                EmptyStateView(icon: "magnifyingglass", title: "Sin resultados", message: "No encontramos canciones para «\(searchedText)».")
            }
        } else {
            if !artists.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(artists.prefix(8)) { artist in
                            NavigationLink(value: artist) { ArtistBubble(artist: artist, size: 70) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 4)
            }
            ForEach(tracks) { track in
                DiscoverTrackRow(track: track) { selectedTrack = $0 }
                    .padding(.horizontal, 20)
                Divider().padding(.leading, 84)
            }
        }
    }

    @ViewBuilder
    private var artistResults: some View {
        if artists.isEmpty {
            if !searchedText.isEmpty {
                EmptyStateView(icon: "music.mic", title: "Sin artistas", message: "No encontramos artistas para «\(searchedText)».")
            }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 14)], spacing: 18) {
                ForEach(artists) { artist in
                    NavigationLink(value: artist) { ArtistBubble(artist: artist, size: 96) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    @ViewBuilder
    private var playlistResults: some View {
        if playlists.isEmpty {
            if !playlistsSearched.isEmpty && !searching {
                EmptyStateView(icon: "music.note.list", title: "Sin playlists", message: "Prueba con otras palabras o pega aquí el enlace de una playlist de Spotify, Apple Music, YouTube o Deezer.")
            }
        } else {
            Text(youtube.hasKey
                 ? (playlistsWithYouTube ? "De Deezer y YouTube." : "De Deezer. Toca «Buscar» para incluir YouTube.") + " ¿Es de Spotify o Apple Music? Pega su enlace en el buscador."
                 : "De Deezer. Con tu clave de YouTube también salen las de YouTube. ¿Es de Spotify o Apple Music? Pega su enlace en el buscador.")
                .font(.footnote)
                .foregroundStyle(Color.secondary)
                .padding(.horizontal, 20)
            ForEach(playlists) { playlist in
                NavigationLink(value: playlist) { PlaylistResultRow(playlist: playlist) }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20)
                Divider().padding(.leading, 90)
            }
        }
    }

    /// Si pegaste un enlace de playlist (Spotify, Apple Music, YouTube, Deezer), se abre directo.
    private func openLinkIfPlaylist(_ text: String) -> Bool {
        do {
            guard let playlist = try PlaylistImport.fromLink(text) else { return false }
            linkedPlaylist = playlist
            return true
        } catch {
            AppState.shared.showToast(error.localizedDescription, isError: true)
            return true
        }
    }

    @ViewBuilder
    private var youtubeResults: some View {
        if !youtube.hasKey {
            EmptyStateView(
                icon: "key.fill",
                title: "Conecta YouTube",
                message: "Para buscar videos agrega tu clave gratuita de YouTube. Las canciones y artistas se buscan sin clave.",
                buttonTitle: "Agregar clave",
                action: { app.openSettings(.youtube) }
            )
        } else if videos.isEmpty {
            if !searchedText.isEmpty && !searching {
                EmptyStateView(icon: "play.rectangle", title: "Sin videos", message: "Toca «Buscar» en el teclado para buscar en YouTube.")
            }
        } else {
            LazyVStack(spacing: 10) {
                ForEach(videos) { video in
                    VideoCard(video: video, style: .list)
                        .onTapGesture { selectedVideo = video }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    /// Busca mientras escribes (canciones y artistas). YouTube solo al tocar «Buscar», para no gastar tu cuota.
    private func runSearch(immediate: Bool) {
        let text = query.trimmed
        guard !text.isEmpty else { return }
        searchTask?.cancel()
        searchTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 450_000_000)
                if Task.isCancelled { return }
            }
            searching = true
            searchError = nil
            do {
                let found = try await discover.search(text)
                if Task.isCancelled { return }
                tracks = found.tracks
                artists = found.artists
                searchedText = text
            } catch {
                if !Task.isCancelled { searchError = error.localizedDescription }
            }
            if scope == .playlists {
                do {
                    let found = try await PlaylistImport.search(text, includeYouTube: immediate)
                    if !Task.isCancelled {
                        playlists = found
                        playlistsSearched = text
                        playlistsWithYouTube = immediate && youtube.hasKey
                    }
                } catch {
                    if !Task.isCancelled && playlists.isEmpty { searchError = error.localizedDescription }
                }
            }
            if immediate && scope == .youtube && youtube.hasKey {
                do {
                    let list = try await youtube.search(text)
                    if !Task.isCancelled { videos = list }
                } catch {
                    if !Task.isCancelled && videos.isEmpty { searchError = error.localizedDescription }
                }
            } else if immediate {
                videos = []
            }
            if !Task.isCancelled { searching = false }
        }
    }
}

// MARK: - Piezas visuales

private struct HeroCard: View {
    let track: DiscoverTrack
    let badge: String
    let onOpen: (DiscoverTrack) -> Void

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteArtwork(url: track.largeArtworkURL ?? track.artworkURL, cornerRadius: 22, seed: track.artist)
                .blur(radius: 26)
                .overlay(Color.black.opacity(0.35).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
            HStack(alignment: .center, spacing: 16) {
                RemoteArtwork(url: track.largeArtworkURL ?? track.artworkURL, cornerRadius: 14, seed: track.artist)
                    .frame(width: 128, height: 128)
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
                VStack(alignment: .leading, spacing: 6) {
                    Text(badge.uppercased())
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .lineLimit(1)
                    Text(track.title)
                        .font(.title3.bold())
                        .foregroundStyle(Color.white)
                        .lineLimit(2)
                    Text(track.artist)
                        .font(.subheadline)
                        .foregroundStyle(Color.white.opacity(0.85))
                        .lineLimit(1)
                    PreviewButton(track: track, size: 38)
                        .padding(.top, 4)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { onOpen(track) }
        .contextMenu { DiscoverQuickActions(track: track, onOpen: onOpen) }
    }
}

private struct GenreChip: View {
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background {
                    if selected {
                        Capsule().fill(Theme.accentGradient)
                    } else {
                        Capsule().fill(Color(.secondarySystemBackground))
                    }
                }
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: selected)
    }
}

/// Ícono de color para cada sección (nil = YouTube).
private struct SectionIcon: View {
    let kind: DiscoverSection.Kind?

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(Color.white)
            .frame(width: 32, height: 32)
            .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var symbol: String {
        switch kind {
        case .genre: return "guitars.fill"
        case .forYou: return "sparkles"
        case .moreFromArtists: return "music.mic"
        case .trendingCountry: return "chart.line.uptrend.xyaxis"
        case .tiktok: return "music.note"
        case .reels: return "camera.fill"
        case .global: return "globe"
        case nil: return "play.rectangle.fill"
        }
    }

    private var colors: [Color] {
        switch kind {
        case .genre: return [Color(red: 0.99, green: 0.58, blue: 0.24), Color(red: 0.90, green: 0.20, blue: 0.38)]
        case .forYou: return [Color(red: 0.70, green: 0.40, blue: 0.98), Color(red: 0.36, green: 0.42, blue: 0.98)]
        case .moreFromArtists: return [Color(red: 0.98, green: 0.36, blue: 0.45), Color(red: 0.62, green: 0.10, blue: 0.45)]
        case .trendingCountry: return [Color(red: 0.20, green: 0.78, blue: 0.45), Color(red: 0.05, green: 0.50, blue: 0.40)]
        case .tiktok: return [Color(red: 0.15, green: 0.95, blue: 0.92), Color(red: 1.0, green: 0.17, blue: 0.40)]
        case .reels: return [Color(red: 0.99, green: 0.70, blue: 0.20), Color(red: 0.86, green: 0.15, blue: 0.55), Color(red: 0.50, green: 0.25, blue: 0.85)]
        case .global: return [Color(red: 0.30, green: 0.60, blue: 1.0), Color(red: 0.12, green: 0.25, blue: 0.70)]
        case nil: return [Color(red: 1.0, green: 0.15, blue: 0.15), Color(red: 0.75, green: 0.05, blue: 0.10)]
        }
    }
}
