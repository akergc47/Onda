import SwiftUI
import UIKit

/// Pantallas dentro de la pestaña Configuración.
enum SettingsRoute: Hashable {
    case telegram
    case equalizer
    case lyrics
    case storage
    case downloads
    case duplicates
    case removed
    case youtube
    case appearance
    case sync
    case covers
}

/// Grupo de canciones para agregar a una playlist (desde menús o selección múltiple).
struct SongBatch: Identifiable {
    let id = UUID()
    let songs: [Song]
}

/// Estado de navegación global (pestaña activa, reproductor abierto, avisos).
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    enum Tab: Hashable {
        case home, discover, library, search, settings
    }

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let isError: Bool
    }

    @Published var tab: Tab
    @Published var showPlayer = false
    @Published var showCleanup = false
    @Published var playlistBatch: SongBatch?
    @Published var toast: Toast?
    @Published var settingsPath: [SettingsRoute] = []

    private var toastTask: Task<Void, Never>?

    private init() {
        tab = LibraryStore.shared.songs.isEmpty ? .home : .library
    }

    /// Abre la hoja "Agregar a playlist" con estas canciones.
    var songsForPlaylist: [Song]? {
        get { playlistBatch?.songs }
        set { playlistBatch = newValue.map { SongBatch(songs: $0) } }
    }

    /// Abre "Liberar espacio" (cierra antes el reproductor para que la hoja pueda salir).
    func openCleanup() {
        let wait = showPlayer || playlistBatch != nil
        showPlayer = false
        playlistBatch = nil
        Task {
            if wait { try? await Task.sleep(nanoseconds: 600_000_000) }
            showCleanup = true
        }
    }

    /// Lleva a Configuración › una pantalla concreta.
    func openSettings(_ route: SettingsRoute? = nil) {
        tab = .settings
        if let route { settingsPath = [route] }
    }

    func showToast(_ text: String, isError: Bool = false) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            toast = Toast(text: text, isError: isError)
        }
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { self.toast = nil }
        }
    }
}

/// Caché de portadas en memoria y en disco.
final class ArtworkCache: @unchecked Sendable {
    static let shared = ArtworkCache()

    private let memory = NSCache<NSString, UIImage>()
    private let minis = NSCache<NSString, UIImage>()

    private init() {
        memory.countLimit = 250
        minis.countLimit = 500
    }

    private func fileURL(_ id: String) -> URL {
        Paths.coversDir.appendingPathComponent("\(id).jpg")
    }

    func cached(_ id: String) -> UIImage? {
        memory.object(forKey: id as NSString)
    }

    func load(_ id: String) async -> UIImage? {
        if let image = cached(id) { return image }
        let url = fileURL(id)
        let image: UIImage? = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: url), let full = UIImage(data: data) else { return nil }
            return full.preparingThumbnail(of: CGSize(width: 700, height: 700)) ?? full
        }.value
        if let image { memory.setObject(image, forKey: id as NSString) }
        return image
    }

    /// Guarda una portada ligera: lado mayor de 640 px en JPEG (nítida en el reproductor y de ~50 KB).
    func store(_ image: UIImage, for id: String) {
        Paths.ensure(Paths.coversDir)
        let url = fileURL(id)
        let maxSide = max(image.size.width * image.scale, image.size.height * image.scale)
        let light = maxSide > 640 ? image.resized(maxSide: 640) : image
        if let data = light.jpegData(compressionQuality: 0.72) {
            try? data.write(to: url, options: .atomic)
        }
        memory.setObject(light, forKey: id as NSString)
    }

    /// Guarda los bytes tal cual (imágenes que llegan de tus otros dispositivos).
    func storeData(_ data: Data, for id: String) {
        Paths.ensure(Paths.coversDir)
        try? data.write(to: fileURL(id), options: .atomic)
        if let image = UIImage(data: data) { memory.setObject(image, forKey: id as NSString) }
    }

    /// Ruta del archivo de una portada (para la sincronización).
    func diskURL(_ id: String) -> URL { fileURL(id) }

    func hasFile(_ id: String) -> Bool { FileManager.default.fileExists(atPath: fileURL(id).path) }

    /// Olvida la imagen en memoria (sin borrar el archivo).
    func forget(_ id: String) {
        memory.removeObject(forKey: id as NSString)
    }

    func remove(_ id: String) {
        memory.removeObject(forKey: id as NSString)
        try? FileManager.default.removeItem(at: fileURL(id))
    }

    /// Miniatura borrosa (~40 px) que viene incluida en el mensaje de Telegram.
    func mini(for song: Song) -> UIImage? {
        guard let base64 = song.miniThumb else { return nil }
        let key = song.id as NSString
        if let image = minis.object(forKey: key) { return image }
        guard let data = Data(base64Encoded: base64), let image = UIImage(data: data) else { return nil }
        minis.setObject(image, forKey: key)
        return image
    }

    /// Mejor imagen disponible: portada real o, si no hay, la miniatura.
    func bestImage(for song: Song) async -> (image: UIImage?, isMini: Bool) {
        if let image = cached(song.id) { return (image, false) }
        if song.hasCover || hasFile(song.id), let image = await load(song.id) { return (image, false) }
        if let mini = mini(for: song) { return (mini, true) }
        return (nil, false)
    }
}
