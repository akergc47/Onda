import SwiftUI
import UIKit

// MARK: - Imagen de internet

struct RemoteArtwork: View {
    let url: URL?
    var cornerRadius: CGFloat = 10
    var seed: String = ""
    var icon: String = "music.note"

    @State private var image: UIImage?

    init(url: URL?, cornerRadius: CGFloat = 10, seed: String = "", icon: String = "music.note") {
        self.url = url
        self.cornerRadius = cornerRadius
        self.seed = seed
        self.icon = icon
    }

    var body: some View {
        Color(.secondarySystemFill)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
                } else {
                    LinearGradient(colors: Self.palette(seed), startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay {
                            Image(systemName: icon)
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(Color.white.opacity(0.85))
                        }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            // Se guarda en el iPhone: la siguiente vez aparece al instante y sin gastar datos.
            .task(id: url) {
                guard let url else {
                    image = nil
                    return
                }
                if let hit = RemoteImageCache.shared.cached(url) {
                    image = hit
                    return
                }
                image = nil
                let loaded = await RemoteImageCache.shared.image(for: url)
                if !Task.isCancelled {
                    withAnimation(.easeOut(duration: 0.25)) { image = loaded }
                }
            }
    }

    static func palette(_ seed: String) -> [Color] {
        let palettes: [[Color]] = [
            [Color(red: 0.98, green: 0.36, blue: 0.45), Color(red: 0.62, green: 0.10, blue: 0.45)],
            [Color(red: 0.36, green: 0.42, blue: 0.98), Color(red: 0.20, green: 0.12, blue: 0.55)],
            [Color(red: 0.99, green: 0.58, blue: 0.24), Color(red: 0.90, green: 0.20, blue: 0.38)],
            [Color(red: 0.20, green: 0.78, blue: 0.70), Color(red: 0.08, green: 0.36, blue: 0.55)],
            [Color(red: 0.70, green: 0.40, blue: 0.98), Color(red: 0.32, green: 0.12, blue: 0.62)],
        ]
        let index = abs(seed.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }) % palettes.count
        return palettes[index]
    }
}

// MARK: - Botón de adelanto (30 s)

struct PreviewButton: View {
    let track: DiscoverTrack
    var size: CGFloat = 34

    @ObservedObject private var preview = PreviewPlayer.shared

    var body: some View {
        Button {
            preview.toggle(track)
        } label: {
            ZStack {
                Circle().fill(.ultraThinMaterial)
                if preview.isLoading(track) {
                    ProgressView().controlSize(.small)
                } else if preview.isPlaying(track) {
                    Circle()
                        .trim(from: 0, to: preview.progress)
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(2)
                    Image(systemName: "stop.fill")
                        .font(.system(size: size * 0.32, weight: .bold))
                } else {
                    Image(systemName: "play.fill")
                        .font(.system(size: size * 0.36, weight: .bold))
                        .offset(x: size * 0.03)
                }
            }
            .frame(width: size, height: size)
            .foregroundStyle(Color.primary)
            .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preview.isPlaying(track) ? "Detener adelanto" : "Escuchar adelanto")
    }
}

// MARK: - Tarjeta y fila

struct DiscoverTrackCard: View {
    let track: DiscoverTrack
    var width: CGFloat = 150
    let onOpen: (DiscoverTrack) -> Void

    @ObservedObject private var discover = DiscoverService.shared
    @ObservedObject private var preview = PreviewPlayer.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RemoteArtwork(url: track.artworkURL, cornerRadius: 12, seed: track.artist)
                .frame(width: width, height: width)
                .overlay(alignment: .bottomTrailing) {
                    PreviewButton(track: track, size: width > 140 ? 36 : 30)
                        .padding(7)
                }
                .overlay(alignment: .topLeading) {
                    if discover.isOwned(track) {
                        OwnedBadge().padding(7)
                    }
                }
                .scaleEffect(preview.isPlaying(track) ? 1.03 : 1)
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: preview.isPlaying(track))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
            Text(track.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            Text(track.artist)
                .font(.caption)
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .onTapGesture { onOpen(track) }
        .contextMenu { DiscoverQuickActions(track: track, onOpen: onOpen) }
    }
}

struct DiscoverTrackRow: View {
    let track: DiscoverTrack
    var rank: Int? = nil
    let onOpen: (DiscoverTrack) -> Void

    @ObservedObject private var discover = DiscoverService.shared
    @Environment(\.compactUI) private var compact

    var body: some View {
        HStack(spacing: 12) {
            if let rank {
                Text("\(rank)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(rank <= 3 ? Theme.accent : Color.secondary)
                    .frame(width: 26)
            }
            RemoteArtwork(url: track.artworkURL, cornerRadius: 7, seed: track.artist)
                .frame(width: compact ? 42 : 52, height: compact ? 42 : 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(compact ? .subheadline : .body).lineLimit(1)
                HStack(spacing: 4) {
                    if discover.isOwned(track) {
                        Image(systemName: "checkmark.circle.fill").font(.caption2).foregroundStyle(Color.green)
                    }
                    Text(track.artist).font(compact ? .caption : .subheadline).foregroundStyle(Color.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            PreviewButton(track: track, size: 32)
        }
        .padding(.vertical, compact ? 2 : 4)
        .contentShape(Rectangle())
        .onTapGesture { onOpen(track) }
        .contextMenu { DiscoverQuickActions(track: track, onOpen: onOpen) }
    }
}

struct OwnedBadge: View {
    var body: some View {
        Label("En tu biblioteca", systemImage: "checkmark.circle.fill")
            .labelStyle(.iconOnly)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Color.white, Color.green)
            .padding(4)
            .background(.ultraThinMaterial, in: Circle())
    }
}

/// Menú al mantener presionada una canción.
struct DiscoverQuickActions: View {
    let track: DiscoverTrack
    let onOpen: (DiscoverTrack) -> Void

    var body: some View {
        Button {
            switch LibraryAdder.shared.resolveChat() {
            case .ready(let chat): LibraryAdder.shared.addTrack(track, to: chat)
            case .needsChoice: onOpen(track) // en la ficha se elige el chat predeterminado
            case .unavailable: break
            }
        } label: {
            Label("Agregar a biblioteca", systemImage: "text.badge.plus")
        }
        Button {
            onOpen(track)
        } label: {
            Label("Ver detalles", systemImage: "info.circle")
        }
        Button {
            DiscoverAlbumView.open(track)
        } label: {
            Label("Abrir álbum", systemImage: "square.stack")
        }
        Button {
            PreviewPlayer.shared.toggle(track)
        } label: {
            Label("Escuchar adelanto", systemImage: "play.circle")
        }
        Button {
            Task {
                let url = await DiscoverService.shared.link(for: track, kind: .youtube)
                await UIApplication.shared.open(url)
            }
        } label: {
            Label("Abrir en YouTube", systemImage: "play.rectangle")
        }
        Button {
            Task {
                let kind = DiscoverService.LinkKind(rawValue: UserDefaults.standard.string(forKey: DiscoverService.linkPref) ?? "") ?? .deezer
                let url = await DiscoverService.shared.link(for: track, kind: kind)
                UIPasteboard.general.string = "\(track.title) — \(track.artist)\n\(url.absoluteString)"
                AppState.shared.showToast("Enlace copiado")
            }
        } label: {
            Label("Copiar enlace", systemImage: "link")
        }
    }
}

// MARK: - Artista

struct ArtistBubble: View {
    let artist: DiscoverArtist
    var size: CGFloat = 84

    var body: some View {
        VStack(spacing: 6) {
            RemoteArtwork(url: artist.pictureURL, cornerRadius: size / 2, seed: artist.name)
                .frame(width: size, height: size)
            Text(artist.name)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .frame(width: size + 10)
        }
    }
}

struct DiscoverArtistView: View {
    let artist: DiscoverArtist

    @ObservedObject private var discover = DiscoverService.shared
    @State private var tracks: [DiscoverTrack] = []
    @State private var related: [DiscoverArtist] = []
    @State private var loading = true
    @State private var error: String?
    @State private var selected: DiscoverTrack?

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 10) {
                    RemoteArtwork(url: artist.pictureURL, cornerRadius: 90, seed: artist.name)
                        .frame(width: 180, height: 180)
                        .shadow(color: .black.opacity(0.2), radius: 14, y: 8)
                    Text(artist.name).font(.title.bold()).multilineTextAlignment(.center)
                    if let fans = artist.fans, fans > 0 {
                        Text("\(fans.formatted()) seguidores en Deezer")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                    }
                }
                .padding(.top, 10)

                if loading {
                    ProgressView().padding(.top, 30)
                } else if let error {
                    EmptyStateView(icon: "wifi.exclamationmark", title: "No se pudo cargar", message: error)
                } else {
                    if !tracks.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionTitle(title: "Canciones populares")
                            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                                DiscoverTrackRow(track: track, rank: index + 1) { selected = $0 }
                                Divider().padding(.leading, 38)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    if !related.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionTitle(title: "Artistas similares").padding(.horizontal, 20)
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 14) {
                                    ForEach(related) { other in
                                        NavigationLink(value: other) { ArtistBubble(artist: other) }
                                            .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 20)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 30)
        }
        .navigationTitle(artist.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: artist.id) { await load() }
        .sheet(item: $selected) { track in
            DiscoverTrackSheet(track: track).withAppEnvironment()
        }
    }

    private func load() async {
        loading = true
        error = nil
        do {
            tracks = try await discover.artistTop(artist.id)
            related = (try? await discover.relatedArtists(artist.id)) ?? []
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

// MARK: - Lista completa ("Ver todo")

struct DiscoverTrackListView: View {
    let section: DiscoverSection
    @State private var selected: DiscoverTrack?

    var body: some View {
        List {
            Section {
                ForEach(Array(section.tracks.enumerated()), id: \.element.id) { index, track in
                    DiscoverTrackRow(track: track, rank: section.kind == .trendingCountry || section.kind == .global ? index + 1 : nil) { selected = $0 }
                }
            } footer: {
                Text(section.subtitle)
            }
        }
        .listStyle(.plain)
        .navigationTitle(section.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selected) { track in
            DiscoverTrackSheet(track: track).withAppEnvironment()
        }
    }
}

// MARK: - Ficha de la canción

struct DiscoverTrackSheet: View {
    let track: DiscoverTrack

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var telegram: TelegramService
    @ObservedObject private var preview = PreviewPlayer.shared
    @Environment(\.dismiss) private var dismiss
    @State private var askChat = false
    @State private var opening = false

    private var librarySong: Song? {
        let title = Song.normalizeTitle(track.title)
        let artist = Song.normalizeArtist(track.artist)
        return store.library.first {
            Song.normalizeTitle($0.title) == title && Song.normalizeArtist($0.artistList.first ?? $0.artist) == artist
        } ?? store.library.first {
            Song.normalizeTitle($0.title) == title
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    RemoteArtwork(url: track.largeArtworkURL ?? track.artworkURL, cornerRadius: 18, seed: track.artist)
                        .frame(width: 250, height: 250)
                        .shadow(color: .black.opacity(0.25), radius: 18, y: 10)
                        .scaleEffect(preview.isPlaying(track) ? 1.04 : 1)
                        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: preview.isPlaying(track))
                        .padding(.top, 8)

                    VStack(spacing: 4) {
                        Text(track.title).font(.title2.bold()).multilineTextAlignment(.center)
                        Text(track.artist).font(.title3).foregroundStyle(Theme.accent)
                        if let album = track.album, !album.isEmpty {
                            Text(album).font(.subheadline).foregroundStyle(Color.secondary)
                        }
                    }

                    Button {
                        preview.toggle(track)
                    } label: {
                        HStack(spacing: 10) {
                            if preview.isLoading(track) {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: preview.isPlaying(track) ? "stop.fill" : "play.fill")
                            }
                            Text(preview.isPlaying(track) ? "Detener adelanto" : "Escuchar adelanto (30 s)")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.horizontal, 30)

                    if preview.isPlaying(track) {
                        ProgressView(value: preview.progress)
                            .tint(Theme.accent)
                            .padding(.horizontal, 40)
                    }

                    if let song = librarySong {
                        Button {
                            preview.stop()
                            player.play(songs: [song])
                            dismiss()
                        } label: {
                            Label("Ya la tienes: reproducir completa", systemImage: "checkmark.circle.fill")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(Color.green.opacity(0.15), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.green)
                        .padding(.horizontal, 20)
                    }

                    if librarySong == nil {
                        Button {
                            addToLibrary()
                        } label: {
                            VStack(spacing: 2) {
                                Label("Agregar a biblioteca", systemImage: "text.badge.plus")
                                    .font(.headline)
                                Text(LibraryAdder.destinationText)
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 20)
                    }

                    VStack(spacing: 10) {
                        actionButton("Abrir en YouTube", icon: "play.rectangle.fill", tint: .red) { open(.youtube) }
                        actionButton("Abrir en YouTube Music", icon: "music.note", tint: Theme.accent) { open(.youtubeMusic) }
                        actionButton(track.source == .apple ? "Abrir en Apple Music" : "Abrir en Deezer", icon: track.source == .apple ? "applelogo" : "waveform", tint: .purple) {
                            open(track.source == .apple ? .appleMusic : .deezer)
                        }
                        actionButton("Copiar enlace", icon: "link", tint: .gray) {
                            Task {
                                let kind = DiscoverService.LinkKind(rawValue: UserDefaults.standard.string(forKey: DiscoverService.linkPref) ?? "") ?? .deezer
                                let url = await DiscoverService.shared.link(for: track, kind: kind)
                                UIPasteboard.general.string = "\(track.title) — \(track.artist)\n\(url.absoluteString)"
                                AppState.shared.showToast("Enlace copiado")
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .disabled(opening)

                    if let artistId = track.artistId {
                        NavigationLink(value: DiscoverArtist(id: artistId, name: track.artist)) {
                            Label("Más de \(track.artist)", systemImage: "music.mic")
                                .frame(maxWidth: .infinity)
                        }
                        .padding(.horizontal, 20)
                    }

                    Text("El adelanto dura 30 segundos y necesita internet. «Agregar a biblioteca» manda el enlace a tu chat de música; cuando el audio llegue a ese chat, aparece en Onda completo y para escuchar sin conexión.")
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                .padding(.bottom, 30)
            }
            .navigationTitle("Descubrir")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: DiscoverArtist.self) { artist in
                DiscoverArtistView(artist: artist)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }.fontWeight(.semibold)
                }
            }
            .defaultChatDialog(isPresented: $askChat) { chat in
                LibraryAdder.shared.addTrack(track, to: chat)
                dismiss()
            }
        }
    }

    private func addToLibrary() {
        switch LibraryAdder.shared.resolveChat() {
        case .ready(let chat):
            LibraryAdder.shared.addTrack(track, to: chat)
            dismiss()
        case .needsChoice:
            askChat = true
        case .unavailable:
            break
        }
    }

    private func open(_ kind: DiscoverService.LinkKind) {
        opening = true
        Task {
            let url = await DiscoverService.shared.link(for: track, kind: kind)
            preview.stop()
            await UIApplication.shared.open(url)
            opening = false
        }
    }

    private func actionButton(_ title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 30, height: 30)
                    .background(tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.secondary)
            }
            .padding(12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
