import SwiftUI
import UIKit

// MARK: - Portada

struct ArtworkView: View {
    let song: Song?
    var size: CGFloat? = nil
    var cornerRadius: CGFloat = 8

    @State private var image: UIImage? = nil
    @State private var isMini = false
    @State private var loadedId: String? = nil

    var body: some View {
        Rectangle()
            .fill(Color.clear)
            .aspectRatio(1, contentMode: .fit)
            .frame(width: size, height: size)
            .overlay { content }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
            .task(id: taskKey) { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .blur(radius: isMini ? 2.5 : 0)
                .clipped()
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        let colors = Theme.palette(for: song?.artist ?? "onda")
        return ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            GeometryReader { geo in
                Image(systemName: "music.note")
                    .font(.system(size: geo.size.width * 0.36, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }

    private var taskKey: String {
        guard let song else { return "-" }
        return "\(song.id)|\(song.hasCover)"
    }

    private func load() async {
        guard let song else {
            image = nil
            return
        }
        if loadedId != song.id {
            image = nil
            isMini = false
            loadedId = song.id
        }
        let best = await ArtworkCache.shared.bestImage(for: song)
        guard loadedId == song.id else { return }
        image = best.image
        isMini = best.isMini
        if best.image == nil || best.isMini {
            if let fetched = await TelegramService.shared.fetchCover(for: song), loadedId == song.id {
                image = fetched
                isMini = false
            }
        }
    }
}

// MARK: - Fila de canción

struct SongRow: View {
    let song: Song
    var showArtwork = true

    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var store: LibraryStore

    private var isCurrent: Bool { player.current?.id == song.id }

    var body: some View {
        HStack(spacing: 12) {
            if showArtwork {
                ArtworkView(song: song, size: 50, cornerRadius: 6)
                    .overlay {
                        if isCurrent {
                            ZStack {
                                Color.black.opacity(0.45)
                                Image(systemName: "waveform")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(Color.white)
                                    .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                    }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.body)
                    .foregroundStyle(isCurrent ? Theme.accent : Color.primary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if song.isDownloaded {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(Color.secondary)
                    }
                    Text(song.artist)
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if let progress = store.downloadProgress[song.id] {
                DownloadRing(progress: progress)
            }
            Menu {
                SongMenuItems(song: song)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

/// Acciones de una canción (menú de "..." y menú contextual).
struct SongMenuItems: View {
    let song: Song
    var onAddToPlaylist: ((Song) -> Void)? = nil

    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var app: AppState

    var body: some View {
        Button {
            player.playNext(song)
        } label: {
            Label("Reproducir a continuación", systemImage: "text.line.first.and.arrowtriangle.forward")
        }
        Button {
            player.addToQueue(song)
        } label: {
            Label("Agregar a la cola", systemImage: "text.line.last.and.arrowtriangle.forward")
        }
        Button {
            if let onAddToPlaylist {
                onAddToPlaylist(song)
            } else {
                app.songForPlaylist = song
            }
        } label: {
            Label("Agregar a una playlist…", systemImage: "text.badge.plus")
        }
        Divider()
        if song.isDownloaded {
            Button(role: .destructive) {
                store.removeDownload(song.id)
            } label: {
                Label("Eliminar descarga", systemImage: "trash")
            }
        } else if store.isDownloading(song.id) {
            Button {} label: {
                Label("Descargando…", systemImage: "arrow.down.circle.dotted")
            }
            .disabled(true)
        } else {
            Button {
                store.download(song)
            } label: {
                Label("Descargar", systemImage: "arrow.down.circle")
            }
        }
        Divider()
        Button(role: .destructive) {
            store.removeSong(song.id)
        } label: {
            Label("Quitar de la biblioteca", systemImage: "minus.circle")
        }
    }
}

struct DownloadRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: max(0.03, progress))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Theme.accent)
                .frame(width: 6, height: 6)
        }
        .frame(width: 20, height: 20)
        .animation(.linear(duration: 0.2), value: progress)
    }
}

// MARK: - Mini reproductor

struct MiniPlayerBar: View {
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var app: AppState

    var body: some View {
        if let song = player.current {
            HStack(spacing: 12) {
                ArtworkView(song: song, size: 42, cornerRadius: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(song.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(song.artist)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Group {
                    if player.isLoading {
                        ProgressView()
                    } else {
                        Button {
                            player.togglePlay()
                        } label: {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.title2)
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                }
                .frame(width: 38, height: 38)
                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.title3)
                        .frame(width: 38, height: 38)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.primary)
            .padding(.leading, 8)
            .padding(.trailing, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            .shadow(color: Color.black.opacity(0.22), radius: 14, y: 5)
            .contentShape(Capsule())
            .onTapGesture { app.showPlayer = true }
            .gesture(
                DragGesture(minimumDistance: 20).onEnded { value in
                    if value.translation.height < -30 { app.showPlayer = true }
                }
            )
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: - Botones

struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Theme.accent)
            .padding(.vertical, 13)
            .background(Color(.secondarySystemFill), in: Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(Theme.accentGradient, in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct PlayShuffleButtons: View {
    var onPlay: () -> Void
    var onShuffle: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Button(action: onPlay) {
                Label("Reproducir", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            Button(action: onShuffle) {
                Label("Aleatorio", systemImage: "shuffle").frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(PillButtonStyle())
    }
}

// MARK: - Biblioteca

struct LibraryRowLabel: View {
    let icon: String
    let title: String

    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(Theme.accent)
                .frame(width: 34)
            Text(title)
                .font(.title3)
        }
        .padding(.vertical, 9)
    }
}

struct PlaylistCover: View {
    let playlist: Playlist
    var size: CGFloat? = nil
    var cornerRadius: CGFloat = 8

    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        let songs = Array(store.songs(in: playlist).prefix(4))
        Rectangle()
            .fill(Color.clear)
            .aspectRatio(1, contentMode: .fit)
            .frame(width: size, height: size)
            .overlay {
                if songs.count >= 4 {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            ArtworkView(song: songs[0], cornerRadius: 0)
                            ArtworkView(song: songs[1], cornerRadius: 0)
                        }
                        HStack(spacing: 0) {
                            ArtworkView(song: songs[2], cornerRadius: 0)
                            ArtworkView(song: songs[3], cornerRadius: 0)
                        }
                    }
                } else if let first = songs.first {
                    ArtworkView(song: first, cornerRadius: 0)
                } else {
                    ZStack {
                        Theme.accentGradient
                        GeometryReader { geo in
                            Image(systemName: "music.note.list")
                                .font(.system(size: geo.size.width * 0.34, weight: .semibold))
                                .foregroundStyle(Color.white)
                                .frame(width: geo.size.width, height: geo.size.height)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

struct SectionTitle: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title2.bold())
            if let subtitle {
                Text(subtitle).font(.subheadline).foregroundStyle(Color.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Avatares

struct AvatarView: View {
    let mini: String?
    let name: String
    var size: CGFloat = 34
    var systemIcon: String? = nil

    var body: some View {
        ZStack {
            if let mini, let data = Data(base64Encoded: mini), let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 1)
            } else {
                LinearGradient(colors: Theme.palette(for: name), startPoint: .topLeading, endPoint: .bottomTrailing)
                if let systemIcon {
                    Image(systemName: systemIcon)
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(Color.white)
                } else if let initial = name.trimmed.first {
                    Text(String(initial).uppercased())
                        .font(.system(size: size * 0.44, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white)
                } else {
                    Image(systemName: "person.fill")
                        .font(.system(size: size * 0.44))
                        .foregroundStyle(Color.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

// MARK: - Aviso flotante

struct ToastView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        if let toast = app.toast {
            HStack(spacing: 10) {
                Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(toast.isError ? Color.orange : Theme.accent)
                Text(toast.text)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: Color.black.opacity(0.2), radius: 16, y: 6)
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .transition(.move(edge: .top).combined(with: .opacity))
            .onTapGesture { app.toast = nil }
            .id(toast.id)
        }
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String
    var buttonTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 46, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text(title)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
                .multilineTextAlignment(.center)
            if let buttonTitle, let action {
                Button(buttonTitle, action: action)
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.top, 6)
                    .frame(maxWidth: 280)
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity)
    }
}
