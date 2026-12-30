import Foundation
import UIKit

/// Conexión con tu cuenta de Telegram (inicio de sesión, chats, lectura y descarga de canciones).
@MainActor
final class TelegramService: ObservableObject {
    static let shared = TelegramService()

    enum AuthState: Equatable {
        case noCredentials
        case starting
        case waitPhone
        case waitCode(String)
        case waitPassword(String)
        case waitEmail
        case waitEmailCode(String)
        case waitQr(String)
        case ready
        case loggingOut
        case unsupported(String)
    }

    @Published private(set) var authState: AuthState = .noCredentials
    @Published var errorMessage: String?
    @Published private(set) var isBusy = false

    @Published private(set) var userName = ""
    @Published private(set) var userPhone = ""
    @Published private(set) var userMini: String?
    @Published private(set) var userUsername = ""

    @Published private(set) var chats: [TGChat] = []
    @Published private(set) var isLoadingChats = false

    @Published private(set) var isSyncing = false
    @Published private(set) var syncStatus = ""
    @Published private(set) var lastSync: Date?
    @Published private(set) var skippedUnsupported = 0

    private var client: TDClient?
    private var myUserId: Int64 = 0
    private var progressHandlers: [Int: (Double) -> Void] = [:]
    private var coverInFlight: Set<String> = []
    private var coverFailed: Set<String> = []
    private var chatPhotoInFlight: Set<Int64> = []
    private var didAutoSync = false
    private var profileDownloadInFlight = false
    private var sendWaiters: [Int64: CheckedContinuation<Int64, Error>] = [:]
    private var sendResults: [Int64: Result<Int64, Error>] = [:]

    /// Archivo de Onda en tus Mensajes guardados (datos de sincronización o imágenes).
    struct SyncFile {
        let messageId: Int64
        let name: String
        let fileId: Int
        let date: Int
    }

    var apiId: Int { UserDefaults.standard.integer(forKey: "tg.apiId") }
    var apiHash: String { UserDefaults.standard.string(forKey: "tg.apiHash") ?? "" }
    var hasCredentials: Bool { apiId > 0 && !apiHash.isEmpty }
    var isReady: Bool { authState == .ready }
    var currentUserId: Int64 { myUserId }

    private init() {
        lastSync = UserDefaults.standard.object(forKey: "tg.lastSync") as? Date
    }

    // MARK: - Arranque

    func startIfPossible() {
        if hasCredentials && client == nil { start() }
    }

    func saveCredentials(apiId: Int, apiHash: String) {
        UserDefaults.standard.set(apiId, forKey: "tg.apiId")
        UserDefaults.standard.set(apiHash.trimmed, forKey: "tg.apiHash")
        errorMessage = nil
        start()
    }

    private func start() {
        guard client == nil else { return }
        authState = .starting
        let newClient = TDClient { @Sendable object in
            Task { @MainActor in
                TelegramService.shared.handleUpdate(object)
            }
        }
        client = newClient
        Task {
            // La primera petición pone a TDLib a trabajar.
            _ = try? await newClient.send(["@type": "getOption", "name": "version"])
            self.applyNetworkType()
        }
    }

    /// Le dice a Telegram por dónde hay internet. Sin Wi‑Fi y con los datos móviles apagados,
    /// Telegram no usa la red (lo pendiente sigue cuando vuelves al Wi‑Fi).
    func applyNetworkType() {
        guard client != nil else { return }
        let type = NetworkMonitor.shared.telegramNetworkType
        Task { _ = try? await self.send(["@type": "setNetworkType", "type": type]) }
    }

    @discardableResult
    func send(_ request: TDObject) async throws -> TDObject {
        guard let client else { throw TDError(code: 0, message: "Telegram no está iniciado.") }
        return try await client.send(request)
    }

    // MARK: - Actualizaciones de TDLib

    private func handleUpdate(_ update: TDObject) {
        switch update.tdType {
        case "updateAuthorizationState":
            if let state = update.obj("authorization_state") { handleAuthorization(state) }
        case "updateFile":
            if let file = update.obj("file") { handleFileProgress(file) }
        case "updateUser":
            if let user = update.obj("user"), myUserId != 0, user.i64("id") == myUserId { applyMe(user) }
        case "updateMessageSendSucceeded":
            finishSend(update.i64("old_message_id"), .success(update.obj("message")?.i64("id") ?? 0))
        case "updateMessageSendFailed":
            let text = update.obj("error")?.str("message") ?? ""
            finishSend(update.i64("old_message_id"), .failure(TDError(code: 0, message: text.isEmpty ? "Telegram no pudo subir el archivo." : text)))
        default:
            break
        }
    }

    private func handleAuthorization(_ state: TDObject) {
        switch state.tdType {
        case "authorizationStateWaitTdlibParameters":
            sendParameters()
        case "authorizationStateWaitPhoneNumber":
            authState = .waitPhone
        case "authorizationStateWaitCode":
            let info = state.obj("code_info")
            let phone = info?.str("phone_number") ?? ""
            let kind = info?.obj("type")?.tdType ?? ""
            var via = ""
            if kind.contains("TelegramMessage") { via = " en tu app de Telegram" }
            else if kind.contains("Sms") { via = " por SMS" }
            else if kind.contains("Call") { via = " por llamada" }
            else if kind.contains("Fragment") { via = " en Fragment" }
            let shownPhone = phone.isEmpty ? "" : " al +\(phone)"
            authState = .waitCode("Te enviamos un código\(via)\(shownPhone).")
        case "authorizationStateWaitPassword":
            authState = .waitPassword(state.str("password_hint"))
        case "authorizationStateWaitEmailAddress":
            authState = .waitEmail
        case "authorizationStateWaitEmailCode":
            authState = .waitEmailCode(state.obj("code_info")?.str("email_address_pattern") ?? "")
        case "authorizationStateWaitRegistration":
            authState = .unsupported("Este número no tiene una cuenta de Telegram. Crea tu cuenta en la app oficial y vuelve a intentarlo.")
        case "authorizationStateWaitPremiumPurchase":
            authState = .unsupported("Telegram pide una compra para iniciar sesión con este número. Inicia sesión primero en la app oficial e inténtalo de nuevo.")
        case "authorizationStateWaitOtherDeviceConfirmation":
            authState = .waitQr(state.str("link"))
        case "authorizationStateReady":
            authState = .ready
            errorMessage = nil
            Task { await afterLogin() }
        case "authorizationStateLoggingOut", "authorizationStateClosing":
            authState = .loggingOut
        case "authorizationStateClosed":
            client?.unregister()
            client = nil
            chats = []
            userName = ""
            userPhone = ""
            userMini = nil
            userUsername = ""
            myUserId = 0
            ProfileStore.shared.clearTelegramPhoto()
            if hasCredentials { start() } else { authState = .noCredentials }
        default:
            break
        }
    }

    private func sendParameters() {
        let params: TDObject = [
            "@type": "setTdlibParameters",
            "use_test_dc": false,
            "database_directory": Paths.tdlibDatabase.path,
            "files_directory": Paths.tdlibFiles.path,
            "database_encryption_key": "",
            "use_file_database": true,
            "use_chat_info_database": true,
            "use_message_database": true,
            "use_secret_chats": false,
            "api_id": apiId,
            "api_hash": apiHash,
            "system_language_code": Locale.preferredLanguages.first ?? "es",
            "device_model": "iPhone",
            "system_version": UIDevice.current.systemVersion,
            "application_version": "1.3",
        ]
        Task {
            do {
                _ = try await send(params)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Inicio de sesión

    private func run(_ operation: @escaping () async throws -> Void) {
        isBusy = true
        errorMessage = nil
        Task {
            do {
                try await operation()
            } catch {
                self.errorMessage = error.localizedDescription
            }
            self.isBusy = false
        }
    }

    func submitPhone(_ phone: String) {
        let allowed = Set("+0123456789")
        var cleaned = String(phone.filter { allowed.contains($0) })
        if !cleaned.hasPrefix("+") { cleaned = "+" + cleaned }
        run { _ = try await self.send(["@type": "setAuthenticationPhoneNumber", "phone_number": cleaned]) }
    }

    func submitCode(_ code: String) {
        let digits = code.trimmed
        run { _ = try await self.send(["@type": "checkAuthenticationCode", "code": digits]) }
    }

    func resendCode() {
        run { _ = try await self.send(["@type": "resendAuthenticationCode"]) }
    }

    func submitPassword(_ password: String) {
        run { _ = try await self.send(["@type": "checkAuthenticationPassword", "password": password]) }
    }

    func submitEmail(_ email: String) {
        let value = email.trimmed
        run { _ = try await self.send(["@type": "setAuthenticationEmailAddress", "email_address": value]) }
    }

    func submitEmailCode(_ code: String) {
        let value = code.trimmed
        run {
            _ = try await self.send([
                "@type": "checkAuthenticationEmailCode",
                "code": ["@type": "emailAddressAuthenticationCode", "code": value] as TDObject,
            ])
        }
    }

    /// Vuelve a la pantalla del número (por ejemplo, para cambiar de número).
    func restartLogin() {
        errorMessage = nil
        if client == nil {
            startIfPossible()
            return
        }
        run { _ = try await self.send(["@type": "logOut"]) }
    }

    func logOut() {
        run { _ = try await self.send(["@type": "logOut"]) }
    }

    /// Entrar con código QR (lo escanea otro teléfono con tu cuenta).
    func requestQrLogin() {
        guard !isBusy else { return }
        run { _ = try await self.send(["@type": "requestQrCodeAuthentication", "other_user_ids": [Int64]()]) }
    }

    /// Aprueba desde este iPhone el inicio de sesión de otro dispositivo (código QR de Telegram).
    func confirmQrLogin(_ link: String) async throws {
        _ = try await send(["@type": "confirmQrCodeAuthentication", "link": link])
    }

    /// Borra el api_id/api_hash y la sesión de este iPhone.
    func resetCredentials() {
        UserDefaults.standard.removeObject(forKey: "tg.apiId")
        UserDefaults.standard.removeObject(forKey: "tg.apiHash")
        errorMessage = nil
        guard client != nil else {
            authState = .noCredentials
            return
        }
        let wasReady = isReady
        Task {
            if wasReady {
                _ = try? await self.send(["@type": "logOut"])
            } else {
                _ = try? await self.send(["@type": "destroy"])
            }
        }
    }

    // MARK: - Cuenta y chats

    private func afterLogin() async {
        if let me = try? await send(["@type": "getMe"]) {
            myUserId = me.i64("id")
            applyMe(me)
        }
        await loadChats()
        // Primero se traen tus datos de tus otros dispositivos (chats, favoritas, playlists…).
        await SyncService.shared.sync(.login)
        LibraryAdder.shared.resume()
        let autoSync = UserDefaults.standard.bool(forKey: "settings.autoSync")
        if autoSync, !didAutoSync, !LibraryStore.shared.sources.isEmpty {
            didAutoSync = true
            await syncAll()
        } else {
            await LibraryAdder.shared.sendNewToChat()
        }
    }

    private func applyMe(_ user: TDObject) {
        userName = [user.str("first_name"), user.str("last_name")].filter { !$0.isEmpty }.joined(separator: " ")
        let phone = user.str("phone_number")
        userPhone = phone.isEmpty ? "" : "+\(phone)"
        userMini = user.obj("profile_photo")?.obj("minithumbnail")?.str("data").nilIfEmpty
        userUsername = (user.obj("usernames")?["active_usernames"] as? [String])?.first ?? ""
        updateProfilePhoto(user.obj("profile_photo"))
    }

    /// Descarga la foto de perfil actual de Telegram (nítida) cuando cambia.
    private func updateProfilePhoto(_ photo: TDObject?) {
        guard let photo, let big = photo.obj("big") ?? photo.obj("small") else {
            ProfileStore.shared.clearTelegramPhoto()
            return
        }
        let unique = big.obj("remote")?.str("unique_id") ?? ""
        let fileId = big.int("id")
        if !unique.isEmpty, unique == ProfileStore.shared.storedTelegramUniqueId { return }
        guard !profileDownloadInFlight, fileId != 0 else { return }
        profileDownloadInFlight = true
        Task {
            defer { self.profileDownloadInFlight = false }
            guard let url = try? await self.downloadFile(id: fileId, priority: 16, progress: nil),
                  let data = try? Data(contentsOf: url) else { return }
            ProfileStore.shared.setTelegramPhoto(data, uniqueId: unique)
        }
    }

    /// Foto real de un chat (pequeña), guardada en la caché de portadas.
    func chatPhoto(chatId: Int64, fileId: Int?) async -> UIImage? {
        let key = "chat-\(chatId)"
        if let cached = await ArtworkCache.shared.load(key) { return cached }
        guard isReady, NetworkMonitor.shared.canStream, let fileId, fileId != 0, !chatPhotoInFlight.contains(chatId) else { return nil }
        chatPhotoInFlight.insert(chatId)
        defer { chatPhotoInFlight.remove(chatId) }
        guard let url = try? await downloadFile(id: fileId, priority: 2, progress: nil),
              let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
        ArtworkCache.shared.store(image, for: key)
        return image
    }

    /// Enlace para abrir el chat directamente en la app de Telegram.
    func chatLink(for chatId: Int64) async -> URL? {
        guard isReady, let chat = try? await send(["@type": "getChat", "chat_id": chatId]) else {
            return URL(string: "tg://")
        }
        let type = chat.obj("type")
        switch type?.tdType ?? "" {
        case "chatTypePrivate":
            let userId = type?.i64("user_id") ?? 0
            if let user = try? await send(["@type": "getUser", "user_id": userId]),
               let username = (user.obj("usernames")?["active_usernames"] as? [String])?.first {
                return URL(string: "https://t.me/\(username)")
            }
            return URL(string: "tg://openmessage?user_id=\(userId)")
        case "chatTypeSupergroup":
            let supergroupId = type?.i64("supergroup_id") ?? 0
            if let group = try? await send(["@type": "getSupergroup", "supergroup_id": supergroupId]),
               let username = (group.obj("usernames")?["active_usernames"] as? [String])?.first {
                return URL(string: "https://t.me/\(username)")
            }
            let lastMessageId = chat.obj("last_message")?.i64("id") ?? 0
            if lastMessageId != 0,
               let link = try? await send([
                   "@type": "getMessageLink",
                   "chat_id": chatId,
                   "message_id": lastMessageId,
                   "media_timestamp": 0,
                   "for_album": false,
                   "in_message_thread": false,
               ]), let url = URL(string: link.str("link")), !link.str("link").isEmpty {
                return url
            }
            return URL(string: "tg://privatepost?channel=\(supergroupId)&post=\(max(1, lastMessageId >> 20))")
        default:
            return URL(string: "tg://")
        }
    }

    /// Manda un mensaje de texto (por ejemplo, un enlace de YouTube) a uno de tus chats.
    func sendText(_ text: String, to chatId: Int64) async throws {
        _ = try await send([
            "@type": "sendMessage",
            "chat_id": chatId,
            "input_message_content": [
                "@type": "inputMessageText",
                "text": ["@type": "formattedText", "text": text] as TDObject,
            ] as TDObject,
        ])
    }

    func loadChats() async {
        guard isReady, !isLoadingChats else { return }
        isLoadingChats = true
        defer { isLoadingChats = false }

        var result: [TGChat] = []
        var seen = Set<Int64>()

        if let savedId = try? await savedMessagesChatId() {
            result.append(TGChat(id: savedId, title: "Mensajes guardados", kind: "Tu nube personal de Telegram", miniThumb: nil, isSavedMessages: true))
            seen.insert(savedId)
        }

        for listType in ["chatListMain", "chatListArchive"] {
            // Pide a Telegram que cargue la lista (si ya está completa responde con error y se ignora).
            _ = try? await send(["@type": "loadChats", "chat_list": ["@type": listType] as TDObject, "limit": 500])
            guard let list = try? await send(["@type": "getChats", "chat_list": ["@type": listType] as TDObject, "limit": 500]) else { continue }
            let ids = (list["chat_ids"] as? [Any] ?? []).map { tdInt64($0) }
            for id in ids where !seen.contains(id) {
                seen.insert(id)
                guard let chat = try? await send(["@type": "getChat", "chat_id": id]) else { continue }
                result.append(makeChat(chat, archived: listType == "chatListArchive"))
            }
        }
        chats = result
    }

    private func makeChat(_ chat: TDObject, archived: Bool) -> TGChat {
        var kind = "Chat"
        let type = chat.obj("type")
        switch type?.tdType ?? "" {
        case "chatTypePrivate": kind = "Chat privado"
        case "chatTypeBasicGroup": kind = "Grupo"
        case "chatTypeSupergroup": kind = (type?.bool("is_channel") ?? false) ? "Canal" : "Grupo"
        case "chatTypeSecret": kind = "Chat secreto"
        default: break
        }
        if archived { kind += " · Archivado" }
        let title = chat.str("title").nilIfEmpty ?? "Chat sin nombre"
        let mini = chat.obj("photo")?.obj("minithumbnail")?.str("data").nilIfEmpty
        let photoId = chat.obj("photo")?.obj("small")?.int("id")
        return TGChat(id: chat.i64("id"), title: title, kind: kind, miniThumb: mini, isSavedMessages: false, photoFileId: photoId)
    }

    func savedMessagesChatId() async throws -> Int64 {
        if myUserId == 0 {
            let me = try await send(["@type": "getMe"])
            myUserId = me.i64("id")
        }
        let chat = try await send(["@type": "createPrivateChat", "user_id": myUserId, "force": false])
        return chat.i64("id")
    }

    // MARK: - Sincronización de canciones

    func syncAll() async {
        guard isReady, !isSyncing else { return }
        let sources = LibraryStore.shared.sources
        guard !sources.isEmpty else {
            syncStatus = "Primero elige el chat donde guardas tu música."
            return
        }
        isSyncing = true
        var total = 0
        var newCount = 0
        skippedUnsupported = 0
        var readAll = true
        for source in sources {
            syncStatus = "Leyendo «\(source.title)»…"
            do {
                let songs = try await fetchSongs(chatId: source.id, chatTitle: source.title) { count in
                    self.syncStatus = "«\(source.title)»: \(count) canciones encontradas…"
                }
                total += songs.count
                newCount += LibraryStore.shared.merge(songs)
            } catch {
                readAll = false
                AppState.shared.showToast("No se pudo leer «\(source.title)»: \(error.localizedDescription)", isError: true)
            }
        }
        isSyncing = false
        let now = Date()
        lastSync = now
        UserDefaults.standard.set(now, forKey: "tg.lastSync")
        syncStatus = newCount > 0
            ? "Listo: \(songCountText(total)) en tus chats, \(newCount) nuevas."
            : "Listo: \(songCountText(total)) en tus chats."
        if skippedUnsupported > 0 {
            syncStatus += " Se omitieron \(skippedUnsupported) audios en formatos que el iPhone no reproduce (OGG, Opus o WMA)."
        }
        if newCount > 0 {
            AppState.shared.showToast("Se agregaron \(songCountText(newCount)) a tu biblioteca")
        }
        SyncService.shared.libraryScanned()
        // Solo con todos los chats leídos se sabe qué falta de verdad.
        if readAll { await LibraryAdder.shared.sendNewToChat() }
    }

    // MARK: - Buscar chats (sin mostrar toda tu lista)

    /// Busca chats por nombre, @usuario o enlace t.me.
    func findChats(_ query: String) async -> [TGChat] {
        let q = query.trimmed
        guard isReady, !q.isEmpty else { return [] }
        var result: [TGChat] = []
        var seen = Set<Int64>()
        if let username = Self.username(from: q), let chat = try? await send(["@type": "searchPublicChat", "username": username]) {
            let made = makeChat(chat, archived: false)
            if seen.insert(made.id).inserted { result.append(made) }
        }
        for type in ["searchChats", "searchChatsOnServer"] {
            if type == "searchChatsOnServer" && result.count >= 5 { break }
            guard let found = try? await send(["@type": type, "query": q, "limit": 20]) else { continue }
            for id in (found["chat_ids"] as? [Any] ?? []).map({ tdInt64($0) }) where seen.insert(id).inserted {
                if let chat = try? await send(["@type": "getChat", "chat_id": id]) { result.append(makeChat(chat, archived: false)) }
            }
        }
        if let savedId = try? await savedMessagesChatId() {
            result = result.map { $0.id == savedId ? TGChat(id: savedId, title: "Mensajes guardados", kind: "Tu nube personal de Telegram", miniThumb: nil, isSavedMessages: true) : $0 }
        }
        return result
    }

    func savedMessagesChat() async -> TGChat? {
        guard let id = try? await savedMessagesChatId() else { return nil }
        return TGChat(id: id, title: "Mensajes guardados", kind: "Tu nube personal de Telegram", miniThumb: nil, isSavedMessages: true)
    }

    private static func username(from text: String) -> String? {
        if let range = text.range(of: #"(t\.me|telegram\.me)/[A-Za-z0-9_]{4,}"#, options: [.regularExpression, .caseInsensitive]) {
            return String(text[range].split(separator: "/").last ?? "")
        }
        guard text.hasPrefix("@") else { return nil }
        let name = String(text.dropFirst())
        return name.range(of: "^[A-Za-z][A-Za-z0-9_]{3,31}$", options: .regularExpression) != nil ? name : nil
    }

    // MARK: - Archivos de sincronización (Mensajes guardados)

    func listSyncFiles(chatId: Int64) async throws -> [SyncFile] {
        var out: [SyncFile] = []
        var from: Int64 = 0
        for _ in 0..<3 {
            let response = try await send([
                "@type": "searchChatMessages",
                "chat_id": chatId,
                "query": "",
                "from_message_id": from,
                "offset": 0,
                "limit": 100,
                "filter": ["@type": "searchMessagesFilterDocument"] as TDObject,
            ])
            let messages = (response["messages"] as? [Any] ?? []).compactMap { $0 as? TDObject }
            if messages.isEmpty { break }
            for message in messages {
                if message.obj("sending_state") != nil { continue }
                guard let content = message.obj("content"), content.tdType == "messageDocument", let document = content.obj("document") else { continue }
                let name = document.str("file_name")
                guard name.hasPrefix("onda-sync") || name.hasPrefix("onda-img-") else { continue }
                let fileId = document.obj("document")?.int("id") ?? 0
                guard fileId != 0 else { continue }
                out.append(SyncFile(messageId: message.i64("id"), name: name, fileId: fileId, date: Int(message.i64("date"))))
            }
            let next = response["next_from_message_id"] != nil ? response.i64("next_from_message_id") : (messages.last?.i64("id") ?? 0)
            if next == 0 || next == from { break }
            from = next
        }
        return out
    }

    func downloadFileData(fileId: Int) async throws -> Data {
        let url = try await downloadFile(id: fileId, priority: 8, progress: nil)
        return try Data(contentsOf: url)
    }

    /// Sube un archivo como documento y espera a que Telegram termine. Devuelve el id final del mensaje.
    func sendDocument(path: String, caption: String, to chatId: Int64) async throws -> Int64 {
        let message = try await send([
            "@type": "sendMessage",
            "chat_id": chatId,
            "input_message_content": [
                "@type": "inputMessageDocument",
                "document": ["@type": "inputFileLocal", "path": path] as TDObject,
                "disable_content_type_detection": true,
                "caption": ["@type": "formattedText", "text": caption] as TDObject,
            ] as TDObject,
        ])
        let tempId = message.i64("id")
        if message.obj("sending_state") == nil { return tempId }
        if let early = sendResults.removeValue(forKey: tempId) { return try early.get() }
        return try await withCheckedThrowingContinuation { continuation in
            sendWaiters[tempId] = continuation
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 150_000_000_000)
                if let waiter = self.sendWaiters.removeValue(forKey: tempId) {
                    waiter.resume(throwing: TDError(code: 0, message: "Telegram tardó demasiado en subir el archivo."))
                }
            }
        }
    }

    private func finishSend(_ oldId: Int64, _ result: Result<Int64, Error>) {
        if let waiter = sendWaiters.removeValue(forKey: oldId) {
            waiter.resume(with: result)
        } else {
            sendResults[oldId] = result
            if sendResults.count > 40 { sendResults.removeAll() }
        }
    }

    func deleteMessages(chatId: Int64, ids: [Int64]) async throws {
        guard !ids.isEmpty else { return }
        _ = try await send(["@type": "deleteMessages", "chat_id": chatId, "message_ids": ids, "revoke": true])
    }

    private func fetchSongs(chatId: Int64, chatTitle: String, progress: (Int) -> Void) async throws -> [Song] {
        _ = try? await send(["@type": "openChat", "chat_id": chatId])
        defer {
            Task { _ = try? await self.send(["@type": "closeChat", "chat_id": chatId]) }
        }

        var found: [String: Song] = [:]
        var unsupportedSeen = Set<String>()
        for filter in ["searchMessagesFilterAudio", "searchMessagesFilterDocument"] {
            var fromMessageId: Int64 = 0
            var pages = 0
            while pages < 500 {
                pages += 1
                let response = try await send([
                    "@type": "searchChatMessages",
                    "chat_id": chatId,
                    "query": "",
                    "from_message_id": fromMessageId,
                    "offset": 0,
                    "limit": 100,
                    "filter": ["@type": filter] as TDObject,
                ])
                let messages = response["messages"] as? [TDObject] ?? []
                if messages.isEmpty { break }
                for message in messages {
                    switch Song.classify(message: message, chatId: chatId, chatTitle: chatTitle) {
                    case .song(let song):
                        found[song.id] = song
                    case .unsupported:
                        let key = "\(chatId)_\(message.i64("id"))"
                        if unsupportedSeen.insert(key).inserted { skippedUnsupported += 1 }
                    case .notAudio:
                        break
                    }
                }
                progress(found.count)

                if response["next_from_message_id"] != nil {
                    let next = response.i64("next_from_message_id")
                    if next == 0 || next == fromMessageId { break }
                    fromMessageId = next
                } else {
                    let lastId = messages.last?.i64("id") ?? 0
                    if lastId == 0 || lastId == fromMessageId { break }
                    fromMessageId = lastId
                }
            }
        }
        return found.values.sorted { $0.messageId > $1.messageId }
    }

    // MARK: - Descargas

    private func handleFileProgress(_ file: TDObject) {
        let id = file.int("id")
        guard let handler = progressHandlers[id] else { return }
        let total = max(file.i64("size"), file.i64("expected_size"))
        let done = file.obj("local")?.i64("downloaded_size") ?? 0
        if total > 0 {
            handler(min(1, Double(done) / Double(total)))
        }
    }

    /// Descarga (o toma de la caché de Telegram) el archivo de audio y devuelve su ruta local.
    func fetchAudioFile(for song: Song, priority: Int = 32, progress: ((Double) -> Void)? = nil) async throws -> URL {
        guard isReady else {
            throw TDError(code: 0, message: "Conecta tu cuenta de Telegram (pestaña Telegram) para reproducir canciones que aún no están descargadas.")
        }
        guard song.chatId != 0 else {
            throw TDError(code: 0, message: "El audio de esta canción todavía no está en tus chats de Telegram.")
        }
        guard NetworkMonitor.shared.canStream else {
            throw TDError(code: 0, message: NetworkMonitor.shared.blockedMessage)
        }
        do {
            return try await downloadFile(id: song.fileId, priority: priority, progress: progress)
        } catch {
            // El identificador del archivo pudo cambiar: se vuelve a pedir el mensaje.
            let message = try await send(["@type": "getMessage", "chat_id": song.chatId, "message_id": song.messageId])
            guard let fresh = Song.from(message: message, chatId: song.chatId, chatTitle: song.sourceTitle) else { throw error }
            LibraryStore.shared.updateFileIds(songId: song.id, fileId: fresh.fileId, thumbFileId: fresh.thumbFileId)
            return try await downloadFile(id: fresh.fileId, priority: priority, progress: progress)
        }
    }

    func cancelDownload(fileId: Int) {
        Task { _ = try? await send(["@type": "cancelDownloadFile", "file_id": fileId, "only_if_pending": false]) }
    }

    private func downloadFile(id: Int, priority: Int, progress: ((Double) -> Void)?) async throws -> URL {
        guard id != 0 else { throw TDError(code: 0, message: "Archivo no disponible") }
        if let progress { progressHandlers[id] = progress }
        defer { progressHandlers[id] = nil }
        let file = try await send([
            "@type": "downloadFile",
            "file_id": id,
            "priority": priority,
            "offset": 0,
            "limit": 0,
            "synchronous": true,
        ])
        let local = file.obj("local")
        let path = local?.str("path") ?? ""
        guard local?.bool("is_downloading_completed") == true, !path.isEmpty,
              FileManager.default.fileExists(atPath: path) else {
            throw TDError(code: 0, message: "No se pudo descargar el archivo desde Telegram.")
        }
        return URL(fileURLWithPath: path)
    }

    /// Descarga la portada pequeña que Telegram guarda junto al audio.
    func fetchCover(for song: Song, urgent: Bool = false) async -> UIImage? {
        // Si ya hay una guardada (suya o de su álbum), no se baja otra.
        if let stored = await CoverService.shared.reuseStored(song) { return stored }
        if let saved = await ArtworkCache.shared.load(song.id) { return saved }
        guard isReady, NetworkMonitor.shared.canStream, let thumbId = song.thumbFileId,
              urgent || !coverInFlight.contains(song.id), !coverFailed.contains(song.id) else { return nil }
        coverInFlight.insert(song.id)
        defer { coverInFlight.remove(song.id) }
        guard let url = try? await downloadFile(id: thumbId, priority: urgent ? 31 : 1, progress: nil),
              let data = try? Data(contentsOf: url),
              let image = UIImage(data: data) else {
            coverFailed.insert(song.id)
            return nil
        }
        ArtworkCache.shared.store(image, for: song.id)
        LibraryStore.shared.markHasCover(song.id)
        return image
    }

    // MARK: - Almacenamiento

    func telegramCacheSize() async -> Int64 {
        guard isReady, let stats = try? await send(["@type": "getStorageStatisticsFast"]) else {
            return Paths.directorySize(Paths.tdlibFiles)
        }
        return stats.i64("files_size")
    }

    func clearTelegramCache() async {
        guard isReady else { return }
        _ = try? await send([
            "@type": "optimizeStorage",
            "size": 0,
            "ttl": 0,
            "count": 0,
            "immunity_delay": 0,
            "return_deleted_file_statistics": false,
            "chat_limit": 0,
        ])
    }
}
