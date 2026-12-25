import MediaPlayer
import SwiftUI

/// Reproductor del sistema, para las canciones protegidas de la app Música.
@MainActor
enum SystemMusic {
    private(set) static var active = false

    static func play(_ items: [MPMediaItem], startAt item: MPMediaItem) {
        AudioPlayer.shared.pause()
        let player = MPMusicPlayerController.applicationQueuePlayer
        player.setQueue(with: MPMediaItemCollection(items: items))
        player.nowPlayingItem = item
        player.play()
        active = true
    }

    static func stop() {
        guard active else { return }
        MPMusicPlayerController.applicationQueuePlayer.pause()
        active = false
    }
}

/// Tu biblioteca de la app Música del iPhone.
struct AppleMusicView: View {
    @ObservedObject private var importer = Importer.shared
    @State private var status = MPMediaLibrary.authorizationStatus()
    @State private var items: [MPMediaItem] = []
    @State private var query = ""

    var body: some View {
        let shown = query.trimmed.isEmpty ? items : items.filter {
            ($0.title ?? "").localizedStandardContains(query.trimmed) || ($0.artist ?? "").localizedStandardContains(query.trimmed)
        }
        let copyable = items.filter { $0.assetURL != nil && !$0.hasProtectedAsset }
        List {
            if status == .authorized {
                Section {
                    Button {
                        importer.importFromMusic(copyable)
                    } label: {
                        Label("Copiar a Onda las que se puedan (\(copyable.count))", systemImage: "square.and.arrow.down")
                    }
                    .disabled(copyable.isEmpty || importer.isWorking)
                    Button {
                        SystemMusic.stop()
                    } label: {
                        Label("Pausar", systemImage: "pause.fill")
                    }
                    if importer.isWorking {
                        ProgressView(value: Double(importer.done), total: Double(max(importer.total, 1))).tint(Theme.accent)
                    }
                } footer: {
                    Text("Las «protegidas» suenan con el reproductor de Apple: sin ecualizador y sin copiarse a Onda.")
                }
                Section("\(items.count) canciones en Música") {
                    ForEach(shown, id: \.persistentID) { item in
                        let free = item.assetURL != nil && !item.hasProtectedAsset
                        Button {
                            SystemMusic.play(shown, startAt: item)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title ?? "Sin título").foregroundStyle(Color.primary).lineLimit(1)
                                    Text(item.artist ?? "Artista desconocido").font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(free ? "Se puede copiar" : "Protegida").font(.caption).foregroundStyle(Color.secondary)
                            }
                        }
                    }
                }
            } else {
                EmptyStateView(
                    icon: "music.note",
                    title: "Permiso para ver tu biblioteca",
                    message: status == .notDetermined
                        ? "Onda necesita tu permiso para leer las canciones de la app Música."
                        : "Actívalo en Ajustes › Onda › Medios y Apple Music.",
                    buttonTitle: status == .notDetermined ? "Permitir" : "Abrir Ajustes",
                    action: { request() }
                )
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Música del iPhone")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Buscar")
        .task { load() }
    }

    private func request() {
        if status == .notDetermined {
            MPMediaLibrary.requestAuthorization { _ in
                Task { @MainActor in
                    status = MPMediaLibrary.authorizationStatus()
                    load()
                }
            }
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func load() {
        guard status == .authorized else { return }
        items = MPMediaQuery.songs().items ?? []
    }
}
