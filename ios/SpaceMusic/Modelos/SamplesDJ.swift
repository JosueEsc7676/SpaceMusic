import Accelerate
import Foundation

/// Un trozo de una canción que suena dentro de una transición. Solo se guarda qué trozo es y dónde suena: el audio
/// original nunca se toca. Las posiciones van en tiempos (beats) desde el inicio de la mezcla.
struct SampleDJ: Codable, Hashable, Identifiable {
    static let maximo = 32
    static let largos = [1, 2, 4, 8, 16]
    static let cortesPosibles = [0, 2, 4, 8]

    var id = SampleDJ.nuevoId()
    var cancion: Int
    var nombre: String
    /// Segundo de la canción donde empieza y tiempos que dura allí.
    var inicio: Double
    var beats: Int
    /// BPM de la canción de origen (para llevarlo al tempo de la mezcla).
    var bpm: Double
    /// Tiempo de la mezcla donde suena.
    var en: Double = 0
    var veces = 1
    var volumen = 0.9
    /// Semitonos.
    var tono = 0
    var reves = false
    /// Repite solo el principio, en pedacitos iguales (0 = entero).
    var cortes = 0
    var barrido = false
    var favorito = false
    var eco = false
    /// todo | voz | musica
    var parte = "todo"

    static func nuevoId() -> String { String(UUID().uuidString.prefix(8)) }

    init(cancion: Int, nombre: String, inicio: Double, beats: Int, bpm: Double, en: Double = 0) {
        self.cancion = cancion; self.nombre = nombre; self.inicio = inicio; self.beats = beats; self.bpm = bpm; self.en = en
    }

    enum CodingKeys: String, CodingKey { case id, cancion, nombre, inicio, beats, bpm, en, veces, volumen, tono, reves, cortes, eco, parte, barrido, favorito }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func n(_ k: CodingKeys, _ d: Double) -> Double { (try? c.decode(Double.self, forKey: k)) ?? d }
        id = (try? c.decode(String.self, forKey: .id)) ?? SampleDJ.nuevoId()
        cancion = try c.decode(Int.self, forKey: .cancion)
        nombre = (try? c.decode(String.self, forKey: .nombre)) ?? "Sample"
        inicio = max(0, n(.inicio, 0))
        beats = min(16, max(1, Int(n(.beats, 4))))
        bpm = min(300, max(30, n(.bpm, 120)))
        en = max(0, n(.en, 0))
        veces = min(32, max(1, Int(n(.veces, 1))))
        volumen = min(1.5, max(0, n(.volumen, 0.9)))
        tono = min(12, max(-12, Int(n(.tono, 0))))
        reves = (try? c.decode(Bool.self, forKey: .reves)) ?? false
        barrido = (try? c.decode(Bool.self, forKey: .barrido)) ?? false
        favorito = (try? c.decode(Bool.self, forKey: .favorito)) ?? false
        cortes = Self.cortesPosibles.contains(Int(n(.cortes, 0))) ? Int(n(.cortes, 0)) : 0
        eco = (try? c.decode(Bool.self, forKey: .eco)) ?? false
        let p = (try? c.decode(String.self, forKey: .parte)) ?? "todo"
        parte = ["todo", "voz", "musica"].contains(p) ? p : "todo"
    }

    /// Segundos que dura en su canción.
    var duracionOrigen: Double { Double(beats) * 60 / bpm }

    /// Tiempos que ocupa en la mezcla cada vez que suena. Si los tempos están muy lejos se usa el doble o la mitad,
    /// para no estirarlo hasta que suene raro.
    func ocupa(beat: Double) -> Double {
        let r = beat / (60 / bpm), b = Double(beats)
        return r > 1.5 ? b / 2 : r < 0.67 ? b * 2 : b
    }

    func fin(beat: Double) -> Double { en + ocupa(beat: beat) * Double(veces) }

    /// Diccionario para guardarlo en el servidor (sin los valores de siempre).
    var json: [String: Any] {
        var x: [String: Any] = ["id": id, "cancion": cancion, "nombre": nombre, "inicio": inicio, "beats": beats, "bpm": bpm, "en": en,
                                "veces": veces, "volumen": volumen]
        if tono != 0 { x["tono"] = tono }
        if reves { x["reves"] = true }
        if cortes != 0 { x["cortes"] = cortes }
        if eco { x["eco"] = true }
        if parte != "todo" { x["parte"] = parte }
        return x
    }

    /// Cuánto suman los samples en el segundo `s` (0 = ninguno), para dejarles sitio y que no sature.
    static func presencia(_ l: [SampleDJ], s: Double, beat: Double) -> Double {
        let b = s / max(0.05, beat)
        return l.reduce(0) { $0 + (b >= $1.en && b < $1.fin(beat: beat) ? $1.volumen * $1.volumen : 0) }.squareRoot()
    }
}

// MARK: - Ideas de samples

enum IdeasSamples {
    /// Los trozos con más fuerza de una canción, ajustados al compás.
    static func sugerencias(_ an: AnalisisMezcla, _ onda: OndaDetalle?, cancion: Int, titulo: String) -> [SampleDJ] {
        guard let comp = an.compases, comp.count >= 4, let bpm = an.bpm, bpm > 0 else { return [] }
        let dur = an.duracion ?? comp.last ?? 0
        let barra = 240 / bpm
        func media(_ a: Double, _ b: Double) -> (g: Double, m: Double, a: Double) {
            guard let onda else {
                let g = AutomixPlan.gravesEn(an, a, 1)
                return (g, g * 0.6, g * 0.5)
            }
            var r = (g: 0.0, m: 0.0, a: 0.0)
            let n = 8, paso = (b - a) / Double(n)
            for k in 0..<n {
                guard let v = onda.pico(a + Double(k) * paso, a + Double(k + 1) * paso) else { continue }
                r.g += v.graves / Double(n); r.m += v.medios / Double(n); r.a += v.agudos / Double(n)
            }
            return r
        }
        let datos = comp.map { (t: $0, v: media($0, $0 + barra)) }
        var usados: [Double] = []
        var r: [SampleDJ] = []
        func elegir(_ nombre: String, _ beats: Int, _ puntos: ((g: Double, m: Double, a: Double)) -> Double) {
            let compases = max(1, beats / 4)
            var mejor: (t: Double, p: Double)?
            for i in 0..<datos.count {
                let t = datos[i].t, fin = t + Double(beats) * 60 / bpm
                guard t >= 0, fin < dur - 0.5, i + compases <= datos.count else { continue }
                var p = 0.0
                for k in 0..<compases { p += puntos(datos[i + k].v) / Double(compases) }
                // Variedad: lejos de lo ya elegido y mejor al empezar una frase de cuatro compases
                if usados.contains(where: { abs($0 - t) < barra * 4 }) { p -= 0.6 }
                if i % 4 == 0 { p += 0.04 }
                if mejor == nil || p > mejor!.p { mejor = (t, p) }
            }
            guard let m = mejor else { return }
            usados.append(m.t)
            r.append(SampleDJ(cancion: cancion, nombre: "\(nombre) · \(titulo)", inicio: m.t, beats: beats, bpm: bpm))
        }
        elegir("Lo más fuerte", 8) { $0.g + $0.m + $0.a }
        elegir("Melodía", 8) { $0.m * 1.6 - $0.g * 0.6 }
        elegir("Batería", 4) { $0.g + $0.a * 1.2 - $0.m * 0.7 }
        elegir("Golpe", 1) { $0.g * 1.3 + $0.a }
        return r
    }

    /// Reparte trozos que combinan por la mezcla: adornos al principio, respuesta en medio y redoble antes de que la
    /// nueva tome el mando.
    static func sorpresa(_ a: [SampleDJ], _ b: [SampleDJ], tiempos: Int, azar: () -> Double = { .random(in: 0..<1) }) -> [SampleDJ] {
        let todos = a + b
        guard !todos.isEmpty, tiempos >= 4 else { return [] }
        func uno(_ l: [SampleDJ]) -> SampleDJ { let l = l.isEmpty ? todos : l; return l[min(l.count - 1, Int(azar() * Double(l.count)))] }
        func poner(_ s: SampleDJ, _ en: Int, _ beats: Int, _ cambio: (inout SampleDJ) -> Void = { _ in }) -> SampleDJ? {
            guard en >= 0, en < tiempos else { return nil }
            var x = s
            x.id = SampleDJ.nuevoId(); x.en = Double(en); x.beats = min(beats, max(1, tiempos - en)); x.volumen = 0.75
            if !SampleDJ.largos.contains(x.beats) { x.beats = SampleDJ.largos.last { $0 <= x.beats } ?? 1 }
            cambio(&x)
            return x
        }
        var r: [SampleDJ?] = []
        let cortos = todos.filter { $0.beats <= 4 }
        let golpe = uno(cortos), voz = uno(b), base = uno(a)
        // Adorno que se repite cada cuatro compases
        for en in stride(from: 12, to: tiempos - 4, by: 16) { r.append(poner(golpe, en, 4) { if azar() < 0.4 { $0.eco = true } }) }
        // Anticipo de la que entra y recuerdo de la que sale
        if tiempos >= 16 { r.append(poner(voz, tiempos / 4, 4) { $0.eco = azar() < 0.5 }) }
        if tiempos >= 32 { r.append(poner(base, tiempos * 5 / 8, 4) { $0.reves = azar() < 0.35; $0.volumen = 0.65 }) }
        // Redoble hacia la mitad, donde cambian los graves
        let medio = tiempos / 2
        if medio >= 4 {
            r.append(poner(golpe, medio - 4, 2) { $0.cortes = 4 })
            r.append(poner(golpe, medio - 2, 2) { $0.cortes = 8; $0.eco = true })
        } else { r.append(poner(golpe, 0, 2) { $0.cortes = 4 }) }
        return r.compactMap { $0 }
    }

    /// Un remix corto entre las dos: la mitad central de la mezcla se llena solo de samples.
    static func puente(_ a: [SampleDJ], _ b: [SampleDJ], tiempos: Int, beat: Double) -> [SampleDJ] {
        let la = a.filter { $0.beats >= 4 }, lb = b.filter { $0.beats >= 4 }
        guard let a1 = la.first ?? a.first, let b1 = lb.first ?? b.first, tiempos >= 4 else { return [] }
        let a2 = la.count > 2 ? la[2] : a1, b2 = lb.count > 1 ? lb[1] : b1
        let desde = tiempos / 4, hasta = tiempos - tiempos / 4
        var r: [SampleDJ] = []
        var en = desde, k = 0
        let orden = [a1, a2, b1, b2]
        while en < hasta {
            var x = orden[k % orden.count]
            x.id = SampleDJ.nuevoId(); x.en = Double(en); x.veces = 1; x.volumen = 1
            x.beats = min(4, SampleDJ.largos.last { $0 <= hasta - en } ?? 1)
            // Con los tempos muy lejos un trozo puede ocupar el doble o la mitad: se completa repitiéndolo
            let ocupa = x.ocupa(beat: beat)
            if ocupa < Double(x.beats) { x.veces = 2 }
            let paso = x.beats
            if ocupa > Double(x.beats) { x.beats = max(1, x.beats / 2) }
            if en + paso >= hasta { x.cortes = 4; x.eco = true }
            r.append(x)
            en += paso; k += 1
        }
        return Array(r.prefix(SampleDJ.maximo))
    }

    /// Fila de cada sample en el dibujo, para que no se tapen.
    static func filas(_ l: [SampleDJ], beat: Double, maximo: Int = 3) -> [String: Int] {
        var fin = Array(repeating: -1.0, count: maximo), r: [String: Int] = [:]
        for s in l.sorted(by: { $0.en < $1.en }) {
            let k = fin.firstIndex { $0 <= s.en + 0.001 } ?? (fin.indices.min { fin[$0] < fin[$1] } ?? 0)
            fin[k] = max(fin[k], s.fin(beat: beat)); r[s.id] = k
        }
        return r
    }
}

// MARK: - Audio (sin reproductor: se prueba con `swift test`)

enum AudioSamples {
    /// Cambia la duración a `salida` muestras sin cambiar el tono (WSOLA: une trozos donde las ondas coinciden).
    static func estirar(_ x: [[Float]], a salida: Int) -> [[Float]] {
        guard let n = x.first?.count, n > 0, salida > 0 else { return x.map { _ in [] } }
        let factor = Double(salida) / Double(n)
        if abs(factor - 1) < 0.002 || n < 4096 { return x.map { remuestrear($0, a: salida) } }
        let ventana = 2048, salto = ventana / 2, margen = 512
        var hann = [Float](repeating: 0, count: ventana)
        for i in 0..<ventana { hann[i] = Float(0.5 - 0.5 * cos(2 * Double.pi * (Double(i) + 0.5) / Double(ventana))) }
        // Con silencio alrededor, las ventanas pueden salirse por los bordes
        let borde = ventana + margen
        let ceros = [Float](repeating: 0, count: borde)
        let canales = x.map { ceros + $0 + ceros + ceros }
        var mono = canales[0]
        for c in canales.dropFirst() { for i in 0..<mono.count { mono[i] += c[i] } }
        var r = x.map { _ in [Float](repeating: 0, count: salida + ventana) }
        var peso = [Float](repeating: 0, count: salida + ventana)
        var previa: Int?
        var parecido = [Float](repeating: 0, count: 2 * margen + 1)
        var o = 0
        while o < salida {
            var p = borde + Int((Double(o) / factor).rounded())
            if let q = previa {
                // Lo que seguiría de forma natural al trozo anterior; se busca dónde se parece más cerca del punto ideal
                let natural = q + salto
                let desde = max(0, p - margen)
                let cuantos = min(parecido.count, mono.count - salto - desde)
                if natural + salto <= mono.count, cuantos > 1 {
                    mono.withUnsafeBufferPointer { m in
                        vDSP_conv(m.baseAddress! + desde, 1, m.baseAddress! + natural, 1, &parecido, 1, vDSP_Length(cuantos), vDSP_Length(salto))
                        var energia: Float = 0
                        vDSP_svesq(m.baseAddress! + desde, 1, &energia, vDSP_Length(salto))
                        var mejor = -Float.greatestFiniteMagnitude, cual = p - desde
                        for k in 0..<cuantos {
                            let v = parecido[k] / max(1e-6, energia).squareRoot()
                            if v > mejor + 1e-7 { mejor = v; cual = k }
                            let sale = m[desde + k], entra = m[min(m.count - 1, desde + k + salto)]
                            energia += entra * entra - sale * sale
                        }
                        if mejor > 1e-6 { p = desde + cual }
                    }
                }
            }
            p = min(p, mono.count - ventana)
            for c in 0..<canales.count {
                canales[c].withUnsafeBufferPointer { e in
                    r[c].withUnsafeMutableBufferPointer { s in
                        vDSP_vma(e.baseAddress! + p, 1, hann, 1, s.baseAddress! + o, 1, s.baseAddress! + o, 1, vDSP_Length(ventana))
                    }
                }
            }
            for i in 0..<ventana { peso[o + i] += hann[i] }
            previa = p
            o += salto
        }
        return r.map { c in (0..<salida).map { c[$0] / max(1e-7, peso[$0]) } }
    }

    /// Cambia el número de muestras (y con ellas el tono) con interpolación cúbica.
    static func remuestrear(_ x: [Float], a m: Int) -> [Float] {
        let n = x.count
        guard n > 0, m > 0 else { return [] }
        if n == m { return x }
        let paso = Double(n) / Double(m)
        func v(_ i: Int) -> Float { x[min(n - 1, max(0, i))] }
        return (0..<m).map { k in
            let p = Double(k) * paso, i = Int(p), f = Float(p - Double(i))
            let a = v(i - 1), b = v(i), c = v(i + 1), d = v(i + 2)
            return b + 0.5 * f * (c - a + f * (2 * a - 5 * b + 4 * c - d + f * (3 * (b - c) + d - a)))
        }
    }

    /// El sample listo para sonar una vez: al tempo de la mezcla, con su tono y sus efectos (sin repeticiones ni eco).
    static func pieza(_ fuente: [[Float]], _ s: SampleDJ, beat: Double, muestreo: Double) -> [[Float]] {
        let m = max(64, Int((s.ocupa(beat: beat) * beat * muestreo).rounded()))
        let tono = pow(2, Double(s.tono) / 12)
        var y = estirar(fuente, a: max(64, Int((Double(m) * tono).rounded())))
        if s.tono != 0 { y = y.map { remuestrear($0, a: m) } }
        if s.reves { y = y.map { $0.reversed() } }
        if s.cortes > 1 {
            let largo = m / s.cortes
            y = y.map { c in
                let t = bordes(Array(c.prefix(largo)), muestreo: muestreo)
                var r = [Float](repeating: 0, count: m)
                for k in 0..<s.cortes { for i in 0..<t.count where k * m / s.cortes + i < m { r[k * m / s.cortes + i] = t[i] } }
                return r
            }
        }
        if s.barrido {
            for canal in y.indices {
                var z: Float = 0
                y[canal].withUnsafeMutableBufferPointer { datos in
                    for i in datos.indices {
                        let hz = 180 * pow(80.0, Double(i) / Double(m))
                        z += Float(1 - exp(-2 * .pi * hz / muestreo)) * (datos[i] - z)
                        datos[i] = z
                    }
                }
            }
        }
        return y.map { bordes($0, muestreo: muestreo) }
    }

    /// Entrada y salida de unos milisegundos, para que no chasquee.
    static func bordes(_ x: [Float], muestreo: Double) -> [Float] {
        var y = x
        let a = min(x.count / 4, Int(0.002 * muestreo)), b = min(x.count / 4, Int(0.006 * muestreo))
        for i in 0..<a { y[i] *= Float(i) / Float(a) }
        for i in 0..<b { y[y.count - 1 - i] *= Float(i) / Float(b) }
        return y
    }

    /// Segundos que pueden seguir sonando los ecos después de la mezcla.
    static let cola = 2.5

    /// Todos los samples de una mezcla en una sola pista del largo de la mezcla (más la cola de los ecos).
    static func capa(_ l: [(sample: SampleDJ, audio: [[Float]])], largo: Double, beat: Double, muestreo: Double) -> [[Float]] {
        let fin = Int(largo * muestreo), total = fin + Int(cola * muestreo)
        guard fin > 0 else { return [[], []] }
        var r = [[Float]](repeating: [Float](repeating: 0, count: total), count: 2)
        let apagado = Int(0.012 * muestreo)
        for (s, audio) in l {
            guard let n = audio.first?.count, n > 0 else { continue }
            let g = Float(s.volumen), paso = s.ocupa(beat: beat) * beat * muestreo, base = s.en * beat * muestreo
            let retardo = Int(beat * 0.75 * muestreo)
            for c in 0..<2 {
                let x = audio[min(c, audio.count - 1)]
                // Primero en seco (cortado al final de la mezcla) y luego sus ecos
                var seco: [(desde: Int, hasta: Int)] = []
                for k in 0..<s.veces {
                    let o = Int((base + Double(k) * paso).rounded())
                    if o >= fin { break }
                    let hasta = min(fin, o + n)
                    for i in o..<hasta {
                        let queda = fin - i
                        let f = o + n > fin && queda < apagado ? Float(queda) / Float(apagado) : 1
                        r[c][i] += x[i - o] * g * f
                    }
                    seco.append((o, hasta))
                }
                // El eco repite solo la última vez, cada vez más bajo
                if s.eco, let u = seco.last {
                    var w: Float = 0.5
                    for e in 1...6 {
                        let d = u.desde + retardo * e
                        if d >= total { break }
                        for i in 0..<min(u.hasta - u.desde, total - d) {
                            let queda = total - (d + i)
                            let f = queda < apagado * 8 ? Float(queda) / Float(apagado * 8) : 1
                            r[c][d + i] += x[i] * g * w * f
                        }
                        w *= 0.5
                    }
                }
            }
        }
        // Tope suave: hasta 0,8 no cambia nada y nunca pasa de 1
        for c in 0..<2 {
            for i in 0..<total {
                let v = abs(r[c][i])
                if v > 0.8 { r[c][i] = (r[c][i] < 0 ? -1 : 1) * (0.8 + 0.2 * tanh((v - 0.8) / 0.2)) }
            }
        }
        return r
    }

    /// Retraso (en muestras) de `y` respecto de `x`, para alinear lo que sale de un procesador de audio.
    static func retraso(_ x: [Float], _ y: [Float], maximo: Int) -> Int {
        let n = min(x.count, y.count) - maximo
        guard n > 256, maximo > 0 else { return 0 }
        var r = [Float](repeating: 0, count: maximo + 1)
        vDSP_conv(y, 1, x, 1, &r, 1, vDSP_Length(maximo + 1), vDSP_Length(min(n, 60_000)))
        var v: Float = 0, i: vDSP_Length = 0
        vDSP_maxvi(r, 1, &v, &i, vDSP_Length(maximo + 1))
        return v > 0 ? Int(i) : 0
    }

    static func rms(_ x: [Float]) -> Float {
        var r: Float = 0
        if !x.isEmpty { vDSP_rmsqv(x, 1, &r, vDSP_Length(x.count)) }
        return r
    }
}

/// Samples guardados con nombre («Mis samples»). Viven en el iPhone y sirven en cualquier playlist.
enum MisSamples {
    private static let clave = "mixMisSamplesV1"
    static let maximo = 60

    static func cargar() -> [SampleDJ] {
        guard let d = UserDefaults.standard.data(forKey: clave) else { return [] }
        return (try? JSONDecoder().decode([SampleDJ].self, from: d)) ?? []
    }

    static func guardar(_ l: [SampleDJ]) {
        if let d = try? JSONEncoder().encode(Array(l.suffix(maximo))) { UserDefaults.standard.set(d, forKey: clave) }
    }
}
