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
