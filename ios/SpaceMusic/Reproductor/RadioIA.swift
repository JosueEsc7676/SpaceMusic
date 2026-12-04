import Foundation
import AVFoundation
import Observation

/// Radio con IA (igual que en la web): estaciones por artista, género o ánimo. La IA del servidor elige las canciones
/// y un locutor con voz natural (edge-tts en el servidor) presenta cada una antes de que suene.
struct VozRadio: Identifiable, Hashable {
    let id: String
    let nombre: String
}

struct EstacionRadio: Decodable, Identifiable, Hashable {
    let id: Int
    var nombre: String
    var semilla: String
    var descripcion: String?
    var voz: String
    var vozNombre: String?
    var locutor: Bool
}

@MainActor @Observable
final class RadioIA {
    static let compartida = RadioIA()

    var estaciones: [EstacionRadio] = []
    var voces: [VozRadio] = []
    /// Estación que suena ahora (nil si no es la radio).
    var sonando: EstacionRadio?
    /// true mientras habla el locutor (para el aviso «En el aire»).
    var alAire = false
    var cargando = false

    // Nova
    var djActivo = false
    var djPreparando = false
    var estadoPreparacionDJ = "Preparando tu sesión…"
    @ObservationIgnored private var tareaInicioDJ: Task<Void, Never>?
    @ObservationIgnored private var inicioDJ = UUID()
    var djTexto = ""
    var perfil: PerfilDJ?
    var vocesDJ: [VozRadio] = []
    var vozDJ = "supertonic-f3"
    var avisoGemini: String?
    /// Voz cuya muestra se está preparando / sonando (para el botón «Escuchar» de cada voz).
    var vozPreparando: String?
    var vozSonando: String?
    @ObservationIgnored private var bloques: [Int: BloqueDJ] = [:]
    /// Bloques de la sesión que suena (para «Tu sesión» en la pantalla del DJ)
    var sesionBloques: [BloqueDJ] = []
    @ObservationIgnored private var sintetizador = AVSpeechSynthesizer()
    @ObservationIgnored private var lector = LectorVoz()
    @ObservationIgnored private var audios: [String: Data] = [:]
    @ObservationIgnored private var sonadasDJ: Set<Int> = []
    @ObservationIgnored private var pidiendoDJ = false
    @ObservationIgnored private var sesionDJ = UUID()

    @ObservationIgnored private var anterior: Cancion?
    @ObservationIgnored private var sonadas: Set<Int> = []
    @ObservationIgnored private var voz: AVAudioPlayer?
    @ObservationIgnored private var precargadas: [String: Data] = [:]

    private init() {}

    func cargar() async {
        if let e: [EstacionRadio] = try? await API.get("/api/radio/estaciones") { estaciones = e }
        if voces.isEmpty, let d: [String: String] = try? await API.get("/api/radio/voces") {
            voces = d.keys.sorted().compactMap { k in d[k].map { VozRadio(id: k, nombre: $0) } }
        }
    }

    func cargarDJ() async {
        perfil = try? await API.get("/api/dj/perfil")
        struct G: Decodable { let configurada: Bool?; let disponible: Bool?; let motivo: String?; let hasta: Double? }
        struct V: Decodable { let voces: [String: String]; let actual: String; let gemini: G? }
        if let v: V = try? await API.get("/api/dj/voces") {
            if let g = v.gemini, g.configurada == true, g.disponible == false, let h = g.hasta {
                let hora = Date(timeIntervalSince1970: h / 1000).formatted(date: .omitted, time: .shortened)
                avisoGemini = "Las voces de Gemini no tienen cupo ahora (\(g.motivo ?? "límite")). Vuelven a las \(hora); mientras tanto Nova usa su voz local."
            } else { avisoGemini = nil }
            let claves = v.voces.keys.sorted { a, b in
                if a == b { return false }
                if a == v.actual { return true }
                if b == v.actual { return false }
                return (v.voces[a] ?? a).localizedStandardCompare(v.voces[b] ?? b) == .orderedAscending
            }
            vocesDJ = claves.compactMap { k in v.voces[k].map { VozRadio(id: k, nombre: $0) } }
            vozDJ = v.actual
        }
    }

    /// Elige la voz al instante (se ve marcada enseguida) y la guarda en el servidor; si falla, vuelve a la anterior.
    func cambiarVozDJ(_ v: String) async {
        struct R: Decodable { let actual: String }
        let antes = vozDJ
        vozDJ = v
        do { let r: R = try await API.enviar("PUT", "/api/dj/voz", ["voz": v]); vozDJ = r.actual }
        catch { if vozDJ == v { vozDJ = antes }; Avisos.compartido.error(error) }
    }

    /// Empieza la sesión de Nova: bloques elegidos por la IA con lo que más escuchas, y la voz antes de cada bloque.
    func escucharDJ() async {
        let fuera = sonadasDJ.suffix(180).map(String.init).joined(separator: ",")
        await iniciarDJ("Preparando tu sesión…") {
            try await API.get("/api/dj/sesion?excluir=" + fuera, tiempo: 60)
        }
    }

    /// Botón DJ (como Spotify): otra onda, sin los artistas que estaban sonando.
    func cambiarOnda() async {
        let r = Reproductor.compartido
        let cerca = r.cola.isEmpty ? [] : r.cola[max(0, r.indice - 2)..<min(r.cola.count, r.indice + 4)].map(\.artista)
        var vistos = Set<String>()
        let evitar = cerca.filter { vistos.insert($0).inserted }.prefix(6).joined(separator: "|")
        Avisos.compartido.mostrar("Nova está cambiando de onda…")
        let fuera = sonadasDJ.suffix(180).map(String.init).joined(separator: ",")
        let ruta = "/api/dj/sesion?excluir=" + fuera + "&evitar=" + API.segmento(evitar)
        await iniciarDJ("Nova está buscando otra onda…") {
            try await API.get(ruta, tiempo: 60)
        }
    }

    /// Pedido por texto o voz: «algo para entrenar», «reguetón viejo»…
    func pedir(_ texto: String) async {
        let t = texto.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2 else { Avisos.compartido.mostrar("Dime qué quieres escuchar"); return }
        let fuera = sonadasDJ.suffix(180).map(String.init).joined(separator: ",")
        await iniciarDJ("Nova está preparando tu pedido…") {
            try await API.enviar("POST", "/api/dj/peticion", ["texto": t, "excluir": fuera])
        }
    }

    private func iniciarDJ(_ estado: String, _ pedirSesion: @escaping () async throws -> SesionDJ) async {
        guard !djPreparando else { return }
        djPreparando = true; estadoPreparacionDJ = estado
        inicioDJ = UUID(); let inicio = inicioDJ
        let tarea = Task { await self.prepararYEscucharDJ(inicio, pedirSesion) }
        tareaInicioDJ = tarea
        await tarea.value
    }

    func cancelarPreparacionDJ() {
        guard djPreparando else { return }
        inicioDJ = UUID(); tareaInicioDJ?.cancel(); tareaInicioDJ = nil; djPreparando = false
    }

    private func prepararYEscucharDJ(_ inicio: UUID, _ pedirSesion: () async throws -> SesionDJ) async {
        defer { if inicioDJ == inicio { djPreparando = false; tareaInicioDJ = nil } }
        let r = Reproductor.compartido
        let cancionAnterior = r.actual?.id
        do {
            let s = try await pedirSesion()
            guard !Task.isCancelled, inicioDJ == inicio else { return }
            if let a = s.aviso { Avisos.compartido.mostrar(a) }
            let lista = s.bloques.flatMap(\.canciones)
            guard let primera = s.bloques.first(where: { !$0.canciones.isEmpty }) else {
                Avisos.compartido.mostrar("Nova no encontró canciones para ti"); return
            }
            if !primera.telefono, let ruta = primera.voz {
                estadoPreparacionDJ = "Preparando la voz de Nova…"
                guard let datos = await traerAudio(ruta, espera: 120, esperarPreparacion: true) else {
                    if !Task.isCancelled, inicioDJ == inicio { Avisos.compartido.mostrar("No se pudo preparar la voz. Reintenta en unos momentos.") }
                    return
                }
                guard !Task.isCancelled, inicioDJ == inicio, r.actual?.id == cancionAnterior else { return }
                audios[ruta] = datos
            }
            sesionDJ = UUID(); pidiendoDJ = false; bloques = [:]
            for b in s.bloques where !b.canciones.isEmpty {
                bloques[b.canciones[0].id] = b
                if !b.telefono, let v = b.voz, v != primera.voz { Task { await self.precargar(v) } }
            }
            sesionBloques = s.bloques.filter { !$0.canciones.isEmpty }
            sonadas = []; sonando = nil; djActivo = true
            r.debePresentar = { [weak self] c in self?.bloques[c.id] != nil }
            r.antesDeSonar = { [weak self] c in await self?.hablarDJ(c) }
            djPreparando = false; tareaInicioDJ = nil
            r.reproducir(lista, desde: 0, contexto: "dj")
        } catch {
            if !Task.isCancelled, inicioDJ == inicio { Avisos.compartido.error(error) }
        }
    }

    func responderDJ(_ id: Int, valor: Int) async {
        struct R: Decodable { let guardada: Bool }
        do {
            let _: R = try await API.enviar("POST", "/api/dj/respuesta", ["cancionId": id, "valor": valor])
            Avisos.compartido.mostrar("Guardado: el DJ lo tendrá en cuenta")
        } catch { Avisos.compartido.error(error) }
    }

    @ObservationIgnored private var turnoPreparacion = UUID()
    private func leer(_ datos: Data, texto: String, cancionId: Int?, contexto: String?, turno: UUID) async {
        guard turnoPreparacion == turno else { return }
        voz?.stop()
        guard let p = try? AVAudioPlayer(data: datos) else { return }
        voz = p; p.volume = Float(Reproductor.compartido.volumen)
        guard p.play() else { return }
        djTexto = texto; alAire = true
        let limite = Date().addingTimeInterval(min(p.duration + 0.2, 45))
        while p.isPlaying && Date() < limite && turnoPreparacion == turno {
            let r = Reproductor.compartido
            p.volume = Float(r.volumen)
            if let cancionId, r.actual?.id != cancionId || r.contexto != contexto || !r.quiereReproducir { break }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
        }
        p.stop()
        if turnoPreparacion == turno { alAire = false }
    }
    func omitirLocucion() {
        turnoPreparacion = UUID(); voz?.stop(); alAire = false; djTexto = ""
        if sintetizador.isSpeaking { sintetizador.stopSpeaking(at: .immediate) }
    }

    /// Voz del iPhone (Siri / voces mejoradas en español): el servidor solo manda el texto.
    private func leerConTelefono(_ texto: String, cancionId: Int?, contexto: String?, turno: UUID) async {
        guard turnoPreparacion == turno else { return }
        // Voz Supertonic generada en el iPhone (si está descargada): suena igual que la del servidor, sin usarlo
        let local = VozNovaLocal.compartida
        if local.instalada && local.activa, let datos = try? await local.generar(texto) {
            await leer(datos, texto: texto, cancionId: cancionId, contexto: contexto, turno: turno)
            return
        }
        voz?.stop()
        let u = AVSpeechUtterance(string: texto)
        u.voice = LectorVoz.mejorVoz()
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 1.02
        u.pitchMultiplier = 1.04
        u.volume = Float(max(0.2, Reproductor.compartido.volumen))
        sintetizador.usesApplicationAudioSession = true
        sintetizador.delegate = lector
        djTexto = texto; alAire = true
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            lector.alTerminar = { c.resume() }
            sintetizador.speak(u)
            // Si se cambia de canción o se pausa, se calla
            Task { @MainActor in
                let limite = Date().addingTimeInterval(min(45, 4 + Double(texto.count) * 0.09))
                while self.lector.alTerminar != nil {
                    let r = Reproductor.compartido
                    if Date() > limite || self.turnoPreparacion != turno { break }
                    if let cancionId, r.actual?.id != cancionId || r.contexto != contexto || !r.quiereReproducir { break }
                    try? await Task.sleep(for: .milliseconds(120))
                }
                if self.sintetizador.isSpeaking { self.sintetizador.stopSpeaking(at: .immediate) }
                self.lector.terminar()
            }
        }
        if turnoPreparacion == turno { alAire = false }
    }

    func probarVozTelefono() async {
        turnoPreparacion = UUID(); let turno = turnoPreparacion
        vozSonando = "telefono"; defer { if vozSonando == "telefono" { vozSonando = nil } }
        await leerConTelefono("Hola, soy Nova, tu DJ. Así suena esta voz.", cancionId: nil, contexto: nil, turno: turno)
    }

    /// Prueba la voz Supertonic del iPhone con el estilo elegido.
    func probarVozLocal() async {
        turnoPreparacion = UUID(); let turno = turnoPreparacion
        Reproductor.compartido.pausar()
        vozPreparando = "local"; defer { if vozPreparando == "local" { vozPreparando = nil }; if vozSonando == "local" { vozSonando = nil } }
        do {
            let d = try await VozNovaLocal.compartida.generar("Hola, soy Nova. Esta voz se genera en tu iPhone, sin usar el servidor.")
            vozPreparando = nil; vozSonando = "local"
            await leer(d, texto: "Muestra de la voz de Nova en tu iPhone", cancionId: nil, contexto: nil, turno: turno)
        } catch { Avisos.compartido.error(error) }
    }

    /// Muestra corta de una voz (sin tener que elegirla). Tocar otra vez la detiene.
    func probarVozDJ(_ id: String? = nil) async {
        let v = id ?? vozDJ
        if vozPreparando == v || vozSonando == v { detenerMuestra(); return }
        if v == "telefono" { await probarVozTelefono(); return }
        cancelarPreparacionDJ()
        turnoPreparacion = UUID(); let turno = turnoPreparacion
        Reproductor.compartido.pausar(); voz?.stop()
        vozSonando = nil; vozPreparando = v
        let d = await traerAudio("/api/dj/muestra?voz=" + API.segmento(v), espera: 160, esperarPreparacion: true)
        guard turnoPreparacion == turno else { if vozPreparando == v { vozPreparando = nil }; return }
        vozPreparando = nil
        guard let d else {
            await cargarDJ()
            Avisos.compartido.mostrar(v.hasPrefix("gemini-") ? (avisoGemini ?? "La voz de Gemini no respondió. Inténtalo en un minuto.") : "No se pudo preparar la muestra. Inténtalo de nuevo en un momento.")
            return
        }
        vozSonando = v
        await leer(d, texto: "Muestra de voz de Nova", cancionId: nil, contexto: nil, turno: turno)
        if vozSonando == v { vozSonando = nil }
    }

    func detenerMuestra() {
        omitirLocucion(); vozPreparando = nil; vozSonando = nil
    }

    private func precargar(_ ruta: String) async {
        if audios[ruta] != nil { return }
        if let d = await traerAudio(ruta, espera: 210, esperarPreparacion: true) { audios[ruta] = d }
        if audios.count > 30 { audios.removeAll() }
    }

    /// Si la canción empieza un bloque, Nova habla antes (con subtítulos en pantalla).
    private func hablarDJ(_ c: Cancion) async {
        let r = Reproductor.compartido
        guard r.contexto == "dj" else { return }
        turnoPreparacion = UUID(); let turno = turnoPreparacion
        voz?.stop(); alAire = false
        sonadasDJ.insert(c.id)
        Task { await self.seguirDJ() }
        guard let b = bloques[c.id] else { return }
        if b.telefono || b.voz == nil {
            await leerConTelefono(b.texto, cancionId: c.id, contexto: "dj", turno: turno)
            return
        }
        guard let ruta = b.voz else { return }
        var datos = audios[ruta]
        if datos == nil { datos = await traerAudio(ruta, espera: 70, esperarPreparacion: true) }
        guard let datos else { return }
        await leer(datos, texto: b.texto, cancionId: c.id, contexto: "dj", turno: turno)
    }

    /// Cuando quedan pocas canciones, Nova prepara otra sesión (sin repetir).
    private func seguirDJ() async {
        let r = Reproductor.compartido
        guard r.contexto == "dj", !pidiendoDJ, r.cola.count - r.indice <= 3 else { return }
        let activa = sesionDJ
        pidiendoDJ = true
        defer { if sesionDJ == activa { pidiendoDJ = false } }
        let fuera = sonadasDJ.map(String.init).suffix(300).joined(separator: ",")
        guard let s: SesionDJ = try? await API.get("/api/dj/sesion?excluir=" + fuera, tiempo: 90), r.contexto == "dj", sesionDJ == activa else { return }
        var nuevas: [Cancion] = []
        for b in s.bloques {
            let enCola = Set(r.cola.map(\.id))
            let cs = b.canciones.filter { !sonadasDJ.contains($0.id) && !enCola.contains($0.id) }
            guard let primera = cs.first else { continue }
            if primera.id == b.canciones.first?.id { bloques[primera.id] = b }
            if !b.telefono, let v = b.voz { Task { await self.precargar(v) } }
            sesionBloques.append(b)
            nuevas += cs
        }
        if !nuevas.isEmpty { r.agregarAlFinal(nuevas) }
    }

    func crear(_ semilla: String, voz: String) async throws -> EstacionRadio {
        let e: EstacionRadio = try await API.enviar("POST", "/api/radio/estaciones", ["semilla": semilla, "voz": voz])
        estaciones.insert(e, at: 0)
        return e
    }

    func cambiar(_ e: EstacionRadio, locutor: Bool? = nil, voz: String? = nil) async {
        var cuerpo: [String: Any] = [:]
        if let locutor { cuerpo["locutor"] = locutor }
        if let voz { cuerpo["voz"] = voz }
        if let n: EstacionRadio = try? await API.enviar("PUT", "/api/radio/estaciones/\(e.id)", cuerpo),
           let i = estaciones.firstIndex(where: { $0.id == e.id }) { estaciones[i] = n }
    }

    func borrar(_ e: EstacionRadio) async {
        try? await API.hacer("DELETE", "/api/radio/estaciones/\(e.id)")
        estaciones.removeAll { $0.id == e.id }
    }

    /// Empieza una estación: canciones elegidas por la IA y el locutor antes de cada una.
    func sonar(_ e: EstacionRadio) async {
        cargando = true
        defer { cargando = false }
        do {
            let lista: [Cancion] = try await API.get("/api/radio/estaciones/\(e.id)/canciones")
            guard !lista.isEmpty else { Avisos.compartido.mostrar("No encontré canciones para esta estación"); return }
            sonando = e
            djActivo = false
            anterior = nil
            sonadas = []
            let r = Reproductor.compartido
            r.debePresentar = { [weak self] _ in self?.sonando?.locutor == true }
            r.antesDeSonar = { [weak self] c in await self?.presentar(c) }
            r.reproducir(lista, desde: 0, contexto: "radio-ia")
            Avisos.compartido.mostrar("\(e.nombre)\(e.locutor ? ": el locutor presenta cada canción" : "")")
        } catch { Avisos.compartido.error(error) }
    }

    /// Lo que dice el locutor antes de `c` (máximo 7 s esperando la voz; luego la canción suena igual).
    private func presentar(_ c: Cancion) async {
        guard let e = sonando, Reproductor.compartido.contexto == "radio-ia" else { return }
        let de = anterior
        anterior = c
        sonadas.insert(c.id)
        Task { await self.completarCola(e) }
        guard e.locutor else { return }
        guard let datos = await locucion(e, de: de, a: c) else { return }
        turnoPreparacion = UUID(); let turno = turnoPreparacion
        await leer(datos, texto: "", cancionId: c.id, contexto: "radio-ia", turno: turno)
        // Prepara la presentación de la siguiente mientras suena esta
        let r = Reproductor.compartido
        if r.cola.indices.contains(r.indice + 1) { let sig = r.cola[r.indice + 1]; Task { _ = await self.locucion(e, de: c, a: sig) } }
    }

    private func locucion(_ e: EstacionRadio, de: Cancion?, a: Cancion) async -> Data? {
        let clave = "\(e.id)|\(de?.id ?? 0)|\(a.id)"
        if let d = precargadas[clave] { return d }
        var ruta = "/api/radio/locucion?estacion=\(e.id)&a=\(a.id)"
        if let de, de.id > 0 { ruta += "&de=\(de.id)" }
        guard var r = try? API.peticion(ruta) else { return nil }
        r.timeoutInterval = 12
        r.setValue("audio/mpeg, */*", forHTTPHeaderField: "Accept")
        guard let (d, resp) = try? await API.sesionURL.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200, d.count > 500 else { return nil }
        precargadas[clave] = d
        if precargadas.count > 20 { precargadas.removeAll() }
        return d
    }

    /// Cuando quedan pocas canciones se piden más de la misma estación (sin repetir).
    private func completarCola(_ e: EstacionRadio) async {
        let r = Reproductor.compartido
        guard r.cola.count - r.indice <= 3 else { return }
        let fuera = sonadas.map(String.init).suffix(200).joined(separator: ",")
        if let mas: [Cancion] = try? await API.get("/api/radio/estaciones/\(e.id)/canciones?excluir=\(fuera)"), r.contexto == "radio-ia" {
            r.agregarAlFinal(mas.filter { !sonadas.contains($0.id) })
        }
    }
}

// MARK: - Nova, el DJ con IA

struct BloqueDJ: Decodable {
    let tema: String; let texto: String; let voz: String?; let canciones: [Cancion]
    /// true: el servidor no genera audio, lo lee la voz del iPhone (no usa el servidor)
    var vozTelefono: Bool?
    var telefono: Bool { vozTelefono == true || voz == nil }
}
struct SesionDJ: Decodable { let dj: String?; let voz: String?; let bloques: [BloqueDJ]; var aviso: String? }
struct PerfilDJ: Decodable {
    let nombre: String?
    let aEstaHora: [String]?
    let artistas: [String]?
    let generos: [String]?
    let busquedas: [String]?
    let evitar: [String]?
    let reproducciones: Int?
}

extension RadioIA {
    /// Audio de una voz del servidor (MP3), pidiendo «audio» (si se pide JSON el servidor responde 406).
    func traerAudio(_ ruta: String, espera: TimeInterval = 25, esperarPreparacion: Bool = false) async -> Data? {
        let limite = Date().addingTimeInterval(espera)
        repeat {
            guard !Task.isCancelled, var r = try? API.peticion(ruta) else { return nil }
            r.timeoutInterval = min(10, max(0.1, limite.timeIntervalSinceNow))
            r.setValue("audio/mpeg, */*", forHTTPHeaderField: "Accept")
            guard let (d, resp) = try? await API.sesionURL.data(for: r), let http = resp as? HTTPURLResponse else { return nil }
            if http.statusCode == 200 { return d.count > 500 ? d : nil }
            guard esperarPreparacion, http.statusCode == 503,
                  http.value(forHTTPHeaderField: "X-DJ-Estado") != "fallida", Date() < limite else { return nil }
            do { try await Task.sleep(for: .seconds(min(2, max(0.01, limite.timeIntervalSinceNow)))) } catch { return nil }
        } while Date() < limite
        return nil
    }
}

/// «Acerca de la canción» (texto de la IA y su lectura en voz alta).
struct AcercaCancion: Decodable {
    let texto: String
    let ia: Bool?
    let error: String?
    let interpretacion: String?
    let contexto: String?
    let verificado: Bool?
    let fuentes: [FuenteCancion]?
}
struct FuenteCancion: Decodable { let titulo: String; let url: String; let metodo: String; let consultado: String }

/// Delegado del sintetizador: avisa cuando termina de hablar (una sola vez por frase).
final class LectorVoz: NSObject, AVSpeechSynthesizerDelegate {
    var alTerminar: (() -> Void)?
    func terminar() { let f = alTerminar; alTerminar = nil; f?() }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { DispatchQueue.main.async { self.terminar() } }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { DispatchQueue.main.async { self.terminar() } }

    /// La voz en español más natural instalada (premium y mejorada primero, femenina si hay).
    static func mejorVoz() -> AVSpeechSynthesisVoice? {
        let es = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("es") }
        func puntos(_ v: AVSpeechSynthesisVoice) -> Int {
            var p = 0
            if #available(iOS 16, *), v.quality == .premium { p += 10 }
            if v.quality == .enhanced { p += 6 }
            if v.gender == .female { p += 3 }
            if v.language == "es-MX" || v.language == "es-US" { p += 2 }
            return p
        }
        return es.max { puntos($0) < puntos($1) } ?? AVSpeechSynthesisVoice(language: "es-MX")
    }
}
