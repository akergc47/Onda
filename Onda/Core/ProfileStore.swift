import Foundation
import UIKit

/// Foto de perfil que subes tú.
@MainActor
final class ProfileStore: ObservableObject {
    static let shared = ProfileStore()

    @Published private(set) var image: UIImage?

    private init() {
        // Si usabas tu foto de Telegram, se conserva.
        let old = Paths.support.appendingPathComponent("profile-telegram.jpg")
        if !FileManager.default.fileExists(atPath: Paths.profileCustomFile.path) {
            try? FileManager.default.copyItem(at: old, to: Paths.profileCustomFile)
        }
        try? FileManager.default.removeItem(at: old)
        if let data = try? Data(contentsOf: Paths.profileCustomFile) { image = UIImage(data: data) }
    }

    func setCustomPhoto(_ picture: UIImage) {
        let small = picture.resized(maxSide: 800)
        try? small.jpegData(compressionQuality: 0.88)?.write(to: Paths.profileCustomFile, options: .atomic)
        image = small
    }

    func removeCustomPhoto() {
        try? FileManager.default.removeItem(at: Paths.profileCustomFile)
        image = nil
    }
}
