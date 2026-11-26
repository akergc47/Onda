import SwiftUI

/// Pantalla de Telegram dentro de Configuración: inicio de sesión o cuenta conectada.
struct TelegramConnectionView: View {
    @EnvironmentObject private var telegram: TelegramService

    var body: some View {
        Group {
            switch telegram.authState {
            case .noCredentials:
                CredentialsForm()
            case .starting:
                ProgressView("Conectando con Telegram…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .waitPhone:
                PhoneForm()
            case .waitCode(let info):
                CodeForm(info: info)
            case .waitPassword(let hint):
                PasswordForm(hint: hint)
            case .waitEmail:
                EmailForm()
            case .waitEmailCode(let pattern):
                EmailCodeForm(pattern: pattern)
            case .waitQr(let link):
                QrLoginForm(link: link)
            case .ready:
                TelegramAccountView()
            case .loggingOut:
                ProgressView("Cerrando sesión…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .unsupported(let message):
                ContentUnavailableView {
                    Label("No se pudo iniciar sesión", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Intentar de nuevo") { telegram.restartLogin() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("Telegram")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Plantilla de los formularios de acceso

struct AuthScaffold<Fields: View>: View {
    let icon: String
    let title: String
    let message: String
    let buttonTitle: String
    let canSubmit: Bool
    let onSubmit: () -> Void
    @ViewBuilder let fields: () -> Fields
    var footer: AnyView? = nil

    @EnvironmentObject private var telegram: TelegramService

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                ZStack {
                    Circle()
                        .fill(Theme.accentGradient)
                        .frame(width: 88, height: 88)
                        .shadow(color: Theme.accent.opacity(0.4), radius: 14, y: 6)
                    Image(systemName: icon)
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundStyle(Color.white)
                }
                .padding(.top, 24)

                VStack(spacing: 8) {
                    Text(title)
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                }

                VStack(spacing: 12) {
                    fields()
                }

                if let error = telegram.errorMessage {
                    Label(error, systemImage: "exclamationmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(Color.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button {
                    onSubmit()
                } label: {
                    HStack(spacing: 8) {
                        if telegram.isBusy {
                            ProgressView().tint(Color.white)
                        }
                        Text(buttonTitle)
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!canSubmit || telegram.isBusy)
                .opacity(canSubmit ? 1 : 0.5)

                if let footer { footer }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

struct InputField: View {
    let placeholder: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var contentType: UITextContentType? = nil
    var secure = false

    var body: some View {
        Group {
            if secure {
                SecureField(placeholder, text: $text)
            } else {
                TextField(placeholder, text: $text)
                    .keyboardType(keyboard)
            }
        }
        .textContentType(contentType)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .font(.title3)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Paso 1: claves de my.telegram.org

struct CredentialsForm: View {
    @EnvironmentObject private var telegram: TelegramService
    @State private var apiId = ""
    @State private var apiHash = ""

    var body: some View {
        AuthScaffold(
            icon: "key.fill",
            title: "Conecta tu Telegram",
            message: "Telegram pide que cada app tenga su propia clave. Es gratis y se crea en 2 minutos. Tus claves solo se guardan en este iPhone.",
            buttonTitle: "Continuar",
            canSubmit: Int(apiId.trimmed) != nil && apiHash.trimmed.count >= 10,
            onSubmit: { telegram.saveCredentials(apiId: Int(apiId.trimmed) ?? 0, apiHash: apiHash) },
            fields: {
                VStack(alignment: .leading, spacing: 10) {
                    instruction(1, "Abre my.telegram.org e inicia sesión con tu número.")
                    instruction(2, "Entra a «API development tools».")
                    instruction(3, "Crea una app (cualquier nombre, por ejemplo «Onda»).")
                    instruction(4, "Copia el api_id y el api_hash aquí abajo.")
                    Link(destination: URL(string: "https://my.telegram.org/apps")!) {
                        Label("Abrir my.telegram.org", systemImage: "safari")
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(.top, 4)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                InputField(placeholder: "api_id (solo números)", text: $apiId, keyboard: .numberPad)
                InputField(placeholder: "api_hash", text: $apiHash, keyboard: .asciiCapable)
                Button {
                    pasteKey()
                } label: {
                    Label("Pegar mi clave de Onda (de otro dispositivo)", systemImage: "doc.on.clipboard")
                        .font(.subheadline.weight(.semibold))
                }
            }
        )
    }

    /// La «clave de Onda» trae el api_id y el api_hash juntos.
    private func pasteKey() {
        let text = UIPasteboard.general.string ?? ""
        guard let regex = try? NSRegularExpression(pattern: "(\\d{4,12})\\D+([a-fA-F0-9]{32})"),
              let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else {
            AppState.shared.showToast("No hay una clave de Onda copiada. En tu otro iPhone: Configuración › Sincronización › Copiar mi clave.", isError: true)
            return
        }
        apiId = (text as NSString).substring(with: match.range(at: 1))
        apiHash = (text as NSString).substring(with: match.range(at: 2))
    }

    private func instruction(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.caption.bold())
                .foregroundStyle(Color.white)
                .frame(width: 22, height: 22)
                .background(Theme.accent, in: Circle())
            Text(text).font(.subheadline)
        }
    }
}

// MARK: - Paso 2: número

struct PhoneForm: View {
    @EnvironmentObject private var telegram: TelegramService
    @State private var phone = "+52 "

    var body: some View {
        AuthScaffold(
            icon: "phone.fill",
            title: "Tu número de Telegram",
            message: "Escribe el número con el que usas Telegram, con código de país.",
            buttonTitle: "Enviar código",
            canSubmit: phone.filter(\.isNumber).count >= 8,
            onSubmit: { telegram.submitPhone(phone) },
            fields: {
                InputField(placeholder: "+52 844 123 4567", text: $phone, keyboard: .phonePad, contentType: .telephoneNumber)
            },
            footer: AnyView(
                VStack(spacing: 12) {
                    Button {
                        telegram.requestQrLogin()
                    } label: {
                        Label("Mejor entrar con código QR", systemImage: "qrcode")
                            .font(.subheadline.weight(.semibold))
                    }
                    .disabled(telegram.isBusy)
                    Button("Cambiar api_id / api_hash") { telegram.resetCredentials() }
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
            )
        )
    }
}

// MARK: - Entrar con código QR

struct QrLoginForm: View {
    let link: String
    @EnvironmentObject private var telegram: TelegramService

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text("Escanea para entrar").font(.title2.bold())
                Text("Sin código por SMS: apruebas la entrada desde otro teléfono donde ya tienes tu cuenta.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                    .multilineTextAlignment(.center)
                Group {
                    if link.isEmpty {
                        ProgressView()
                    } else {
                        QRCodeImage(text: link)
                    }
                }
                .frame(width: 230, height: 230)
                .padding(14)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Text("En la app de Telegram de tu otro teléfono: Ajustes › Dispositivos › Vincular dispositivo de escritorio, y apunta la cámara a este código. El código se renueva solo.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .multilineTextAlignment(.center)
                if let error = telegram.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(Color.red).multilineTextAlignment(.center)
                }
                Button("Mejor usar mi número de teléfono") { telegram.restartLogin() }
                    .font(.subheadline.weight(.semibold))
            }
            .padding(24)
        }
    }
}

// MARK: - Paso 3: código

struct CodeForm: View {
    let info: String
    @EnvironmentObject private var telegram: TelegramService
    @State private var code = ""

    var body: some View {
        AuthScaffold(
            icon: "ellipsis.message.fill",
            title: "Escribe el código",
            message: info,
            buttonTitle: "Verificar",
            canSubmit: code.trimmed.count >= 4,
            onSubmit: { telegram.submitCode(code) },
            fields: {
                InputField(placeholder: "Código", text: $code, keyboard: .numberPad, contentType: .oneTimeCode)
                    .multilineTextAlignment(.center)
            },
            footer: AnyView(
                HStack(spacing: 24) {
                    Button("Reenviar código") { telegram.resendCode() }
                    Button("Cambiar número") { telegram.restartLogin() }
                }
                .font(.footnote)
                .foregroundStyle(Color.secondary)
            )
        )
        .onChange(of: code) { _, newValue in
            if newValue.count == 5, newValue.allSatisfy(\.isNumber), !telegram.isBusy {
                telegram.submitCode(newValue)
            }
        }
    }
}

// MARK: - Paso 4: verificación en dos pasos

struct PasswordForm: View {
    let hint: String
    @EnvironmentObject private var telegram: TelegramService
    @State private var password = ""

    var body: some View {
        AuthScaffold(
            icon: "lock.fill",
            title: "Verificación en dos pasos",
            message: hint.isEmpty ? "Tu cuenta tiene contraseña adicional. Escríbela para continuar." : "Pista: \(hint)",
            buttonTitle: "Entrar",
            canSubmit: !password.isEmpty,
            onSubmit: { telegram.submitPassword(password) },
            fields: {
                InputField(placeholder: "Contraseña", text: $password, contentType: .password, secure: true)
            },
            footer: AnyView(
                Button("Cambiar número") { telegram.restartLogin() }
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            )
        )
    }
}

struct EmailForm: View {
    @EnvironmentObject private var telegram: TelegramService
    @State private var email = ""

    var body: some View {
        AuthScaffold(
            icon: "envelope.fill",
            title: "Correo de acceso",
            message: "Telegram pide un correo para enviar códigos de acceso.",
            buttonTitle: "Continuar",
            canSubmit: email.contains("@") && email.contains("."),
            onSubmit: { telegram.submitEmail(email) },
            fields: {
                InputField(placeholder: "tucorreo@ejemplo.com", text: $email, keyboard: .emailAddress, contentType: .emailAddress)
            }
        )
    }
}

struct EmailCodeForm: View {
    let pattern: String
    @EnvironmentObject private var telegram: TelegramService
    @State private var code = ""

    var body: some View {
        AuthScaffold(
            icon: "envelope.badge.fill",
            title: "Código del correo",
            message: pattern.isEmpty ? "Revisa tu correo y escribe el código." : "Enviamos un código a \(pattern).",
            buttonTitle: "Verificar",
            canSubmit: code.trimmed.count >= 4,
            onSubmit: { telegram.submitEmailCode(code) },
            fields: {
                InputField(placeholder: "Código", text: $code, keyboard: .numberPad, contentType: .oneTimeCode)
            }
        )
    }
}

// MARK: - Cuenta conectada

struct TelegramAccountView: View {
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.openURL) private var openURL
    @AppStorage(Pref.autoSync) private var autoSync = true
    @State private var showPicker = false
    @State private var confirmLogout = false
    @State private var cacheSize: Int64 = 0
    @State private var sourceToRemove: SourceChat? = nil
    @State private var openingChat: Int64? = nil

    var body: some View {
        let counts = store.countBySource()
        List {
            Section {
                HStack(spacing: 14) {
                    ProfileAvatar(size: 58)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(telegram.userName.isEmpty ? "Cuenta de Telegram" : telegram.userName)
                            .font(.title3.bold())
                        Text(telegram.userUsername.isEmpty ? telegram.userPhone : "@\(telegram.userUsername) · \(telegram.userPhone)")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                    }
                    Spacer()
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(Color.green)
                        .font(.title3)
                }
                .padding(.vertical, 4)
            }

            Section {
                ForEach(store.sources) { source in
                    Button {
                        open(source)
                    } label: {
                        HStack(spacing: 12) {
                            ChatAvatar(chatId: source.id, title: source.title, photoFileId: source.photoFileId, isSavedMessages: source.isSavedMessages ?? (source.title == "Mensajes guardados"), size: 42)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.title)
                                    .foregroundStyle(Color.primary)
                                    .lineLimit(1)
                                Text("\(source.kind) · \(songCountText(counts[source.id] ?? 0))\(store.sources.count > 1 && store.defaultChat?.id == source.id ? " · Predeterminado" : "")")
                                    .font(.footnote)
                                    .foregroundStyle(Color.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if openingChat == source.id {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.up.forward.app")
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                    }
                    .contextMenu {
                        Button {
                            open(source)
                        } label: {
                            Label("Abrir en Telegram", systemImage: "paperplane")
                        }
                        if store.sources.count > 1 && store.defaultChat?.id != source.id {
                            Button {
                                store.setDefaultChat(source.id)
                                AppState.shared.showToast("«\(source.title)» es ahora tu chat predeterminado")
                            } label: {
                                Label("Usar como chat predeterminado", systemImage: "star")
                            }
                        }
                        Button(role: .destructive) {
                            sourceToRemove = source
                        } label: {
                            Label("Quitar de Onda", systemImage: "trash")
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            sourceToRemove = source
                        } label: {
                            Label("Quitar", systemImage: "trash")
                        }
                    }
                }
                Button {
                    showPicker = true
                } label: {
                    Label(store.sources.isEmpty ? "Elegir chat de música" : "Agregar otro chat", systemImage: "plus.circle.fill")
                        .foregroundStyle(Theme.accent)
                }
                if store.sources.count > 1 {
                    Picker(selection: Binding(
                        get: { store.defaultChat?.id ?? 0 },
                        set: { if $0 != 0 { store.setDefaultChat($0) } }
                    )) {
                        if store.defaultChat == nil { Text("Elegir…").tag(Int64(0)) }
                        ForEach(store.sources) { source in Text(source.title).tag(source.id) }
                    } label: {
                        Label("Chat predeterminado", systemImage: "star")
                    }
                }
            } header: {
                Text("Chats con tu música")
            } footer: {
                Text("Toca un chat para abrirlo en Telegram. Se leen solo los audios. «Agregar a biblioteca» manda los enlaces al chat predeterminado.")
            }

            Section {
                Button {
                    Task { await telegram.syncAll() }
                } label: {
                    HStack {
                        Label("Sincronizar ahora", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if telegram.isSyncing { ProgressView() }
                    }
                }
                .disabled(telegram.isSyncing || store.sources.isEmpty)

                if !telegram.syncStatus.isEmpty {
                    Text(telegram.syncStatus)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
                if let last = telegram.lastSync {
                    Text("Última sincronización: \(last.formatted(.relative(presentation: .named)))")
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
                Toggle(isOn: $autoSync) {
                    Label("Sincronizar al abrir la app", systemImage: "bolt.horizontal.circle")
                }
                .tint(Theme.accent)
                Button {
                    store.downloadAll()
                } label: {
                    Label("Descargar todo para escuchar sin conexión", systemImage: "arrow.down.circle")
                }
                .disabled(store.library.isEmpty)
            } header: {
                Text("Sincronización")
            }

            Section {
                HStack {
                    Label("Caché de Telegram", systemImage: "internaldrive")
                    Spacer()
                    Text(formatBytes(cacheSize)).foregroundStyle(Color.secondary)
                }
                Button("Vaciar caché de Telegram") {
                    Task {
                        await telegram.clearTelegramCache()
                        cacheSize = await telegram.telegramCacheSize()
                        AppState.shared.showToast("Caché vaciada")
                    }
                }
            } header: {
                Text("Almacenamiento")
            } footer: {
                Text("La caché guarda temporalmente lo que escuchas sin descargar. Vaciarla no borra tus descargas.")
            }

            Section {
                Button("Cambiar api_id / api_hash") { telegram.resetCredentials() }
                Button("Cerrar sesión de Telegram", role: .destructive) {
                    confirmLogout = true
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await telegram.syncAll() }
        .task { cacheSize = await telegram.telegramCacheSize() }
        .sheet(isPresented: $showPicker) {
            ChatPickerView().withAppEnvironment()
        }
        .confirmationDialog("¿Cerrar sesión?", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("Cerrar sesión", role: .destructive) { telegram.logOut() }
        } message: {
            Text("Tus descargas y playlists se quedan en el iPhone.")
        }
        .confirmationDialog(
            "¿Quitar «\(sourceToRemove?.title ?? "")»?",
            isPresented: Binding(get: { sourceToRemove != nil }, set: { if !$0 { sourceToRemove = nil } }),
            titleVisibility: .visible
        ) {
            Button("Quitar chat y sus canciones no descargadas", role: .destructive) {
                if let source = sourceToRemove { store.removeSource(source.id, removeSongs: true) }
                sourceToRemove = nil
            }
            Button("Quitar solo el chat") {
                if let source = sourceToRemove { store.removeSource(source.id, removeSongs: false) }
                sourceToRemove = nil
            }
        }
    }

    private func open(_ source: SourceChat) {
        openingChat = source.id
        Task {
            let url = await telegram.chatLink(for: source.id) ?? URL(string: "tg://")
            openingChat = nil
            if let url {
                openURL(url) { accepted in
                    if !accepted { AppState.shared.showToast("Instala o abre la app de Telegram para ver este chat", isError: true) }
                }
            }
        }
    }
}

// MARK: - Agregar chat (sin mostrar toda tu lista de chats)

struct ChatPickerView: View {
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [TGChat] = []
    @State private var searching = false
    @State private var searched = ""
    @State private var saved: TGChat?
    @State private var initialSources: Set<Int64> = []
    @State private var askDefault = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Por privacidad no se muestra tu lista de chats. Escribe el nombre del chat, grupo o canal donde guardas tu música, o su @usuario o enlace t.me.")
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
                if query.trimmed.count >= 2 {
                    Section("Resultados") {
                        if searching && results.isEmpty {
                            ProgressView().frame(maxWidth: .infinity)
                        } else if results.isEmpty && searched == query.trimmed {
                            Text("No se encontró «\(query.trimmed)». Revisa el nombre o pega el enlace t.me del canal o grupo.")
                                .font(.footnote)
                                .foregroundStyle(Color.secondary)
                        }
                        ForEach(results) { chat in row(chat) }
                    }
                }
                if !store.sources.isEmpty {
                    Section("Ya agregados") {
                        ForEach(store.sources) { source in
                            row(TGChat(id: source.id, title: source.title, kind: source.kind, miniThumb: nil, isSavedMessages: source.isSavedMessages ?? false, photoFileId: source.photoFileId))
                        }
                    }
                }
                if let saved, !store.isSource(saved.id) {
                    Section("Sugerido") { row(saved) }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Nombre, @usuario o t.me/…")
            .task(id: query) {
                let q = query.trimmed
                guard q.count >= 2 else {
                    results = []
                    searched = ""
                    searching = false
                    return
                }
                try? await Task.sleep(nanoseconds: 400_000_000)
                if Task.isCancelled { return }
                searching = true
                let found = await telegram.findChats(q)
                if Task.isCancelled { return }
                results = found
                searched = q
                searching = false
            }
            .navigationTitle("Agregar chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { finish() }.fontWeight(.semibold)
                }
            }
            .task {
                initialSources = Set(store.sources.map(\.id))
                saved = await telegram.savedMessagesChat()
            }
            .defaultChatDialog(isPresented: $askDefault) { _ in close() }
        }
    }

    private func row(_ chat: TGChat) -> some View {
        Button {
            store.toggleSource(chat)
        } label: {
            HStack(spacing: 12) {
                ChatAvatar(chatId: chat.id, title: chat.title, photoFileId: chat.photoFileId, miniThumb: chat.miniThumb, isSavedMessages: chat.isSavedMessages, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(chat.title).foregroundStyle(Color.primary).lineLimit(1)
                    Text(chat.kind).font(.footnote).foregroundStyle(Color.secondary).lineLimit(1)
                }
                Spacer()
                SelectionCircle(selected: store.isSource(chat.id))
            }
        }
    }

    private func finish() {
        if store.needsDefaultChoice {
            askDefault = true
        } else {
            close()
        }
    }

    private func close() {
        let changed = Set(store.sources.map(\.id)) != initialSources
        dismiss()
        if changed { Task { await telegram.syncAll() } }
    }
}
