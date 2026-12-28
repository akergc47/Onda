import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var player: AudioPlayer

    var body: some View {
        TabView(selection: $app.tab) {
            HomeView()
                .tabItem { Label("Inicio", systemImage: "house.fill") }
                .tag(AppState.Tab.home)

            DiscoverView()
                .tabItem { Label("Descubrir", systemImage: "sparkles") }
                .tag(AppState.Tab.discover)

            LibraryView()
                .tabItem { Label("Biblioteca", systemImage: "music.note.square.stack.fill") }
                .tag(AppState.Tab.library)

            SearchView()
                .tabItem { Label("Buscar", systemImage: "magnifyingglass") }
                .tag(AppState.Tab.search)

            SettingsView()
                .tabItem { Label("Configuración", systemImage: "gearshape.fill") }
                .tag(AppState.Tab.settings)
        }
        .sheet(isPresented: $app.showPlayer) {
            NowPlayingView()
                .withAppEnvironment()
        }
        .sheet(item: $app.playlistBatch) { batch in
            AddToPlaylistSheet(songs: batch.songs)
                .withAppEnvironment()
        }
        .sheet(isPresented: $app.showCleanup) {
            CleanupView()
                .withAppEnvironment()
        }
        .overlay(alignment: .top) {
            ToastView()
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: player.current?.id)
    }
}

/// Aplica el tema, el tamaño de letra y el modo compacto elegidos en Configuración.
struct AppearanceModifier: ViewModifier {
    @AppStorage(Pref.compact) private var compact = false
    @AppStorage(Pref.textSize) private var textSize = 3
    @AppStorage(Pref.theme) private var theme = 0

    func body(content: Content) -> some View {
        content
            .environment(\.compactUI, compact)
            .environment(\.defaultMinListRowHeight, compact ? 34 : 44)
            .dynamicTypeSize(TextSizeOption.dynamicType(textSize))
            .preferredColorScheme(theme == 1 ? .dark : (theme == 2 ? .light : nil))
    }
}
