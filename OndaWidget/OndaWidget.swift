import SwiftUI
import UIKit
import WidgetKit

extension Image {
    /// En pantallas de inicio teñidas o transparentes, la portada se sigue viendo como foto.
    @ViewBuilder
    func keepingColors() -> some View {
        if #available(iOS 18.0, *) {
            self.resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill()
        } else {
            self.resizable().scaledToFill()
        }
    }
}

struct NowPlayingEntry: TimelineEntry {
    let date: Date
    let state: WidgetState
    let queueOpen: Bool
    let page: Int
}

struct NowPlayingProvider: TimelineProvider {
    private func entry() -> NowPlayingEntry {
        NowPlayingEntry(date: Date(), state: WidgetStore.load(), queueOpen: WidgetStore.queueOpen, page: WidgetStore.page)
    }

    func placeholder(in context: Context) -> NowPlayingEntry {
        NowPlayingEntry(date: Date(), state: WidgetState(current: WidgetSong(id: "x", title: "Canción", artist: "Artista")), queueOpen: false, page: 0)
    }

    func getSnapshot(in context: Context, completion: @escaping (NowPlayingEntry) -> Void) {
        completion(context.isPreview && WidgetStore.load().current == nil ? placeholder(in: context) : entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        // La app avisa cuando algo cambia; no hace falta refrescar por horario.
        completion(Timeline(entries: [entry()], policy: .never))
    }
}

private struct Cover: View {
    let name: String?
    let radius: CGFloat
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        ZStack {
            if let name, let url = WidgetStore.folder?.appendingPathComponent(name),
               let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image).keepingColors()
            } else {
                LinearGradient(colors: [Color(red: 1, green: 0.7, blue: 0.42), Color(red: 0.98, green: 0.18, blue: 0.28)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .opacity(mode == .fullColor ? 1 : 0.25)
                Image(systemName: "music.note").foregroundStyle(.white.opacity(0.85))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct NowPlayingWidgetView: View {
    let entry: NowPlayingEntry
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        Group {
            if let song = entry.state.current {
                if entry.queueOpen { queue } else { playing(song) }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "music.note").font(.largeTitle)
                    Text("Reproduce algo en Onda").font(.headline)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(.white)
    }

    private func playing(_ song: WidgetSong) -> some View {
        VStack(spacing: 8) {
            Text("SONANDO").font(.caption).opacity(0.8).frame(maxWidth: .infinity, alignment: .leading)
            Cover(name: song.art, radius: 16).frame(maxHeight: 136)
            VStack(spacing: 2) {
                Text(song.title).font(.headline).lineLimit(1)
                Text(song.artist).font(.subheadline).opacity(0.85).lineLimit(1)
            }
            HStack(spacing: 30) {
                Button(intent: PreviousTrackIntent()) { control("backward.fill") }
                    .accessibilityLabel("Anterior")
                Button(intent: TogglePlaybackIntent()) {
                    Image(systemName: entry.state.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2)
                        // Sin color propio iOS pinta todo de blanco: el círculo pasa a ser translúcido.
                        .foregroundStyle(mode == .fullColor ? Color(red: 0.29, green: 0.08, blue: 0.19) : .white)
                        .frame(width: 54, height: 54)
                        .background(Circle().fill(.white.opacity(mode == .fullColor ? 1 : 0.25)))
                }
                .accessibilityLabel(entry.state.isPlaying ? "Pausar" : "Reproducir")
                Button(intent: NextTrackIntent()) { control("forward.fill") }
                    .accessibilityLabel("Siguiente")
            }
            .buttonStyle(.plain)
            Button(intent: ShowQueueIntent(open: true)) {
                Label("Siguientes", systemImage: "list.bullet")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.16)))
            }
            .buttonStyle(.plain)
        }
    }

    private func control(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.title).frame(width: 48, height: 44).contentShape(Rectangle())
    }

    private var queue: some View {
        let songs = entry.state.upNext
        let pages = max(1, (songs.count + WidgetStore.pageSize - 1) / WidgetStore.pageSize)
        let page = min(entry.page, pages - 1)
        let first = page * WidgetStore.pageSize
        let visible = Array(songs.dropFirst(first).prefix(WidgetStore.pageSize))

        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("A continuación").font(.headline)
                    if !songs.isEmpty {
                        Text("\(first + 1)–\(first + visible.count) de \(songs.count)").font(.caption2).opacity(0.75)
                    }
                }
                Spacer(minLength: 0)
                arrow("chevron.up", to: page - 1, enabled: page > 0, label: "Subir en la cola")
                arrow("chevron.down", to: page + 1, enabled: page < pages - 1, label: "Bajar en la cola")
                Button(intent: ShowQueueIntent(open: false)) {
                    Text("Volver").font(.subheadline.weight(.semibold)).frame(minHeight: 40).padding(.leading, 6)
                }
                .buttonStyle(.plain)
            }
            .frame(height: 42)

            if songs.isEmpty {
                Text("No hay más canciones en la cola").font(.subheadline).opacity(0.75)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Siempre 5 espacios, para que las filas no cambien de tamaño.
                ForEach(0..<WidgetStore.pageSize, id: \.self) { slot in
                    if slot < visible.count {
                        row(visible[slot])
                    } else {
                        Color.clear.frame(maxHeight: .infinity)
                    }
                }
            }
        }
    }

    private func arrow(_ symbol: String, to page: Int, enabled: Bool, label: String) -> some View {
        Button(intent: QueuePageIntent(page: page)) {
            Image(systemName: symbol).font(.headline).frame(width: 40, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
        .accessibilityLabel(label)
    }

    private func row(_ song: WidgetSong) -> some View {
        Button(intent: PlayQueuedSongIntent(songId: song.id)) {
            HStack(spacing: 10) {
                Cover(name: song.art, radius: 8).padding(.vertical, 6)
                VStack(alignment: .leading, spacing: 1) {
                    Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(song.artist).font(.caption).opacity(0.75).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.14)).frame(height: 1) }
        }
        .buttonStyle(.plain)
    }
}

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.kind, provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [Color(red: 0.48, green: 0.12, blue: 0.24), Color(red: 0.17, green: 0.06, blue: 0.19)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
        }
        .configurationDisplayName("Reproduciendo ahora")
        .description("Controles y las siguientes canciones.")
        .supportedFamilies([.systemLarge])
    }
}

@main
struct OndaWidgets: WidgetBundle {
    var body: some Widget {
        NowPlayingWidget()
        StorageSmallWidget()
        StoragePanelWidget()
    }
}
