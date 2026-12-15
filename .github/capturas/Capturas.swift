import AVFoundation
import SwiftUI

func anotar(_ s: String) { FileHandle.standardError.write(Data(("CAPTURA " + s + "\n").utf8)) }

@main
struct CapturasApp: App {
    var body: some Scene { WindowGroup { Muestra().preferredColorScheme(.dark).tint(Tema.celeste) } }
}

struct Muestra: View {
    let modo = ProcessInfo.processInfo.environment["PANTALLA"] ?? "lista"
    @State private var mix = MixPlaylist(playlistId: 1)
    @State private var canciones: [Cancion] = []

    var body: some View {
        Group {
            if modo == "lista" {
                NavigationStack { PlaylistVista(id: 1) }
            } else if modo == "player" {
                ReproductorVista()
            } else if modo.hasPrefix("samples"), !canciones.isEmpty, let A = mix.analisis[1], let B = mix.analisis[2] {
                SamplesPrueba(mix: mix, a: canciones[0], b: canciones[1], A: A, B: B, zona: modo == "samples2" ? .botones : .cortar)
            } else if !canciones.isEmpty {
                EditorTransicionVista(mix: mix, canciones: canciones, i: modo == "auto" || modo == "previa" || modo == "fluidez" || modo == "salida" ? 0 : modo == "fundido" ? 2 : 1,
                                      pieza: modo == "bucles" ? .bucle : modo == "eq" ? .ecualizador : nil)
            } else { ProgressView() }
        }
        .task {
            if modo == "dsp" { probarDSP() }
            if modo == "efectos" { probarEfectos(); return }
            guard modo != "lista" else { return }
            do {
                let p: Playlist = try await API.get("/api/playlists/1")
                await mix.cargar(p.canciones)
                while mix.analisis.count < 4 { try? await Task.sleep(for: .milliseconds(100)) }
                canciones = p.canciones
            } catch { anotar("ERROR \(error)") }
            if modo == "player" { await reproductor() }
            if modo == "estudio" { await estudio() }
            if modo.hasPrefix("previa") { await previa(modo == "previa" ? 0 : 1) }
            if modo == "fluidez" { await fluidez() }
            if modo == "salida" { await salida(false); await salida(true) }
        }
    }

    private func reproductor() async {
        let r = Reproductor.compartido
        r.ultimaPlaylistVista = 1
        r.fijarTransiciones(1, mix.transiciones, activo: true)
        r.reproducir(canciones, contexto: "playlist")
        try? await Task.sleep(for: .seconds(3))
        r.automix = true
        r.buscar(24)
        for k in 0..<120 {
            try? await Task.sleep(for: .milliseconds(250))
            if k % 2 == 0 { anotar("t=\(r.tiempo) actual=\(r.actual?.id ?? 0) mezcla=\(r.mezclando?.estilo ?? "-") prog=\(r.progresoMezcla)") }
        }
    }

    private func estudio() async {
        let e = EstudioSamples.compartido
        let T = 60 / 104.0
        for (b, i) in [(T, 16), (T, 20), (60 / 112.0, 16)] {
            let s = SampleDJ(cancion: 1, nombre: "x", inicio: Double(i) * T, beats: 4, bpm: 104)
            let t0 = Date()
            guard let x = await e.pieza(s, beat: b) else { anotar("ESTUDIO sin pieza"); continue }
            let m = x[0].map(abs).max() ?? 0
            // Comienzo de cada golpe (el bombo)
            var golpes: [Double] = []
            for k in 0..<4 {
                let c = Int(Double(k) * b * 44100), d = max(0, c - 1500), h = min(x[0].count, c + 3000)
                let base = (d..<max(d + 1, c - 700)).map { abs(x[0][$0]) }.max() ?? 0
                if let q = (d..<h).first(where: { abs(x[0][$0]) > max(base * 1.4, m * 0.4) }) { golpes.append(Double(q - c) / 44.1) }
            }
            anotar("ESTUDIO n=\(x[0].count) debe=\(Int(4 * b * 44100)) max=\(m) golpes ms=\(golpes) tarda=\(Date().timeIntervalSince(t0))")
        }
        if let f5 = await e.archivo(5), let f6 = await e.archivo(6) {
            for (inicio) in [3.0, 12.0] {
                let r = await Task.detached { () -> String in
                    guard let v = EstudioSamples.trozo(f5, inicio: inicio, duracion: 6, parte: "voz"), let t = EstudioSamples.trozo(f5, inicio: inicio, duracion: 6, parte: "todo"),
                          let k = EstudioSamples.trozo(f5, inicio: inicio, duracion: 6, parte: "musica"), let ref = EstudioSamples.trozo(f6, inicio: inicio, duracion: 6, parte: "todo") else { return "nada" }
                    func c(_ a: [Float], _ b: [Float]) -> Float {
                        var ab: Float = 0, aa: Float = 0, bb: Float = 0
                        for i in 0..<min(a.count, b.count) { ab += a[i] * b[i]; aa += a[i] * a[i]; bb += b[i] * b[i] }
                        return ab / max(1e-9, (aa * bb).squareRoot())
                    }
                    return "separa=\(v.1) voz-ref=\(c(v.0[0], ref.0[0])) todo-ref=\(c(t.0[0], ref.0[0])) musica-ref=\(c(k.0[0], ref.0[0])) rms voz=\(AudioSamples.rms(v.0[0])) todo=\(AudioSamples.rms(t.0[0]))"
                }.value
                anotar("VOZ \(r)")
            }
        }
        // Capa: exacta a la muestra aunque los bloques y los tiempos tiemblen un poco
        let rampa = (0..<60_000).map { Float($0) / 60_000 }
        let capa = CapaSamples(inicio: 10, audio: [rampa, rampa], muestreo: 44100)
        let n = 512, l = AudioBufferList.allocate(maximumBuffers: 1), d = UnsafeMutablePointer<Float>.allocate(capacity: n)
        l[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(n * 4), mData: d)
        var malas = 0
        for b in 0..<130 {
            for i in 0..<n { d[i] = 0 }
            let g0 = 440_000 + b * n
            capa.sumar(l, cuadros: n, inicio: Double(g0) / 44100 + Double.random(in: -0.0004...0.0004) * (b == 0 ? 0 : 1), muestreoSalida: 44100)
            for i in 0..<n { let q = g0 + i - 441_000; let esp: Float = q >= 0 && q < 59_999 ? rampa[q] : 0; if abs(d[i] - esp) > 0.0001 { malas += 1 } }
        }
        anotar("CAPA malas=\(malas)")
        // Botones: suenan y se encienden
        let s = SampleDJ(cancion: 1, nombre: "x", inicio: 16 * T, beats: 1, bpm: 104)
        if let p = mix.plan(canciones[0], canciones[1]) {
            await BotonesSamples.compartido.tocar(2, s, plan: p)
            anotar("BOTON enciende=\(BotonesSamples.compartido.sonando)")
            try? await Task.sleep(for: .seconds(1.2))
            anotar("BOTON apaga=\(BotonesSamples.compartido.sonando)")
            // Grabar dos toques sobre la mezcla de verdad
            let r = Reproductor.compartido
            BotonesSamples.compartido.empezarGrabacion()
            r.escucharTransicion(canciones[0], canciones[1], p)
            var tocados = 0
            let ini = Date(); var antes = ""
            for _ in 0..<1200 {
                let ahora = "prep=\(r.preparandoPrevia) suena=\(r.previaSonando) mezcla=\(r.mezclando != nil)"
                if ahora != antes { antes = ahora; anotar("ESTADO \(Date().timeIntervalSince(ini)) \(ahora) pos=\(r.posicionPrevia ?? -99)") }
                try? await Task.sleep(for: .milliseconds(50))
                if let t = r.posicionPrevia, r.previaSonando, t > 2 + Double(tocados) * 1.7, tocados < 3 { anotar("TOQUE t=\(t / (p.barra / 4))"); await BotonesSamples.compartido.tocar(0, s, plan: p); tocados += 1 }
                if tocados == 3 { break }
            }
            try? await Task.sleep(for: .seconds(1))
            anotar("GRABADO \(BotonesSamples.compartido.terminarGrabacion().map(\.en))")
            r.cerrarPrevia(); BotonesSamples.compartido.cerrar()
        }
    }

    private func previa(_ i: Int) async {
        let r = Reproductor.compartido
        let a = canciones[i], b = canciones[i + 1]
        // Antes había otra cosa sonando: debe volver al cerrar
        r.reproducir([canciones[3], canciones[2]], contexto: "playlist")
        try? await Task.sleep(for: .seconds(5))
        anotar("antes cola=\(r.cola.map(\.id)) t=\(r.tiempo) sonando=\(r.sonando)")
        guard let p = mix.plan(a, b) else { anotar("SIN PLAN"); return }
        anotar("plan \(p)")
        r.escucharTransicion(a, b, p)
        for k in 0..<160 {
            try? await Task.sleep(for: .milliseconds(250))
            if k % 4 == 0 { anotar("prep=\(r.preparandoPrevia) pos=\(r.posicionPrevia ?? -99) mezcla=\(r.mezclando?.estilo ?? "-") actual=\(r.actual?.id ?? 0) suena=\(r.previaSonando)") }
            if !r.previaSonando, !r.preparandoPrevia { break }
        }
        r.cerrarPrevia()
        try? await Task.sleep(for: .seconds(3))
        anotar("despues cola=\(r.cola.map(\.id)) t=\(r.tiempo) sonando=\(r.sonando) contexto=\(r.contexto)")
    }


    /// Vigila el hilo principal: cuánto se retrasa un latido de 16 ms.
    final class Latido { var peor = 0.0; var tarde = 0; var n = 0 }
    private func latir(_ l: Latido, _ hasta: Date) async {
        var antes = ProcessInfo.processInfo.systemUptime
        while Date() < hasta {
            try? await Task.sleep(for: .milliseconds(16))
            let ahora = ProcessInfo.processInfo.systemUptime, d = ahora - antes - 0.016
            antes = ahora; l.n += 1; l.peor = max(l.peor, d); if d > 0.05 { l.tarde += 1 }
        }
    }

    private func fluidez() async {
        let r = Reproductor.compartido
        guard let p = mix.plan(canciones[0], canciones[1]) else { anotar("FLUIDEZ sin plan"); return }
        for vuelta in 0..<2 {
            r.escucharTransicion(canciones[0], canciones[1], p)
            let l = Latido(); let fin = Date().addingTimeInterval(30)
            Task { @MainActor in await latir(l, fin) }
            var vis: [(Double, Double)] = [], aud: [(Double, Double)] = []
            var empezo: Double?
            while Date() < fin {
                try? await Task.sleep(for: .milliseconds(10))
                let t = ProcessInfo.processInfo.systemUptime
                if r.previaSonando, let v = r.posicionVisualPrevia, let a = r.posicionPrevia { if empezo == nil { empezo = t }; vis.append((t, v)); aud.append((t, a)) }
                if empezo != nil, !r.previaSonando { break }
            }
            func saltos(_ x: [(Double, Double)], _ tol: Double) -> (Int, Double, Int) {
                var n = 0, peor = 0.0, quieto = 0, quietoDesde: Double? = nil
                for k in 1..<max(1, x.count) {
                    let dt = x[k].0 - x[k-1].0, dv = x[k].1 - x[k-1].1
                    let err = abs(dv - dt); if err > tol { n += 1 }; peor = max(peor, err)
                    if dv <= 0 { if quietoDesde == nil { quietoDesde = x[k-1].0 } } else { if let q = quietoDesde, x[k].0 - q > 0.12 { quieto += 1 }; quietoDesde = nil }
                }
                return (n, peor, quieto)
            }
            let sv = saltos(vis, 0.03), sa = saltos(aud, 0.06)
            anotar("FLUIDEZ vuelta=\(vuelta) muestras=\(vis.count) dur=\((vis.last?.0 ?? 0) - (vis.first?.0 ?? 0)) linea_saltos=\(sv.0) linea_peor=\(sv.1) linea_parada=\(sv.2) audio_saltos=\(sa.0) audio_peor=\(sa.1) audio_parado=\(sa.2) hilo_tarde=\(l.tarde)/\(l.n) hilo_peor=\(l.peor) mezclo=\(r.mezclando != nil || (aud.last?.1 ?? 0) > 1)")
            r.detenerPrevia()
            try? await Task.sleep(for: .seconds(2))
        }
    }

    /// Música sonando → editor (escuchar la mezcla) → salir: la música vuelve y no se corta.
    private func salida(_ conSamples: Bool) async {
        let r = Reproductor.compartido
        r.reproducir([canciones[3], canciones[2]], contexto: "playlist")
        try? await Task.sleep(for: .seconds(6))
        let antes = r.tiempo
        anotar("SALIDA samples=\(conSamples) antes t=\(antes) sonando=\(r.sonando)")
        let T = 60 / 104.0
        if conSamples {
            // Probar un sample pausa la música (como en el editor)
            await BotonesSamples.compartido.oir(SampleDJ(cancion: 1, nombre: "x", inicio: 16 * T, beats: 2, bpm: 104), beat: T)
            try? await Task.sleep(for: .seconds(1.5))
            anotar("SALIDA tras sample sonando=\(r.sonando)")
        }
        guard var p = mix.plan(canciones[0], canciones[1]) else { return }
        if conSamples, let A = mix.analisis[1], let B = mix.analisis[2] {
            var t = mix.transiciones["1-2"] ?? TransicionMezcla()
            t.samples = [SampleDJ(cancion: 1, nombre: "x", inicio: 16 * T, beats: 1, bpm: 104)]
            p = AutomixPlan.planear(A, B, t)
        }
        r.escucharTransicion(canciones[0], canciones[1], p)
        for _ in 0..<200 { try? await Task.sleep(for: .milliseconds(100)); if r.previaSonando, (r.posicionPrevia ?? -9) > 1.5 { break } }
        anotar("SALIDA previa pos=\(r.posicionPrevia ?? -99) mezcla=\(r.mezclando != nil)")
        // Salir del editor: lo mismo que hace onDisappear
        BotonesSamples.compartido.cerrar()
        r.cerrarPrevia()
        let l = Latido(); let fin = Date().addingTimeInterval(14)
        Task { @MainActor in await latir(l, fin) }
        var muestras: [(Double, Double, Bool)] = []
        let t0 = Date()
        while Date() < fin { try? await Task.sleep(for: .milliseconds(250)); muestras.append((Date().timeIntervalSince(t0), r.tiempo, r.sonando)) }
        var cortes = 0, quietos = 0
        for k in 1..<muestras.count where k > 8 {   // los primeros 2 s puede estar cargando
            if !muestras[k].2 { cortes += 1 }
            if muestras[k].1 - muestras[k-1].1 < 0.1 { quietos += 1 }
        }
        anotar("SALIDA samples=\(conSamples) cola=\(r.cola.map(\.id)) vuelve_en=\(muestras.first(where: { $0.2 && $0.1 > antes - 1 })?.0 ?? -1) t_ini=\(muestras.first?.1 ?? -1) t_fin=\(muestras.last?.1 ?? -1) cortes=\(cortes) quietos=\(quietos)/\(muestras.count - 9) hilo_peor=\(l.peor) contexto=\(r.contexto)")
        r.pausar()
        try? await Task.sleep(for: .seconds(1))
    }

    private func probarEfectos() {
        let sr = 44_100.0, n = 512
        for (tex, nombre) in [(TexturaDJ.freno, "freno"), (.giro, "giro"), (.flanger, "flanger"), (.ruido, "ruido")] {
            let c = CabezalDJ(sr)
            let d = UnsafeMutablePointer<Float>.allocate(capacity: n)
            var v = ValoresDJ(); v.textura = tex; v.retardo = Float(60 / 104.0 * 4)
            var peor: Float = 0, nan = 0, rms: Float = 0
            let t0 = Date()
            for b in 0..<400 {
                v.intensidad = Float(min(1, Double(b) / 300))
                for i in 0..<n { d[i] = 0.5 * sin(Float(b * n + i) * 0.05) }
                c.procesar(d, n, v)
                for i in 0..<n { if !d[i].isFinite { nan += 1 } else { peor = max(peor, abs(d[i])); rms += d[i] * d[i] } }
            }
            anotar("EFECTO \(nombre) nan=\(nan) pico=\(peor) rms=\(sqrt(rms / Float(400 * n))) ms=\(Date().timeIntervalSince(t0) * 1000)")
        }
    }

    private func probarDSP() {
        let sr = 48_000.0, n = 512
        let bucle = BucleDJ(inicio: 1.0, largo: 0.5)
        let sala = ReverberacionDJ(muestreo: sr, canal: 0)
        let lista = AudioBufferList.allocate(maximumBuffers: 1)
        let datos = UnsafeMutablePointer<Float>.allocate(capacity: n)
        lista[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(n * 4), mData: datos)
        var peor: Float = 0, malas = 0
        for bloque in 0..<500 {
            for i in 0..<n { datos[i] = Float(bloque * n + i) }
            bucle.procesar(lista, cuadros: n, inicio: Double(bloque * n) / sr, paso: 1 / sr)
            for i in 0..<n {
                let g = bloque * n + i
                let k = g - 48_000
                var esperado = Float(g)
                if k >= 24_000 {
                    let q = k % 24_000
                    if q < 192 { continue }
                    esperado = Float(48_000 + q)
                }
                let d = abs(datos[i] - esperado)
                if d > 0.5 { malas += 1 }
                peor = max(peor, d)
            }
        }
        anotar("DSP bucle malas=\(malas) peor=\(peor)")
        var antes: Float = 0, despues: Float = 0, maximo: Float = 0
        for bloque in 0..<400 {
            for i in 0..<n { datos[i] = bloque < 100 ? sin(Float(i + bloque * n) * 0.06) : 0 }
            sala.recoger(datos, n, envio: bloque < 100 ? 1 : 0)
            for i in 0..<n { datos[i] = 0 }
            sala.sumar(datos, n)
            let m = (0..<n).map { abs(datos[$0]) }.max() ?? 0
            maximo = max(maximo, m)
            if bloque == 99 { antes = m }
            if bloque == 399 { despues = m }
        }
        anotar("DSP sala final=\(antes) tras3s=\(despues) max=\(maximo)")
    }
}

struct SamplesPrueba: View {
    let mix: MixPlaylist
    let a: Cancion, b: Cancion, A: AnalisisMezcla, B: AnalisisMezcla
    let zona: SamplesVista.Zona
    @State private var samples: [SampleDJ] = []
    var body: some View {
        var t = mix.transiciones["1-2"] ?? TransicionMezcla()
        if !samples.isEmpty { t.samples = samples }
        return SamplesVista(mix: mix, a: a, b: b, A: A, B: B, plan: AutomixPlan.planear(A, B, t), puedeDeshacer: false,
                            cambiar: { l, _ in samples = l }, alternarPrevia: {}, escuchar: {}, deshacer: {}, zona: zona)
            .task { await mix.pedirOnda(1); await mix.pedirOnda(2) }
    }
}
