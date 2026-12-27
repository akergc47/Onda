import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayer
    @State private var query = ""

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        NavigationStack {
            Group {
                if query.trimmed.isEmpty {
                    browse
                } else {
                    results
                }
            }
            .navigationTitle("Buscar")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Canciones, artistas o playlists")
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerBar() }
    }

    private var browse: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Explorar tu música")
                    .font(.title2.bold())
                    .padding(.top, 8)
                LazyVGrid(columns: columns, spacing: 14) {
                    CategoryTile(title: "Todas las canciones", icon: "music.note", colors: [Color(red: 0.98, green: 0.32, blue: 0.44), Color(red: 0.70, green: 0.10, blue: 0.40)]) {
                        SongsListView(title: "Canciones")
                    }
                    CategoryTile(title: "Favoritas", icon: "heart.fill", colors: [Color(red: 1.0, green: 0.38, blue: 0.55), Color(red: 0.62, green: 0.16, blue: 0.62)]) {
                        SongsListView(title: "Favoritas", initialFilter: .favorites)
                    }
                    CategoryTile(title: "Géneros", icon: "guitars.fill", colors: [Color(red: 0.95, green: 0.75, blue: 0.25), Color(red: 0.85, green: 0.40, blue: 0.15)]) {
                        GenresView()
                    }
                    CategoryTile(title: "Descargadas", icon: "arrow.down.circle.fill", colors: [Color(red: 0.20, green: 0.75, blue: 0.55), Color(red: 0.05, green: 0.42, blue: 0.40)]) {
                        SongsListView(title: "Descargadas", initialFilter: .downloaded)
                    }
                    CategoryTile(title: "Artistas", icon: "music.mic", colors: [Color(red: 0.62, green: 0.40, blue: 0.98), Color(red: 0.32, green: 0.14, blue: 0.66)]) {
                        ArtistsView()
                    }
                    CategoryTile(title: "Playlists", icon: "music.note.list", colors: [Color(red: 1.0, green: 0.62, blue: 0.25), Color(red: 0.88, green: 0.30, blue: 0.20)]) {
                        PlaylistsView()
                    }
                    CategoryTile(title: "Álbumes", icon: "square.stack.fill", colors: [Color(red: 0.30, green: 0.60, blue: 0.98), Color(red: 0.10, green: 0.28, blue: 0.70)]) {
                        AlbumsView()
                    }
                    CategoryTile(title: "Más escuchadas", icon: "flame.fill", colors: [Color(red: 0.98, green: 0.45, blue: 0.70), Color(red: 0.62, green: 0.18, blue: 0.62)]) {
                        SongsListView(title: "Más escuchadas", filter: { $0.playCount > 0 }, defaultSort: .mostPlayed)
                    }
                    CategoryTile(title: "Nunca escuchadas", icon: "sparkles", colors: [Color(red: 0.25, green: 0.78, blue: 0.90), Color(red: 0.08, green: 0.40, blue: 0.62)]) {
                        SongsListView(title: "Nunca escuchadas", initialFilter: .unplayed)
                    }
                    CategoryTile(title: "Chats de Telegram", icon: "paperplane.fill", colors: [Color(red: 0.35, green: 0.62, blue: 0.95), Color(red: 0.16, green: 0.36, blue: 0.75)]) {
                        SourcesView()
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
    }

    private var results: some View {
        let q = query.trimmed
        let songs = SongSort.title.sort(store.library.filter { $0.matches(q) })
        let artists = store.artists.filter { $0.name.localizedStandardContains(q) }
        let playlists = store.playlists.filter { $0.name.localizedStandardContains(q) }
        return List {
            if songs.isEmpty && artists.isEmpty && playlists.isEmpty {
                ContentUnavailableView.search(text: q)
                    .listRowSeparator(.hidden)
            }
            if !artists.isEmpty {
                Section("Artistas") {
                    ForEach(artists.prefix(8)) { artist in
                        NavigationLink {
                            SongsListView(title: artist.name, filter: { $0.artist == artist.name }, defaultSort: .title, showsFilters: false)
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkView(song: artist.songs.first, size: 46, cornerRadius: 23)
                                Text(artist.name)
                            }
                        }
                        .sendMenu(artist.songs)
                    }
                }
            }
            if !playlists.isEmpty {
                Section("Playlists") {
                    ForEach(playlists) { playlist in
                        NavigationLink {
                            PlaylistDetailView(playlistId: playlist.id)
                        } label: {
                            HStack(spacing: 12) {
                                PlaylistCover(playlist: playlist, size: 46, cornerRadius: 6)
                                Text(playlist.name)
                            }
                        }
                        .sendMenu(store.songs(in: playlist))
                    }
                }
            }
            if !songs.isEmpty {
                Section("Canciones") {
                    ForEach(Array(songs.prefix(100).enumerated()), id: \.element.id) { position, song in
                        SongRow(song: song)
                            .onTapGesture { player.play(songs: songs, startAt: position) }
                            .contextMenu { SongMenuItems(song: song) }
                    }
                }
            }
        }
        .listStyle(.plain)
    }
}

struct CategoryTile<Destination: View>: View {
    let title: String
    let icon: String
    let colors: [Color]
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: icon)
                    .font(.system(size: 46, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.28))
                    .rotationEffect(.degrees(18))
                    .offset(x: 18, y: 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.leading)
                    .padding(12)
            }
            .frame(height: 100)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
    }
}
