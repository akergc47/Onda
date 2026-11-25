import SwiftUI

@main
struct OndaApp: App {
    @StateObject private var store = LibraryStore.shared
    @StateObject private var player = AudioPlayer.shared
    @StateObject private var telegram = TelegramService.shared
    @StateObject private var app = AppState.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(player)
                .environmentObject(telegram)
                .environmentObject(app)
                .tint(Theme.accent)
                .onAppear { telegram.startIfPossible() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { store.saveNow() }
        }
    }
}

extension View {
    /// Vuelve a inyectar los objetos compartidos (útil dentro de hojas modales).
    @MainActor
    func withAppEnvironment() -> some View {
        self
            .environmentObject(LibraryStore.shared)
            .environmentObject(AudioPlayer.shared)
            .environmentObject(TelegramService.shared)
            .environmentObject(AppState.shared)
            .tint(Theme.accent)
    }
}
