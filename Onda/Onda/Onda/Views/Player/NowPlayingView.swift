import SwiftUI
import AVKit
import MediaPlayer

struct NowPlayingView: View {
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var background: [Color] = [Color(white: 0.28), Color(white: 0.07)]
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0
    @State private var showQueue = false
    @State private var showEqualizer = false
    @State private var showSleep = false
    @State private var playlistSong: Song? = nil

    var body: some View {
        ZStack {
            LinearGradient(colors: background, startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            if let song = player.current {
                VStack(spacing: 0) {
                    Capsule()
                        .fill(Color.white.opacity(0.35))
                        .frame(width: 40, height: 5)
                        .padding(.top, 10)
                        .onTapGesture { dismiss() }

                    Spacer(minLength: 16)

                    ArtworkView(song: song, cornerRadius: 14)
                        .shadow(color: Color.black.opacity(0.45), radius: 26, y: 14)
                        .scaleEffect(player.isPlaying || player.isLoading ? 1 : 0.82)
                        .animation(.spring(response: 0.45, dampingFraction: 0.72), value: player.isPlaying)
                        .frame(maxWidth: 380)

                    Spacer(minLength: 20)

                    titleRow(song)
                    progressBar.padding(.top, 20)
                    controls.padding(.top, 22)
                    volumeRow.padding(.top, 24)
                    bottomBar.padding(.top, 22).padding(.bottom, 10)
                }
                .padding(.horizontal, 28)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "music.note")
                        .font(.system(size: 44))
                    Text("No hay nada en reproducción")
                        .font(.headline)
                }
                .foregroundStyle(Color.white.opacity(0.7))
            }
        }
        .foregroundStyle(Color.white)
        .environment(\.colorScheme, .dark)
        .presentationDragIndicator(.hidden)
        .task(id: player.current?.id) { await refreshBackground() }
        .sheet(isPresented: $showQueue) { QueueView().withAppEnvironment() }
        .sheet(isPresented: $showEqualizer) { EqualizerView().withAppEnvironment() }
        .sheet(item: $playlistSong) { song in
            AddToPlaylistSheet(songs: [song]).withAppEnvironment()
        }
        .confirmationDialog("Temporizador para dormir", isPresented: $showSleep, titleVisibility: .visible) {
            Button("15 minutos") { player.setSleepTimer(minutes: 15) }
            Button("30 minutos") { player.setSleepTimer(minutes: 30) }
            Button("45 minutos") { player.setSleepTimer(minutes: 45) }
            Button("1 hora") { player.setSleepTimer(minutes: 60) }
            Button("Al terminar la canción") { player.setSleepTimer(minutes: 0) }
            if player.hasSleepTimer {
                Button("Desactivar temporizador", role: .destructive) { player.setSleepTimer(minutes: nil) }
            }
        } message: {
            if let end = player.sleepTimerEnd {
                Text("Se detendrá a las \(end.formatted(date: .omitted, time: .shortened)).")
            } else if player.sleepAtTrackEnd {
                Text("Se detendrá al terminar la canción.")
            } else {
                Text("La música se pausará automáticamente.")
            }
        }
    }

    // MARK: Título

    private func titleRow(_ song: Song) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(song.title)
                    .font(.title3.weight(.bold))
                    .lineLimit(1)
                Text(song.artist)
                    .font(.title3)
                    .foregroundStyle(Color.white.opacity(0.62))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if song.isDownloaded {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.body)
                    .foregroundStyle(Color.white.opacity(0.55))
            } else if let progress = store.downloadProgress[song.id] {
                DownloadRing(progress: progress)
            }
            Menu {
                SongMenuItems(song: song, onAddToPlaylist: { playlistSong = $0 })
            } label: {
                Image(systemName: "ellipsis")
                    .font(.headline)
                    .foregroundStyle(Color.white)
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.16), in: Circle())
            }
        }
    }

    // MARK: Barra de progreso

    private var progressBar: some View {
        let total = max(player.duration, 0.01)
        let value = scrubbing ? scrubValue : player.currentTime
        return VStack(spacing: 6) {
            GeometryReader { geo in
                let width = geo.size.width
                let fraction = CGFloat(min(max(value / total, 0), 1))
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.22))
                    Capsule()
                        .fill(Color.white.opacity(scrubbing ? 0.95 : 0.72))
                        .frame(width: max(0, width * fraction))
                }
                .frame(height: scrubbing ? 12 : 7)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            if !scrubbing { scrubbing = true }
                            let f = min(max(gesture.location.x / max(width, 1), 0), 1)
                            scrubValue = Double(f) * total
                        }
                        .onEnded { _ in
                            player.seek(to: scrubValue)
                            scrubbing = false
                        }
                )
            }
            .frame(height: 26)
            .animation(.easeOut(duration: 0.15), value: scrubbing)

            HStack {
                Text(formatTime(value))
                Spacer()
                Text("-" + formatTime(max(0, total - value)))
            }
            .font(.caption.weight(.medium).monospacedDigit())
            .foregroundStyle(Color.white.opacity(0.55))
        }
    }

    // MARK: Controles

    private var controls: some View {
        HStack {
            Spacer()
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 34))
                    .frame(width: 64, height: 64)
            }
            Spacer()
            Button {
                player.togglePlay()
            } label: {
                ZStack {
                    if player.isLoading {
                        ProgressView()
                            .controlSize(.large)
                            .tint(Color.white)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 52))
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 80, height: 80)
            }
            Spacer()
            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 34))
                    .frame(width: 64, height: 64)
            }
            Spacer()
        }
        .foregroundStyle(Color.white)
        .buttonStyle(PressScaleStyle())
        .sensoryFeedback(.selection, trigger: player.isPlaying)
    }

    // MARK: Volumen

    private var volumeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill")
                .font(.caption)
            SystemVolumeSlider()
                .frame(height: 34)
            Image(systemName: "speaker.wave.3.fill")
                .font(.caption)
        }
        .foregroundStyle(Color.white.opacity(0.6))
    }

    // MARK: Barra inferior

    private var bottomBar: some View {
        HStack(spacing: 0) {
            Button {
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .foregroundStyle(player.shuffle ? Theme.accent : Color.white.opacity(0.7))
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            Button {
                player.cycleRepeat()
            } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .foregroundStyle(player.repeatMode == .off ? Color.white.opacity(0.7) : Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            RoutePickerButton()
                .frame(width: 34, height: 34)
                .frame(maxWidth: .infinity)
            Button {
                showSleep = true
            } label: {
                Image(systemName: player.hasSleepTimer ? "moon.zzz.fill" : "moon.zzz")
                    .foregroundStyle(player.hasSleepTimer ? Theme.accent : Color.white.opacity(0.7))
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            Button {
                showEqualizer = true
            } label: {
                Image(systemName: "slider.vertical.3")
                    .foregroundStyle(player.eqEnabled ? Theme.accent : Color.white.opacity(0.7))
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            Button {
                showQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .foregroundStyle(Color.white.opacity(0.7))
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
        }
        .font(.title3)
        .buttonStyle(PressScaleStyle())
    }

    // MARK: Fondo con los colores de la portada

    private func refreshBackground() async {
        guard let song = player.current else { return }
        let best = await ArtworkCache.shared.bestImage(for: song)
        var image = best.image
        if image == nil || best.isMini {
            if let fetched = await TelegramService.shared.fetchCover(for: song) { image = fetched }
        }
        guard let source = image else {
            let colors = Theme.palette(for: song.artist)
            withAnimation(.easeInOut(duration: 0.6)) {
                background = [colors[0].opacity(0.9), colors[1].opacity(0.6)]
            }
            return
        }
        let colors = await Task.detached(priority: .userInitiated) {
            ColorExtractor.gradientColors(from: source)
        }.value
        guard player.current?.id == song.id else { return }
        withAnimation(.easeInOut(duration: 0.6)) {
            background = colors.map { Color(uiColor: $0) }
        }
    }
}

// MARK: - Selector de salida (Bluetooth / AirPlay)

struct RoutePickerButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor.white.withAlphaComponent(0.75)
        view.activeTintColor = Theme.accentUI
        view.prioritizesVideoDevices = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

// MARK: - Volumen del sistema

struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.tintColor = .white
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

// MARK: - Cola de reproducción

struct QueueView: View {
    @EnvironmentObject private var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let upcoming = player.upNext
        NavigationStack {
            List {
                if let current = player.current {
                    Section("Reproduciendo ahora") {
                        SongRow(song: current)
                    }
                }
                Section {
                    if upcoming.isEmpty {
                        Text("No hay más canciones en la cola.")
                            .foregroundStyle(Color.secondary)
                    }
                    ForEach(Array(upcoming.enumerated()), id: \.offset) { offset, song in
                        SongRow(song: song)
                            .onTapGesture { player.jumpToUpNext(offset) }
                    }
                    .onDelete { player.removeFromUpNext(at: $0) }
                    .onMove { player.moveUpNext(from: $0, to: $1) }
                } header: {
                    HStack {
                        Text("A continuación")
                        Spacer()
                        Button {
                            player.toggleShuffle()
                        } label: {
                            Image(systemName: "shuffle")
                                .foregroundStyle(player.shuffle ? Theme.accent : Color.secondary)
                        }
                        Button {
                            player.cycleRepeat()
                        } label: {
                            Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                                .foregroundStyle(player.repeatMode == .off ? Color.secondary : Theme.accent)
                        }
                        .padding(.leading, 12)
                    }
                    .font(.body)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Cola")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
    }
}
