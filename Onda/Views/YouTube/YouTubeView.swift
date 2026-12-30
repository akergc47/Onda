import SwiftUI
import WebKit

enum YTLayout: String, CaseIterable, Identifiable {
    case grid, list, large
    var id: String { rawValue }
    var label: String {
        switch self {
        case .grid: return "Cuadrícula"
        case .list: return "Lista"
        case .large: return "Cuadrícula grande"
        }
    }
    var icon: String {
        switch self {
        case .grid: return "square.grid.2x2"
        case .list: return "list.bullet"
        case .large: return "rectangle.grid.1x2"
        }
    }
}

/// Pestaña YouTube: búsqueda y recomendaciones según lo que más escuchas.
struct YouTubeView: View {
    /// true cuando se abre como hoja desde Descubrir.
    var showsCloseButton = false

    @ObservedObject private var youtube = YouTubeService.shared
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.ytLayout) private var layoutRaw = YTLayout.grid.rawValue

    @State private var query = ""
    @State private var results: [YTVideo] = []
    @State private var searching = false
    @State private var searchError: String? = nil
    @State private var selected: YTVideo? = nil
    @State private var searchTask: Task<Void, Never>? = nil

    private var layout: YTLayout { YTLayout(rawValue: layoutRaw) ?? .grid }

    var body: some View {
        NavigationStack {
            Group {
                if !youtube.hasKey {
                    setupCard
                } else if !query.trimmed.isEmpty {
                    searchResults
                } else {
                    recommendations
                }
            }
            .navigationTitle("YouTube")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar canciones o artistas")
            .onSubmit(of: .search) { runSearch() }
            .onChange(of: query) { _, newValue in
                if newValue.trimmed.isEmpty {
                    searchTask?.cancel()
                    results = []
                    searchError = nil
                }
            }
            .toolbar {
                if showsCloseButton {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Cerrar") { dismiss() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Vista", selection: $layoutRaw) {
                            ForEach(YTLayout.allCases) { option in
                                Label(option.label, systemImage: option.icon).tag(option.rawValue)
                            }
                        }
                        Divider()
                        Button {
                            Task { await youtube.loadRecommendations(force: true) }
                        } label: {
                            Label("Actualizar recomendaciones", systemImage: "arrow.clockwise")
                        }
                        .disabled(!youtube.hasKey)
                        Button {
                            app.openSettings(.youtube)
                        } label: {
                            Label("Ajustes de YouTube", systemImage: "gearshape")
                        }
                    } label: {
                        Image(systemName: layout.icon)
                    }
                }
            }
            .task {
                if youtube.hasKey && youtube.sections.isEmpty {
                    await youtube.loadRecommendations()
                }
            }
            .refreshable { await youtube.loadRecommendations(force: true) }
            .sheet(item: $selected) { video in
                YouTubePlayerSheet(video: video)
                    .withAppEnvironment()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerBar() }
    }

    // MARK: Sin clave

    private var setupCard: some View {
        ScrollView {
            VStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(LinearGradient(colors: [Color.red, Color(red: 0.75, green: 0.05, blue: 0.10)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 92, height: 92)
                    Image(systemName: "play.fill")
                        .font(.system(size: 40, weight: .bold))
                        .foregroundStyle(Color.white)
                }
                .padding(.top, 30)
                Text("Descubre música en YouTube")
                    .font(.title2.bold())
                Text("Busca canciones y recibe recomendaciones según lo que más escuchas en el mes. Para usar la búsqueda necesitas una clave gratuita de la API de YouTube.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                    .multilineTextAlignment(.center)
                Button("Configurar YouTube") { app.openSettings(.youtube) }
                    .buttonStyle(PrimaryButtonStyle())
                    .frame(maxWidth: 280)
            }
            .padding(.horizontal, 30)
        }
    }

    // MARK: Recomendaciones

    private var recommendations: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if youtube.sections.isEmpty {
                    if youtube.isLoading {
                        ProgressView("Buscando recomendaciones…")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                    } else {
                        EmptyStateView(
                            icon: "sparkles",
                            title: "Aún no hay recomendaciones",
                            message: youtube.lastError ?? "Escucha música en Onda y aquí aparecerán sugerencias basadas en tus artistas del mes.",
                            buttonTitle: "Buscar recomendaciones",
                            action: { Task { await youtube.loadRecommendations(force: true) } }
                        )
                    }
                }
                if !youtube.saved.isEmpty {
                    videoSection(title: "Guardados", subtitle: "Para escuchar después", videos: youtube.saved)
                }
                ForEach(youtube.sections) { section in
                    videoSection(title: section.title, subtitle: section.subtitle, videos: section.videos)
                }
                if let updated = youtube.lastUpdated, !youtube.sections.isEmpty {
                    Text("Actualizado \(updated.formatted(.relative(presentation: .named))) · desliza hacia abajo para actualizar")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 12)
        }
    }

    private func videoSection(title: String, subtitle: String, videos: [YTVideo]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: title, subtitle: subtitle)
                .padding(.horizontal, 20)
            videoCollection(videos)
        }
    }

    // MARK: Resultados

    private var searchResults: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if searching {
                    ProgressView("Buscando…")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                } else if let searchError {
                    EmptyStateView(icon: "exclamationmark.triangle", title: "No se pudo buscar", message: searchError)
                } else if results.isEmpty {
                    EmptyStateView(icon: "magnifyingglass", title: "Busca en YouTube", message: "Escribe y toca «Buscar» en el teclado.")
                } else {
                    videoCollection(results)
                }
            }
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private func videoCollection(_ videos: [YTVideo]) -> some View {
        switch layout {
        case .grid:
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 16) {
                ForEach(videos) { video in
                    VideoCard(video: video, style: .grid).onTapGesture { selected = video }
                }
            }
            .padding(.horizontal, 20)
        case .large:
            LazyVStack(spacing: 18) {
                ForEach(videos) { video in
                    VideoCard(video: video, style: .large).onTapGesture { selected = video }
                }
            }
            .padding(.horizontal, 20)
        case .list:
            LazyVStack(spacing: 10) {
                ForEach(videos) { video in
                    VideoCard(video: video, style: .list).onTapGesture { selected = video }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func runSearch() {
        let text = query.trimmed
        guard !text.isEmpty else { return }
        searchTask?.cancel()
        searching = true
        searchError = nil
        searchTask = Task {
            do {
                let found = try await youtube.search(text)
                if !Task.isCancelled { results = found }
            } catch {
                if !Task.isCancelled { searchError = error.localizedDescription }
            }
            searching = false
        }
    }
}

/// Tarjeta de video (cuadrícula, cuadrícula grande o lista).
struct VideoCard: View {
    enum Style { case grid, large, list }

    let video: YTVideo
    let style: Style

    @ObservedObject private var youtube = YouTubeService.shared

    var body: some View {
        switch style {
        case .list:
            HStack(spacing: 12) {
                thumbnail
                    .frame(width: 120)
                VStack(alignment: .leading, spacing: 3) {
                    Text(video.title).font(.subheadline.weight(.medium)).lineLimit(2)
                    Text(video.channel).font(.caption).foregroundStyle(Color.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if youtube.isSaved(video) {
                    Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(Theme.accent)
                }
            }
            .contentShape(Rectangle())
        case .grid, .large:
            VStack(alignment: .leading, spacing: 6) {
                thumbnail
                    .overlay(alignment: .topTrailing) {
                        if youtube.isSaved(video) {
                            Image(systemName: "bookmark.fill")
                                .font(.caption)
                                .foregroundStyle(Color.white)
                                .padding(6)
                                .background(Theme.accent, in: Circle())
                                .padding(6)
                        }
                    }
                Text(video.title)
                    .font(style == .large ? .headline : .subheadline.weight(.medium))
                    .lineLimit(2)
                Text(video.channel)
                    .font(style == .large ? .subheadline : .caption)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
    }

    private var thumbnail: some View {
        Color(.secondarySystemFill)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                RemoteArtwork(url: video.thumbnailURL, cornerRadius: 0, seed: video.channel, icon: "play.rectangle")
            }
            .clipShape(RoundedRectangle(cornerRadius: style == .list ? 8 : 12, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "play.circle.fill")
                    .font(style == .large ? .title : .title3)
                    .foregroundStyle(Color.white.opacity(0.9))
                    .shadow(radius: 3)
                    .padding(6)
            }
    }
}

/// Reproductor oficial de YouTube con acciones.
struct YouTubePlayerSheet: View {
    let video: YTVideo

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var telegram: TelegramService
    @ObservedObject private var youtube = YouTubeService.shared
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var askChat = false

    private var matches: [Song] {
        let key = Song.normalizeTitle(video.title)
        guard !key.isEmpty else { return [] }
        return store.library.filter { song in
            let title = Song.normalizeTitle(song.title)
            return title.count > 3 && key.contains(title)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    YouTubeEmbedGate(videoId: video.id)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(video.title).font(.title3.bold())
                        Text(video.channel).foregroundStyle(Color.secondary)
                    }

                    VStack(spacing: 10) {
                        actionButton("Agregar a biblioteca", icon: "text.badge.plus") {
                            addToLibrary()
                        }
                        actionButton(youtube.isSaved(video) ? "Quitar de «Guardados»" : "Guardar para después", icon: youtube.isSaved(video) ? "bookmark.slash" : "bookmark") {
                            youtube.toggleSaved(video)
                        }
                        actionButton("Abrir en YouTube", icon: "arrow.up.forward.app") {
                            openURL(video.watchURL)
                        }
                        actionButton("Abrir en YouTube Music", icon: "music.note") {
                            openURL(video.musicURL)
                        }
                        ShareLink(item: video.watchURL) {
                            Label("Compartir", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }

                    if !matches.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Ya está en tu biblioteca").font(.headline)
                            ForEach(matches.prefix(3)) { song in
                                SongRow(song: song)
                                    .contextMenu { SongMenuItems(song: song) }
                                    .onTapGesture {
                                        player.play(songs: [song])
                                        dismiss()
                                    }
                            }
                        }
                    }

                    Text("Los videos de YouTube se reproducen con el reproductor oficial y necesitan internet. «Agregar a biblioteca» manda el enlace a tu chat de música; cuando el audio llegue ahí, aparece en Onda para escucharlo sin conexión.")
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
                .padding(20)
            }
            .navigationTitle("YouTube")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }.fontWeight(.semibold)
                }
            }
            .onAppear { player.pause() }
            .defaultChatDialog(isPresented: $askChat) { chat in
                LibraryAdder.shared.addTrack(PlaylistImport.trackFromVideo(video), to: chat)
            }
        }
    }

    private func actionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.accent)
    }

    private func addToLibrary() {
        switch LibraryAdder.shared.resolveChat() {
        case .ready(let chat): LibraryAdder.shared.addTrack(PlaylistImport.trackFromVideo(video), to: chat)
        case .needsChoice: askChat = true
        case .unavailable: break
        }
    }
}

/// Reproductor incrustado oficial de YouTube.
struct YouTubeEmbedView: UIViewRepresentable {
    let videoId: String

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        load(into: view)
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    private func load(into view: WKWebView) {
        let origin = "https://com.onda.musica"
        let html = """
        <!DOCTYPE html>
        <html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
        <style>html,body{margin:0;padding:0;background:#000;height:100%;}iframe{position:absolute;inset:0;width:100%;height:100%;border:0;}</style>
        </head><body>
        <iframe src="https://www.youtube.com/embed/\(videoId)?playsinline=1&autoplay=1&rel=0&origin=\(origin)"
          referrerpolicy="strict-origin-when-cross-origin"
          allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen></iframe>
        </body></html>
        """
        view.loadHTMLString(html, baseURL: URL(string: origin))
    }
}

/// El video solo se carga si Onda puede usar internet (Wi‑Fi, o datos móviles si los permitiste).
struct YouTubeEmbedGate: View {
    let videoId: String
    @ObservedObject private var network = NetworkMonitor.shared

    var body: some View {
        if network.canStream {
            YouTubeEmbedView(videoId: videoId)
        } else {
            ZStack {
                Color.black
                VStack(spacing: 8) {
                    Image(systemName: "wifi.slash").font(.title2)
                    Text("\(network.shortStatus). Conéctate a Wi‑Fi o permite los datos móviles en Configuración para ver el video.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                .foregroundStyle(Color.white.opacity(0.8))
            }
        }
    }
}
