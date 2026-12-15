import AVFoundation
import Observation

/// Prepara los samples de las transiciones: trae la canción (descargada o del servidor), corta el trozo, lo lleva al
/// tempo de la mezcla y arma una sola pista. Todo se hace antes de que empiece la mezcla y fuera del hilo principal.
@MainActor @Observable
final class EstudioSamples {
    static let compartido = EstudioSamples()
    nonisolated static let muestreo = 44_100.0

    struct Clave: Hashable { let samples: [SampleDJ]; let largo: Int; let beat: Int }
    private struct ClavePieza: Hashable {
        let cancion: Int, inicio: Int, beats: Int, bpm: Int, tono: Int, reves: Bool, cortes: Int, barrido: Bool, parte: String, beat: Int
    }

    /// Canciones que se están trayendo (para la interfaz).
    private(set) var preparando = 0
    /// La separación de voz no está en todos los iPhone.
    private(set) var sinSeparacion = false
    @ObservationIgnored private var capas: [(clave: Clave, audio: [[Float]])] = []
    @ObservationIgnored private var enCurso: [Clave: Task<[[Float]]?, Never>] = [:]
    @ObservationIgnored private var piezas: [(clave: ClavePieza, audio: [[Float]])] = []
    @ObservationIgnored private var bajando: [Int: Task<URL?, Never>] = [:]

    static func clave(_ p: AutomixPlan.Plan) -> Clave {
        Clave(samples: p.samples, largo: Int(p.largo * 1000), beat: Int(p.barra / 4 * 100_000))
    }

    /// La pista ya armada, si está lista.
    func lista(_ p: AutomixPlan.Plan) -> [[Float]]? {
        let k = Self.clave(p)
        return capas.first { $0.clave == k }?.audio
    }

    /// Arma la pista de samples de la mezcla. nil si ninguno se pudo preparar.
    @discardableResult
    func capa(_ p: AutomixPlan.Plan) async -> [[Float]]? {
        guard !p.samples.isEmpty else { return nil }
        let k = Self.clave(p)
        if let a = lista(p) { return a }
        if let t = enCurso[k] { return await t.value }
        let beat = p.barra / 4, largo = p.largo
        let t = Task { @MainActor [weak self] () -> [[Float]]? in
            guard let self else { return nil }
            self.preparando += 1
            defer { self.preparando -= 1 }
            var l: [(sample: SampleDJ, audio: [[Float]])] = []
            for s in p.samples {
                if Task.isCancelled { return nil }
                if let a = await self.pieza(s, beat: beat) { l.append((s, a)) }
            }
            guard !l.isEmpty else { return nil }
            let partes = l
            let a = await Task.detached(priority: .userInitiated) {
                AudioSamples.capa(partes, largo: largo, beat: beat, muestreo: Self.muestreo)
            }.value
            self.capas.append((k, a))
            if self.capas.count > 2 { self.capas.removeFirst() }
            return a
        }
        enCurso[k] = t
        let r = await t.value
        enCurso[k] = nil
        return r
    }

    /// Un sample listo para sonar una vez, al tempo pedido.
    func pieza(_ s: SampleDJ, beat: Double) async -> [[Float]]? {
        let k = ClavePieza(cancion: s.cancion, inicio: Int(s.inicio * 1000), beats: s.beats, bpm: Int(s.bpm * 100), tono: s.tono,
                           reves: s.reves, cortes: s.cortes, barrido: s.barrido, parte: s.parte, beat: Int(beat * 100_000))
        if let p = piezas.first(where: { $0.clave == k }) { return p.audio }
        guard let archivo = await archivo(s.cancion) else { return nil }
        let (audio, separado) = await Task.detached(priority: .userInitiated) { () -> ([[Float]]?, Bool) in
            guard let (t, ok) = Self.trozo(archivo, inicio: s.inicio, duracion: s.duracionOrigen, parte: s.parte) else { return (nil, true) }
            return (AudioSamples.pieza(t, s, beat: beat, muestreo: Self.muestreo), ok)
        }.value
        if !separado { sinSeparacion = true }
        guard let audio else { return nil }
        piezas.append((k, audio))
        if piezas.count > 40 { piezas.removeFirst() }
        return audio
    }

    func liberar() { piezas = []; capas = Array(capas.suffix(1)) }

    // MARK: Archivo de la canción

    private nonisolated static var carpeta: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Samples", isDirectory: true)
    }

    func archivo(_ id: Int) async -> URL? {
        guard id > 0 else { return nil }
        if let f = Descargas.compartido.archivo(de: id) { return f }
        let previos = (try? FileManager.default.contentsOfDirectory(at: Self.carpeta, includingPropertiesForKeys: nil)) ?? []
        if let f = previos.first(where: { $0.deletingPathExtension().lastPathComponent == "\(id)" }) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: f.path)
            return f
        }
        if let t = bajando[id] { return await t.value }
        guard let url = API.audioURL(id) else { return nil }
        let t = Task.detached(priority: .userInitiated) { () -> URL? in
            guard let (tmp, r) = try? await URLSession.shared.download(from: url), let h = r as? HTTPURLResponse, h.statusCode == 200 else { return nil }
            let tipo = (h.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            let ext = tipo.contains("mpeg") ? "mp3" : tipo.contains("flac") ? "flac" : tipo.contains("wav") ? "wav" : "m4a"
            let dir = Self.carpeta
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let destino = dir.appendingPathComponent("\(id).\(ext)")
            try? FileManager.default.removeItem(at: destino)
            guard (try? FileManager.default.moveItem(at: tmp, to: destino)) != nil else { return nil }
            Self.limpiar()
            return destino
        }
        bajando[id] = t
        let f = await t.value
        bajando[id] = nil
        return f
    }

    /// Como mucho 250 MB de canciones para samples (se borran las que llevan más tiempo sin usarse).
    private nonisolated static func limpiar() {
        let claves: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let l = ((try? FileManager.default.contentsOfDirectory(at: carpeta, includingPropertiesForKeys: Array(claves))) ?? [])
            .compactMap { u in (try? u.resourceValues(forKeys: claves)).map { (u, $0.contentModificationDate ?? .distantPast, $0.fileSize ?? 0) } }
            .sorted { $0.1 > $1.1 }
        var total = 0
        for (u, _, n) in l {
            total += n
            if total > 250_000_000 { try? FileManager.default.removeItem(at: u) }
        }
    }

    // MARK: Cortar

    /// El trozo en estéreo. El segundo valor es false si se pidió separar la voz y este iPhone no puede.
    nonisolated static func trozo(_ archivo: URL, inicio: Double, duracion: Double, parte: String) -> ([[Float]], Bool)? {
        // Para separar la voz hace falta algo de música alrededor
        let antes = parte == "todo" ? 0 : min(inicio, 0.6), despues = parte == "todo" ? 0.0 : 0.6
        guard let todo = leer(archivo, desde: inicio - antes, duracion: duracion + antes + despues) else { return nil }
        let i0 = Int(antes * muestreo), n = Int(duracion * muestreo)
        func recorte(_ x: [[Float]]) -> [[Float]] {
            x.map { c in
                let t = c.count > i0 ? Array(c[i0..<min(c.count, i0 + n)]) : []
                return t + [Float](repeating: 0, count: max(0, n - t.count))
            }
        }
        guard parte != "todo" else { return (recorte(todo), true) }
        guard let voz = SeparadorVoz.voz(todo, muestreo: muestreo) else { return (recorte(todo), false) }
        if parte == "voz" { return (recorte(voz), true) }
        return (recorte(zip(todo, voz).map { t, v in (0..<t.count).map { t[$0] - ($0 < v.count ? v[$0] : 0) } }), true)
    }

    private nonisolated static func leer(_ archivo: URL, desde: Double, duracion: Double) -> [[Float]]? {
        let asset = AVURLAsset(url: archivo, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let pista = pistaAudio(asset), let lector = try? AVAssetReader(asset: asset) else { return nil }
        let salida = AVAssetReaderTrackOutput(track: pista, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: muestreo, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
        salida.alwaysCopiesSampleData = false
        guard lector.canAdd(salida) else { return nil }
        lector.add(salida)
        // Se lee un poco antes y se recorta: el primer bloque no siempre empieza en el segundo pedido
        let previo = max(0, desde - 0.1)
        lector.timeRange = CMTimeRange(start: CMTime(seconds: previo, preferredTimescale: 44_100),
                                       duration: CMTime(seconds: desde - previo + duracion + 0.1, preferredTimescale: 44_100))
        guard lector.startReading() else { return nil }
        var crudo: [Float] = []
        var t0: Double?
        while let b = salida.copyNextSampleBuffer() {
            if t0 == nil { t0 = CMSampleBufferGetPresentationTimeStamp(b).seconds }
            guard let bloque = CMSampleBufferGetDataBuffer(b) else { continue }
            let bytes = CMBlockBufferGetDataLength(bloque), k = bytes / MemoryLayout<Float>.size
            var parte = [Float](repeating: 0, count: k)
            parte.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(bloque, atOffset: 0, dataLength: k * MemoryLayout<Float>.size, destination: $0.baseAddress!) }
            crudo += parte
        }
        guard lector.status != .failed, crudo.count > 512, let t0, t0.isFinite else { return nil }
        let salto = max(0, Int(((desde - t0) * muestreo).rounded())), n = Int(duracion * muestreo), hay = crudo.count / 2
        guard salto < hay else { return nil }
        let k = min(n, hay - salto)
        var r = [[Float]](repeating: [Float](repeating: 0, count: n), count: 2)
        for i in 0..<k { r[0][i] = crudo[(salto + i) * 2]; r[1][i] = crudo[(salto + i) * 2 + 1] }
        return r
    }

    private nonisolated static func pistaAudio(_ a: AVURLAsset) -> AVAssetTrack? {
        let espera = DispatchSemaphore(value: 0)
        let caja = Caja()
        a.loadTracks(withMediaType: .audio) { l, _ in caja.pista = l?.first; espera.signal() }
        return espera.wait(timeout: .now() + 10) == .success ? caja.pista : nil
    }
    private final class Caja: @unchecked Sendable { var pista: AVAssetTrack? }
}

/// Separa la voz con el aislador de voz del sistema (el de Apple, dentro del iPhone). Está pensado para voz hablada:
/// con voces cantadas el resultado cambia según la canción.
enum SeparadorVoz {
    static func voz(_ x: [[Float]], muestreo: Double) -> [[Float]]? {
        let d = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
                                          componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let n = x.first?.count, n > 4096, let u = try? AUAudioUnit(componentDescription: d),
              u.inputBusses.count > 0, u.outputBusses.count > 0 else { return nil }
        var formato: AVAudioFormat?
        for canales in [2, 1] as [AVAudioChannelCount] {
            guard let f = AVAudioFormat(standardFormatWithSampleRate: muestreo, channels: canales) else { continue }
            if (try? u.inputBusses[0].setFormat(f)) != nil, (try? u.outputBusses[0].setFormat(f)) != nil { formato = f; break }
        }
        guard let formato else { return nil }
        let canales = Int(formato.channelCount)
        let entrada: [[Float]] = canales == 2 ? x : [zip(x[0], x.count > 1 ? x[1] : x[0]).map { ($0 + $1) / 2 }]
        let trozo: AVAudioFrameCount = 1024
        u.maximumFramesToRender = trozo
        u.parameterTree?.parameter(withAddress: 0)?.value = 100   // solo la voz, sin el original
        guard (try? u.allocateRenderResources()) != nil,
              let salida = AVAudioPCMBuffer(pcmFormat: formato, frameCapacity: trozo) else { return nil }
        defer { u.deallocateRenderResources() }
        // El procesador entrega con retraso: se le da algo más de un segundo de silencio al final
        let extra = Int(1.2 * muestreo), total = n + extra
        var r = [[Float]](repeating: [], count: canales)
        let tomar: AURenderPullInputBlock = { _, marca, cuadros, _, lista in
            let l = UnsafeMutableAudioBufferListPointer(lista), desde = Int(marca.pointee.mSampleTime)
            for (c, b) in l.enumerated() {
                guard let p = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for i in 0..<Int(cuadros) { p[i] = desde + i < n ? entrada[min(c, canales - 1)][desde + i] : 0 }
            }
            return noErr
        }
        let dibujar = u.renderBlock
        var hecho = 0
        while hecho < total {
            let k = AVAudioFrameCount(min(Int(trozo), total - hecho))
            salida.frameLength = k
            var banderas = AudioUnitRenderActionFlags(), marca = AudioTimeStamp()
            marca.mSampleTime = Double(hecho); marca.mFlags = .sampleTimeValid
            guard dibujar(&banderas, &marca, k, 0, salida.mutableAudioBufferList, tomar) == noErr, let p = salida.floatChannelData else { return nil }
            for c in 0..<canales { r[c] += UnsafeBufferPointer(start: p[c], count: Int(k)) }
            hecho += Int(k)
        }
        // Se alinea con el original y se comprueba que de verdad salió algo
        let retraso = AudioSamples.retraso(entrada[0], r[0], maximo: extra - 1)
        let alineado = r.map { Array($0[retraso..<min($0.count, retraso + n)]) }
        guard AudioSamples.rms(alineado[0]) > 1e-5 else { return nil }
        return canales == 2 ? alineado : [alineado[0], alineado[0]]
    }
}

/// Los ocho botones de samples: suenan al instante o en el siguiente cuarto de tiempo si la mezcla está sonando, y se
/// puede grabar lo que se toca para que quede en la transición.
@MainActor @Observable
final class BotonesSamples {
    static let compartido = BotonesSamples()
    static let cuantos = 8
    private(set) var sonando: Set<Int> = []
    private(set) var grabando = false
    private(set) var grabados: [SampleDJ] = []
    private(set) var cargando: Set<String> = []
    @ObservationIgnored private var motor: AVAudioEngine?
    @ObservationIgnored private var nodos: [AVAudioPlayerNode] = []
    @ObservationIgnored private var turno: [Int: Int] = [:]
    @ObservationIgnored private var pausoMusica = false
    private let formato = AVAudioFormat(standardFormatWithSampleRate: EstudioSamples.muestreo, channels: 2)!

    private func encender() -> Bool {
        if let m = motor, m.isRunning { return true }
        if motor == nil {
            let m = AVAudioEngine()
            // Ocho botones y uno más para escuchar un sample suelto
            nodos = (0...Self.cuantos).map { _ in
                let n = AVAudioPlayerNode()
                m.attach(n); m.connect(n, to: m.mainMixerNode, format: formato)
                return n
            }
            motor = m
        }
        try? AVAudioSession.sharedInstance().setActive(true)
        do { try motor?.start(); return true } catch { return false }
    }

    /// Prepara el audio antes de tocarlo (así el botón responde al momento).
    func precargar(_ s: SampleDJ, beat: Double) async { _ = await EstudioSamples.compartido.pieza(s, beat: beat) }

    /// Suena un sample suelto, sin mezcla.
    func oir(_ s: SampleDJ, beat: Double) async {
        let r = Reproductor.compartido
        if r.previaSonando { r.detenerPrevia() }
        // La música que hubiera espera mientras se prueban samples; vuelve al cerrar el editor
        if r.vistaPrevia == nil, r.sonando { r.pausar(); pausoMusica = true }
        let g = generacion
        cargando.insert(s.id)
        let a = await EstudioSamples.compartido.pieza(s, beat: beat)
        cargando.remove(s.id)
        guard g == generacion, !Task.isCancelled else { return }
        guard let a else { Avisos.compartido.mostrar("No se pudo cargar ese trozo de la canción"); return }
        disparar(Self.cuantos, a, volumen: s.volumen, espera: 0)
    }

    /// Toca el botón `i`. Con la mezcla sonando cae en el cuarto de tiempo más cercano que aún se pueda alcanzar.
    func tocar(_ i: Int, _ s: SampleDJ, plan p: AutomixPlan.Plan) async {
        let g = generacion
        let r = Reproductor.compartido, beat = p.barra / 4
        guard let a = await EstudioSamples.compartido.pieza(s, beat: beat) else {
            Avisos.compartido.mostrar("No se pudo cargar ese sample"); return
        }
        guard g == generacion, !Task.isCancelled else { return }
        var espera = 0.0
        if r.previaSonando, let t = r.posicionPrevia {
            let paso = beat / 4
            let (cuando, falta) = Self.encajar(t, paso: paso)
            espera = max(0, falta - AVAudioSession.sharedInstance().outputLatency)
            if grabando, cuando >= -0.001, cuando < p.largo - paso {
                var x = s
                x.id = SampleDJ.nuevoId(); x.en = (cuando / beat * 4).rounded() / 4; x.veces = 1
                grabados.append(x)
            }
        }
        disparar(i, a, volumen: s.volumen, espera: espera)
    }

    /// Dónde cae un toque dado en el segundo `t`: si va apenas tarde, en el paso que acaba de pasar; si no, en el próximo.
    nonisolated static func encajar(_ t: Double, paso: Double) -> (cuando: Double, falta: Double) {
        let previo = (t / paso).rounded(.down) * paso
        if t - previo < min(0.05, paso * 0.4) { return (previo, 0) }
        return (previo + paso, previo + paso - t)
    }

    private func disparar(_ i: Int, _ a: [[Float]], volumen: Double, espera: Double) {
        guard encender(), nodos.indices.contains(i), let n = a.first?.count, n > 0,
              let b = AVAudioPCMBuffer(pcmFormat: formato, frameCapacity: AVAudioFrameCount(n)), let p = b.floatChannelData else { return }
        b.frameLength = AVAudioFrameCount(n)
        for c in 0..<2 { a[min(c, a.count - 1)].withUnsafeBufferPointer { p[c].update(from: $0.baseAddress!, count: n) } }
        let nodo = nodos[i]
        nodo.stop()
        nodo.volume = Float(min(1, volumen) * Reproductor.compartido.volumen)
        nodo.scheduleBuffer(b, at: nil, options: [], completionHandler: nil)
        nodo.play(at: espera > 0.004 ? AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: espera)) : nil)
        sonando.insert(i)
        let k = (turno[i] ?? 0) + 1
        turno[i] = k
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(espera + Double(n) / EstudioSamples.muestreo))
            if self?.turno[i] == k { self?.sonando.remove(i) }
        }
    }

    private var generacion = 0
    func transferirPausa() -> Bool {
        defer { pausoMusica = false }
        return pausoMusica
    }

    func callar() {
        generacion += 1
        for n in nodos { n.stop() }
        sonando = []
    }

    func empezarGrabacion() { grabados = []; grabando = true }
    func terminarGrabacion() -> [SampleDJ] {
        grabando = false
        defer { grabados = [] }
        return grabados
    }

    /// Al cerrar el editor: se apaga todo y vuelve la música si se había pausado para probar samples.
    func cerrar() {
        callar()
        grabando = false; grabados = []
        motor?.stop(); motor = nil; nodos = []
        EstudioSamples.compartido.liberar()
        if pausoMusica {
            pausoMusica = false
            if Reproductor.compartido.actual != nil, !Reproductor.compartido.sonando { Reproductor.compartido.continuar() }
        }
    }
}
