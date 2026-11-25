import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var app: AppState

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if store.songs.isEmpty {
                        WelcomeCard()
                            .padding(.horizontal, 20)
                    } else {
                        heroTiles
                            .padding(.horizontal, 20)

                        let recentlyPlayed = store.recentlyPlayed
                        if !recentlyPlayed.isEmpty {
                            SongShelf(title: "Escuchadas recientemente", songs: Array(recentlyPlayed.prefix(20)))
                        }

                        if !store.playlists.isEmpty {
                            playlistShelf
                        }

                        SongShelf(title: "Agregadas recientemente", songs: Array(store.recentlyAdded.prefix(20)))

                        let top = Array(store.mostPlayed.prefix(5))
                        if !top.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                SectionTitle(title: "Tus favoritas", subtitle: "Las que más escuchas")
                                    .padding(.horizontal, 20)
                                ForEach(Array(top.enumerated()), id: \.element.id) { position, song in
                                    HStack(spacing: 12) {
                                        Text("\(position + 1)")
                                            .font(.title3.bold().monospacedDigit())
                                            .foregroundStyle(Theme.accent)
                                            .frame(width: 24)
                                        SongRow(song: song)
                                    }
                                    .padding(.horizontal, 20)
                                    .contentShape(Rectangle())
                                    .onTapGesture { player.play(songs: top, startAt: position) }
                                    .contextMenu { SongMenuItems(song: song) }
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 12)
            }
            .navigationTitle("Inicio")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        app.tab = .telegram
                    } label: {
                        AvatarView(mini: telegram.userMini, name: telegram.userName.isEmpty ? "Onda" : telegram.userName, size: 34)
                    }
                    .buttonStyle(.plain)
                }
            }
            .refreshable { await telegram.syncAll() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerBar() }
    }

    private var heroTiles: some View {
        let downloaded = store.downloadedSongs
        return HStack(spacing: 12) {
            HeroTile(
                title: "Mezcla",
                subtitle: "\(songCountText(store.songs.count)) en aleatorio",
                icon: "shuffle",
                colors: [Color(red: 0.98, green: 0.30, blue: 0.42), Color(red: 0.62, green: 0.10, blue: 0.45)]
            ) {
                player.play(songs: store.songs, shuffled: true)
            }
            HeroTile(
                title: "Sin conexión",
                subtitle: downloaded.isEmpty ? "Descarga tus canciones" : "\(songCountText(downloaded.count)) descargadas",
                icon: "arrow.down.circle.fill",
                colors: [Color(red: 0.36, green: 0.42, blue: 0.98), Color(red: 0.20, green: 0.12, blue: 0.55)]
            ) {
                if downloaded.isEmpty {
                    app.tab = .library
                } else {
                    player.play(songs: downloaded, shuffled: true)
                }
            }
        }
    }

    private var playlistShelf: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Tus playlists")
                .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(store.playlists) { playlist in
                        NavigationLink {
                            PlaylistDetailView(playlistId: playlist.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                PlaylistCover(playlist: playlist, size: 160, cornerRadius: 10)
                                    .shadow(color: Color.black.opacity(0.12), radius: 6, y: 3)
                                Text(playlist.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text(songCountText(playlist.songIds.count)).font(.subheadline).foregroundStyle(Color.secondary)
                            }
                            .frame(width: 160)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }
}

struct HeroTile: View {
    let title: String
    let subtitle: String
    let icon: String
    let colors: [Color]
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.title2.weight(.semibold))
                Spacer(minLength: 0)
                Text(title).font(.headline)
                Text(subtitle).font(.caption).opacity(0.85).lineLimit(2)
            }
            .foregroundStyle(Color.white)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 124, alignment: .leading)
            .background(
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .shadow(color: colors.first?.opacity(0.35) ?? Color.clear, radius: 10, y: 5)
        }
        .buttonStyle(PressScaleStyle())
    }
}

struct SongShelf: View {
    let title: String
    let songs: [Song]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: title)
                .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(songs) { song in
                        SongCard(song: song, list: songs, width: 150)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }
}

struct WelcomeCard: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var telegram: TelegramService

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ZStack {
                Circle().fill(Color.white.opacity(0.18)).frame(width: 72, height: 72)
                Image(systemName: "music.note")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Color.white)
            }
            Text("Tu música de Telegram, en un reproductor de verdad")
                .font(.title2.bold())
                .foregroundStyle(Color.white)
            VStack(alignment: .leading, spacing: 10) {
                step(1, "Conecta tu cuenta de Telegram.")
                step(2, "Elige el chat o canal donde guardas tus canciones.")
                step(3, "Escucha, crea playlists y descarga para oír sin internet.")
            }
            Button {
                app.tab = .telegram
            } label: {
                Text(telegram.isReady ? "Elegir mi chat de música" : "Conectar Telegram")
                    .font(.headline)
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.white, in: Capsule())
            }
            .buttonStyle(PressScaleStyle())
        }
        .padding(22)
        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: Theme.accent.opacity(0.35), radius: 18, y: 8)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.subheadline.bold())
                .foregroundStyle(Theme.accent)
                .frame(width: 24, height: 24)
                .background(Color.white, in: Circle())
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Color.white.opacity(0.95))
        }
    }
}
