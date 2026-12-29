import SwiftUI

/// Busca enlaces y audios repetidos dentro de un chat y borra las copias que elijas.
struct ChatDuplicatesView: View {
    private struct Copy: Identifiable {
        let id: Int64
        let title: String
        let detail: String
        let songId: String?
    }

    private struct Repeated: Identifiable {
        let id: String
        let title: String
        /// La primera es la que se conserva.
        let copies: [Copy]
    }

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var telegram: TelegramService

    @State private var chatId: Int64 = 0
    @State private var links: [Repeated] = []
    @State private var audios: [Repeated] = []
    @State private var selection: Set<Int64> = []
    @State private var scanned = false
    @State private var working = false
    @State private var confirm = false

    var body: some View {
        List {
            Section {
                Picker("Chat", selection: $chatId) {
                    ForEach(store.sources) { Text($0.title).tag($0.id) }
                }
                Button {
                    Task { await scan() }
                } label: {
                    HStack {
                        Label("Escanear chat", systemImage: "magnifyingglass")
                        Spacer()
                        if working { ProgressView() }
                    }
                }
                .disabled(working || !telegram.isReady || chatId == 0)
            } footer: {
                Text(telegram.isReady ? "Se revisan los enlaces y los audios del chat. Nada se borra sin que lo confirmes." : "Conecta Telegram para escanear.")
            }

            if scanned && links.isEmpty && audios.isEmpty {
                Text("No hay repetidos en este chat.").foregroundStyle(Color.secondary)
            }
            section("Enlaces repetidos", links)
            section("Audios repetidos", audios)
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Repetidos en el chat")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if chatId == 0 { chatId = store.defaultChat?.id ?? store.sources.first?.id ?? 0 } }
        .onChange(of: chatId) { links = []; audios = []; selection = []; scanned = false }
        .safeAreaInset(edge: .bottom) {
            if !selection.isEmpty {
                Button {
                    confirm = true
                } label: {
                    Text("Borrar \(selection.count) del chat").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.red)
                .disabled(working)
                .padding()
                .background(.bar)
            }
        }
        .confirmationDialog("¿Borrar \(selection.count) mensajes?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Borrar del chat", role: .destructive) { Task { await delete() } }
        } message: {
            Text("Se borran de Telegram (también para las demás personas del chat) y no se puede deshacer. De cada repetido queda una copia.")
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ groups: [Repeated]) -> some View {
        ForEach(groups) { group in
            Section {
                ForEach(Array(group.copies.enumerated()), id: \.element.id) { index, copy in
                    Button {
                        guard index > 0 else { return }
                        if selection.contains(copy.id) { selection.remove(copy.id) } else { selection.insert(copy.id) }
                    } label: {
                        HStack(spacing: 12) {
                            if index == 0 {
                                Image(systemName: "lock.fill").foregroundStyle(Color.green).frame(width: 24)
                            } else {
                                SelectionCircle(selected: selection.contains(copy.id))
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(copy.title).lineLimit(2)
                                Text(index == 0 ? "Se conserva · \(copy.detail)" : copy.detail)
                                    .font(.footnote).foregroundStyle(Color.secondary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("\(title) · \(group.title)").lineLimit(1)
            }
        }
    }

    private func scan() async {
        working = true
        defer { working = false }
        let chat = chatId
        do {
            let found = try await telegram.messages(in: chat, filter: "searchMessagesFilterUrl")
            var byKey: [String: [Copy]] = [:]
            var dates: [Int64: String] = [:]
            for message in found {
                guard let link = ChatLink(message: message) else { continue }
                dates[link.id] = Date(timeIntervalSince1970: TimeInterval(message.i64("date"))).formatted(date: .abbreviated, time: .shortened)
                byKey[link.key, default: []].append(Copy(id: link.id, title: link.text, detail: dates[link.id] ?? "", songId: nil))
            }
            // Se conserva el enlace más antiguo.
            links = byKey.filter { $0.value.count > 1 }.map { key, copies in
                let sorted = copies.sorted { $0.id < $1.id }
                return Repeated(id: key, title: sorted[0].title.components(separatedBy: "\n")[0], copies: sorted)
            }
            .sorted { $0.title < $1.title }

            let songs = try await telegram.messages(in: chat, filter: "searchMessagesFilterAudio")
                .compactMap { Song.from(message: $0, chatId: chat, chatTitle: "") }
            var bySong: [String: [Song]] = [:]
            for song in songs {
                // Mismo título, artista y duración (con 4 s de margen).
                let key = "\(Song.normalizeTitle(song.title))|\(Song.normalizeArtist(song.artist))|\(Int(song.duration / 4))"
                bySong[key, default: []].append(song)
            }
            audios = bySong.filter { $0.value.count > 1 }.map { key, list in
                // Se conserva la copia que más usas; si da igual, la más antigua.
                let sorted = list.sorted { weight($0.id) != weight($1.id) ? weight($0.id) > weight($1.id) : $0.messageId < $1.messageId }
                let copies = sorted.map { song in
                    Copy(id: song.messageId, title: song.title, detail: "\(song.artist) · \(formatTime(song.duration)) · \(formatBytes(song.size))", songId: song.id)
                }
                return Repeated(id: key, title: sorted[0].title, copies: copies)
            }
            .sorted { $0.title < $1.title }

            selection = Set((links + audios).flatMap { $0.copies.dropFirst().map(\.id) })
            scanned = true
        } catch {
            AppState.shared.showToast("No se pudo leer el chat: \(error.localizedDescription)", isError: true)
        }
    }

    private func weight(_ songId: String) -> Int {
        let song = store.song(songId)
        return (song?.isDownloaded == true ? 8 : 0)
            + (store.isFavorite(songId) ? 4 : 0)
            + (store.playlists.contains { $0.songIds.contains(songId) } ? 2 : 0)
            + ((song?.playCount ?? 0) > 0 ? 1 : 0)
    }

    private func delete() async {
        working = true
        let ids = Array(selection)
        var deleted = Set<Int64>()
        for start in stride(from: 0, to: ids.count, by: 100) {
            let block = Array(ids[start..<min(start + 100, ids.count)])
            do {
                try await telegram.deleteMessages(chatId: chatId, ids: block)
                deleted.formUnion(block)
            } catch {
                AppState.shared.showToast("Telegram no dejó borrar algunos: \(error.localizedDescription)", isError: true)
            }
        }
        // En la biblioteca, las playlists y favoritas pasan a la copia que se quedó.
        var replaced: [String: String] = [:]
        for group in audios {
            guard let keep = group.copies.first?.songId else { continue }
            for copy in group.copies.dropFirst() where deleted.contains(copy.id) {
                if let old = copy.songId { replaced[old] = keep }
            }
        }
        store.replaceSongs(replaced)
        if !deleted.isEmpty { AppState.shared.showToast("Se borraron \(deleted.count) repetidos del chat") }
        await scan()
    }
}
