import SwiftUI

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
                        Text("Mientras ves tu música en Inicio o Biblioteca").font(.footnote).foregroundStyle(Color.secondary)
                    }
                }
                .tint(Theme.accent)
            } footer: {
                Text("Cuando una canción no tiene portada (o es muy chica), Onda busca la del álbum en Deezer o Apple Music. Se guardan a 640 px en JPEG: nítidas en el reproductor y de unos 50 KB cada una.")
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
                    Text("Imágenes temporales")
                    Spacer()
                    Text(formatBytes(webSize)).foregroundStyle(Color.secondary)
                }
                Button("Vaciar imágenes temporales") {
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
