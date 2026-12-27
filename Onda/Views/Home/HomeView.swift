import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var app: AppState
    @State private var showMostPlayedSheet = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if store.library.isEmpty {
                        WelcomeCard()
                            .padding(.horizontal, 20)
                    } else {
                        heroTiles
                            .padding(.horizontal, 20)

                        let heavy = store.heavyRotation
                        if heavy.count >= 20 {
                            MostPlayedPromo(count: heavy.count, exists: store.mostPlayedPlaylist != nil) {
                                if store.mostPlayedPlaylist != nil {
                                    store.refreshMostPlayedPlaylist()
                                } else {
                                    showMostPlayedSheet = true
                                }
                            }
                            .padding(.horizontal, 20)
                        }

                        let recentlyPlayed = store.recentlyPlayed
                        if !recentlyPlayed.isEmpty {
                            SongShelf(title: "Escuchadas recientemente", songs: Array(recentlyPlayed.prefix(20)))
                        }

                        let favorites = store.favoriteSongs
                        if !favorites.isEmpty {
                            SongShelf(title: "Tus favoritas", songs: Array(favorites.prefix(20)))
                        }

                        if !store.playlists.isEmpty {
                            playlistShelf
                        }

                        SongShelf(title: "Agregadas recientemente", songs: Array(store.recentlyAdded.prefix(20)))

                        let top = store.monthlyTop
                        if !top.isEmpty {
                            monthlyTop(top)
                        }
                    }
                }
                .padding(.vertical, 12)
            }
            .navigationTitle("Inicio")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        app.openSettings()
                    } label: {
                        ProfileAvatar(size: 32)
                    }
                    .buttonStyle(.plain)
                }
            }
            .refreshable { await telegram.syncAll() }
            .sheet(isPresented: $showMostPlayedSheet) {
                MostPlayedPlaylistSheet().withAppEnvironment()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerBar() }
    }

    private var heroTiles: some View {
        let downloaded = store.downloadedSongs
        return HStack(spacing: 12) {
            HeroTile(
                title: "Mezcla",
                subtitle: "\(songCountText(store.library.count)) en aleatorio",
                icon: "shuffle",
                colors: [Color(red: 0.98, green: 0.30, blue: 0.42), Color(red: 0.62, green: 0.10, blue: 0.45)]
            ) {
                player.play(songs: store.library, shuffled: true)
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

    private func monthlyTop(_ top: [(song: Song, count: Int)]) -> some View {
        let songs = top.map { $0.song }
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Lo más escuchado del mes", subtitle: "Tus últimos 30 días")
                .padding(.horizontal, 20)
            ForEach(Array(top.enumerated()), id: \.element.song.id) { position, item in
                HStack(spacing: 12) {
                    Text("\(position + 1)")
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(Theme.accent)
                        .frame(width: 24)
                    SongRow(song: item.song)
                    Text("\(item.count)×")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.secondary)
                }
                .padding(.horizontal, 20)
                .contentShape(Rectangle())
                .onTapGesture { player.play(songs: songs, startAt: position) }
                .contextMenu { SongMenuItems(song: item.song) }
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
                                PlaylistCover(playlist: playlist, size: 160, cornerRadius: 10, showsName: true)
                                    .shadow(color: Color.black.opacity(0.12), radius: 6, y: 3)
                                Text(playlist.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text(songCountText(playlist.songIds.count)).font(.subheadline).foregroundStyle(Color.secondary)
                            }
                            .frame(width: 160)
                        }
                        .buttonStyle(.plain)
                        .sendMenu(store.songs(in: playlist))
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }
}

/// Portada "Crea tu playlist de canciones más escuchadas".
struct MostPlayedPromo: View {
    let count: Int
    let exists: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                ZStack {
                    LinearGradient(colors: [Color(red: 1.0, green: 0.60, blue: 0.24), Color(red: 0.92, green: 0.18, blue: 0.40)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    VStack(spacing: 0) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 26, weight: .bold))
                        Text("\(count)")
                            .font(.system(size: 30, weight: .heavy, design: .rounded))
                            .contentTransition(.numericText())
                    }
                    .foregroundStyle(Color.white)
                }
                .frame(width: 104, height: 104)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: Color(red: 0.92, green: 0.18, blue: 0.40).opacity(0.35), radius: 10, y: 5)

                VStack(alignment: .leading, spacing: 6) {
                    Text(exists ? "Actualiza tu playlist de más escuchadas" : "Crea tu playlist de canciones más escuchadas")
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                        .multilineTextAlignment(.leading)
                    Text("\(count) canciones que has escuchado 6 veces o más")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.leading)
                    Text(exists ? "Toca para actualizar" : "Toca para crearla")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
    }
}

/// Menú para crear la playlist de más escuchadas: nombre y portada.
struct MostPlayedPlaylistSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = "Mis más escuchadas"
    @State private var cover: UIImage? = nil

    var body: some View {
        let songs = store.heavyRotation
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "flame.fill")
                            .font(.title2)
                            .foregroundStyle(Color.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(songs.count) canciones").font(.headline)
                            Text("Las que has escuchado al menos 6 veces.")
                                .font(.subheadline)
                                .foregroundStyle(Color.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("Nombre") {
                    TextField("Nombre de la playlist", text: $name)
                        .font(.title3)
                }
                Section("Portada") {
                    CoverPickerField(image: $cover, note: "Si no eliges una portada, se usará tu foto de perfil.")
                }
                Section("Canciones") {
                    ForEach(songs.prefix(8)) { song in
                        HStack(spacing: 10) {
                            ArtworkView(song: song, size: 36, cornerRadius: 5)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(song.title).font(.subheadline).lineLimit(1)
                                Text(song.artist).font(.caption).foregroundStyle(Color.secondary).lineLimit(1)
                            }
                            Spacer()
                            Text("\(song.playCount)×").font(.caption.monospacedDigit()).foregroundStyle(Color.secondary)
                        }
                    }
                    if songs.count > 8 {
                        Text("y \(songs.count - 8) más…").font(.footnote).foregroundStyle(Color.secondary)
                    }
                }
            }
            .navigationTitle("Tus más escuchadas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Crear") {
                        if cover == nil {
                            AppState.shared.showToast("Se usará tu foto de perfil como portada")
                        }
                        store.createMostPlayedPlaylist(name: name, cover: cover)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(name.trimmed.isEmpty)
                }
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
                step(1, "Conecta tu cuenta de Telegram en Configuración.")
                step(2, "Elige el chat o canal donde guardas tus canciones.")
                step(3, "Escucha, crea playlists y descarga para oír sin internet.")
            }
            Button {
                app.openSettings(.telegram)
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
