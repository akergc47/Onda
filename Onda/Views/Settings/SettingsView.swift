import SwiftUI
import PhotosUI

/// Pestaña Configuración: cuenta, Telegram, reproducción, letras, biblioteca, apariencia, YouTube y almacenamiento.
struct SettingsView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var player: AudioPlayer
    @ObservedObject private var profile = ProfileStore.shared
    @ObservedObject private var youtube = YouTubeService.shared
    @ObservedObject private var lyrics = LyricsStore.shared
    @ObservedObject private var sync = SyncService.shared
    @AppStorage(DiscoverService.linkPref) private var linkKind = DiscoverService.LinkKind.deezer.rawValue

    @AppStorage(Pref.saveOnPlay) private var saveOnPlay = false
    @AppStorage(Pref.favoritesAutoDownload) private var favoritesAutoDownload = true
    @AppStorage(Pref.showLyrics) private var showLyrics = true
    @AppStorage(Pref.lyricsWithDownloads) private var lyricsWithDownloads = true
    @AppStorage(Pref.compact) private var compact = false
    @AppStorage(Pref.headphoneVolumeOn) private var headphoneVolumeOn = true
    @AppStorage(Pref.headphoneVolumeLevel) private var headphoneVolumeLevel = 0.3
    @AppStorage(Pref.headphoneAutoplay) private var headphoneAutoplay = true
    @ObservedObject private var network = NetworkMonitor.shared

    @State private var photoItem: PhotosPickerItem? = nil
    @State private var confirmResetStats = false
    @State private var lightening = false

    var body: some View {
        NavigationStack(path: $app.settingsPath) {
            List {
                profileSection

                Section("Telegram") {
                    NavigationLink(value: SettingsRoute.telegram) {
                        SettingsLabel(title: "Telegram", icon: "paperplane.fill", color: Color(red: 0.16, green: 0.58, blue: 0.93), detail: telegramStatus)
                    }
                    NavigationLink(value: SettingsRoute.sync) {
                        SettingsLabel(title: "Sincronización", icon: "laptopcomputer.and.iphone", color: Color.indigo, detail: syncStatus)
                    }
                }

                Section {
                    if store.sources.count > 1 {
                        Picker(selection: Binding(
                            get: { store.defaultChat?.id ?? 0 },
                            set: { if $0 != 0 { store.setDefaultChat($0) } }
                        )) {
                            if store.defaultChat == nil { Text("Elegir…").tag(Int64(0)) }
                            ForEach(store.sources) { source in Text(source.title).tag(source.id) }
                        } label: {
                            SettingsLabel(title: "Chat predeterminado", icon: "star.fill", color: Color(red: 0.16, green: 0.67, blue: 0.93))
                        }
                    } else {
                        NavigationLink(value: SettingsRoute.telegram) {
                            SettingsLabel(title: "Chat predeterminado", icon: "star.fill", color: Color(red: 0.16, green: 0.67, blue: 0.93), detail: store.sources.first?.title ?? "Sin chats")
                        }
                    }
                    Picker(selection: $linkKind) {
                        ForEach(DiscoverService.LinkKind.allCases) { kind in Text(kind.label).tag(kind.rawValue) }
                    } label: {
                        SettingsLabel(title: "Tipo de enlace", icon: "link", color: Color.teal)
                    }
                } header: {
                    Text("Agregar a biblioteca")
                } footer: {
                    Text("Todo lo que agregues a tu biblioteca se manda solo a este chat, y 3 segundos después del último envío la biblioteca se actualiza. Cuando el audio llega ahí, la canción aparece en Onda. Para YouTube, con tu clave se manda el video exacto.")
                }

                Section {
                    Toggle(isOn: $store.hideDuplicates) {
                        SettingsLabel(title: "No repetir canciones duplicadas", icon: "square.on.square", color: Color.indigo)
                    }
                    Toggle(isOn: $saveOnPlay) {
                        SettingsLabel(title: "Guardar sin conexión al reproducir", icon: "arrow.down.to.line", color: Color.green)
                    }
                    Toggle(isOn: $favoritesAutoDownload) {
                        SettingsLabel(title: "Descargar favoritas automáticamente", icon: "heart.fill", color: Theme.accent)
                    }
                    NavigationLink(value: SettingsRoute.equalizer) {
                        SettingsLabel(title: "Ecualizador", icon: "slider.vertical.3", color: Color.pink, detail: equalizerStatus)
                    }
                    Toggle(isOn: $headphoneVolumeOn) {
                        SettingsLabel(title: "Volumen al conectar audífonos", icon: "headphones", color: Color.orange)
                    }
                    if headphoneVolumeOn {
                        Picker(selection: $headphoneVolumeLevel) {
                            ForEach(HeadphoneVolume.levels, id: \.self) { level in
                                Text("\(Int((level * 100).rounded())) %").tag(level)
                            }
                        } label: {
                            SettingsLabel(title: "Nivel de volumen", icon: "speaker.wave.1.fill", color: Color.orange)
                        }
                    }
                    Toggle(isOn: $headphoneAutoplay) {
                        SettingsLabel(title: "Reproducir al conectar audífonos", icon: "play.circle.fill", color: Color.orange)
                    }
                } header: {
                    Text("Reproducción")
                } footer: {
                    Text("Si una canción está en varios chats (o repetida en el mismo), solo se muestra y se reproduce una vez. Al conectar audífonos, bocinas, el auto u otro dispositivo Bluetooth, el volumen se pone en el nivel que elijas y la música empieza sola (si Onda está abierta o en segundo plano; si iOS la cerró, ábrela).")
                }

                Section {
                    Toggle(isOn: $network.allowCellular) {
                        SettingsLabel(title: "Usar datos móviles", icon: "antenna.radiowaves.left.and.right", color: Color.green)
                    }
                    HStack {
                        SettingsLabel(title: "Conexión ahora", icon: network.kind == .none ? "wifi.slash" : (network.kind == .wifi ? "wifi" : "cellularbars"), color: Color.blue)
                        Spacer()
                        Text(network.statusText).foregroundStyle(Color.secondary)
                    }
                } header: {
                    Text("Datos móviles")
                } footer: {
                    Text("Apagado, Onda solo usa internet con Wi‑Fi para no gastar tus datos: sin Wi‑Fi puedes escuchar tus descargas, las canciones no descargadas se ven en gris y las descargas pendientes siguen cuando vuelves al Wi‑Fi.")
                }

                Section("Letras") {
                    Toggle(isOn: $showLyrics) {
                        SettingsLabel(title: "Mostrar letras en el reproductor", icon: "quote.bubble.fill", color: Color.purple)
                    }
                    Toggle(isOn: $lyricsWithDownloads) {
                        SettingsLabel(title: "Guardar letras con las descargas", icon: "text.badge.checkmark", color: Color.teal)
                    }
                    NavigationLink(value: SettingsRoute.lyrics) {
                        SettingsLabel(title: "Administrar letras", icon: "trash.fill", color: Color.gray, detail: "\(lyrics.storedIds.count)")
                    }
                }

                Section("Biblioteca") {
                    NavigationLink {
                        ChatDuplicatesView()
                    } label: {
                        SettingsLabel(title: "Repetidos en el chat de Telegram", icon: "paperplane.fill", color: Color.blue)
                    }
                    NavigationLink(value: SettingsRoute.duplicates) {
                        SettingsLabel(title: "Buscar canciones duplicadas", icon: "doc.on.doc.fill", color: Color.orange, detail: store.duplicateGroups.isEmpty ? "Ninguna" : "\(store.duplicateGroups.count)")
                    }
                    NavigationLink(value: SettingsRoute.covers) {
                        SettingsLabel(title: "Portadas", icon: "photo.fill", color: Color.orange, detail: "Buena calidad y poco peso")
                    }
                    NavigationLink(value: SettingsRoute.removed) {
                        SettingsLabel(title: "Canciones quitadas", icon: "arrow.uturn.backward.circle.fill", color: Color.brown, detail: store.excluded.isEmpty ? nil : "\(store.excluded.count)")
                    }
                    Button(role: .destructive) {
                        confirmResetStats = true
                    } label: {
                        SettingsLabel(title: "Reiniciar estadísticas de reproducción", icon: "chart.bar.xaxis", color: Color.red)
                    }
                }

                Section("Apariencia") {
                    Toggle(isOn: $compact) {
                        SettingsLabel(title: "Modo compacto", icon: "rectangle.compress.vertical", color: Color.cyan)
                    }
                    NavigationLink(value: SettingsRoute.appearance) {
                        SettingsLabel(title: "Tema, letra y columnas", icon: "textformat.size", color: Color.blue)
                    }
                }

                Section("YouTube") {
                    NavigationLink(value: SettingsRoute.youtube) {
                        SettingsLabel(title: "Búsqueda en YouTube", icon: "play.rectangle.fill", color: Color.red, detail: youtube.hasKey ? "Lista" : "Sin clave")
                    }
                }

                Section {
                    NavigationLink(value: SettingsRoute.storage) {
                        SettingsLabel(title: "Almacenamiento", icon: "internaldrive.fill", color: Color.gray)
                    }
                    NavigationLink(value: SettingsRoute.downloads) {
                        SettingsLabel(title: "Administrar descargas", icon: "arrow.down.circle.fill", color: Color.green, detail: "\(store.downloadedSongs.count)")
                    }
                    Button {
                        lighten()
                    } label: {
                        HStack {
                            SettingsLabel(title: "Aligerar la app", icon: "leaf.fill", color: Color.mint)
                            if lightening { ProgressView() }
                        }
                    }
                    .disabled(lightening)
                } header: {
                    Text("Almacenamiento")
                } footer: {
                    Text("«Aligerar» vacía la caché de Telegram, borra portadas que ya no usas y letras de canciones que no están descargadas. No borra tus descargas ni tus playlists.")
                }

                Section {
                    HStack {
                        Text("Versión")
                        Spacer()
                        Text("1.1").foregroundStyle(Color.secondary)
                    }
                } footer: {
                    Text("Onda usa TDLib (la librería oficial de Telegram), letras de LRCLIB y la API oficial de YouTube.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Configuración")
            .navigationDestination(for: SettingsRoute.self) { route in
                destination(route)
            }
            .confirmationDialog("¿Reiniciar estadísticas?", isPresented: $confirmResetStats, titleVisibility: .visible) {
                Button("Reiniciar", role: .destructive) {
                    store.resetPlayStats()
                    AppState.shared.showToast("Estadísticas reiniciadas")
                }
            } message: {
                Text("Se borran los conteos de reproducciones e historial. Tus canciones y playlists no cambian.")
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        profile.setCustomPhoto(image)
                        AppState.shared.showToast("Foto de perfil actualizada")
                    }
                    photoItem = nil
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerBar() }
    }

    // MARK: - Perfil

    private var profileSection: some View {
        Section {
            HStack(spacing: 16) {
                ProfileAvatar(size: 66)
                VStack(alignment: .leading, spacing: 4) {
                    Text(telegram.userName.isEmpty ? "Tu perfil" : telegram.userName)
                        .font(.title3.bold())
                    Text(profileStatus)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
            }
            .padding(.vertical, 4)

            PhotosPicker(selection: $photoItem, matching: .images) {
                Label("Subir foto de perfil", systemImage: "photo.on.rectangle")
            }
            if profile.hasCustom && profile.hasTelegram {
                if profile.usesCustom {
                    Button {
                        profile.useTelegramPhoto()
                    } label: {
                        Label("Usar mi foto de Telegram", systemImage: "paperplane")
                    }
                } else {
                    Button {
                        profile.useCustomPhoto()
                    } label: {
                        Label("Usar la foto que subí", systemImage: "person.crop.circle")
                    }
                }
            }
            if profile.hasCustom {
                Button(role: .destructive) {
                    profile.removeCustomPhoto()
                } label: {
                    Label("Quitar la foto que subí", systemImage: "trash")
                }
            }
        }
    }

    private var profileStatus: String {
        if profile.usesCustom && profile.hasCustom { return "Foto subida por ti" }
        if profile.hasTelegram { return "Foto de Telegram · se actualiza sola" }
        return telegram.isReady ? "Sin foto en Telegram" : "Conecta Telegram o sube una foto"
    }

    private var telegramStatus: String {
        switch telegram.authState {
        case .ready: return telegram.isSyncing ? "Sincronizando…" : "Conectado"
        case .noCredentials: return "Sin conectar"
        case .starting, .loggingOut: return "…"
        default: return "Iniciar sesión"
        }
    }

    private var equalizerStatus: String {
        guard player.eqEnabled else { return "Apagado" }
        guard let id = player.eqPresetId else { return "Personalizado" }
        return player.allPresets.first { $0.id == id }?.name ?? "Personalizado"
    }

    private func lighten() {
        lightening = true
        Task {
            let freed = await store.lighten()
            lightening = false
            AppState.shared.showToast(freed > 0 ? "Se liberaron \(formatBytes(freed))" : "La app ya estaba ligera")
        }
    }

    @ViewBuilder
    private func destination(_ route: SettingsRoute) -> some View {
        switch route {
        case .telegram:
            TelegramConnectionView()
        case .equalizer:
            EqualizerPanel()
        case .lyrics:
            ManageContentView(kind: .lyrics)
        case .storage:
            StorageView()
        case .downloads:
            ManageContentView(kind: .downloads)
        case .duplicates:
            DuplicatesView()
        case .removed:
            RemovedSongsView()
        case .youtube:
            YouTubeSettingsView()
        case .appearance:
            AppearanceSettingsView()
        case .sync:
            SyncView()
        case .covers:
            CoversView()
        }
    }

    private var syncStatus: String {
        guard sync.enabled else { return "Apagada" }
        if sync.isSyncing { return "…" }
        guard telegram.isReady else { return "Sin conectar" }
        return sync.lastSync == nil ? "Activa" : "Al día"
    }
}

/// Fila de ajuste con ícono de color (estilo Configuración de iPhone).
struct SettingsLabel: View {
    let title: String
    let icon: String
    let color: Color
    var detail: String? = nil

    @Environment(\.compactUI) private var compact

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: compact ? 13 : 15, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: compact ? 26 : 30, height: compact ? 26 : 30)
                .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title)
                .foregroundStyle(Color.primary)
            if let detail {
                Spacer(minLength: 4)
                Text(detail)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Apariencia

struct AppearanceSettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @AppStorage(Pref.theme) private var theme = 0
    @AppStorage(Pref.compact) private var compact = false
    @AppStorage(Pref.textSize) private var textSize = 3
    @AppStorage(Pref.recentColumns) private var columns = 2

    var body: some View {
        Form {
            Section("Tema") {
                Picker("Tema", selection: $theme) {
                    Text("Sistema").tag(0)
                    Text("Oscuro").tag(1)
                    Text("Claro").tag(2)
                }
                .pickerStyle(.segmented)
            }

            Section {
                Toggle("Modo compacto", isOn: $compact)
                    .tint(Theme.accent)
            } footer: {
                Text("Menús, filas, portadas y textos más pequeños para ver más música en pantalla.")
            }

            Section {
                HStack(spacing: 12) {
                    Text("A").font(.footnote)
                    Slider(
                        value: Binding(get: { Double(textSize) }, set: { textSize = Int($0.rounded()) }),
                        in: 0...4,
                        step: 1
                    )
                    .tint(Theme.accent)
                    Text("A").font(.title2)
                }
                Text(TextSizeOption.labels[min(max(textSize, 0), TextSizeOption.labels.count - 1)])
                    .foregroundStyle(Color.secondary)
            } header: {
                Text("Tamaño de letra")
            }

            Section {
                Picker("Columnas", selection: $columns) {
                    Text("2").tag(2)
                    Text("3").tag(3)
                    Text("4").tag(4)
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Columnas en «Agregadas recientemente»")
            } footer: {
                Text("También puedes pellizcar la cuadrícula en Biblioteca: hacia fuera para acercar (2 columnas) y hacia dentro para alejar (4 columnas).")
            }

            if let sample = store.library.first {
                Section("Vista previa") {
                    SongRow(song: sample)
                }
            }
        }
        .navigationTitle("Apariencia")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - YouTube

struct YouTubeSettingsView: View {
    @ObservedObject private var youtube = YouTubeService.shared
    @AppStorage(Pref.ytRegion) private var region = "MX"
    @State private var testing = false
    @State private var testResult: String? = nil

    private let regions: [(String, String)] = [
        ("MX", "México"), ("US", "Estados Unidos"), ("ES", "España"), ("AR", "Argentina"),
        ("CO", "Colombia"), ("CL", "Chile"), ("PE", "Perú"), ("VE", "Venezuela"),
    ]

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("La búsqueda usa la API oficial de YouTube. Es gratis y necesitas una clave:")
                    Text("1. Entra a Google Cloud Console con tu cuenta de Google.")
                    Text("2. Crea un proyecto y activa «YouTube Data API v3».")
                    Text("3. En «Credenciales» crea una «Clave de API» y pégala aquí.")
                }
                .font(.subheadline)
                Link(destination: URL(string: "https://console.cloud.google.com/apis/library/youtube.googleapis.com")!) {
                    Label("Abrir Google Cloud Console", systemImage: "safari")
                }
            }

            Section {
                TextField("AIza…", text: $youtube.apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                Button {
                    test()
                } label: {
                    HStack {
                        Text("Probar clave")
                        Spacer()
                        if testing { ProgressView() }
                    }
                }
                .disabled(!youtube.hasKey || testing)
                if let testResult {
                    Text(testResult)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
            } header: {
                Text("Clave de API")
            } footer: {
                Text("Tu clave solo se guarda en este iPhone. Cada búsqueda gasta parte de la cuota diaria gratuita; las recomendaciones se guardan 12 horas para ahorrarla.")
            }

            Section("País para tendencias") {
                Picker("País", selection: $region) {
                    ForEach(regions.indices, id: \.self) { i in
                        Text(regions[i].1).tag(regions[i].0)
                    }
                }
            }
        }
        .navigationTitle("YouTube")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func test() {
        testing = true
        testResult = nil
        Task {
            do {
                let results = try await youtube.search("música")
                testResult = "✅ La clave funciona (\(results.count) resultados)."
            } catch {
                testResult = "⚠️ \(error.localizedDescription)"
            }
            testing = false
        }
    }
}
