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
            }
        )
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
                Button("Cambiar api_id / api_hash") { telegram.resetCredentials() }
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            )
        )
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
                                Text("\(source.kind) · \(songCountText(counts[source.id] ?? 0))")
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
            } header: {
                Text("Chats con tu música")
            } footer: {
                Text("Toca un chat para abrirlo en Telegram. Se leen solo los audios: videos, fotos y otros archivos se ignoran.")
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

// MARK: - Selector de chats

struct ChatPickerView: View {
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var initialSources: Set<Int64> = []

    var body: some View {
        let chats = telegram.chats.filter { query.trimmed.isEmpty || $0.title.localizedStandardContains(query.trimmed) }
        NavigationStack {
            List(chats) { chat in
                Button {
                    store.toggleSource(chat)
                } label: {
                    HStack(spacing: 12) {
                        ChatAvatar(chatId: chat.id, title: chat.title, photoFileId: chat.photoFileId, miniThumb: chat.miniThumb, isSavedMessages: chat.isSavedMessages, size: 46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(chat.title)
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)
                            Text(chat.kind)
                                .font(.footnote)
                                .foregroundStyle(Color.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        SelectionCircle(selected: store.isSource(chat.id))
                    }
                }
            }
            .listStyle(.plain)
            .overlay {
                if telegram.isLoadingChats && telegram.chats.isEmpty {
                    ProgressView("Cargando tus chats…")
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar chat o canal")
            .navigationTitle("Elige tus chats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") {
                        let changed = Set(store.sources.map(\.id)) != initialSources
                        dismiss()
                        if changed { Task { await telegram.syncAll() } }
                    }
                    .fontWeight(.semibold)
                }
            }
            .refreshable { await telegram.loadChats() }
            .task {
                initialSources = Set(store.sources.map(\.id))
                if telegram.chats.isEmpty { await telegram.loadChats() }
            }
        }
    }
}
