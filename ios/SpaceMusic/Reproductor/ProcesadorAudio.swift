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
    private var filtrosDJ: vDSP_biquad_Setup?
    private var retardosDJ: [[Float]] = []
    private var firmaDJ: [Float] = []
    private var gananciaPrevia: Float = 1
    private var ecos: [[Float]] = []
    private var posEco = 0

    deinit {
        if let c = configuracion { vDSP_biquad_DestroySetup(c) }
        if let c = filtrosDJ { vDSP_biquad_DestroySetup(c) }
    }

    func preparar(muestreo: Double, canales: Int) {
        self.muestreo = muestreo > 0 ? muestreo : 44100
        self.canales = max(1, canales)
        versionAplicada = -1
        firmaDJ = []
        ecos = Array(repeating: Array(repeating: 0, count: Int(self.muestreo * 2)), count: self.canales)
        posEco = 0
    }

    /// Coeficientes RBJ de un filtro (mismas fórmulas que BiquadFilterNode de la web).
    static func coeficientes(_ tipo: Int, _ f: Double, _ db: Double, _ sr: Double) -> [Double] {
        let w0 = 2 * Double.pi * min(max(f, 10), sr * 0.45) / sr
        let cw = cos(w0), sw = sin(w0)
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
        switch tipo {
        case 0, 1: // 0 pasa-altos, 1 pasa-bajos (Q = 0,707)
            let alfa = sw / (2 * 0.7071)
            if tipo == 0 { b0 = (1 + cw) / 2; b1 = -(1 + cw); b2 = (1 + cw) / 2 } else { b0 = (1 - cw) / 2; b1 = 1 - cw; b2 = (1 - cw) / 2 }
            a0 = 1 + alfa; a1 = -2 * cw; a2 = 1 - alfa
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
        return [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0]
    }

    private func aplicarPlato(_ lista: UnsafeMutableAudioBufferListPointer, cuadros: Int, _ v: PlatoDJ.Valores) {
        // Filtros: solo si no están neutros (se reconstruyen cuando cambian; el estado de los filtros se conserva)
        let firma = [v.pasaAltos, v.pasaBajos, v.graves, v.agudos]
        let neutros = v.pasaAltos <= 21 && v.pasaBajos >= 19_999 && abs(v.graves) < 0.05 && abs(v.agudos) < 0.05
        if !neutros, firma != firmaDJ {
            if let c = filtrosDJ { vDSP_biquad_DestroySetup(c) }
            let c = Self.coeficientes(0, Double(v.pasaAltos), 0, muestreo) + Self.coeficientes(1, Double(v.pasaBajos), 0, muestreo)
                + Self.coeficientes(2, 180, Double(v.graves), muestreo) + Self.coeficientes(3, 3500, Double(v.agudos), muestreo)
            filtrosDJ = vDSP_biquad_CreateSetup(c, 4)
            if retardosDJ.count != canales { retardosDJ = Array(repeating: Array(repeating: 0, count: 2 * 4 + 2), count: canales) }
            firmaDJ = firma
        }
        let eco = v.envio > 0.001 || v.retro > 0.001
        let retardo = max(1, min(Int(muestreo * 2) - 1, Int(Double(v.retardo) * muestreo)))
        let g0 = gananciaPrevia, g1 = v.ganancia
        for (c, buffer) in lista.enumerated() {
            guard let datos = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let n = min(cuadros, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
            guard n > 0 else { continue }
            if !neutros, let f = filtrosDJ, c < retardosDJ.count {
                retardosDJ[c].withUnsafeMutableBufferPointer { r in vDSP_biquad(f, r.baseAddress!, datos, 1, datos, 1, vDSP_Length(n)) }
            }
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
        }
        if eco, let tam = ecos.first?.count, tam > 0 { posEco = (posEco + cuadros) % tam }
        gananciaPrevia = g1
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

    func procesar(_ lista: UnsafeMutableAudioBufferListPointer, cuadros: Int) {
        let ajustes = ParametrosTap.compartidos.leer()
        if ajustes.activo, ajustes.version != versionAplicada {
            reconstruir(ajustes.ganancias)
            versionAplicada = ajustes.version
        }
        if let plato {
            plato.enUso = true
            aplicarPlato(lista, cuadros: cuadros, plato.leer())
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

/// Plato de DJ de una canción (Automix): lo que el hilo principal pide y el hilo de audio aplica.
/// Igual que en la web: pasa-altos, pasa-bajos, graves (180 Hz) y agudos (3,5 kHz) en dB, ganancia y eco.
final class PlatoDJ: @unchecked Sendable {
    struct Valores: Equatable {
        var ganancia: Float = 1
        var graves: Float = 0
        var agudos: Float = 0
        var pasaAltos: Float = 20
        var pasaBajos: Float = 20_000
        var envio: Float = 0
        var retro: Float = 0
        var retardo: Float = 0.375
    }
    private let candado = NSLock()
    private var v = Valores()
    private var _enUso = false
    /// true en cuanto el hilo de audio procesa con este plato (si no, el Automix usa el volumen del reproductor).
    var enUso: Bool {
        get { candado.lock(); defer { candado.unlock() }; return _enUso }
        set { candado.lock(); _enUso = newValue; candado.unlock() }
    }
    func leer() -> Valores { candado.lock(); defer { candado.unlock() }; return v }
    func fijar(_ cambio: (inout Valores) -> Void) { candado.lock(); cambio(&v); candado.unlock() }
    func neutro() { fijar { $0 = Valores() } }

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
    guard MTAudioProcessingTapGetSourceAudio(tap, cuadros, lista, banderasSalida, nil, cuadrosSalida) == noErr else { return }
    let contexto = Unmanaged<ContextoTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    contexto.procesar(UnsafeMutableAudioBufferListPointer(lista), cuadros: Int(cuadrosSalida.pointee))
}
