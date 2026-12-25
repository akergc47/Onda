import AVFoundation
import Foundation
import MediaPlayer

/// Calidad con la que se guardan las canciones pesadas.
enum ImportQuality: Int, CaseIterable, Identifiable {
    case light = 160, high = 256, original = 0
    static let key = "import.quality"
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .light: return "Ligera · AAC 160 kbps"
        case .high: return "Alta · AAC 256 kbps"
        case .original: return "Original · sin convertir"
        }
    }
    static var current: ImportQuality {
        ImportQuality(rawValue: UserDefaults.standard.object(forKey: key) as? Int ?? 160) ?? .light
    }
}

struct AudioTags: Sendable {
    var title: String?
    var artist: String?
    var album: String?
    var genre: String?
    var artwork: Data?
    var duration: Double = 0
}

struct ImportError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Trae música a Onda (Archivos, enlace directo o la app Música) y la guarda en el iPhone.
@MainActor
final class Importer: ObservableObject {
    static let shared = Importer()

    @Published private(set) var isWorking = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var current = ""
    @Published private(set) var failures: [String] = []

    private enum Job {
        case file(URL, move: Bool)
        case link(URL)
        case music(MPMediaItem)
        case online(Song)
    }

    private var jobs: [Job] = []
    private var scoped: [URL] = []
    private var playlists: [URL] = []
    private var added = 0
    private var skipped = 0

    // MARK: Entradas

    func importPicked(_ urls: [URL]) {
        var found: [Job] = []
        for url in urls {
            if url.startAccessingSecurityScopedResource() { scoped.append(url) }
            for file in expand(url) {
                let ext = file.pathExtension.lowercased()
                if ext == "m3u" || ext == "m3u8" {
                    playlists.append(file)
                } else if Song.playableExtensions.contains(ext) {
                    found.append(.file(file, move: false))
                }
            }
        }
        start(found, emptyMessage: "No encontré audio compatible en lo que elegiste")
    }

    func download(link: String) {
        guard let url = URL(string: link.trimmed), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            AppState.shared.showToast("Ese enlace no es válido", isError: true)
            return
        }
        start([.link(url)], emptyMessage: "")
    }

    /// Descarga una canción de música libre.
    func downloadOnline(_ list: [Song]) {
        let free = list.filter { $0.remote?.url != nil }
        guard !free.isEmpty else { return }
        AppState.shared.showToast("Descargando \(songCountText(free.count))…")
        start(free.map { .online($0) }, emptyMessage: "")
    }

    func downloadOnline(_ song: Song) {
        AppState.shared.showToast("Descargando «\(song.title)»…")
        start([.online(song)], emptyMessage: "")
    }

    func importFromMusic(_ items: [MPMediaItem]) {
        let copyable = items.filter { $0.assetURL != nil && !$0.hasProtectedAsset }
        start(copyable.map { .music($0) }, emptyMessage: "No hay canciones que se puedan copiar")
    }

    /// Archivos que copiaste a la carpeta de Onda (desde la computadora o la app Archivos).
    func scanDocuments() {
        let known = Set(LibraryStore.shared.songs.compactMap(\.localFileName))
        let offline = Paths.offlineDir.resolvingSymlinksInPath().path
        var found: [Job] = []
        for file in expand(Paths.documents) where Song.playableExtensions.contains(file.pathExtension.lowercased()) {
            if file.resolvingSymlinksInPath().deletingLastPathComponent().path == offline && known.contains(file.lastPathComponent) { continue }
            found.append(.file(file, move: true))
        }
        start(found, emptyMessage: "No hay archivos nuevos en la carpeta de Onda")
    }

    private func expand(_ url: URL) -> [URL] {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return [url] }
        guard isDirectory.boolValue else { return [url] }
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        return walker.compactMap { $0 as? URL }.filter { !$0.hasDirectoryPath }
    }

    // MARK: Cola

    private func start(_ new: [Job], emptyMessage: String) {
        if new.isEmpty && playlists.isEmpty {
            if !emptyMessage.isEmpty { AppState.shared.showToast(emptyMessage, isError: true) }
            if !isWorking { releaseScoped() }
            return
        }
        jobs.append(contentsOf: new)
        total += new.count
        guard !isWorking else { return }
        isWorking = true
        failures = []
        Task { await run() }
    }

    private func run() async {
        while !jobs.isEmpty {
            let job = jobs.removeFirst()
            do {
                if try await process(job) { added += 1 } else { skipped += 1 }
            } catch {
                failures.append("\(current): \(error.localizedDescription)")
            }
            done += 1
        }
        let lists = playlists
        playlists = []
        for list in lists { makePlaylist(list) }
        releaseScoped()
        var text = "Se agregaron \(songCountText(added))"
        if skipped > 0 { text += " · \(skipped) ya estaban" }
        if !failures.isEmpty { text += " · \(failures.count) con error" }
        AppState.shared.showToast(text, isError: added == 0 && !failures.isEmpty)
        isWorking = false
        done = 0
        total = 0
        added = 0
        skipped = 0
        current = ""
        if !jobs.isEmpty { start([], emptyMessage: "") }
    }

    private func releaseScoped() {
        for url in scoped { url.stopAccessingSecurityScopedResource() }
        scoped = []
    }

    /// Devuelve false si la canción ya estaba.
    private func process(_ job: Job) async throws -> Bool {
        switch job {
        case .file(let url, let move):
            current = url.lastPathComponent
            return try await store(url, name: url.lastPathComponent, origin: "Archivos", move: move)
        case .link(let url):
            current = url.lastPathComponent
            let (temp, response) = try await URLSession.shared.download(from: url)
            defer { try? FileManager.default.removeItem(at: temp) }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw ImportError(message: "El servidor no entregó el archivo.")
            }
            var name = response.suggestedFilename ?? url.lastPathComponent
            if !Song.playableExtensions.contains((name as NSString).pathExtension.lowercased()) {
                let mime = response.mimeType ?? ""
                guard mime.hasPrefix("audio/"), !Song.unsupportedMimes.contains(mime) else {
                    throw ImportError(message: "El enlace no es un archivo de audio directo.")
                }
                name = (name as NSString).deletingPathExtension + "." + Song.fileExtension(forMime: mime)
            }
            current = name
            let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + (name as NSString).pathExtension)
            try FileManager.default.moveItem(at: temp, to: local)
            defer { try? FileManager.default.removeItem(at: local) }
            return try await store(local, name: name, origin: "Enlace", move: false)
        case .online(let song):
            current = song.title
            guard let address = song.remote?.url, let url = URL(string: address), url.scheme == "https" else {
                throw ImportError(message: "Esta canción no se puede descargar.")
            }
            let key = "web-\(ondaHash(Data(address.utf8)))"
            if LibraryStore.shared.hasImport(key) { return false }
            let (temp, response) = try await URLSession.shared.download(from: url)
            defer { try? FileManager.default.removeItem(at: temp) }
            let mime = response.mimeType ?? ""
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  !mime.hasPrefix("text/"), !Song.unsupportedMimes.contains(mime) else {
                throw ImportError(message: "El servidor no entregó un audio compatible.")
            }
            let ext = Song.fileExtension(forMime: mime)
            let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
            try FileManager.default.moveItem(at: temp, to: local)
            defer { try? FileManager.default.removeItem(at: local) }
            var tags = await Self.readTags(local)
            tags.title = song.title
            tags.artist = song.artist
            if tags.duration <= 0 { tags.duration = song.duration }
            if let art = song.remote?.artwork, let artURL = URL(string: art) {
                tags.artwork = (try? await URLSession.shared.data(from: artURL))?.0
            }
            return try await store(local, name: "\(Paths.sanitizeFileName("\(song.artist) - \(song.title)")).\(ext)",
                                   origin: "Música libre", move: false, tags: tags, key: key)
        case .music(let item):
            let title = item.title ?? "Audio sin título"
            current = title
            guard let asset = item.assetURL else { throw ImportError(message: "Está protegida o solo en la nube.") }
            let key = "musica-\(item.persistentID)"
            if LibraryStore.shared.hasImport(key) { return false }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
            defer { try? FileManager.default.removeItem(at: temp) }
            try await Self.exportM4A(asset, to: temp)
            var tags = AudioTags()
            tags.title = item.title
            tags.artist = item.artist
            tags.album = item.albumTitle
            tags.genre = item.genre
            tags.duration = item.playbackDuration
            tags.artwork = item.artwork?.image(at: CGSize(width: 640, height: 640))?.jpegData(compressionQuality: 0.8)
            let name = "\(Paths.sanitizeFileName(title)).m4a"
            return try await store(temp, name: name, origin: "App Música", move: false, tags: tags, key: key)
        }
    }

    private func store(_ source: URL, name: String, origin: String, move: Bool, tags given: AudioTags? = nil, key: String? = nil) async throws -> Bool {
        let fm = FileManager.default
        let size = Int64((try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let identity = key ?? "\(size)-\(name.lowercased())"
        if LibraryStore.shared.hasImport(identity) { return false }
        var tags: AudioTags
        if let given { tags = given } else { tags = await Self.readTags(source) }

        Paths.ensure(Paths.offlineDir)
        let ext = (name as NSString).pathExtension.lowercased()
        let base = Paths.sanitizeFileName((name as NSString).deletingPathExtension)
        let quality = ImportQuality.current
        let lossless = ["flac", "wav", "wave", "aif", "aiff", "aifc", "alac", "caf"].contains(ext)
        let kbps = tags.duration > 1 ? Int(Double(size) * 8 / tags.duration / 1000) : 0
        // Solo se convierte lo pesado: recomprimir un MP3 o AAC ligero solo le quita calidad.
        let convert = quality != .original && (lossless || kbps > quality.rawValue + 96)

        var finalName = "\(base).\(ext)"
        if convert { finalName = "\(base).m4a" }
        var number = 2
        let originPath = source.resolvingSymlinksInPath().path
        func isSource(_ candidate: String) -> Bool {
            Paths.offlineDir.appendingPathComponent(candidate).resolvingSymlinksInPath().path == originPath
        }
        while fm.fileExists(atPath: Paths.offlineDir.appendingPathComponent(finalName).path),
              !(move && !convert && isSource(finalName)) {
            finalName = "\(base) (\(number)).\(convert ? "m4a" : ext)"
            number += 1
        }
        let destination = Paths.offlineDir.appendingPathComponent(finalName)
        if convert {
            do {
                try await Self.transcode(source, to: destination, kbps: quality.rawValue)
            } catch {
                try? fm.removeItem(at: destination)
                throw error
            }
            if move { try? fm.removeItem(at: source) }
        } else if move {
            if !isSource(finalName) { try fm.moveItem(at: source, to: destination) }
        } else {
            try fm.copyItem(at: source, to: destination)
        }
        LibraryStore.shared.addImported(file: destination, originalName: name, tags: tags, origin: origin, identity: identity)
        return true
    }

    private func makePlaylist(_ url: URL) {
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return }
        let library = LibraryStore.shared.songs
        var ids: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let entry = line.trimmed
            guard !entry.isEmpty, !entry.hasPrefix("#") else { continue }
            let file = (entry.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
            let base = (file.removingPercentEncoding ?? file) as NSString
            let wanted = base.deletingPathExtension.lowercased()
            if let song = library.first(where: { ($0.fileName as NSString).deletingPathExtension.lowercased() == wanted }) {
                ids.append(song.id)
            }
        }
        guard !ids.isEmpty else { return }
        LibraryStore.shared.createPlaylist(name: url.deletingPathExtension().lastPathComponent, songIds: ids)
    }

    // MARK: Audio

    static func readTags(_ url: URL) async -> AudioTags {
        let asset = AVURLAsset(url: url)
        var tags = AudioTags()
        if let duration = try? await asset.load(.duration), duration.seconds.isFinite { tags.duration = duration.seconds }
        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                guard let key = item.commonKey else { continue }
                if key == .commonKeyTitle { tags.title = try? await item.load(.stringValue) }
                else if key == .commonKeyArtist { tags.artist = try? await item.load(.stringValue) }
                else if key == .commonKeyAlbumName { tags.album = try? await item.load(.stringValue) }
                else if key == .commonKeyArtwork { tags.artwork = try? await item.load(.dataValue) }
            }
        }
        if let all = try? await asset.load(.metadata) {
            let identifiers: [AVMetadataIdentifier] = [.id3MetadataContentType, .iTunesMetadataUserGenre, .quickTimeMetadataGenre]
            for identifier in identifiers {
                if let item = AVMetadataItem.metadataItems(from: all, filteredByIdentifier: identifier).first,
                   let value = try? await item.load(.stringValue), !value.hasPrefix("("), Int(value) == nil {
                    tags.genre = value
                    break
                }
            }
        }
        return tags
    }

    private static func exportM4A(_ source: URL, to destination: URL) async throws {
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: source), presetName: AVAssetExportPresetAppleM4A) else {
            throw ImportError(message: "No se pudo copiar.")
        }
        session.outputURL = destination
        session.outputFileType = .m4a
        await session.export()
        if session.status != .completed { throw session.error ?? ImportError(message: "No se pudo copiar.") }
    }

    private static func transcode(_ source: URL, to destination: URL, kbps: Int) async throws {
        let asset = AVURLAsset(url: source)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw ImportError(message: "El archivo no tiene audio.") }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        let writer = try AVAssetWriter(outputURL: destination, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: kbps * 1000,
        ])
        input.expectsMediaDataInRealTime = false
        reader.add(output)
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else {
            throw reader.error ?? writer.error ?? ImportError(message: "No se pudo convertir.")
        }
        writer.startSession(atSourceTime: .zero)
        let queue = DispatchQueue(label: "onda.convertir")
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: queue) {
                while input.isReadyForMoreMediaData {
                    if let buffer = output.copyNextSampleBuffer(), input.append(buffer) { continue }
                    input.markAsFinished()
                    continuation.resume()
                    return
                }
            }
        }
        if reader.status == .failed || writer.status == .failed {
            writer.cancelWriting()
            throw reader.error ?? writer.error ?? ImportError(message: "No se pudo convertir.")
        }
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? ImportError(message: "No se pudo convertir.") }
    }
}
