import SwiftUI

/// Descargar una playlist para escucharla sin internet.
struct OfflineBar: View {
    let songs: [Song]
    @EnvironmentObject private var app: AppState
    @ObservedObject private var importer = Importer.shared

    var body: some View {
        let free = songs.filter { !$0.isDownloaded && $0.remote?.url != nil }
        let online = songs.filter { !$0.isDownloaded && $0.remote?.url == nil }.count
        let offline = songs.count - free.count - online
        VStack(spacing: 8) {
            if !free.isEmpty {
                Button {
                    importer.downloadOnline(free)
                } label: {
                    Label("Descargar \(songCountText(free.count))", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.bordered)
                .disabled(importer.isWorking)
            }
            if importer.isWorking {
                ProgressView(value: Double(importer.done), total: Double(max(importer.total, 1))).tint(Theme.accent)
            }
            if !songs.isEmpty {
                Text(online == 0 && free.isEmpty ? "✓ Toda disponible sin internet" : "\(offline) de \(songs.count) sin internet")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }
            if online > 0 {
                Button("Agregar mis archivos de las \(online) que faltan") { app.openSettings(.addMusic) }
                    .font(.footnote)
                    .buttonStyle(.borderless)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
