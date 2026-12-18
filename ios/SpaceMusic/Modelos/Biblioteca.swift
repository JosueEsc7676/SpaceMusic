import Foundation
import Observation

/// Datos de la cuenta que usan muchas pantallas: favoritos, playlists propias y guardados.
@MainActor
@Observable
final class Biblioteca {
    static let compartida = Biblioteca()

    private(set) var favoritos: Set<Int> = []
    private(set) var visibles: [Cancion] = []
    private var claveDescarga: String { "bajar-favoritos-" + (CopiaLocal.carpeta()?.path ?? "sin-cuenta") }
    private var cambioDescarga = 0
    var bajarFavoritos: Bool {
        get { _ = cambioDescarga; return UserDefaults.standard.bool(forKey: claveDescarga) }
        set {
            UserDefaults.standard.set(newValue, forKey: claveDescarga)
            cambioDescarga += 1
            if newValue { Descargas.compartido.descargar(visibles) }
            else { Descargas.compartido.detenerEspera(Set(visibles.map(\.id))) }
        }
    }
    private func mostrar(_ lista: [Cancion]) {
        var vistos = Set<Int>()
        visibles = lista.filter { vistos.insert(equivalencias[$0.id] ?? $0.id).inserted }
    }
    private func actualizarLista(_ c: Cancion, _ agregar: Bool) {
        let id = equivalencias[c.id] ?? c.id
        visibles.removeAll { (equivalencias[$0.id] ?? $0.id) == id }
        if agregar {
            visibles.insert(c, at: 0)
            if bajarFavoritos { Descargas.compartido.descargar([c]) }
        }
    }
    private var equivalencias: [Int: Int] = [:]
    @ObservationIgnored private var revisionFavoritos = 0
    private var favoritosPendientes: Set<Int> = []
    private var albumesPendientes: Set<String> = []
    private var playlistsPendientes: Set<Int> = []
    private(set) var playlists: [Playlist] = []
    private(set) var albumesGuardados: [String] = []
    private(set) var playlistsGuardadas: [Int] = []
    @ObservationIgnored private var carga: Task<Void, Never>?
    @ObservationIgnored private var version = UUID()

    func cargar() async {
        if let carga { await carga.value; return }
        let versionActual = version
        let nueva = Task { await cargarDatos() }
        carga = nueva
        await nueva.value
        if versionActual == version { carga = nil }
        // Copias de las pantallas principales, por si el servidor se cae (la app se ve y funciona igual)
        Task { await SinServidor.compartido.prepararCopias() }
    }

    private func cargarDatos() async {
        let cuenta = Sesion.compartida.usuario?.id
        let servidor = Sesion.compartida.servidor
        let revision = revisionFavoritos
        let anteriores = favoritos
        let enCurso = favoritosPendientes
        if equivalencias.isEmpty, let archivo = CopiaLocal.archivo("enlaces-favoritos"),
           let datos = try? Data(contentsOf: archivo), let mapa = try? JSONDecoder().decode([Int:Int].self, from: datos) { equivalencias = mapa }
        if visibles.isEmpty, let copia: [Cancion] = API.copiaGuardada("/api/usuario/favoritos"),
           let lista = try? SinServidor.compartido.ajustarFavoritos(copia) { mostrar(lista) }
        async let lista: [Cancion]? = try? API.get("/api/usuario/favoritos")
        async let f: [Int]? = try? API.get("/api/usuario/favoritos/ids")
        async let p: [Playlist]? = try? API.get("/api/playlists")
        async let g: Guardados? = try? API.get("/api/usuario/guardados")
        let resultado = await (f, p, g, lista)
        guard !Task.isCancelled, cuenta == Sesion.compartida.usuario?.id, servidor == Sesion.compartida.servidor else { return }
        let base = Set(resultado.0 ?? Array(favoritos))
        let recibidos = SinServidor.compartido.ajustarIds(Set(base.map { equivalencias[$0] ?? $0 }), enlaces: equivalencias)
        var preservar = enCurso.union(favoritosPendientes)
        if revision != revisionFavoritos { preservar.formUnion(anteriores.symmetricDifference(favoritos)) }
        favoritos = EstadoCorazones.combinar(recibidos, actuales: favoritos, pendientes: preservar)
        if revision == revisionFavoritos, enCurso.isEmpty, favoritosPendientes.isEmpty,
           let filas = try? SinServidor.compartido.ajustarFavoritos(resultado.3 ?? API.copiaGuardada("/api/usuario/favoritos")) {
            let validos = SinServidor.compartido.ajustarIds(Set(filas.map { equivalencias[$0.id] ?? $0.id }), enlaces: equivalencias)
            mostrar(filas.filter { validos.contains(equivalencias[$0.id] ?? $0.id) })
            favoritos.formUnion(visibles.map { equivalencias[$0.id] ?? $0.id })
            if bajarFavoritos { Descargas.compartido.descargar(visibles) }
        }
        if let lista = resultado.1 { playlists = lista }
        if let guardados = resultado.2 {
            albumesGuardados = guardados.albumes
            playlistsGuardadas = guardados.playlists
        }
    }

    func recargarPlaylists() async {
        let versionActual = version
        if let p: [Playlist] = try? await API.get("/api/playlists"), versionActual == version { playlists = p }
    }

    // MARK: Favoritos

    func vincular(_ externa: Int, con local: Int) {
        guard externa < 0, local > 0, equivalencias[externa] != local else { return }
        equivalencias[externa] = local
        mostrar(visibles)
        if favoritos.remove(externa) != nil { favoritos.insert(local) }
        if let d = try? JSONEncoder().encode(equivalencias) { CopiaLocal.guardar(d, en: CopiaLocal.archivo("enlaces-favoritos")) }
    }

    func esFavorita(_ id: Int) -> Bool {
        favoritos.contains(id) || favoritos.contains(equivalencias[id] ?? id)
    }

    /// Canciones importadas: quedan al momento en el iPhone; el servidor se entera ahora o cuando vuelva.
    func guardarImportadas(_ canciones: [Cancion], meGusta: Bool) {
        let nuevas = meGusta ? canciones.filter { !esFavorita($0.id) } : []
        if !nuevas.isEmpty {
            revisionFavoritos += 1
            favoritos.formUnion(nuevas.map { equivalencias[$0.id] ?? $0.id })
            let ids = Set(nuevas.map(\.id))
            visibles = nuevas + visibles.filter { !ids.contains($0.id) }
            if bajarFavoritos { Descargas.compartido.descargar(nuevas) }
        }
        SinServidor.compartido.encolar(registrar: canciones, meGusta: nuevas)
        NotificationCenter.default.post(name: .bibliotecaCambio, object: nil)
    }

    func agregarFavoritos(_ canciones: [Cancion]) async {
        if SinServidor.compartido.activo {
            guardarImportadas(canciones, meGusta: true)
            Avisos.compartido.mostrar("Canciones agregadas a favoritos")
            return
        }
        let cuenta = Sesion.compartida.usuario?.id
        do {
            for cancion in canciones where !esFavorita(cancion.id) {
                try Task.checkCancellation()
                guard cuenta == Sesion.compartida.usuario?.id else { return }
                try await API.hacer("POST", "/api/usuario/favoritos/\(cancion.id)")
                guard cuenta == Sesion.compartida.usuario?.id else { return }
                revisionFavoritos += 1
                favoritos.insert(equivalencias[cancion.id] ?? cancion.id)
                actualizarLista(cancion, true)
            }
            NotificationCenter.default.post(name: .bibliotecaCambio, object: nil)
            Avisos.compartido.mostrar("Canciones agregadas a favoritos")
        } catch { Avisos.compartido.error(error) }
    }

    func alternarFavorito(_ c: Cancion) {
        let versionActual = version
        let id = equivalencias[c.id] ?? c.id
        guard !favoritosPendientes.contains(id) else { return }
        let relacionados = Set(equivalencias.filter { $0.value == id }.keys).union([id, c.id])
        let originales = favoritos.intersection(relacionados)
        let anterior = visibles.first { relacionados.contains($0.id) }
        let gusta = originales.isEmpty
        revisionFavoritos += 1
        favoritos.subtract(relacionados)
        if gusta { favoritos.insert(id) }
        actualizarLista(c, gusta)
        Avisos.compartido.mostrar(gusta ? "Agregada a tus favoritos" : "Quitada de tus favoritos")
        if SinServidor.compartido.activo || !Conexion.compartida.disponible || SinServidor.compartido.tienePendiente(c.id) {
            SinServidor.compartido.marcar(c, gusta: gusta)
            NotificationCenter.default.post(name: .bibliotecaCambio, object: nil)
            return
        }
        favoritosPendientes.formUnion(relacionados)
        Task {
            defer {
                if versionActual == version {
                    favoritosPendientes.subtract(relacionados)
                    revisionFavoritos += 1
                }
            }
            do {
                do {
                    try await API.hacer(gusta ? "POST" : "DELETE", "/api/usuario/favoritos/\(c.id)")
                } catch let e as ErrorAPI where e.estado == 404 && gusta && c.ytId != nil {
                    // Una pista recién abierta directamente aún puede no existir en el índice de SpaceMusic.
                    var meta: [String:Any] = ["videoId": c.ytId ?? "", "titulo": c.nombre, "artista": c.artista,
                                              "album": c.album, "duracion": c.duracionSegundos]
                    meta["portada"] = c.portadaUrl
                    let r: BusquedaExterna = try await API.enviarLista("/api/externo/registrar", [meta])
                    guard versionActual == version else { return }
                    if let local = r.meta.first?.enBiblioteca { vincular(c.id, con: local) }
                    try await API.hacer("POST", "/api/usuario/favoritos/\(c.id)")
                }
                guard versionActual == version else { return }
                NotificationCenter.default.post(name: .bibliotecaCambio, object: nil)
            } catch {
                guard versionActual == version else { return }
                if let e = error as? ErrorAPI, e.estado == 0 || e.estado >= 500 {
                    SinServidor.compartido.marcar(c, gusta: gusta)
                    NotificationCenter.default.post(name: .bibliotecaCambio, object: nil)
                } else {
                    favoritos.subtract(relacionados)
                    favoritos.formUnion(originales)
                    actualizarLista(anterior ?? c, !gusta)
                    Avisos.compartido.error(error)
                }
            }
        }
    }

    // MARK: Guardados

    func albumGuardado(_ nombre: String) -> Bool { albumesGuardados.contains(nombre) }
    func playlistGuardada(_ id: Int) -> Bool { playlistsGuardadas.contains(id) }

    func alternarAlbum(_ nombre: String) {
        let versionActual = version
        let cuenta = Sesion.compartida.usuario?.id
        guard !albumesPendientes.contains(nombre) else { return }; albumesPendientes.insert(nombre)
        let antes = albumGuardado(nombre)
        if antes { albumesGuardados.removeAll { $0 == nombre } } else { albumesGuardados.insert(nombre, at: 0) }
        Avisos.compartido.mostrar(antes ? "Quitado de tu biblioteca" : "Guardado en tu biblioteca")
        Task {
            defer { if versionActual == version { albumesPendientes.remove(nombre) } }
            do { try await API.hacer(antes ? "DELETE" : "POST", "/api/usuario/guardados/album?clave=\(API.codificar(nombre))") }
            catch {
                guard cuenta == Sesion.compartida.usuario?.id, versionActual == version else { return }
                if antes { albumesGuardados.insert(nombre, at: 0) } else { albumesGuardados.removeAll { $0 == nombre } }
                Avisos.compartido.error(error)
            }
        }
    }

    func alternarPlaylist(_ id: Int) {
        let versionActual = version
        let cuenta = Sesion.compartida.usuario?.id
        guard !playlistsPendientes.contains(id) else { return }; playlistsPendientes.insert(id)
        let antes = playlistGuardada(id)
        if antes { playlistsGuardadas.removeAll { $0 == id } } else { playlistsGuardadas.insert(id, at: 0) }
        Avisos.compartido.mostrar(antes ? "Quitada de tu biblioteca" : "Guardada en tu biblioteca")
        Task {
            defer { if versionActual == version { playlistsPendientes.remove(id) } }
            do { try await API.hacer(antes ? "DELETE" : "POST", "/api/usuario/guardados/playlist?clave=\(id)") }
            catch {
                guard cuenta == Sesion.compartida.usuario?.id, versionActual == version else { return }
                if antes { playlistsGuardadas.insert(id, at: 0) } else { playlistsGuardadas.removeAll { $0 == id } }
                Avisos.compartido.error(error)
            }
        }
    }

    // MARK: Playlists

    func crearPlaylist(nombre: String, descripcion: String = "", publica: Bool = false, canciones: [Int] = []) async throws -> Playlist {
        var cuerpo: [String: Any] = ["nombre": nombre, "descripcion": descripcion, "publica": publica]
        if !canciones.isEmpty { cuerpo["canciones"] = canciones }
        let p: Playlist = try await API.enviar("POST", "/api/playlists", cuerpo)
        NotificationCenter.default.post(name: .bibliotecaCambio, object: p.id)
        await recargarPlaylists()
        return p
    }

    func agregar(_ canciones: [Cancion], a p: Playlist) async {
        do {
            try await API.hacer("POST", "/api/playlists/\(p.id)/canciones", ["ids": canciones.map(\.id)])
            Avisos.compartido.mostrar("Agregada a “\(p.nombre)”")
            // Al instante: la playlist abierta (o la que abras) ya trae la canción
            NotificationCenter.default.post(name: .bibliotecaCambio, object: p.id)
            await recargarPlaylists()
        } catch {
            Avisos.compartido.error(error)
        }
    }

    // MARK: Sesión

    /// Pide un token nuevo si al actual le quedan menos de 2 días (y trae el rol actualizado).
    func renovarSesionSiHaceFalta() async {
        let s = Sesion.compartida
        guard s.conectado, let resta = s.segundosRestantes(), resta < 2 * 86400 else { return }
        if let r: RespuestaSesion = try? await API.enviar("POST", "/api/auth/refresh") {
            s.guardar(token: r.token, usuario: r.usuario)
        }
    }

    func limpiar() {
        version = UUID()
        favoritosPendientes = []; albumesPendientes = []; playlistsPendientes = []
        carga?.cancel(); carga = nil
        favoritos = []
        visibles = []
        equivalencias = [:]
        revisionFavoritos += 1
        SinServidor.compartido.cerrarCuenta()
        playlists = []
        albumesGuardados = []
        playlistsGuardadas = []
    }
}
