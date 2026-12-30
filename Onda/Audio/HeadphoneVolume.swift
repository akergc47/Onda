import AVFoundation
import MediaPlayer
import UIKit

/// Al conectar audífonos (con cable o Bluetooth), bocinas, el auto u otro dispositivo Bluetooth,
/// pone el volumen del iPhone en un nivel cómodo (30 % por defecto) y empieza a sonar la música.
@MainActor
final class HeadphoneVolume {
    static let shared = HeadphoneVolume()

    /// Niveles que se pueden elegir en Configuración.
    static let levels: [Double] = [0.2, 0.3, 0.4, 0.5]

    var isOn: Bool { UserDefaults.standard.bool(forKey: Pref.headphoneVolumeOn) }
    var autoplay: Bool { UserDefaults.standard.bool(forKey: Pref.headphoneAutoplay) }
    var level: Float {
        let value = UserDefaults.standard.double(forKey: Pref.headphoneVolumeLevel)
        return Float(value > 0 ? min(1, value) : 0.3)
    }

    /// Dispositivo de salida que ya tenía su volumen ajustado (para no ajustarlo otra vez).
    private var lastDevice: String?
    private var volumeView: MPVolumeView?
    private var removeTask: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    private init() {
        // Lo que ya estaba conectado al abrir la app no se toca.
        lastDevice = Self.externalOutput()?.uid
        observer = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { @Sendable _ in
            // Se conectaron mientras la app estaba en segundo plano.
            Task { @MainActor in HeadphoneVolume.shared.routeChanged(newDevice: false) }
        }
    }

    /// Se llama desde la app al iniciar, para empezar a escuchar.
    func start() {}

    static func isExternal(_ port: AVAudioSession.Port) -> Bool {
        switch port {
        case .headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio, .carAudio:
            return true
        default:
            return false
        }
    }

    private static func externalOutput() -> AVAudioSessionPortDescription? {
        AVAudioSession.sharedInstance().currentRoute.outputs.first { isExternal($0.portType) }
    }

    /// Cambió la salida de audio. `newDevice`: el sistema avisó que se conectó algo.
    func routeChanged(newDevice: Bool) {
        guard let output = Self.externalOutput() else {
            // Volvió a la bocina del iPhone: la próxima conexión se ajusta de nuevo.
            lastDevice = nil
            return
        }
        guard output.uid != lastDevice else { return }
        lastDevice = output.uid
        let setVolume = isOn
        let startMusic = autoplay
        guard setVolume || startMusic else { return }
        let target = level
        // El iPhone recupera el volumen que tenía ese dispositivo un instante después de conectarlo,
        // así que se aplica dos veces. La música empieza después del primer ajuste, para que no suene fuerte.
        Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            if setVolume { self.setSystemVolume(target) }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if startMusic { self.startPlayback() }
            try? await Task.sleep(nanoseconds: 850_000_000)
            if setVolume { self.setSystemVolume(target) }
        }
    }

    /// Sigue con la canción que tenías; si la cola está vacía, mezcla tu biblioteca.
    private func startPlayback() {
        let player = AudioPlayer.shared
        guard !player.isPlaying, !player.isLoading else { return }
        if player.current != nil {
            player.play()
        } else {
            let library = LibraryStore.shared.library
            guard !library.isEmpty else { return }
            player.play(songs: library, shuffled: true)
        }
    }

    /// iOS no tiene una forma directa de cambiar el volumen: se usa el control de volumen del sistema
    /// (MPVolumeView) escondido fuera de la pantalla, y se quita al terminar para que vuelva a
    /// verse el indicador normal de volumen.
    private func setSystemVolume(_ value: Float) {
        let view: MPVolumeView
        if let existing = volumeView {
            view = existing
        } else {
            guard let window = Self.keyWindow() else { return }
            view = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 10, height: 10))
            view.alpha = 0.01
            view.isUserInteractionEnabled = false
            window.addSubview(view)
            volumeView = view
        }
        removeTask?.cancel()
        Task {
            try? await Task.sleep(nanoseconds: 80_000_000)
            if let slider = view.subviews.compactMap({ $0 as? UISlider }).first {
                slider.setValue(value, animated: false)
                slider.sendActions(for: .valueChanged)
            }
        }
        removeTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self.volumeView?.removeFromSuperview()
            self.volumeView = nil
        }
    }

    private static func keyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
    }
}
