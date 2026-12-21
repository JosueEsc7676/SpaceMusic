import Foundation
import CryptoKit
import Network
import Observation

/// Copias privadas, separadas por servidor y cuenta; nunca guardan el token.
enum CopiaLocal {
    static func carpeta() -> URL? {
        guard let id = Sesion.compartida.usuario?.id else { return nil }
        let servidor = huella(Sesion.compartida.servidor)
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Copias/\(servidor)/\(id)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var valores = URLResourceValues(); valores.isExcludedFromBackup = true
        var directorio = url; try? directorio.setResourceValues(valores)
        return url
    }
    static func huella(_ valor: String) -> String {
        SHA256.hash(data: Data(valor.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func archivo(_ clave: String) -> URL? { carpeta()?.appendingPathComponent(huella(clave) + ".json") }
    /// Las copias viven en la base SQLite (BaseLocal); la «dirección» de cada una solo sirve de clave
    /// (servidor/cuenta/huella). Las que quedaban como archivo se pasan a la base la primera vez que se leen.
    static func clave(_ url: URL) -> String {
        let p = url.pathComponents
        if let i = p.lastIndex(of: "Copias") { return p[(i + 1)...].joined(separator: "/") }
        return url.lastPathComponent
    }
    static func guardar(_ datos: Data, en url: URL?) {
        guard let url else { return }
        BaseLocal.compartida.guardar(datos, clave: clave(url))
    }
    static func leer(_ url: URL?) -> Data? { leerConFecha(url)?.datos }
    /// La copia y cuándo llegó (para saber si es reciente).
    static func leerConFecha(_ url: URL?) -> (datos: Data, fecha: Date)? {
        guard let url else { return nil }
        if let r = BaseLocal.compartida.leer(clave(url)) { return r }
        guard let d = try? Data(contentsOf: url) else { return nil }
        let fecha = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
        BaseLocal.compartida.guardar(d, clave: clave(url))
        try? FileManager.default.removeItem(at: url)
        return (d, fecha)
    }
    static func quitar(_ url: URL?) {
        guard let url else { return }
        BaseLocal.compartida.quitar(clave(url))
        try? FileManager.default.removeItem(at: url)
    }
    static func borrar() {
        guard let url = carpeta() else { return }
        BaseLocal.compartida.quitarPrefijo(clave(url) + "/")
        try? FileManager.default.removeItem(at: url)
    }
    static func admite(_ ruta: String) -> Bool {
        ruta.hasPrefix("/api/generos") || ruta.hasPrefix("/api/mixes/") || ruta.hasPrefix("/api/shuffle/diario") ||
        ruta == "/api/gustos/opciones" || ruta == "/api/externo/para-ti" || ruta == "/api/externo/guardadas" ||
        ruta.hasPrefix("/api/albumes/") || ruta.hasPrefix("/api/artistas/") || ruta.hasPrefix("/api/externo/yt/") || (ruta.hasPrefix("/api/canciones/") && (ruta.hasSuffix("/creditos") || ruta.hasSuffix("/acerca"))) || ruta == "/api/inicio" || ruta == "/api/playlists" || ruta == "/api/albumes" ||
        ruta.hasPrefix("/api/usuario/favoritos") || ruta.hasPrefix("/api/usuario/guardados") ||
        ruta.hasPrefix("/api/mensajes") || ruta.hasPrefix("/api/letras/") ||
        ruta.hasPrefix("/api/playlists/") || ruta.hasPrefix("/api/albumes/detalle")
    }
}

@MainActor @Observable
final class Conexion {
    static let compartida = Conexion()
    private(set) var disponible = true
    var mostrandoCopia = false
    @ObservationIgnored private let monitor = NWPathMonitor()
    private init() {
        monitor.pathUpdateHandler = { camino in
            let disponible = camino.status == .satisfied
            Task { @MainActor in
                self.disponible = disponible
                if disponible { self.mostrandoCopia = false }
            }
        }
        monitor.start(queue: DispatchQueue(label: "SpaceMusic.conexion"))
    }
}

extension Notification.Name {
    static let cancionActualizada = Notification.Name("SpaceMusic.cancionActualizada")
    /// Cambió la biblioteca (playlist con canciones nuevas, Me gusta): las pantallas abiertas se recargan al instante.
    /// `object`: id de la playlist (Int) o nil para favoritos y cambios generales.
    static let bibliotecaCambio = Notification.Name("SpaceMusic.bibliotecaCambio")
}
