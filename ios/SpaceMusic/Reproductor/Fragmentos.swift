import Foundation
import Observation

/// «Escuchar solo una parte»: de qué segundo a qué segundo suena cada canción. Se guarda en el servidor por usuario,
/// así la parte marcada aquí también se respeta en la web, Android y la TV (y al revés).
@MainActor
@Observable
final class Fragmentos {
    static let compartidos = Fragmentos()

    struct Parte: Codable, Equatable { var inicio: Double; var fin: Double }
    private struct Respuesta: Decodable { let fragmentos: [String: Parte] }
    private struct Guardada: Decodable { let inicio: Double; let fin: Double }

    private(set) var mapa: [Int: Parte] = [:]
    @ObservationIgnored private var ultimaCarga = Date.distantPast

    func de(_ id: Int?) -> Parte? { id.flatMap { mapa[$0] } }

    /// Trae las partes del servidor (como mucho una vez cada 20 s salvo que se fuerce).
    func cargar(forzar: Bool = false) async {
        guard Sesion.compartida.conectado, forzar || Date().timeIntervalSince(ultimaCarga) > 20 else { return }
        ultimaCarga = Date()
        guard let r: Respuesta = try? await API.get("/api/usuario/fragmentos", tiempo: 15) else { return }
        var nuevo: [Int: Parte] = [:]
        for (k, v) in r.fragmentos { if let id = Int(k) { nuevo[id] = v } }
        mapa = nuevo
    }

    func guardar(_ id: Int, inicio: Double, fin: Double) async throws {
        let r: Guardada = try await API.enviar("PUT", "/api/usuario/fragmentos/\(id)", ["inicio": inicio, "fin": fin])
        mapa[id] = Parte(inicio: r.inicio, fin: r.fin)
    }

    func quitar(_ id: Int) async throws {
        try await API.hacer("DELETE", "/api/usuario/fragmentos/\(id)")
        mapa[id] = nil
    }
}
