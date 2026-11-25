import SwiftUI

/// Letra que sigue el tiempo de la canción (estilo karaoke). Toca una línea para saltar a ese momento.
struct LyricsPanel: View {
    let song: Song

    @EnvironmentObject private var player: AudioPlayer
    @Environment(\.compactUI) private var compact
    @State private var lyrics: Lyrics? = nil
    @State private var loading = true
    @State private var current: Int? = nil

    var body: some View {
        Group {
            if loading {
                ProgressView()
                    .tint(Color.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let lyrics {
                if lyrics.isInstrumental {
                    message(icon: "pianokeys", title: "Instrumental", detail: "Esta canción no tiene letra.")
                } else if lyrics.isSynced {
                    synced(lyrics)
                } else {
                    plain(lyrics.plain)
                }
            } else {
                message(icon: "quote.bubble", title: "Sin letra", detail: "No encontramos la letra de esta canción. Si no tienes internet, solo verás las letras de tus canciones descargadas.")
            }
        }
        .onReceive(PlaybackClock.shared.$time) { time in
            guard let lyrics, lyrics.isSynced else { return }
            let index = lyrics.currentIndex(at: time + 0.25)
            if index != current { current = index }
        }
        .task(id: song.id) {
            loading = true
            lyrics = nil
            current = nil
            lyrics = await LyricsStore.shared.lyrics(for: song)
            if let loaded = lyrics, loaded.isSynced {
                current = loaded.currentIndex(at: PlaybackClock.shared.time + 0.25)
            }
            loading = false
        }
    }

    private func synced(_ lyrics: Lyrics) -> some View {
        let fontSize: CGFloat = compact ? 22 : 27
        return ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: compact ? 14 : 20) {
                    Color.clear.frame(height: 40)
                    ForEach(lyrics.lines) { line in
                        let isCurrent = line.id == current
                        let isPast = (current ?? -1) > line.id
                        Text(line.text.isEmpty ? "♪" : line.text)
                            .font(.system(size: fontSize, weight: .bold))
                            .foregroundStyle(Color.white.opacity(isCurrent ? 1 : (isPast ? 0.32 : 0.45)))
                            .scaleEffect(isCurrent ? 1 : 0.95, anchor: .leading)
                            .blur(radius: isCurrent ? 0 : 0.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .id(line.id)
                            .onTapGesture {
                                player.seek(to: line.time)
                                if !player.isPlaying { player.play() }
                            }
                            .animation(.easeOut(duration: 0.3), value: isCurrent)
                    }
                    Text("Letras: LRCLIB")
                        .font(.caption2)
                        .foregroundStyle(Color.white.opacity(0.35))
                        .padding(.top, 20)
                    Color.clear.frame(height: 160)
                }
            }
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: Color.clear, location: 0),
                        .init(color: Color.black, location: 0.08),
                        .init(color: Color.black, location: 0.82),
                        .init(color: Color.clear, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .onChange(of: current) { _, newValue in
                guard let newValue else { return }
                withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) {
                    proxy.scrollTo(newValue, anchor: UnitPoint(x: 0.5, y: 0.3))
                }
            }
            .onAppear {
                if let current { proxy.scrollTo(current, anchor: UnitPoint(x: 0.5, y: 0.3)) }
            }
        }
    }

    private func plain(_ text: String) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                Text(text)
                    .font(.system(size: compact ? 18 : 21, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .lineSpacing(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Letra sin sincronizar · LRCLIB")
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.35))
            }
            .padding(.vertical, 24)
        }
    }

    private func message(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .semibold))
            Text(title).font(.headline)
            Text(detail)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .opacity(0.7)
        }
        .foregroundStyle(Color.white.opacity(0.8))
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
