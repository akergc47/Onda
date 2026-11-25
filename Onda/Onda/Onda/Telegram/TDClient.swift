import Foundation
import TDLibFramework

/// Error devuelto por TDLib, con mensajes en español para los casos comunes.
struct TDError: LocalizedError {
    let code: Int
    let message: String

    var errorDescription: String? { TDError.friendly(message) }

    static func friendly(_ m: String) -> String {
        let u = m.uppercased()
        if u.contains("PHONE_NUMBER_INVALID") { return "Número inválido. Escríbelo con código de país, por ejemplo +52 844 123 4567." }
        if u.contains("PHONE_NUMBER_BANNED") { return "Telegram bloqueó este número." }
        if u.contains("PHONE_CODE_INVALID") { return "El código es incorrecto. Revísalo e inténtalo de nuevo." }
        if u.contains("PHONE_CODE_EXPIRED") { return "El código expiró. Pide uno nuevo." }
        if u.contains("PASSWORD_HASH_INVALID") { return "La contraseña de verificación en dos pasos es incorrecta." }
        if u.contains("API_ID_INVALID") || u.contains("API_ID_PUBLISHED_FLOOD") { return "El api_id o el api_hash no son válidos. Revisa los datos de my.telegram.org." }
        if u.contains("FLOOD_WAIT") || u.contains("TOO MANY REQUESTS") { return "Demasiados intentos. Espera unos minutos e inténtalo de nuevo." }
        if u.contains("EMAIL_CODE_INVALID") { return "El código del correo es incorrecto." }
        if u.contains("NETWORK") || u.contains("CONNECTION") { return "Sin conexión con Telegram. Revisa tu internet." }
        return m.isEmpty ? "Ocurrió un error con Telegram." : m
    }
}

/// Un solo hilo lee todas las respuestas de TDLib (td_receive solo puede llamarse desde un hilo).
final class TDReceiver: @unchecked Sendable {
    static let shared = TDReceiver()

    private let lock = NSLock()
    private var clients: [Int32: TDClient] = [:]
    private var thread: Thread?

    func register(_ client: TDClient, id: Int32) {
        lock.lock()
        clients[id] = client
        let needsThread = thread == nil
        lock.unlock()
        if needsThread { startThread() }
    }

    func unregister(id: Int32) {
        lock.lock()
        clients[id] = nil
        lock.unlock()
    }

    private func startThread() {
        let t = Thread { [unowned self] in
            self.loop()
        }
        t.name = "tdlib.receive"
        t.qualityOfService = .userInitiated
        lock.lock()
        thread = t
        lock.unlock()
        t.start()
    }

    private func loop() {
        while true {
            autoreleasepool {
                guard let raw = td_receive(1.0) else { return }
                let text = String(cString: raw)
                guard let data = text.data(using: .utf8),
                      let object = (try? JSONSerialization.jsonObject(with: data)) as? TDObject else { return }
                let clientId = Int32(truncatingIfNeeded: tdInt64(object["@client_id"]))
                lock.lock()
                let client = clients[clientId]
                lock.unlock()
                client?.handle(object)
            }
        }
    }
}

/// Cliente JSON de TDLib con async/await.
final class TDClient: @unchecked Sendable {
    typealias Handler = (TDObject) -> Void

    let clientId: Int32
    private let lock = NSLock()
    private var handlers: [String: Handler] = [:]
    private var counter: UInt64 = 0
    private let updateHandler: @Sendable (TDObject) -> Void

    private static let loggingConfigured: Bool = {
        _ = td_execute("{\"@type\":\"setLogVerbosityLevel\",\"new_verbosity_level\":1}")
        return true
    }()

    init(updateHandler: @escaping @Sendable (TDObject) -> Void) {
        _ = TDClient.loggingConfigured
        self.updateHandler = updateHandler
        self.clientId = td_create_client_id()
        TDReceiver.shared.register(self, id: clientId)
    }

    func unregister() {
        TDReceiver.shared.unregister(id: clientId)
    }

    /// Envía una petición y espera la respuesta.
    func send(_ request: TDObject) async throws -> TDObject {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<TDObject, Error>) in
            lock.lock()
            counter &+= 1
            let extra = "q\(counter)"
            handlers[extra] = { response in
                if response.tdType == "error" {
                    continuation.resume(throwing: TDError(code: response.int("code"), message: response.str("message")))
                } else {
                    continuation.resume(returning: response)
                }
            }
            lock.unlock()

            var payload = request
            payload["@extra"] = extra
            guard JSONSerialization.isValidJSONObject(payload),
                  let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else {
                lock.lock()
                let handler = handlers.removeValue(forKey: extra)
                lock.unlock()
                handler?(["@type": "error", "code": 400, "message": "Solicitud inválida"])
                return
            }
            td_send(clientId, json)
        }
    }

    fileprivate func handle(_ object: TDObject) {
        if let extra = object["@extra"] as? String {
            lock.lock()
            let handler = handlers.removeValue(forKey: extra)
            lock.unlock()
            if let handler {
                handler(object)
                return
            }
        }
        updateHandler(object)
    }
}
