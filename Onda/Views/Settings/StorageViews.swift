import SwiftUI

// MARK: - Almacenamiento

struct StorageView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var telegram: TelegramService
    @ObservedObject private var lyrics = LyricsStore.shared

    @State private var music: Int64 = 0
    @State private var lyricsSize: Int64 = 0
    @State private var covers: Int64 = 0
    @State private var cache: Int64 = 0
    @State private var working = false
    @State private var confirmLighten = false

    var body: some View {
        let total = music + lyricsSize + covers + cache
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(formatBytes(total)).font(.title.bold())
                        Text("usados por Onda").foregroundStyle(Color.secondary)
                    }
                    StorageBar(segments: [
                        (music, Theme.accent),
                        (lyricsSize, Color.purple),
                        (covers, Color.orange),
                        (cache, Color.blue),
                    ])
                    .frame(height: 14)
                }
                .padding(.vertical, 6)
                storageRow("Música descargada", music, Theme.accent)
                storageRow("Letras (\(lyrics.storedIds.count))", lyricsSize, Color.purple)
                storageRow("Portadas", covers, Color.orange)
                storageRow("Caché de Telegram", cache, Color.blue)
            }

            Section {
                Button {
                    AppState.shared.openCleanup()
                } label: {
                    SettingsLabel(title: "Canciones sin escuchar", icon: "sparkles", color: Color.pink)
                }
                Button {
                    confirmLighten = true
                } label: {
                    HStack {
                        SettingsLabel(title: "Aligerar la app", icon: "leaf.fill", color: Color.mint)
                        if working { ProgressView() }
                    }
                }
                Button {
                    run {
                        await telegram.clearTelegramCache()
                        AppState.shared.showToast("Caché de Telegram vaciada")
                    }
                } label: {
                    SettingsLabel(title: "Vaciar caché de Telegram", icon: "paperplane.fill", color: Color.blue)
                }
                Button {
                    run {
                        await store.clearCoverCache()
                        AppState.shared.showToast("Portadas borradas; se volverán a bajar cuando las veas")
                    }
                } label: {
                    SettingsLabel(title: "Borrar portadas guardadas", icon: "photo.stack", color: Color.orange)
                }
                NavigationLink {
                    ManageContentView(kind: .downloads)
                } label: {
                    SettingsLabel(title: "Administrar descargas", icon: "arrow.down.circle.fill", color: Color.green)
                }
                NavigationLink {
                    ManageContentView(kind: .lyrics)
                } label: {
                    SettingsLabel(title: "Administrar letras", icon: "quote.bubble.fill", color: Color.purple)
                }
            } header: {
                Text("Liberar espacio")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Almacenamiento")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(working)
        .task { await refresh() }
        .refreshable { await refresh() }
        .confirmationDialog("¿Aligerar la app?", isPresented: $confirmLighten, titleVisibility: .visible) {
            Button("Aligerar") {
                run {
                    let freed = await store.lighten()
                    AppState.shared.showToast(freed > 0 ? "Se liberaron \(formatBytes(freed))" : "La app ya estaba ligera")
                }
            }
        } message: {
            Text("Se vacía la caché de Telegram, se borran portadas que ya no se usan y letras de canciones sin descargar. Tus descargas y playlists no se tocan.")
        }
    }

    private func storageRow(_ title: String, _ size: Int64, _ color: Color) -> some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(title)
            Spacer()
            Text(formatBytes(size)).foregroundStyle(Color.secondary)
        }
    }

    private func run(_ work: @escaping () async -> Void) {
        working = true
        Task {
            await work()
            await refresh()
            working = false
        }
    }

    private func refresh() async {
        music = await store.offlineSize()
        lyricsSize = await lyrics.totalSize()
        let coversDir = Paths.coversDir
        covers = await Task.detached(priority: .utility) { Paths.directorySize(coversDir) }.value
        cache = await telegram.telegramCacheSize()
    }
}

/// Barra horizontal dividida por colores según el espacio de cada cosa.
struct StorageBar: View {
    let segments: [(Int64, Color)]

    var body: some View {
        GeometryReader { geo in
            let total = max(1, segments.reduce(Int64(0)) { $0 + $1.0 })
            HStack(spacing: 2) {
                ForEach(segments.indices, id: \.self) { i in
                    let fraction = CGFloat(segments[i].0) / CGFloat(total)
                    if fraction > 0 {
                        Rectangle()
                            .fill(segments[i].1)
                            .frame(width: max(3, (geo.size.width - 6) * fraction))
                    }
                }
                Spacer(minLength: 0)
            }
            .background(Color(.tertiarySystemFill))
            .clipShape(Capsule())
        }
    }
}

// MARK: - Administrar letras o descargas

enum ManagedContent {
    case lyrics, downloads

    var title: String { self == .lyrics ? "Letras guardadas" : "Descargas" }
    var noun: String { self == .lyrics ? "letras" : "descargas" }
    var icon: String { self == .lyrics ? "quote.bubble.fill" : "arrow.down.circle.fill" }
}

struct ManageContentView: View {
    let kind: ManagedContent

    @EnvironmentObject private var store: LibraryStore
    @ObservedObject private var lyrics = LyricsStore.shared
    @State private var groupKind: GroupKind = .chat
    @State private var size: Int64 = 0
    @State private var confirmAll = false
    @State private var groupToDelete: SongGroup? = nil

    private var items: [Song] {
        switch kind {
        case .lyrics: return store.songs.filter { lyrics.hasStored($0.id) }
        case .downloads: return store.songs.filter { $0.isDownloaded }
        }
    }

    var body: some View {
        let list = items
        let groups = store.groups(of: list, by: groupKind)
        List {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: kind.icon)
                        .font(.title)
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(songCountText(list.count)).font(.headline)
                        Text("\(formatBytes(size)) en este iPhone")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                    }
                }
                .padding(.vertical, 4)
                Button(role: .destructive) {
                    confirmAll = true
                } label: {
                    Label("Eliminar todas las \(kind.noun)", systemImage: "trash")
                }
                .disabled(list.isEmpty)
            } footer: {
                Text(kind == .lyrics
                     ? "Las letras se guardan comprimidas (pocos KB cada una). Si las borras, se vuelven a buscar cuando tengas internet."
                     : "Las canciones siguen en tu biblioteca; solo se borra el archivo del iPhone.")
            }

            Section {
                Picker("Agrupar por", selection: $groupKind) {
                    ForEach(GroupKind.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                if groups.isEmpty {
                    Text("No hay \(kind.noun) en ningún grupo.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
                ForEach(groups) { group in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.title).lineLimit(1)
                            Text(songCountText(group.songs.count))
                                .font(.footnote)
                                .foregroundStyle(Color.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            groupToDelete = group
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(Color.red)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("Eliminar por grupo")
            }

            Section {
                NavigationLink {
                    ContentPickerView(kind: kind)
                } label: {
                    Label("Elegir una por una", systemImage: "checklist")
                }
                .disabled(list.isEmpty)
            } header: {
                Text("Una por una")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: list.count) { size = await currentSize() }
        .confirmationDialog("¿Eliminar todas las \(kind.noun)?", isPresented: $confirmAll, titleVisibility: .visible) {
            Button("Eliminar \(songCountText(list.count))", role: .destructive) {
                delete(list.map(\.id))
            }
        }
        .confirmationDialog(
            "¿Eliminar las \(kind.noun) de «\(groupToDelete?.title ?? "")»?",
            isPresented: Binding(get: { groupToDelete != nil }, set: { if !$0 { groupToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Eliminar \(songCountText(groupToDelete?.songs.count ?? 0))", role: .destructive) {
                if let group = groupToDelete { delete(group.songs.map(\.id)) }
                groupToDelete = nil
            }
        }
    }

    private func delete(_ ids: [String]) {
        switch kind {
        case .lyrics: lyrics.delete(ids)
        case .downloads: store.removeDownloads(ids)
        }
        AppState.shared.showToast("Se eliminaron \(ids.count) \(kind.noun)")
        Task { size = await currentSize() }
    }

    private func currentSize() async -> Int64 {
        switch kind {
        case .lyrics: return await lyrics.totalSize()
        case .downloads: return await store.offlineSize()
        }
    }
}

/// Selección una por una de letras o descargas para borrar.
struct ContentPickerView: View {
    let kind: ManagedContent

    @EnvironmentObject private var store: LibraryStore
    @ObservedObject private var lyrics = LyricsStore.shared
    @State private var selection: Set<String> = []
    @State private var query = ""
    @State private var confirm = false

    var body: some View {
        let all = kind == .lyrics ? store.songs.filter { lyrics.hasStored($0.id) } : store.songs.filter { $0.isDownloaded }
        let list = SongSort.title.sort(all.filter { $0.matches(query) })
        List {
            ForEach(list) { song in
                SongRow(song: song, selected: selection.contains(song.id))
                    .onTapGesture {
                        if selection.contains(song.id) { selection.remove(song.id) } else { selection.insert(song.id) }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            remove([song.id])
                        } label: {
                            Label("Eliminar", systemImage: "trash")
                        }
                    }
            }
        }
        .listStyle(.plain)
        .overlay {
            if list.isEmpty {
                ContentUnavailableView("Nada por aquí", systemImage: kind.icon)
            }
        }
        .searchable(text: $query, prompt: "Buscar")
        .navigationTitle(selection.isEmpty ? "Elegir \(kind.noun)" : "\(selection.count) seleccionadas")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selection.count == list.count && !list.isEmpty ? "Ninguna" : "Todas") {
                    selection = selection.count == list.count ? [] : Set(list.map(\.id))
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !selection.isEmpty {
                ActionBar {
                    ActionBarButton(title: "Eliminar \(selection.count) \(kind.noun)", icon: "trash", destructive: true) {
                        confirm = true
                    }
                }
            }
        }
        .confirmationDialog("¿Eliminar \(selection.count) \(kind.noun)?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Eliminar", role: .destructive) {
                remove(Array(selection))
                selection = []
            }
        }
    }

    private func remove(_ ids: [String]) {
        switch kind {
        case .lyrics: lyrics.delete(ids)
        case .downloads: store.removeDownloads(ids)
        }
        AppState.shared.showToast("Se eliminaron \(ids.count) \(kind.noun)")
    }
}

// MARK: - Canciones quitadas

struct RemovedSongsView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var selection: Set<String> = []

    var body: some View {
        let removed = store.excluded
        List {
            Section {
                ForEach(removed) { song in
                    HStack(spacing: 12) {
                        SelectionCircle(selected: selection.contains(song.id))
                        ArtworkView(song: song, size: 40, cornerRadius: 6)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title).lineLimit(1)
                            Text("\(song.artist) · \(song.sourceTitle)")
                                .font(.footnote)
                                .foregroundStyle(Color.secondary)
                                .lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if selection.contains(song.id) { selection.remove(song.id) } else { selection.insert(song.id) }
                    }
                    .swipeActions {
                        Button {
                            store.restoreExcluded([song.id])
                        } label: {
                            Label("Restaurar", systemImage: "arrow.uturn.backward")
                        }
                        .tint(Color.green)
                    }
                }
            } footer: {
                Text("Estas canciones no se vuelven a agregar al sincronizar. Restaura las que quieras de vuelta en tu biblioteca.")
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if removed.isEmpty {
                ContentUnavailableView("Nada quitado", systemImage: "checkmark.circle", description: Text("Las canciones que quites de tu biblioteca aparecerán aquí."))
            }
        }
        .navigationTitle("Canciones quitadas")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selection.count == removed.count && !removed.isEmpty ? "Ninguna" : "Todas") {
                    selection = selection.count == removed.count ? [] : Set(removed.map(\.id))
                }
                .disabled(removed.isEmpty)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !selection.isEmpty {
                ActionBar {
                    ActionBarButton(title: "Restaurar \(selection.count)", icon: "arrow.uturn.backward.circle") {
                        store.restoreExcluded(Array(selection))
                        selection = []
                    }
                }
            }
        }
    }
}
