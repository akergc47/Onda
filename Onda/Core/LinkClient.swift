import Foundation
import UIKit

/// Vincular otro dispositivo desde el iPhone escaneando su código QR:
/// - Código de Onda (PC o Android): manda tus claves por tu Wi-Fi y aprueba el inicio de sesión de Telegram.
/// - Código de Telegram (tg://login): aprueba el inicio de sesión directamente.
@MainActor
final class LinkClient: ObservableObject {
    enum Phase: Equatable {
        case idle
        case connecting(String)
        case waiting(String)
        case confirming(String)
        case done(String)
        case needsPassword(String)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    private var task: Task<Void, Never>?

    func reset() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    func handle(_ text: String) {
        task?.cancel()
        let code = text.trimmed
        if code.hasPrefix("tg://login") {
            confirmTelegram(code)
        } else if code.hasPrefix("onda://link") {
            linkDevice(code)
        } else {
            phase = .failed("Este código no es de Onda ni de inicio de sesión de Telegram.")
        }
    }

    private func confirmTelegram(_ link: String) {
        guard TelegramService.shared.isReady else {
            phase = .failed("Primero inicia sesión en Telegram en este iPhone.")
            return
        }
        phase = .confirming("Aprobando el inicio de sesión…")
        task = Task {
            do {
                try await TelegramService.shared.confirmQrLogin(link)
                phase = .done("Listo: el otro dispositivo ya entró a tu cuenta. Tus datos de Onda llegan en unos segundos.")
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func linkDevice(_ code: String) {
        guard let items = URLComponents(string: code)?.queryItems else {
            phase = .failed("El código QR no se pudo leer. Vuelve a intentarlo.")
            return
        }
        func value(_ name: String) -> String { items.first { $0.name == name }?.value ?? "" }
        let hosts = value("h").split(separator: ",").map(String.init).filter { !$0.isEmpty }
        let port = value("p")
        let token = value("k")
        let name = value("n").isEmpty ? "tu computadora" : value("n")
        guard !hosts.isEmpty, !port.isEmpty, !token.isEmpty else {
            phase = .failed("El código QR está incompleto. Vuelve a abrir la pantalla de vinculación en el otro dispositivo.")
            return
        }
        let telegram = TelegramService.shared
        guard telegram.isReady else {
            phase = .failed("Primero inicia sesión en Telegram en este iPhone.")
            return
        }
        phase = .connecting("Buscando \(name) en tu Wi-Fi…")
        task = Task {
            let hello: [String: Any] = [
                "k": token,
                "step": "hello",
                "apiId": telegram.apiId,
                "apiHash": telegram.apiHash,
                "from": SyncService.deviceName,
                "uid": telegram.currentUserId,
            ]
            // 1. Encontrar el otro dispositivo (la primera vez el iPhone pide permiso para la red local).
            var base: URL?
            let deadline = Date().addingTimeInterval(30)
            search: while base == nil && Date() < deadline {
                if Task.isCancelled { return }
                for host in hosts {
                    guard let url = URL(string: "http://\(host):\(port)/onda-link") else { continue }
                    guard let reply = try? await post(url, hello, timeout: 3) else { continue }
                    if reply["state"] as? String == "error" {
                        phase = .failed(reply["message"] as? String ?? "No se pudo vincular.")
                        return
                    }
                    base = url
                    break search
                }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
            guard let base else {
                phase = .failed("No se encontró \(name). Revisa que los dos estén en el mismo Wi-Fi y que la pantalla diga «Esperando a tu iPhone». En Windows, permite que Onda use la red. Si el iPhone preguntó por la red local, elige «Permitir».")
                return
            }
            phase = .waiting("Conectado con \(name). Iniciando sesión…")
            var confirmed = ""
            for _ in 0..<120 {
                if Task.isCancelled { return }
                if let reply = try? await post(base, ["k": token, "step": "status"], timeout: 5) {
                    switch reply["state"] as? String ?? "" {
                    case "qr":
                        let link = reply["link"] as? String ?? ""
                        if !link.isEmpty && link != confirmed {
                            phase = .confirming("Aprobando el inicio de sesión en \(name)…")
                            do {
                                try await telegram.confirmQrLogin(link)
                                confirmed = link
                            } catch {
                                // El código pudo renovarse: se intenta con el siguiente.
                            }
                        }
                    case "ready":
                        phase = .done("¡Listo! \(name) ya entró a tu cuenta y está trayendo tus playlists, favoritas y más escuchadas.")
                        return
                    case "password":
                        phase = .needsPassword("Tu cuenta tiene verificación en dos pasos: escribe tu contraseña en \(name) para terminar.")
                        return
                    case "error":
                        phase = .failed(reply["message"] as? String ?? "No se pudo vincular.")
                        return
                    default:
                        break
                    }
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            phase = .failed("Se tardó demasiado. Vuelve a intentarlo.")
        }
    }

    private func post(_ url: URL, _ body: [String: Any], timeout: TimeInterval) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: request)
        return (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    /// "Clave de Onda": tu api_id y api_hash juntos, para pegarlos en otro dispositivo si no puedes escanear.
    static var ondaKey: String {
        let telegram = TelegramService.shared
        return "onda-clave:\(telegram.apiId):\(telegram.apiHash)"
    }
}
