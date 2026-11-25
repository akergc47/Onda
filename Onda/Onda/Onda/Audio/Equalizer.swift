import Foundation

enum EQSettings {
    static let frequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let labels: [String] = ["32", "64", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]
    static let range: ClosedRange<Double> = -12...12
    static var flat: [Float] { Array(repeating: 0, count: frequencies.count) }
}

struct EQPreset: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var gains: [Float]
    var isCustom: Bool = false

    static let builtIn: [EQPreset] = [
        EQPreset(id: "flat", name: "Plano", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        EQPreset(id: "bass", name: "Más graves", gains: [6, 5, 4, 2.5, 1, 0, 0, 0, 0, 0]),
        EQPreset(id: "bassLess", name: "Menos graves", gains: [-6, -5, -4, -2.5, -1, 0, 0, 0, 0, 0]),
        EQPreset(id: "treble", name: "Más agudos", gains: [0, 0, 0, 0, 0, 1, 2.5, 4, 5, 6]),
        EQPreset(id: "vocal", name: "Voces", gains: [-2, -2, -1, 1, 3, 4, 3.5, 2, 0, -1]),
        EQPreset(id: "regional", name: "Regional", gains: [3, 2.5, 1, 0.5, 1, 2, 3, 2.5, 1.5, 1]),
        EQPreset(id: "latin", name: "Latina", gains: [4.5, 3, 0, 0, -1.5, -1.5, -1.5, 0, 3, 4.5]),
        EQPreset(id: "pop", name: "Pop", gains: [-1, 1, 3, 4, 3, 0, -1, -1, 0, 1]),
        EQPreset(id: "rock", name: "Rock", gains: [5, 4, 3, 1, -1, -1, 1, 3, 4, 5]),
        EQPreset(id: "electronic", name: "Electrónica", gains: [5, 4.5, 1.5, 0, -2, 2, 1, 1.5, 4, 5]),
        EQPreset(id: "hiphop", name: "Hip-Hop", gains: [5, 4.5, 2, 3, -1, -1, 2, -0.5, 2, 3]),
        EQPreset(id: "acoustic", name: "Acústica", gains: [4.5, 4, 3, 1, 2, 1.5, 3, 3.5, 3, 2]),
        EQPreset(id: "classical", name: "Clásica", gains: [4.5, 3.5, 3, 2.5, -1.5, -1.5, 0, 2, 3, 4]),
        EQPreset(id: "loudness", name: "Volumen bajo", gains: [5.5, 4, 2.5, 1, 0, 0, 0.5, 1.5, 3, 4.5]),
        EQPreset(id: "spoken", name: "Voz hablada", gains: [-3, -2, 0, 2, 3, 3.5, 3, 2, 0, -3]),
    ]
}
