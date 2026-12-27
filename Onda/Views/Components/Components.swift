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
        // Si la portada falta o es muy chica, se busca una buena (640 px, ligera) y se cambia sola.
        if let better = await CoverService.shared.improve(song), loadedId == song.id {
            withAnimation(.easeOut(duration: 0.25)) {
                image = better
                isMini = false
            }
        }
    }
}

// MARK: - Fila de canción

struct SelectionCircle: View {
    let selected: Bool

    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(selected ? Theme.accent : Color.secondary.opacity(0.55))
            .contentTransition(.symbolEffect(.replace))
    }
}

struct SongRow: View {
    let song: Song
    var showArtwork = true
    /// nil = modo normal; true/false = modo selección.
    var selected: Bool? = nil

    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.compactUI) private var compact

    private var isCurrent: Bool { player.current?.id == song.id }

    var body: some View {
        HStack(spacing: compact ? 10 : 12) {
            if let selected {
                SelectionCircle(selected: selected)
            }
            if showArtwork {
                let side: CGFloat = compact ? 40 : 48
                ArtworkView(song: song, size: side, cornerRadius: compact ? 5 : 6)
                    .overlay {
                        if isCurrent {
                            ZStack {
                                Color.black.opacity(0.45)
                                Image(systemName: "waveform")
                                    .font(.system(size: compact ? 14 : 18, weight: .bold))
                                    .foregroundStyle(Color.white)
                                    .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                    }
            }
            VStack(alignment: .leading, spacing: compact ? 1 : 3) {
                Text(song.title)
                    .font(compact ? .subheadline : .body)
                    .foregroundStyle(isCurrent ? Theme.accent : Color.primary)
                    .lineLimit(1)
                Text(song.artist)
                    .font(compact ? .caption : .subheadline)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }
            // La línea separadora empieza donde empieza el título.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 6)
            if let progress = store.downloadProgress[song.id] {
                DownloadRing(progress: progress)
            } else if song.isDownloaded {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.body)
                    .foregroundStyle(Color.secondary.opacity(0.7))
                    .accessibilityLabel("Descargada")
            }
            if selected == nil {
                Menu {
                    SongMenuItems(song: song)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.secondary)
                        .frame(width: compact ? 28 : 34, height: compact ? 28 : 34)
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(.vertical, compact ? 0 : 2)
        .contentShape(Rectangle())
        .overlay(alignment: .leading) {
            if selected == nil, store.isFavorite(song.id) {
                Image(systemName: "star.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.yellow)
                    .offset(x: -15)
                    .accessibilityLabel("Favorita")
            }
        }
    }
}

/// «Enviar a Telegram» para una canción o un grupo (álbum, artista, playlist).
struct SendToTelegramButtons: View {
    let songs: [Song]

    var body: some View {
        let missing = songs.filter { $0.chatId == 0 && !$0.isDownloaded }
        Button {
            LibraryAdder.shared.sendFromAnywhere(songs)
        } label: {
            Label(songs.count > 1 ? "Enviar a Telegram (\(songs.count))" : "Enviar a Telegram", systemImage: "paperplane")
        }
        .disabled(songs.isEmpty)
        if songs.count > 1, !missing.isEmpty, missing.count < songs.count {
            Button {
                LibraryAdder.shared.sendFromAnywhere(missing)
            } label: {
                Label("Enviar solo las que faltan (\(missing.count))", systemImage: "paperplane.circle")
            }
        }
    }
}

extension View {
    /// Al dejar presionada la portada: menú para enviar a Telegram.
    func sendMenu(_ songs: @escaping @autoclosure () -> [Song]) -> some View {
        contextMenu { SendToTelegramButtons(songs: songs()) }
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
        let favorite = store.isFavorite(song.id)
        Button {
            store.toggleFavorite(song)
        } label: {
            Label(favorite ? "Quitar de Favoritas" : "Me gusta", systemImage: favorite ? "heart.slash" : "heart")
        }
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
                app.songsForPlaylist = [song]
            }
        } label: {
            Label("Agregar a una playlist…", systemImage: "text.badge.plus")
        }
        SendToTelegramButtons(songs: [song])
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
    @Environment(\.compactUI) private var compact

    var body: some View {
        if let song = player.current {
            HStack(spacing: 12) {
                ArtworkView(song: song, size: compact ? 36 : 42, cornerRadius: 8)
                    .sendMenu([song])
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
                                .font(compact ? .title3 : .title2)
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                }
                .frame(width: 38, height: 38)
                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(compact ? .body : .title3)
                        .frame(width: 38, height: 38)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.primary)
            .padding(.leading, 8)
            .padding(.trailing, 12)
            .padding(.vertical, compact ? 5 : 8)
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
    var tint: Color = Theme.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(tint)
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
        .buttonStyle(PillButtonStyle(tint: Color.primary))
    }
}

// MARK: - Biblioteca

struct LibraryRowLabel: View {
    let icon: String
    let title: String
    var count: Int? = nil

    @Environment(\.compactUI) private var compact

    var body: some View {
        HStack(spacing: compact ? 14 : 18) {
            Image(systemName: icon)
                .font(compact ? .title3 : .title2)
                .foregroundStyle(Theme.accent)
                .frame(width: compact ? 26 : 34)
            Text(title)
                .font(compact ? .body : .title3)
            Spacer()
            if let count, count > 0 {
                Text("\(count)")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
            }
        }
        .padding(.vertical, compact ? 3 : 9)
    }
}

/// Portada de playlist: la que subiste, o tu foto de perfil, o un mosaico.
struct PlaylistCover: View {
    let playlist: Playlist
    var size: CGFloat? = nil
    var cornerRadius: CGFloat = 8
    var showsName = false

    @EnvironmentObject private var store: LibraryStore
    @ObservedObject private var profile = ProfileStore.shared
    @State private var custom: UIImage? = nil

    var body: some View {
        Rectangle()
            .fill(Color.clear)
            .aspectRatio(1, contentMode: .fit)
            .frame(width: size, height: size)
            .overlay { content }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .task(id: coverKey) { await loadCustom() }
    }

    private var coverKey: String {
        "\(playlist.coverKey ?? "-")|\(playlist.updatedAt.timeIntervalSince1970)"
    }

    private func loadCustom() async {
        guard let key = playlist.coverKey else {
            custom = nil
            return
        }
        custom = await ArtworkCache.shared.load(key)
    }

    @ViewBuilder
    private var content: some View {
        if let custom {
            Image(uiImage: custom).resizable().scaledToFill()
        } else if playlist.isFavorites {
            SpecialCoverArt(icon: "heart.fill", title: "Favoritas", colors: [Color(red: 1.0, green: 0.35, blue: 0.48), Color(red: 0.62, green: 0.16, blue: 0.62)])
        } else if playlist.isMostPlayed {
            SpecialCoverArt(icon: "flame.fill", title: "Top", colors: [Color(red: 1.0, green: 0.58, blue: 0.24), Color(red: 0.90, green: 0.20, blue: 0.38)])
        } else if let photo = profile.image {
            ZStack(alignment: .bottomLeading) {
                Image(uiImage: photo).resizable().scaledToFill()
                if showsName {
                    LinearGradient(colors: [Color.clear, Color.black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                    Text(playlist.name)
                        .font(.headline)
                        .foregroundStyle(Color.white)
                        .lineLimit(2)
                        .padding(12)
                }
            }
        } else {
            mosaic
        }
    }

    @ViewBuilder
    private var mosaic: some View {
        let songs = Array(store.songs(in: playlist).prefix(4))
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
            SpecialCoverArt(icon: "music.note.list", title: nil, colors: [Color(red: 1.0, green: 0.36, blue: 0.42), Color(red: 0.86, green: 0.10, blue: 0.40)])
        }
    }
}

/// Portada diseñada (Favoritas, Más escuchadas, playlist vacía).
struct SpecialCoverArt: View {
    let icon: String
    let title: String?
    let colors: [Color]

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle()
                    .fill(Color.white.opacity(0.12))
                    .frame(width: side * 0.9)
                    .offset(x: side * 0.32, y: -side * 0.3)
                VStack(spacing: side * 0.04) {
                    Image(systemName: icon)
                        .font(.system(size: side * 0.32, weight: .bold))
                    if let title, side > 70 {
                        Text(title)
                            .font(.system(size: side * 0.11, weight: .heavy, design: .rounded))
                            .textCase(.uppercase)
                    }
                }
                .foregroundStyle(Color.white)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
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

/// Tu foto de perfil (nítida): la de Telegram o la que subiste.
struct ProfileAvatar: View {
    var size: CGFloat = 34

    @ObservedObject private var profile = ProfileStore.shared
    @EnvironmentObject private var telegram: TelegramService

    var body: some View {
        Group {
            if let image = profile.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                AvatarView(mini: nil, name: telegram.userName.isEmpty ? "Onda" : telegram.userName, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
    }
}

/// Foto real de un chat de Telegram.
struct ChatAvatar: View {
    let chatId: Int64
    let title: String
    var photoFileId: Int? = nil
    var miniThumb: String? = nil
    var isSavedMessages = false
    var size: CGFloat = 44

    @State private var image: UIImage? = nil

    var body: some View {
        Group {
            if isSavedMessages {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.33, green: 0.65, blue: 0.98), Color(red: 0.16, green: 0.42, blue: 0.86)], startPoint: .top, endPoint: .bottom)
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(Color.white)
                }
            } else if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                AvatarView(mini: miniThumb, name: title, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task(id: chatId) {
            guard !isSavedMessages else { return }
            image = await TelegramService.shared.chatPhoto(chatId: chatId, fileId: photoFileId)
        }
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
