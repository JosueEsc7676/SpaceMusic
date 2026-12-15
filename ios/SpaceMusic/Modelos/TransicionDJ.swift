import Foundation

/// Lo que hace el «plato» de una canción en un instante (lo aplica el hilo de audio, ver ProcesadorAudio).
struct ValoresDJ: Equatable {
    var textura = TexturaDJ.normal
    var intensidad: Float = 0
    var resonancia: Float = 0.7071
    var ganancia: Float = 1
    /// Graves (180 Hz), medios (1 kHz) y agudos (3,5 kHz) en dB.
    var graves: Float = 0
    var medios: Float = 0
    var agudos: Float = 0
    var pasaAltos: Float = 20
    var pasaBajos: Float = 20_000
    var envio: Float = 0
    var retro: Float = 0
    var retardo: Float = 0.375
    /// Cuánto entra a la reverberación (0 a 1); la cola sigue sonando aunque la canción ya no.
    var reverberacion: Float = 0
}

/// Piezas de una transición «Personalizada»: cada una se elige por separado en el editor.
struct PiezasDJ: Codable, Hashable {
    var volumen = "cruzado"
    var ecualizador = "ninguno"
    var filtro = "ninguno"
    var efecto = "ninguno"
    /// Tiempos (beats) que repite la que sale; 0 = sin bucle.
    var bucle = 0
}

enum PiezaDJ: String, CaseIterable, Identifiable {
    case volumen, ecualizador, filtro, efecto, bucle
    var id: String { rawValue }

    struct Opcion: Identifiable, Equatable { let id: String; let nombre: String; let desc: String }

    var nombre: String {
        switch self {
        case .volumen: "Volumen"
        case .ecualizador: "Ecualizador"
        case .filtro: "Filtro"
        case .efecto: "Efectos"
        case .bucle: "Bucles"
        }
    }

    var opciones: [Opcion] {
        switch self {
        case .volumen: [
            .init(id: "superposicion", nombre: "Superposición", desc: "Las dos suenan completas a la vez"),
            .init(id: "cruzado", nombre: "Fundido cruzado", desc: "Una baja mientras la otra sube"),
            .init(id: "suave", nombre: "Relevo suave", desc: "Sube la nueva y, en la mitad, se va la otra"),
            .init(id: "entrada", nombre: "Entrada gradual", desc: "La nueva sube poco a poco bajo la que sale"),
            .init(id: "salida", nombre: "Salida gradual", desc: "La nueva entra completa y la otra se apaga"),
            .init(id: "corte", nombre: "Corte", desc: "Cambio seco en la mitad de la mezcla"),
            .init(id: TransicionDJ.puente, nombre: "Puente", desc: "Entre una y otra suenan solo tus samples")]
        case .ecualizador: [
            .init(id: "ninguno", nombre: "Ninguno", desc: "Sin cambios de tono"),
            .init(id: "graves", nombre: "Cambio de graves", desc: "El bajo y el bombo pasan de una a otra en la mitad"),
            .init(id: "medios", nombre: "Cambio de medios", desc: "Las voces no se pisan: ceden su lugar en la mitad"),
            .init(id: "agudos", nombre: "Cambio de agudos", desc: "Platillos y brillo pasan de una a otra"),
            .init(id: "completo", nombre: "Las tres bandas", desc: "Primero agudos, luego medios y al final graves")]
        case .filtro: [
            .init(id: "ninguno", nombre: "Ninguno", desc: "Sin filtro"),
            .init(id: "apagar", nombre: "Apagar la que sale", desc: "Se va oscureciendo hasta perderse"),
            .init(id: "abrir", nombre: "Abrir la que entra", desc: "Empieza solo con agudos y se abre"),
            .init(id: "cruce", nombre: "Cruce", desc: "Una se cierra mientras la otra se abre"),
            .init(id: "subida", nombre: "Subida", desc: "La que sale se queda sin graves y crea tensión")]
        case .efecto: [
            .init(id: "ninguno", nombre: "Ninguno", desc: "Sin efectos"),
            .init(id: "freno", nombre: "Freno de vinilo", desc: "El último golpe pierde velocidad"),
            .init(id: "giro", nombre: "Giro atrás", desc: "Devuelve el último golpe"),
            .init(id: "barrido", nombre: "Barrido", desc: "Resalta el borde del filtro al abrirlo"),
            .init(id: "flanger", nombre: "Flanger", desc: "Ondulaciones al compás"),
            .init(id: "ruido", nombre: "Subida", desc: "Ruido blanco que crece hasta el relevo"),
            .init(id: "pulsos", nombre: "Cortes", desc: "Pulsos de medio tiempo"),
            .init(id: "estela", nombre: "Eco suave", desc: "El eco se apaga al entrar la nueva"),
            .init(id: "eco", nombre: "Eco", desc: "La que sale termina en eco, a ritmo"),
            .init(id: "ecoCorto", nombre: "Eco corto", desc: "Repeticiones rápidas y breves"),
            .init(id: "ecoLargo", nombre: "Eco largo", desc: "Una repetición por tiempo, tarda en irse"),
            .init(id: "reverberacion", nombre: "Reverberación", desc: "La que sale se aleja como en una sala grande")]
        case .bucle: [
            .init(id: "0", nombre: "Ninguno", desc: "La que sale sigue normal"),
            .init(id: "1", nombre: "Bucle de 1 beat", desc: "Repite un solo golpe"),
            .init(id: "2", nombre: "Bucle de 2 beats", desc: "Repite medio compás"),
            .init(id: "4", nombre: "Bucle de 4 beats", desc: "Repite 1 compás"),
            .init(id: "8", nombre: "Bucle de 8 beats", desc: "Repite 2 compases"),
            .init(id: "16", nombre: "Bucle de 16 beats", desc: "Repite 4 compases")]
        }
    }

    func valor(_ p: PiezasDJ) -> String {
        switch self {
        case .volumen: p.volumen
        case .ecualizador: p.ecualizador
        case .filtro: p.filtro
        case .efecto: p.efecto
        case .bucle: "\(p.bucle)"
        }
    }

    func poner(_ v: String, en p: inout PiezasDJ) {
        switch self {
        case .volumen: p.volumen = v
        case .ecualizador: p.ecualizador = v
        case .filtro: p.filtro = v
        case .efecto: p.efecto = v
        case .bucle: p.bucle = Int(v) ?? 0
        }
    }

    func nombreValor(_ p: PiezasDJ) -> String { opciones.first { $0.id == valor(p) }?.nombre ?? "Ninguno" }
}

extension PiezasDJ {
    /// Combinación al azar pero siempre válida, para el botón «Sorpréndeme».
    static func aleatoria() -> PiezasDJ {
        var p = PiezasDJ()
        p.volumen = PiezaDJ.volumen.opciones.map(\.id).filter { $0 != TransicionDJ.puente }.randomElement() ?? "cruzado"
        p.ecualizador = ["ninguno", "graves", "medios", "agudos", "completo"].randomElement() ?? "ninguno"
        p.filtro = ["ninguno", "ninguno", "apagar", "abrir", "cruce", "subida"].randomElement() ?? "ninguno"
        p.efecto = ["ninguno", "ninguno", "ninguno", "eco", "ecoCorto", "ecoLargo", "reverberacion"].randomElement() ?? "ninguno"
        p.bucle = [0, 0, 0, 0, 1, 2, 4, 8].randomElement() ?? 0
        return p
    }
}

/// Estilo guardado a mano en el editor («Mis estilos»). Vive en el iPhone, no en el servidor.
struct EstiloPropio: Codable, Identifiable, Hashable {
    var id = UUID()
    var nombre: String
    var piezas: PiezasDJ

    private static let clave = "mixEstilosPropiosV1"

    static func cargar() -> [EstiloPropio] {
        guard let datos = UserDefaults.standard.data(forKey: clave),
              let lista = try? JSONDecoder().decode([EstiloPropio].self, from: datos) else { return [] }
        return lista
    }

    static func guardar(_ lista: [EstiloPropio]) {
        if let datos = try? JSONEncoder().encode(lista) { UserDefaults.standard.set(datos, forKey: clave) }
    }
}

enum TransicionDJ {
    static let personalizada = "personalizada"
    static let puente = "puente"

    /// A qué piezas equivale cada estilo de un toque (punto de partida al personalizarlo).
    static func piezas(de estilo: String) -> PiezasDJ {
        switch estilo {
        case "mezcla": PiezasDJ(volumen: "suave", ecualizador: "graves")
        case "filtro": PiezasDJ(volumen: "suave", filtro: "cruce")
        case "subida": PiezasDJ(volumen: "entrada", filtro: "subida")
        case "eco": PiezasDJ(volumen: "corte", efecto: "eco")
        case "corte": PiezasDJ(volumen: "corte")
        default: PiezasDJ()
        }
    }

    /// Valores de las dos canciones en `s` segundos desde el inicio de la mezcla, de `largo` segundos.
    static func curvas(_ p: PiezasDJ, s: Double, largo: Double, beat: Double, A: inout ValoresDJ, B: inout ValoresDJ) {
        let L = max(0.1, largo), b = max(0.1, beat)
        let k = min(1, max(0, s / L))
        func limite(_ x: Double) -> Double { min(1, max(0, x)) }
        func sube(_ x: Double) -> Float { Float(sin(limite(x) * .pi / 2)) }
        func baja(_ x: Double) -> Float { max(0, Float(cos(limite(x) * .pi / 2))) }
        A = ValoresDJ(); B = ValoresDJ()

        // Salida de A cuando suena completa hasta el final: se va en el último medio tiempo, sin chasquido
        let cierre = min(b / 2, L * 0.25)
        let finA = Float(limite((L - s) / cierre))
        switch p.volumen {
        case "superposicion":
            // Un poco de margen para que las dos juntas no saturen
            A.ganancia = Float(1 - 0.15 * limite(s / b)) * finA
            B.ganancia = Float(0.85 + 0.15 * k)
        case "suave":
            B.ganancia = sube(k / 0.35)
            A.ganancia = k < 0.5 ? 1 : baja((k - 0.5) * 2)
        case "entrada":
            B.ganancia = sube(k)
            A.ganancia = finA
        case "salida":
            B.ganancia = Float(0.9 + 0.1 * k)
            A.ganancia = baja(k)
        case "corte":
            let paso = limite((s - L / 2) / 0.03)
            A.ganancia = Float(1 - paso)
            B.ganancia = Float(paso)
        case puente:
            // Un cuarto con la que sale, la mitad solo con los samples y un cuarto con la que entra
            A.ganancia = Float(1 - limite((s - L / 4) / 0.03))
            B.ganancia = Float(limite((s - L * 0.75) / 0.03))
        default:
            A.ganancia = baja(k)
            B.ganancia = sube(k)
        }

        // Cambio de una banda: pasa de A a B alrededor de `centro`, en un compás (o menos si la mezcla es corta)
        let ancho = min(0.5, max(b * 4 / L, 0.06))
        func cambio(_ centro: Double) -> (a: Float, b: Float) {
            let x = limite((k - (centro - ancho / 2)) / ancho)
            let t = x * x * (3 - 2 * x)
            return (Float(-26 * t), Float(-26 * (1 - t)))
        }
        switch p.ecualizador {
        case "graves": (A.graves, B.graves) = cambio(0.5)
        case "medios": (A.medios, B.medios) = cambio(0.5)
        case "agudos": (A.agudos, B.agudos) = cambio(0.5)
        case "completo":
            (A.agudos, B.agudos) = cambio(0.3)
            (A.medios, B.medios) = cambio(0.5)
            (A.graves, B.graves) = cambio(0.7)
        default: break
        }

        if p.filtro == "apagar" || p.filtro == "cruce" { A.pasaBajos = Float(20_000 * pow(300.0 / 20_000, k)) }
        if p.filtro == "abrir" || p.filtro == "cruce" { B.pasaAltos = Float(1200 * pow(20.0 / 1200, limite(k / 0.75))) }
        if p.filtro == "subida" { A.pasaAltos = Float(20 * pow(1600.0 / 20, k)) }

        // Los efectos recogen el último tiempo de la que sale (en el corte, justo antes de la mitad)
        let salida = p.volumen == "corte" ? L / 2 : p.volumen == puente ? L / 4 : L
        let fin = min(salida, L * 0.75)
        let tramo = min(fin, min(0.85, b * 2))
        let avance = limite((s - fin + tramo) / tramo)
        switch p.efecto {
        case "freno", "giro":
            A.textura = p.efecto == "freno" ? .freno : .giro
            A.intensidad = Float(avance)
            A.ganancia *= baja(avance)
        case "flanger":
            A.textura = .flanger
            A.intensidad = Float(limite(s / b) * limite((salida - s) / b))
            A.retardo = Float(b * 4)
        case "ruido":
            A.textura = .ruido
            A.intensidad = Float(limite(s / fin) * limite((fin - s) / (0.25 * b)))
        case "barrido":
            let u = limite(s / salida)
            A.pasaAltos = Float(20 * pow(160, u))
            A.resonancia = Float(0.7071 + 0.65 * sin(.pi * u))
        case "pulsos":
            let fase = (s * 2 / b).truncatingRemainder(dividingBy: 1)
            A.ganancia *= Float(1 - 0.85 * limite((fase - 0.45) * 10) * limite((1 - fase) * 10))
        case "estela":
            let u = limite(s / fin)
            A.retardo = Float(b * 0.5)
            A.envio = Float(0.32 * sin(.pi * u) * (1 - u))
            A.retro = Float(0.5 * (1 - u))
        case "eco", "ecoCorto", "ecoLargo":
            A.retardo = Float(b * (p.efecto == "ecoCorto" ? 0.25 : p.efecto == "ecoLargo" ? 1 : 0.75))
            A.retro = p.efecto == "ecoCorto" ? 0.6 : p.efecto == "ecoLargo" ? 0.68 : 0.55
            let desde = salida - min(b, L / 4)
            A.envio = s >= desde && s < salida ? 0.8 : 0
        case "reverberacion":
            A.reverberacion = s < salida ? Float(0.9 * limite((s - salida * 0.4) / (salida * 0.6))) : 0
        default: break
        }
    }

    /// Segundos que hay que dejar sonar la cola del efecto cuando la mezcla ya terminó.
    static func cola(_ p: PiezasDJ, barra: Double) -> Double {
        !["eco", "ecoCorto", "ecoLargo", "reverberacion"].contains(p.efecto) ? 0 : min(6, barra * (p.efecto == "ecoLargo" ? 3 : 2))
    }
}

/// Onda detallada de una canción (GET /api/canciones/{id}/onda): graves, medios y agudos, varios puntos por segundo.
struct OndaDetalle: Decodable {
    let porSegundo: Double
    let datos: Data

    var puntos: Int { datos.count / 3 }

    /// El mayor valor (0 a 1) de cada banda entre dos segundos de la canción; nil si cae fuera de ella.
    func pico(_ desde: Double, _ hasta: Double) -> (graves: Double, medios: Double, agudos: Double)? {
        let i0 = Int((desde * porSegundo).rounded(.down)), i1 = max(i0 + 1, Int((hasta * porSegundo).rounded(.up)))
        guard i1 > 0, i0 < puntos else { return nil }
        var r: (UInt8, UInt8, UInt8) = (0, 0, 0)
        let base = datos.startIndex
        for i in max(0, i0)..<min(puntos, i1) {
            r.0 = max(r.0, datos[base + i * 3]); r.1 = max(r.1, datos[base + i * 3 + 1]); r.2 = max(r.2, datos[base + i * 3 + 2])
        }
        return (Double(r.0) / 255, Double(r.1) / 255, Double(r.2) / 255)
    }
}

enum TexturaDJ { case normal, freno, giro, flanger, ruido }

/// Una memoria por canal. El cabezal fraccional cambia de velocidad sin saltar de muestra.
final class CabezalDJ {
    private var memoria: [Float]
    private var cursor = 0, disponibles = 0
    private var retraso = 0.0, fase = 0.0
    private var anterior: Float = 0
    private var semilla: UInt32 = 31271
    private let hz: Double

    init(_ hz: Double) {
        self.hz = hz
        memoria = Array(repeating: 0, count: Int(hz * 2) + 4)
    }

    func procesar(_ datos: UnsafeMutablePointer<Float>, _ n: Int, _ v: ValoresDJ) {
        guard v.textura != .normal else {
            disponibles = 0; retraso = 0; anterior = 0
            return
        }
        let capacidad = memoria.count
        let paso = 1 / (hz * max(0.1, Double(v.retardo)))
        for i in 0..<n {
            let k = anterior + (v.intensidad - anterior) * Float(i + 1) / Float(n)
            let x = datos[i]
            if v.textura == .ruido {
                semilla = 1664525 &* semilla &+ 1013904223
                datos[i] += Float(Int32(bitPattern: semilla)) * (0.045 / 2147483648.0) * k
                continue
            }
            memoria[cursor] = x
            var mezcla: Float = 1
            switch v.textura {
            case .flanger:
                fase += paso
                if fase >= 1 { fase -= 1 }
                retraso = hz * (0.003 + 0.0025 * sin(2 * .pi * fase))
                mezcla = k * 0.4
            case .freno: retraso += Double(k)
            case .giro:
                if k > 0 { retraso += 2 }
                mezcla = min(1, k * 25)
            default: break
            }
            let d = min(retraso, Double(disponibles))
            let j = (cursor + capacidad - Int(d)) % capacidad
            let y = memoria[j] + (memoria[(j + capacidad - 1) % capacidad] - memoria[j]) * Float(d - floor(d))
            datos[i] = x + mezcla * (y - x)
            cursor = (cursor + 1) % capacidad
            disponibles = min(capacidad - 2, disponibles + 1)
        }
        anterior = v.intensidad
    }
}
