import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var player: AudioPlayer

    var body: some View {
        TabView(selection: $app.tab) {
            HomeView()
                .tabItem { Label("Inicio", systemImage: "house.fill") }
                .tag(AppState.Tab.home)

            TelegramView()
                .tabItem { Label("Telegram", systemImage: "paperplane.fill") }
                .tag(AppState.Tab.telegram)

            LibraryView()
                .tabItem { Label("Biblioteca", systemImage: "music.note.square.stack.fill") }
                .tag(AppState.Tab.library)

            SearchView()
                .tabItem { Label("Buscar", systemImage: "magnifyingglass") }
                .tag(AppState.Tab.search)
        }
        .sheet(isPresented: $app.showPlayer) {
            NowPlayingView()
                .withAppEnvironment()
        }
        .sheet(item: $app.songForPlaylist) { song in
            AddToPlaylistSheet(songs: [song])
                .withAppEnvironment()
        }
        .overlay(alignment: .top) {
            ToastView()
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: player.current?.id)
    }
}
