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


extension ContinuidadTests {
    private func pagina(_ tipo: String) throws -> Data {
        func texto(_ s: String) -> [String: Any] { ["runs":[["text":s]]] }
        let cab: [String:Any] = ["title":texto("Escenario"), "straplineTextOne":texto("Luz"), "subtitle":texto("Álbum • 2026"), "description":texto("Perfil")]
        let columnas = ["Entrada","Luz"].map { ["musicResponsiveListItemFlexColumnRenderer":["text":texto($0)]] }
        let fila: [String:Any] = ["playlistItemData":["videoId":"abcdefghijk"], "flexColumns":columnas,
                                  "fixedColumns":[["musicResponsiveListItemFixedColumnRenderer":["text":texto("3:04")]]]]
        let disco: [String:Any] = ["title":texto("Disco"), "navigationEndpoint":["browseEndpoint":["browseId":"MPRE123"]]]
        let carrusel: [String:Any] = ["header":["musicCarouselShelfBasicHeaderRenderer":["title":texto("Singles y EPs")]],
                                      "contents":[["musicTwoRowItemRenderer":disco]]]
        let estante: [String:Any] = ["contents":[["musicResponsiveListItemRenderer":fila]]]
        let pagina: [String:Any] = ["musicResponsiveHeaderRenderer":cab, "musicShelfRenderer":estante,"musicCarouselShelfRenderer":carrusel]
        return try CatalogoDirecto.convertir(pagina, tipo:tipo, id:"prueba", identificar:{ _ in -23 })
    }
    func testArtistaDirecto() throws {
        let a = try JSONDecoder().decode(ArtistaDetalle.self, from: pagina("artista"))
        XCTAssertEqual(a.populares.first?.ytId, "abcdefghijk")
        XCTAssertEqual(a.discosCortos.first?.ytId, "MPRE123")
        XCTAssertEqual(a.descripcionDirecta,"Perfil")
    }
    func testAlbumYListaDirectos() throws {
        let a = try JSONDecoder().decode(Album.self, from: pagina("album"))
        XCTAssertEqual(a.canciones.first?.artista,"Luz")
        XCTAssertEqual(a.canciones.first?.duracionSegundos,184)
        XCTAssertEqual(a.canciones.first?.numeroPista,1)
        XCTAssertEqual(a.anio,2026)
        let p = try JSONDecoder().decode(Playlist.self, from: pagina("playlist"))
        XCTAssertEqual(p.canciones.first?.id,-23)
        XCTAssertThrowsError(try CatalogoDirecto.convertir([:],tipo:"artista",id:"x",identificar:{ _ in -1 }))
    }
    func testAudioTruncado() {
        let trama = Data([255,241,80,128,1,0,252,0])
        XCTAssertTrue(SegmentosAudio.aacCompleto(trama + trama))
        XCTAssertFalse(SegmentosAudio.aacCompleto(trama + trama.dropLast()))
        XCTAssertFalse(SegmentosAudio.aacCompleto(Data()))
        XCTAssertFalse(SegmentosAudio.aacCompleto(Data("Error de red".utf8)))
    }
    func testDescargaCompletaYSegmentosRelativos() throws {
        let base = URL(string:"https://example.org/audio/list.m3u8")!
        let lista = "#EXTM3U\n#EXTINF:4,\n1.aac\n#EXTINF:4,\n2.aac\n#EXT-X-ENDLIST"
        let plan = try SegmentosAudio.lista(Data(lista.utf8),base:base)
        XCTAssertEqual(plan.formato,"aac")
        XCTAssertEqual(plan.urls.last?.absoluteString,"https://example.org/audio/2.aac")
        let mp4 = "#EXTM3U\n#EXT-X-MAP:URI=\"init.mp4\"\npieza.m4s\n#EXT-X-ENDLIST"
        XCTAssertEqual(try SegmentosAudio.lista(Data(mp4.utf8),base:base).formato,"m4a")
        XCTAssertThrowsError(try SegmentosAudio.lista(Data("#EXTM3U\nincompleto.aac".utf8),base:base))
        XCTAssertThrowsError(try SegmentosAudio.lista(Data("#EXTM3U\nfile:///audio\n#EXT-X-ENDLIST".utf8),base:base))
    }
}
