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

    private struct Pendiente: Codable { var tipo: String; var cancion: Cancion; var clave: UUID? = UUID() }
    @ObservationIgnored private var sincronizando = false
    @ObservationIgnored private var sesion = UUID()
    @ObservationIgnored private var reintentar = Date.distantPast
    @ObservationIgnored private var ultimaCuenta: URL?

    func cerrarCuenta() {
        sesion = UUID()
        vigilancia?.cancel()
        activo = false
        sincronizando = false
        meGusta = []
        pendientes = []
        ultimaCuenta = nil
    }

    func tienePendiente(_ id: Int) -> Bool {
        pendientes.contains { ["megusta", "quitar"].contains($0.tipo) && $0.cancion.id == id }
    }

    func ajustarIds(_ ids: Set<Int>, enlaces: [Int:Int]) -> Set<Int> {
        activarCuenta()
        var resultado = ids
        for p in pendientes where p.tipo == "megusta" || p.tipo == "quitar" {
            let id = enlaces[p.cancion.id] ?? p.cancion.id
            if p.tipo == "quitar" { resultado.remove(id) }
            else { resultado.insert(id) }
        }
        return resultado
    }

    private func activarCuenta() {
        guard let archivo, ultimaCuenta != archivo else { return }
        ultimaCuenta = archivo
        meGusta = []
        pendientes = []
        leer()
    }

    private init() { activarCuenta() }

    // MARK: Estado del servidor

    /// Una petición al servidor falló por conexión (con internet disponible).
    func servidorNoResponde() {
        fallos += 1
        guard !activo, fallos >= 2, Conexion.compartida.disponible else { return }
        activo = true   // sin avisos: la app se ve y funciona igual
        vigilar()
    }

    /// El servidor contestó.
    func servidorResponde() {
        fallos = 0
        activarCuenta()
        if activo {
            activo = false
            vigilancia?.cancel(); vigilancia = nil
            reintentar = .distantPast
        }
        guard !sincronizando, !pendientes.isEmpty, Date() >= reintentar else { return }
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
        activarCuenta()
        meGusta.removeAll { $0.id == c.id }
        if gusta { meGusta.insert(c, at: 0) }
        pendientes.removeAll { $0.cancion.id == c.id && $0.tipo != "escucha" }
        pendientes.append(Pendiente(tipo: gusta ? "megusta" : "quitar", cancion: c))
        guardar()
        if !activo { reintentar = .distantPast; vigilar() }
    }

    /// Canciones importadas: se registran en el servidor (y se marcan como Me gusta) ahora o cuando vuelva.
    func encolar(registrar: [Cancion], meGusta nuevas: [Cancion]) {
        activarCuenta()
        let ids = Set(nuevas.map(\.id))
        if !ids.isEmpty {
            meGusta = nuevas + meGusta.filter { !ids.contains($0.id) }
            pendientes.removeAll { ids.contains($0.cancion.id) && ($0.tipo == "megusta" || $0.tipo == "quitar") }
            pendientes += nuevas.map { Pendiente(tipo: "megusta", cancion: $0) }
        }
        pendientes += registrar.filter { $0.ytId != nil && $0.id < 0 && !ids.contains($0.id) }.map { Pendiente(tipo: "registrar", cancion: $0) }
        guard !pendientes.isEmpty else { return }
        reintentar = .distantPast
        guardar()
        if !activo { Task { await sincronizar() } }
    }

    /// Los favoritos del servidor (o su copia) con lo marcado sin servidor encima.
    func ajustarFavoritos(_ servidor: [Cancion]?) throws -> [Cancion] {
        activarCuenta()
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
        guard activo else { return }
        pendientes.append(Pendiente(tipo: "escucha", cancion: c))
        if pendientes.filter({ $0.tipo == "escucha" }).count > 300, let i = pendientes.firstIndex(where: { $0.tipo == "escucha" }) { pendientes.remove(at: i) }
        guardar()
    }

    /// Al volver el servidor: registra las canciones de internet y manda los Me gusta y las escuchas.
    private func sincronizar() async {
        guard !sincronizando else { return }
        sincronizando = true
        let turno = sesion
        defer { if turno == sesion { sincronizando = false } }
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
        // De 100 en 100 (una lista importada puede traer cientos)
        var registradas = true
        for i in stride(from: 0, to: metas.count, by: 100) {
            let r: Respuesta? = try? await API.enviarLista("/api/externo/registrar", Array(metas[i..<min(i + 100, metas.count)]))
            if r == nil { registradas = false }
        }
        var confirmados = Set<UUID>()
        for p in lote {
            guard turno == sesion, !activo else { break }
            guard let clave = p.clave, pendientes.contains(where: { $0.clave == clave }) else { continue }
            do {
                switch p.tipo {
                case "megusta": try await API.hacer("POST", "/api/usuario/favoritos/\(p.cancion.id)")
                case "registrar": guard registradas else { continue }
                case "quitar": try await API.hacer("DELETE", "/api/usuario/favoritos/\(p.cancion.id)")
                default: try await API.hacer("POST", "/api/reproducciones", ["cancionId": p.cancion.id, "contexto": "sin-servidor", "segundos": 60])
                }
                confirmados.insert(clave)
            } catch { continue }
        }
        guard turno == sesion else { return }
        pendientes.removeAll { $0.clave.map(confirmados.contains) == true }
        meGusta.removeAll { c in !pendientes.contains { $0.tipo == "megusta" && $0.cancion.id == c.id } }
        reintentar = pendientes.isEmpty ? .distantPast : Date().addingTimeInterval(25)
        guardar()
        if !pendientes.isEmpty { vigilar() }
        await Biblioteca.compartida.cargar()
        NotificationCenter.default.post(name: .bibliotecaCambio, object: nil)
    }

    // MARK: Canciones de la biblioteca sin servidor

    /// Id de YouTube encontrado para una canción de la biblioteca (por nombre y artista), guardado en el iPhone.
    @ObservationIgnored private var encontrados: [Int: String] = (UserDefaults.standard.dictionary(forKey: "sinServidor.encontrados") as? [String: String] ?? [:])
        .reduce(into: [:]) { r, x in if let k = Int(x.key) { r[k] = x.value } }

    func idYouTube(_ c: Cancion) -> String? { c.ytId ?? encontrados[c.id] }

    /// Busca la canción en YouTube Music por su nombre y artista (la primera que coincide) y la recuerda.
    func buscarEnYouTube(_ c: Cancion) async -> String? {
        if let v = idYouTube(c) { return v }
        let q = "\(c.nombre) \(c.artista == "Artista desconocido" ? "" : c.artista)"
        guard let p = try? await BusquedaDirecta.buscar(q),
              let v = p.canciones.compactMap({ $0["videoId"] as? String }).first else { return nil }
        encontrados[c.id] = v
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: encontrados.map { (String($0.key), $0.value) }), forKey: "sinServidor.encontrados")
        return v
    }

    /// Con el servidor arriba se dejan guardadas las pantallas principales: si se cae, se ven igual.
    func prepararCopias() async {
        guard !activo else { return }
        let rutas = ["/api/inicio", "/api/usuario/favoritos", "/api/playlists", "/api/albumes", "/api/usuario/guardados"]
        for r in rutas { let _: Ignorar? = try? await API.get(r) }
    }

    private var archivo: URL? {
        guard let id = Sesion.compartida.usuario?.id else { return nil }
        let key = CopiaLocal.huella(Sesion.compartida.servidor + "-" + String(id))
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("sin-servidor-" + key + ".json")
    }
    private struct Guardado: Codable { var meGusta: [Cancion]; var pendientes: [Pendiente] }
    private func guardar() {
        guard let archivo, let d = try? JSONEncoder().encode(Guardado(meGusta: meGusta, pendientes: pendientes)) else { return }
        try? FileManager.default.createDirectory(at: archivo.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: archivo, options: .atomic)
    }
    private func leer() {
        guard let archivo else { return }
        let anterior = archivo.deletingLastPathComponent().appendingPathComponent("sin-servidor.json")
        if !FileManager.default.fileExists(atPath: archivo.path), FileManager.default.fileExists(atPath: anterior.path) {
            try? FileManager.default.moveItem(at: anterior, to: archivo)
        }
        guard let d = try? Data(contentsOf: archivo), var g = try? JSONDecoder().decode(Guardado.self, from: d) else { return }
        for i in g.pendientes.indices where g.pendientes[i].clave == nil { g.pendientes[i].clave = UUID() }
        meGusta = g.meGusta; pendientes = g.pendientes
    }
}

/// YouTube directo desde el iPhone: el audio de un video y la radio de una canción.
/// El audio sale del HLS de solo audio que da el cliente de visionOS (sin firma ni token); las direcciones directas
/// de los otros clientes ya solo entregan el primer MB.
enum DirectoYT {
    static let agente = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    private static let sesion: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.httpAdditionalHeaders = ["User-Agent": agente]
        return URLSession(configuration: c)
    }()

    /// Lista HLS del audio (AAC ~128 kb/s) y hasta cuándo sirve (YouTube las da por unas 6 horas).
    private struct Resuelta { let lista: URL; let vence: Date }
    nonisolated(unsafe) private static var resueltas: [String: Resuelta] = [:]
    nonisolated(unsafe) private static var visitante: (valor: String, vence: Date)?
    private static let candado = NSLock()

    /// Lo ya resuelto, para usarlo al instante (el reproductor arma la canción sin esperar).
    static func lista(_ v: String) -> (url: URL, agente: String)? {
        candado.withLock {
            guard let x = resueltas[v], x.vence > Date() else { return nil }
            return (x.lista, agente)
        }
    }

    /// País de 2 letras (con un idioma como «es-419» YouTube responde con error).
    static var region: String {
        let r = Locale.current.region?.identifier ?? ""
        return r.count == 2 && r.allSatisfy(\.isLetter) ? r.uppercased() : "US"
    }

    /// Identificador de visitante que YouTube pide (sw.js_data, ~3 KB; se guarda un día).
    private static func visitanteActual() async throws -> String {
        if let v = candado.withLock({ visitante }), v.vence > Date() { return v.valor }
        guard let url = URL(string: "https://www.youtube.com/sw.js_data") else { throw URLError(.badURL) }
        let (d, _) = try await sesion.data(from: url)
        let t = String(decoding: d, as: UTF8.self)
        guard let r = t.range(of: #""(Cg[A-Za-z0-9_%-]{10,})""#, options: .regularExpression) else { throw URLError(.cannotParseResponse) }
        let valor = String(t[r].dropFirst().dropLast()).removingPercentEncoding ?? ""
        candado.withLock { visitante = (valor, Date().addingTimeInterval(86400)) }
        return valor
    }

    /// Lista HLS del audio de un video (la toca AVPlayer directo, con adelantar incluido).
    static func audio(_ videoId: String) async throws -> (url: URL, agente: String) {
        if let x = lista(videoId) { return x }
        let vd = try await visitanteActual()
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else { throw URLError(.badURL) }
        let cliente: [String: Any] = ["clientName": "VISIONOS", "clientVersion": "1.02", "deviceMake": "Apple",
                                      "deviceModel": "RealityDevice17,1", "userAgent": agente, "osName": "visionOS",
                                      "osVersion": "26.5.23O471", "visitorData": vd, "hl": "es", "gl": region]
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("101", forHTTPHeaderField: "X-YouTube-Client-Name")
        r.setValue("1.02", forHTTPHeaderField: "X-YouTube-Client-Version")
        r.setValue(vd, forHTTPHeaderField: "X-Goog-Visitor-Id")
        r.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["context": ["client": cliente], "videoId": videoId,
                                                                 "contentCheckOk": true, "racyCheckOk": true])
        let (d, resp) = try await sesion.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let j = try JSONSerialization.jsonObject(with: d) as? [String: Any],
              let hls = (j["streamingData"] as? [String: Any])?["hlsManifestUrl"] as? String, let maestro = URL(string: hls) else {
            candado.withLock { visitante = nil }
            throw URLError(.resourceUnavailable)
        }
        let (dm, _) = try await sesion.data(from: maestro)
        var elegida: String?
        for l in String(decoding: dm, as: UTF8.self).split(separator: "\n") where l.hasPrefix("#EXT-X-MEDIA") && l.contains("TYPE=AUDIO") {
            guard let a = l.range(of: "URI=\""), let b = l[a.upperBound...].firstIndex(of: "\"") else { continue }
            let u = String(l[a.upperBound..<b])
            if elegida == nil || u.contains("/itag/234/") { elegida = u }
        }
        guard let e = elegida, let lista = URL(string: e, relativeTo: maestro)?.absoluteURL else { throw URLError(.resourceUnavailable) }
        candado.withLock { resueltas[videoId] = Resuelta(lista: lista, vence: Date().addingTimeInterval(5 * 3600)) }
        return (lista, agente)
    }

    /// La canción entera para guardarla: los trozos unidos sin su etiqueta ID3 forman un archivo .aac normal.
    static func bajar(_ videoId: String, progreso: @escaping @MainActor (Double) -> Void) async throws -> (URL, String) {
        for intento in 0...1 {
            try Task.checkCancellation()
            let temporal = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            do {
                let fuente = try await audio(videoId)
                let (d, r) = try await sesion.data(from: fuente.url)
                guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let plan = try SegmentosAudio.lista(d, base: r.url ?? fuente.url)
                guard FileManager.default.createFile(atPath: temporal.path, contents: nil) else { throw URLError(.cannotCreateFile) }
                let archivo = try FileHandle(forWritingTo: temporal)
                defer { try? archivo.close() }
                for (i, u) in plan.urls.enumerated() {
                    try Task.checkCancellation()
                    let audio = try await segmento(u, aac: plan.formato == "aac")
                    try archivo.write(contentsOf: audio)
                    await progreso(Double(i+1) / Double(plan.urls.count))
                }
                return (temporal, plan.formato)
            } catch {
                try? FileManager.default.removeItem(at: temporal)
                try Task.checkCancellation()
                if intento == 1 { throw error }
                candado.withLock { resueltas[videoId] = nil }
            }
        }
        throw URLError(.resourceUnavailable)
    }

    private static func segmento(_ url: URL, aac: Bool) async throws -> Data {
        for intento in 0..<3 {
            try Task.checkCancellation()
            do {
                var peticion = URLRequest(url: url, timeoutInterval: 15)
                if intento > 0 { peticion.cachePolicy = .reloadIgnoringLocalCacheData }
                let (datos, resp) = try await sesion.data(for: peticion)
                guard (resp as? HTTPURLResponse)?.statusCode == 200, !datos.isEmpty else { throw URLError(.badServerResponse) }
                let audio = aac ? sinID3(datos) : datos
                guard !aac || SegmentosAudio.aacCompleto(audio) else { throw URLError(.cannotDecodeContentData) }
                return audio
            } catch {
                try Task.checkCancellation()
                if intento == 2 { throw error }
                try await Task.sleep(for: .milliseconds(350 * (intento + 1)))
            }
        }
        throw URLError(.networkConnectionLost)
    }

    static func sinID3(_ d: Data) -> Data {
        let b = [UInt8](d)
        var i = 0
        while b.count - i > 10, b[i] == 0x49, b[i + 1] == 0x44, b[i + 2] == 0x33 {
            let n = (Int(b[i + 6] & 127) << 21) | (Int(b[i + 7] & 127) << 14) | (Int(b[i + 8] & 127) << 7) | Int(b[i + 9] & 127)
            i += 10 + n + ((b[i + 5] & 16) != 0 ? 10 : 0)
        }
        return i >= b.count ? Data() : Data(b[i...])
    }

    /// La radio de una canción (la lista «a continuación» de YouTube Music), como canciones de la app.
    static func radio(_ videoId: String) async -> [Cancion] {
        guard let url = URL(string: "https://music.youtube.com/youtubei/v1/next?prettyPrint=false") else { return [] }
        let version = "1.20241127.01.00"
        let cuerpo: [String: Any] = ["videoId": videoId, "playlistId": "RDAMVM" + videoId, "isAudioOnly": true,
                                     "context": ["client": ["clientName": "WEB_REMIX", "clientVersion": version, "hl": "es", "gl": region]]]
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
