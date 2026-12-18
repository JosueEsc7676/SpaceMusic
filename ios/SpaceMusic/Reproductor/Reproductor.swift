import AVFoundation
import MediaPlayer
import Observation
import UIKit

enum ModoRepetir: Int, CaseIterable {
    case no, todo, una

    /// Como lo entiende el control remoto (web y TV): off | all | one.
    var clave: String { self == .todo ? "all" : self == .una ? "one" : "off" }
    init(clave: String?) { self = clave == "all" ? .todo : clave == "one" ? .una : .no }
}

/// Reproductor de música con cola, radio automática y controles en la pantalla bloqueada.
///
/// Usa AVQueuePlayer con la canción actual y la siguiente ya cargada, así el cambio
/// de canción es instantáneo y funciona con la pantalla apagada.
@MainActor
@Observable
final class Reproductor {
    static let compartido = Reproductor()

    private(set) var cola: [Cancion] = []
    private(set) var indice = 0
    private(set) var sonando = false
    private(set) var cargando = false {
        didSet { if cargando != oldValue { programarEspera() } }
    }
    /// Indicador de espera visible: solo si la carga dura más de 0,6 s (evita parpadeos y ruedas eternas en cada cambio).
    private(set) var esperaVisible = false
    private(set) var tiempo: Double = 0
    private(set) var duracion: Double = 0
    private(set) var aleatorio = false
    private(set) var repetir: ModoRepetir = .no
    /// Al terminar la cola sigue con canciones parecidas.
    var radioAutomatica = true {
        didSet { UserDefaults.standard.set(radioAutomatica, forKey: "radioAutomatica") }
    }
    /// Automix (como en la web): las canciones se mezclan como un DJ, en el compás y con el tempo igualado.
    var automix = false {
        didSet {
            UserDefaults.standard.set(automix, forKey: "automix")
            if mezclaActiva { prepararAutomix() } else { cortarMezcla() }
            reconectarProcesador()
        }
    }
    private(set) var contexto = "otro"
    var quiereReproducir: Bool { intencionSonar }
    private(set) var error: String?

    var actual: Cancion? { cola.indices.contains(indice) ? cola[indice] : nil }

    /// Radio con IA: el locutor habla antes de cada canción (si tarda o falla, la canción suena igual).
    @ObservationIgnored var debePresentar: ((Cancion) -> Bool)?
    @ObservationIgnored var antesDeSonar: (@MainActor (Cancion) async -> Void)?

    /// Si suena la radio con IA, primero el locutor y luego `sonar`. Devuelve false si no hay locutor.
    @ObservationIgnored private var turnoLocutor = UUID()
    @ObservationIgnored private var locutorActivo = false
    private func conLocutor(_ c: Cancion, _ sonar: @escaping @MainActor () -> Void) -> Bool {
        guard contexto == "radio-ia" || contexto == "dj", debePresentar?(c) != false, let antes = antesDeSonar else { return false }
        let turno = UUID(); turnoLocutor = turno
        subidaVolumen?.cancel(); locutorActivo = true
        jugador.pause(); jugador.volume = 0
        Task { @MainActor [weak self] in
            await antes(c)
            guard let self, self.turnoLocutor == turno else { return }
            self.locutorActivo = false
            guard self.actual?.id == c.id, self.intencionSonar else { self.jugador.volume = Float(self.volumen); return }
            self.jugador.volume = 0
            sonar()
            self.subirVolumenDurante(3)
        }
        return true
    }
    /// Tiempo exacto del audio para la letra palabra a palabra. Es una lectura directa: no provoca redibujos.
    var tiempoExacto: Double {
        if remoto != nil { return tiempoRemoto }
        let t = jugador.currentTime().seconds
        return t.isFinite ? t : tiempo
    }
    var siguientes: [Cancion] { indice + 1 < cola.count ? Array(cola[(indice + 1)...]) : [] }

    @ObservationIgnored private let jugador = AVQueuePlayer()
    @ObservationIgnored private var itemActual: AVPlayerItem?
    @ObservationIgnored private var itemSiguiente: AVPlayerItem?
    @ObservationIgnored private var indiceSiguiente: Int?
    @ObservationIgnored private var obsItem: NSKeyValueObservation?
    @ObservationIgnored private var obsEstado: NSKeyValueObservation?
    @ObservationIgnored private var obsBuffer: NSKeyValueObservation?
    @ObservationIgnored private var obsControl: NSKeyValueObservation?
    @ObservationIgnored private var obsTiempo: Any?
    @ObservationIgnored private var ordenOriginal: [Cancion] = []
    @ObservationIgnored private var pidiendoRadio: UUID?
    @ObservationIgnored private var versionCola = UUID()
    @ObservationIgnored private var escuchado: Double = 0
    @ObservationIgnored private var ultimoTick: Double = 0
    @ObservationIgnored private var registrada = false
    @ObservationIgnored private var anteriores: [Int] = []
    @ObservationIgnored private var portadaNowPlaying: (id: Int, arte: MPMediaItemArtwork)?
    @ObservationIgnored private var saltosSeguidos = 0
    @ObservationIgnored private var intencionSonar = false
    @ObservationIgnored private var tareaEspera: Task<Void, Never>?
    /// La siguiente canción se precarga cuando la actual ya está lista, para no competir por la red al arrancar.
    @ObservationIgnored private var siguientePendiente = false
    @ObservationIgnored private var esperandoRadioAlFinal = false
    /// Vigila que la canción empiece: si no carga a tiempo se reintenta una vez y luego se explica el fallo.
    @ObservationIgnored private var vigilante: Task<Void, Never>?
    @ObservationIgnored private var reintentada: Int?
    /// Canciones de internet cuyo audio directo de YouTube falló (se usa el del servidor) o que deben ir directo.
    @ObservationIgnored private var directoFallido: Set<Int> = []
    @ObservationIgnored private var forzarDirecto: Set<Int> = []
    @ObservationIgnored private var caminoAlterno: Int?

    /// Id de YouTube si esta canción se toca directo desde el iPhone: las de internet (más rápido que pasar por el
    /// servidor, que tenía que bajarla antes) y todas si el servidor no responde. Nunca si ya está descargada.
    private func directo(_ c: Cancion) -> String? {
        guard let v = SinServidor.compartido.idYouTube(c), Descargas.compartido.archivo(de: c.id) == nil else { return nil }
        if SinServidor.compartido.activo || forzarDirecto.contains(c.id) { return v }
        return c.id < 0 && !directoFallido.contains(c.id) ? v : nil
    }

    /// Mensaje para la gente (sin códigos ni detalles técnicos).
    private func avisarNoSuena(_ c: Cancion?) {
        error = "No se pudo reproducir “\(c?.nombre ?? "esta canción")”. Prueba de nuevo en un momento."
    }
    @ObservationIgnored private var guardadaAlEscuchar = false

    private init() {
        radioAutomatica = UserDefaults.standard.object(forKey: "radioAutomatica") as? Bool ?? true
        // Activado por defecto, como en Apple Music
        automix = UserDefaults.standard.object(forKey: "automix") as? Bool ?? true
        ArteBloqueo.ajustarPantalla()
        ArteBloqueo.lado = EstiloBloqueo.guardado.pantallaCompleta ? 2048 : 1500
        jugador.actionAtItemEnd = .pause
        jugador.automaticallyWaitsToMinimizeStalling = true
        configurarAudio()
        configurarControlesRemotos()
        observar()
    }

    private struct EstadoGuardado: Codable {
        let cola: [Cancion]
        let original: [Cancion]
        let indice: Int
        let tiempo: Double
        let contexto: String
        let aleatorio: Bool
        let repetir: Int
    }
    @ObservationIgnored private var subidaVolumen: Task<Void, Never>?
    var finTemporizador: Date?
    var dormirAlTerminar = false
    @ObservationIgnored private var temporizador: Task<Void, Never>?
    @ObservationIgnored private var ultimoGuardado = Date.distantPast
    @ObservationIgnored private var restaurando = false
    @ObservationIgnored private var reanudarTrasInterrupcion = false

    func programarSueno(minutos: Int?) {
        temporizador?.cancel()
        finTemporizador = nil
        jugador.volume = 1
        dormirAlTerminar = false
        guard let minutos else { return }
        finTemporizador = Date().addingTimeInterval(Double(minutos) * 60)
        temporizador = Task {
            let duracion = Double(minutos * 60)
            let inicio = Date()
            while !Task.isCancelled {
                let restante = duracion - Date().timeIntervalSince(inicio)
                if restante <= 0 { break }
                jugador.volume = Float(min(1, restante / 30))
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard !Task.isCancelled else { return }
            pausarLocal(); finTemporizador = nil; jugador.volume = 1
        }
    }

    // MARK: - Control externo (SyncPlay)

    /// Acciones del usuario que, dentro de un SyncPlay, se mandan al SyncPlay en vez de aplicarse solo aquí.
    enum AccionExterna {
        case poner(canciones: [Cancion], desde: Int, contexto: String)
        case continuar, pausar, alternar, siguiente, anterior
        case buscar(Double)
        /// Terminó una pausa local (llamada, Siri…): SyncPlay decide si volver a sonar y dónde.
        case retomarLocal
    }

    /// Si devuelve true, la acción la atiende otro (SyncPlay) y el reproductor no la aplica por su cuenta.
    @ObservationIgnored var controlExterno: ((AccionExterna) -> Bool)?
    /// Mientras SyncPlay aplica su estado, las acciones no se le devuelven como órdenes.
    @ObservationIgnored var aplicandoExterno = false
    /// Hora (ms) del último inicio hecho por la persona: reproducir, elegir canción, anterior/siguiente.
    /// El control entre dispositivos da el turno de «activo» solo ante un inicio nuevo (no al pasar sola de canción).
    @ObservationIgnored private(set) var inicioUsuario: Double = 0
    private func marcarInicio() { inicioUsuario = Date().timeIntervalSince1970 * 1000 }

    private func externo(_ a: AccionExterna) -> Bool {
        guard !aplicandoExterno else { return false }
        if let c = controlExterno, c(a) { return true }
        return ordenRemota(a)
    }

    /// Ejecuta acciones del reproductor sin que se conviertan en órdenes para el SyncPlay.
    func sinControlExterno(_ fn: () -> Void) {
        let antes = aplicandoExterno
        aplicandoExterno = true
        fn()
        aplicandoExterno = antes
    }

    // MARK: - Otro dispositivo (como Spotify Connect)

    /// Dispositivo de la cuenta que este reproductor controla. La interfaz es la misma de siempre: muestra su canción,
    /// tiempo, letra y cola, y los botones (reproducir, pausa, siguiente, anterior, mover, volumen y cola) le mandan
    /// la orden. Mientras tanto en este iPhone no suena nada.
    private(set) var remoto: DispositivoRemoto?
    /// Volumen del otro dispositivo (0 a 1).
    private(set) var volumenRemoto: Double = 1
    @ObservationIgnored private var anclaRemota: (segundo: Double, cuando: Date) = (0, .distantPast)
    /// Tras una orden propia se muestra el resultado esperado al instante y no se pisa hasta que llegue la confirmación.
    @ObservationIgnored private var optimistaHasta = Date.distantPast
    @ObservationIgnored private var relojRemoto: Task<Void, Never>?
    /// Lo que había aquí antes de controlar el otro dispositivo (vuelve si se deja de controlar sin traer la música).
    @ObservationIgnored private var guardadoLocal: (cola: [Cancion], indice: Int, tiempo: Double, contexto: String)?
    /// Aleatorio y repetir de este iPhone mientras se muestran los del otro dispositivo.
    @ObservationIgnored private var modosLocales: (aleatorio: Bool, repetir: ModoRepetir)?

    /// Segundo en que va el otro dispositivo ahora (con el reloj del servidor).
    private var tiempoRemoto: Double {
        let t = anclaRemota.segundo + (sonando ? Date().timeIntervalSince(anclaRemota.cuando) : 0)
        return duracion > 0 ? min(t, duracion) : t
    }

    /// Lo llama `ControlRemoto` cada vez que cambia el estado de la cuenta: refleja el dispositivo (o nil para dejarlo).
    func reflejar(_ d: DispositivoRemoto?) {
        guard let d else {
            if remoto != nil { salirDeRemoto(restaurar: true) }
            return
        }
        guard let c = d.cancion else {
            // Elegido a propósito aunque allá no suene nada (como Spotify Connect): se queda apuntando a ese
            // dispositivo y lo próximo que se ponga suena allá
            guard ControlRemoto.compartido.esElegido(d.id) else {
                if remoto != nil { salirDeRemoto(restaurar: true) }
                return
            }
            let entrando = remoto == nil
            remoto = d
            if entrando { entrarEnRemoto() }
            guard entrando || Date() >= optimistaHasta else { return }
            if !cola.isEmpty { cola = []; indice = 0 }
            duracion = 0; sonando = false; cargando = false
            volumenRemoto = d.volumen
            anclaRemota = (0, Date()); tiempo = 0
            return
        }
        let entrando = remoto == nil
        remoto = d
        if entrando { entrarEnRemoto() }
        guard entrando || Date() >= optimistaHasta else { return }
        let colaNueva = [c] + (d.cola ?? [])
        if actual?.id != c.id || cola.map(\.id) != colaNueva.map(\.id) {
            let otraCancion = actual?.id != c.id
            cola = colaNueva
            indice = 0
            if otraCancion { Letras.compartido.cargar(c) }
        }
        duracion = d.duracion > 0 ? d.duracion : Double(c.duracionSegundos)
        sonando = d.sonando
        cargando = false
        volumenRemoto = d.volumen
        aleatorio = d.aleatorio ?? false
        repetir = ModoRepetir(clave: d.repetir)
        anclaRemota = (ControlRemoto.compartido.posicion(d), Date())
        tiempo = anclaRemota.segundo
    }

    private func entrarEnRemoto() {
        if !cola.isEmpty { guardadoLocal = (cola, indice, tiempo, contexto) }
        modosLocales = (aleatorio, repetir)
        vigilante?.cancel()
        intencionSonar = false
        jugador.pause()
        itemActual = nil
        itemSiguiente = nil
        indiceSiguiente = nil
        jugador.removeAllItems()
        error = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        vigilarBotonesVolumen(true)
        relojRemoto?.cancel()
        relojRemoto = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.remoto != nil else { return }
                self.tiempo = self.tiempoRemoto
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    /// Deja de controlar el otro dispositivo. `restaurar`: vuelve lo que había aquí (en pausa); si no, queda vacío
    /// para que quien llama ponga la música aquí (por ejemplo «Escuchar en este iPhone»).
    func salirDeRemoto(restaurar: Bool) {
        guard remoto != nil else { return }
        vigilarBotonesVolumen(false)
        relojRemoto?.cancel()
        relojRemoto = nil
        remoto = nil
        optimistaHasta = .distantPast
        sonando = false
        cargando = false
        let g = guardadoLocal
        guardadoLocal = nil
        if let m = modosLocales { aleatorio = m.aleatorio; repetir = m.repetir }
        modosLocales = nil
        if restaurar, let g, g.cola.indices.contains(g.indice) {
            cola = g.cola
            indice = g.indice
            contexto = g.contexto
            restaurando = true
            cargarActual(reproducir: false)
            restaurando = false
            let t = g.tiempo
            Task { @MainActor [weak self] in
                for _ in 0..<40 {
                    guard let self, self.remoto == nil else { return }
                    if self.listaParaBuscar { self.buscar(t); return }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        } else {
            cola = []
            indice = 0
            tiempo = 0
            duracion = 0
            actualizarNowPlaying()
        }
    }

    private func anclarRemoto(_ segundo: Double, sonando nuevo: Bool) {
        sonando = nuevo
        anclaRemota = (segundo, Date())
        tiempo = segundo
    }

    /// Manda al otro dispositivo lo que se tocó en el reproductor. Devuelve true si la acción era para él.
    private func ordenRemota(_ a: AccionExterna) -> Bool {
        guard let d = remoto else { return false }
        let id = d.id
        func mandar(_ accion: String, _ datos: [String: Any] = [:]) {
            optimistaHasta = Date().addingTimeInterval(2)
            // Lo que se ve aquí, por si allá no quedó nada cargado (la app de la TV se cerró y se volvió a abrir)
            let visible = Array(cola.dropFirst(indice).prefix(100)).map(\.id)
            let segundo = tiempoRemoto
            Task { @MainActor in
                do {
                    do { try await ControlRemoto.compartido.ordenar(id, accion, datos) }
                    catch let e as ErrorControl where accion == "play" && e.mensaje.contains("nada para reproducir") && !visible.isEmpty {
                        try await ControlRemoto.compartido.ordenar(id, "reproducir", ["cancionIds": visible, "indice": 0, "segundo": segundo])
                    }
                }
                catch {
                    self.optimistaHasta = .distantPast
                    Avisos.compartido.error(error)
                    ControlRemoto.compartido.reflejar()
                }
            }
        }
        switch a {
        case .poner(let canciones, let desde, _):
            guard !canciones.isEmpty else { return true }
            let lista = Array(canciones[min(max(desde, 0), canciones.count - 1)...].prefix(100))
            cola = lista
            indice = 0
            if let c = lista.first { duracion = Double(c.duracionSegundos); Letras.compartido.cargar(c) }
            anclarRemoto(0, sonando: true)
            mandar("reproducir", ["cancionIds": lista.map(\.id), "indice": 0, "segundo": 0])
        case .continuar:
            anclarRemoto(tiempoRemoto, sonando: true)
            mandar("play")
        case .pausar:
            anclarRemoto(tiempoRemoto, sonando: false)
            mandar("pause")
        case .alternar:
            let nuevo = !sonando
            anclarRemoto(tiempoRemoto, sonando: nuevo)
            mandar(nuevo ? "play" : "pause")
        case .siguiente:
            if indice + 1 < cola.count {
                cola.removeFirst(indice + 1)
                indice = 0
                if let c = actual { duracion = Double(c.duracionSegundos); Letras.compartido.cargar(c) }
                anclarRemoto(0, sonando: true)
            }
            mandar("next")
        case .anterior:
            mandar("prev")
        case .buscar(let t):
            anclarRemoto(max(0, t), sonando: sonando)
            mandar("seek", ["segundo": max(0, t)])
        case .retomarLocal:
            return false
        }
        return true
    }

    /// Cambios de «A continuación» hechos aquí (agregar, quitar, mover, borrar) se mandan al otro dispositivo.
    private func enviarColaRemota() {
        guard let d = remoto else { return }
        optimistaHasta = Date().addingTimeInterval(2)
        let ids = siguientes.prefix(100).map(\.id)
        Task { @MainActor in
            do { try await ControlRemoto.compartido.ordenar(d.id, "cola", ["cancionIds": ids]) }
            catch { Avisos.compartido.error(error) }
        }
    }

    /// Orden «cola» que llega de otro dispositivo: cambia lo que sigue sin tocar la canción actual.
    func reemplazarSiguientes(_ canciones: [Cancion]) {
        guard remoto == nil, actual != nil else { return }
        cola = Array(cola[...indice]) + canciones
        prepararSiguiente()
    }

    /// Pausa solo en este iPhone (llamada, audífonos desconectados, temporizador, fallo al cargar).
    /// Dentro de SyncPlay no pausa a todos: este iPhone se queda en pausa hasta que la persona toque reproducir.
    @ObservationIgnored private(set) var pausaLocal = false
    func pausarLocal() {
        guard controlExterno != nil else { pausar(); return }
        pausaLocal = true
        sinControlExterno { pausar() }
    }
    func quitarPausaLocal() { pausaLocal = false }

    /// La letra que suena aparece en la pantalla bloqueada dibujada sobre la portada (grande y legible): la línea
    /// actual en blanco y la siguiente atenuada. El título y el artista quedan normales. Se apaga en el menú de la letra.
    var letraEnBloqueo: Bool = UserDefaults.standard.object(forKey: "letraEnBloqueo") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(letraEnBloqueo, forKey: "letraEnBloqueo")
            lineaBloqueo = nil
            mostrarBloqueo(animar: true)
        }
    }
    /// Cómo se ve la pantalla bloqueada (posición, tipografía, tamaño, color, desenfoque, sombra… o «Original»).
    var estiloBloqueo: EstiloBloqueo = .guardado {
        didSet {
            guard estiloBloqueo != oldValue else { return }
            estiloBloqueo.guardar()
            rehacerBloqueo()
        }
    }

    /// Vuelve a dibujar la portada de la pantalla bloqueada con el estilo nuevo.
    private func rehacerBloqueo() {
        ArteBloqueo.lado = estiloBloqueo.pantallaCompleta ? 2048 : 1500
        precargadas = [:]
        letraMostrada = nil
        arteBloqueo = nil
        imagenBloqueo = nil
        versionEstilo += 1
        baseBloqueo = nil
        guard let c = actual, let p = portadaImagen, p.id == c.id, estiloBloqueo.modo == .letra else { actualizarNowPlaying(); return }
        prepararBaseBloqueo(c, p.img)
    }

    /// Vista previa de la pantalla bloqueada con un estilo (para la pantalla de ajustes).
    func vistaPreviaBloqueo(_ e: EstiloBloqueo) async -> UIImage? {
        guard let p = portadaImagen, p.id == actual?.id else { return nil }
        let img = p.img
        if e.modo == .original { return img }
        let linea: ArteBloqueo.Letra = (lineaBloqueo ?? "Así se verá tu letra en la pantalla bloqueada", siguienteBloqueo ?? "y aquí el verso que sigue")
        return await Task.detached(priority: .userInitiated) {
            ArteBloqueo.cuadro(ArteBloqueo.base(img, estilo: e), de: nil, a: linea, p: 1, encendidas: e.iluminar ? 3 : nil, indice: 1)
        }.value
    }

    @ObservationIgnored private var lineaBloqueo: String?
    @ObservationIgnored private var siguienteBloqueo: String?
    /// Verso (para el lugar del modo flotante) y palabras ya cantadas (para iluminarlas una a una).
    @ObservationIgnored private var indiceBloqueo = 0
    @ObservationIgnored private var indiceSiguienteBloqueo = 1
    @ObservationIgnored private var encendidasBloqueo = 0
    @ObservationIgnored private var encendidasMostradas = -1
    @ObservationIgnored private var ultimoCuadroPalabra = Date.distantPast
    /// Portada original (para dibujar la letra encima) y la última imagen con letra.
    @ObservationIgnored private var portadaImagen: (id: Int, img: UIImage)?

    /// Línea de la letra sincronizada que suena ahora y la siguiente (nil en las pausas o sin letra con tiempos).
    private func lineaActualLetra(_ t: Double) -> (actual: String, siguiente: String?, indice: Int, encendidas: Int, indiceSiguiente: Int)? {
        let letras = Letras.compartido
        // Un poco antes de tiempo: el sistema tarda en hacer el fundido de la portada
        let tl = letras.tiempoLetra(t) + 0.25
        guard let c = actual, letras.cancionId == c.id, letras.sincronizada,
              let i = letras.indice(en: tl), letras.lineas.indices.contains(i) else { return nil }
        let linea = letras.lineas[i]
        let texto = linea.texto.trimmingCharacters(in: .whitespaces)
        guard !texto.isEmpty else { return nil }
        let sig = letras.lineas[(i + 1)...].first { !$0.texto.trimmingCharacters(in: .whitespaces).isEmpty }
        let siguiente = sig?.texto
        let indiceSiguiente = sig.flatMap { s in letras.lineas.firstIndex { $0.id == s.id } } ?? (i + 1)
        // Palabras que ya sonaron: con los tiempos de la letra si los trae; si no, repartidas en la duración del verso
        let total = texto.split(separator: " ").count
        var encendidas: Int
        if !linea.palabras.isEmpty {
            encendidas = linea.palabras.filter { $0.tiempo <= tl }.count
        } else {
            let fin = linea.fin > linea.tiempo ? min(linea.fin, linea.tiempo + 8) : linea.tiempo + 4
            let avance = (tl - linea.tiempo) / max(0.5, (fin - linea.tiempo) * 0.85)
            encendidas = Int((avance * Double(total)).rounded(.up))
        }
        return (texto, siguiente, i, min(max(encendidas, 1), max(total, 1)), indiceSiguiente)
    }

    @ObservationIgnored private var baseBloqueo: (id: Int, base: ArteBloqueo.Base)?
    @ObservationIgnored private var arteBloqueo: (id: Int, arte: MPMediaItemArtwork)?
    /// La imagen que se ve ahora en la pantalla bloqueada y su clave (para la portada a pantalla completa).
    @ObservationIgnored private var imagenBloqueo: (id: Int, clave: String, img: UIImage)?
    /// Cambia con cada estilo nuevo: así la pantalla completa no reutiliza videos de otro estilo.
    @ObservationIgnored private var versionEstilo = 0
    @ObservationIgnored private var letraMostrada: ArteBloqueo.Letra?
    @ObservationIgnored private var animacionBloqueo: Task<Void, Never>?

    /// Lo que debería verse ahora en la pantalla bloqueada (la letra, si está activada y hay una línea sonando).
    private var letraDeseada: ArteBloqueo.Letra? {
        guard letraEnBloqueo, estiloBloqueo.modo == .letra, let l = lineaBloqueo else { return nil }
        return (l, siguienteBloqueo)
    }

    /// Prepara la portada vertical (nítida y desenfocada) de la canción para la pantalla bloqueada.
    private func prepararBaseBloqueo(_ c: Cancion, _ img: UIImage) {
        let estilo = estiloBloqueo
        guard estilo.modo == .letra else { return }
        Task { @MainActor [weak self] in
            let base = await Task.detached(priority: .utility) { ArteBloqueo.base(img, estilo: estilo) }.value
            guard self?.estiloBloqueo == estilo else { return }
            guard let self, self.actual?.id == c.id else { return }
            self.baseBloqueo = (c.id, base)
            self.letraMostrada = nil
            self.mostrarBloqueo(animar: false)
        }
    }

    /// Imágenes ya dibujadas para la pantalla bloqueada (la del verso actual y la del siguiente, preparada antes).
    @ObservationIgnored private var precargadas: [String: UIImage] = [:]

    private func claveBloqueo(_ id: Int, _ texto: String?) -> String { "\(id)|\(texto ?? "")" }

    /// Pasa la pantalla bloqueada al verso que suena. La pantalla bloqueada no muestra bien muchos cuadros seguidos
    /// (la animación se veía a saltos): ahora se cambia la imagen una sola vez, en el momento justo, porque la del
    /// verso siguiente ya está dibujada de antemano; el sistema hace el fundido.
    private func mostrarBloqueo(animar: Bool, palabra: Bool = false) {
        // «Original»: solo la portada, sin letra ni sombra
        if estiloBloqueo.modo == .original {
            if arteBloqueo != nil { arteBloqueo = nil; imagenBloqueo = nil }
            actualizarNowPlaying()
            return
        }
        guard let c = actual, let b = baseBloqueo, b.id == c.id else { actualizarNowPlaying(); return }
        let a = letraDeseada
        let estilo = estiloBloqueo
        let vivo = estilo.iluminar || (estilo.posicion == .flotante && estilo.mecer)
        if letraMostrada?.actual == a?.actual, arteBloqueo?.id == c.id, !(palabra && vivo) { return }
        letraMostrada = a
        ultimoCuadroPalabra = Date()
        let encendidas = estilo.iluminar ? encendidasBloqueo : nil
        let indice = indiceBloqueo
        let indiceSig = indiceSiguienteBloqueo
        // El lugar en pantalla solo depende del verso en el modo flotante
        let lugar = estilo.posicion == .flotante ? indice : 0
        let lugarSig = estilo.posicion == .flotante ? indiceSig : 0
        let deriva = CGFloat(Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000))
        animacionBloqueo?.cancel()
        let id = c.id
        let base = b.base
        let clave = claveBloqueo(id, a?.actual) + "|\(lugar)|\(encendidas ?? -1)"
        // Con «verso siguiente» cada imagen depende de dos versos: se dibuja en el momento (sin la precarga)
        let conSiguiente = estiloBloqueo.siguiente
        let siguiente = letraEnBloqueo && !conSiguiente ? siguienteBloqueo : nil
        animacionBloqueo = Task { @MainActor [weak self] in
            guard let self else { return }
            let img: UIImage
            if !conSiguiente, !palabra, let lista = self.precargadas[clave] {
                img = lista
            } else {
                img = await Task.detached(priority: .userInitiated) {
                    ArteBloqueo.cuadro(base, de: nil, a: a, p: 1, encendidas: encendidas, indice: indice, deriva: deriva)
                }.value
            }
            guard !Task.isCancelled, self.actual?.id == id else { return }
            self.arteBloqueo = (id, MPMediaItemArtwork(boundsSize: img.size) { _ in img })
            self.imagenBloqueo = (id, clave, img)
            self.actualizarNowPlaying()
            // Se prepara ya el verso siguiente (y se olvida lo demás)
            self.precargadas = [clave: img]
            guard let siguiente, !siguiente.isEmpty else { return }
            // El verso siguiente ya listo para cambiar justo a tiempo (con su primera palabra encendida)
            let encSig: Int? = estilo.iluminar ? 1 : nil
            let claveSig = self.claveBloqueo(id, siguiente) + "|\(lugarSig)|\(encSig ?? -1)"
            let sig = await Task.detached(priority: .utility) {
                ArteBloqueo.cuadro(base, de: nil, a: (siguiente, nil), p: 1, encendidas: encSig, indice: indiceSig, deriva: deriva)
            }.value
            guard !Task.isCancelled, self.actual?.id == id else { return }
            self.precargadas[claveSig] = sig
            // Pantalla completa: el video del verso siguiente también queda listo antes de que suene
            if #available(iOS 26, *), estilo.pantallaCompleta, ArteAnimado.disponible {
                ArteAnimado.preparar(clave: claveSig + "|v\(self.versionEstilo)", imagen: sig)
            }
        }
    }

    /// Dentro de SyncPlay se guarda más audio por adelantado: los cortes de red no detienen la música.
    @ObservationIgnored var bufferAmplio = false {
        didSet { for item in jugador.items() { item.preferredForwardBufferDuration = bufferAmplio ? 30 : 1 } }
    }

    /// Hay audio de sobra cargado por delante: acelerar un poco no hará que se detenga a cargar.
    var bufferHolgado: Bool {
        guard let item = jugador.currentItem, item.isPlaybackLikelyToKeepUp else { return false }
        let ahora = item.currentTime().seconds
        guard ahora.isFinite else { return false }
        let fin = item.loadedTimeRanges.map(\.timeRangeValue).filter { $0.start.seconds <= ahora + 0.5 }
            .map { $0.end.seconds }.max() ?? 0
        return fin - ahora >= 6 || (duracion > 0 && fin >= duracion - 1)
    }

    /// Ajuste fino de velocidad (0,95–1,05) para alinear con el SyncPlay sin saltos audibles.
    func ajustarVelocidad(_ v: Float) {
        guard jugador.timeControlStatus == .playing else { return }
        let r = min(1.05, max(0.95, v))
        if abs(jugador.rate - r) > 0.001 { jugador.rate = r }
    }

    /// Volumen de la app (0 a 1). Lo cambia, por ejemplo, otro dispositivo de la cuenta (control remoto).
    /// iOS no deja a las apps mover el volumen del sistema: este es el volumen propio del reproductor.
    private(set) var volumen: Double = 1

    func fijarVolumen(_ v: Double) {
        if remoto != nil {
            volumenRemoto = min(1, max(0, v))
            optimistaHasta = Date().addingTimeInterval(2)
            mandarVolumenRemoto()
            return
        }
        volumen = min(1, max(0, v))
        jugador.volume = locutorActivo ? 0 : Float(volumen)
    }

    /// Volumen del otro dispositivo: al mover el control llegan decenas de cambios; se manda uno cada 120 ms
    /// (siempre el último), así la TV o la PC lo siguen al momento sin saturar la conexión.
    @ObservationIgnored private var volumenEnCamino = false
    @ObservationIgnored private var volumenPendiente = false
    private func mandarVolumenRemoto() {
        guard let d = remoto else { return }
        if volumenEnCamino { volumenPendiente = true; return }
        volumenEnCamino = true
        let nuevo = volumenRemoto
        Task { @MainActor in
            do { try await ControlRemoto.compartido.ordenar(d.id, "volumen", ["volumen": nuevo]) }
            catch { if !self.volumenPendiente { Avisos.compartido.error(error) } }
            try? await Task.sleep(for: .milliseconds(120))
            self.volumenEnCamino = false
            if self.volumenPendiente { self.volumenPendiente = false; self.optimistaHasta = Date().addingTimeInterval(2); self.mandarVolumenRemoto() }
        }
    }

    /// Botones de volumen del iPhone mientras se controla otro dispositivo: suben o bajan el volumen de allá.
    @ObservationIgnored private var vigiaVolumen: NSKeyValueObservation?
    private func vigilarBotonesVolumen(_ activo: Bool) {
        vigiaVolumen?.invalidate(); vigiaVolumen = nil
        guard activo else { return }
        let sesion = AVAudioSession.sharedInstance()
        try? sesion.setActive(true)
        vigiaVolumen = sesion.observe(\.outputVolume, options: [.old, .new]) { [weak self] _, cambio in
            guard let viejo = cambio.oldValue, let nuevo = cambio.newValue, viejo != nuevo else { return }
            Task { @MainActor [weak self] in
                guard let self, self.remoto != nil else { return }
                self.fijarVolumen(self.volumenRemoto + Double(nuevo - viejo))
            }
        }
    }

    func subirVolumenDurante(_ segundos: Int) {
        subidaVolumen?.cancel()
        jugador.volume = 0
        subidaVolumen = Task {
            let inicio = Date()
            while !Task.isCancelled {
                let fraccion = min(1, Date().timeIntervalSince(inicio) / Double(max(1, segundos)))
                jugador.volume = locutorActivo ? 0 : Float(volumen * fraccion)
                if fraccion >= 1 { return }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    func guardarEstado() {
        guard !restaurando, !cola.isEmpty, remoto == nil, vistaPrevia == nil else { return }
        // Un tiempo inválido (canción de internet todavía cargando) hacía fallar el guardado en silencio y al abrir
        // la app volvía una canción anterior: se guarda siempre un número válido.
        let estado = EstadoGuardado(cola: cola, original: ordenOriginal, indice: indice, tiempo: tiempo.isFinite ? max(0, tiempo) : 0,
                                    contexto: contexto, aleatorio: aleatorio, repetir: repetir.rawValue)
        let codificador = JSONEncoder()
        codificador.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        if let datos = try? codificador.encode(estado) { CopiaLocal.guardar(datos, en: CopiaLocal.archivo("reproductor")) }
        anotarUltima()
    }

    /// La canción que suena, aparte y al instante (pequeño): al abrir la app manda sobre el estado guardado si este
    /// quedó atrás (pasaba con la música de internet al cerrar la app por completo).
    private func anotarUltima() {
        guard let c = actual, let datos = try? JSONEncoder().encode(c) else { return }
        UserDefaults.standard.set(datos, forKey: "reproductor.ultima")
        UserDefaults.standard.set(tiempo.isFinite ? max(0, tiempo) : 0, forKey: "reproductor.ultimaTiempo")
    }

    func restaurar() {
        guard cola.isEmpty else { return }
        let decodificador = JSONDecoder()
        decodificador.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        var estado: EstadoGuardado?
        if let url = CopiaLocal.archivo("reproductor"), let datos = try? Data(contentsOf: url),
           let e = try? decodificador.decode(EstadoGuardado.self, from: datos), e.cola.indices.contains(e.indice) { estado = e }
        let ultima = (UserDefaults.standard.data(forKey: "reproductor.ultima")).flatMap { try? JSONDecoder().decode(Cancion.self, from: $0) }
        let tiempoUltima = UserDefaults.standard.double(forKey: "reproductor.ultimaTiempo")
        var nuevaCola = estado?.cola ?? []
        var nuevoIndice = estado?.indice ?? 0
        var segundo = estado.map { $0.tiempo.isFinite ? $0.tiempo : 0 } ?? 0
        // La última que sonó manda: si el estado quedó en otra, se va a ella (o se agrega si no estaba en la cola)
        if let u = ultima, nuevaCola.indices.contains(nuevoIndice) ? nuevaCola[nuevoIndice].id != u.id : true {
            if let pos = nuevaCola.firstIndex(where: { $0.id == u.id }) { nuevoIndice = pos }
            else { nuevaCola.insert(u, at: min(nuevoIndice + 1, nuevaCola.count)); nuevoIndice = min(nuevoIndice + 1, nuevaCola.count - 1) }
            segundo = tiempoUltima.isFinite ? tiempoUltima : 0
        }
        guard nuevaCola.indices.contains(nuevoIndice) else { return }
        restaurando = true
        cola = nuevaCola; ordenOriginal = estado?.original ?? nuevaCola; indice = nuevoIndice
        if let estado {
            contexto = estado.contexto; aleatorio = estado.aleatorio
            repetir = ModoRepetir(rawValue: estado.repetir) ?? .no
        }
        cargarActual(reproducir: false)
        buscar(segundo)
        restaurando = false
    }

    // MARK: - Reproducir

    /// Empieza una lista desde una canción. `contexto` se registra en el servidor (album, playlist, buscar…).
    func reproducir(_ canciones: [Cancion], desde i: Int = 0, contexto: String = "otro", mezclar: Bool = false) {
        guard !canciones.isEmpty else { return }
        olvidarPrevia()
        if contexto != "juntos-oyente", externo(.poner(canciones: canciones, desde: i, contexto: contexto)) { return }
        marcarInicio()
        registrarEscucha()
        self.contexto = contexto
        playlistMezcla = contexto == "playlist" ? ultimaPlaylistVista : nil
        versionCola = UUID()
        let vigentes = canciones.map { CancionesEditadas.compartidas.actual($0) }
        ordenOriginal = vigentes
        var lista = vigentes
        var inicio = min(max(i, 0), canciones.count - 1)
        if mezclar || aleatorio {
            aleatorio = true
            let primera = mezclar && i == 0 ? lista.randomElement()! : lista[inicio]
            lista.removeAll { $0.id == primera.id }
            lista.shuffle()
            lista.insert(primera, at: 0)
            inicio = 0
        }
        cola = lista
        indice = inicio
        cargarActual(reproducir: true)
    }

    /// Una canción suelta: suena y después sigue la radio con canciones parecidas.
    func reproducirSuelta(_ c: Cancion, contexto: String = "otro") {
        reproducir([c], desde: 0, contexto: contexto)
        if radioAutomatica || contexto == "radio" { Task { await pedirRadio(cantidad: 30) } }
    }

    func alternar() {
        guard actual != nil else { return }
        if externo(.alternar) { return }
        if jugador.timeControlStatus != .paused { pausar() } else { continuar() }
    }

    /// Refleja las ediciones en la cola y en la pantalla bloqueada.
    func actualizar(_ cancion: Cancion) {
        CancionesEditadas.compartidas.guardar(cancion)
        for i in cola.indices where cola[i].id == cancion.id { cola[i] = cancion }
        for i in ordenOriginal.indices where ordenOriginal[i].id == cancion.id { ordenOriginal[i] = cancion }
        NotificationCenter.default.post(name: .cancionActualizada, object: cancion)
        if actual?.id == cancion.id {
            actualizarNowPlaying()
            cargarPortadaNowPlaying(cancion)
        }
    }

    func pausar() {
        RadioIA.compartida.cancelarPreparacionDJ()
        if externo(.pausar) { return }
        subidaVolumen?.cancel()
        intencionSonar = false
        jugador.pause()
        guardarEstado()
        avisarActividad()
    }

    func continuar() {
        if externo(.continuar) { return }
        pausaLocal = false
        marcarInicio()
        intencionSonar = true
        let terminada = duracion > 0 && tiempo >= duracion - 0.1
        if (jugador.currentItem == nil || jugador.currentItem?.status == .failed || error != nil || terminada), actual != nil {
            let posicion = terminada ? 0 : tiempo
            cargarActual(reproducir: true)
            if posicion > 0 { jugador.seek(to: CMTime(seconds: posicion, preferredTimescale: 600)) }
            return
        }
        try? AVAudioSession.sharedInstance().setActive(true)
        jugador.playImmediately(atRate: 1)
        avisarActividad()
    }

    func siguiente() {
        guard actual != nil else { return }
        if externo(.siguiente) { return }
        marcarInicio()
        if itemSiguiente != nil, repetir != .una, jugador.items().count > 1 {
            jugador.advanceToNextItem()
        } else if let j = calcularSiguiente(manual: true) {
            registrarEscucha()
            indice = j
            cargarActual(reproducir: true)
        } else if radioAutomatica {
            let version = versionCola
            let posicion = indice
            Task {
                await pedirRadio(cantidad: 20)
                guard version == versionCola, posicion == indice else { return }
                if indice + 1 < cola.count {
                    registrarEscucha()
                    indice += 1
                    cargarActual(reproducir: true)
                }
            }
        }
    }

    func anterior() {
        guard actual != nil else { return }
        if externo(.anterior) { return }
        marcarInicio()
        if tiempo > 3 || indice == 0 {
            buscar(0)
            return
        }
        registrarEscucha()
        indice -= 1
        cargarActual(reproducir: true)
    }

    var listaParaBuscar: Bool { jugador.currentItem?.status == .readyToPlay }

    func buscar(_ segundos: Double) {
        guard segundos.isFinite else { return }
        if externo(.buscar(segundos)) { return }
        let destino = max(0, duracion > 0 ? min(segundos, duracion) : segundos)
        let t = CMTime(seconds: destino, preferredTimescale: 600)
        jugador.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
        tiempo = destino
        ultimoTick = destino
        actualizarNowPlaying()
    }

    func saltarA(_ i: Int) {
        guard cola.indices.contains(i) else { return }
        if remoto != nil { _ = ordenRemota(.poner(canciones: cola, desde: i, contexto: contexto)); return }
        registrarEscucha()
        indice = i
        cargarActual(reproducir: true)
    }

    func detener() {
        intencionSonar = false
        registrarEscucha()
        programarSueno(minutos: nil)
        if let url = CopiaLocal.archivo("reproductor") { try? FileManager.default.removeItem(at: url) }
        jugador.pause()
        jugador.removeAllItems()
        itemActual = nil
        itemSiguiente = nil
        versionCola = UUID()
        cola = []
        indice = 0
        sonando = false
        tiempo = 0
        duracion = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Cola

    func agregarSiguiente(_ c: Cancion) {
        if cola.isEmpty { reproducir([c]); return }
        cola.removeAll { $0.id == c.id && $0.id != actual?.id }
        if let pos = cola.firstIndex(where: { $0.id == actual?.id }) { indice = pos }
        cola.insert(c, at: min(indice + 1, cola.count))
        prepararSiguiente()
    }

    /// Toda la lista justo después de la canción actual, en su orden.
    func agregarSiguiente(_ canciones: [Cancion]) {
        if cola.isEmpty { reproducir(canciones); return }
        var vistos = Set<Int>()
        let nuevas = canciones.filter { $0.id != actual?.id && vistos.insert($0.id).inserted }
        cola.removeAll { vistos.contains($0.id) }
        if let pos = cola.firstIndex(where: { $0.id == actual?.id }) { indice = pos }
        cola.insert(contentsOf: nuevas, at: min(indice + 1, cola.count))
        prepararSiguiente()
    }

    func agregarAlFinal(_ canciones: [Cancion]) {
        if cola.isEmpty { reproducir(canciones); return }
        let ids = Set(cola.map(\.id))
        cola.append(contentsOf: canciones.filter { !ids.contains($0.id) })
        prepararSiguiente()
    }

    /// Quita una canción de "A continuación" (posición relativa a la cola completa).
    func quitar(en i: Int) {
        guard cola.indices.contains(i), i != indice else { return }
        cola.remove(at: i)
        if i < indice { indice -= 1 }
        prepararSiguiente()
    }

    func moverSiguientes(desde origen: IndexSet, hacia destino: Int) {
        var resto = siguientes
        resto.move(fromOffsets: origen, toOffset: destino)
        cola = Array(cola[...indice]) + resto
        prepararSiguiente()
    }

    func limpiarSiguientes() {
        guard actual != nil else { return }
        cola = Array(cola[...indice])
        prepararSiguiente()
    }

    func cambiarAleatorio() {
        // Controlando otro dispositivo: el cambio se hace allá (como Spotify Connect)
        if let d = remoto {
            aleatorio.toggle()
            optimistaHasta = Date().addingTimeInterval(2)
            let activo = aleatorio
            Task { @MainActor in
                do { try await ControlRemoto.compartido.ordenar(d.id, "aleatorio", ["activo": activo]) }
                catch { self.optimistaHasta = .distantPast; Avisos.compartido.error(error); ControlRemoto.compartido.reflejar() }
            }
            return
        }
        aleatorio.toggle()
        guard let a = actual else { return }
        if aleatorio {
            var resto = cola
            resto.remove(at: indice)
            resto.shuffle()
            cola = [a] + resto
            indice = 0
        } else if !ordenOriginal.isEmpty {
            let extra = cola.filter { c in !ordenOriginal.contains(where: { $0.id == c.id }) }
            cola = ordenOriginal + extra
            indice = cola.firstIndex(where: { $0.id == a.id }) ?? 0
        }
        prepararSiguiente()
    }

    func cambiarRepetir() {
        let todos = ModoRepetir.allCases
        repetir = todos[(repetir.rawValue + 1) % todos.count]
        if let d = remoto {
            optimistaHasta = Date().addingTimeInterval(2)
            let modo = repetir.clave
            Task { @MainActor in
                do { try await ControlRemoto.compartido.ordenar(d.id, "repetir", ["modo": modo]) }
                catch { self.optimistaHasta = .distantPast; Avisos.compartido.error(error); ControlRemoto.compartido.reflejar() }
            }
            return
        }
        prepararSiguiente()
    }

    /// Orden de otro dispositivo o música que llega pasada desde otro: toma su aleatorio y repetir
    /// (la lista ya viene en el orden en que sonaba allá, por eso no se vuelve a mezclar).
    func fijarModos(aleatorio a: Bool?, repetir r: String?) {
        if let a, a != aleatorio {
            if actual != nil, remoto == nil, cola.count > 1 { cambiarAleatorio() } else { aleatorio = a }
        }
        if let r { repetir = ModoRepetir(clave: r); prepararSiguiente() }
    }

    /// Música recibida de otro dispositivo: sus modos, sin volver a mezclar la lista.
    func tomarModosRecibidos(aleatorio a: Bool?, repetir r: String?) {
        if let a { aleatorio = a; if a { ordenOriginal = [] } }
        if let r { repetir = ModoRepetir(clave: r) }
        prepararSiguiente()
    }

    // MARK: - Carga de canciones

    private func elemento(para c: Cancion) -> AVPlayerItem? {
        let url: URL
        if let local = Descargas.compartido.archivo(de: c.id) {
            url = local
        } else if let v = directo(c) {
            // Internet (o servidor caído): el audio sale directo de YouTube (ya resuelto en cargarActual)
            guard let d = DirectoYT.lista(v) else { return nil }
            let asset = AVURLAsset(url: d.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false,
                                                          "AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": d.agente]])
            let item = AVPlayerItem(asset: asset)
            item.preferredForwardBufferDuration = bufferAmplio ? 30 : 1
            item.audioTimePitchAlgorithm = .spectral
            return item
        } else if let remota = API.audioURL(c.id) {
            url = remota
        } else {
            return nil
        }
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false]))
        item.preferredForwardBufferDuration = bufferAmplio ? 30 : 1
        item.audioTimePitchAlgorithm = .spectral   // el Automix cambia el tempo sin cambiar el tono
        return item
    }

    private var inicioMedido: Double?
    @ObservationIgnored private var turnoCarga = UUID()
    private func cargarActual(reproducir: Bool, resolviendo: Bool = false) {
        let turno = UUID()
        turnoCarga = turno
        inicioMedido = reproducir ? ProcessInfo.processInfo.systemUptime : nil
        esperandoRadioAlFinal = false
        if !resolviendo { intencionSonar = reproducir }
        if let c = actual, SinServidor.compartido.activo, SinServidor.compartido.idYouTube(c) == nil,
           Descargas.compartido.archivo(de: c.id) == nil {
            // Sin servidor y de la biblioteca (no descargada): se busca en YouTube por nombre y artista y suena de ahí
            cortarMezcla()
            jugador.removeAllItems()
            itemActual = nil
            cargando = true
            Task { @MainActor [weak self] in
                let v = await SinServidor.compartido.buscarEnYouTube(c)
                guard let self, self.turnoCarga == turno, self.actual?.id == c.id else { return }
                if v == nil { self.cargando = false; self.avisarNoSuena(c); return }
                self.cargarActual(reproducir: reproducir && self.intencionSonar, resolviendo: true)
            }
            return
        }
        if let c = actual, let v = directo(c), DirectoYT.lista(v) == nil {
            // Directo: primero se pide a YouTube la dirección del audio (~1 s) y luego se arma la canción
            error = nil
            cortarMezcla()
            jugador.removeAllItems()
            itemActual = nil
            cargando = true
            Task { @MainActor [weak self] in
                do { _ = try await DirectoYT.audio(v) } catch {
                    guard let self, self.turnoCarga == turno, self.actual?.id == c.id else { return }
                    // Con servidor: se toca la del servidor; sin él, un aviso sencillo
                    if !SinServidor.compartido.activo, !self.forzarDirecto.contains(c.id) {
                        self.directoFallido.insert(c.id)
                        self.cargarActual(reproducir: reproducir && self.intencionSonar, resolviendo: true)
                        return
                    }
                    self.cargando = false
                    self.avisarNoSuena(c)
                    return
                }
                guard let self, self.turnoCarga == turno, self.actual?.id == c.id else { return }
                self.cargarActual(reproducir: reproducir && self.intencionSonar, resolviendo: true)
            }
            return
        }
        guard let c = actual, let item = elemento(para: c) else { return }
        error = nil
        cortarMezcla()
        jugador.removeAllItems()
        itemSiguiente = nil
        indiceSiguiente = nil
        itemActual = item
        jugador.insert(item, after: nil)
        observarEstado(de: item)
        reiniciarConteo()
        tiempo = 0
        duracion = Double(c.duracionSegundos)
        cargando = true
        if reproducir {
            try? AVAudioSession.sharedInstance().setActive(true)
            if !conLocutor(c, { [weak self] in self?.jugador.playImmediately(atRate: 1) }) {
                jugador.playImmediately(atRate: 1)
            }
        }
        vigilar(item, cancion: c)
        // Antes se precargaba la siguiente aquí mismo y su descarga competía con la canción que se pedía.
        siguientePendiente = true
        cambioDeCancion()
    }

    /// Si la canción no avanza, reintenta una vez (renovando la sesión por si el permiso del audio venció) y,
    /// si vuelve a fallar, conserva la canción y muestra el motivo. Mientras sigan llegando datos se espera:
    /// una conexión lenta no es un fallo (antes se saltaban canciones que solo tardaban en cargar).
    private func vigilar(_ item: AVPlayerItem, cancion c: Cancion) {
        vigilante?.cancel()
        vigilante = Task { @MainActor [weak self] in
            var vigilancia = VigilanciaCargaAudio()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard let self, !Task.isCancelled, item === self.itemActual, item.status != .readyToPlay, self.intencionSonar else { return }
                let ahora = item.loadedTimeRanges.map { $0.timeRangeValue.end.seconds }.max() ?? 0
                if vigilancia.debeReintentar(hasta: ahora) { break }   // 20 s sin recibir nada
            }
            guard let self, !Task.isCancelled, item === self.itemActual, item.status != .readyToPlay, self.intencionSonar else { return }
            if self.reintentada != c.id {
                self.reintentada = c.id
                // Canción de internet que no llega: si el servidor está caído, se saca directo de YouTube
                if c.ytId != nil, !SinServidor.compartido.activo { await SinServidor.compartido.comprobar() }
                await Biblioteca.compartida.renovarSesionSiHaceFalta()
                guard item === self.itemActual, self.intencionSonar else { return }
                self.cargarActual(reproducir: true)
            } else {
                self.falloItem(item, motivo: "el servidor no respondió a tiempo")
            }
        }
    }

    /// Explicación legible del error de AVFoundation (permiso, archivo no encontrado, formato…).
    private func motivo(_ item: AVPlayerItem) -> String? {
        let ns = (item.error as NSError?)
        let evento = item.errorLog()?.events.last
        if let codigo = evento?.errorStatusCode, codigo != 0 {
            switch codigo {
            case 401, 403: return "el servidor rechazó el permiso (\(codigo)); vuelve a iniciar sesión"
            case 404: return "el archivo ya no está en el servidor (404)"
            case 500...599: return "error del servidor (\(codigo))"
            default: return "respuesta \(codigo) del servidor"
            }
        }
        if let ns, ns.domain == NSURLErrorDomain { return "sin conexión con el servidor" }
        if let ns, ns.code == -11828 || ns.code == -11829 { return "este formato no se puede reproducir en iPhone" }
        return ns?.localizedFailureReason ?? ns?.localizedDescription
    }

    /// Ecualizador o visualizador encendidos/apagados: se conecta (o quita) el procesador en las canciones cargadas.
    func reconectarProcesador() {
        for item in jugador.items() { ProcesadorAudio.compartido.conectar(item) }
    }

    private func programarEspera() {
        tareaEspera?.cancel()
        guard cargando else { esperaVisible = false; return }
        tareaEspera = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, !Task.isCancelled, self.cargando else { return }
            self.esperaVisible = true
        }
    }

    /// La canción actual ya está completa en memoria (no compite con la siguiente por la conexión).
    private var actualCompleta: Bool {
        guard let item = jugador.currentItem else { return false }
        let total = item.duration.seconds.isFinite ? item.duration.seconds : duracion
        let fin = item.loadedTimeRanges.map { $0.timeRangeValue.end.seconds }.max() ?? 0
        return total > 0 && fin >= total - 1
    }

    /// Las transiciones largas pueden comenzar mucho antes de los últimos 40 segundos.
    private var prepararPorMezcla: Bool {
        guard mezclaActiva, vistaPrevia == nil, repetir != .una, !dormirAlTerminar,
              duracion >= 40, contexto != "radio-ia", contexto != "dj", contexto != "juntos-oyente",
              let a = actual, let j = calcularSiguiente(manual: false), cola.indices.contains(j),
              let A = analisisMezcla[a.id], let B = analisisMezcla[cola[j].id], A.esValido, B.esValido else { return false }
        let t = playlistMezcla.flatMap { transiciones[$0]?["\(a.id)-\(cola[j].id)"] } ?? TransicionMezcla()
        let p = AutomixPlan.planear(A, B, t, duracionA: duracion)
        return tiempo >= p.precarga
    }

    private func quizaPrecargar() {
        guard siguientePendiente, jugador.currentItem != nil else { return }
        let restante = duracion > 0 ? duracion - tiempo : .infinity
        if restante < 40 || prepararPorMezcla || (actualCompleta && !Descargas.compartido.guardandoAlEscuchar) { prepararSiguiente() }
    }

    /// Deja lista la siguiente canción dentro del reproductor.
    private func prepararSiguiente() {
        if remoto != nil { enviarColaRemota(); return }
        guard contexto != "juntos-oyente" else { return }
        let restante = duracion > 0 ? duracion - tiempo : .infinity
        if jugador.currentItem != nil, itemActual != nil, !actualCompleta, restante >= 40, cola.count - indice > 1, vistaPrevia == nil, !prepararPorMezcla {
            // Aún se está bajando la actual: se deja pendiente para no repartir la conexión entre dos canciones.
            for it in jugador.items() where it !== jugador.currentItem { jugador.remove(it) }
            itemSiguiente = nil
            indiceSiguiente = nil
            siguientePendiente = true
            if radioAutomatica, repetir == .no, cola.count - indice <= 3, actual != nil {
                Task { await pedirRadio(cantidad: 20) }
            }
            return
        }
        siguientePendiente = false
        for it in jugador.items() where it !== jugador.currentItem { jugador.remove(it) }
        itemSiguiente = nil
        indiceSiguiente = nil
        if let pos = cola.firstIndex(where: { $0.id == actual?.id }), pos != indice { indice = pos }
        if radioAutomatica, repetir == .no, cola.count - indice <= 3, actual != nil {
            Task { await pedirRadio(cantidad: 20) }
        }
        if jugador.currentItem != nil, let j = calcularSiguiente(manual: false),
           let v = directo(cola[j]), DirectoYT.lista(v) == nil {
            let turno = turnoCarga
            let origen = jugador.currentItem
            // La siguiente de internet: se resuelve su audio y se vuelve a preparar
            Task { @MainActor [weak self] in
                guard (try? await DirectoYT.audio(v)) != nil, self?.turnoCarga == turno, self?.jugador.currentItem === origen else { return }
                self?.prepararSiguiente()
            }
            return
        }
        guard jugador.currentItem != nil, let j = calcularSiguiente(manual: false),
              let item = elemento(para: cola[j]) else { return }
        jugador.insert(item, after: jugador.currentItem)
        item.preferredForwardBufferDuration = mezclaActiva ? 30 : (bufferAmplio ? 30 : 5)
        itemSiguiente = item
        indiceSiguiente = j
    }

    private func calcularSiguiente(manual: Bool) -> Int? {
        if vistaPrevia != nil { return indice + 1 < cola.count ? indice + 1 : nil }
        if repetir == .una && !manual { return indice }
        if indice + 1 < cola.count { return indice + 1 }
        if repetir != .no && !cola.isEmpty { return 0 }
        return nil
    }

    /// El reproductor pasó solo a otra canción (o se terminó la cola).
    private func elementoCambio(_ nuevo: AVPlayerItem?) {
        // El aviso llega con un poco de retraso: si el reproductor ya cambió otra vez
        // (por ejemplo al elegir otra canción), se ignora.
        guard nuevo === jugador.currentItem else { return }
        guard let nuevo else {
            if itemActual != nil {
                // Se terminó todo
                registrarEscucha()
                sonando = false
                itemActual = nil
                actualizarNowPlaying()
            }
            return
        }
        guard nuevo === itemSiguiente, let j = indiceSiguiente else { return }
        let dormir = dormirAlTerminar && vistaPrevia == nil
        if dormir { jugador.pause(); intencionSonar = false; dormirAlTerminar = false }
        registrarEscucha()
        indice = j
        itemActual = nuevo
        itemSiguiente = nil
        indiceSiguiente = nil
        observarEstado(de: nuevo)
        reiniciarConteo()
        tiempo = 0
        duracion = Double(actual?.duracionSegundos ?? 0)
        // Radio con IA: la siguiente espera a que el locutor la presente
        if !dormir, let c = actual, contexto == "radio-ia" || contexto == "dj", antesDeSonar != nil {
            jugador.pause()
            nuevo.seek(to: .zero, completionHandler: nil)
            _ = conLocutor(c) { [weak self] in self?.jugador.play() }
        }
        prepararSiguiente()
        cambioDeCancion()
    }

    private func cambioDeCancion() {
        guard let c = actual else { return }
        anteriores.removeAll { $0 == c.id }
        anteriores.insert(c.id, at: 0)
        if anteriores.count > 4 { anteriores.removeLast() }
        actualizarNowPlaying()
        cargarPortadaNowPlaying(c)
        avisarActividad()
        Letras.compartido.cargar(c)
        guardarEstado()
        prepararAutomix()
        precargarSiguienteExterna()
        precargarPortadas()
    }

    /// Portadas de las 3 siguientes de la cola ya en memoria: al pasar de canción la portada aparece al instante.
    private func precargarPortadas() {
        let rutas = cola.dropFirst(indice + 1).prefix(3).compactMap(\.portadaUrl)
        guard !rutas.isEmpty else { return }
        Task.detached(priority: .utility) {
            for r in rutas { _ = await CacheImagenes.compartida.imagen(CacheImagenes.rutaReducida(r, pixeles: 640)) }
        }
    }

    // MARK: - Fin real de canciones de internet
    // Algunas canciones de YouTube traen minutos de silencio después de terminar. El servidor las guarda en su
    // caché recortadas y corrige la duración; aquí se le pregunta unas veces mientras suena y, si el audio que
    // llegó dura más que el sonido real, la barra muestra la duración real y se pasa a la siguiente al llegar ahí.
    @ObservationIgnored private var finReal: (item: AVPlayerItem, fin: Double)?
    @ObservationIgnored private var preguntasFin: (item: AVPlayerItem, n: Int, enCurso: Bool)?
    private static let momentosPreguntaFin: [Double] = [12, 30, 60, 100]
    private struct DuracionReal: Decodable { let listo: Bool; let duracion: Int? }

    private func revisarFinReal(_ t: Double) {
        guard remoto == nil, let item = jugador.currentItem, item === itemActual, let c = actual, c.id < 0 else { return }
        if let f = finReal, f.item === item {
            if t >= f.fin, sonando, mezclando == nil {
                finReal = nil
                terminoNormalmente(item)
            }
            return
        }
        if preguntasFin?.item !== item { preguntasFin = (item, 0, false) }
        guard var p = preguntasFin, !p.enCurso, p.n < Self.momentosPreguntaFin.count, t >= Self.momentosPreguntaFin[p.n] else { return }
        p.n += 1
        p.enCurso = true
        preguntasFin = p
        let id = c.id
        Task { @MainActor [weak self] in
            let r: DuracionReal? = try? await API.get("/api/externo/\(id)/duracion", tiempo: 10)
            guard let self, self.preguntasFin?.item === item else { return }
            self.preguntasFin?.enCurso = false
            guard let r, r.listo, let d = r.duracion, d > 0 else { return }
            self.preguntasFin?.n = Self.momentosPreguntaFin.count
            let total = item.duration.seconds
            if total.isFinite, total - Double(d) > 3, self.jugador.currentItem === item {
                self.finReal = (item, Double(d) + 0.5)
                self.duracion = Double(d) + 0.5
                self.actualizarNowPlaying()
            }
        }
    }

    /// Siguiente canción de internet (id negativo): el servidor saca ya su audio y empieza a guardarla en su caché,
    /// así el cambio y la mezcla del Automix no esperan a YouTube (idea tomada de Harmoni: resolver antes de sonar).
    @ObservationIgnored private var precargadaExterna: Int?
    private func precargarSiguienteExterna() {
        let j = indiceSiguiente ?? (indice + 1)
        guard cola.indices.contains(j) else { return }
        let id = cola[j].id
        // Si ya está descargada en el iPhone suena desde aquí: no hace falta pedirle nada al servidor
        guard id < 0, precargadaExterna != id, !Descargas.compartido.disponibleSinConexion(id) else { return }
        precargadaExterna = id
        Task.detached(priority: .utility) { try? await API.hacer("POST", "/api/externo/\(id)/precargar") }
    }

    // MARK: - Automix
    // Como el AutoMix de Apple Music y las transiciones de Spotify (igual que la web, player.js): el servidor analiza
    // cada canción (BPM, compases, graves por compás, tonalidad, frases) y AutomixPlan elige el estilo. Aquí:
    //  1. Ocho compases antes, la que suena lleva su tempo al de la siguiente (sin cambiar el tono).
    //  2. Un poco antes de la salida, la que suena pasa al segundo reproductor (`mezclador`) sincronizado por el reloj
    //     del sistema, y la siguiente se prepara en su compás de entrada.
    //  3. La nueva arranca en el tiempo fuerte exacto (`setRate(_:time:atHostTime:)`) y cada canción tiene su «plato»
    //     (PlatoDJ en el procesador de audio): cambio de graves, filtros, eco y volumen con las curvas del estilo.

    struct MezclaEnCurso { let estilo: String; let cancion: Cancion }
    /// Mientras mezcla (para la interfaz).
    private(set) var progresoMezcla: Double = 0
    @ObservationIgnored private weak var ultimoIntentoMezcla: AVPlayerItem?
    @ObservationIgnored private var intentosMezcla = 0
    private(set) var mezclando: MezclaEnCurso?
    /// El cambio de canción de ahora mismo viene de una mezcla (para que la portada también cambie despacio).
    var cambioMezclado: Bool { mezclando != nil || tareaMezcla != nil }
    @ObservationIgnored private var analisisMezcla: [Int: AnalisisMezcla] = [:]
    @ObservationIgnored private var pidiendoMezcla: Set<Int> = []
    @ObservationIgnored private let mezclador = AVPlayer()
    @ObservationIgnored private var tareaMezcla: Task<Void, Never>?
    @ObservationIgnored private var tareaTempo: Task<Void, Never>?
    @ObservationIgnored private weak var mezclaPara: AVPlayerItem?
    /// La última playlist abierta: al reproducirla se usan las transiciones de su mezclador.
    @ObservationIgnored var ultimaPlaylistVista: Int?
    @ObservationIgnored private(set) var playlistMezcla: Int?
    @ObservationIgnored private var transiciones: [Int: [String: TransicionMezcla]] = [:]
    /// Playlists con el Mix activado (como Spotify: esa playlist siempre suena mezclada).
    private(set) var mixActivo: [Int: Bool] = [:]
    /// ¿Mezclar ahora? Con el Automix encendido o si la playlist que suena tiene el Mix activado.
    var mezclaActiva: Bool { vistaPrevia != nil || automix || (playlistMezcla.map { mixActivo[$0] == true } ?? false) }

    func analisis(_ id: Int) -> AnalisisMezcla? { analisisMezcla[id] }
    func guardarAnalisis(_ id: Int, _ a: AnalisisMezcla) { analisisMezcla[id] = a }
    /// El mezclador guardó cambios: se usan de inmediato.
    func fijarTransiciones(_ playlist: Int, _ t: [String: TransicionMezcla], activo: Bool? = nil) {
        transiciones[playlist] = t
        if let activo, mixActivo[playlist] != activo {
            mixActivo[playlist] = activo
            if playlist == playlistMezcla { if mezclaActiva { prepararAutomix() } else { cortarMezcla() }; reconectarProcesador() }
        }
    }

    private struct RespuestaTransiciones: Decodable { let transiciones: [String: TransicionMezcla]?; let activo: Bool? }

    /// Transiciones y estado del Mix de la playlist que empieza a sonar (aunque el Automix esté apagado).
    private func cargarTransiciones(_ pid: Int) {
        guard transiciones[pid] == nil else { return }
        transiciones[pid] = [:]
        Task { @MainActor [weak self] in
            guard let r: RespuestaTransiciones = try? await API.get("/api/playlists/\(pid)/mezcla") else { self?.transiciones[pid] = nil; return }
            self?.fijarTransiciones(pid, AjustesMixLocal.aplicar(pid, r.transiciones ?? [:]), activo: r.activo ?? false)
        }
    }

    private func prepararAutomix() {
        if let pid = playlistMezcla { cargarTransiciones(pid) }
        guard mezclaActiva, remoto == nil, let c = actual else { return }
        cargarMezcla(c.id)
        if let j = indiceSiguiente ?? calcularSiguiente(manual: false), j < cola.count { cargarMezcla(cola[j].id) }
    }

    private func cargarMezcla(_ id: Int) {
        guard id > 0, analisisMezcla[id] == nil, !pidiendoMezcla.contains(id) else { return }
        pidiendoMezcla.insert(id)
        Task { @MainActor [weak self] in
            for _ in 0..<30 {
                guard let self, self.mezclaActiva else { break }
                guard let a: AnalisisMezcla = try? await API.get("/api/canciones/\(id)/mezcla") else { break }
                if a.preparando != true { self.analisisMezcla[id] = a; break }
                if a.disponible == false { break }
                try? await Task.sleep(for: .seconds(6))
            }
            self?.pidiendoMezcla.remove(id)
        }
    }

    private func revisarAutomix(_ t: Double) {
        guard mezclaActiva, remoto == nil, tareaMezcla == nil, sonando, intencionSonar, !locutorActivo,
              vistaPrevia != nil || (repetir != .una && !dormirAlTerminar),
              contexto != "juntos-oyente", contexto != "radio-ia", contexto != "dj",
              let item = itemActual, item === jugador.currentItem, mezclaPara !== item,
              let sig = itemSiguiente, let j = indiceSiguiente, j < cola.count, let c = actual, duracion >= 40 else { return }
        let siguienteC = cola[j]
        var plan: AutomixPlan.Plan
        var previo = 0.0
        if let v = vistaPrevia {
            // Editor de transiciones: justo el plan que se ve en pantalla, con menos preparación para no hacer esperar
            guard v.a.id == c.id, v.b.id == siguienteC.id else { return }
            plan = v.plan
            previo = v.previo
        } else if let A = analisisMezcla[c.id], let B = analisisMezcla[siguienteC.id], A.esValido, B.esValido {
            let o = playlistMezcla.flatMap { transiciones[$0]?["\(c.id)-\(siguienteC.id)"] } ?? TransicionMezcla()
            plan = AutomixPlan.planear(A, B, o, duracionA: duracion)
            previo = plan.anticipacion
        } else {
            if analisisMezcla[c.id] == nil || analisisMezcla[siguienteC.id] == nil { prepararAutomix() }
            // Sin análisis: fundido de 8 s al final (como respaldo)
            plan = AutomixPlan.Plan(estilo: "fundido", compases: 4, salida: duracion - 9, entrada: 0, ritmo: 1, barra: 2,
                                    tempoOk: false, tono: 0.5, auto: true)
        }
        let r = Double(max(0.5, jugador.rate))
        // Los samples se preparan con tiempo: hay que traer cada canción y cortarla
        if !plan.samples.isEmpty, (plan.salida - t) / r < 100, EstudioSamples.compartido.lista(plan) == nil {
            let p = plan
            Task { await EstudioSamples.compartido.capa(p) }
        }
        guard (plan.salida - previo - t) / r < 22, (plan.salida - t) / r > 2.2 else { return }
        mezclaPara = item
        let p = plan, pr = previo
        if ultimoIntentoMezcla !== item { ultimoIntentoMezcla = item; intentosMezcla = 0 }
        tareaMezcla = Task { @MainActor [weak self] in
            let hecho = await self?.mezclar(saliente: c, entra: siguienteC, item: item, siguiente: sig, plan: p, previo: pr) ?? true
            // Cancelada: quien la cortó ya limpió, y puede haber otra mezcla preparándose
            guard let self, !Task.isCancelled else { return }
            if !hecho {
                // No se pudo preparar: la canción sigue normal (tempo de vuelta a 1) y se reintenta si aún hay tiempo
                self.tareaTempo?.cancel(); self.tareaTempo = nil
                if self.jugador.rate > 0, self.jugador.rate != 1, self.jugador.currentItem === item { self.jugador.rate = 1 }
            }
            self.terminarMezcla()
            if !hecho, self.itemActual === item, self.intentosMezcla < 2 { self.intentosMezcla += 1; self.mezclaPara = nil }
        }
    }

    private func esperarListo(_ item: AVPlayerItem, segundos: Double) async -> Bool {
        let fin = Date().addingTimeInterval(segundos)
        while item.status != .readyToPlay {
            if item.status == .failed || Date() > fin || Task.isCancelled { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }

    private func buscarExacto(_ item: AVPlayerItem, _ segundos: Double) async -> Bool {
        guard item.status == .readyToPlay else { return false }
        let t = CMTime(seconds: segundos, preferredTimescale: 44_100)
        return await withCheckedContinuation { (k: CheckedContinuation<Bool, Never>) in
            item.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero) { ok in k.resume(returning: ok) }
        }
    }

    private func conPlato(_ item: AVPlayerItem) async -> PlatoDJ {
        let plato = PlatoDJ.de(item)
        if !plato.enUso, let pista = try? await item.asset.loadTracks(withMediaType: .audio).first,
           let mezcla = ParametrosTap.crearMezcla(pista, plato: plato) {
            item.audioMix = mezcla
        }
        return plato
    }

    private func ahoraHost() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    /// Espera hasta que la canción del reproductor principal llegue al segundo `x` (false si algo cambió).
    private func esperarPosicion(_ x: Double, _ sigue: () -> Bool) async -> Bool {
        while sigue() {
            let t = jugador.currentTime().seconds
            let r = Double(max(0.25, jugador.rate))
            let falta = (x - t) / r
            if falta <= 0.01 { return true }
            try? await Task.sleep(for: .milliseconds(Int(min(150, max(5, falta * 1000 - 5)))))
        }
        return false
    }

    private func mezclar(saliente c: Cancion, entra cB: Cancion, item: AVPlayerItem, siguiente sig: AVPlayerItem,
                         plan p: AutomixPlan.Plan, previo: Double) async -> Bool {
        let antes: () -> Bool = { [unowned self] in
            !Task.isCancelled && self.mezclaActiva && self.intencionSonar && self.itemActual === item && self.jugador.currentItem === item && self.itemSiguiente === sig
        }
        // Platos de las tres: la actual (para la «subida»), su copia en el mezclador y la siguiente
        let platoA = PlatoDJ.de(item)
        // La portada de la que entra, ya en memoria: el fundido no espera a la red
        if let ruta = cB.portadaUrl, !ruta.isEmpty {
            Task { for px in [160, 640, 900] { _ = await CacheImagenes.compartida.imagen(CacheImagenes.rutaReducida(ruta, pixeles: px)) } }
        }
        guard let copia = elemento(para: c) else { return false }
        copia.preferredForwardBufferDuration = 20
        let platoCopia = await conPlato(copia)
        guard antes() else { return false }
        let platoB = await conPlato(sig)
        guard antes() else { return false }
        platoB.neutro()
        platoB.capa = nil
        mezclador.automaticallyWaitsToMinimizeStalling = false
        mezclador.volume = 0
        mezclador.replaceCurrentItem(with: copia)
        guard await esperarListo(copia, segundos: 6), antes() else { return false }
        // Relevo un poco antes de la salida (lo justo para preparar la nueva en su compás)
        let barraA = p.barra * p.ritmo
        let desde = max(jugador.currentTime().seconds + 1.0, p.salida - max(1.6, barraA))
        guard desde < p.salida - 0.8, await buscarExacto(copia, desde), antes() else { return false }
        // Decodifica la copia antes del relevo; la canción principal sigue sonando.
        if mezclador.status == .readyToPlay, mezclador.rate == 0 { mezclador.preroll(atRate: max(0.5, jugador.rate)) { _ in } }
        let limiteBuffer = Date().addingTimeInterval(6)
        while !copia.isPlaybackLikelyToKeepUp && Date() < limiteBuffer && antes() {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard antes(), !copia.isPlaybackBufferEmpty else { return false }
        // La siguiente: se le da tiempo a cargar, pero no se exige búfer (la cola de AVQueuePlayer apenas la carga antes de tiempo)
        _ = await esperarListo(sig, segundos: 4)
        guard antes() else { return false }
        // 1. Previo: tempo hacia el de la siguiente y, en «subida», el filtro que sube la tensión
        if previo > 0, await esperarPosicion(p.salida - previo, antes) {
            let r0 = Double(jugador.rate > 0 ? jugador.rate : 1)
            let seg = max(1, (desde - jugador.currentTime().seconds) / r0)
            if p.ritmo != 1 { rampaTempo(desde: r0, hasta: p.ritmo, segundos: seg * 0.9, item: item) }
            if p.estilo == "subida" {
                let t0 = Date()
                tareaTempoSubida(platoA, desde: t0, segundos: (p.salida - jugador.currentTime().seconds) / r0)
            }
        }
        guard antes() else { return false }
        // 2. La que suena sigue en el mezclador, en el mismo punto y al mismo reloj
        let rA = jugador.rate > 0 ? jugador.rate : 1
        let faltaDesde = (desde - jugador.currentTime().seconds) / Double(rA)
        guard faltaDesde > 0.05 else { return false }
        let hDesde = ahoraHost() + faltaDesde
        platoCopia.fijar { $0 = platoA.leer() }
        let personal = p.estilo == TransicionDJ.personalizada
        if personal, p.piezas.bucle > 0 {
            // En segundos de la canción: el compás de A dura barraA (el tempo igualado lo estira por igual)
            platoCopia.bucle = BucleDJ(inicio: p.salida, largo: barraA / 4 * Double(p.piezas.bucle))
        }
        mezclador.setRate(rA, time: CMTime(seconds: desde, preferredTimescale: 44_100),
                          atHostTime: CMTime(seconds: hDesde, preferredTimescale: 1_000_000_000))
        try? await Task.sleep(for: .seconds(max(0, hDesde - ahoraHost())))
        guard antes() else { return false }
        let limiteArranque = Date().addingTimeInterval(0.8)
        while mezclador.timeControlStatus != .playing && Date() < limiteArranque && antes() {
            try? await Task.sleep(for: .milliseconds(10))
        }
        guard antes(), mezclador.timeControlStatus == .playing else { return false }
        mezclador.volume = Float(volumen)
        tareaTempo?.cancel(); tareaTempo = nil
        jugador.volume = 0
        jugador.pause()
        platoA.neutro()
        let hSalida = hDesde + (p.salida - desde) / Double(rA)
        // 3. La siguiente, en su compás de entrada, arranca justo en el tiempo fuerte de salida
        jugador.automaticallyWaitsToMinimizeStalling = false
        let largo = max(0.2, Double(p.compases) * p.barra)
        let beat = p.barra / 4
        let audioSamples = p.samples.isEmpty ? nil : EstudioSamples.compartido.lista(p)
        var piezas = p.piezas
        // Sin samples listos el puente dejaría un silencio: se funden como siempre
        if piezas.volumen == TransicionDJ.puente, audioSamples == nil { piezas.volumen = "cruzado" }
        var ganInicial: Float = ["mezcla": 0, "filtro": 0, "fundido": 0][p.estilo] ?? 1
        if personal {
            var a0 = ValoresDJ(), b0 = ValoresDJ()
            TransicionDJ.curvas(piezas, s: 0, largo: largo, beat: beat, A: &a0, B: &b0)
            var b1 = b0
            b1.ganancia *= Float(p.nivelB)
            ganInicial = b1.ganancia
            platoB.fijar { $0 = b1 }
        } else {
            ganInicial *= Float(p.nivelB)
            platoB.fijar { $0.ganancia = ganInicial; if p.estilo == "mezcla" { $0.graves = -30; $0.agudos = -6 } else if p.estilo == "filtro" { $0.pasaAltos = 1400 } else if p.estilo == "eco" { $0.graves = -30 } }
        }
        jugador.advanceToNextItem()
        guard jugador.currentItem === sig else { soltarMezclador(); return true }
        jugador.rate = 0
        let totalB = sig.duration.seconds.isFinite ? sig.duration.seconds : Double(cB.duracionSegundos)
        let entradaReal = totalB > 0 ? min(max(0, p.entrada), max(0, totalB - largo - 0.1)) : max(0, p.entrada)
        if entradaReal > 0 { _ = await buscarExacto(sig, entradaReal) }
        guard !Task.isCancelled, jugador.currentItem === sig else { return true }
        mezclando = MezclaEnCurso(estilo: p.estilo, cancion: cB)
        if let audioSamples { platoB.capa = CapaSamples(inicio: entradaReal, audio: audioSamples, muestreo: EstudioSamples.muestreo) }
        if hSalida - ahoraHost() > 0.03 {
            jugador.setRate(1, time: CMTime(seconds: entradaReal, preferredTimescale: 44_100),
                            atHostTime: CMTime(seconds: hSalida, preferredTimescale: 1_000_000_000))
        } else {
            // Llegó tarde: entra en la posición que le corresponde ahora
            let tarde = ahoraHost() - hSalida
            _ = await buscarExacto(sig, entradaReal + max(0, tarde) + 0.05)
            guard !Task.isCancelled, jugador.currentItem === sig, intencionSonar else { return true }
            jugador.playImmediately(atRate: 1)
        }
        jugador.volume = platoB.enUso ? Float(volumen) : Float(volumen) * ganInicial
        // 4. Curvas del estilo (en el reloj del sistema)
        while !Task.isCancelled {
            guard intencionSonar, jugador.currentItem === sig else { break }
            let s = ahoraHost() - hSalida
            if s >= largo { break }
            let k = max(0, min(1, s / largo))
            if abs(progresoMezcla - k) >= 0.01 { progresoMezcla = k }
            var a = ValoresDJ(), b = ValoresDJ()
            if personal { TransicionDJ.curvas(piezas, s: max(0, s), largo: largo, beat: beat, A: &a, B: &b) }
            else { Self.curvas(p.estilo, k: k, s: max(0, s), beat: beat, barra: p.barra, largo: largo, tempoOk: p.tempoOk, A: &a, B: &b) }
            if p.separarGraves {
                let ajuste = Float(-4 * sin(.pi * k))
                a.graves = min(a.graves, ajuste * Float(k * 2))
                b.graves = min(b.graves, ajuste * Float((1 - k) * 2))
            }
            // Niveles parejos, siempre poco a poco para que no salte el volumen
            let nivel = AutomixPlan.nivelesEn(p, k: k)
            a.ganancia *= Float(nivel.a)
            b.ganancia *= Float(nivel.b)
            // Si las dos suenan juntas, un mismo margen evita que la suma sature (lo aplica el tap, una sola vez)
            let extra = audioSamples == nil ? 0 : SampleDJ.presencia(p.samples, s: s, beat: beat)
            let suma = Double(a.ganancia * a.ganancia + b.ganancia * b.ganancia) + extra * extra
            ParametrosTap.compartidos.fijarHeadroom(Float(min(1, 1 / max(1, suma.squareRoot()))))
            platoCopia.fijar { $0 = a }
            platoB.fijar { $0 = b }
            if !platoCopia.enUso { mezclador.volume = Float(volumen) * a.ganancia }
            if !platoB.enUso { jugador.volume = Float(volumen) * b.ganancia } else if !locutorActivo { jugador.volume = Float(volumen) }
            try? await Task.sleep(for: .milliseconds(personal ? 15 : 30))
        }
        guard !Task.isCancelled else { return true }
        // La mezcla ya terminó: la canción que sigue suena a su volumen normal
        ParametrosTap.compartidos.fijarHeadroom(1)
        let cola = personal ? TransicionDJ.cola(p.piezas, barra: p.barra) : 0
        if cola > 0, !Task.isCancelled, intencionSonar, jugador.currentItem === sig {
            // La nueva ya suena normal; de la otra solo queda la cola del efecto
            platoB.neutro()
            platoCopia.fijar { $0.ganancia = 0; $0.envio = 0; $0.reverberacion = 0 }
            if !platoCopia.enUso { mezclador.volume = 0 }
            try? await Task.sleep(for: .seconds(cola))
        }
        // El eco necesita unos compases más para apagarse
        if p.estilo == "eco", !Task.isCancelled {
            try? await Task.sleep(for: .seconds(min(6, p.barra * 2)))
        }
        return true
    }

    /// Curvas de cada estilo (mismas que la web): `k` de 0 a 1 en la mezcla, `s` segundos desde el tiempo fuerte.
    static func curvas(_ estilo: String, k: Double, s: Double, beat: Double, barra: Double, largo: Double = 30, tempoOk: Bool = true, A: inout PlatoDJ.Valores, B: inout PlatoDJ.Valores) {
        let sube = { (x: Double) in Float(sin(x * .pi / 2)) }, baja = { (x: Double) in Float(cos(x * .pi / 2)) }
        switch estilo {
        case "mezcla": // la nueva entra sin graves, el bajo se cambia a lo largo de un compás y la otra se va despacio
            let L = max(0.1, largo)
            let cambio = max(barra, min(2 * barra, L * 0.08)) / L
            let kc = min(1, max(0, (k - (0.5 - cambio / 2)) / cambio))
            B.ganancia = sube(min(1, k / 0.35))
            B.graves = Float(-26 * (1 - Double(sube(kc))))
            B.agudos = k < 0.5 ? Float(-5 * (1 - k * 2)) : 0
            A.graves = Float(-26 * Double(sube(kc)))
            let ka = (k - (0.5 + cambio / 2)) / max(0.01, 0.5 - cambio / 2)
            A.ganancia = ka <= 0 ? 1 : baja(min(1, ka))
            A.agudos = k < 0.5 ? 0 : Float(-9 * (k - 0.5) * 2)
        case "filtro":
            A.pasaBajos = Float(20_000 * pow(320.0 / 20_000, k))
            A.ganancia = k < 0.5 ? 1 : baja((k - 0.5) * 2)
            B.pasaAltos = Float(900 * pow(20.0 / 900, min(1, k / 0.75)))
            B.ganancia = sube(min(1, k / 0.4))
        case "subida":
            A.pasaAltos = 1600
            A.ganancia = Float(max(0, 1.12 * (1 - s / max(0.05, beat))))
            B.ganancia = 1
        case "eco":
            A.retardo = Float(beat * 0.75)
            A.retro = 0.55
            A.envio = s < beat ? 0.9 : 0
            A.ganancia = Float(max(0, 1 - s / max(0.05, beat * 0.5)))
            B.ganancia = 1
            B.graves = s < barra ? -30 : 0
        case "corte":
            A.ganancia = s < 0.03 ? Float(1 - s / 0.03) : 0
            B.ganancia = 1
        default: // fundido largo de igual potencia (con bandas separadas si los tempos no coinciden)
            A.ganancia = baja(k)
            B.ganancia = sube(k)
            if !tempoOk {
                A.pasaBajos = Float(20_000 * pow(700.0 / 20_000, k))
                B.pasaAltos = Float(380 * pow(20.0 / 380, min(1, k / 0.6)))
            }
        }
    }

    private func tareaTempoSubida(_ plato: PlatoDJ, desde t0: Date, segundos: Double) {
        Task { @MainActor [weak self] in
            while let self, self.tareaMezcla != nil, !Task.isCancelled {
                let k = min(1, Date().timeIntervalSince(t0) / max(0.5, segundos))
                plato.fijar { $0.pasaAltos = Float(20 * pow(1600.0 / 20, k)); $0.ganancia = Float(1 + 0.12 * k) }
                if k >= 1 || self.mezclando != nil { return }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    // MARK: Vista previa del editor de transiciones

    struct VistaPreviaMezcla {
        let a: Cancion, b: Cancion
        var plan: AutomixPlan.Plan
        var previo: Double
    }
    /// Mientras se edita una transición: solo esas dos canciones, sin contar como escucha ni tocar la cola guardada.
    private(set) var vistaPrevia: VistaPreviaMezcla?
    private(set) var previaSonando = false
    /// Armando los samples antes de empezar la prueba.
    private(set) var preparandoPrevia = false
    @ObservationIgnored private var tareaPrevia: Task<Void, Never>?
    private struct RespaldoPrevia {
        let cola: [Cancion], original: [Cancion], indice: Int, contexto: String, playlist: Int?, tiempo: Double, sonaba: Bool
    }
    @ObservationIgnored private var respaldoPrevia: RespaldoPrevia?

    @ObservationIgnored private var relojPrevia: (Double, Double, Double)?
    var posicionVisualPrevia: Double? {
        guard let (p, t, velocidad) = relojPrevia else { return nil }
        return p + min(0.08, ProcessInfo.processInfo.systemUptime - t) * velocidad
    }

    private func posicionar(_ punto: Double, version: UUID) async -> Bool {
        for _ in 0..<240 {
            guard !Task.isCancelled, versionCola == version else { return false }
            if let item = jugador.currentItem, item === itemActual {
                guard await esperarListo(item, segundos: 12), !Task.isCancelled, item === jugador.currentItem,
                      await buscarExacto(item, punto), !Task.isCancelled, item === jugador.currentItem, versionCola == version else { return false }
                tiempo = punto
                ultimoTick = punto
                actualizarNowPlaying()
                return true
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    func escucharTransicion(_ a: Cancion, _ b: Cancion, _ plan: AutomixPlan.Plan, margen: Double = 6) {
        guard remoto == nil, controlExterno == nil, contexto != "juntos-oyente" else {
            Avisos.compartido.mostrar("Para escuchar la transición, la música debe sonar solo en este iPhone")
            return
        }
        guard !SinServidor.compartido.activo else { Avisos.compartido.mostrar("Sin servidor no se puede escuchar la transición"); return }
        tareaPrevia?.cancel()
        preparandoPrevia = false
        if !plan.samples.isEmpty, EstudioSamples.compartido.lista(plan) == nil {
            // Primero se arman los samples: si no, la prueba empezaría sin ellos
            if previaSonando { detenerPrevia() }
            preparandoPrevia = true
            tareaPrevia = Task { @MainActor [weak self] in
                let listos = await EstudioSamples.compartido.capa(plan)
                guard let self, !Task.isCancelled else { return }
                self.preparandoPrevia = false
                if listos == nil { Avisos.compartido.mostrar("No se pudieron cargar los samples; suena la mezcla sin ellos") }
                self.arrancarPrevia(a, b, plan, margen: margen)
            }
            return
        }
        arrancarPrevia(a, b, plan, margen: margen)
    }

    private func arrancarPrevia(_ a: Cancion, _ b: Cancion, _ plan: AutomixPlan.Plan, margen: Double) {
        if vistaPrevia == nil {
            registrarEscucha()
            guardarEstado()
            let pausada = BotonesSamples.compartido.transferirPausa()
            respaldoPrevia = cola.isEmpty ? nil : RespaldoPrevia(cola: cola, original: ordenOriginal, indice: indice, contexto: contexto,
                                                                 playlist: playlistMezcla, tiempo: tiempo, sonaba: intencionSonar || pausada)
        }
        let barraA = plan.barra * plan.ritmo
        let previo = plan.ritmo != 1 ? 2 * barraA : plan.estilo == "subida" ? min(Double(plan.compases) * barraA, 6) : 0
        let misma = vistaPrevia?.a.id == a.id && vistaPrevia?.b.id == b.id && actual?.id == a.id && listaParaBuscar
        cortarMezcla()
        vistaPrevia = VistaPreviaMezcla(a: a, b: b, plan: plan, previo: previo)
        mezclaPara = nil; ultimoIntentoMezcla = nil; intentosMezcla = 0
        if !misma {
            contexto = "vista-mezcla"
            playlistMezcla = nil
            versionCola = UUID()
            cola = [a, b]; ordenOriginal = cola; indice = 0
            cargarActual(reproducir: false)
        }
        if !locutorActivo { jugador.volume = Float(volumen) }
        jugador.pause()
        intencionSonar = false
        preparandoPrevia = true
        relojPrevia = nil
        let version = versionCola
        let punto = max(0, plan.salida - max(previo, barraA) - margen)
        tareaPrevia = Task { @MainActor [weak self] in
            guard let self else { return }
            let lista = await self.posicionar(punto, version: version)
            guard !Task.isCancelled, self.vistaPrevia != nil else { return }
            self.preparandoPrevia = false
            guard lista else {
                self.detenerPrevia()
                Avisos.compartido.mostrar("No se pudo preparar la prueba. Vuelve a intentarlo.")
                return
            }
            self.intencionSonar = true
            self.previaSonando = true
            self.prepararSiguiente()
            try? AVAudioSession.sharedInstance().setActive(true)
            self.jugador.play()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let v = self.vistaPrevia else { return }
                guard self.intencionSonar else { self.previaSonando = false; return }   // pausada desde otro lado
                guard let s = self.posicionPrevia else { continue }
                let avanza = self.jugador.timeControlStatus == .playing || self.mezclador.timeControlStatus == .playing
                self.relojPrevia = (s, ProcessInfo.processInfo.systemUptime, avanza ? 1 : 0)
                if s > v.plan.largo + max(4, TransicionDJ.cola(v.plan.piezas, barra: v.plan.barra)) { self.detenerPrevia(); return }
                if s > 0.5, self.mezclando == nil, self.actual?.id == a.id {
                    self.detenerPrevia()
                    Avisos.compartido.mostrar("La transición no cargó a tiempo. Prueba otra vez.")
                    return
                }
            }
        }
    }

    /// Segundos desde el inicio de la mezcla (negativo: aún falta), para la línea que recorre las ondas.
    var posicionPrevia: Double? {
        guard let v = vistaPrevia else { return nil }
        let r = v.plan.ritmo > 0 ? v.plan.ritmo : 1
        // El mezclador ya tiene su velocidad puesta un momento antes de tomar el relevo: solo manda si el principal ya paró
        if mezclador.currentItem != nil, mezclador.rate > 0, mezclando != nil || jugador.rate == 0 {
            let t = mezclador.currentTime().seconds
            return t.isFinite ? (t - v.plan.salida) / r : nil
        }
        let t = jugador.currentTime().seconds
        guard t.isFinite else { return nil }
        return jugador.currentItem === itemActual && actual?.id == v.a.id ? (t - v.plan.salida) / r : t - v.plan.entrada
    }

    func detenerPrevia() {
        relojPrevia = nil
        if preparandoPrevia { tareaPrevia?.cancel(); tareaPrevia = nil; preparandoPrevia = false }
        guard vistaPrevia != nil else { return }
        tareaPrevia?.cancel(); tareaPrevia = nil
        previaSonando = false
        intencionSonar = false
        cortarMezcla()
        jugador.pause()
    }

    /// Al cerrar el editor vuelve la música que había, en el mismo punto.
    func cerrarPrevia() {
        if preparandoPrevia { detenerPrevia() }
        guard vistaPrevia != nil else { return }
        detenerPrevia()
        registrada = true   // lo que sonó en la prueba no cuenta como escucha
        vistaPrevia = nil
        let r = respaldoPrevia
        respaldoPrevia = nil
        guard let r, r.cola.indices.contains(r.indice) else { detener(); return }
        versionCola = UUID()
        cola = r.cola; ordenOriginal = r.original; indice = r.indice; contexto = r.contexto; playlistMezcla = r.playlist
        cargarActual(reproducir: false)
        let version = versionCola
        intencionSonar = r.sonaba
        tareaPrevia = Task { @MainActor [weak self] in
            guard let self else { return }
            let listo = await self.posicionar(r.tiempo, version: version)
            guard !Task.isCancelled, self.versionCola == version, self.vistaPrevia == nil else { return }
            if listo && r.sonaba && self.intencionSonar { self.continuar() }
            if !listo { Avisos.compartido.mostrar("No se pudo recuperar la posición anterior") }
        }
    }

    /// Se eligió otra música con el editor abierto: ya no hay nada que devolver.
    private func olvidarPrevia() {
        tareaPrevia?.cancel()
        preparandoPrevia = false
        relojPrevia = nil
        guard vistaPrevia != nil else { return }
        tareaPrevia = nil
        vistaPrevia = nil; previaSonando = false; respaldoPrevia = nil
        cortarMezcla()
    }

    private func terminarMezcla() {
        tareaMezcla = nil
        soltarMezclador()
        ParametrosTap.compartidos.fijarHeadroom(1)
        jugador.automaticallyWaitsToMinimizeStalling = true
        if let it = jugador.currentItem {
            let plato = PlatoDJ.de(it)
            plato.neutro()
            // Los ecos de los samples terminan de sonar y luego se libera su memoria
            if let capa = plato.capa {
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(AudioSamples.cola + 1))
                    if plato.capa === capa { plato.capa = nil }
                }
            }
        }
        if !locutorActivo { jugador.volume = Float(volumen) }
        progresoMezcla = 0
        mezclando = nil
    }

    private func soltarMezclador() {
        mezclador.pause()
        mezclador.replaceCurrentItem(with: nil)
    }

    /// Detiene una mezcla en curso (el usuario cambió de canción, pausó o apagó el Automix).
    private func cortarMezcla() {
        tareaMezcla?.cancel(); tareaMezcla = nil
        tareaTempo?.cancel(); tareaTempo = nil
        soltarMezclador()
        ParametrosTap.compartidos.fijarHeadroom(1)
        jugador.automaticallyWaitsToMinimizeStalling = true
        if let it = jugador.currentItem { PlatoDJ.de(it).neutro(); PlatoDJ.de(it).capa = nil }
        if jugador.rate > 0, jugador.rate != 1 { jugador.rate = 1 }
        progresoMezcla = 0
        mezclando = nil
    }

    /// Lleva el tempo de la canción actual hacia el de la siguiente, poco a poco (sin cambiar el tono).
    private func rampaTempo(desde: Double, hasta: Double, segundos: Double, item: AVPlayerItem) {
        tareaTempo?.cancel()
        tareaTempo = Task { @MainActor [weak self] in
            let inicio = Date()
            while !Task.isCancelled {
                guard let self, self.jugador.currentItem === item else { return }
                let k = min(1, Date().timeIntervalSince(inicio) / max(1, segundos))
                if self.jugador.timeControlStatus == .playing { self.jugador.rate = Float(desde + (hasta - desde) * k) }
                if k >= 1 { return }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// Pide canciones parecidas al servidor y las agrega a la cola.
    func pedirRadio(cantidad: Int) async {
        let version = versionCola
        guard remoto == nil, vistaPrevia == nil, pidiendoRadio != version, let semilla = cola.last ?? actual else { return }
        pidiendoRadio = version
        defer { if pidiendoRadio == version { pidiendoRadio = nil } }
        let excluir = cola.suffix(150).map { String($0.id) }.joined(separator: ",")
        let previas = anteriores.filter { $0 != semilla.id }.prefix(3).map(String.init).joined(separator: ",")
        var ruta = "/api/radio/\(semilla.id)?cantidad=\(cantidad)"
        if !excluir.isEmpty { ruta += "&excluir=\(excluir)" }
        if !previas.isEmpty { ruta += "&anteriores=\(previas)" }
        var recibidas: [Cancion] = []
        if !SinServidor.compartido.activo { recibidas = (try? await API.get(ruta)) ?? [] }
        // Sin servidor (o si no trajo nada): la radio de YouTube Music, directo desde el iPhone
        if recibidas.isEmpty, let v = SinServidor.compartido.idYouTube(semilla) { recibidas = await DirectoYT.radio(v) }
        let nuevas = recibidas
        guard !nuevas.isEmpty else { return }
        guard version == versionCola, actual != nil else { return }
        let ids = Set(cola.map(\.id))
        let filtradas = nuevas.filter { !ids.contains($0.id) }
        guard !filtradas.isEmpty else { return }
        cola.append(contentsOf: filtradas)
        if (jugador.currentItem == nil || esperandoRadioAlFinal), intencionSonar, indice + 1 < cola.count {
            indice += 1
            cargarActual(reproducir: true)
            return
        }
        if itemSiguiente == nil, jugador.currentItem != nil { prepararSiguiente() }
    }

    // MARK: - Observadores

    private func observar() {
        obsItem = jugador.observe(\.currentItem, options: [.new]) { [weak self] p, _ in
            let item = p.currentItem
            Task { @MainActor in self?.elementoCambio(item) }
        }
        obsControl = jugador.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let estado = p.timeControlStatus
            Task { @MainActor in
                guard let self, self.remoto == nil else { return }
                if estado == .playing, let inicio = self.inicioMedido {
                    self.inicioMedido = nil
                    let ms = (ProcessInfo.processInfo.systemUptime - inicio) * 1000
                    if ms >= 0 && ms <= 120000 {
                        Task { await API.informarAudio(ms) }
                    }
                }
                self.sonando = estado == .playing
                self.cargando = estado == .waitingToPlayAtSpecifiedRate
                self.actualizarNowPlaying()
            }
        }
        obsTiempo = jugador.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
                                                    queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
        let centro = NotificationCenter.default
        centro.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let info = n.userInfo
            MainActor.assumeIsolated { self?.interrupcion(info) }
        }
        centro.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            // Al desconectar audífonos se pausa (como en todas las apps de música)
            let razon = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            if razon == .oldDeviceUnavailable { MainActor.assumeIsolated { self?.pausarLocal() } }
        }
        centro.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] n in
            let item = n.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.terminoNormalmente(item) }
        }
        centro.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: nil, queue: .main) { [weak self] n in
            let item = n.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.falloItem(item) }
        }
    }

    private func observarEstado(de item: AVPlayerItem) {
        obsBuffer = item.observe(\.loadedTimeRanges, options: [.new]) { [weak self] it, _ in
            Task { @MainActor in self?.iniciarConAudioDisponible(it) }
        }
        obsEstado = item.observe(\.status, options: [.initial, .new]) { [weak self] it, _ in
            let estado = it.status
            let dur = it.duration.seconds
            Task { @MainActor in
                guard let self, it === self.itemActual else { return }
                if estado == .failed { self.falloItem(it) }
                if estado == .readyToPlay { self.vigilante?.cancel(); self.reintentada = nil }
                if estado == .readyToPlay {
                    self.saltosSeguidos = 0
                    // Se tocó para que suene: si quedó quieta (lista pero en pausa), arranca sola, sin tener que tocar ▶︎
                    if self.intencionSonar, !self.locutorActivo, self.jugador.timeControlStatus == .paused {
                        self.jugador.playImmediately(atRate: 1)
                    }
                    if dur.isFinite, dur > 0 { self.duracion = dur }
                    self.saltarAlInicioDeLaParte(it)
                    self.actualizarNowPlaying()
                    ProcesadorAudio.compartido.conectar(it)
                    self.quizaPrecargar()
                    self.iniciarConAudioDisponible(it)
                }
            }
        }
    }

    /// Arrancar con un segundo continuo disponible, sin esperar la estimación conservadora de AVPlayer.
    /// Después del inicio se vuelve al búfer normal; SyncPlay conserva su reloj y su búfer amplio.
    private func iniciarConAudioDisponible(_ item: AVPlayerItem) {
        guard item === itemActual, item.status == .readyToPlay, intencionSonar,
              remoto == nil, !bufferAmplio, contexto != "juntos-oyente",
              jugador.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
        let ahora = item.currentTime().seconds
        guard ahora.isFinite, ahora < 0.5 else { return }
        var disponible: Double = 0
        for valor in item.loadedTimeRanges {
            let rango: CMTimeRange = valor.timeRangeValue
            let comienzo: Double = rango.start.seconds
            let fin: Double = rango.end.seconds
            if comienzo <= ahora + 0.1 && fin > ahora {
                disponible = max(disponible, fin - ahora)
            }
        }
        if disponible >= 1 { jugador.playImmediately(atRate: 1) }
    }

    /// Solo un final real avanza automáticamente; un error o una espera no cambia la canción.
    private func terminoNormalmente(_ item: AVPlayerItem?) {
        guard let item, item === itemActual, item.status != .failed else { return }
        guard contexto != "juntos-oyente" else { return } // El siguiente estado lo decide la sala.
        if dormirAlTerminar {
            dormirAlTerminar = false
            pausar()
            return
        }
        guard intencionSonar else { return }
        if let j = calcularSiguiente(manual: false) {
            if itemSiguiente != nil, indiceSiguiente == j {
                jugador.advanceToNextItem()
                jugador.playImmediately(atRate: 1)
            } else {
                registrarEscucha()
                indice = j
                cargarActual(reproducir: true)
            }
        } else if radioAutomatica {
            esperandoRadioAlFinal = true
            let version = versionCola
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.pedirRadio(cantidad: 20)
                guard version == self.versionCola, item === self.itemActual, self.intencionSonar else { return }
                if let j = self.calcularSiguiente(manual: false) {
                    self.registrarEscucha()
                    self.indice = j
                    self.cargarActual(reproducir: true)
                } else if self.pidiendoRadio == nil { self.esperandoRadioAlFinal = false; self.pausar() }
            }
        } else { pausar() }
    }

    private func falloItem(_ item: AVPlayerItem?, motivo explicado: String? = nil) {
        guard let item, item === itemActual else { return }
        vigilante?.cancel()
        let causa = explicado ?? motivo(item)
        if let c = actual, caminoAlterno != c.id, c.ytId != nil {
            // Antes de rendirse: el otro camino (directo de YouTube ↔ servidor)
            caminoAlterno = c.id
            if directo(c) != nil { directoFallido.insert(c.id); forzarDirecto.remove(c.id) } else { forzarDirecto.insert(c.id) }
            if directo(c) != nil || !SinServidor.compartido.activo {
                print("SpaceMusic: el audio falló: \(causa ?? "sin detalle")")
                cargarActual(reproducir: true)
                return
            }
        }
        print("SpaceMusic: el audio falló: \(causa ?? "sin detalle")")
        avisarNoSuena(actual)
        // Mantener la canción y la cola: fallar no equivale a pedir la siguiente.
        jugador.pause()
        for pendiente in jugador.items() where pendiente !== item { jugador.remove(pendiente) }
        itemSiguiente = nil
        indiceSiguiente = nil
        intencionSonar = false
        sonando = false
        cargando = false
        guardarEstado()
        actualizarNowPlaying()
    }

    private func tick(_ t: Double) {
        guard t.isFinite else { return }
        tiempo = t
        if sonando, t > 1, !bufferAmplio, let item = jugador.currentItem,
           item.preferredForwardBufferDuration < 5 { item.preferredForwardBufferDuration = 5 }
        if let f = finReal, f.item === jugador.currentItem { duracion = f.fin }
        else if let d = jugador.currentItem?.duration.seconds, d.isFinite, d > 0 { duracion = d }
        revisarFinReal(t)
        revisarFinDeLaParte(t)
        if sonando, t > ultimoTick, t - ultimoTick < 2.5 { escuchado += t - ultimoTick }
        ultimoTick = t
        let umbral = duracion > 0 ? min(30, duracion * 0.5) : 30
        if !registrada, escuchado >= umbral { registrarEscucha(forzar: true) }
        // Como la web: tras 20 s de escucha se guarda la canción para tenerla sin conexión, pero solo cuando
        // ya bajó completa, para no competir con lo que suena ni con la siguiente.
        if escuchado >= 20, !guardadaAlEscuchar, vistaPrevia == nil, actualCompleta, let c = actual {
            guardadaAlEscuchar = true
            Descargas.compartido.guardarAlEscucharla(c)
        }
        quizaPrecargar()
        revisarAutomix(t)
        if letraEnBloqueo {
            let linea = lineaActualLetra(t)
            if linea?.actual != lineaBloqueo || (linea != nil && linea?.indice != indiceBloqueo) {
                lineaBloqueo = linea?.actual
                siguienteBloqueo = linea?.siguiente
                indiceBloqueo = linea?.indice ?? 0
                indiceSiguienteBloqueo = linea?.indiceSiguiente ?? (indiceBloqueo + 1)
                encendidasBloqueo = linea?.encendidas ?? 0
                mostrarBloqueo(animar: true)
            } else if let linea, estiloBloqueo.iluminar || (estiloBloqueo.posicion == .flotante && estiloBloqueo.mecer) {
                // Palabra por palabra (y el vaivén del flotante): como mucho unas 3 imágenes por segundo
                let cambio = linea.encendidas != encendidasBloqueo
                encendidasBloqueo = linea.encendidas
                if (cambio || !estiloBloqueo.iluminar) && Date().timeIntervalSince(ultimoCuadroPalabra) >= (estiloBloqueo.iluminar ? 0.3 : 0.5) {
                    mostrarBloqueo(animar: true, palabra: true)
                }
            }
        }
        if Date().timeIntervalSince(ultimoGuardado) >= 5 { guardarEstado(); ultimoGuardado = Date() }
    }

    // MARK: Escuchar solo una parte

    @ObservationIgnored private weak var parteIniciada: AVPlayerItem?
    @ObservationIgnored private weak var parteTerminada: AVPlayerItem?

    /// Canción con parte marcada que empieza desde el principio: salta al inicio de la parte.
    private func saltarAlInicioDeLaParte(_ item: AVPlayerItem) {
        guard parteIniciada !== item, vistaPrevia == nil, mezclando == nil, let f = Fragmentos.compartidos.de(actual?.id) else { return }
        parteIniciada = item
        let actualT = item.currentTime().seconds
        guard f.inicio > 0.5, actualT.isFinite, actualT < 2, duracion <= 0 || f.inicio < duracion - 1 else { return }
        buscar(f.inicio)
    }

    /// Al llegar al final de la parte se pasa a lo que sigue, igual que si la canción hubiera terminado.
    private func revisarFinDeLaParte(_ t: Double) {
        guard sonando, vistaPrevia == nil, mezclando == nil, let item = jugador.currentItem, item === itemActual,
              parteTerminada !== item, let f = Fragmentos.compartidos.de(actual?.id), t >= f.fin else { return }
        if repetir == .una { buscar(f.inicio); return }
        parteTerminada = item
        terminoNormalmente(item)
    }

    private func reiniciarConteo() {
        guardadaAlEscuchar = false
        escuchado = 0
        ultimoTick = 0
        registrada = false
    }

    /// Registra en el servidor que se escuchó la canción (después de 30 s o la mitad).
    private func registrarEscucha(forzar: Bool = false) {
        guard let c = actual, !registrada, vistaPrevia == nil else { return }   // probar una transición no es escuchar
        let umbral = duracion > 0 ? min(30, duracion * 0.5) : 30
        guard forzar || escuchado >= umbral else { return }
        registrada = true
        if SinServidor.compartido.activo { SinServidor.compartido.escuchada(c); return }   // se manda cuando vuelva
        let cuerpo: [String: Any] = ["cancionId": c.id, "contexto": contexto, "segundos": Int(escuchado.rounded())]
        Task { try? await API.hacer("POST", "/api/reproducciones", cuerpo) }
    }

    /// Avisa a los amigos lo que estás escuchando.
    private func avisarActividad() {
        guard let c = actual, vistaPrevia == nil else { return }
        let cuerpo: [String: Any] = ["cancionId": c.id, "sonando": jugador.rate > 0]
        Task { try? await API.hacer("POST", "/api/actividad", cuerpo) }
    }

    private func interrupcion(_ info: [AnyHashable: Any]?) {
        guard let raw = info?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let tipo = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if tipo == .began {
            reanudarTrasInterrupcion = sonando || cargando
            pausarLocal()
        }
        if tipo == .ended, reanudarTrasInterrupcion, let o = info?[AVAudioSessionInterruptionOptionKey] as? UInt,
           AVAudioSession.InterruptionOptions(rawValue: o).contains(.shouldResume) {
            if externo(.retomarLocal) { return }
            continuar()
        }
    }

    // MARK: - Pantalla bloqueada y Centro de control

    private func configurarAudio() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, policy: .longFormAudio)
    }

    private func configurarControlesRemotos() {
        let cc = MPRemoteCommandCenter.shared()
        cc.playCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.continuar() }; return .success }
        cc.pauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.pausar() }; return .success }
        cc.togglePlayPauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.alternar() }; return .success }
        cc.nextTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.siguiente() }; return .success }
        cc.previousTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.anterior() }; return .success }
        cc.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            MainActor.assumeIsolated { self?.buscar(e.positionTime) }
            return .success
        }
        cc.likeCommand.isEnabled = true
        cc.likeCommand.localizedTitle = "Me gusta"
        cc.likeCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let c = self?.actual else { return }
                Biblioteca.compartida.alternarFavorito(c)
            }
            return .success
        }
        cc.dislikeCommand.isEnabled = false
    }

    private func actualizarNowPlaying() {
        guard let c = actual else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        MPRemoteCommandCenter.shared().likeCommand.isActive = Biblioteca.compartida.esFavorita(c.id)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: c.nombre,
            MPMediaItemPropertyArtist: c.artista,
            MPMediaItemPropertyAlbumTitle: c.album,
            MPMediaItemPropertyPlaybackDuration: duracion,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: tiempo,
            MPNowPlayingInfoPropertyPlaybackRate: sonando ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        // Portada vertical a la medida de la pantalla (con la letra, si está activada); mientras se prepara, la original
        if let a = arteBloqueo, a.id == c.id {
            info[MPMediaItemPropertyArtwork] = a.arte
        } else if let p = portadaNowPlaying, p.id == c.id {
            info[MPMediaItemPropertyArtwork] = p.arte
        }
        // Portada a pantalla completa (iOS 26): video vertical 3:4 hecho con la portada, como Apple Music
        // Lleva lo mismo que la imagen normal: letra con su estilo, desenfoque y sombra (o la portada sola en «Original»)
        if #available(iOS 26, *), estiloBloqueo.pantallaCompleta, ArteAnimado.disponible {
            if let im = imagenBloqueo, im.id == c.id, estiloBloqueo.modo == .letra {
                info[MPNowPlayingInfoProperty3x4AnimatedArtwork] = ArteAnimado.obra(clave: im.clave + "|v\(versionEstilo)", imagen: im.img, movimiento: false)
            } else if estiloBloqueo.modo == .letra, let b = baseBloqueo, b.id == c.id {
                info[MPNowPlayingInfoProperty3x4AnimatedArtwork] = ArteAnimado.obra(clave: "\(c.id)|base|v\(versionEstilo)", imagen: b.base.fondo, movimiento: false)
            } else if let p = portadaImagen, p.id == c.id {
                info[MPNowPlayingInfoProperty3x4AnimatedArtwork] = ArteAnimado.obra(clave: "\(c.id)|portada", imagen: p.img, movimiento: true)
            }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func cargarPortadaNowPlaying(_ c: Cancion) {
        guard let ruta = c.portadaUrl else { return }
        Task {
            guard let img = await CacheImagenes.compartida.imagen(ruta), actual?.id == c.id else { return }
            let arte = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
            portadaNowPlaying = (c.id, arte)
            portadaImagen = (c.id, img)
            prepararBaseBloqueo(c, img)
            actualizarNowPlaying()
        }
    }
}
