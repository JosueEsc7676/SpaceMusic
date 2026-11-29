import Foundation
import AVFoundation
import Observation

/// Radio con IA (igual que en la web): estaciones por artista, género o ánimo. La IA del servidor elige las canciones
/// y un locutor con voz natural (edge-tts en el servidor) presenta cada una antes de que suene.
struct VozRadio: Identifiable, Hashable {
    let id: String
    let nombre: String
}

struct EstacionRadio: Decodable, Identifiable, Hashable {
    let id: Int
    var nombre: String
    var semilla: String
    var descripcion: String?
    var voz: String
    var vozNombre: String?
    var locutor: Bool
}

@MainActor @Observable
final class RadioIA {
    static let compartida = RadioIA()

    var estaciones: [EstacionRadio] = []
    var voces: [VozRadio] = []
    /// Estación que suena ahora (nil si no es la radio).
    var sonando: EstacionRadio?
    /// true mientras habla el locutor (para el aviso «En el aire»).
    var alAire = false
    var cargando = false

    @ObservationIgnored private var anterior: Cancion?
    @ObservationIgnored private var sonadas: Set<Int> = []
    @ObservationIgnored private var voz: AVAudioPlayer?
    @ObservationIgnored private var precargadas: [String: Data] = [:]

    private init() {}

    func cargar() async {
        if let e: [EstacionRadio] = try? await API.get("/api/radio/estaciones") { estaciones = e }
        if voces.isEmpty, let d: [String: String] = try? await API.get("/api/radio/voces") {
            let orden = ["es-MX-JorgeNeural", "es-MX-DaliaNeural", "es-US-AlonsoNeural", "es-US-PalomaNeural",
                         "es-CO-GonzaloNeural", "es-CO-SalomeNeural", "es-ES-AlvaroNeural", "es-ES-ElviraNeural"]
            voces = orden.compactMap { k in d[k].map { VozRadio(id: k, nombre: $0) } }
        }
    }

    func crear(_ semilla: String, voz: String) async throws -> EstacionRadio {
        let e: EstacionRadio = try await API.enviar("POST", "/api/radio/estaciones", ["semilla": semilla, "voz": voz])
        estaciones.insert(e, at: 0)
        return e
    }

    func cambiar(_ e: EstacionRadio, locutor: Bool? = nil, voz: String? = nil) async {
        var cuerpo: [String: Any] = [:]
        if let locutor { cuerpo["locutor"] = locutor }
        if let voz { cuerpo["voz"] = voz }
        if let n: EstacionRadio = try? await API.enviar("PUT", "/api/radio/estaciones/\(e.id)", cuerpo),
           let i = estaciones.firstIndex(where: { $0.id == e.id }) { estaciones[i] = n }
    }

    func borrar(_ e: EstacionRadio) async {
        try? await API.hacer("DELETE", "/api/radio/estaciones/\(e.id)")
        estaciones.removeAll { $0.id == e.id }
    }

    /// Empieza una estación: canciones elegidas por la IA y el locutor antes de cada una.
    func sonar(_ e: EstacionRadio) async {
        cargando = true
        defer { cargando = false }
        do {
            let lista: [Cancion] = try await API.get("/api/radio/estaciones/\(e.id)/canciones")
            guard !lista.isEmpty else { Avisos.compartido.mostrar("No encontré canciones para esta estación"); return }
            sonando = e
            anterior = nil
            sonadas = []
            let r = Reproductor.compartido
            r.antesDeSonar = { [weak self] c in await self?.presentar(c) }
            r.reproducir(lista, desde: 0, contexto: "radio-ia")
            Avisos.compartido.mostrar("\(e.nombre)\(e.locutor ? ": el locutor presenta cada canción" : "")")
        } catch { Avisos.compartido.error(error) }
    }

    /// Lo que dice el locutor antes de `c` (máximo 7 s esperando la voz; luego la canción suena igual).
    private func presentar(_ c: Cancion) async {
        guard let e = sonando, Reproductor.compartido.contexto == "radio-ia" else { return }
        let de = anterior
        anterior = c
        sonadas.insert(c.id)
        Task { await self.completarCola(e) }
        guard e.locutor else { return }
        guard let datos = await locucion(e, de: de, a: c) else { return }
        do {
            let p = try AVAudioPlayer(data: datos)
            voz = p
            alAire = true
            p.play()
            let dur = min(p.duration, 30)
            try? await Task.sleep(for: .seconds(dur + 0.2))
            alAire = false
        } catch { alAire = false }
        // Prepara la presentación de la siguiente mientras suena esta
        let r = Reproductor.compartido
        if r.cola.indices.contains(r.indice + 1) { let sig = r.cola[r.indice + 1]; Task { _ = await self.locucion(e, de: c, a: sig) } }
    }

    private func locucion(_ e: EstacionRadio, de: Cancion?, a: Cancion) async -> Data? {
        let clave = "\(e.id)|\(de?.id ?? 0)|\(a.id)"
        if let d = precargadas[clave] { return d }
        var ruta = "/api/radio/locucion?estacion=\(e.id)&a=\(a.id)"
        if let de, de.id > 0 { ruta += "&de=\(de.id)" }
        guard var r = try? API.peticion(ruta) else { return nil }
        r.timeoutInterval = 7
        guard let (d, resp) = try? await API.sesionURL.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200, d.count > 500 else { return nil }
        precargadas[clave] = d
        if precargadas.count > 20 { precargadas.removeAll() }
        return d
    }

    /// Cuando quedan pocas canciones se piden más de la misma estación (sin repetir).
    private func completarCola(_ e: EstacionRadio) async {
        let r = Reproductor.compartido
        guard r.cola.count - r.indice <= 3 else { return }
        let fuera = sonadas.map(String.init).suffix(200).joined(separator: ",")
        if let mas: [Cancion] = try? await API.get("/api/radio/estaciones/\(e.id)/canciones?excluir=\(fuera)"), r.contexto == "radio-ia" {
            r.agregarAlFinal(mas.filter { !sonadas.contains($0.id) })
        }
    }
}

/// «Acerca de la canción» (texto de la IA y su lectura en voz alta).
struct AcercaCancion: Decodable {
    let texto: String
    let ia: Bool?
    let error: String?
}
