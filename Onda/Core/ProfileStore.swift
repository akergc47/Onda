import Foundation
import UIKit

/// Foto de perfil: la de Telegram (se actualiza sola) o una que subes tú.
@MainActor
final class ProfileStore: ObservableObject {
    static let shared = ProfileStore()

    @Published private(set) var image: UIImage?
    @Published private(set) var usesCustom: Bool
    @Published private(set) var hasCustom = false
    @Published private(set) var hasTelegram = false

    private var telegramImage: UIImage?
    private var customImage: UIImage?

    private init() {
        usesCustom = UserDefaults.standard.bool(forKey: Pref.profileUseCustom)
        if let data = try? Data(contentsOf: Paths.profileTelegramFile) { telegramImage = UIImage(data: data) }
        if let data = try? Data(contentsOf: Paths.profileCustomFile) { customImage = UIImage(data: data) }
        refresh()
    }

    private func refresh() {
        hasCustom = customImage != nil
        hasTelegram = telegramImage != nil
        image = usesCustom ? (customImage ?? telegramImage) : (telegramImage ?? customImage)
    }

    func setTelegramPhoto(_ data: Data, uniqueId: String) {
        guard let picture = UIImage(data: data) else { return }
        let small = picture.resized(maxSide: 640)
        try? small.jpegData(compressionQuality: 0.9)?.write(to: Paths.profileTelegramFile, options: .atomic)
        UserDefaults.standard.set(uniqueId, forKey: Pref.profileTelegramUnique)
        telegramImage = small
        refresh()
    }

    func clearTelegramPhoto() {
        try? FileManager.default.removeItem(at: Paths.profileTelegramFile)
        UserDefaults.standard.removeObject(forKey: Pref.profileTelegramUnique)
        telegramImage = nil
        refresh()
    }

    var storedTelegramUniqueId: String? {
        guard telegramImage != nil else { return nil }
        return UserDefaults.standard.string(forKey: Pref.profileTelegramUnique)
    }

    func setCustomPhoto(_ picture: UIImage) {
        let small = picture.resized(maxSide: 800)
        try? small.jpegData(compressionQuality: 0.88)?.write(to: Paths.profileCustomFile, options: .atomic)
        customImage = small
        usesCustom = true
        UserDefaults.standard.set(true, forKey: Pref.profileUseCustom)
        refresh()
    }

    /// Foto que llega de tus otros dispositivos: se guarda tal cual para que sea la misma en todos.
    func setCustomPhotoData(_ data: Data) {
        guard let picture = UIImage(data: data) else { return }
        try? data.write(to: Paths.profileCustomFile, options: .atomic)
        customImage = picture
        usesCustom = true
        UserDefaults.standard.set(true, forKey: Pref.profileUseCustom)
        refresh()
    }

    func useTelegramPhoto() {
        usesCustom = false
        UserDefaults.standard.set(false, forKey: Pref.profileUseCustom)
        refresh()
    }

    func useCustomPhoto() {
        guard customImage != nil else { return }
        usesCustom = true
        UserDefaults.standard.set(true, forKey: Pref.profileUseCustom)
        refresh()
    }

    func removeCustomPhoto() {
        try? FileManager.default.removeItem(at: Paths.profileCustomFile)
        customImage = nil
        usesCustom = false
        UserDefaults.standard.set(false, forKey: Pref.profileUseCustom)
        refresh()
    }
}
