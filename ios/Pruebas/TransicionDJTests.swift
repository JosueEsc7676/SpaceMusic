import XCTest
@testable import ModelosSpaceMusic

final class TransicionDJTests: XCTestCase {
    private func analisis(bpm: Double, duracion: Double, salida: Double, entrada: Double) throws -> AnalisisMezcla {
        let p = 60 / bpm
        let compases = stride(from: 0.5, to: duracion - p * 4, by: p * 4).map { $0 }
        let o: [String: Any] = ["valido": true, "duracion": duracion, "bpm": bpm, "periodo": p, "entrada": entrada, "salida": salida,
                                "camelot": "3A", "compases": compases, "graves": compases.map { _ in 0.8 }]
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
}
