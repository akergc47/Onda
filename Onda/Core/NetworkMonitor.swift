import Foundation
import Network
import SwiftUI

/// Sabe si estás en Wi‑Fi, en datos móviles o sin conexión, y decide si Onda puede usar internet.
/// «Usar datos móviles» viene apagado: sin Wi‑Fi, Onda no gasta tus datos.
@MainActor
final class NetworkMonitor: ObservableObject {
    static let shared = NetworkMonitor()

    enum Kind: Equatable {
        case wifi, cellular, none
    }

    /// Por dónde sale internet ahora mismo.
    @Published private(set) var kind: Kind = .wifi

    /// Configuración › Datos móviles.
    @Published var allowCellular: Bool {
        didSet {
            UserDefaults.standard.set(allowCellular, forKey: Pref.cellularData)
            changed()
        }
    }

    /// Onda puede usar internet: Wi‑Fi, o datos móviles si los permitiste.
    var canStream: Bool {
        switch kind {
        case .wifi: return true
        case .cellular: return allowCellular
        case .none: return false
        }
    }

    /// Estás en datos móviles, pero Onda tiene prohibido usarlos.
    var cellularBlocked: Bool { kind == .cellular && !allowCellular }

    /// «Sin Wi‑Fi» o «Sin conexión», para los avisos.
    var shortStatus: String { kind == .none ? "Sin conexión" : "Sin Wi‑Fi" }

    /// Aviso cuando una canción no descargada no se puede escuchar.
    var blockedMessage: String {
        cellularBlocked
            ? "Sin Wi‑Fi solo puedes escuchar canciones descargadas. Puedes permitir los datos móviles en Configuración."
            : "Sin conexión solo puedes escuchar canciones descargadas."
    }

    var statusText: String {
        switch kind {
        case .wifi: return "Wi‑Fi"
        case .cellular: return allowCellular ? "Usando datos móviles" : "Datos móviles en pausa"
        case .none: return "Sin conexión"
        }
    }

    private let monitor = NWPathMonitor()
    private var started = false

    private init() {
        allowCellular = UserDefaults.standard.bool(forKey: Pref.cellularData)
    }

    func start() {
        guard !started else { return }
        started = true
        monitor.pathUpdateHandler = { @Sendable path in
            let kind: Kind
            if path.status != .satisfied {
                kind = .none
            } else if path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) {
                kind = .wifi
            } else if path.usesInterfaceType(.cellular) {
                kind = .cellular
            } else {
                kind = .wifi
            }
            Task { @MainActor in NetworkMonitor.shared.update(kind) }
        }
        monitor.start(queue: DispatchQueue(label: "onda.network"))
    }

    private func update(_ newKind: Kind) {
        guard newKind != kind else { return }
        kind = newKind
        changed()
    }

    private func changed() {
        TelegramService.shared.applyNetworkType()
        if canStream { LibraryStore.shared.resumeDownloads() }
    }

    /// Tipo de red que se le avisa a Telegram. Con «ninguna», Telegram no usa datos.
    var telegramNetworkType: TDObject {
        switch kind {
        case .wifi: return ["@type": "networkTypeWiFi"]
        case .cellular:
            return allowCellular ? ["@type": "networkTypeMobile", "is_roaming": false] : ["@type": "networkTypeNone"]
        case .none: return ["@type": "networkTypeNone"]
        }
    }
}

extension URLSession {
    /// Sesión que respeta «Usar datos móviles»: si está apagado, nunca usa datos móviles.
    static var onda: URLSession {
        UserDefaults.standard.bool(forKey: Pref.cellularData) ? .shared : wifiOnly
    }

    private static let wifiOnly: URLSession = {
        let config = URLSessionConfiguration.default
        config.allowsCellularAccess = false
        return URLSession(configuration: config)
    }()
}

/// Sin Wi‑Fi (y sin datos móviles permitidos), lo que no está descargado se ve apagado.
@MainActor
private struct OfflineDim: ViewModifier {
    let song: Song
    @ObservedObject private var network = NetworkMonitor.shared

    func body(content: Content) -> some View {
        let dim = !network.canStream && !song.isDownloaded
        content
            .saturation(dim ? 0 : 1)
            .opacity(dim ? 0.38 : 1)
            .animation(.easeOut(duration: 0.25), value: dim)
    }
}

extension View {
    @MainActor
    func offlineDimmed(_ song: Song) -> some View {
        modifier(OfflineDim(song: song))
    }
}
