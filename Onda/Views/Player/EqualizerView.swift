import SwiftUI

/// Ecualizador como hoja (desde el reproductor).
struct EqualizerView: View {
    var body: some View {
        NavigationStack {
            EqualizerPanel(showsDoneButton: true)
        }
    }
}

/// Contenido del ecualizador (se usa en el reproductor y en Configuración).
struct EqualizerPanel: View {
    var showsDoneButton = false

    @EnvironmentObject private var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss
    @State private var showSave = false
    @State private var presetName = ""

    var body: some View {
            VStack(spacing: 18) {
                Toggle(isOn: $player.eqEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ecualizador").font(.headline)
                        Text(currentPresetName).font(.subheadline).foregroundStyle(Color.secondary)
                    }
                }
                .tint(Theme.accent)
                .padding(16)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                EQCurveView(gains: player.eqGains)
                    .frame(height: 96)
                    .opacity(player.eqEnabled ? 1 : 0.35)

                presets

                bands
                    .disabled(!player.eqEnabled)
                    .opacity(player.eqEnabled ? 1 : 0.4)

                preampRow
                    .disabled(!player.eqEnabled)
                    .opacity(player.eqEnabled ? 1 : 0.4)

                HStack {
                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { player.resetEQ() }
                    } label: {
                        Label("Restablecer", systemImage: "arrow.counterclockwise")
                    }
                    Spacer()
                    Button {
                        presetName = ""
                        showSave = true
                    } label: {
                        Label("Guardar preset", systemImage: "square.and.arrow.down")
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accent)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .navigationTitle("Ecualizador")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if showsDoneButton {
                        Button("OK") { dismiss() }.fontWeight(.semibold)
                    }
                }
            }
            .alert("Guardar preset", isPresented: $showSave) {
                TextField("Nombre del preset", text: $presetName)
                Button("Cancelar", role: .cancel) {}
                Button("Guardar") { player.saveCustomPreset(named: presetName) }
            } message: {
                Text("Guarda tu ajuste actual para usarlo después.")
            }
    }

    private var currentPresetName: String {
        guard let id = player.eqPresetId else { return "Personalizado" }
        return player.allPresets.first { $0.id == id }?.name ?? "Personalizado"
    }

    private var presets: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(player.allPresets) { preset in
                    let selected = player.eqPresetId == preset.id
                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                            player.applyPreset(preset)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if preset.isCustom {
                                Image(systemName: "star.fill").font(.caption2)
                            }
                            Text(preset.name)
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(selected ? Theme.accent : Color(.secondarySystemFill), in: Capsule())
                        .foregroundStyle(selected ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if preset.isCustom {
                            Button(role: .destructive) {
                                player.deleteCustomPreset(preset.id)
                            } label: {
                                Label("Eliminar preset", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private var bands: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(0..<EQSettings.frequencies.count, id: \.self) { band in
                VStack(spacing: 8) {
                    Text(gainLabel(player.eqGains[band]))
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    VerticalSlider(
                        value: Binding(
                            get: { Double(player.eqGains[band]) },
                            set: { player.setGain(Float($0), band: band) }
                        ),
                        range: EQSettings.range
                    )
                    .frame(minHeight: 150, maxHeight: 230)
                    Text(EQSettings.labels[band])
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 6)
        .background(Color(.secondarySystemBackground).opacity(0.6), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var preampRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Preamplificador").font(.subheadline.weight(.semibold))
                Spacer()
                Text(String(format: "%+.1f dB", player.preamp))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Color.secondary)
            }
            Slider(
                value: Binding(get: { Double(player.preamp) }, set: { player.preamp = Float($0) }),
                in: -12...12,
                step: 0.5
            )
            .tint(Theme.accent)
        }
    }

    private func gainLabel(_ gain: Float) -> String {
        if abs(gain) < 0.05 { return "0" }
        return String(format: "%+.1f", gain)
    }
}

/// Deslizador vertical para cada banda del ecualizador.
struct VerticalSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        GeometryReader { geo in
            let height = max(geo.size.height - 22, 1)
            let span = range.upperBound - range.lowerBound
            let fraction = (min(max(value, range.lowerBound), range.upperBound) - range.lowerBound) / span
            let zeroFraction = (0 - range.lowerBound) / span
            let thumbY = 11 + height * (1 - fraction)
            let zeroY = 11 + height * (1 - zeroFraction)

            ZStack(alignment: .top) {
                Capsule()
                    .fill(Color(.tertiarySystemFill))
                    .frame(width: 5, height: height)
                    .offset(y: 11)
                Rectangle()
                    .fill(Theme.accent)
                    .frame(width: 5, height: abs(zeroY - thumbY))
                    .offset(y: min(thumbY, zeroY))
                Rectangle()
                    .fill(Color.secondary.opacity(0.5))
                    .frame(width: 13, height: 1.5)
                    .offset(y: zeroY - 0.75)
                Circle()
                    .fill(Color.white)
                    .frame(width: 22, height: 22)
                    .shadow(color: Color.black.opacity(0.25), radius: 3, y: 1)
                    .offset(y: thumbY - 11)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let y = min(max(gesture.location.y - 11, 0), height)
                        let f = 1 - y / height
                        let raw = range.lowerBound + f * span
                        let stepped = (raw * 2).rounded() / 2
                        if stepped != value { value = stepped }
                    }
            )
            .sensoryFeedback(.selection, trigger: value)
        }
    }
}

/// Curva de respuesta del ecualizador.
struct EQCurveView: View {
    let gains: [Float]

    var body: some View {
        GeometryReader { geo in
            let points = curvePoints(in: geo.size)
            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: geo.size.height / 2))
                    path.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height / 2))
                }
                .stroke(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                smoothPath(points, closingAt: geo.size.height, width: geo.size.width)
                    .fill(LinearGradient(colors: [Theme.accent.opacity(0.45), Theme.accent.opacity(0.02)], startPoint: .top, endPoint: .bottom))

                smoothPath(points, closingAt: nil, width: geo.size.width)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
        }
    }

    private func curvePoints(in size: CGSize) -> [CGPoint] {
        guard !gains.isEmpty else { return [] }
        let count = CGFloat(gains.count)
        let half = size.height / 2
        return gains.enumerated().map { i, gain in
            let x = size.width * (CGFloat(i) + 0.5) / count
            let y = half - CGFloat(gain / 12) * (half - 6)
            return CGPoint(x: x, y: y)
        }
    }

    private func smoothPath(_ points: [CGPoint], closingAt bottom: CGFloat?, width: CGFloat) -> Path {
        var path = Path()
        guard let first = points.first, let last = points.last, points.count > 1 else { return path }
        if let bottom {
            path.move(to: CGPoint(x: 0, y: bottom))
            path.addLine(to: CGPoint(x: 0, y: first.y))
        } else {
            path.move(to: CGPoint(x: 0, y: first.y))
        }
        path.addLine(to: first)
        for i in 1..<points.count {
            let p0 = points[i - 1]
            let p1 = points[i]
            let midX = (p0.x + p1.x) / 2
            path.addCurve(to: p1, control1: CGPoint(x: midX, y: p0.y), control2: CGPoint(x: midX, y: p1.y))
        }
        path.addLine(to: CGPoint(x: width, y: last.y))
        if let bottom {
            path.addLine(to: CGPoint(x: width, y: bottom))
            path.closeSubpath()
        }
        return path
    }
}
