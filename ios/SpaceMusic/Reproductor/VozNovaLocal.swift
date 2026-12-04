import Foundation
import Observation

/// La voz de Nova generada en el propio iPhone con Supertonic (sin usar el servidor).
/// Los modelos (~250 MB) se descargan una vez desde tu servidor a «Application Support/Supertonic».
/// Se elige uno de los cinco estilos (Alba, Brisa, Celeste, Dalia, Estela = F1…F5).
@MainActor @Observable
final class VozNovaLocal {
    static let compartida = VozNovaLocal()

    struct EstiloVoz: Identifiable, Hashable { let id: String; let nombre: String }
    static let estilos: [EstiloVoz] = [.init(id: "F1", nombre: "Alba"), .init(id: "F2", nombre: "Brisa"), .init(id: "F3", nombre: "Celeste"), .init(id: "F4", nombre: "Dalia"), .init(id: "F5", nombre: "Estela")]

    /// true cuando los modelos están completos en el iPhone.
    private(set) var instalada = false
    private(set) var descargando = false
    /// 0…1 mientras se descarga.
    private(set) var progreso: Double = 0
    /// Lo que está haciendo la descarga ahora («Conectando…», «Descargando 45 de 250 MB»).
    private(set) var estadoDescarga = ""
    private(set) var tamanoTotal: Int64 = 0
    var error: String?
    /// Estilo elegido (F1…F5).
    var estilo: String {
        didSet { UserDefaults.standard.set(estilo, forKey: "novaLocalEstilo"); estiloCargado = nil }
    }
    /// Si está activa, Nova habla con esta voz cuando la voz del DJ es «del teléfono».
    var activa: Bool {
        didSet { UserDefaults.standard.set(activa, forKey: "novaLocalActiva") }
    }

    @ObservationIgnored private var motor: STTextToSpeech?
    @ObservationIgnored private var estiloCargado: (String, STStyle)?
    @ObservationIgnored private var tareaDescarga: Task<Void, Never>?

    private init() {
        estilo = UserDefaults.standard.string(forKey: "novaLocalEstilo") ?? "F3"
        activa = UserDefaults.standard.object(forKey: "novaLocalActiva") as? Bool ?? true
        instalada = Self.archivosCompletos()
    }

    static var carpeta: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Supertonic", isDirectory: true)
    }

    private static let necesarios = ["onnx/duration_predictor.onnx", "onnx/text_encoder.onnx", "onnx/vector_estimator.onnx", "onnx/vocoder.onnx",
                                     "onnx/tts.json", "onnx/unicode_indexer.json", "voice_styles/F1.json", "voice_styles/F2.json",
                                     "voice_styles/F3.json", "voice_styles/F4.json", "voice_styles/F5.json"]

    private static func archivosCompletos() -> Bool {
        necesarios.allSatisfy { FileManager.default.fileExists(atPath: carpeta.appendingPathComponent($0).path) }
    }

    // MARK: Descarga

    struct Lista: Decodable {
        struct Archivo: Decodable { let ruta: String; let bytes: Int64 }
        let archivos: [Archivo]
        let bytes: Int64
        let disponible: Bool
    }

    /// Tamaño de la descarga (para mostrarlo antes de bajarla).
    func consultarTamano() async {
        if let l: Lista = try? await API.get("/api/modelos/supertonic") { tamanoTotal = l.bytes }
    }

    func descargar() {
        guard !descargando else { return }
        descargando = true; progreso = 0; error = nil; estadoDescarga = "Conectando con tu servidor…"
        tareaDescarga = Task { await self.bajarTodo() }
    }

    func cancelar() { tareaDescarga?.cancel(); descargando = false }

    private func bajarTodo() async {
        defer { descargando = false }
        do {
            let l: Lista = try await API.get("/api/modelos/supertonic", tiempo: 30)
            guard l.disponible else { throw ErrorAPI(mensaje: "El servidor no tiene los modelos de voz", estado: 0) }
            tamanoTotal = l.bytes
            var hecho: Int64 = 0
            try FileManager.default.createDirectory(at: Self.carpeta.appendingPathComponent("onnx"), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: Self.carpeta.appendingPathComponent("voice_styles"), withIntermediateDirectories: true)
            for a in l.archivos {
                try Task.checkCancellation()
                let destino = Self.carpeta.appendingPathComponent(a.ruta)
                if let t = try? FileManager.default.attributesOfItem(atPath: destino.path)[.size] as? Int64, t == a.bytes {
                    hecho += a.bytes; progreso = Double(hecho) / Double(max(1, l.bytes)); continue
                }
                let r = try API.peticion("/api/modelos/supertonic/" + a.ruta, tiempo: 900)
                let base = hecho, total = l.bytes
                let aviso = AvanceDescarga { [weak self] escritos in
                    Task { @MainActor in
                        guard let self, self.descargando else { return }
                        self.progreso = Double(base + escritos) / Double(max(1, total))
                        self.estadoDescarga = "Descargando \(ByteCountFormatter.string(fromByteCount: base + escritos, countStyle: .file)) de \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))"
                    }
                }
                let (temporal, resp) = try await URLSession.shared.download(for: r, delegate: aviso)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw ErrorAPI(mensaje: "No se pudo bajar \(a.ruta)", estado: 0) }
                try? FileManager.default.removeItem(at: destino)
                try FileManager.default.moveItem(at: temporal, to: destino)
                // No se respalda en iCloud (se puede volver a bajar)
                var v = URLResourceValues(); v.isExcludedFromBackup = true
                var d = destino; try? d.setResourceValues(v)
                hecho += a.bytes
                progreso = Double(hecho) / Double(max(1, l.bytes))
            }
            instalada = Self.archivosCompletos()
            if instalada { activa = true; Avisos.compartido.mostrar("La voz de Nova ya funciona en tu iPhone") }
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch {
            self.error = "No se pudo descargar: " + error.localizedDescription + ". Toca «Descargar» para reintentar (sigue donde quedó)."
            Avisos.compartido.error(error)
        }
    }

    /// Avisa los bytes que van llegando de un archivo (para que la barra avance aunque el archivo sea grande).
    private final class AvanceDescarga: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let alAvanzar: (Int64) -> Void
        private var mirar: NSKeyValueObservation?
        private var ultimo: Int64 = -1
        init(_ f: @escaping (Int64) -> Void) { alAvanzar = f }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            mirar = task.observe(\.countOfBytesReceived, options: [.new]) { [weak self] t, _ in
                guard let self else { return }
                let n = t.countOfBytesReceived
                if n - self.ultimo >= 512_000 { self.ultimo = n; self.alAvanzar(n) }
            }
        }
    }

    func borrar() {
        motor = nil; estiloCargado = nil
        try? FileManager.default.removeItem(at: Self.carpeta)
        instalada = false
    }

    // MARK: Generar

    /// Audio WAV (16 bits) de la frase, generado en el iPhone. Corre fuera del hilo principal.
    func generar(_ texto: String) async throws -> Data {
        guard instalada else { throw ErrorAPI(mensaje: "Descarga primero la voz de Nova", estado: 0) }
        let carpeta = Self.carpeta.path
        let estiloId = estilo
        if motor == nil {
            motor = try await Task.detached(priority: .userInitiated) { try STTextToSpeech(dir: carpeta + "/onnx") }.value
        }
        if estiloCargado?.0 != estiloId {
            let st = try STLoadVoiceStyle(carpeta + "/voice_styles/\(estiloId).json")
            estiloCargado = (estiloId, st)
        }
        guard let m = motor, let st = estiloCargado?.1 else { throw ErrorAPI(mensaje: "La voz no está lista", estado: 0) }
        let limpio = Self.paraVoz(texto)
        let (wav, _) = try await Task.detached(priority: .userInitiated) { try m.call(limpio, "es", st, 8, speed: 0.95) }.value
        return Self.wav(wav, frecuencia: m.sampleRate)
    }

    /// Como en el servidor: sin paréntesis, «feat.» → «con», «x»/«&» → «y».
    static func paraVoz(_ t: String) -> String {
        var preparado = t.precomposedStringWithCanonicalMapping
        let correcciones = UserDefaults.standard.dictionary(forKey: "novaPronunciaciones") as? [String: String] ?? [:]
        for (palabra, sonido) in correcciones.sorted(by: { $0.key.count > $1.key.count }) where !palabra.isEmpty && !sonido.isEmpty {
            preparado = preparado.replacingOccurrences(of: "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: palabra) + "(?![\\p{L}\\p{N}])", with: NSRegularExpression.escapedTemplate(for: sonido), options: [.regularExpression, .caseInsensitive])
        }
        var s = preparado.replacingOccurrences(of: "\\s*[(\\[][^)\\]]*[)\\]]", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)\\s+(feat\\.?|ft\\.?|featuring)\\s+", with: " con ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s+[xX×]\\s+", with: " y ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s*&\\s*", with: " y ", options: .regularExpression)
        s = s.replacingOccurrences(of: "[\"«»“”*_#]", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\bDJ\\b", with: "di yey", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\bBPM\\b", with: "pulsos por minuto", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let u = s.last, !".!?".contains(u) { s += "." }
        return s
    }

    /// PCM flotante → WAV de 16 bits mono.
    static func wav(_ muestras: [Float], frecuencia: Int) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        let bytes = UInt32(muestras.count * 2)
        d.append("RIFF".data(using: .ascii)!); u32(36 + bytes); d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(UInt32(frecuencia)); u32(UInt32(frecuencia * 2)); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(bytes)
        var pcm = [Int16](repeating: 0, count: muestras.count)
        for i in 0..<muestras.count { pcm[i] = Int16(max(-1, min(1, muestras[i])) * 32767) }
        pcm.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }
}
