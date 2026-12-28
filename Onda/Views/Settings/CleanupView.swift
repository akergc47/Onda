import SwiftUI

/// Pantalla "Liberar espacio": la abren los widgets de almacenamiento. Nada se borra sin confirmar.
struct CleanupView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var telegram: TelegramService
    @Environment(\.dismiss) private var dismiss

    @State private var songs: [(song: Song, size: Int64)] = []
    @State private var selection: Set<String> = []
    @State private var coverFiles: [URL] = []
    @State private var coversSize: Int64 = 0
    @State private var cacheSize: Int64 = 0
    @State private var includeCache = true
    @State private var includeCovers = true
    @State private var loading = true
    @State private var working = false
    @State private var confirm = false

    private var songsSize: Int64 {
        songs.reduce(Int64(0)) { $0 + (selection.contains($1.song.id) ? $1.size : 0) }
    }

    private var freeing: Int64 {
        songsSize + (includeCache ? cacheSize : 0) + (includeCovers ? coversSize : 0)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Caché de Telegram · \(formatBytes(cacheSize))", isOn: $includeCache)
                    Toggle("Portadas sin uso · \(formatBytes(coversSize))", isOn: $includeCovers)
                } footer: {
                    Text("Son archivos temporales; no se pierde ninguna canción.")
                }

                Section {
                    ForEach(songs, id: \.song.id) { item in
                        Button {
                            if selection.contains(item.song.id) { selection.remove(item.song.id) } else { selection.insert(item.song.id) }
                        } label: {
                            HStack(spacing: 12) {
                                SelectionCircle(selected: selection.contains(item.song.id))
                                ArtworkView(song: item.song, size: 40, cornerRadius: 6)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.song.title).lineLimit(1)
                                    Text(item.song.playCount == 0 ? "Nunca escuchada" : "Sin sonar hace más de \(Cleanup.unheardDays) días")
                                        .font(.footnote)
                                        .foregroundStyle(Color.secondary)
                                }
                                Spacer()
                                Text(formatBytes(item.size)).font(.footnote).foregroundStyle(Color.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if songs.isEmpty && !loading {
                        Text("No hay descargas sin escuchar.").foregroundStyle(Color.secondary)
                    }
                } header: {
                    HStack {
                        Text("Sin escuchar · \(formatBytes(songsSize))")
                        Spacer()
                        if !songs.isEmpty {
                            Button(selection.count == songs.count ? "Ninguna" : "Todas") {
                                selection = selection.count == songs.count ? [] : Set(songs.map(\.song.id))
                            }
                            .font(.footnote)
                        }
                    }
                } footer: {
                    Text("Nunca escuchadas o sin sonar en \(Cleanup.unheardDays) días, sin contar favoritas. Siguen en tu biblioteca y puedes volver a bajarlas de Telegram.")
                }
            }
            .listStyle(.insetGrouped)
            .overlay { if loading || working { ProgressView() } }
            .disabled(working)
            .navigationTitle("Liberar espacio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Cerrar") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    confirm = true
                } label: {
                    Text(freeing > 0 ? "Liberar \(formatBytes(freeing))" : "Nada seleccionado")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .disabled(freeing == 0 || loading || working)
                .padding()
                .background(.bar)
            }
            .confirmationDialog("¿Liberar \(formatBytes(freeing))?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Liberar", role: .destructive) { free() }
            } message: {
                Text(selection.isEmpty ? "Se borran archivos temporales." : "Se borran del iPhone \(songCountText(selection.count)) y los archivos marcados.")
            }
        }
        .task { await load() }
    }

    private func load() async {
        songs = Cleanup.unheardSongs()
        selection = Set(songs.map(\.song.id))
        let covers = await Cleanup.unusedCovers()
        coverFiles = covers.files
        coversSize = covers.size
        cacheSize = await telegram.telegramCacheSize()
        loading = false
    }

    private func free() {
        working = true
        let total = freeing
        Task {
            store.removeDownloads(Array(selection))
            if includeCovers {
                for file in coverFiles { try? FileManager.default.removeItem(at: file) }
            }
            if includeCache { await telegram.clearTelegramCache() }
            await Cleanup.updateWidgets()
            AppState.shared.showToast("Se liberaron \(formatBytes(total))")
            dismiss()
        }
    }
}
