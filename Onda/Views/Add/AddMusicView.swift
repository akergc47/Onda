import SwiftUI
import UniformTypeIdentifiers

/// Configuración › Agregar música.
struct AddMusicView: View {
    @ObservedObject private var importer = Importer.shared
    @AppStorage(ImportQuality.key) private var quality = ImportQuality.light.rawValue
    @State private var picking = false
    @State private var link = ""

    private var types: [UTType] {
        [.audio, .folder, .m3uPlaylist] + ["flac", "m3u8"].compactMap { UTType(filenameExtension: $0) }
    }

    var body: some View {
        List {
            Section {
                Button {
                    picking = true
                } label: {
                    SettingsLabel(title: "Desde Archivos", icon: "folder.fill", color: Color.blue)
                }
                NavigationLink {
                    AppleMusicView()
                } label: {
                    SettingsLabel(title: "Desde la app Música", icon: "music.note", color: Theme.accent)
                }
                NavigationLink {
                    SpotifyView()
                } label: {
                    SettingsLabel(title: "Desde Spotify", icon: "dot.radiowaves.left.and.right", color: Color.green)
                }
                Button {
                    importer.scanDocuments()
                } label: {
                    SettingsLabel(title: "Buscar archivos copiados a Onda", icon: "desktopcomputer", color: Color.green)
                }
            } footer: {
                Text("Puedes elegir varias canciones, carpetas completas o playlists .m3u. Desde la computadora, copia tus archivos a la carpeta de Onda y toca «Buscar».")
            }

            Section {
                TextField("https://…/cancion.mp3", text: $link)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    importer.download(link: link)
                    link = ""
                } label: {
                    Label("Descargar", systemImage: "arrow.down.circle")
                }
                .disabled(link.trimmed.isEmpty)
            } header: {
                Text("Enlace directo a un archivo de audio")
            } footer: {
                Text("Para archivos tuyos o de descarga libre, por ejemplo en tu servidor o nube. No funciona con páginas de YouTube, Spotify ni Apple Music.")
            }

            Section {
                Picker("Calidad", selection: $quality) {
                    ForEach(ImportQuality.allCases) { option in Text(option.label).tag(option.rawValue) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Calidad de guardado")
            } footer: {
                Text("Solo se convierten los archivos pesados (FLAC, WAV o de bitrate muy alto). Los ligeros se guardan tal cual.")
            }

            if importer.isWorking {
                Section("Agregando \(importer.done) de \(importer.total)") {
                    ProgressView(value: Double(importer.done), total: Double(max(importer.total, 1)))
                        .tint(Theme.accent)
                    Text(importer.current).font(.footnote).foregroundStyle(Color.secondary).lineLimit(1)
                }
            }
            if !importer.failures.isEmpty {
                Section("No se pudieron agregar") {
                    ForEach(importer.failures, id: \.self) { Text($0).font(.footnote) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Agregar música")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: types, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): importer.importPicked(urls)
            case .failure(let error): AppState.shared.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}
