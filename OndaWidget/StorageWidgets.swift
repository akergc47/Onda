import SwiftUI
import WidgetKit

struct StorageEntry: TimelineEntry {
    let date: Date
    let info: StorageInfo?
}

struct StorageProvider: TimelineProvider {
    private static let sample = StorageInfo(music: 1_780_000_000, telegram: 312_000_000, covers: 186_000_000,
                                            app: 96_000_000, lyrics: 4_000_000, freeable: 944_000_000)

    func placeholder(in context: Context) -> StorageEntry { StorageEntry(date: Date(), info: Self.sample) }

    func getSnapshot(in context: Context, completion: @escaping (StorageEntry) -> Void) {
        let saved = WidgetStore.loadStorage()
        completion(StorageEntry(date: Date(), info: context.isPreview ? saved ?? Self.sample : saved))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StorageEntry>) -> Void) {
        completion(Timeline(entries: [StorageEntry(date: Date(), info: WidgetStore.loadStorage())], policy: .never))
    }
}

private func bytes(_ value: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
}

private let brand = Color(red: 0.98, green: 0.18, blue: 0.28)

private func parts(_ info: StorageInfo) -> [(name: String, size: Int64, color: Color)] {
    [("Música descargada", info.music, brand),
     ("Caché de Telegram", info.telegram, Color.blue),
     ("Portadas", info.covers, Color.orange),
     ("La app y sus datos", info.app, Color.gray),
     ("Letras", info.lyrics, Color.purple)]
}

/// Teñido o transparente: iOS ignora los colores, así que cada parte se distingue por su intensidad.
private func shade(_ color: Color, _ index: Int, _ mode: WidgetRenderingMode) -> Color {
    mode == .fullColor ? color : Color.primary.opacity([1, 0.7, 0.5, 0.35, 0.22][index % 5])
}

private struct Bar: View {
    let info: StorageInfo
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        GeometryReader { geo in
            let total = CGFloat(max(1, info.total))
            HStack(spacing: 2) {
                ForEach(Array(parts(info).enumerated()), id: \.offset) { index, part in
                    if part.size > 0 {
                        shade(part.color, index, mode).frame(width: max(3, (geo.size.width - 8) * CGFloat(part.size) / total))
                    }
                }
                Spacer(minLength: 0)
            }
            .background(Color.primary.opacity(0.08))
            .clipShape(Capsule())
        }
    }
}

private struct FreeButton: View {
    let text: String
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            // Blanco sobre rojo a todo color; texto adaptable sobre fondo translúcido si iOS quita el color.
            .foregroundStyle(mode == .fullColor ? Color.white : Color.primary)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(RoundedRectangle(cornerRadius: 12).fill(mode == .fullColor ? brand : Color.primary.opacity(0.2)))
    }
}

private struct StorageEmpty: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "internaldrive").font(.title)
            Text("Abre Onda para calcular").font(.footnote).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// D1 · Peso total con botón para liberar.
struct StorageSmallView: View {
    let entry: StorageEntry

    var body: some View {
        Group {
            if let info = entry.info {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Onda ocupa").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text(bytes(info.total)).font(.system(size: 28, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.6)
                    Spacer(minLength: 4)
                    Bar(info: info).frame(height: 12)
                    Spacer(minLength: 8)
                    FreeButton(text: info.freeable > 0 ? "Liberar \(bytes(info.freeable))" : "Revisar")
                }
            } else {
                StorageEmpty()
            }
        }
        // En el widget pequeño iOS solo permite un destino: todo el widget abre la limpieza.
        .widgetURL(WidgetStore.cleanupURL)
    }
}

/// D4 · Panel completo.
struct StoragePanelView: View {
    let entry: StorageEntry
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        if let info = entry.info {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Onda ocupa").font(.caption).foregroundStyle(.secondary)
                    Text(bytes(info.total)).font(.system(size: 32, weight: .heavy))
                }
                Bar(info: info).frame(height: 18)
                ForEach(Array(parts(info).enumerated()), id: \.offset) { index, part in
                    HStack(spacing: 8) {
                        Circle().fill(shade(part.color, index, mode)).frame(width: 10, height: 10)
                        Text(part.name)
                        Spacer()
                        Text(bytes(part.size)).fontWeight(.bold)
                    }
                    .font(.footnote)
                    .frame(maxHeight: .infinity)
                }
                Link(destination: WidgetStore.cleanupURL) {
                    FreeButton(text: info.freeable > 0 ? "Puedes liberar \(bytes(info.freeable))" : "Revisar almacenamiento")
                }
            }
        } else {
            StorageEmpty()
        }
    }
}

struct StorageSmallWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.storageSmallKind, provider: StorageProvider()) { entry in
            StorageSmallView(entry: entry).containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Peso de Onda")
        .description("Cuánto ocupa y cuánto puedes liberar.")
        .supportedFamilies([.systemSmall])
    }
}

struct StoragePanelWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.storagePanelKind, provider: StorageProvider()) { entry in
            StoragePanelView(entry: entry).containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Almacenamiento de Onda")
        .description("Desglose del espacio y acceso a la limpieza.")
        .supportedFamilies([.systemLarge])
    }
}
