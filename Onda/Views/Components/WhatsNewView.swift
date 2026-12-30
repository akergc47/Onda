import SwiftUI

struct WhatsNewItem: Hashable {
    let symbol: String
    let title: String
    let detail: String
}

struct WhatsNewRelease: Identifiable {
    let id: Int
    let items: [WhatsNewItem]
}

/// Novedades que se muestran una sola vez al abrir la app después de actualizar.
/// En cada actualización con cambios visibles se agrega al FINAL un bloque con el siguiente número.
enum WhatsNew {
    static let releases: [WhatsNewRelease] = [
        WhatsNewRelease(id: 1, items: [
            WhatsNewItem(symbol: "square.grid.2x2.fill", title: "Widget Reproduciendo ahora", detail: "Controles y cola desde tu pantalla de inicio."),
            WhatsNewItem(symbol: "list.bullet", title: "Listas y cola", detail: "Listas estilo Apple Music y la cola dentro del reproductor."),
            WhatsNewItem(symbol: "sparkles", title: "Pantalla de novedades", detail: "Después de cada actualización verás aquí lo que cambió.")
        ]),
        WhatsNewRelease(id: 2, items: [
            WhatsNewItem(symbol: "internaldrive.fill", title: "Widgets de almacenamiento", detail: "Cuánto pesa Onda y cuánto puedes liberar, en tu pantalla de inicio."),
            WhatsNewItem(symbol: "trash", title: "Liberar espacio", detail: "Revisa las descargas que no escuchas y bórralas cuando quieras.")
        ]),
        WhatsNewRelease(id: 3, items: [
            WhatsNewItem(symbol: "paperplane.fill", title: "Envío automático", detail: "Lo que agregas a tu biblioteca se manda solo a tu chat predeterminado y la biblioteca se actualiza."),
            WhatsNewItem(symbol: "doc.on.doc.fill", title: "Repetidos en el chat", detail: "Búscalos y bórralos en Configuración › Biblioteca.")
        ]),
        WhatsNewRelease(id: 4, items: [
            WhatsNewItem(symbol: "headphones", title: "Volumen al conectar audífonos", detail: "Al conectar audífonos o un dispositivo Bluetooth, el volumen se pone en 30 %. Puedes cambiar el nivel o apagarlo en Configuración › Reproducción."),
            WhatsNewItem(symbol: "antenna.radiowaves.left.and.right", title: "Ahorro de datos móviles", detail: "Onda ya no usa tus datos móviles. Si quieres usarlos, actívalos en Configuración › Datos móviles."),
            WhatsNewItem(symbol: "wifi.slash", title: "Sin Wi‑Fi, solo tus descargas", detail: "Las canciones no descargadas se ven en gris y con este ícono, para que sepas cuáles puedes escuchar.")
        ]),
        WhatsNewRelease(id: 5, items: [
            WhatsNewItem(symbol: "play.circle.fill", title: "Suena sola al conectar audífonos", detail: "Al conectar audífonos o un dispositivo Bluetooth, la música empieza sola a 30 %. Puedes apagarlo en Configuración › Reproducción.")
        ])
    ]

    private static let key = "whatsNew.lastSeen"

    /// Lo que todavía no se ha visto. En una instalación nueva no hay nada que anunciar.
    static func pending(isNewInstall: Bool) -> [WhatsNewRelease] {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: key) == nil && isNewInstall {
            markSeen()
            return []
        }
        let seen = defaults.integer(forKey: key)
        return releases.filter { $0.id > seen }
    }

    static func markSeen() {
        UserDefaults.standard.set(releases.map(\.id).max() ?? 0, forKey: key)
    }
}

struct WhatsNewView: View {
    let releases: [WhatsNewRelease]
    let tint: Color
    @Environment(\.dismiss) private var dismiss

    private var items: [WhatsNewItem] {
        releases.reversed().flatMap(\.items)
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 44))
                            .foregroundStyle(tint)
                        Text("Novedades")
                            .font(.largeTitle.weight(.heavy))
                        Text("Versión \(version)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 32)

                    ForEach(items, id: \.self) { item in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: item.symbol)
                                .font(.title2)
                                .foregroundStyle(tint)
                                .frame(width: 36)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.headline)
                                Text(item.detail)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            }

            Button {
                dismiss()
            } label: {
                Text("Continuar")
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(tint, in: Capsule())
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
    }
}

/// Presenta la hoja cuando la app ya está lista (`ready`).
struct WhatsNewPresenter: View {
    let ready: Bool
    let isNewInstall: Bool
    let tint: Color
    @State private var releases: [WhatsNewRelease] = []
    @State private var show = false
    @State private var checked = false

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .onAppear(perform: check)
            .onChange(of: ready) { check() }
            .sheet(isPresented: $show, onDismiss: { WhatsNew.markSeen() }) {
                WhatsNewView(releases: releases, tint: tint)
            }
    }

    private func check() {
        guard ready, !checked else { return }
        checked = true
        releases = WhatsNew.pending(isNewInstall: isNewInstall)
        show = !releases.isEmpty
    }
}
