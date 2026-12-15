import Accelerate
import AVFoundation
import MediaToolbox
import Observation

/// Ecualizador de 5 bandas y medidor de nivel para el visualizador, sobre el mismo AVQueuePlayer.
///
/// Igual que la web (`fx` en player.js): bandas de 60, 230, 910, 3600 y 14000 Hz; la primera es un estante de graves,
/// la última de agudos y las del medio picos con Q = 1. Se aplica con un `MTAudioProcessingTap` en cada canción
/// (filtros biquad de Accelerate), así no hace falta cambiar el motor de reproducción.
/// Si el ecualizador y el visualizador están apagados no se conecta nada (cero coste).
@MainActor
@Observable
final class ProcesadorAudio {
    static let compartido = ProcesadorAudio()

    static let bandas: [Double] = [60, 230, 910, 3600, 14000]
    static let presets: [(nombre: String, ganancias: [Double])] = [
        ("Plano", [0, 0, 0, 0, 0]), ("Graves", [6, 4, 0, 0, 1]), ("Agudos", [0, 0, 0, 3, 6]), ("Voz", [-2, 0, 4, 3, 0]),
        ("Rock", [4, 2, -1, 2, 4]), ("Electrónica", [5, 3, 0, 2, 4]), ("Acústico", [3, 1, 1, 2, 2]), ("Noche", [2, 1, 0, -2, -4]),
    ]

    var ecualizador: Bool {
        didSet { UserDefaults.standard.set(ecualizador, forKey: "eqActivo"); publicar(); Reproductor.compartido.reconectarProcesador() }
    }
    var ganancias: [Double] {
        didSet { UserDefaults.standard.set(ganancias, forKey: "eqGanancias"); publicar() }
    }
    var visualizador: Bool {
        didSet { UserDefaults.standard.set(visualizador, forKey: "visualizador"); Reproductor.compartido.reconectarProcesador() }
    }

    private init() {
        ecualizador = UserDefaults.standard.bool(forKey: "eqActivo")
        let g = UserDefaults.standard.array(forKey: "eqGanancias") as? [Double] ?? []
        ganancias = g.count == 5 ? g : [0, 0, 0, 0, 0]
        visualizador = UserDefaults.standard.object(forKey: "visualizador") as? Bool ?? true
        publicar()
    }

    /// El Automix también necesita el procesador (cada canción lleva su «plato» de DJ).
    var necesitaTap: Bool { ecualizador || visualizador || Reproductor.compartido.mezclaActiva }

    func aplicarPreset(_ g: [Double]) { ganancias = g }

    /// Nivel actual de la música (0…1), para el visualizador. Lectura directa: no provoca redibujos.
    nonisolated var nivel: Float { ParametrosTap.compartidos.nivel }

    private func publicar() {
        ParametrosTap.compartidos.actualizar(activo: ecualizador, ganancias: ganancias.map(Float.init))
    }

    /// Conecta el procesador a una canción (o lo quita si ya no hace falta).
    func conectar(_ item: AVPlayerItem) {
        guard necesitaTap else { item.audioMix = nil; return }
        Task {
            guard let pista = try? await item.asset.loadTracks(withMediaType: .audio).first,
                  let mezcla = ParametrosTap.crearMezcla(pista, plato: PlatoDJ.de(item)) else { return }
            item.audioMix = mezcla
        }
    }
}

/// Ajustes compartidos con el hilo de audio (protegidos con un candado).
final class ParametrosTap: @unchecked Sendable {
    static let compartidos = ParametrosTap()
    private let candado = NSLock()
    private var _activo = false
    private var _ganancias: [Float] = [0, 0, 0, 0, 0]
    private var _version = 0
    private var _nivel: Float = 0
    /// Ganancia común para que dos canciones que se cruzan no saturen (1 = sin cambio).
    private var _headroom: Float = 1

    func actualizar(activo: Bool, ganancias: [Float]) {
        candado.lock(); _activo = activo; _ganancias = ganancias; _version += 1; candado.unlock()
    }
    func leer() -> (activo: Bool, ganancias: [Float], version: Int) {
        candado.lock(); defer { candado.unlock() }
        return (_activo, _ganancias, _version)
    }
    var nivel: Float {
        get { candado.lock(); defer { candado.unlock() }; return _nivel }
        set { candado.lock(); _nivel = newValue; candado.unlock() }
    }
    func fijarHeadroom(_ h: Float) {
        let v = min(1, max(0.2, h))
        candado.lock()
        if abs(v - _headroom) > 0.001 { _headroom = v }
        candado.unlock()
    }
    func leerHeadroom() -> Float {
        candado.lock(); defer { candado.unlock() }
        return _headroom
    }

    static func crearMezcla(_ pista: AVAssetTrack, plato: PlatoDJ? = nil) -> AVAudioMix? {
        let ctx = ContextoTap()
        ctx.plato = plato
        let contexto = Unmanaged.passRetained(ctx).toOpaque()
        var llamadas = MTAudioProcessingTapCallbacks(
            version: Int32(kMTAudioProcessingTapCallbacksVersion_0),
            clientInfo: contexto,
            init: tapIniciar, finalize: tapTerminar, prepare: tapPreparar, unprepare: nil, process: tapProcesar)
        // Xcode 26 entrega el «tap» ya administrado; Xcode 16 lo entregaba como Unmanaged.
        #if compiler(>=6.2)
        var creado: MTAudioProcessingTap?
        let estado = MTAudioProcessingTapCreate(kCFAllocatorDefault, &llamadas, MTAudioProcessingTapCreationFlags(kMTAudioProcessingTapCreationFlag_PostEffects), &creado)
        let tapCreado = creado
        #else
        var creado: Unmanaged<MTAudioProcessingTap>?
        let estado = MTAudioProcessingTapCreate(kCFAllocatorDefault, &llamadas, MTAudioProcessingTapCreationFlags(kMTAudioProcessingTapCreationFlag_PostEffects), &creado)
        let tapCreado = creado?.takeRetainedValue()
        #endif
        guard estado == noErr, let tap = tapCreado else {
            Unmanaged<ContextoTap>.fromOpaque(contexto).release()
            return nil
        }
        let parametros = AVMutableAudioMixInputParameters(track: pista)
        parametros.audioTapProcessor = tap
        let mezcla = AVMutableAudioMix()
        mezcla.inputParameters = [parametros]
        return mezcla
    }
}

/// Estado de un tap: filtros por canal y frecuencia de muestreo.
final class ContextoTap {
    var muestreo: Double = 44100
    var canales = 2
    var configuracion: vDSP_biquad_Setup?
    var retardos: [[Float]] = []
    var versionAplicada = -1
    var compensacion: Float = 1
    // Plato de DJ (Automix): filtros, graves/agudos, ganancia con rampa y eco con realimentación
    var plato: PlatoDJ?
    private struct Filtro {
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
        func aplicar(_ datos: UnsafeMutablePointer<Float>, _ n: Int, _ estado: inout (Double, Double)) {
            var (z1,z2) = estado
            for i in 0..<n {
                let x = Double(datos[i]), y = x * b0 + z1
                z1 = x * b1 - y * a1 + z2
                z2 = x * b2 - y * a2
                datos[i] = Float(y)
            }
            estado = (z1,z2)
        }
    }
    private var filtrosDJ = Array(repeating: Filtro(), count: 5)
    private var estadosDJ: [(Double, Double)] = []
    private var cabezales: [CabezalDJ] = []
    private var firmaDJ: SIMD8<Float>?
    private var gananciaPrevia: Float = 1
    private var margenPrevio: Float = 1
    private var ecos: [[Float]] = []
    private var posEco = 0
    private var salas: [ReverberacionDJ] = []
    private var salaActiva = false

    deinit {
        if let c = configuracion { vDSP_biquad_DestroySetup(c) }
    }

    func preparar(muestreo: Double, canales: Int) {
        self.muestreo = muestreo > 0 ? muestreo : 44100
        self.canales = max(1, canales)
        versionAplicada = -1
        firmaDJ = nil
        estadosDJ = Array(repeating: (0,0), count: self.canales * 5)
        cabezales = (0..<self.canales).map { _ in CabezalDJ(self.muestreo) }
        ecos = (0..<self.canales).map { _ in Array(repeating: 0, count: Int(self.muestreo * 2)) }
        posEco = 0
        salas = (0..<self.canales).map { ReverberacionDJ(muestreo: self.muestreo, canal: $0) }
        salaActiva = false
    }

    /// Coeficientes RBJ de un filtro (mismas fórmulas que BiquadFilterNode de la web).
    private static func coeficientes(_ tipo: Int, _ f: Double, _ db: Double, _ sr: Double, _ q: Double = 0.7071) -> Filtro {
        let w0 = 2 * Double.pi * min(max(f, 10), sr * 0.45) / sr
        let cw = cos(w0), sw = sin(w0)
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
        switch tipo {
        case 0, 1: // 0 pasa-altos, 1 pasa-bajos (Q = 0,707)
            let alfa = sw / (2 * q)
            if tipo == 0 { b0 = (1 + cw) / 2; b1 = -(1 + cw); b2 = (1 + cw) / 2 } else { b0 = (1 - cw) / 2; b1 = 1 - cw; b2 = (1 - cw) / 2 }
            a0 = 1 + alfa; a1 = -2 * cw; a2 = 1 - alfa
        case 4: // pico ancho (medios)
            let A = pow(10, db / 40), alfa = sw / (2 * 0.6)
            b0 = 1 + alfa * A; b1 = -2 * cw; b2 = 1 - alfa * A
            a0 = 1 + alfa / A; a1 = -2 * cw; a2 = 1 - alfa / A
        default: // 2 estante de graves, 3 estante de agudos
            let A = pow(10, db / 40)
            let alfa = sw / 2 * sqrt(2.0)
            let r = 2 * sqrt(A) * alfa
            if tipo == 2 {
                b0 = A * ((A + 1) - (A - 1) * cw + r); b1 = 2 * A * ((A - 1) - (A + 1) * cw); b2 = A * ((A + 1) - (A - 1) * cw - r)
                a0 = (A + 1) + (A - 1) * cw + r; a1 = -2 * ((A - 1) + (A + 1) * cw); a2 = (A + 1) + (A - 1) * cw - r
            } else {
                b0 = A * ((A + 1) + (A - 1) * cw + r); b1 = -2 * A * ((A - 1) + (A + 1) * cw); b2 = A * ((A + 1) + (A - 1) * cw - r)
                a0 = (A + 1) - (A - 1) * cw + r; a1 = 2 * ((A - 1) - (A + 1) * cw); a2 = (A + 1) - (A - 1) * cw - r
            }
        }
        return Filtro(b0: b0/a0, b1: b1/a0, b2: b2/a0, a1: a1/a0, a2: a2/a0)
    }

    private func aplicarPlato(_ lista: UnsafeMutableAudioBufferListPointer, cuadros: Int, _ v: PlatoDJ.Valores) {
        // Filtros: solo si no están neutros (se reconstruyen cuando cambian; el estado de los filtros se conserva)
        let firma = SIMD8<Float>(v.pasaAltos, v.pasaBajos, v.graves, v.medios, v.agudos, v.resonancia, 0, 0)
        let neutros = v.pasaAltos <= 21 && v.pasaBajos >= 19_999 && abs(v.graves) < 0.05 && abs(v.medios) < 0.05 && abs(v.agudos) < 0.05
        if neutros, firmaDJ != nil {
            firmaDJ = nil
            for i in estadosDJ.indices { estadosDJ[i] = (0,0) }
        } else if !neutros, firma != firmaDJ {
            filtrosDJ[0] = v.pasaAltos <= 21 ? Filtro() : Self.coeficientes(0, Double(v.pasaAltos), 0, muestreo, Double(v.resonancia))
            filtrosDJ[1] = v.pasaBajos >= 19999 ? Filtro() : Self.coeficientes(1, Double(v.pasaBajos), 0, muestreo)
            filtrosDJ[2] = Self.coeficientes(2, 180, Double(v.graves), muestreo)
            filtrosDJ[3] = Self.coeficientes(3, 3500, Double(v.agudos), muestreo)
            filtrosDJ[4] = Self.coeficientes(4, 1000, Double(v.medios), muestreo)
            firmaDJ = firma
        }
        let eco = v.envio > 0.001 || v.retro > 0.001
        if v.reverberacion > 0.001 { salaActiva = true }
        let retardo = max(1, min(Int(muestreo * 2) - 1, Int(Double(v.retardo) * muestreo)))
        let g0 = gananciaPrevia, g1 = v.ganancia
        for (c, buffer) in lista.enumerated() {
            guard let datos = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let n = min(cuadros, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
            guard n > 0 else { continue }
            if c < cabezales.count {
                cabezales[c].procesar(datos, n, v)
                if !neutros {
                    for i in 0..<5 { filtrosDJ[i].aplicar(datos, n, &estadosDJ[c * 5 + i]) }
                }
            }
            // La reverberación recoge la señal antes de su volumen, como el eco, y se suma al final
            let conSala = salaActiva && c < salas.count
            if conSala { salas[c].recoger(datos, n, envio: v.reverberacion) }
            if eco, c < ecos.count {
                // Eco: la señal (antes de su volumen) entra al retardo; la salida suma el eco aunque la canción ya no suene
                let tam = ecos[c].count
                ecos[c].withUnsafeMutableBufferPointer { e in
                    for i in 0..<n {
                        let w = (posEco + i) % tam
                        let r = (w - retardo + tam) % tam
                        let x = datos[i], s = e[r]
                        e[w] = x * v.envio + s * v.retro
                        let g = g0 + (g1 - g0) * Float(i) / Float(n)
                        datos[i] = x * g + s
                    }
                }
            } else if g0 != 1 || g1 != 1 {
                var inicio = g0, paso = (g1 - g0) / Float(n)
                vDSP_vrampmul(datos, 1, &inicio, &paso, datos, 1, vDSP_Length(n))
            }
            if conSala { salas[c].sumar(datos, n) }
        }
        if eco, let tam = ecos.first?.count, tam > 0 { posEco = (posEco + cuadros) % tam }
        gananciaPrevia = g1
    }

    /// Dos platos (y los samples) a la vez no deben saturar: el mismo margen para todo, y siempre poco a poco.
    private func aplicarMargen(_ lista: UnsafeMutableAudioBufferListPointer, cuadros: Int) {
        let m0 = margenPrevio
        let m1 = AutomixPlan.suavizarMargen(m0, hacia: ParametrosTap.compartidos.leerHeadroom(), segundos: Double(cuadros) / muestreo)
        margenPrevio = m1
        guard m0 < 0.9999 || m1 < 0.9999 else { return }
        for buffer in lista {
            guard let datos = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let n = min(cuadros, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
            guard n > 0 else { continue }
            var inicio = m0, paso = (m1 - m0) / Float(n)
            vDSP_vrampmul(datos, 1, &inicio, &paso, datos, 1, vDSP_Length(n))
        }
    }

    /// Coeficientes RBJ (los mismos tipos de filtro que BiquadFilterNode de la web).
    private func reconstruir(_ ganancias: [Float]) {
        if let c = configuracion { vDSP_biquad_DestroySetup(c) }
        var coef: [Double] = []
        for (i, f) in ProcesadorAudioBandas.valores.enumerated() {
            let g = Double(i < ganancias.count ? ganancias[i] : 0)
            let A = pow(10, g / 40)
            let w0 = 2 * Double.pi * min(f, muestreo * 0.45) / muestreo
            let cw = cos(w0), sw = sin(w0)
            var b0, b1, b2, a0, a1, a2: Double
            if i == 0 || i == ProcesadorAudioBandas.valores.count - 1 {
                let alfa = sw / 2 * sqrt((A + 1 / A) * (1 / 1.0 - 1) + 2)
                let r = 2 * sqrt(A) * alfa
                if i == 0 {
                    b0 = A * ((A + 1) - (A - 1) * cw + r); b1 = 2 * A * ((A - 1) - (A + 1) * cw); b2 = A * ((A + 1) - (A - 1) * cw - r)
                    a0 = (A + 1) + (A - 1) * cw + r; a1 = -2 * ((A - 1) + (A + 1) * cw); a2 = (A + 1) + (A - 1) * cw - r
                } else {
                    b0 = A * ((A + 1) + (A - 1) * cw + r); b1 = -2 * A * ((A - 1) + (A + 1) * cw); b2 = A * ((A + 1) + (A - 1) * cw - r)
                    a0 = (A + 1) - (A - 1) * cw + r; a1 = 2 * ((A - 1) - (A + 1) * cw); a2 = (A + 1) - (A - 1) * cw - r
                }
            } else {
                let alfa = sw / 2  // Q = 1
                b0 = 1 + alfa * A; b1 = -2 * cw; b2 = 1 - alfa * A
                a0 = 1 + alfa / A; a1 = -2 * cw; a2 = 1 - alfa / A
            }
            coef += [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0]
        }
        let secciones = vDSP_Length(ProcesadorAudioBandas.valores.count)
        configuracion = vDSP_biquad_CreateSetup(coef, secciones)
        retardos = Array(repeating: Array(repeating: 0, count: 2 * Int(secciones) + 2), count: canales)
        // Margen para que las subidas no saturen.
        let maximo = ganancias.max() ?? 0
        compensacion = maximo > 0 ? Float(pow(10, -Double(maximo) / 20)) : 1
    }

    /// `inicio` es el segundo de la canción con que empieza este bloque y `paso` los segundos que avanza cada muestra.
    func procesar(_ lista: UnsafeMutableAudioBufferListPointer, cuadros: Int, inicio: Double?, paso: Double?) {
        let ajustes = ParametrosTap.compartidos.leer()
        if ajustes.activo, ajustes.version != versionAplicada {
            reconstruir(ajustes.ganancias)
            versionAplicada = ajustes.version
        }
        if let plato {
            plato.enUso = true
            plato.bucle?.procesar(lista, cuadros: cuadros, inicio: inicio,
                                  paso: paso.flatMap { (0.4...2.5).contains($0 * muestreo) ? $0 : nil } ?? 1 / muestreo)
            aplicarPlato(lista, cuadros: cuadros, plato.leer())
            plato.capa?.sumar(lista, cuadros: cuadros, inicio: inicio, muestreoSalida: muestreo)
            aplicarMargen(lista, cuadros: cuadros)
        }
        var suma: Float = 0
        for (c, buffer) in lista.enumerated() {
            guard let datos = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let n = min(cuadros, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
            guard n > 0 else { continue }
            if ajustes.activo, let config = configuracion, c < retardos.count {
                retardos[c].withUnsafeMutableBufferPointer { r in
                    vDSP_biquad(config, r.baseAddress!, datos, 1, datos, 1, vDSP_Length(n))
                }
                if compensacion != 1 {
                    var k = compensacion
                    vDSP_vsmul(datos, 1, &k, datos, 1, vDSP_Length(n))
                }
            }
            var rms: Float = 0
            vDSP_rmsqv(datos, 1, &rms, vDSP_Length(n))
            suma += rms
        }
        let nivel = min(1, suma / Float(max(1, lista.count)) * 2.2)
        // Suavizado: sube rápido y baja despacio, como un vúmetro.
        let previo = ParametrosTap.compartidos.nivel
        ParametrosTap.compartidos.nivel = nivel > previo ? nivel : previo * 0.85 + nivel * 0.15
    }
}

/// Bucle de la canción que sale: graba los primeros tiempos de la mezcla y los repite. La canción sigue avanzando por
/// debajo en silencio, así no hay saltos ni esperas, y el empalme es exacto a la muestra con un fundido de 4 ms.
/// La memoria se reserva al crearlo (hilo principal); el hilo de audio solo copia.
final class BucleDJ: @unchecked Sendable {
    let inicio: Double, largo: Double
    private let capacidad: Int
    private let memoria: UnsafeMutablePointer<Float>
    private static let canales = 2
    private var n = 0, posicion = 0, fundido = 0

    /// `inicio` y `largo` en segundos de la canción.
    init(inicio: Double, largo: Double) {
        self.inicio = inicio
        self.largo = max(0.05, largo)
        // Hasta 48 kHz y con el tempo cambiado; de más es mejor que corto
        capacidad = Int(self.largo * 48_000 * 1.2) + 1024
        memoria = .allocate(capacity: capacidad * Self.canales)
        memoria.initialize(repeating: 0, count: capacidad * Self.canales)
    }
    deinit { memoria.deallocate() }

    func procesar(_ lista: UnsafeMutableAudioBufferListPointer, cuadros: Int, inicio t0: Double?, paso: Double) {
        guard paso > 0, cuadros > 0 else { return }
        var salto = 0
        if n == 0 {
            guard let t0, t0 + Double(cuadros) * paso > inicio else { return }
            // Muestra exacta donde empieza; si el bloque ya lo pasó, arranca aquí
            salto = max(0, min(cuadros - 1, Int(((inicio - t0) / paso).rounded())))
            let total = Int((largo / paso).rounded())
            fundido = min(192, total / 4)
            guard total > 8, total + fundido <= capacidad else { return }
            n = total
        }
        let total = n, f = fundido
        for (c, buffer) in lista.enumerated() where c < Self.canales {
            guard let datos = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let cuantos = min(cuadros, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
            let m = memoria + c * capacidad
            var p = posicion
            var i = salto
            while i < cuantos {
                if p < total + f { m[p] = datos[i] }          // graba (y un poco más, para el empalme)
                if p >= total {
                    let q = p % total
                    if q < f {
                        let w = Float(q) / Float(f)
                        datos[i] = m[q] * w + m[total + q] * (1 - w)
                    } else { datos[i] = m[q] }
                }
                p += 1; i += 1
            }
        }
        posicion += cuadros - salto
    }
}

/// Los samples de una transición, ya preparados en una sola pista. Se suman dentro del audio de la canción que entra,
/// contando desde el segundo exacto en que entra: así nunca se separan de ella, ni con altavoces Bluetooth.
final class CapaSamples: @unchecked Sendable {
    private let inicio: Double, muestreo: Double
    private let izq: [Float], der: [Float]
    private var posicion: Double?
    private var entrada: Float = 1

    /// `inicio`: segundo de la canción que entra donde empieza la mezcla.
    init(inicio: Double, audio: [[Float]], muestreo: Double) {
        self.inicio = inicio
        self.muestreo = muestreo
        izq = audio.first ?? []
        der = audio.count > 1 ? audio[1] : izq
    }

    func sumar(_ lista: UnsafeMutableAudioBufferListPointer, cuadros: Int, inicio t0: Double?, muestreoSalida: Double) {
        guard let t0, cuadros > 0, muestreoSalida > 0, izq.count > 1, der.count == izq.count else { return }
        let debido = (t0 - inicio) * muestreo, avance = muestreo / muestreoSalida
        var p: Double
        // Se sigue contando muestra a muestra; solo se recoloca si la canción saltó
        if let q = posicion, abs(q - debido) < muestreo * 0.03 { p = q } else {
            p = avance == 1 ? debido.rounded() : debido
            entrada = p > 0 ? 0 : 1   // si se suma a medio camino, entra sin chasquido
        }
        let n = cuadros
        defer { posicion = p + Double(n) * avance }
        guard p + Double(n) * avance > 0, p < Double(izq.count) else { return }
        let g0 = entrada, sube = Float(1 / (0.01 * muestreoSalida))
        for (c, buffer) in lista.enumerated() where c < 2 {
            guard let datos = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let k = min(n, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
            let x = c == 0 ? izq : der
            let mono = lista.count == 1
            x.withUnsafeBufferPointer { x in
                der.withUnsafeBufferPointer { d in
                    var g = g0
                    for i in 0..<k {
                        let q = p + Double(i) * avance
                        guard q >= 0 else { continue }
                        let j = Int(q)
                        guard j + 1 < x.count else { break }
                        let f = Float(q - Double(j))
                        var v = x[j] + (x[j + 1] - x[j]) * f
                        if mono { v = (v + d[j] + (d[j + 1] - d[j]) * f) / 2 }
                        datos[i] += v * g
                        if g < 1 { g = min(1, g + sube) }
                    }
                }
            }
        }
        entrada = min(1, g0 + sube * Float(n))
    }
}

/// Reverberación sencilla (Schroeder: 4 peines y 2 pasa-todo) para alejar la canción que sale.
final class ReverberacionDJ {
    private var peines: [[Float]], pasos: [[Float]]
    private var iPeine = [0, 0, 0, 0], iPaso = [0, 0], suave: [Float] = [0, 0, 0, 0]
    private var mojado = [Float](repeating: 0, count: 8192)

    init(muestreo: Double, canal: Int) {
        let e = muestreo / 44_100, d = canal == 0 ? 0 : 23   // un poco distinto por canal: da amplitud
        peines = [1557, 1617, 1491, 1422].map { Array(repeating: 0, count: Int(Double($0 + d) * e)) }
        pasos = [225, 556].map { Array(repeating: 0, count: Int(Double($0 + d) * e)) }
    }

    func recoger(_ x: UnsafeMutablePointer<Float>, _ n: Int, envio: Float) {
        let n = min(n, mojado.count)
        for i in 0..<n {
            let entra = x[i] * envio * 0.06
            var s: Float = 0
            for k in 0..<4 {
                let j = iPeine[k], y = peines[k][j]
                suave[k] = y * 0.7 + suave[k] * 0.3
                peines[k][j] = entra + suave[k] * 0.87
                iPeine[k] = j + 1 == peines[k].count ? 0 : j + 1
                s += y
            }
            for k in 0..<2 {
                let j = iPaso[k], y = pasos[k][j]
                pasos[k][j] = s + y * 0.5
                s = y - s
                iPaso[k] = j + 1 == pasos[k].count ? 0 : j + 1
            }
            mojado[i] = s * 1.6
        }
    }

    func sumar(_ x: UnsafeMutablePointer<Float>, _ n: Int) {
        let n = min(n, mojado.count)
        mojado.withUnsafeBufferPointer { vDSP_vadd(x, 1, $0.baseAddress!, 1, x, 1, vDSP_Length(n)) }
    }
}

/// Plato de DJ de una canción (Automix): lo que el hilo principal pide y el hilo de audio aplica.
/// Igual que en la web: pasa-altos, pasa-bajos, graves (180 Hz) y agudos (3,5 kHz) en dB, ganancia y eco.
final class PlatoDJ: @unchecked Sendable {
    typealias Valores = ValoresDJ
    private let candado = NSLock()
    private var v = Valores()
    private var _enUso = false
    private var _bucle: BucleDJ?
    private var _capa: CapaSamples?
    /// Samples que suenan con esta canción (la que entra) durante la mezcla.
    var capa: CapaSamples? {
        get { candado.lock(); defer { candado.unlock() }; return _capa }
        set { candado.lock(); let anterior = _capa; _capa = newValue; candado.unlock(); _ = anterior }
    }
    var bucle: BucleDJ? {
        get { candado.lock(); defer { candado.unlock() }; return _bucle }
        set { candado.lock(); let anterior = _bucle; _bucle = newValue; candado.unlock(); _ = anterior }
    }
    /// true en cuanto el hilo de audio procesa con este plato (si no, el Automix usa el volumen del reproductor).
    var enUso: Bool {
        get { candado.lock(); defer { candado.unlock() }; return _enUso }
        set { candado.lock(); _enUso = newValue; candado.unlock() }
    }
    func leer() -> Valores { candado.lock(); defer { candado.unlock() }; return v }
    func fijar(_ cambio: (inout Valores) -> Void) { candado.lock(); cambio(&v); candado.unlock() }
    func neutro() { fijar { $0 = Valores() }; bucle = nil }

    private static var clave: UInt8 = 0
    /// El plato de cada canción (se guarda en la propia canción y se libera con ella).
    static func de(_ item: AVPlayerItem) -> PlatoDJ {
        if let p = objc_getAssociatedObject(item, &clave) as? PlatoDJ { return p }
        let p = PlatoDJ()
        objc_setAssociatedObject(item, &clave, p, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return p
    }
}

/// Copia de las bandas accesible desde el hilo de audio.
enum ProcesadorAudioBandas {
    static let valores: [Double] = [60, 230, 910, 3600, 14000]
}

// MARK: - Funciones C del tap

private let tapIniciar: MTAudioProcessingTapInitCallback = { _, clientInfo, almacen in
    almacen.pointee = clientInfo
}

private let tapTerminar: MTAudioProcessingTapFinalizeCallback = { tap in
    Unmanaged<ContextoTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private let tapPreparar: MTAudioProcessingTapPrepareCallback = { tap, _, formato in
    let contexto = Unmanaged<ContextoTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    contexto.preparar(muestreo: formato.pointee.mSampleRate, canales: Int(formato.pointee.mChannelsPerFrame))
}

private let tapProcesar: MTAudioProcessingTapProcessCallback = { tap, cuadros, _, lista, cuadrosSalida, banderasSalida in
    var rango = CMTimeRange.invalid
    guard MTAudioProcessingTapGetSourceAudio(tap, cuadros, lista, banderasSalida, &rango, cuadrosSalida) == noErr else { return }
    let contexto = Unmanaged<ContextoTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    // Segundo exacto de la canción en este bloque (con el tempo cambiado, cada muestra avanza un poco más o menos)
    let n = Int(cuadrosSalida.pointee)
    let t0 = rango.start.isNumeric ? rango.start.seconds : nil
    let dura = rango.duration.isNumeric ? rango.duration.seconds : 0
    contexto.procesar(UnsafeMutableAudioBufferListPointer(lista), cuadros: n, inicio: t0, paso: dura > 0 && n > 0 ? dura / Double(n) : nil)
}
