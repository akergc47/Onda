import AppIntents
import Foundation

/// Lo que la app y el widget comparten. Se compila en los dos.
struct WidgetSong: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var artist: String
    var art: String?        // nombre del JPG en la carpeta compartida
}

struct WidgetState: Codable, Equatable {
    var current: WidgetSong?
    var isPlaying = false
    var upNext: [WidgetSong] = []
}

enum WidgetStore {
    static let kind = "OndaNowPlaying"
    static let maxUpNext = 20
    static let pageSize = 5

    /// SideStore y AltStore cambian el nombre del grupo al firmar y lo anotan en "ALTAppGroups".
    static let groupID: String = {
        let groups = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        return groups.first { $0.hasPrefix("group.com.onda.musica") } ?? "group.com.onda.musica"
    }()

    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appendingPathComponent("Widget", isDirectory: true)
    }

    static func load() -> WidgetState {
        guard let url = folder?.appendingPathComponent("state.json"),
              let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(WidgetState.self, from: data) else { return WidgetState() }
        return state
    }

    static func save(_ state: WidgetState) {
        guard let folder, let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent("state.json"), options: .atomic)
    }

    private static var defaults: UserDefaults? { UserDefaults(suiteName: groupID) }

    static var queueOpen: Bool {
        get { defaults?.bool(forKey: "widget.queueOpen") ?? false }
        set { defaults?.set(newValue, forKey: "widget.queueOpen") }
    }

    static var page: Int {
        get { defaults?.integer(forKey: "widget.page") ?? 0 }
        set { defaults?.set(newValue, forKey: "widget.page") }
    }
}

enum WidgetCommand {
    case previous, toggle, next
    case play(String)
}

/// La app pone aquí su respuesta al arrancar. Los intents de audio se ejecutan en el proceso de la app.
enum WidgetBridge {
    @MainActor static var handler: ((WidgetCommand) async -> Void)?
}

struct PreviousTrackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Canción anterior"
    @MainActor func perform() async throws -> some IntentResult {
        await WidgetBridge.handler?(.previous)
        return .result()
    }
}

struct TogglePlaybackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Reproducir o pausar"
    @MainActor func perform() async throws -> some IntentResult {
        await WidgetBridge.handler?(.toggle)
        return .result()
    }
}

struct NextTrackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Canción siguiente"
    @MainActor func perform() async throws -> some IntentResult {
        await WidgetBridge.handler?(.next)
        return .result()
    }
}

struct PlayQueuedSongIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Reproducir canción de la cola"

    @Parameter(title: "Canción")
    var songId: String

    init() {}
    init(songId: String) { self.songId = songId }

    @MainActor func perform() async throws -> some IntentResult {
        WidgetStore.queueOpen = false
        await WidgetBridge.handler?(.play(songId))
        return .result()
    }
}

struct ShowQueueIntent: AppIntent {
    static var title: LocalizedStringResource = "Mostrar u ocultar la cola"

    @Parameter(title: "Abrir")
    var open: Bool

    init() {}
    init(open: Bool) { self.open = open }

    func perform() async throws -> some IntentResult {
        WidgetStore.page = 0
        WidgetStore.queueOpen = open
        return .result()
    }
}

struct QueuePageIntent: AppIntent {
    static var title: LocalizedStringResource = "Moverse por la cola"

    @Parameter(title: "Página")
    var page: Int

    init() {}
    init(page: Int) { self.page = page }

    func perform() async throws -> some IntentResult {
        WidgetStore.page = max(0, page)
        return .result()
    }
}

// MARK: - Almacenamiento (widgets D1 y D4)

struct StorageInfo: Codable, Equatable {
    var music: Int64 = 0
    var telegram: Int64 = 0
    var covers: Int64 = 0
    var app: Int64 = 0
    var lyrics: Int64 = 0
    var freeable: Int64 = 0

    var total: Int64 { music + telegram + covers + app + lyrics }
}

extension WidgetStore {
    static let storageSmallKind = "OndaStorageSmall"
    static let storagePanelKind = "OndaStoragePanel"
    static let cleanupURL = URL(string: "onda://liberar")!

    static func loadStorage() -> StorageInfo? {
        guard let url = folder?.appendingPathComponent("storage.json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(StorageInfo.self, from: data)
    }

    static func saveStorage(_ info: StorageInfo) {
        guard let folder, let data = try? JSONEncoder().encode(info) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent("storage.json"), options: .atomic)
    }
}
