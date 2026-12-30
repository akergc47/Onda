import Foundation
import SwiftUI
import UIKit
import CoreImage

// MARK: - Tema visual

enum Theme {
    /// Rosa-rojo característico (similar al de la captura).
    static let accent = Color(red: 250 / 255, green: 45 / 255, blue: 72 / 255)
    static let accentUI = UIColor(red: 250 / 255, green: 45 / 255, blue: 72 / 255, alpha: 1)

    static let accentGradient = LinearGradient(
        colors: [Color(red: 1.0, green: 0.36, blue: 0.42), Color(red: 0.86, green: 0.10, blue: 0.40)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// Pares de colores para portadas de relleno (cuando la canción no trae imagen).
    static let placeholderPalettes: [[Color]] = [
        [Color(red: 0.98, green: 0.36, blue: 0.45), Color(red: 0.62, green: 0.12, blue: 0.42)],
        [Color(red: 0.36, green: 0.55, blue: 0.98), Color(red: 0.20, green: 0.16, blue: 0.62)],
        [Color(red: 0.99, green: 0.64, blue: 0.27), Color(red: 0.86, green: 0.25, blue: 0.24)],
        [Color(red: 0.27, green: 0.82, blue: 0.66), Color(red: 0.07, green: 0.40, blue: 0.52)],
        [Color(red: 0.72, green: 0.45, blue: 0.98), Color(red: 0.34, green: 0.14, blue: 0.62)],
        [Color(red: 0.98, green: 0.45, blue: 0.75), Color(red: 0.55, green: 0.20, blue: 0.75)],
        [Color(red: 0.45, green: 0.80, blue: 0.98), Color(red: 0.12, green: 0.42, blue: 0.70)],
    ]

    static func palette(for key: String) -> [Color] {
        var hash = 0
        for scalar in key.unicodeScalars { hash = (hash &* 31 &+ Int(scalar.value)) & 0x7fffffff }
        return placeholderPalettes[hash % placeholderPalettes.count]
    }
}

// MARK: - Rutas de archivos

enum Paths {
    private static var fm: FileManager { FileManager.default }

    static var documents: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    static var support: URL {
        ensure(fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
    }

    static var caches: URL { fm.urls(for: .cachesDirectory, in: .userDomainMask)[0] }

    /// Carpeta visible en la app Archivos con la música descargada.
    static let offlineDir: URL = {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Música sin conexión", isDirectory: true)
        Paths.ensure(url)
        Paths.excludeFromBackup(url)
        return url
    }()

    static let coversDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Paths.ensure(base.appendingPathComponent("Covers", isDirectory: true))
    }()

    static var libraryFile: URL { support.appendingPathComponent("library.json") }

    static let lyricsDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Paths.ensure(base.appendingPathComponent("Lyrics", isDirectory: true))
    }()

    static var profileTelegramFile: URL { support.appendingPathComponent("profile-telegram.jpg") }
    static var profileCustomFile: URL { support.appendingPathComponent("profile-custom.jpg") }
    static var youtubeCacheFile: URL { caches.appendingPathComponent("youtube-recommendations.json") }

    static var tdlibDatabase: URL { ensure(support.appendingPathComponent("tdlib-db", isDirectory: true)) }

    static var tdlibFiles: URL { ensure(caches.appendingPathComponent("tdlib-files", isDirectory: true)) }

    @discardableResult
    static func ensure(_ url: URL) -> URL {
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    static func excludeFromBackup(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var copy = url
        try? copy.setResourceValues(values)
    }

    static func sanitizeFileName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:\n\r\t")
        let cleaned = name.components(separatedBy: invalid).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let limited = String(cleaned.prefix(120))
        return limited.isEmpty ? "cancion" : limited
    }

    static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += Int64(size)
        }
        return total
    }
}

// MARK: - Formatos

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded(.down))
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
    return String(format: "%d:%02d", m, s)
}

func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

func formatTotalDuration(_ seconds: Double) -> String {
    let minutes = Int((seconds / 60).rounded())
    if minutes >= 60 {
        let h = minutes / 60
        let m = minutes % 60
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
    return "\(minutes) min"
}

func songCountText(_ n: Int) -> String {
    n == 1 ? "1 canción" : "\(n) canciones"
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { trimmed.isEmpty ? nil : self }
}

// MARK: - Colores de la portada (fondo del reproductor)

enum ColorExtractor {
    private static let context = CIContext()

    static func gradientColors(from image: UIImage) -> [UIColor] {
        guard let ci = CIImage(image: image) else { return fallback }
        let extent = ci.extent
        let topRect = CGRect(x: extent.minX, y: extent.midY, width: extent.width, height: extent.height / 2)
        let bottomRect = CGRect(x: extent.minX, y: extent.minY, width: extent.width, height: extent.height / 2)
        guard let top = average(ci, in: topRect), let bottom = average(ci, in: bottomRect) else { return fallback }
        return [adjust(top, maxBrightness: 0.62, factor: 0.95), adjust(bottom, maxBrightness: 0.40, factor: 0.55)]
    }

    private static var fallback: [UIColor] {
        [UIColor(white: 0.28, alpha: 1), UIColor(white: 0.07, alpha: 1)]
    }

    private static func average(_ image: CIImage, in rect: CGRect) -> UIColor? {
        let vector = CIVector(x: rect.origin.x, y: rect.origin.y, z: rect.size.width, w: rect.size.height)
        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: image, kCIInputExtentKey: vector]),
              let output = filter.outputImage else { return nil }
        var bitmap = [UInt8](repeating: 0, count: 4)
        context.render(output, toBitmap: &bitmap, rowBytes: 4,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return UIColor(red: CGFloat(bitmap[0]) / 255, green: CGFloat(bitmap[1]) / 255, blue: CGFloat(bitmap[2]) / 255, alpha: 1)
    }

    private static func adjust(_ color: UIColor, maxBrightness: CGFloat, factor: CGFloat) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return color }
        let newB = min(b * factor, maxBrightness)
        let newS = min(s * 1.15, 0.9)
        return UIColor(hue: h, saturation: newS, brightness: max(newB, 0.08), alpha: 1)
    }
}

// MARK: - Ayudas para el JSON de TDLib

typealias TDObject = [String: Any]

func tdInt64(_ value: Any?) -> Int64 {
    if let n = value as? NSNumber { return n.int64Value }
    if let s = value as? String, let i = Int64(s) { return i }
    return 0
}

extension Dictionary where Key == String, Value == Any {
    var tdType: String { (self["@type"] as? String) ?? "" }
    func obj(_ key: String) -> TDObject? { self[key] as? TDObject }
    func str(_ key: String) -> String { (self[key] as? String) ?? "" }
    func i64(_ key: String) -> Int64 { tdInt64(self[key]) }
    func int(_ key: String) -> Int { Int(truncatingIfNeeded: tdInt64(self[key])) }
    func bool(_ key: String) -> Bool {
        if let b = self[key] as? Bool { return b }
        return (self[key] as? NSNumber)?.boolValue ?? false
    }
}

// MARK: - Preferencias guardadas

enum Pref {
    static let autoSync = "settings.autoSync"
    static let saveOnPlay = "settings.saveOnPlay"
    static let hideDuplicates = "library.hideDuplicates"
    static let showLyrics = "lyrics.show"
    static let lyricsWithDownloads = "lyrics.withDownloads"
    static let favoritesAutoDownload = "favorites.autoDownload"
    static let compact = "ui.compact"
    static let textSize = "ui.textSize"
    static let theme = "ui.theme"
    static let recentColumns = "ui.recentColumns"
    static let ytLayout = "yt.layout"
    static let ytApiKey = "yt.apiKey"
    static let ytRegion = "yt.region"
    static let profileUseCustom = "profile.useCustom"
    static let profileTelegramUnique = "profile.telegramUnique"
    static let songsSort = "songs.sort"
    static let defaultChat = "library.defaultChat"
    static let coversAuto = "covers.auto"
    static let syncEnabled = "sync.enabled"
    static let cellularData = "network.cellular"
    static let headphoneVolumeOn = "player.headphoneVolume.on"
    static let headphoneVolumeLevel = "player.headphoneVolume.level"
    static let headphoneAutoplay = "player.headphoneAutoplay"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            autoSync: true,
            saveOnPlay: false,
            hideDuplicates: true,
            showLyrics: true,
            lyricsWithDownloads: true,
            favoritesAutoDownload: true,
            compact: false,
            textSize: 3,
            theme: 0,
            recentColumns: 2,
            ytLayout: "grid",
            ytRegion: "MX",
            coversAuto: true,
            syncEnabled: true,
            cellularData: false,
            headphoneVolumeOn: true,
            headphoneVolumeLevel: 0.3,
            headphoneAutoplay: true,
        ])
    }
}

/// Tamaños de letra disponibles en Configuración.
enum TextSizeOption {
    static let labels = ["Muy pequeña", "Pequeña", "Mediana", "Normal", "Grande"]

    static func dynamicType(_ value: Int) -> DynamicTypeSize {
        switch value {
        case 0: return .xSmall
        case 1: return .small
        case 2: return .medium
        case 4: return .xLarge
        default: return .large
        }
    }
}

// MARK: - Modo compacto

private struct CompactUIKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

extension EnvironmentValues {
    var compactUI: Bool {
        get { self[CompactUIKey.self] }
        set { self[CompactUIKey.self] = newValue }
    }
}

extension View {
    /// Agrega el toque solo cuando está activo (en modo selección se desactiva).
    @ViewBuilder
    func onTapIf(_ enabled: Bool, perform action: @escaping () -> Void) -> some View {
        if enabled {
            self.onTapGesture(perform: action)
        } else {
            self
        }
    }
}

// MARK: - Imágenes

extension UIImage {
    /// Reduce la imagen para que no pese mucho en la app.
    func resized(maxSide: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxSide, longest > 0 else { return self }
        let scale = maxSide / longest
        let newSize = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
            self.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    /// JPEG ligero listo para guardar.
    func compactJPEG(maxSide: CGFloat = 1000, quality: CGFloat = 0.85) -> Data? {
        resized(maxSide: maxSide).jpegData(compressionQuality: quality)
    }
}

extension String {
    /// Quita entidades HTML comunes (títulos de YouTube).
    var htmlDecoded: String {
        var text = self
        let map = ["&amp;": "&", "&quot;": "\"", "&#39;": "'", "&#039;": "'", "&lt;": "<", "&gt;": ">", "&apos;": "'"]
        for (entity, value) in map { text = text.replacingOccurrences(of: entity, with: value) }
        return text
    }
}

// MARK: - Huella de contenido (igual en iPhone y Windows/Android)

/// Identificador corto de unos bytes: tamaño + dos FNV-1a de 32 bits. Sirve para saber si una imagen cambió.
func ondaHash(_ data: Data) -> String {
    var h1: UInt32 = 0x811c9dc5
    var h2: UInt32 = 0x050c5d1f
    data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
        for byte in raw {
            h1 = (h1 ^ UInt32(byte)) &* 0x01000193
            h2 = (h2 ^ UInt32(byte)) &* 0x01000193
        }
    }
    return "\(data.count)-" + String(format: "%08x%08x", h1, h2)
}

/// Normaliza títulos para comparar canciones de distintas fuentes ("(Official Video)", "feat.", acentos…).
func matchKey(_ text: String) -> String {
    var t = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "es_MX")).lowercased()
    t = t.replacingOccurrences(of: #"\(.*?\)|\[.*?\]"#, with: " ", options: .regularExpression)
    t = t.replacingOccurrences(of: #"\b(feat|ft|featuring)\b.*$"#, with: " ", options: .regularExpression)
    for word in ["official music video", "official video", "official audio", "video oficial", "audio oficial", "lyric video", "video lyric", "lyrics", "letra", "visualizer", "remastered", "remaster"] {
        t = t.replacingOccurrences(of: word, with: " ")
    }
    t = t.replacingOccurrences(of: "[^a-z0-9 ]", with: " ", options: .regularExpression)
    t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    return t.trimmed
}

