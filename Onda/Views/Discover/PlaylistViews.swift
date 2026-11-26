import SwiftUI

/// Etiqueta de color con el servicio de la playlist.
struct PlaylistSourceBadge: View {
    let source: ImportedPlaylist.Source

    private var color: Color {
        switch source {
        case .deezer: return Color(red: 0.64, green: 0.22, blue: 1.0)
        case .youtube: return .red
        case .spotify: return Color(red: 0.11, green: 0.73, blue: 0.33)
        case .apple: return Color(red: 0.98, green: 0.18, blue: 0.28)
        }
    }

    var body: some View {
        Text(source.label)
            .font(.caption2.weight(.bold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// Resultado de búsqueda de playlists.
struct PlaylistResultRow: View {
    let playlist: ImportedPlaylist

    var body: some View {
        HStack(spacing: 12) {
            RemoteArtwork(url: playlist.artworkURL, cornerRadius: 8, seed: playlist.title, icon: "music.note.list")
                .frame(width: 58, height: 58)
            VStack(alignment: .leading, spacing: 4) {
                Text(playlist.title).font(.body.weight(.semibold)).lineLimit(1).foregroundStyle(Color.primary)
                HStack(spacing: 6) {
                    PlaylistSourceBadge(source: playlist.source)
                    Text([playlist.owner, playlist.count > 0 ? songCountText(playlist.count) : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.secondary)
        }
        .contentShape(Rectangle())
    }
}

/// Avance del envío de «Agregar a biblioteca».
struct LibraryAdderBanner: View {
    @ObservedObject private var adder = LibraryAdder.shared
    @EnvironmentObject private var telegram: TelegramService

    var body: some View {
        if adder.isSending {
            let total = max(adder.totalInRun, adder.remaining)
            VStack(alignment: .leading, spacing: 6) {
                Label(
                    telegram.isReady
                        ? "Agregando a tu biblioteca: \(adder.sentInRun) de \(total)\(adder.currentChat.map { " · «\($0)»" } ?? "")"
                        : "Pendientes: \(adder.remaining). Se enviarán cuando Telegram esté conectado.",
                    systemImage: "text.badge.plus"
                )
                .font(.subheadline.weight(.semibold))
                if let title = adder.currentTitle {
                    Text(title).font(.caption).foregroundStyle(Color.secondary).lineLimit(1).padding(.leading, 28)
                }
                ProgressView(value: Double(adder.sentInRun), total: Double(max(total, 1))).tint(Theme.accent)
            }
            .padding(12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 20)
        }
    }
}

/// Una playlist de internet: sus canciones (con adelanto) y el botón «Agregar a biblioteca».
struct PlaylistImportView: View {
    let playlist: ImportedPlaylist

    @EnvironmentObject private var store: LibraryStore
    @ObservedObject private var discover = DiscoverService.shared
    @Environment(\.openURL) private var openURL
    @State private var info: ImportedPlaylist
    @State private var tracks: [DiscoverTrack] = []
    @State private var loading = true
    @State private var error: String?
    @State private var adding = false
    @State private var askChat = false
    @State private var confirm = false
    @State private var chosenChat: SourceChat?
    @State private var selected: DiscoverTrack?

    init(playlist: ImportedPlaylist) {
        self.playlist = playlist
        _info = State(initialValue: playlist)
    }

    var body: some View {
        let owned = tracks.filter { discover.isOwned($0) }.count
        ScrollView {
            VStack(spacing: 14) {
                RemoteArtwork(url: info.artworkURL, cornerRadius: 16, seed: info.title, icon: "music.note.list")
                    .frame(width: 190, height: 190)
                    .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
                    .padding(.top, 8)
                VStack(spacing: 6) {
                    Text(info.title).font(.title2.bold()).multilineTextAlignment(.center)
                    HStack(spacing: 6) {
                        PlaylistSourceBadge(source: info.source)
                        Text([info.owner, songCountText(tracks.isEmpty ? info.count : tracks.count)].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 20)

                Button {
                    start()
                } label: {
                    HStack(spacing: 10) {
                        if adding { ProgressView().tint(.white) } else { Image(systemName: "text.badge.plus") }
                        Text("Agregar a biblioteca")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(loading || tracks.isEmpty || adding)
                .padding(.horizontal, 30)

                Text(owned > 0
                     ? "\(songCountText(owned)) ya \(owned == 1 ? "está" : "están") en tu biblioteca. Se manda un enlace por cada una de las demás a tu chat predeterminado."
                     : "Se crea la playlist en Onda y se manda un enlace por canción a tu chat predeterminado.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                if let url = URL(string: info.url), !info.url.isEmpty {
                    Button {
                        openURL(url)
                    } label: {
                        Label("Abrir en \(info.source.label)", systemImage: "arrow.up.forward.app")
                    }
                    .font(.subheadline)
                }

                LibraryAdderBanner()

                if loading {
                    ProgressView("Leyendo la playlist…").padding(.top, 30)
                } else if let error {
                    EmptyStateView(
                        icon: "exclamationmark.triangle",
                        title: "No se pudo leer la playlist",
                        message: error,
                        buttonTitle: error.contains("clave") ? "Agregar clave de YouTube" : "Reintentar",
                        action: {
                            if error.contains("clave") { AppState.shared.openSettings(.youtube) } else { Task { await load() } }
                        }
                    )
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                            DiscoverTrackRow(track: track, rank: index + 1) { selected = $0 }
                                .padding(.horizontal, 20)
                            Divider().padding(.leading, 112)
                        }
                    }
                }
            }
            .padding(.bottom, 30)
        }
        .navigationTitle(info.source.label)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(item: $selected) { track in
            DiscoverTrackSheet(track: track).withAppEnvironment()
        }
        .defaultChatDialog(isPresented: $askChat) { chat in
            chosenChat = chat
            confirm = true
        }
        .alert("Agregar «\(info.title)»", isPresented: $confirm, presenting: chosenChat) { chat in
            Button("Cancelar", role: .cancel) {}
            Button("Agregar") { add(to: chat) }
        } message: { chat in
            Text("Se creará la playlist en Onda y se mandará un enlace por cada canción (\(songCountText(tracks.count))) a «\(chat.title)». Las que ya tienes se agregan de inmediato y las demás aparecerán conforme lleguen los audios a ese chat.\(tracks.count > 20 ? "\n\nEl envío tarda unos \(Int((Double(tracks.count) * 2.5 / 60).rounded(.up))) min para respetar los límites de Telegram; puedes seguir usando la app." : "")")
        }
    }

    private func load() async {
        loading = true
        error = nil
        do {
            let result = try await PlaylistImport.load(playlist)
            info = result.0
            tracks = result.1
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func start() {
        switch LibraryAdder.shared.resolveChat() {
        case .ready(let chat):
            chosenChat = chat
            confirm = true
        case .needsChoice:
            askChat = true
        case .unavailable:
            break
        }
    }

    private func add(to chat: SourceChat) {
        adding = true
        Task {
            let result = await LibraryAdder.shared.addPlaylist(
                name: info.title,
                details: "Importada de \(info.source.label)\(info.owner.isEmpty ? "" : " · \(info.owner)"). Se llena sola cuando las canciones llegan a «\(chat.title)».",
                artworkURL: info.artworkURL,
                tracks: tracks,
                to: chat
            )
            adding = false
            let already = result.already > 0 ? "\(songCountText(result.already)) ya estaban en tu biblioteca. " : ""
            AppState.shared.showToast(result.toSend > 0 ? "\(already)Enviando \(songCountText(result.toSend)) a «\(chat.title)»…" : "Playlist creada: ya tenías todas sus canciones")
        }
    }
}
