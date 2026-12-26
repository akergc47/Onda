import SwiftUI
import PhotosUI

/// Barra de acciones para varias canciones seleccionadas.
struct SongSelectionBar: View {
    let songs: [Song]
    var onDone: () -> Void

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var app: AppState
    @State private var confirmDelete = false

    var body: some View {
        HStack(spacing: 0) {
            barButton("Descargar", icon: "arrow.down.circle") {
                store.download(songs)
                onDone()
            }
            barButton("Me gusta", icon: "heart") {
                store.setFavorite(songs.map(\.id), true)
                onDone()
            }
            barButton("Playlist", icon: "text.badge.plus") {
                app.songsForPlaylist = songs
            }
            barButton("Sin descarga", icon: "icloud.slash") {
                store.removeDownloads(songs.map(\.id))
                AppState.shared.showToast("Se quitaron las descargas")
                onDone()
            }
            barButton("Quitar", icon: "trash", destructive: true) {
                confirmDelete = true
            }
        }
        .disabled(songs.isEmpty)
        .opacity(songs.isEmpty ? 0.5 : 1)
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        .shadow(color: Color.black.opacity(0.18), radius: 12, y: 4)
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .confirmationDialog("¿Quitar \(songCountText(songs.count)) de tu biblioteca?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Quitar de la biblioteca", role: .destructive) {
                store.removeSongs(songs.map(\.id))
                onDone()
            }
        } message: {
            Text("No se borran de Telegram. Puedes restaurarlas en Configuración › Canciones quitadas.")
        }
    }

    private func barButton(_ title: String, icon: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(destructive ? Color.red : Theme.accent)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Barra simple con acciones personalizadas (artistas, álbumes, playlists…).
struct ActionBar<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 0) {
            content()
        }
        .buttonStyle(.plain)
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        .shadow(color: Color.black.opacity(0.18), radius: 12, y: 4)
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }
}

struct ActionBarButton: View {
    let title: String
    let icon: String
    var destructive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(destructive ? Color.red : Theme.accent)
            .contentShape(Rectangle())
        }
    }
}

/// Selector de portada con vista previa (si no eliges, se usa tu foto de perfil).
struct CoverPickerField: View {
    @Binding var image: UIImage?
    var note: String = "Si no eliges una portada, se usará tu foto de perfil."

    @State private var item: PhotosPickerItem? = nil
    @ObservedObject private var profile = ProfileStore.shared

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if let photo = profile.image {
                    Image(uiImage: photo).resizable().scaledToFill()
                } else {
                    SpecialCoverArt(icon: "photo", title: nil, colors: [Color(red: 1.0, green: 0.36, blue: 0.42), Color(red: 0.86, green: 0.10, blue: 0.40)])
                }
            }
            .frame(width: 96, height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: Color.black.opacity(0.15), radius: 6, y: 3)

            VStack(alignment: .leading, spacing: 8) {
                PhotosPicker(selection: $item, matching: .images) {
                    Label(image == nil ? "Elegir portada" : "Cambiar portada", systemImage: "photo.on.rectangle")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderless)
                if image != nil {
                    Button("Quitar portada", role: .destructive) {
                        image = nil
                        item = nil
                    }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                }
                Text(image == nil ? note : "Esta será la portada de tu playlist.")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .onChange(of: item) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self), let picked = UIImage(data: data) {
                    image = picked.resized(maxSide: 1200)
                }
            }
        }
    }
}
