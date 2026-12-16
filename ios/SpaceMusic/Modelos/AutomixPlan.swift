import Foundation

/// Análisis de una canción para el Automix (GET /api/canciones/{id}/mezcla y /api/mezcla/lote), como en la web.
struct AnalisisMezcla: Decodable, Hashable {
    let valido: Bool?
    let duracion: Double?
    let bpm: Double?
    let periodo: Double?
    let entrada: Double?
    let salida: Double?
    let camelot: String?
    let tonalidad: String?
    let energia: Double?
    let introCompases: Int?
    let largoSalida: Int?
    let compases: [Double]?
    let graves: [Double]?
    let onda: [Double]?
    let preparando: Bool?
    let disponible: Bool?

    var esValido: Bool { valido == true && (bpm ?? 0) > 0 && (periodo ?? 0) > 0 }
}

/// Transición elegida en el mezclador (por par de canciones de una playlist).
struct TransicionMezcla: Codable, Hashable {
    var estilo: String?
    var compases: Int?
    var salida: Double?
    var entrada: Double?
    var tempo: Bool?
    // Solo con estilo «personalizada» (editor del iPhone)
    var volumen: String?
    var ecualizador: String?
    var filtro: String?
    var efecto: String?
    var bucle: Int?
    /// Trozos de canciones que suenan durante la mezcla (con cualquier estilo).
    var samples: [SampleDJ]?
    var vacia: Bool {
        (estilo == nil || estilo == "auto") && compases == nil && salida == nil && entrada == nil && tempo == nil && (samples ?? []).isEmpty
    }

    /// Las piezas con que suena: las elegidas a mano o las equivalentes al estilo.
    func piezas(estiloReal: String) -> PiezasDJ {
        guard estilo == TransicionDJ.personalizada else { return TransicionDJ.piezas(de: estiloReal) }
        return PiezasDJ(volumen: volumen ?? "cruzado", ecualizador: ecualizador ?? "ninguno", filtro: filtro ?? "ninguno",
                        efecto: efecto ?? "ninguno", bucle: bucle ?? 0)
    }

    mutating func personalizar(_ p: PiezasDJ) {
        estilo = TransicionDJ.personalizada
        volumen = p.volumen
        ecualizador = p.ecualizador == "ninguno" ? nil : p.ecualizador
        filtro = p.filtro == "ninguno" ? nil : p.filtro
        efecto = p.efecto == "ninguno" ? nil : p.efecto
        bucle = p.bucle == 0 ? nil : p.bucle
    }

    /// Pasa a un estilo de un toque (los puntos de mezcla y la duración elegidos se conservan).
    mutating func usar(_ nuevo: String) {
        estilo = nuevo
        volumen = nil; ecualizador = nil; filtro = nil; efecto = nil; bucle = nil
        if nuevo == "auto" { compases = nil }
    }
}

/// Cómo pasar de una canción a otra (mismas reglas que automix-plan.js de la web).
enum AutomixPlan {
    struct Estilo: Identifiable { let id: String; let nombre: String; let desc: String }
    static let estilos: [Estilo] = [
        .init(id: "auto", nombre: "Automático", desc: "Elige la mejor según tempo, tonalidad y graves"),
        .init(id: "mezcla", nombre: "Mezcla", desc: "Entra sin graves y en el compás central se intercambian el bajo y el bombo"),
        .init(id: "filtro", nombre: "Filtro", desc: "La que sale se apaga con un filtro; la nueva se abre desde los agudos"),
        .init(id: "subida", nombre: "Subida", desc: "La que sale sube de tensión con un filtro y la nueva cae en el tiempo fuerte"),
        .init(id: "eco", nombre: "Eco", desc: "La que sale termina en eco al ritmo y la nueva entra en el compás"),
        .init(id: "fundido", nombre: "Fundido", desc: "Una baja mientras la otra sube"),
        .init(id: "corte", nombre: "Corte", desc: "Cambio seco en el tiempo fuerte"),
    ]
    static func nombre(_ id: String) -> String {
        id == TransicionDJ.personalizada ? "Personalizada" : estilos.first { $0.id == id }?.nombre ?? id
    }

    struct Plan {
        var estilo: String
        var compases: Int
        var salida: Double
        var entrada: Double
        /// Velocidad a la que debe ir la que sale para tener el BPM de la nueva (1 = sin cambio).
        var ritmo: Double
        /// Duración de un compás (segundos reales) durante la mezcla.
        var barra: Double
        var tempoOk: Bool
        var tono: Double
        var auto: Bool
        /// Corrección de volumen para que las dos canciones se sientan parejas (1 = sin cambio).
        var nivelA: Double = 1
        var nivelB: Double = 1
        var piezas = PiezasDJ()
        var samples: [SampleDJ] = []
        var separarGraves = false
        /// Segundos reales que dura la mezcla.
        var largo: Double { Double(compases) * barra }
        var anticipacion: Double {
            max(ritmo != 1 ? 8 * barra * ritmo : 0, estilo == "subida" ? largo * ritmo : 0)
        }
        var precarga: Double { max(0, salida - anticipacion - (samples.isEmpty ? 25 : 100)) }
    }

    static func ritmoEntre(_ a: AnalisisMezcla, _ b: AnalisisMezcla) -> Double? {
        guard let x = a.bpm, let y = b.bpm, x > 0, y > 0 else { return nil }
        var r = y / x
        if r > 1.6 { r /= 2 } else if r < 0.62 { r *= 2 }
        return r
    }

    /// Niveles para acercar el volumen de las dos canciones (máximo ±3 dB) sin que una tape a la otra.
    /// La energía del análisis es el RMS medio; si falta o es casi cero, no se toca nada.
    static func niveles(_ a: Double?, _ b: Double?) -> (a: Double, b: Double) {
        guard let a, let b, a > 0.01, b > 0.01 else { return (1, 1) }
        let objetivo = (a + b) / 2
        func factor(_ e: Double) -> Double { min(1.15, max(0.75, sqrt(objetivo / e))) }
        return (factor(a), factor(b))
    }

    /// Nivel de cada canción en el punto `k` (0 a 1) de la mezcla, sin escalones: la que sale llega a su nivel durante
    /// el primer 30 % y la que entra vuelve a su volumen normal al final.
    static func nivelesEn(_ p: Plan, k: Double) -> (a: Double, b: Double) {
        let k = min(1, max(0, k)), x = min(1, k / 0.3)
        return (1 + (p.nivelA - 1) * x * x * (3 - 2 * x), 1 + (p.nivelB - 1) * (1 - k))
    }

    /// Acerca el margen de volumen a su objetivo poco a poco (3 dB tardan cerca de un segundo): en un cambio brusco
    /// de canción casi no se mueve y en una mezcla larga no se nota cuándo baja.
    static func suavizarMargen(_ actual: Float, hacia objetivo: Float, segundos: Double) -> Float {
        let paso = Float(max(0, segundos) * 0.3)
        return actual + min(paso, max(-paso, objetivo - actual))
    }

    static func compatCamelot(_ a: String?, _ b: String?) -> Double {
        func partes(_ s: String?) -> (Int, Character)? {
            guard let s, let l = s.last, l == "A" || l == "B", let n = Int(s.dropLast()) else { return nil }
            return (n, l)
        }
        guard let p1 = partes(a), let p2 = partes(b) else { return 0.5 }
        let d0 = abs(p1.0 - p2.0), dif = min(d0, 12 - d0)
        if p1.1 == p2.1 && dif == 0 { return 1 }
        if p1.1 == p2.1 && dif == 1 { return 0.9 }
        if p1.1 != p2.1 && dif == 0 { return 0.85 }
        if p1.1 == p2.1 && dif == 2 { return 0.6 }
        return 0.2
    }

    static func gravesEn(_ an: AnalisisMezcla, _ t: Double, _ n: Int = 8) -> Double {
        guard let comp = an.compases, let g = an.graves, !comp.isEmpty, !g.isEmpty else { return 0.5 }
        let i = comp.firstIndex { $0 >= t - 0.05 } ?? (comp.count - 1)
        let trozo = g[min(i, g.count - 1)..<min(g.count, i + n)]
        return trozo.isEmpty ? 0.5 : trozo.reduce(0, +) / Double(trozo.count)
    }

    static func alCompas(_ an: AnalisisMezcla, _ t: Double) -> Double {
        guard let comp = an.compases, !comp.isEmpty else { return t }
        return comp.min { abs($0 - t) < abs($1 - t) } ?? t
    }

    /// Los tiempos (beats) entre dos segundos de la canción; `fuerte` es el primero de cada compás.
    static func tiempos(_ an: AnalisisMezcla, _ desde: Double, _ hasta: Double) -> [(t: Double, fuerte: Bool)] {
        guard let comp = an.compases, comp.count > 1 else { return [] }
        var r: [(t: Double, fuerte: Bool)] = []
        for i in 0..<comp.count {
            let sig = i + 1 < comp.count ? comp[i + 1] : comp[i] + (an.periodo ?? 0.5) * 4
            if sig < desde || comp[i] > hasta { continue }
            for k in 0..<4 {
                let t = comp[i] + (sig - comp[i]) * Double(k) / 4
                if t >= desde && t <= hasta { r.append((t, k == 0)) }
            }
        }
        return r
    }

    /// El tiempo (beat) más cercano a t.
    static func alTiempo(_ an: AnalisisMezcla, _ t: Double) -> Double {
        let p = (an.periodo ?? 0.5) * 4
        return tiempos(an, t - p, t + p).min { abs($0.t - t) < abs($1.t - t) }?.t ?? t
    }

    /// El compás que empieza en t o justo antes.
    static func compasAntes(_ an: AnalisisMezcla, _ t: Double) -> Double {
        guard let comp = an.compases, let primero = comp.first else { return t }
        return comp.last { $0 <= t + 0.05 } ?? primero
    }

    /// Como un DJ: en automático las dos conviven 16–32 compases; si no cabe, la salida se adelanta a un compás
    /// (en vez de acortar la mezcla) y nunca se usa un corte o eco corto.
    static func planear(_ A: AnalisisMezcla, _ B: AnalisisMezcla, _ o: TransicionMezcla = .init(), duracionA: Double? = nil) -> Plan {
        let durA = duracionA ?? A.duracion ?? 0
        let r = ritmoEntre(A, B)
        let tempoOk = r.map { abs($0 - 1) <= 0.08 } ?? false
        let ritmo = tempoOk && o.tempo != false ? (r ?? 1) : 1
        var salida = o.salida ?? A.salida ?? max(0, durA - 20)
        var entrada = o.entrada ?? B.entrada ?? 0
        let barraA = (A.periodo ?? 0.5) * 4
        let tono = compatCamelot(A.camelot, B.camelot)
        var estilo = (o.estilo == nil || o.estilo == "auto") ? nil : o.estilo
        let auto = estilo == nil
        if estilo == nil {
            let gA = gravesEn(A, salida), gB = gravesEn(B, entrada)
            if tempoOk && gA > 0.25 && gB > 0.25 { estilo = tono >= 0.6 ? "mezcla" : "filtro" }
            else if tempoOk { estilo = "mezcla" }
            else { estilo = "fundido" }
        }
        let e = estilo ?? "fundido"
        let base = ["mezcla": 16, "filtro": 16, "subida": 8, "eco": 4, "fundido": 8, "corte": 1][e] ?? 8
        var compases = o.compases ?? base
        if o.compases == nil {
            if e == "mezcla" && (B.introCompases ?? 0) >= 16 && (A.largoSalida ?? 0) >= 16 { compases = 32 }
            if e == "fundido" { compases = max(4, Int((16 / barraA).rounded())) }
        }
        let libre = e == TransicionDJ.personalizada
        if e == "mezcla" || e == "filtro" || e == "fundido" || libre {
            let fin = durA - 0.5
            if o.salida == nil && fin - salida < Double(compases) * barraA {
                salida = max(compasAntes(A, fin - Double(compases) * barraA), alCompas(A, durA * 0.55))
            }
            let quedan = Int((fin - salida) / barraA)
            compases = max(libre ? 1 : 4, min(compases, quedan))
        }
        if auto {
            // La primera entrada del análisis es el ancla de frase. Nunca cambiar un punto manual.
            if o.entrada == nil, let comp = B.compases, !comp.isEmpty {
                let cercana = alCompas(B, entrada)
                if abs(cercana - entrada) < 0.3 { entrada = cercana }
            }
            if o.salida == nil, let comp = A.compases, !comp.isEmpty {
                let ancla = comp.firstIndex { $0 >= (A.entrada ?? 0) - 0.05 } ?? 0
                let limite = durA - 0.5 - Double(compases) * barraA
                for n in [16, 8] {
                    let candidatos = stride(from: ancla, to: comp.count, by: n).map { comp[$0] }
                    if let punto = candidatos.last(where: { $0 <= limite && $0 <= salida + barraA && $0 >= durA * 0.55 }),
                       abs(punto - salida) <= barraA * (n == 16 ? 3 : 8) {
                        salida = punto
                        break
                    }
                }
            }
        }
        let separar = auto && gravesEn(A, salida) > 0.55 && gravesEn(B, entrada) > 0.55
        let (nivelA, nivelB) = niveles(A.energia, B.energia)
        // Los samples se quitaron de la app: las mezclas que los tenían suenan sin ellos (se conservan guardados).
        let samples: [SampleDJ] = []
        var piezas = o.piezas(estiloReal: e)
        // El puente solo tiene sentido con samples: sin ellos quedaría en silencio
        if piezas.volumen == TransicionDJ.puente, samples.isEmpty { piezas.volumen = "cruzado" }
        return Plan(estilo: e, compases: compases, salida: salida, entrada: entrada, ritmo: ritmo, barra: barraA / ritmo,
                    tempoOk: tempoOk, tono: tono, auto: auto, nivelA: nivelA, nivelB: nivelB, piezas: piezas, samples: samples, separarGraves: separar)
    }

    /// Por qué suena así esta transición, en palabras (para mostrarlo en el editor).
    static func explicacion(_ A: AnalisisMezcla, _ B: AnalisisMezcla, _ p: Plan) -> String {
        let x = Int((A.bpm ?? 0).rounded()), y = Int((B.bpm ?? 0).rounded())
        var partes: [String] = []
        if p.tempoOk {
            partes.append(abs(p.ritmo - 1) < 0.002 ? "mismo tempo (\(y) bpm)" : "de \(x) a \(y) bpm sin cambiar el tono")
        } else {
            partes.append("tempos distintos (\(x) y \(y) bpm)")
        }
        partes.append(p.tono >= 0.85 ? "tonos compatibles" : p.tono >= 0.6 ? "tonos vecinos" : "tonos distintos")
        if let ea = A.energia, let eb = B.energia, abs(ea - eb) >= 0.2 {
            partes.append(ea > eb ? "la que entra es más suave" : "la que entra tiene más energía")
        }
        if p.auto { partes.append("elegida sola") }
        return partes.joined(separator: " · ")
    }
}
