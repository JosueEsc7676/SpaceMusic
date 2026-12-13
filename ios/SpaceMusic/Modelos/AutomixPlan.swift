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
    var vacia: Bool { (estilo == nil || estilo == "auto") && compases == nil && salida == nil && entrada == nil && tempo == nil }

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
        var piezas = PiezasDJ()
        /// Segundos reales que dura la mezcla.
        var largo: Double { Double(compases) * barra }
    }

    static func ritmoEntre(_ a: AnalisisMezcla, _ b: AnalisisMezcla) -> Double? {
        guard let x = a.bpm, let y = b.bpm, x > 0, y > 0 else { return nil }
        var r = y / x
        if r > 1.6 { r /= 2 } else if r < 0.62 { r *= 2 }
        return r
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
        let entrada = o.entrada ?? B.entrada ?? 0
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
        return Plan(estilo: e, compases: compases, salida: salida, entrada: entrada, ritmo: ritmo, barra: barraA / ritmo,
                    tempoOk: tempoOk, tono: tono, auto: auto, piezas: o.piezas(estiloReal: e))
    }
}
