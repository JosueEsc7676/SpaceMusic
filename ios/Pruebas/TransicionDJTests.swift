import XCTest
@testable import ModelosSpaceMusic

final class TransicionDJTests: XCTestCase {
    private func analisis(bpm: Double, duracion: Double, salida: Double, entrada: Double, energia: Double? = nil) throws -> AnalisisMezcla {
        let p = 60 / bpm
        let compases = stride(from: 0.5, to: duracion - p * 4, by: p * 4).map { $0 }
        var o: [String: Any] = ["valido": true, "duracion": duracion, "bpm": bpm, "periodo": p, "entrada": entrada, "salida": salida,
                                "camelot": "3A", "compases": compases, "graves": compases.map { _ in 0.8 }]
        if let energia { o["energia"] = energia }
        return try JSONDecoder().decode(AnalisisMezcla.self, from: JSONSerialization.data(withJSONObject: o))
    }

    /// Toda combinación empieza con A y termina solo con B, sin valores raros por el camino.
    func testTodasLasCombinacionesEntreganLaCancion() {
        for v in PiezaDJ.volumen.opciones { for e in PiezaDJ.ecualizador.opciones { for f in PiezaDJ.filtro.opciones { for x in PiezaDJ.efecto.opciones {
            let p = PiezasDJ(volumen: v.id, ecualizador: e.id, filtro: f.id, efecto: x.id)
            for largo in [2.3, 18.4, 70.0] {
                var A = ValoresDJ(), B = ValoresDJ()
                for i in 0...200 {
                    TransicionDJ.curvas(p, s: largo * Double(i) / 200, largo: largo, beat: 0.577, A: &A, B: &B)
                    for q in [A, B] {
                        XCTAssertTrue((0...1.0001).contains(q.ganancia), "\(p)")
                        XCTAssertTrue((-26.01...0).contains(q.graves) && (-26.01...0).contains(q.medios) && (-26.01...0).contains(q.agudos))
                        XCTAssertTrue((19...20_001).contains(q.pasaAltos) && (19...20_001).contains(q.pasaBajos))
                        XCTAssertLessThan(q.retro, 0.9)
                    }
                    if i == 0 { XCTAssertGreaterThan(A.ganancia, 0.9, "\(p)") }
                }
                XCTAssertLessThan(A.ganancia, 0.01, "\(p)")
                XCTAssertEqual(A.envio, 0); XCTAssertEqual(A.reverberacion, 0)
                XCTAssertGreaterThan(B.ganancia, 0.99, "\(p)")
                XCTAssertEqual(B.graves, 0, accuracy: 0.1); XCTAssertEqual(B.medios, 0, accuracy: 0.1); XCTAssertEqual(B.agudos, 0, accuracy: 0.1)
                XCTAssertEqual(B.pasaAltos, 20, accuracy: 1)
            }
        } } } }
    }

    func testEcoRecogeElFinalDeLaQueSale() {
        var A = ValoresDJ(), B = ValoresDJ()
        TransicionDJ.curvas(PiezasDJ(volumen: "cruzado", efecto: "eco"), s: 17.9, largo: 18, beat: 0.5, A: &A, B: &B)
        XCTAssertGreaterThan(A.envio, 0)
        TransicionDJ.curvas(PiezasDJ(volumen: "corte", efecto: "eco"), s: 8.9, largo: 18, beat: 0.5, A: &A, B: &B)
        XCTAssertGreaterThan(A.envio, 0)
    }

    func testPlanPersonalizadoRespetaLoElegido() throws {
        let A = try analisis(bpm: 104, duracion: 174, salida: 140, entrada: 0.5)
        let B = try analisis(bpm: 107, duracion: 220, salida: 200, entrada: 9.5)
        var t = TransicionMezcla()
        t.personalizar(PiezasDJ(volumen: "superposicion", bucle: 2))
        t.compases = 1; t.salida = 120; t.entrada = 7
        let p = AutomixPlan.planear(A, B, t)
        XCTAssertEqual(p.estilo, "personalizada"); XCTAssertEqual(p.compases, 1)
        XCTAssertEqual(p.salida, 120); XCTAssertEqual(p.entrada, 7)
        XCTAssertEqual(p.piezas.volumen, "superposicion"); XCTAssertEqual(p.piezas.bucle, 2)
        XCTAssertEqual(p.ritmo, 107.0 / 104, accuracy: 0.0001)
        t.tempo = false
        XCTAssertEqual(AutomixPlan.planear(A, B, t).ritmo, 1)
        // Al volver a un estilo de un toque no queda nada de lo personalizado
        t.usar("filtro")
        XCTAssertNil(t.bucle); XCTAssertNil(t.volumen)
        XCTAssertEqual(AutomixPlan.planear(A, B, t).piezas.filtro, "cruce")
        // Nunca pide más compases de los que le quedan a la que sale
        t.personalizar(PiezasDJ()); t.compases = 32; t.salida = 160
        XCTAssertLessThanOrEqual(AutomixPlan.planear(A, B, t).largo, 174 - 160)
    }

    func testTiemposDelCompas() throws {
        let A = try analisis(bpm: 120, duracion: 100, salida: 80, entrada: 0.5)
        let t = AutomixPlan.tiempos(A, 10, 14)
        XCTAssertEqual(t.count, 9); XCTAssertEqual(t.filter(\.fuerte).count, 2)
        XCTAssertEqual(AutomixPlan.alTiempo(A, 10.4), 10.5, accuracy: 0.001)
    }

    func testOndaPorBandas() throws {
        let d = Data([0, 0, 0, 255, 51, 0, 10, 102, 0, 0, 0, 255])
        let o = try JSONDecoder().decode(OndaDetalle.self, from: Data(#"{"porSegundo":2,"datos":"\#(d.base64EncodedString())"}"#.utf8))
        XCTAssertEqual(o.puntos, 4)
        let p = try XCTUnwrap(o.pico(0.5, 1.5))
        XCTAssertEqual(p.graves, 1); XCTAssertEqual(p.medios, 0.4, accuracy: 0.001); XCTAssertEqual(p.agudos, 0)
        XCTAssertNil(o.pico(5, 6)); XCTAssertNil(o.pico(-2, -1))
    }

    /// La canción más fuerte baja y la más suave sube un poco, sin pasarse de ±3 dB.
    func testNivelesAcercanElVolumen() throws {
        let fuerte = try analisis(bpm: 120, duracion: 200, salida: 150, entrada: 0, energia: 0.9)
        let suave = try analisis(bpm: 120, duracion: 200, salida: 150, entrada: 0, energia: 0.3)
        let p = AutomixPlan.planear(fuerte, suave)
        XCTAssertLessThan(p.nivelA, 1)
        XCTAssertGreaterThan(p.nivelB, 1)
        XCTAssertGreaterThanOrEqual(p.nivelA, 0.75)
        XCTAssertLessThanOrEqual(p.nivelB, 1.15)

        // Sin energía en el análisis no se toca el volumen
        let x = try analisis(bpm: 120, duracion: 200, salida: 150, entrada: 0)
        let y = try analisis(bpm: 120, duracion: 200, salida: 150, entrada: 0)
        XCTAssertEqual(AutomixPlan.planear(x, y).nivelA, 1)
        XCTAssertEqual(AutomixPlan.planear(x, y).nivelB, 1)
    }

    /// Al empezar la mezcla la que sale sigue a su volumen y al terminar la que entra ya está en el suyo, sin escalones.
    func testNivelesEntranPocoAPoco() throws {
        let fuerte = try analisis(bpm: 120, duracion: 200, salida: 150, entrada: 0, energia: 0.9)
        let suave = try analisis(bpm: 120, duracion: 200, salida: 150, entrada: 0, energia: 0.1)
        let p = AutomixPlan.planear(fuerte, suave)
        XCTAssertEqual(AutomixPlan.nivelesEn(p, k: 0).a, 1, accuracy: 0.0001)
        XCTAssertEqual(AutomixPlan.nivelesEn(p, k: 0.3).a, p.nivelA, accuracy: 0.0001)
        XCTAssertEqual(AutomixPlan.nivelesEn(p, k: 1).a, p.nivelA, accuracy: 0.0001)
        XCTAssertEqual(AutomixPlan.nivelesEn(p, k: 0).b, p.nivelB, accuracy: 0.0001)
        XCTAssertEqual(AutomixPlan.nivelesEn(p, k: 1).b, 1, accuracy: 0.0001)
        for i in 0..<200 {
            let x = AutomixPlan.nivelesEn(p, k: Double(i) / 200), y = AutomixPlan.nivelesEn(p, k: Double(i + 1) / 200)
            XCTAssertLessThan(abs(x.a - y.a), 0.01)
            XCTAssertLessThan(abs(x.b - y.b), 0.01)
        }
    }

    func testMargenSinSaltos() {
        // Un cruce de 30 ms casi no mueve el volumen; uno largo llega al margen completo y luego vuelve a 1
        XCTAssertGreaterThan(AutomixPlan.suavizarMargen(1, hacia: 0.7, segundos: 0.03), 0.98)
        var m: Float = 1
        for _ in 0..<150 { m = AutomixPlan.suavizarMargen(m, hacia: 0.7, segundos: 0.01) }
        XCTAssertEqual(m, 0.7, accuracy: 0.0001)
        for _ in 0..<150 { m = AutomixPlan.suavizarMargen(m, hacia: 1, segundos: 0.01) }
        XCTAssertEqual(m, 1, accuracy: 0.0001)
    }

    func testEstiloAleatorioEsValido() {
        for _ in 0..<200 {
            let p = PiezasDJ.aleatoria()
            XCTAssertTrue(PiezaDJ.volumen.opciones.contains { $0.id == p.volumen })
            XCTAssertTrue(PiezaDJ.ecualizador.opciones.contains { $0.id == p.ecualizador })
            XCTAssertTrue(PiezaDJ.filtro.opciones.contains { $0.id == p.filtro })
            XCTAssertTrue(PiezaDJ.efecto.opciones.contains { $0.id == p.efecto })
            XCTAssertTrue([0, 1, 2, 4, 8, 16].contains(p.bucle))
        }
    }

    func testExplicacionDeLaTransicion() throws {
        let A = try analisis(bpm: 104, duracion: 174, salida: 140, entrada: 0.5)
        let B = try analisis(bpm: 107, duracion: 220, salida: 200, entrada: 9.5)
        let texto = AutomixPlan.explicacion(A, B, AutomixPlan.planear(A, B))
        XCTAssertTrue(texto.contains("104"))
        XCTAssertTrue(texto.contains("107"))
        XCTAssertTrue(texto.contains("tonos"))
    }

    func testPiezasSeGuardan() throws {
        let p = PiezasDJ(volumen: "corte", ecualizador: "graves", filtro: "cruce", efecto: "eco", bucle: 4)
        let datos = try JSONEncoder().encode(p)
        XCTAssertEqual(try JSONDecoder().decode(PiezasDJ.self, from: datos), p)
    }
}

extension TransicionDJTests {
    func testTexturasDeAudio() {
        for efecto in ["freno", "giro", "flanger", "ruido"] {
            var a = ValoresDJ(), b = ValoresDJ()
            let dsp = CabezalDJ(8000)
            var diferencia: Float = 0
            for j in 0..<200 {
                TransicionDJ.curvas(PiezasDJ(efecto: efecto), s: Double(j)/100, largo: 2, beat: 0.5, A: &a, B: &b)
                let fuente = (0..<80).map { Float(sin(Double($0) * .pi / 10) * 0.5) }
                var y = fuente
                y.withUnsafeMutableBufferPointer { dsp.procesar($0.baseAddress!, 80, a) }
                for i in y.indices { diferencia += abs(y[i] - fuente[i]) }
                XCTAssertTrue(y.allSatisfy { $0.isFinite && abs($0) <= 0.55 }, efecto)
            }
            XCTAssertGreaterThan(diferencia, 1, efecto)
        }
    }

    func testBarridoCortesYEcoSuave() {
        func valor(_ e: String, _ s: Double) -> ValoresDJ {
            var a = ValoresDJ(), b = ValoresDJ()
            TransicionDJ.curvas(PiezasDJ(efecto: e), s: s, largo: 8, beat: 0.5, A: &a, B: &b)
            return a
        }
        XCTAssertGreaterThan(valor("barrido", 4).resonancia, 1)
        XCTAssertGreaterThan(valor("barrido", 5).pasaAltos, valor("barrido", 1).pasaAltos)
        XCTAssertLessThan(valor("pulsos", 0.18).ganancia, 0.2)
        XCTAssertGreaterThan(valor("pulsos", 0.25).ganancia, 0.9)
        XCTAssertGreaterThan(valor("estela", 2).envio, 0)
        XCTAssertEqual(valor("estela", 7).retro, 0)
        XCTAssertEqual(valor("estela", 7).envio, 0)
    }

    func testFrasesTempoYGraves() throws {
        let a = try analisis(bpm: 120, duracion: 200, salida: 165, entrada: 0.5)
        for bpm in [62.0, 124, 150] {
            let b = try analisis(bpm: bpm, duracion: 180, salida: 150, entrada: 0.6)
            let p = AutomixPlan.planear(a,b)
            XCTAssertEqual(p.entrada, 0.5)
            XCTAssertEqual(p.salida, 160.5)
            XCTAssertTrue(p.separarGraves)
            XCTAssertEqual(p.ritmo, bpm == 150 ? 1 : 124.0/120, accuracy: 0.001)
            XCTAssertLessThan(p.salida + p.largo * p.ritmo, 200)
        }
    }

    func testPrecargaAntesDeUnaMezclaLarga() throws {
        let a = try analisis(bpm: 120, duracion: 220, salida: 144, entrada: 0.5)
        let b = try analisis(bpm: 124, duracion: 190, salida: 150, entrada: 0.5)
        var p = AutomixPlan.planear(a, b, TransicionMezcla(compases: 32))
        XCTAssertGreaterThan(p.largo, 40)
        XCTAssertLessThan(p.precarga, p.salida - p.anticipacion - 22)
        p.samples = [SampleDJ(cancion: 1, nombre: "Golpe", inicio: 0, beats: 1, bpm: 120)]
        XCTAssertLessThanOrEqual(p.precarga, p.salida - 100)
    }

    func testFiltroDelSampler() {
        var muestra = SampleDJ(cancion: 1, nombre: "Prueba", inicio: 0, beats: 1, bpm: 120)
        let x = [(0..<4000).map { $0 % 2 == 0 ? Float(0.5) : Float(-0.5) }]
        muestra.barrido = true
        let y = AudioSamples.pieza(x, muestra, beat: 0.5, muestreo: 8000)
        XCTAssertEqual(y[0].count, 4000)
        XCTAssertLessThan(abs(y[0][100]), abs(y[0][3700]))
    }
}
