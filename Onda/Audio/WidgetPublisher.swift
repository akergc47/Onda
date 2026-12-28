import Combine
import Foundation
import UIKit
import WidgetKit

/// Mantiene al día lo que muestra el widget y atiende sus botones.
@MainActor
final class WidgetPublisher {
    static let shared = WidgetPublisher()

    private var subscriptions: Set<AnyCancellable> = []
    private var coversTask: Task<Void, Never>?

    func start() {
        WidgetBridge.handler = { command in
            await WidgetPublisher.shared.handle(command)
        }
        let player = AudioPlayer.shared
        Publishers.CombineLatest3(player.$queue, player.$index, player.$isPlaying)
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { _ in Task { @MainActor in WidgetPublisher.shared.publish() } }
            .store(in: &subscriptions)
    }

    private func handle(_ command: WidgetCommand) async {
        let player = AudioPlayer.shared
        // Si iOS abrió la app solo para el widget, Telegram todavía se está conectando.
        let telegram = TelegramService.shared
        telegram.startIfPossible()
        var waited = 0
        while !telegram.isReady, waited < 32, player.needsTelegram(for: command) {
            try? await Task.sleep(nanoseconds: 250_000_000)
            waited += 1
        }
        switch command {
        case .previous: player.previous()
        case .toggle: player.togglePlay()
        case .next: player.next()
        case .play(let id): player.jump(toSongId: id)
        }
        // Si la app se abrió solo para esto, espera a que el audio arranque.
        await player.waitUntilLoaded()
        publish()
    }

    func publish() {
        let player = AudioPlayer.shared
        let upcoming = player.upNext.filter { player.isPlayable($0) }.prefix(WidgetStore.maxUpNext)
        let songs = (player.current.map { [$0] } ?? []) + upcoming

        var state = WidgetState()
        state.current = player.current.map(entry)
        state.isPlaying = player.isPlaying
        state.upNext = upcoming.map(entry)
        write(state)

        // Las portadas que falten se preparan aparte y el widget se vuelve a dibujar.
        coversTask?.cancel()
        coversTask = Task {
            var added = false
            for song in songs {
                guard !Task.isCancelled, let file = self.coverURL(song.id),
                      !FileManager.default.fileExists(atPath: file.path) else { continue }
                var image = await ArtworkCache.shared.bestImage(for: song).image
                guard let image,
                      let data = image.resized(maxSide: 300).jpegData(compressionQuality: 0.7) else { continue }
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
                added = true
            }
            guard added, !Task.isCancelled else { return }
            var updated = state
            updated.current = player.current.map(self.entry)
            updated.upNext = upcoming.map(self.entry)
            self.write(updated)
            self.prune(keeping: Set(songs.map { self.coverName($0.id) }))
        }
    }

    private func write(_ state: WidgetState) {
        guard state != WidgetStore.load() else { return }
        WidgetStore.save(state)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
    }

    private func entry(_ song: Song) -> WidgetSong {
        let exists = coverURL(song.id).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        return WidgetSong(id: song.id, title: song.title, artist: song.artist, art: exists ? coverName(song.id) : nil)
    }

    private func coverName(_ id: String) -> String {
        let safe = String(id.map { $0.isLetter || $0.isNumber ? $0 : "-" }).suffix(80)
        return "\(safe).jpg"
    }

    private func coverURL(_ id: String) -> URL? {
        WidgetStore.folder?.appendingPathComponent(coverName(id))
    }

    private func prune(keeping names: Set<String>) {
        guard let folder = WidgetStore.folder,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == "jpg" && !names.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
