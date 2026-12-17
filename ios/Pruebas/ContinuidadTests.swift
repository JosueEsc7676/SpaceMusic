import XCTest
@testable import ModelosSpaceMusic

final class ContinuidadTests: XCTestCase {
    func testNoPisarToquesAlRecargar() {
        XCTAssertEqual(EstadoCorazones.combinar([2,3], actuales: [1], pendientes: [1,2]), [1,3])
        XCTAssertEqual(EstadoCorazones.combinar([-8], actuales: [3], pendientes: []), [-8])
    }

    func testCoincidirConLaGrabacion() throws {
        let datos = Data(#"{"id":-12,"nombre":"Canción (Official Video)","artista":"Luz, Mar","duracionSegundos":210}"#.utf8)
        let c = try JSONDecoder().decode(Cancion.self, from: datos)
        XCTAssertTrue(CoincidenciaMusical.coincide(c, "Cancion", "Luz", 212))
        XCTAssertFalse(CoincidenciaMusical.coincide(c, "Cancion", "Otra", 210))
        XCTAssertFalse(CoincidenciaMusical.coincide(c, "Cancion (Live)", "Luz", 210))
        XCTAssertFalse(CoincidenciaMusical.coincide(c, "Cancion", "Luz", 260))
    }

    func testLetraLocalConservaTiempos() throws {
        let l = Letra(plana: "Prueba", sincronizada: "[00:01.20]Prueba", instrumental: false)
        let copia = try JSONDecoder().decode(Letra.self, from: JSONEncoder().encode(l))
        XCTAssertEqual(copia.letraSincronizada, l.letraSincronizada)
        XCTAssertEqual(LectorLRC.leer(copia.letraSincronizada).count, 1)
    }
}
