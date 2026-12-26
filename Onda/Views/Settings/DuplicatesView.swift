import SwiftUI

struct DuplicateReview: Identifiable {
    let id = UUID()
    let groups: [[Song]]
}

/// Busca canciones repetidas (en el mismo chat o en chats distintos).
struct DuplicatesView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var review: DuplicateReview? = nil

    var body: some View {
        let groups = store.duplicateGroups
        List {
            Section {
                Toggle(isOn: $store.hideDuplicates) {
                    SettingsLabel(title: "No repetir canciones duplicadas", icon: "square.on.square", color: Color.indigo)
                }
            } footer: {
                Text("Con esto activado, solo ves y escuchas una versión de cada canción. Aquí puedes elegir cuál conservar y quitar las demás de tu biblioteca.")
            }

            if groups.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(Color.green)
                        Text("No hay canciones duplicadas").font(.headline)
                        Text("Revisamos el archivo, el título, el artista y la duración.")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                }
            } else {
                Section {
                    Button {
                        review = DuplicateReview(groups: groups)
                    } label: {
                        HStack {
                            Image(systemName: "rectangle.on.rectangle.angled")
                                .font(.title3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Revisar una por una").font(.headline)
                                Text("\(groups.count) canciones con copias")
                                    .font(.subheadline)
                                    .foregroundStyle(Color.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundStyle(Color.secondary)
                        }
                        .foregroundStyle(Theme.accent)
                    }
                }

                Section("Canciones repetidas") {
                    ForEach(groups.map { SongGroup(title: $0.first?.title ?? "", songs: $0) }) { group in
                        Button {
                            review = DuplicateReview(groups: [group.songs])
                        } label: {
                            HStack(spacing: 14) {
                                ZStack {
                                    ForEach(Array(group.songs.prefix(3).enumerated()), id: \.element.id) { offset, song in
                                        ArtworkView(song: song, size: 44, cornerRadius: 7)
                                            .offset(x: CGFloat(offset) * 7, y: CGFloat(offset) * -4)
                                            .zIndex(Double(3 - offset))
                                    }
                                }
                                .frame(width: 62, height: 52, alignment: .leading)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(group.title)
                                        .foregroundStyle(Color.primary)
                                        .lineLimit(1)
                                    Text("\(group.songs.count) copias · \(Set(group.songs.map(\.sourceTitle)).count) chat(s)")
                                        .font(.footnote)
                                        .foregroundStyle(Color.secondary)
                                }
                            }
                        }
                    }
                }
            }

            if !store.ignoredDuplicates.isEmpty {
                Section {
                    Button("Volver a revisar las que marqué como distintas") {
                        store.resetIgnoredDuplicates()
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Duplicados")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $review) { item in
            DuplicateCompareView(groups: item.groups)
                .withAppEnvironment()
        }
    }
}

/// Comparación lado a lado. Toca la portada de la versión que quieres conservar.
struct DuplicateCompareView: View {
    let groups: [[Song]]

    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var chosen: String? = nil
    @State private var keptCount = 0
    @State private var removedCount = 0

    var body: some View {
        NavigationStack {
            Group {
                if index < groups.count {
                    compare(groups[index])
                        .id(index)
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
                } else {
                    finished
                }
            }
            .navigationTitle(index < groups.count ? "\(index + 1) de \(groups.count)" : "Listo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
        .sensoryFeedback(.success, trigger: keptCount)
    }

    private func compare(_ group: [Song]) -> some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    Text("¿Con cuál te quedas?")
                        .font(.title2.bold())
                    Text("Toca la portada de la versión que quieres conservar.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 8)

                if group.count == 2 {
                    HStack(alignment: .top, spacing: 12) {
                        card(group[0], in: group)
                        card(group[1], in: group)
                    }
                    .padding(.horizontal, 16)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(group) { song in
                                card(song, in: group)
                                    .frame(width: 176)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }

                HStack(spacing: 12) {
                    Button {
                        store.ignoreDuplicateGroup(group.map(\.id))
                        advance()
                    } label: {
                        Text("Son distintas")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PillButtonStyle())
                    Button {
                        advance()
                    } label: {
                        Text("Omitir")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PillButtonStyle())
                }
                .padding(.horizontal, 16)
                .disabled(chosen != nil)
            }
            .padding(.bottom, 24)
        }
    }

    private func card(_ song: Song, in group: [Song]) -> some View {
        let isChosen = chosen == song.id
        let isDiscarded = chosen != nil && !isChosen
        let bestKbps = group.map { $0.isLossless ? 10_000 : ($0.bitrateKbps ?? 0) }.max() ?? 0
        let isBest = (song.isLossless ? 10_000 : (song.bitrateKbps ?? 0)) == bestKbps && bestKbps > 0
        return VStack(alignment: .leading, spacing: 10) {
            ArtworkView(song: song, cornerRadius: 14)
                .overlay {
                    if isChosen {
                        ZStack {
                            Color.black.opacity(0.25)
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 54, weight: .bold))
                                .foregroundStyle(Color.white, Color.green)
                                .transition(.scale(scale: 0.3).combined(with: .opacity))
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    } else if isDiscarded {
                        ZStack {
                            Color.black.opacity(0.45)
                            Image(systemName: "trash.fill")
                                .font(.system(size: 34, weight: .bold))
                                .foregroundStyle(Color.white)
                                .transition(.scale(scale: 1.6).combined(with: .opacity))
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .onTapGesture { choose(song, in: group) }

            VStack(alignment: .leading, spacing: 7) {
                infoRow("Canción", song.title)
                infoRow("Artista(s)", song.artistList.isEmpty ? song.artist : song.artistList.joined(separator: ", "))
                infoRow("Álbum", song.album ?? "—")
                infoRow("Duración", formatTime(song.duration))
                infoRow("Calidad", song.qualityLabel, highlight: isBest && group.count > 1)
                infoRow("Peso", formatBytes(song.size))
                infoRow("Chat", song.sourceTitle)
            }
            HStack(spacing: 6) {
                if song.isDownloaded {
                    tag("Descargada", color: Color.green)
                }
                if isBest && group.count > 1 {
                    tag("Mejor calidad", color: Theme.accent)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(isChosen ? Color.green : Color.clear, lineWidth: 2.5)
        )
        .scaleEffect(isDiscarded ? 0.9 : (isChosen ? 1.03 : 1))
        .opacity(isDiscarded ? 0.4 : 1)
        .grayscale(isDiscarded ? 1 : 0)
        .animation(.spring(response: 0.28, dampingFraction: 0.72), value: chosen)
    }

    private func infoRow(_ label: String, _ value: String, highlight: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.secondary)
            Text(value)
                .font(.subheadline.weight(highlight ? .bold : .regular))
                .foregroundStyle(highlight ? Theme.accent : Color.primary)
                .lineLimit(2)
        }
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
    }

    private var finished: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(Color.green)
            Text("¡Listo!").font(.title.bold())
            Text(keptCount == 0 ? "No se quitó ninguna canción." : "Conservaste \(songCountText(keptCount)) y se quitaron \(removedCount) copias.")
                .foregroundStyle(Color.secondary)
                .multilineTextAlignment(.center)
            Button("Cerrar") { dismiss() }
                .buttonStyle(PrimaryButtonStyle())
                .frame(maxWidth: 240)
                .padding(.top, 8)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func choose(_ song: Song, in group: [Song]) {
        guard chosen == nil else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) { chosen = song.id }
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            store.keepOnly(song.id, from: group.map(\.id))
            keptCount += 1
            removedCount += group.count - 1
            advance()
        }
    }

    private func advance() {
        withAnimation(.easeInOut(duration: 0.3)) {
            chosen = nil
            index += 1
        }
    }
}
