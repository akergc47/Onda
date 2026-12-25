import SwiftUI

/// Configuración › Reproducción en línea.
struct YouTubeSettingsView: View {
    @AppStorage(YouTube.keyPref) private var apiKey = ""

    var body: some View {
        List {
            Section {
                TextField("Clave de API (opcional)", text: $apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Link(destination: URL(string: "https://console.cloud.google.com/apis/library/youtube.googleapis.com")!) {
                    Label("Crear clave gratuita", systemImage: "safari")
                }
            } header: {
                Text("YouTube")
            } footer: {
                Text("Sin clave: Onda abre la búsqueda y tú eliges el video. Con clave: suena solo y pasa a la siguiente (unas 100 canciones nuevas al día). En Google Cloud activa «YouTube Data API v3» y crea una «Clave de API».")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Reproducción en línea")
        .navigationBarTitleDisplayMode(.inline)
    }
}
