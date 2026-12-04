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
    var vacia: Bool { (estilo == nil || estilo == "auto") && compases == nil && salida == nil && entrada == nil && tempo == nil }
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
    static func nombre(_ id: String) -> String { estilos.first { $0.id == id }?.nombre ?? id }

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

    static func planear(_ A: AnalisisMezcla, _ B: AnalisisMezcla, _ o: TransicionMezcla = .init(), duracionA: Double? = nil) -> Plan {
        let durA = duracionA ?? A.duracion ?? 0
        let r = ritmoEntre(A, B)
        let tempoOk = r.map { abs($0 - 1) <= 0.08 } ?? false
        let ritmo = tempoOk && o.tempo != false ? (r ?? 1) : 1
        let salida = o.salida ?? A.salida ?? max(0, durA - 10)
        let entrada = o.entrada ?? B.entrada ?? 0
        let barraA = (A.periodo ?? 0.5) * 4
        let tono = compatCamelot(A.camelot, B.camelot)
        var estilo = (o.estilo == nil || o.estilo == "auto") ? nil : o.estilo
        let auto = estilo == nil
        if estilo == nil {
            let gA = gravesEn(A, salida), gB = gravesEn(B, entrada)
            if tempoOk && gA > 0.3 && gB > 0.3 { estilo = tono >= 0.6 ? "mezcla" : "filtro" }
            else if tempoOk { estilo = "fundido" }
            else if gA > 0.45 { estilo = "eco" }
            else { estilo = "fundido" }
        }
        let e = estilo ?? "fundido"
        let base = ["mezcla": 16, "filtro": 8, "subida": 8, "eco": 4, "fundido": 8, "corte": 1][e] ?? 8
        var compases = o.compases ?? base
        if o.compases == nil && e == "mezcla" && (B.introCompases ?? 8) < 4 { compases = 8 }
        if e == "mezcla" || e == "filtro" || e == "fundido" {
            let quedan = Int((durA - salida) / barraA)
            compases = max(2, min(compases, quedan))
        }
        return Plan(estilo: e, compases: compases, salida: salida, entrada: entrada, ritmo: ritmo, barra: barraA / ritmo,
                    tempoOk: tempoOk, tono: tono, auto: auto)
    }
}
