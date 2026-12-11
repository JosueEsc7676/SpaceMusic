import Foundation
import Observation

/// Música de internet sin el servidor: si el servidor de SpaceMusic no responde (pero hay internet), el iPhone
/// sigue buscando, sonando, descargando y armando la radio directo con YouTube Music. Los Me gusta y lo escuchado
/// mientras tanto se guardan en el iPhone y se mandan al servidor cuando vuelve.
@MainActor @Observable
final class SinServidor {
    static let compartido = SinServidor()

    /// El servidor no responde y hay internet: la música de internet funciona sola.
    private(set) var activo = false
    /// Me gusta de canciones de internet marcados sin servidor (también se muestran en Me gusta).
    private(set) var meGusta: [Cancion] = []
    @ObservationIgnored private var pendientes: [Pendiente] = []
    @ObservationIgnored private var vigilancia: Task<Void, Never>?
    @ObservationIgnored private var fallos = 0

    private struct Pendiente: Codable { var tipo: String; var cancion: Cancion }

    private init() { leer() }

    // MARK: Estado del servidor

    /// Una petición al servidor falló por conexión (con internet disponible).
    func servidorNoResponde() {
        fallos += 1
        guard !activo, fallos >= 2, Conexion.compartida.disponible else { return }
        activo = true
        Avisos.compartido.mostrar("El servidor no responde: la música de internet sigue funcionando desde tu iPhone")
        vigilar()
    }

    /// El servidor contestó.
    func servidorResponde() {
        fallos = 0
        guard activo else { return }
        activo = false
        vigilancia?.cancel(); vigilancia = nil
        Task { await sincronizar() }
    }

    /// Mientras está caído, cada 30 s se pregunta si volvió.
    private func vigilar() {
        vigilancia?.cancel()
        vigilancia = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self, !Task.isCancelled else { return }
                if await self.responde() {
                    self.servidorResponde()
                    return
                }
            }
        }
    }

    // MARK: Me gusta e historial guardados en el iPhone

    /// Me gusta sin servidor (solo canciones de internet, que el iPhone puede volver a sonar solo).
    func marcar(_ c: Cancion, gusta: Bool) {
        meGusta.removeAll { $0.id == c.id }
        if gusta { meGusta.insert(c, at: 0) }
        pendientes.removeAll { $0.cancion.id == c.id && $0.tipo != "escucha" }
        pendientes.append(Pendiente(tipo: gusta ? "megusta" : "quitar", cancion: c))
        guardar()
    }

    /// Los favoritos del servidor (o su copia) con lo marcado sin servidor encima.
    func ajustarFavoritos(_ servidor: [Cancion]?) throws -> [Cancion] {
        let quitadas = Set(pendientes.filter { $0.tipo == "quitar" }.map(\.cancion.id))
        guard let servidor else {
            if meGusta.isEmpty { throw ErrorAPI(mensaje: "El servidor no responde", estado: 0) }
            return meGusta
        }
        let ya = Set(meGusta.map(\.id))
        return meGusta + servidor.filter { !ya.contains($0.id) && !quitadas.contains($0.id) }
    }

    /// Pregunta si el servidor contesta; si no (y hay internet), se pasa a funcionar sin él.
    func comprobar() async {
        guard !activo, Conexion.compartida.disponible else { return }
        if await !responde() { fallos = 1; servidorNoResponde() }
    }

    private func responde() async -> Bool {
        guard let url = URL(string: Sesion.compartida.servidor + "/app/version.json") else { return false }
        let r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        guard let res = try? await URLSession.shared.data(for: r) else { return false }
        return (res.1 as? HTTPURLResponse)?.statusCode == 200
    }

    func escuchada(_ c: Cancion) {
        guard activo, c.ytId != nil else { return }
        pendientes.append(Pendiente(tipo: "escucha", cancion: c))
        if pendientes.count > 300 { pendientes.removeFirst(pendientes.count - 300) }
        guardar()
    }

    /// Al volver el servidor: registra las canciones de internet y manda los Me gusta y las escuchas.
    private func sincronizar() async {
        let lote = pendientes
        guard !lote.isEmpty else { return }
        var vistos = Set<Int>()
        let metas: [[String: Any]] = lote.compactMap { p in
            guard let v = p.cancion.ytId, vistos.insert(p.cancion.id).inserted else { return nil }
            var m: [String: Any] = ["videoId": v, "titulo": p.cancion.nombre, "artista": p.cancion.artista,
                                    "album": p.cancion.album, "duracion": p.cancion.duracionSegundos]
            if let x = p.cancion.portadaUrl { m["portada"] = x }
            return m
        }
        struct Respuesta: Decodable {}
        if !metas.isEmpty { let _: Respuesta? = try? await API.enviarLista("/api/externo/registrar", metas) }
        var quedan: [Pendiente] = []
        for p in lote {
            do {
                switch p.tipo {
                case "megusta": try await API.hacer("POST", "/api/usuario/favoritos/\(p.cancion.id)")
                case "quitar": try await API.hacer("DELETE", "/api/usuario/favoritos/\(p.cancion.id)")
                default: try await API.hacer("POST", "/api/reproducciones", ["cancionId": p.cancion.id, "contexto": "sin-servidor", "segundos": 60])
                }
            } catch let e as ErrorAPI where e.estado == 0 { quedan.append(p) } catch {}
        }
        pendientes = quedan
        if quedan.isEmpty { meGusta = [] }
        guardar()
        await Biblioteca.compartida.cargar()
        NotificationCenter.default.post(name: .bibliotecaCambio, object: nil)
    }

    private var archivo: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("sin-servidor.json")
    }
    private struct Guardado: Codable { var meGusta: [Cancion]; var pendientes: [Pendiente] }
    private func guardar() {
        guard let archivo, let d = try? JSONEncoder().encode(Guardado(meGusta: meGusta, pendientes: pendientes)) else { return }
        try? FileManager.default.createDirectory(at: archivo.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: archivo, options: .atomic)
    }
    private func leer() {
        guard let archivo, let d = try? Data(contentsOf: archivo), let g = try? JSONDecoder().decode(Guardado.self, from: d) else { return }
        meGusta = g.meGusta; pendientes = g.pendientes
    }
}

/// YouTube directo desde el iPhone: la dirección del audio de un video y la radio de una canción.
enum DirectoYT {
    private static let sesion: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12
        return URLSession(configuration: c)
    }()

    /// Dirección del audio y hasta cuándo sirve (YouTube las da por unas 6 horas).
    private actor Cache {
        var datos: [String: (url: URL, vence: Date, agente: String)] = [:]
        func leer(_ v: String) -> (URL, String)? {
            guard let x = datos[v], x.vence > Date() else { return nil }
            return (x.url, x.agente)
        }
        func poner(_ v: String, _ u: URL, _ agente: String) { datos[v] = (u, Date().addingTimeInterval(5 * 3600), agente) }
    }
    private static let cache = Cache()
    /// Lo ya resuelto, para usarlo al instante (el reproductor arma la canción sin esperar).
    nonisolated(unsafe) private static var listas: [String: (URL, String, Date)] = [:]
    private static let candado = NSLock()

    static func lista(_ v: String) -> (url: URL, agente: String)? {
        candado.withLock {
            guard let x = listas[v], x.2 > Date() else { return nil }
            return (x.0, x.1)
        }
    }

    private struct Cliente {
        let nombre: String; let numero: String; let version: String; let agente: String; let extra: [String: Any]
    }
    /// Sin firma que descifrar ni token: dan direcciones de audio directas (la de iOS sirve también para bajarla entera).
    private static let clientes: [Cliente] = [
        Cliente(nombre: "IOS", numero: "5", version: "20.10.4",
                agente: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
                extra: ["deviceMake": "Apple", "deviceModel": "iPhone16,2", "osName": "iPhone", "osVersion": "18.3.2.22D82"]),
        Cliente(nombre: "ANDROID_VR", numero: "28", version: "1.65.10",
                agente: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
                extra: ["deviceMake": "Oculus", "deviceModel": "Quest 3", "androidSdkVersion": 32, "osName": "Android", "osVersion": "12L"]),
    ]

    /// Dirección del audio (m4a si se puede, que el iPhone toca y guarda directo).
    static func audio(_ videoId: String, paraDescargar: Bool = false) async throws -> (url: URL, agente: String) {
        if let x = await cache.leer(videoId), !(paraDescargar && x.0.absoluteString.contains(".m3u8")) { return (x.0, x.1) }
        var ultimo: Error = URLError(.resourceUnavailable)
        for c in clientes {
            do {
                let j = try await player(videoId, c)
                let estado = (j["playabilityStatus"] as? [String: Any])?["status"] as? String
                guard estado == "OK", let datos = j["streamingData"] as? [String: Any] else { continue }
                let formatos = (datos["adaptiveFormats"] as? [[String: Any]] ?? []).filter {
                    ($0["mimeType"] as? String ?? "").hasPrefix("audio/mp4") && $0["url"] is String
                }
                if let mejor = formatos.max(by: { ($0["bitrate"] as? Int ?? 0) < ($1["bitrate"] as? Int ?? 0) }),
                   let s = mejor["url"] as? String, let u = URL(string: s) {
                    await guardarResuelta(videoId, u, c.agente)
                    return (u, c.agente)
                }
                if !paraDescargar, let h = datos["hlsManifestUrl"] as? String, let u = URL(string: h) {
                    await guardarResuelta(videoId, u, c.agente)
                    return (u, c.agente)
                }
            } catch { ultimo = error }
        }
        throw ultimo
    }

    private static func guardarResuelta(_ v: String, _ u: URL, _ agente: String) async {
        await cache.poner(v, u, agente)
        candado.withLock { listas[v] = (u, agente, Date().addingTimeInterval(5 * 3600)) }
    }

    private static func player(_ videoId: String, _ c: Cliente) async throws -> [String: Any] {
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else { throw URLError(.badURL) }
        var cliente: [String: Any] = ["clientName": c.nombre, "clientVersion": c.version, "hl": "es", "gl": Locale.current.region?.identifier ?? "US"]
        for (k, v) in c.extra { cliente[k] = v }
        let cuerpo: [String: Any] = ["context": ["client": cliente], "videoId": videoId, "contentCheckOk": true, "racyCheckOk": true]
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(c.agente, forHTTPHeaderField: "User-Agent")
        r.setValue(c.numero, forHTTPHeaderField: "X-YouTube-Client-Name")
        r.setValue(c.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        r.httpBody = try JSONSerialization.data(withJSONObject: cuerpo)
        let (d, resp) = try await sesion.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let j = try JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            throw URLError(.badServerResponse)
        }
        return j
    }

    /// La radio de una canción (la lista «a continuación» de YouTube Music), como canciones de la app.
    static func radio(_ videoId: String) async -> [Cancion] {
        guard let url = URL(string: "https://music.youtube.com/youtubei/v1/next?prettyPrint=false") else { return [] }
        let version = "1.20241127.01.00"
        let cuerpo: [String: Any] = ["videoId": videoId, "playlistId": "RDAMVM" + videoId, "isAudioOnly": true,
                                     "context": ["client": ["clientName": "WEB_REMIX", "clientVersion": version, "hl": "es",
                                                            "gl": Locale.current.region?.identifier ?? "US"]]]
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        r.setValue("67", forHTTPHeaderField: "X-YouTube-Client-Name")
        r.setValue(version, forHTTPHeaderField: "X-YouTube-Client-Version")
        r.httpBody = try? JSONSerialization.data(withJSONObject: cuerpo)
        guard let res = try? await sesion.data(for: r), (res.1 as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONSerialization.jsonObject(with: res.0) else { return [] }
        var filas: [[String: Any]] = []
        buscar("playlistPanelVideoRenderer", en: j, &filas)
        return filas.compactMap(cancion(dePanel:)).filter { $0.ytId != videoId }
    }

    private static func buscar(_ clave: String, en o: Any, _ r: inout [[String: Any]]) {
        if let d = o as? [String: Any] {
            for (k, v) in d { if k == clave, let x = v as? [String: Any] { r.append(x) } else { buscar(clave, en: v, &r) } }
        } else if let a = o as? [Any] { for v in a { buscar(clave, en: v, &r) } }
    }

    private static func texto(_ o: Any?) -> String {
        ((o as? [String: Any])?["runs"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
    }

    private static func cancion(dePanel p: [String: Any]) -> Cancion? {
        guard let vid = p["videoId"] as? String else { return nil }
        let partes = texto(p["longBylineText"]).components(separatedBy: " • ")
        let duracion = texto(p["lengthText"]).split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        let miniaturas = ((p["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]) ?? []
        var portada = miniaturas.last?["url"] as? String
        if let x = portada, let rango = x.range(of: "=w") { portada = String(x[..<rango.lowerBound]) + "=w544-h544-l90-rj" }
        return cancion(videoId: vid, titulo: texto(p["title"]), artista: partes.first ?? "", album: partes.count > 1 ? partes[1] : "Single",
                       duracion: duracion, portada: portada)
    }

    /// Una canción de internet armada en el iPhone (mismo id que le daría el servidor).
    static func cancion(videoId: String, titulo: String, artista: String, album: String, duracion: Int, portada: String?) -> Cancion? {
        var m: [String: Any] = ["id": BusquedaDirecta.idExterno("youtube:" + videoId), "nombre": titulo,
                                "artista": artista.isEmpty ? "Artista desconocido" : artista, "album": album.isEmpty ? "Single" : album,
                                "genero": "", "duracionSegundos": duracion, "formato": "m4a", "tieneLetra": false, "ytId": videoId]
        if let portada { m["portadaUrl"] = portada }
        guard let d = try? JSONSerialization.data(withJSONObject: m) else { return nil }
        return try? JSONDecoder().decode(Cancion.self, from: d)
    }
}
