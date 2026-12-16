import XCTest
@testable import ModelosSpaceMusic

final class SamplesDJTests: XCTestCase {
    private let sr = 44_100.0

    private func tono(_ f: Double, _ segundos: Double) -> [Float] { (0..<Int(segundos * sr)).map { Float(0.5 * sin(2 * .pi * f * Double($0) / sr)) } }
    private func frecuencia(_ x: [Float]) -> Double {
        let m = Array(x[(x.count / 4)..<(x.count * 3 / 4)])
        let cruces = zip(m, m.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        return Double(cruces) / (Double(m.count) / sr)
    }
    private func sample(_ beats: Int = 4, bpm: Double = 120) -> SampleDJ { SampleDJ(cancion: 1, nombre: "x", inicio: 10, beats: beats, bpm: bpm) }

    func testEstirarConservaElTono() {
        let x = tono(440, 2)
        for f in [0.7, 0.93, 1.08, 1.45] {
            let y = AudioSamples.estirar([x, x], a: Int(Double(x.count) * f))
            XCTAssertEqual(y.count, 2); XCTAssertEqual(y[0].count, Int(Double(x.count) * f))
            XCTAssertEqual(frecuencia(y[0]), 440, accuracy: 5, "\(f)")
            XCTAssertEqual(AudioSamples.rms(y[0]), AudioSamples.rms(x), accuracy: 0.05)
            XCTAssertLessThan(y[0].map(abs).max() ?? 9, 0.65)
        }
    }

    /// Un golpe al principio de cada beat sigue cayendo en su sitio después de cambiar el tempo.
    func testLosGolpesSiguenATiempo() {
        let s = sample(8, bpm: 120), beat = 60 / 128.0
        var x = [Float](repeating: 0, count: Int(s.duracionOrigen * sr))
        for k in 0..<8 { for i in 0..<400 { x[Int(Double(k) * 0.5 * sr) + i] = Float(exp(-Double(i) / 80) * sin(Double(i) * 0.3)) } }
        let y = AudioSamples.pieza([x, x], s, beat: beat, muestreo: sr)[0]
        XCTAssertEqual(Double(y.count), 8 * beat * sr, accuracy: 2)
        for k in 1..<8 {
            let centro = Int(Double(k) * beat * sr)
            let zona = (centro - 2000)..<min(y.count, centro + 2500)
            let pico = zona.max { abs(y[$0]) < abs(y[$1]) }!
            XCTAssertLessThan(abs(Double(pico - centro)) / sr, 0.014, "beat \(k)")
        }
    }

    func testTonoRevesYCortes() {
        var s = sample(4)
        let x = tono(440, s.duracionOrigen)
        s.tono = 12
        XCTAssertEqual(frecuencia(AudioSamples.pieza([x], s, beat: 0.5, muestreo: sr)[0]), 880, accuracy: 12)
        s.tono = -5
        XCTAssertEqual(frecuencia(AudioSamples.pieza([x], s, beat: 0.5, muestreo: sr)[0]), 440 * pow(2, -5 / 12.0), accuracy: 6)
        s.tono = 0; s.reves = true
        let rampa = (0..<Int(2 * sr)).map { Float($0) / Float(2 * sr) }
        let y = AudioSamples.pieza([rampa], s, beat: 0.5, muestreo: sr)[0]
        XCTAssertGreaterThan(y[2000], 0.9); XCTAssertLessThan(y[y.count - 2000], 0.1)
        s.reves = false; s.cortes = 4
        let z = AudioSamples.pieza([rampa], s, beat: 0.5, muestreo: sr)[0]
        XCTAssertEqual(z[5000], z[5000 + z.count / 4], accuracy: 0.001)
        XCTAssertLessThan(z.max()!, 0.27)
    }

    func testCapaColocaRepiteYTermina() {
        var s = sample(1); s.en = 2; s.veces = 2; s.volumen = 0.5
        let a = [[Float]](repeating: [Float](repeating: 0.8, count: Int(0.5 * sr)), count: 2)
        let c = AudioSamples.capa([(s, a)], largo: 4, beat: 0.5, muestreo: sr)[0]
        XCTAssertEqual(c.count, Int(4 * sr) + Int(AudioSamples.cola * sr))
        XCTAssertEqual(c[Int(0.9 * sr)], 0); XCTAssertEqual(c[Int(1.1 * sr)], 0.4, accuracy: 0.001)
        XCTAssertEqual(c[Int(1.9 * sr)], 0.4, accuracy: 0.001); XCTAssertEqual(c[Int(2.1 * sr)], 0)
        // Lo que se sale de la mezcla se corta; con eco sigue un poco y se apaga
        s.en = 7; s.veces = 8; s.eco = true
        let d = AudioSamples.capa([(s, a)], largo: 4, beat: 0.5, muestreo: sr)[0]
        XCTAssertGreaterThan(abs(d[Int(4.1 * sr)]), 0.05)
        XCTAssertLessThan(abs(d[d.count - 10]), 0.01)
        // Muchos a la vez nunca pasan de 1
        s.eco = false; s.en = 0; s.volumen = 1.5
        let e = AudioSamples.capa(Array(repeating: (s, a), count: 6), largo: 4, beat: 0.5, muestreo: sr)[0]
        XCTAssertLessThanOrEqual(e.max()!, 1)
    }

    func testTemposLejanosUsanElDobleOLaMitad() {
        XCTAssertEqual(sample(4, bpm: 120).ocupa(beat: 0.5), 4)
        XCTAssertEqual(sample(4, bpm: 170).ocupa(beat: 60 / 85.0), 2)
        XCTAssertEqual(sample(4, bpm: 70).ocupa(beat: 60 / 140.0), 8)
    }

    func testRetraso() {
        var g = SystemRandomNumberGenerator()
        let x = (0..<20_000).map { _ in Float.random(in: -1...1, using: &g) }
        XCTAssertEqual(AudioSamples.retraso(x, [Float](repeating: 0, count: 777) + x, maximo: 3000), 777)
        XCTAssertEqual(AudioSamples.retraso(x, x, maximo: 3000), 0)
    }

    private func analisis() throws -> AnalisisMezcla {
        let o: [String: Any] = ["valido": true, "duracion": 180, "bpm": 120, "periodo": 0.5, "entrada": 8, "salida": 150, "camelot": "8A",
                                "compases": (0..<89).map { Double($0) * 2 }, "graves": (0..<89).map { $0 == 40 ? 1.0 : 0.3 }]
        return try JSONDecoder().decode(AnalisisMezcla.self, from: JSONSerialization.data(withJSONObject: o))
    }

    func testSugerenciasSorpresaYPuente() throws {
        let an = try analisis()
        let a = IdeasSamples.sugerencias(an, nil, cancion: 1, titulo: "A"), b = IdeasSamples.sugerencias(an, nil, cancion: 2, titulo: "B")
        XCTAssertEqual(a.count, 4)
        XCTAssertTrue((78...80).contains(a[0].inicio))
        for s in a { XCTAssertEqual(s.inicio.truncatingRemainder(dividingBy: 2), 0); XCTAssertLessThan(s.inicio + s.duracionOrigen, 180) }
        for tiempos in [4, 8, 16, 32, 64, 128] {
            for _ in 0..<30 {
                let l = IdeasSamples.sorpresa(a, b, tiempos: tiempos)
                XCTAssertFalse(l.isEmpty); XCTAssertLessThanOrEqual(l.count, SampleDJ.maximo)
                for s in l { XCTAssertTrue(SampleDJ.largos.contains(s.beats)); XCTAssertLessThan(s.en, Double(tiempos)) }
                XCTAssertEqual(Set(l.map(\.id)).count, l.count)
            }
            // El puente no deja huecos en la mitad central, tampoco con otro tempo
            for beat in [0.5, 0.3, 0.85] {
                let p = IdeasSamples.puente(a, b, tiempos: tiempos, beat: beat)
                XCTAssertLessThanOrEqual(p.count, SampleDJ.maximo)
                var t = Double(tiempos / 4)
                while t < Double(tiempos - tiempos / 4) {
                    XCTAssertTrue(p.contains { $0.en <= t + 0.01 && $0.fin(beat: beat) > t + 0.01 }, "hueco en \(t) de \(tiempos) con \(beat)")
                    t += 0.5
                }
            }
        }
    }

    func testPuenteNecesitaSamplesYDejaElCentroLibre() throws {
        let an = try analisis()
        var t = TransicionMezcla()
        t.personalizar(PiezasDJ(volumen: "puente"))
        XCTAssertEqual(AutomixPlan.planear(an, an, t).piezas.volumen, "cruzado")
        // Sin samples en la app: aunque la mezcla guardada los tenga, se oye con fundido cruzado
        t.samples = [sample()]
        let p = AutomixPlan.planear(an, an, t)
        XCTAssertEqual(p.piezas.volumen, "cruzado"); XCTAssertTrue(p.samples.isEmpty)
        var A = ValoresDJ(), B = ValoresDJ()
        TransicionDJ.curvas(PiezasDJ(volumen: "puente"), s: 8, largo: 16, beat: 0.5, A: &A, B: &B)
        XCTAssertEqual(A.ganancia, 0); XCTAssertEqual(B.ganancia, 0)
        t.usar("eco"); XCTAssertEqual(t.samples?.count, 1)
        XCTAssertFalse(TransicionMezcla(samples: [sample()]).vacia)
    }

    func testGuardarYLeer() throws {
        var s = sample(8); s.en = 12.25; s.tono = -3; s.reves = true; s.cortes = 4; s.eco = true; s.parte = "voz"; s.veces = 3; s.volumen = 1.1
        let d = try JSONSerialization.data(withJSONObject: ["estilo": "auto", "samples": [s.json, ["cancion": 5, "beats": 99, "cortes": 3, "parte": "nada"]]])
        let t = try JSONDecoder().decode(TransicionMezcla.self, from: d)
        XCTAssertEqual(t.samples?[0], s)
        XCTAssertEqual(t.samples?[1].beats, 16); XCTAssertEqual(t.samples?[1].cortes, 0); XCTAssertEqual(t.samples?[1].parte, "todo")
    }
}
