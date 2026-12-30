import SwiftUI

@main
struct OndaApp: App {
    @StateObject private var store = LibraryStore.shared
    @StateObject private var player = AudioPlayer.shared
    @StateObject private var telegram = TelegramService.shared
    @StateObject private var app = AppState.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var wasInBackground = false

    /// Se revisa antes de que el arranque guarde nada.
    private let isNewInstall: Bool

    init() {
        isNewInstall = !UserDefaults.standard.bool(forKey: "discover.deezerDefault")
            && !FileManager.default.fileExists(atPath: Paths.libraryFile.path)
        Self.useDeezerLinks()
        Pref.registerDefaults()
        NetworkMonitor.shared.start()
        HeadphoneVolume.shared.start()
        WidgetPublisher.shared.start()
    }

    /// Una sola vez: el enlace que se manda al chat pasa a ser de Deezer (se puede cambiar en Configuración).
    private static func useDeezerLinks() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "discover.deezerDefault") else { return }
        defaults.set("deezer", forKey: "discover.linkKind")
        defaults.set(true, forKey: "discover.deezerDefault")
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .background(WhatsNewPresenter(ready: true, isNewInstall: isNewInstall, tint: Theme.accent))
                .environmentObject(store)
                .environmentObject(player)
                .environmentObject(telegram)
                .environmentObject(app)
                .modifier(AppearanceModifier())
                .tint(Theme.accent)
                .onAppear { telegram.startIfPossible() }
                .onOpenURL { url in
                    if url == WidgetStore.cleanupURL { app.openCleanup() }
                }
                .task {
                    // Cifras de los widgets de almacenamiento, al abrir y cada 2 min.
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    while !Task.isCancelled {
                        await Cleanup.updateWidgets()
                        try? await Task.sleep(nanoseconds: 120 * 1_000_000_000)
                    }
                }
                .task {
                    // Mientras la app está abierta, revisa cada 30 min si ya toca actualizar "Lo más escuchado".
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 30 * 60 * 1_000_000_000)
                        store.refreshMonthlyTopIfStale()
                    }
                }
                .task {
                    // Cada 10 min trae lo que cambiaste en tus otros dispositivos.
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 10 * 60 * 1_000_000_000)
                        await SyncService.shared.sync(.periodic)
                    }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { store.saveNow() }
            if phase == .background { Task { await Cleanup.updateWidgets() } }
            if phase == .background {
                wasInBackground = true
                // Lo que escuchaste o cambiaste se comparte con tus otros dispositivos.
                SyncService.shared.appPaused()
            }
            if phase == .active && wasInBackground {
                // Volviste a abrir la app: se actualiza "Lo más escuchado del mes".
                wasInBackground = false
                store.refreshMonthlyTop()
                SyncService.shared.appResumed()
            }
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
            .modifier(AppearanceModifier())
            .tint(Theme.accent)
    }
}
