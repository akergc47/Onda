import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

// MARK: - Sincronización

/// Configuración › Sincronización: los mismos datos en tu iPhone, tu PC y tu Android.
struct SyncView: View {
    @ObservedObject private var sync = SyncService.shared
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var store: LibraryStore
    @State private var showLink = false

    private var statusText: String {
        if !telegram.isReady { return "Conecta Telegram para sincronizar" }
        if sync.isSyncing { return "Sincronizando…" }
        if let error = sync.lastError { return "No se pudo sincronizar: \(error)" }
        guard let last = sync.lastSync else { return "Todavía no se sincroniza" }
        return "Última sincronización: \(last.formatted(.relative(presentation: .named)))"
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 54, height: 54)
                        .background(Theme.accentGradient, in: Circle())
                    Text("Tus playlists, favoritas, lo más escuchado y tus ajustes son los mismos en todos los dispositivos donde entras con tu cuenta de Telegram.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
                .padding(.vertical, 4)
            }

            Section {
                Toggle(isOn: $sync.enabled) {
                    Label("Sincronizar entre mis dispositivos", systemImage: "arrow.triangle.2.circlepath")
                }
                .tint(Theme.accent)
                Button {
                    Task { await sync.sync(.manual) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sincronizar ahora")
                            Text(statusText).font(.footnote).foregroundStyle(Color.secondary)
                        }
                        Spacer()
                        if sync.isSyncing { ProgressView() }
                    }
                }
                .disabled(sync.isSyncing || !telegram.isReady || !sync.enabled)
            } footer: {
                Text("Se guarda en un archivo privado de tus Mensajes guardados de Telegram («onda-sync.json»). Solo tú puedes verlo; no lo borres.")
            }

            Section {
                Button {
                    showLink = true
                } label: {
                    Label("Vincular otro dispositivo", systemImage: "qrcode.viewfinder")
                        .font(.body.weight(.semibold))
                }
                .disabled(!telegram.isReady)
                Button {
                    UIPasteboard.general.string = LinkClient.ondaKey
                    AppState.shared.showToast("Clave copiada. Pégala en «Conecta tu Telegram» del otro dispositivo.")
                } label: {
                    Label("Copiar mi clave de Onda", systemImage: "key")
                }
                .disabled(!telegram.hasCredentials)
            } header: {
                Text("Agregar un dispositivo")
            } footer: {
                Text("En la PC o el Android abre Onda, toca «¿Ya usas Onda en tu iPhone?» y escanea el código con este iPhone: entra a tu cuenta sin escribir nada. También puedes escanear el código QR de inicio de sesión de Telegram.")
            }

            Section {
                let devices = sync.devices
                if devices.isEmpty {
                    Label("\(SyncService.deviceName) (este)", systemImage: "iphone")
                }
                ForEach(devices) { device in
                    let missing = device.isThis ? [] : sync.missingDownloads(device)
                    HStack(spacing: 12) {
                        Image(systemName: icon(for: device.os))
                            .font(.title3)
                            .foregroundStyle(device.isThis ? Theme.accent : Color.secondary)
                            .frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.isThis ? "\(device.name) (este)" : device.name).lineLimit(1)
                            Text(detail(device)).font(.footnote).foregroundStyle(Color.secondary)
                        }
                        Spacer()
                        if !missing.isEmpty {
                            Button("Descargar las mismas (\(missing.count))") { store.download(missing) }
                                .font(.footnote.weight(.semibold))
                                .buttonStyle(.borderless)
                        }
                    }
                }
            } header: {
                Text("Tus dispositivos")
            } footer: {
                Text("Las descargas sin conexión son de cada dispositivo. «Descargar las mismas» baja aquí lo que descargaste en otro.")
            }

            Section("Qué se comparte") {
                Label("Tus chats de música y el chat predeterminado", systemImage: "bubble.left.and.bubble.right")
                Label("Favoritas", systemImage: "heart")
                Label("Playlists (con su portada)", systemImage: "music.note.list")
                Label("Lo más escuchado y lo reciente", systemImage: "chart.bar")
                Label("Ajustes, ecualizador y presets", systemImage: "slider.horizontal.3")
                Label("Tu foto de perfil de Onda", systemImage: "person.crop.circle")
                Label("Canciones que quitaste y duplicados ignorados", systemImage: "minus.circle")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Sincronización")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await sync.sync(.manual) }
        .sheet(isPresented: $showLink) {
            LinkDeviceSheet().withAppEnvironment()
        }
    }

    private func icon(for os: String) -> String {
        switch os {
        case "ios": return "iphone"
        case "windows": return "desktopcomputer"
        case "android": return "candybarphone"
        default: return "display"
        }
    }

    private func detail(_ device: SyncService.Device) -> String {
        var parts: [String] = []
        if !device.isThis, let seen = device.seen { parts.append("Activo \(seen.formatted(.relative(presentation: .named)))") }
        parts.append("\(device.downloaded.count) descargadas")
        return parts.joined(separator: " · ")
    }
}

// MARK: - Vincular con código QR

struct LinkDeviceSheet: View {
    @StateObject private var client = LinkClient()
    @Environment(\.dismiss) private var dismiss
    @State private var cameraAllowed: Bool? = nil

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                switch client.phase {
                case .idle:
                    scanner
                case .connecting(let text), .waiting(let text), .confirming(let text):
                    status(icon: nil, text: text, color: .primary)
                case .done(let text):
                    status(icon: "checkmark.circle.fill", text: text, color: .green)
                    Button("Listo") { dismiss() }.buttonStyle(PrimaryButtonStyle()).padding(.horizontal, 40)
                case .needsPassword(let text):
                    status(icon: "lock.circle.fill", text: text, color: .orange)
                    Button("Entendido") { dismiss() }.buttonStyle(PrimaryButtonStyle()).padding(.horizontal, 40)
                case .failed(let text):
                    status(icon: "exclamationmark.triangle.fill", text: text, color: .red)
                    Button("Escanear otra vez") { client.reset() }.buttonStyle(PrimaryButtonStyle()).padding(.horizontal, 40)
                }
            }
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .navigationTitle("Vincular dispositivo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                }
            }
            .task {
                switch AVCaptureDevice.authorizationStatus(for: .video) {
                case .authorized: cameraAllowed = true
                case .notDetermined: cameraAllowed = await AVCaptureDevice.requestAccess(for: .video)
                default: cameraAllowed = false
                }
            }
        }
    }

    @ViewBuilder
    private var scanner: some View {
        Text("Apunta la cámara al código QR que aparece en tu PC o Android (pantalla «Vincular con mi iPhone»).")
            .font(.subheadline)
            .foregroundStyle(Color.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
        if cameraAllowed == false {
            VStack(spacing: 12) {
                Image(systemName: "camera.fill").font(.system(size: 40)).foregroundStyle(Color.secondary)
                Text("Onda necesita la cámara para leer el código.").multilineTextAlignment(.center)
                Button("Abrir Ajustes") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(30)
        } else if cameraAllowed == true {
            QRScannerView { code in client.handle(code) }
                .frame(width: 290, height: 290)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.accent, lineWidth: 3))
        } else {
            ProgressView().frame(width: 290, height: 290)
        }
        Text("Los dos deben estar en la misma red Wi-Fi. Tus claves viajan solo por tu red local, directo a ese dispositivo.")
            .font(.footnote)
            .foregroundStyle(Color.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 30)
    }

    private func status(icon: String?, text: String, color: Color) -> some View {
        VStack(spacing: 16) {
            if let icon {
                Image(systemName: icon).font(.system(size: 64)).foregroundStyle(color)
            } else {
                ProgressView().controlSize(.large)
            }
            Text(text).font(.headline).multilineTextAlignment(.center).padding(.horizontal, 28)
        }
        .padding(.top, 40)
    }
}

/// Cámara que lee códigos QR.
struct QRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let controller = ScannerController()
        controller.onCode = onCode
        return controller
    }

    func updateUIViewController(_ controller: ScannerController, context: Context) {}

    final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var onCode: ((String) -> Void)?
        private let session = AVCaptureSession()
        private var preview: AVCaptureVideoPreviewLayer?
        private var delivered = false

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { return }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            view.layer.addSublayer(layer)
            preview = layer
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            preview?.frame = view.bounds
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            delivered = false
            let session = self.session
            DispatchQueue.global(qos: .userInitiated).async {
                if !session.isRunning { session.startRunning() }
            }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            let session = self.session
            DispatchQueue.global(qos: .userInitiated).async {
                if session.isRunning { session.stopRunning() }
            }
        }

        nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
            let text = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue
            MainActor.assumeIsolated {
                guard !delivered, let text else { return }
                delivered = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onCode?(text)
            }
        }
    }
}

/// Dibuja un código QR (para entrar con el QR de Telegram).
struct QRCodeImage: View {
    let text: String

    var body: some View {
        if let image = Self.make(text) {
            Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
        } else {
            ProgressView()
        }
    }

    static func make(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

// MARK: - Chat predeterminado

/// Pregunta a cuál de tus chats de música se mandan los enlaces (solo aparecen tus chats de música).
struct DefaultChatDialog: ViewModifier {
    @Binding var isPresented: Bool
    let onChosen: (SourceChat) -> Void
    @EnvironmentObject private var store: LibraryStore

    func body(content: Content) -> some View {
        content.confirmationDialog("¿A qué chat se mandan los enlaces?", isPresented: $isPresented, titleVisibility: .visible) {
            ForEach(store.sources) { source in
                Button(source.title) {
                    store.setDefaultChat(source.id)
                    onChosen(source)
                }
            }
        } message: {
            Text("Será tu chat predeterminado para «Agregar a biblioteca». Puedes cambiarlo en Configuración.")
        }
    }
}

extension View {
    func defaultChatDialog(isPresented: Binding<Bool>, onChosen: @escaping (SourceChat) -> Void) -> some View {
        modifier(DefaultChatDialog(isPresented: isPresented, onChosen: onChosen))
    }
}

// MARK: - Portadas

/// Configuración › Portadas: portadas de buena calidad (y ligeras) para toda tu música.
struct CoversView: View {
    @ObservedObject private var covers = CoverService.shared
    @EnvironmentObject private var store: LibraryStore
    @AppStorage(Pref.coversAuto) private var coversAuto = true
    @State private var coversSize: Int64 = 0
    @State private var webSize: Int64 = 0

    var body: some View {
        let withCover = store.library.filter(\.hasCover).count
        List {
            Section {
                Toggle(isOn: $coversAuto) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Buscar portadas automáticamente")
                        Text("Mientras ves tu música en Inicio, Biblioteca o Descubrir").font(.footnote).foregroundStyle(Color.secondary)
                    }
                }
                .tint(Theme.accent)
            } footer: {
                Text("Cuando una canción no tiene portada (o la de Telegram es muy chica), Onda busca la del álbum en Deezer o Apple Music. Se guardan a 640 px en JPEG: nítidas en el reproductor y de unos 50 KB cada una.")
            }

            Section("Toda tu biblioteca") {
                HStack {
                    Text("Canciones con portada")
                    Spacer()
                    Text("\(withCover) de \(store.library.count)").foregroundStyle(Color.secondary)
                }
                if covers.bulkRunning {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Revisando \(covers.bulkDone) de \(covers.bulkTotal) · \(covers.bulkFound) nuevas o mejores").font(.subheadline)
                        ProgressView(value: Double(covers.bulkDone), total: Double(max(covers.bulkTotal, 1))).tint(Theme.accent)
                        Button("Detener", role: .destructive) { covers.cancelBulk() }.font(.footnote)
                    }
                    .padding(.vertical, 4)
                } else {
                    Button {
                        covers.retryMissing()
                        Task {
                            await covers.downloadAll()
                            measure()
                        }
                    } label: {
                        Label("Descargar portadas de toda mi biblioteca", systemImage: "arrow.down.circle")
                    }
                }
            }

            Section("Espacio") {
                HStack {
                    Text("Portadas de tu biblioteca")
                    Spacer()
                    Text(formatBytes(coversSize)).foregroundStyle(Color.secondary)
                }
                HStack {
                    Text("Imágenes de Descubrir y YouTube")
                    Spacer()
                    Text(formatBytes(webSize)).foregroundStyle(Color.secondary)
                }
                Button("Vaciar imágenes de Descubrir y YouTube") {
                    RemoteImageCache.shared.clear()
                    measure()
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Portadas")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { measure() }
    }

    private func measure() {
        coversSize = Paths.directorySize(Paths.coversDir)
        webSize = RemoteImageCache.shared.size
    }
}
