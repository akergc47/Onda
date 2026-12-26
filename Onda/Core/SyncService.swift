import Foundation
import UIKit

/// Sincronización entre tus dispositivos usando tu propio Telegram:
/// un archivo privado en tus Mensajes guardados con tus chats de música, favoritas, playlists,
/// estadísticas y ajustes. Cada cambio lleva su fecha y gana el más reciente, así nada se pierde.
/// El formato es el mismo que usa Onda en Windows y Android.
@MainActor
final class SyncService: ObservableObject {
    static let shared = SyncService()

    enum Reason { case launch, login, change, manual, periodic, background, scan }

    struct Device: Identifiable {
        let id: String
        let name: String
        let os: String
        let seen: Date?
        let downloaded: [String]
        let isThis: Bool
    }

    private struct Applied {
        var total = 0
        var sources = 0
        var playlists = 0
        var favorites = 0
    }

    @Published private(set) var isSyncing = false
    @Published private(set) var lastError: String?
    @Published private(set) var lastSync: Date?
    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Pref.syncEnabled)
            if enabled && !oldValue { Task { await sync(.manual) } }
        }
    }

    private static let categories = ["sources", "excluded", "ignored", "playlists", "favorites", "genres", "settings", "profile"]
    private static let caption = "🔄 Onda · sincronización de tu música (favoritas, playlists, más escuchadas y ajustes). No lo borres: así todos tus dispositivos tienen lo mismo. #OndaSync"
    private static let imageCaption = "🖼️ Onda · imagen de tus playlists #OndaSync"
    private static let dayMs = 86_400_000

    private var cats: [String: [String: [String: Any]]] = [:]
    private var devicesDoc: [String: [String: Any]] = [:]
    private var statsReset = 0
    private var snap: [String: [String: [String: Any]]] = [:]
    private var ownInit = false
    private var ownReset = 0
    private var ownCounts: [String: [Int]] = [:]
    private var ownPlays: [String: [Int]] = [:]
    private var playlistKeys: [String: String] = [:]
    private(set) var deviceId = ""
    private var account: Int64 = 0
    private var remoteMsgId: Int64 = 0
    private var remoteKey = ""
    private var lastUploadMs = 0
    private var again = false
    private var statsDirty = false
    private var appliedThisLaunch = false
    private var checkTask: Task<Void, Never>?
    private var laterTask: Task<Void, Never>?
    private var images: [String: Data] = [:]
    private var hashCache: [String: String] = [:]
    private var defaultsObserver: NSObjectProtocol?

    private var stateURL: URL { Paths.support.appendingPathComponent("sync-state.json") }

    static var deviceName: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

    private init() {
        enabled = UserDefaults.standard.object(forKey: Pref.syncEnabled) as? Bool ?? true
        loadState()
        if deviceId.isEmpty { deviceId = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16)) }
        // Ajustes, ecualizador y foto también se comparten.
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in SyncService.shared.libraryChanged() }
        }
    }

    // MARK: - Estado guardado

    private func loadState() {
        guard let data = try? Data(contentsOf: stateURL),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        deviceId = json["deviceId"] as? String ?? ""
        account = Int64(Self.num(json["account"]))
        cats = Self.nested(json["cats"])
        snap = Self.nested(json["snap"])
        devicesDoc = Self.dicts(json["devices"])
        statsReset = Self.num(json["statsReset"])
        ownInit = json["ownInit"] as? Bool ?? false
        ownReset = Self.num(json["ownReset"])
        ownCounts = Self.intLists(json["ownCounts"])
        ownPlays = Self.intLists(json["ownPlays"])
        playlistKeys = json["plKeys"] as? [String: String] ?? [:]
        remoteMsgId = Int64(Self.num(json["remoteMsg"]))
        remoteKey = json["remoteKey"] as? String ?? ""
        let last = Self.num(json["lastSync"])
        if last > 0 { lastSync = Date(timeIntervalSince1970: Double(last) / 1000) }
    }

    private func saveState() {
        let json: [String: Any] = [
            "deviceId": deviceId,
            "account": account,
            "cats": cats,
            "snap": snap,
            "devices": devicesDoc,
            "statsReset": statsReset,
            "ownInit": ownInit,
            "ownReset": ownReset,
            "ownCounts": ownCounts,
            "ownPlays": ownPlays,
            "plKeys": playlistKeys,
            "remoteMsg": remoteMsgId,
            "remoteKey": remoteKey,
            "lastSync": Int((lastSync?.timeIntervalSince1970 ?? 0) * 1000),
        ]
        guard JSONSerialization.isValidJSONObject(json), let data = try? JSONSerialization.data(withJSONObject: json) else { return }
        try? data.write(to: stateURL, options: .atomic)
    }

    // MARK: - Avisos de la app

    /// Algo cambió en la biblioteca o en los ajustes: en unos segundos se revisa si hay que compartirlo.
    func libraryChanged() {
        guard enabled, checkTask == nil else { return }
        checkTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            self.checkTask = nil
            if !self.isSyncing, TelegramService.shared.isReady, self.hasLocalChanges() { await self.sync(.change) }
        }
    }

    func recordPlay(_ songId: String) {
        statsDirty = true
        guard ownInit else {
            initOwn() // ya incluye esta reproducción
            return
        }
        let now = Self.nowSec()
        let previous = ownCounts[songId]?.first ?? 0
        ownCounts[songId] = [previous + 1, now]
        ownPlays[songId, default: []].append(now)
    }

    func recordReset() {
        let now = Self.nowMs()
        ownInit = true
        ownReset = now
        ownCounts = [:]
        ownPlays = [:]
        statsReset = now
        statsDirty = true
        saveState()
        later(5)
    }

    func libraryScanned() { later(2) }

    func appPaused() {
        guard enabled, TelegramService.shared.isReady, statsDirty || hasLocalChanges() else { return }
        final class Box { var id: UIBackgroundTaskIdentifier = .invalid }
        let box = Box()
        box.id = UIApplication.shared.beginBackgroundTask(withName: "OndaSync") {
            UIApplication.shared.endBackgroundTask(box.id)
            box.id = .invalid
        }
        Task {
            await sync(.background)
            if box.id != .invalid { UIApplication.shared.endBackgroundTask(box.id) }
        }
    }

    func appResumed() {
        if let lastSync, Date().timeIntervalSince(lastSync) < 120 { return }
        Task { await sync(.periodic) }
    }

    private func later(_ seconds: Double) {
        laterTask?.cancel()
        laterTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self.sync(.change)
        }
    }

    // MARK: - Sincronizar

    func sync(_ reason: Reason = .manual) async {
        guard enabled, TelegramService.shared.isReady else { return }
        if isSyncing {
            again = true
            return
        }
        isSyncing = true
        lastError = nil
        do {
            try await run(reason)
            lastSync = Date()
        } catch {
            lastError = error.localizedDescription
        }
        isSyncing = false
        saveState()
        if again {
            again = false
            later(3)
        }
    }

    private func run(_ reason: Reason) async throws {
        let telegram = TelegramService.shared
        let store = LibraryStore.shared
        let me = telegram.currentUserId
        if me != 0 && account != 0 && account != me {
            // Otra cuenta de Telegram en este iPhone: se empieza de cero.
            cats = [:]; snap = [:]; devicesDoc = [:]; statsReset = 0
            ownInit = false; ownCounts = [:]; ownPlays = [:]; ownReset = 0
            remoteMsgId = 0; remoteKey = ""; playlistKeys = [:]
        }
        if me != 0 { account = me }
        if !ownInit { initOwn() }
        let now = Self.nowMs()

        // 1. Archivos de Onda en tus Mensajes guardados.
        let chatId = try await telegram.savedMessagesChatId()
        let files = try await telegram.listSyncFiles(chatId: chatId)
        let dataFiles = files.filter { $0.name.hasPrefix("onda-sync") }
        var imageFiles: [String: TelegramService.SyncFile] = [:]
        for file in files where file.name.hasPrefix("onda-img-") {
            let hash = String(file.name.dropFirst("onda-img-".count)).components(separatedBy: ".").first ?? ""
            if imageFiles[hash] == nil { imageFiles[hash] = file }
        }

        // 2. Lo que cambió aquí desde la última vez.
        var firstTime: [String] = []
        for c in Self.categories {
            if snap[c] == nil { firstTime.append(c) } else { emitLocal(c, now: now) }
        }

        // 3. Lo que cambió en tus otros dispositivos.
        for file in dataFiles where file.messageId != remoteMsgId {
            guard let data = try? await telegram.downloadFileData(fileId: file.fileId),
                  let remote = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  remote["app"] as? String == "onda" else { continue }
            merge(remote)
            if dataFiles.count == 1 {
                remoteMsgId = file.messageId
                remoteKey = Self.contentHash(remote)
            }
        }

        // 4. Primera vez en este iPhone: lo que ya tenías se suma sin pisar lo de tus otros dispositivos.
        for c in firstTime {
            let local = extract(c)
            var docC = cats[c] ?? [:]
            var snapC: [String: [String: Any]] = [:]
            for (key, value) in local {
                if c != "genres", docC[key] == nil { docC[key] = ["t": 1, "v": value] }
                let entry = docC[key]
                let same = entry.map { Self.canon(Self.entryValue($0)) == Self.canon(value) } ?? false
                snapC[key] = ["h": Self.canon(value), "t": same ? Self.num(entry?["t"]) : 0]
            }
            cats[c] = docC
            snap[c] = snapC
        }

        // 5. Imágenes que hacen falta aquí (portadas de playlists y tu foto).
        let referenced = referencedImages()
        for hash in referenced where images[hash] == nil && localImage(hash) == nil {
            guard let file = imageFiles[hash],
                  let data = try? await telegram.downloadFileData(fileId: file.fileId),
                  ondaHash(data) == hash else { continue }
            images[hash] = data
        }

        // 6. Se aplican aquí los cambios que llegaron.
        let applied = applyAll()
        trimOwn()
        let statsChanged = applyStats()
        devicesDoc[deviceId] = [
            "name": Self.deviceName,
            "os": "ios",
            "seen": Self.num(devicesDoc[deviceId]?["seen"]),
            "reset": ownReset,
            "counts": ownCounts,
            "plays": ownPlays,
            "dl": store.songs.filter(\.isDownloaded).map(\.id),
        ]
        pruneDoc(now: now)
        if applied.total > 0 || statsChanged { store.syncCommit() }

        if applied.sources + applied.playlists + applied.favorites > 0 && (!firstTime.isEmpty || reason == .login) {
            var parts: [String] = []
            if applied.playlists > 0 { parts.append(applied.playlists == 1 ? "1 playlist" : "\(applied.playlists) playlists") }
            if applied.favorites > 0 { parts.append(applied.favorites == 1 ? "1 favorita" : "\(applied.favorites) favoritas") }
            if applied.sources > 0 { parts.append(applied.sources == 1 ? "1 chat de música" : "\(applied.sources) chats de música") }
            AppState.shared.showToast("Llegaron tus datos de tus otros dispositivos: \(parts.joined(separator: ", "))")
        }
        if applied.sources > 0 && !telegram.isSyncing { Task { await telegram.syncAll() } }

        // 7. Se sube la versión unida si cambió algo.
        let key = Self.contentHash(docDictionary())
        let needsUpload = key != remoteKey || dataFiles.count != 1 || dataFiles.first?.messageId != remoteMsgId
        guard needsUpload else {
            statsDirty = false
            return
        }
        let urgent = reason == .manual || reason == .background || reason == .login
        if !urgent && now - lastUploadMs < 30_000 {
            later(30)
            return
        }
        for hash in referenced where imageFiles[hash] == nil {
            guard let data = localImage(hash) ?? images[hash], data.count <= 2 * 1024 * 1024 else { continue }
            if let id = try? await upload(data, name: "onda-img-\(hash).jpg", caption: Self.imageCaption, chatId: chatId) {
                imageFiles[hash] = TelegramService.SyncFile(messageId: id, name: "onda-img-\(hash).jpg", fileId: 0, date: now / 1000)
            }
        }
        var mine = devicesDoc[deviceId] ?? [:]
        mine["seen"] = now
        devicesDoc[deviceId] = mine
        var doc = docDictionary()
        doc["app"] = "onda"
        doc["v"] = 1
        doc["saved"] = now
        doc["by"] = deviceId
        guard JSONSerialization.isValidJSONObject(doc) else { throw TDError(code: 0, message: "No se pudieron preparar tus datos para sincronizar.") }
        let body = try JSONSerialization.data(withJSONObject: doc)
        let newId = try await upload(body, name: "onda-sync.json", caption: Self.caption, chatId: chatId)
        remoteMsgId = newId
        remoteKey = Self.contentHash(doc)
        lastUploadMs = now
        statsDirty = false
        let old = dataFiles.map(\.messageId).filter { $0 != newId }
        let unused = imageFiles.filter { !referenced.contains($0.key) && $0.value.messageId != 0 }.map(\.value.messageId)
        try? await telegram.deleteMessages(chatId: chatId, ids: old + unused)
    }

    private func upload(_ data: Data, name: String, caption: String, chatId: Int64) async throws -> Int64 {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return try await TelegramService.shared.sendDocument(path: url.path, caption: caption, to: chatId)
    }

    private func docDictionary() -> [String: Any] {
        var doc: [String: Any] = ["statsReset": statsReset, "devices": devicesDoc]
        for c in Self.categories { doc[c] = cats[c] ?? [:] }
        return doc
    }

    // MARK: - Unir documentos

    private func merge(_ remote: [String: Any]) {
        for c in Self.categories {
            guard let theirs = remote[c] as? [String: Any] else { continue }
            var mine = cats[c] ?? [:]
            for (key, raw) in theirs {
                guard let entry = raw as? [String: Any] else { continue }
                if let current = mine[key], !Self.wins(entry, over: current) { continue }
                mine[key] = entry
            }
            cats[c] = mine
        }
        if let devices = remote["devices"] as? [String: Any] {
            for (id, raw) in devices where id != deviceId {
                guard let device = raw as? [String: Any] else { continue }
                if let current = devicesDoc[id], Self.num(device["seen"]) < Self.num(current["seen"]) { continue }
                devicesDoc[id] = device
            }
        }
        statsReset = max(statsReset, Self.num(remote["statsReset"]))
    }

    private static func wins(_ a: [String: Any], over b: [String: Any]) -> Bool {
        let ta = num(a["t"])
        let tb = num(b["t"])
        if ta != tb { return ta > tb }
        return canon(entryValue(a)) > canon(entryValue(b))
    }

    private func pruneDoc(now: Int) {
        for c in Self.categories {
            guard var docC = cats[c] else { continue }
            docC = docC.filter { !(Self.entryValue($0.value) == nil && Self.num($0.value["t"]) < now - 180 * Self.dayMs) }
            cats[c] = docC
        }
        devicesDoc = devicesDoc.filter { id, device in
            let seen = Self.num(device["seen"])
            return id == deviceId || seen == 0 || seen >= now - 150 * Self.dayMs
        }
    }

    private static func contentHash(_ doc: [String: Any]) -> String {
        var copy = doc
        copy.removeValue(forKey: "saved")
        copy.removeValue(forKey: "by")
        if let devices = copy["devices"] as? [String: Any] {
            var cleaned: [String: Any] = [:]
            for (id, raw) in devices {
                if var device = raw as? [String: Any] {
                    device.removeValue(forKey: "seen")
                    cleaned[id] = device
                } else {
                    cleaned[id] = raw
                }
            }
            copy["devices"] = cleaned
        }
        return ondaHash(Data(canon(copy).utf8))
    }

    // MARK: - Cambios locales

    private func hasLocalChanges() -> Bool {
        for c in Self.categories {
            guard let snapC = snap[c] else { continue }
            let local = extract(c)
            if c == "genres" {
                for (key, value) in local {
                    if let s = snapC[key], s["h"] as? String != Self.canon(value) { return true }
                }
                continue
            }
            let present = snapC.values.filter { $0["h"] as? String != "null" }.count
            if present != local.count { return true }
            for (key, value) in local {
                guard let s = snapC[key], s["h"] as? String == Self.canon(value) else { return true }
            }
        }
        return false
    }

    private func emitLocal(_ c: String, now: Int) {
        let local = extract(c)
        var snapC = snap[c] ?? [:]
        var docC = cats[c] ?? [:]
        func emit(_ key: String, _ value: Any?) {
            let t = max(now, Self.num(docC[key]?["t"]) + 1)
            docC[key] = ["t": t, "v": value ?? NSNull()]
            snapC[key] = ["h": Self.canon(value), "t": t]
        }
        if c == "genres" {
            for (key, value) in local {
                if let s = snapC[key] {
                    if s["h"] as? String != Self.canon(value) { emit(key, value) }
                } else {
                    snapC[key] = ["h": Self.canon(value), "t": 0]
                }
            }
        } else {
            for (key, value) in local {
                if let s = snapC[key], s["h"] as? String == Self.canon(value) { continue }
                emit(key, value)
            }
            for (key, s) in snapC where local[key] == nil && s["h"] as? String != "null" {
                emit(key, nil)
            }
        }
        snap[c] = snapC
        cats[c] = docC
    }

    // MARK: - Valores locales

    private func extract(_ c: String) -> [String: Any] {
        let store = LibraryStore.shared
        var out: [String: Any] = [:]
        switch c {
        case "sources":
            for s in store.sources { out[String(s.id)] = ["title": s.title, "kind": s.kind, "saved": s.isSavedMessages ?? false] }
        case "excluded":
            for s in store.excluded { out[s.id] = true }
        case "ignored":
            for key in store.ignoredDuplicates { out[key] = true }
        case "favorites":
            for id in store.favorites { out[id] = true }
        case "playlists":
            for pl in store.playlists {
                out[playlistKey(pl)] = [
                    "name": pl.name,
                    "details": pl.details,
                    "songs": pl.songIds,
                    "created": Int(pl.createdAt.timeIntervalSince1970 * 1000),
                    "kind": pl.kind.map { $0 as Any } ?? NSNull(),
                    "cover": coverHash(pl),
                ] as [String: Any]
            }
        case "genres":
            for s in store.songs { out[s.id] = s.genre ?? "" }
        case "settings":
            out = settingsValues()
        case "profile":
            out = ["photo": profileHash(), "custom": ProfileStore.shared.usesCustom]
        default:
            break
        }
        return out
    }

    private func playlistKey(_ pl: Playlist) -> String {
        if let kind = pl.kind { return kind }
        return playlistKeys[pl.id.uuidString] ?? pl.id.uuidString.lowercased()
    }

    private func settingsValues() -> [String: Any] {
        let d = UserDefaults.standard
        return [
            "library.hideDuplicates": d.bool(forKey: Pref.hideDuplicates),
            "lyrics.show": d.bool(forKey: Pref.showLyrics),
            "lyrics.withDownloads": d.bool(forKey: Pref.lyricsWithDownloads),
            "favorites.autoDownload": d.bool(forKey: Pref.favoritesAutoDownload),
            "yt.apiKey": d.string(forKey: Pref.ytApiKey) ?? "",
            "yt.region": d.string(forKey: Pref.ytRegion) ?? "MX",
            "songs.sort": d.string(forKey: Pref.songsSort) ?? "recent",
            "discover.genre": d.string(forKey: DiscoverService.genrePref) ?? "",
            "discover.linkKind": d.string(forKey: DiscoverService.linkPref) ?? "",
            "library.defaultChat": d.integer(forKey: Pref.defaultChat),
            "eq": AudioPlayer.shared.eqSyncValue,
        ]
    }

    private func fileHash(_ url: URL) -> String {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]), let size = values.fileSize else { return "" }
        let cacheKey = "\(url.path)|\(size)|\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        if let hit = hashCache[cacheKey] { return hit }
        guard let data = try? Data(contentsOf: url) else { return "" }
        let hash = ondaHash(data)
        hashCache[cacheKey] = hash
        return hash
    }

    private func coverHash(_ pl: Playlist) -> String {
        guard let key = pl.coverKey, ArtworkCache.shared.hasFile(key) else { return "" }
        return fileHash(ArtworkCache.shared.diskURL(key))
    }

    private func profileHash() -> String {
        ProfileStore.shared.hasCustom ? fileHash(Paths.profileCustomFile) : ""
    }

    private func referencedImages() -> Set<String> {
        var out = Set<String>()
        for entry in (cats["playlists"] ?? [:]).values {
            if let value = Self.entryValue(entry) as? [String: Any], let cover = value["cover"] as? String, !cover.isEmpty { out.insert(cover) }
        }
        if let entry = cats["profile"]?["photo"], let photo = Self.entryValue(entry) as? String, !photo.isEmpty { out.insert(photo) }
        return out
    }

    private func localImage(_ hash: String) -> Data? {
        var urls = LibraryStore.shared.playlists.compactMap { $0.coverKey }.filter { ArtworkCache.shared.hasFile($0) }.map { ArtworkCache.shared.diskURL($0) }
        if ProfileStore.shared.hasCustom { urls.append(Paths.profileCustomFile) }
        for url in urls where fileHash(url) == hash {
            return try? Data(contentsOf: url)
        }
        return nil
    }

    // MARK: - Aplicar cambios que llegaron

    private func applyAll() -> Applied {
        var result = Applied()
        let store = LibraryStore.shared
        for c in Self.categories {
            let docC = cats[c] ?? [:]
            var snapC = snap[c] ?? [:]
            var appliedKeys: [String] = []
            let keys = c == "profile" ? ["photo", "custom"].filter { docC[$0] != nil } : Array(docC.keys)
            var sources = store.sources
            var favorites = store.favorites
            var ignored = store.ignoredDuplicates
            var playlists = store.playlists
            var genres: [String: String?] = [:]
            var toRemove: [String] = []
            var toRestore: [String] = []
            for key in keys {
                guard let entry = docC[key] else { continue }
                let t = Self.num(entry["t"])
                if let s = snapC[key], Self.num(s["t"]) >= t { continue }
                let value = Self.entryValue(entry)
                var ok = true
                switch c {
                case "sources":
                    applySource(key, value, &sources, &result)
                case "excluded":
                    ok = applyExcluded(key, value, &toRemove, &toRestore)
                case "ignored":
                    if value as? Bool == true { ignored.insert(key) } else { ignored.remove(key) }
                case "playlists":
                    ok = applyPlaylist(key, value, &playlists, &result)
                case "favorites":
                    if value as? Bool == true {
                        if favorites.insert(key).inserted { result.favorites += 1 }
                    } else {
                        favorites.remove(key)
                    }
                case "genres":
                    if store.song(key) == nil {
                        ok = false
                    } else {
                        let genre = value as? String ?? ""
                        genres.updateValue(genre.isEmpty ? nil : genre, forKey: key)
                    }
                case "settings":
                    applySetting(key, value)
                case "profile":
                    ok = applyProfile(key, value)
                default:
                    break
                }
                if ok {
                    appliedKeys.append(key)
                    result.total += 1
                }
            }
            switch c {
            case "sources": if sources != store.sources { store.syncSetSources(sources) }
            case "ignored": if ignored != store.ignoredDuplicates { store.syncSetIgnored(ignored) }
            case "favorites": if favorites != store.favorites { store.syncSetFavorites(favorites) }
            case "playlists": if playlists != store.playlists { store.syncSetPlaylists(playlists) }
            case "genres": if !genres.isEmpty { store.syncSetGenres(genres) }
            case "excluded":
                if !toRemove.isEmpty { store.removeSongs(toRemove, quiet: true) }
                if !toRestore.isEmpty { store.restoreExcluded(toRestore, quiet: true) }
            default: break
            }
            guard !appliedKeys.isEmpty else { continue }
            let after = extract(c)
            for key in appliedKeys {
                snapC[key] = ["h": after[key].map { Self.canon($0) } ?? "null", "t": Self.num(docC[key]?["t"])]
            }
            snap[c] = snapC
        }
        store.syncEnsureFavoritesPlaylist()
        return result
    }

    private func applySource(_ key: String, _ value: Any?, _ sources: inout [SourceChat], _ result: inout Applied) {
        guard let id = Int64(key) else { return }
        let index = sources.firstIndex { $0.id == id }
        guard let dict = value as? [String: Any] else {
            if let index { sources.remove(at: index) }
            return
        }
        let title = dict["title"] as? String ?? "Chat"
        let kind = dict["kind"] as? String ?? "Chat"
        let saved = dict["saved"] as? Bool ?? false
        if let index {
            sources[index].title = title
            sources[index].kind = kind
            sources[index].isSavedMessages = saved
        } else {
            sources.append(SourceChat(id: id, title: title, kind: kind, photoFileId: nil, isSavedMessages: saved))
            result.sources += 1
        }
    }

    private func applyExcluded(_ id: String, _ value: Any?, _ toRemove: inout [String], _ toRestore: inout [String]) -> Bool {
        let store = LibraryStore.shared
        let isExcluded = store.excluded.contains { $0.id == id }
        if value as? Bool == true {
            if isExcluded { return true }
            guard store.song(id) != nil else { return false } // todavía no llega: se intenta después
            toRemove.append(id)
            return true
        }
        if isExcluded { toRestore.append(id) }
        return true
    }

    private func applyPlaylist(_ key: String, _ value: Any?, _ playlists: inout [Playlist], _ result: inout Applied) -> Bool {
        let index = playlists.firstIndex { playlistKey($0) == key }
        guard let dict = value as? [String: Any] else {
            if let index {
                if let cover = playlists[index].coverKey { ArtworkCache.shared.remove(cover) }
                playlists.remove(at: index)
            }
            return true
        }
        let name = dict["name"] as? String ?? "Playlist"
        let details = dict["details"] as? String ?? ""
        let songIds = (dict["songs"] as? [Any] ?? []).compactMap { $0 as? String }
        let kind = dict["kind"] as? String
        let created = Self.num(dict["created"])
        var playlist: Playlist
        if let index {
            playlist = playlists[index]
        } else {
            let id: UUID
            if kind == nil, let parsed = UUID(uuidString: key) { id = parsed } else { id = UUID() }
            if kind == nil && id.uuidString.lowercased() != key.lowercased() { playlistKeys[id.uuidString] = key }
            playlist = Playlist(
                id: id, name: name, details: details, songIds: songIds,
                createdAt: created > 0 ? Date(timeIntervalSince1970: Double(created) / 1000) : Date(),
                updatedAt: Date(), coverKey: nil, kind: kind
            )
            result.playlists += 1
        }
        playlist.name = name
        playlist.details = details
        playlist.songIds = songIds
        playlist.kind = kind
        playlist.updatedAt = Date()
        var ok = true
        let cover = dict["cover"] as? String ?? ""
        if cover != coverHash(playlist) {
            if cover.isEmpty {
                if let old = playlist.coverKey {
                    ArtworkCache.shared.remove(old)
                    playlist.coverKey = nil
                }
            } else if let data = images[cover] {
                let coverKey = "playlist-\(playlist.id.uuidString)"
                ArtworkCache.shared.storeData(data, for: coverKey)
                playlist.coverKey = coverKey
            } else {
                ok = false // la imagen llegará en la siguiente sincronización
            }
        }
        if let index {
            playlists[index] = playlist
        } else {
            let insertAt = kind == PlaylistKind.favorites ? 0 : (playlists.first?.isFavorites == true ? 1 : 0)
            playlists.insert(playlist, at: min(insertAt, playlists.count))
        }
        return ok
    }

    private func applySetting(_ key: String, _ value: Any?) {
        guard let value, !(value is NSNull) else { return }
        let d = UserDefaults.standard
        switch key {
        case "library.hideDuplicates":
            if let v = value as? Bool, LibraryStore.shared.hideDuplicates != v { LibraryStore.shared.hideDuplicates = v }
        case "lyrics.show":
            if let v = value as? Bool { d.set(v, forKey: Pref.showLyrics) }
        case "lyrics.withDownloads":
            if let v = value as? Bool { d.set(v, forKey: Pref.lyricsWithDownloads) }
        case "favorites.autoDownload":
            if let v = value as? Bool { d.set(v, forKey: Pref.favoritesAutoDownload) }
        case "yt.apiKey":
            if let v = value as? String, YouTubeService.shared.apiKey != v { YouTubeService.shared.apiKey = v }
        case "yt.region":
            if let v = value as? String, !v.isEmpty { d.set(v, forKey: Pref.ytRegion) }
        case "songs.sort":
            if let v = value as? String, !v.isEmpty { d.set(v, forKey: Pref.songsSort) }
        case "discover.genre":
            if let v = value as? String {
                d.set(v, forKey: DiscoverService.genrePref)
                DiscoverService.shared.objectWillChange.send()
            }
        case "discover.linkKind":
            if let v = value as? String, !v.isEmpty { d.set(v, forKey: DiscoverService.linkPref) }
        case "library.defaultChat":
            if let v = value as? NSNumber {
                d.set(v.intValue, forKey: Pref.defaultChat)
                LibraryStore.shared.objectWillChange.send()
            }
        case "eq":
            if let v = value as? [String: Any] { AudioPlayer.shared.applySyncedEQ(v) }
        default:
            break
        }
    }

    private func applyProfile(_ key: String, _ value: Any?) -> Bool {
        let profile = ProfileStore.shared
        if key == "photo" {
            let hash = value as? String ?? ""
            if hash == profileHash() { return true }
            if hash.isEmpty {
                if profile.hasCustom { profile.removeCustomPhoto() }
                return true
            }
            guard let data = images[hash] else { return false }
            profile.setCustomPhotoData(data)
            return true
        }
        if key == "custom", let flag = value as? Bool {
            if flag {
                if profile.hasCustom && !profile.usesCustom { profile.useCustomPhoto() }
            } else if profile.usesCustom {
                profile.useTelegramPhoto()
            }
        }
        return true
    }

    // MARK: - Estadísticas (cada dispositivo cuenta lo suyo y se suman)

    private func initOwn() {
        let store = LibraryStore.shared
        var counts: [String: [Int]] = [:]
        for s in store.songs where s.playCount > 0 {
            counts[s.id] = [s.playCount, Int(s.lastPlayed?.timeIntervalSince1970 ?? 0)]
        }
        var plays: [String: [Int]] = [:]
        for event in store.plays { plays[event.s, default: []].append(Int(event.d.timeIntervalSince1970)) }
        ownCounts = counts
        ownPlays = plays
        ownInit = true
    }

    private func trimOwn() {
        let cutoff = Self.nowSec() - 120 * 86400
        var all: [(String, Int)] = []
        for (id, list) in ownPlays {
            for sec in list where sec >= cutoff { all.append((id, sec)) }
        }
        all.sort { $0.1 < $1.1 }
        if all.count > 6000 { all = Array(all.suffix(6000)) }
        var rebuilt: [String: [Int]] = [:]
        for (id, sec) in all { rebuilt[id, default: []].append(sec) }
        ownPlays = rebuilt
    }

    private func applyStats() -> Bool {
        let cutoff = Self.nowSec() - 120 * 86400
        // Si en otro dispositivo reiniciaste las estadísticas, aquí también se reinician.
        if statsReset > ownReset {
            let resetSec = statsReset / 1000
            var kept: [String: [Int]] = [:]
            var counts: [String: [Int]] = [:]
            for (id, list) in ownPlays {
                let after = list.filter { $0 > resetSec }
                guard !after.isEmpty else { continue }
                kept[id] = after
                counts[id] = [after.count, after.max() ?? 0]
            }
            ownPlays = kept
            ownCounts = counts
            ownReset = statsReset
            ownInit = true
        }
        var totals: [String: (count: Int, last: Int)] = [:]
        var events: [(String, Int)] = []
        func addCounts(_ counts: [String: [Int]]) {
            for (id, value) in counts where !value.isEmpty {
                var total = totals[id] ?? (count: 0, last: 0)
                total.count += value[0]
                if value.count > 1, value[1] > total.last { total.last = value[1] }
                totals[id] = total
            }
        }
        func addPlays(_ plays: [String: [Int]], minSec: Int) {
            for (id, list) in plays {
                for sec in list where sec > minSec && sec >= cutoff { events.append((id, sec)) }
            }
        }
        addCounts(ownCounts)
        addPlays(ownPlays, minSec: 0)
        for (id, device) in devicesDoc where id != deviceId {
            if Self.num(device["reset"]) >= statsReset { addCounts(Self.intLists(device["counts"])) }
            addPlays(Self.intLists(device["plays"]), minSec: statsReset / 1000)
        }
        events.sort { $0.1 < $1.1 }
        if events.count > 8000 { events = Array(events.suffix(8000)) }
        let plays = events.map { PlayEvent(s: $0.0, d: Date(timeIntervalSince1970: TimeInterval($0.1))) }
        var recent: [String] = []
        var seen = Set<String>()
        for event in plays.reversed() where recent.count < 40 {
            if seen.insert(event.s).inserted { recent.append(event.s) }
        }
        let store = LibraryStore.shared
        let changed = store.syncApplyStats(totals: totals, plays: plays, recent: recent)
        if !appliedThisLaunch || store.monthlyTop.isEmpty {
            store.refreshMonthlyTop()
            appliedThisLaunch = true
        }
        return changed
    }

    // MARK: - Dispositivos

    var devices: [Device] {
        devicesDoc.map { id, device in
            let seen = Self.num(device["seen"])
            return Device(
                id: id,
                name: device["name"] as? String ?? "Dispositivo",
                os: device["os"] as? String ?? "",
                seen: seen > 0 ? Date(timeIntervalSince1970: Double(seen) / 1000) : nil,
                downloaded: (device["dl"] as? [Any] ?? []).compactMap { $0 as? String },
                isThis: id == deviceId
            )
        }
        .sorted { a, b in
            if a.isThis != b.isThis { return a.isThis }
            return (a.seen ?? .distantPast) > (b.seen ?? .distantPast)
        }
    }

    /// Canciones que tienes descargadas en otro dispositivo y aquí todavía no.
    func missingDownloads(_ device: Device) -> [Song] {
        device.downloaded.compactMap { LibraryStore.shared.song($0) }.filter { !$0.isDownloaded }
    }

    // MARK: - Utilidades

    private static func nowMs() -> Int { Int(Date().timeIntervalSince1970 * 1000) }
    private static func nowSec() -> Int { Int(Date().timeIntervalSince1970) }

    static func num(_ value: Any?) -> Int {
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s) ?? 0 }
        return 0
    }

    private static func entryValue(_ entry: [String: Any]) -> Any? {
        guard let value = entry["v"], !(value is NSNull) else { return nil }
        return value
    }

    private static func intLists(_ value: Any?) -> [String: [Int]] {
        guard let dict = value as? [String: Any] else { return [:] }
        var out: [String: [Int]] = [:]
        for (key, raw) in dict { out[key] = (raw as? [Any] ?? []).map { num($0) } }
        return out
    }

    private static func dicts(_ value: Any?) -> [String: [String: Any]] {
        guard let dict = value as? [String: Any] else { return [:] }
        var out: [String: [String: Any]] = [:]
        for (key, raw) in dict { if let inner = raw as? [String: Any] { out[key] = inner } }
        return out
    }

    private static func nested(_ value: Any?) -> [String: [String: [String: Any]]] {
        guard let dict = value as? [String: Any] else { return [:] }
        var out: [String: [String: [String: Any]]] = [:]
        for (key, raw) in dict { out[key] = dicts(raw) }
        return out
    }

    /// JSON con las claves ordenadas: el mismo valor da el mismo texto.
    static func canon(_ value: Any?) -> String {
        // Texto simple (lo más común): rápido y siempre igual.
        if let text = value as? String {
            var out = "\""
            for scalar in text.unicodeScalars {
                switch scalar {
                case "\"": out += "\\\""
                case "\\": out += "\\\\"
                case "\n": out += "\\n"
                case "\r": out += "\\r"
                case "\t": out += "\\t"
                default:
                    if scalar.value < 0x20 { out += String(format: "\\u%04x", scalar.value) } else { out.unicodeScalars.append(scalar) }
                }
            }
            return out + "\""
        }
        let wrapped: [String: Any] = ["x": value ?? NSNull()]
        guard JSONSerialization.isValidJSONObject(wrapped),
              let data = try? JSONSerialization.data(withJSONObject: wrapped, options: [.sortedKeys, .withoutEscapingSlashes]),
              var text = String(data: data, encoding: .utf8) else { return "invalid" }
        // {"x":VALOR} → VALOR
        if text.hasPrefix("{\"x\":") && text.hasSuffix("}") {
            text = String(text.dropFirst(5).dropLast())
        }
        return text
    }
}
