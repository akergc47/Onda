import SwiftUI

// MARK: - Cola dentro del reproductor

private struct QueueItem: Identifiable {
    let id: String      // canción + número de repetición, para animar bien aunque se repita
    let offset: Int
    let song: Song
}

struct QueuePanel: View {
    /// Al bajar por la lista se ocultan los controles para ver más canciones.
    @Binding var controlsHidden: Bool

    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var store: LibraryStore

    private var items: [QueueItem] {
        var seen: [String: Int] = [:]
        return player.upNext.enumerated().map { offset, song in
            let count = seen[song.id, default: 0]
            seen[song.id] = count + 1
            return QueueItem(id: "\(song.id)#\(count)", offset: offset, song: song)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            modeButtons.padding(.top, 14)
            Text("Seguir reproduciendo")
                .font(.headline)
                .padding(.top, 22)
                .padding(.bottom, 6)
            list
        }
        .sensoryFeedback(.selection, trigger: player.current?.id)
    }

    private var modeButtons: some View {
        HStack(spacing: 10) {
            mode("shuffle", on: player.shuffle, label: "Aleatorio") { player.toggleShuffle() }
            mode(player.repeatMode == .one ? "repeat.1" : "repeat", on: player.repeatMode != .off, label: "Repetir") { player.cycleRepeat() }
            mode("infinity", on: player.autoplaySimilar, label: "Reproducción automática") { player.toggleAutoplaySimilar() }
            mode("circle.righthalf.filled", on: player.smoothTransition, label: "Transición suave") { player.toggleSmoothTransition() }
        }
    }

    private func mode(_ icon: String, on: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.35)) { action() }
        } label: {
            Image(systemName: icon)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(on ? Color.black.opacity(0.8) : Color.white)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(Color.white.opacity(on ? 0.55 : 0.12), in: Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
        .sensoryFeedback(.impact(weight: .light), trigger: on)
    }

    private var list: some View {
        let items = self.items
        return List {
            if items.isEmpty {
                Text("No hay más canciones en la cola.")
                    .foregroundStyle(Color.white.opacity(0.6))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(items) { item in
                row(item.song)
                    .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(Color.white.opacity(0.18))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                            player.jumpToUpNext(item.offset)
                        }
                    }
                    .contextMenu {
                        SendToTelegramButtons(songs: [item.song])
                        Button(role: .destructive) {
                            withAnimation { player.removeFromUpNext(at: IndexSet(integer: item.offset)) }
                        } label: {
                            Label("Quitar de la cola", systemImage: "minus.circle")
                        }
                    }
            }
            .onMove { player.moveUpNext(from: $0, to: $1) }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        // Así aparece el tirador «≡» para arrastrar y cambiar el orden.
        .environment(\.editMode, .constant(.active))
        .environment(\.defaultMinListRowHeight, 44)
        .modifier(HideControlsOnScroll(hidden: $controlsHidden))
        .mask(
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 34)
            }
        )
    }

    private func row(_ song: Song) -> some View {
        HStack(spacing: 12) {
            ArtworkView(song: song, size: 46, cornerRadius: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).font(.subheadline).lineLimit(1)
                Text(song.artist).font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.6))
                    .lineLimit(1)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 4)
        }
    }
}

private struct HideControlsOnScroll: ViewModifier {
    @Binding var hidden: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.modifier(ScrollWatcher(hidden: $hidden))
        } else {
            content
        }
    }
}

@available(iOS 18.0, *)
private struct ScrollWatcher: ViewModifier {
    @Binding var hidden: Bool
    @State private var userScrolling = false

    private struct Position: Equatable {
        var offset: CGFloat
        var room: CGFloat   // cuánto se puede desplazar
    }

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in
                userScrolling = phase == .interacting || phase == .decelerating
            }
            .onScrollGeometryChange(for: Position.self) { geometry in
                Position(
                    offset: geometry.contentOffset.y + geometry.contentInsets.top,
                    room: geometry.contentSize.height - geometry.containerSize.height
                )
            } action: { old, new in
                guard userScrolling else { return }
                // Solo se ocultan si la lista es larga: así no saltan al cambiar de tamaño.
                if new.offset - old.offset > 4, new.offset > 40, new.room > 340, !hidden {
                    withAnimation(.easeInOut(duration: 0.3)) { hidden = true }
                } else if old.offset - new.offset > 4, new.offset < new.room - 20, hidden {
                    withAnimation(.easeInOut(duration: 0.3)) { hidden = false }
                }
            }
    }
}

// MARK: - Ir al álbum / artista y créditos

struct RelatedSongs: Identifiable {
    let id = UUID()
    let title: String
    let songs: [Song]
}

struct RelatedSongsSheet: View {
    let related: RelatedSongs

    @EnvironmentObject private var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                PlayShuffleButtons(
                    onPlay: { player.play(songs: related.songs) },
                    onShuffle: { player.play(songs: related.songs, shuffled: true) }
                )
                .listRowSeparator(.hidden)
                ForEach(Array(related.songs.enumerated()), id: \.element.id) { position, song in
                    SongRow(song: song)
                        .onTapGesture { player.play(songs: related.songs, startAt: position) }
                        .contextMenu { SongMenuItems(song: song) }
                }
            }
            .listStyle(.plain)
            .navigationTitle(related.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
    }
}

struct CreditsSheet: View {
    let song: Song

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                line("Título", song.title)
                line("Artista", song.artist)
                line("Álbum", song.album)
                line("Género", song.genre)
                line("Duración", formatTime(song.duration))
                line("Tamaño", formatBytes(song.size))
                line("Archivo", song.fileName)
                line("Chat", song.sourceTitle)
            }
            .navigationTitle("Créditos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func line(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            LabeledContent(label, value: value)
        }
    }
}
