import SwiftUI
import AudioToolbox

/// Tarjetas del inicio (arriba, en el lugar del Mix destacado; como la web, tarjetas-inicio.js). Cada tarjeta es grande,
/// con la portada de fondo, y dice POR QUÉ te la recomienda: «Sigue escuchando», «Porque te gusta [mini portada] X»,
/// «En repetición», «Vuelve a tu rotación», «Porque escuchas [artista]», «Más de [artista]» o «Hecho para ti».
/// La segunda es «La ruleta»: un tambor de portadas que gira junto a un puntero (clic y vibración por portada, duración
/// distinta cada vez) y frena en una canción al azar de tus Me gusta y lo que escuchas, que arranca su radio.
/// Pasan solas y sin fin; al tocarlas se detienen. El orden aprende: los tipos que más tocas salen antes.
struct TarjetasInicio: View {
    let inicio: Inicio

    fileprivate struct Razon { var texto: String; var mini: String? = nil; var sujeto: String? = nil; var redonda = false }

    fileprivate enum Tipo {
        case ruleta
        case cancion(Cancion, Razon, clave: String)
        case artista(Artista, porqueEscuchas: Bool)
        case album(Album)
        case mix(Mix)
        var clave: String {
            switch self {
            case .ruleta: "ruleta"; case .cancion(_, _, let k): k; case .artista: "artista"; case .album: "album"; case .mix: "mix"
            }
        }
    }

    @State private var tipos: [Tipo] = []
    /// Posición en la lista con copias: [última] + tarjetas + [primera] (así se puede seguir sin fin hacia los dos lados).
    @State private var pos = 1
    @State private var quieta = false
    @State private var soltar: Task<Void, Never>?
    @State private var ruleta = EstadoRuleta()
    /// El cambio de tarjeta lo hizo el avance solo (o el salto desde una copia), no el dedo.
    @State private var cambioPropio = false

    static func suficientes(_ i: Inicio) -> Bool { armar(i).count > 1 }
    /// Lo que sale en las tarjetas no se repite más abajo en Inicio.
    static func marcarUsados(_ i: Inicio, en u: UsadosInicio) {
        for t in armar(i) {
            switch t {
            case .cancion(let c, _, _): u.marcar(c)
            case .mix(let m): u.marcar(clave: "m:\(m.id)")
            default: break
            }
        }
    }
    static let alto: CGFloat = 430

    var body: some View {
        VStack(spacing: 10) {
            if tipos.count > 1 {
                let n = tipos.count
                let conCopias = [tipos[n - 1]] + tipos + [tipos[0]]
                TabView(selection: $pos) {
                    ForEach(Array(conCopias.enumerated()), id: \.offset) { i, t in
                        tarjeta(t).padding(.horizontal, 16).tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: Self.alto)
                // Sin gestos encima del carrusel: un DragGesture aquí se quedaba con el deslizar hacia abajo de la pantalla.
                // Si la tarjeta cambió por el dedo, se pausa el avance solo un rato.
                .onChange(of: pos) { _, nueva in
                    if cambioPropio { cambioPropio = false } else { detener(); reanudarLuego() }
                    // En una copia: se salta (sin animación) a la tarjeta real
                    if nueva == 0 || nueva == n + 1 {
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(380))
                            var t = Transaction(); t.disablesAnimations = true
                            cambioPropio = true
                            withTransaction(t) { pos = nueva == 0 ? n : 1 }
                        }
                    }
                }
                HStack(spacing: 6) {
                    let actual = ((pos - 1) % n + n) % n
                    ForEach(0..<n, id: \.self) { i in
                        Capsule().fill(Color.tinta.opacity(i == actual ? 0.85 : 0.25)).frame(width: i == actual ? 18 : 7, height: 7)
                    }
                }
                .animation(.easeInOut(duration: 0.3), value: pos)
            }
        }
        .onAppear {
            if tipos.isEmpty { tipos = Self.ordenar(Self.armar(inicio)) }
            ruleta.extras = inicio.tusFavoritas + inicio.olvidadas
        }
        .task {
            // Personalizar → Inicio: velocidad de las tarjetas (o que no pasen solas)
            let vel = P.txt("tarjetasVel", "normal")
            guard vel != "quieta" else { return }
            let espera: Double = vel == "lenta" ? 10 : vel == "rapida" ? 4 : 6.5
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(espera))
                if Task.isCancelled { return }
                if !quieta, !ruleta.girando, tipos.count > 1 { cambioPropio = true; withAnimation(.easeInOut(duration: 0.6)) { pos += 1 } }
            }
        }
    }

    private func detener() { quieta = true; soltar?.cancel() }
    private func reanudarLuego(_ segundos: Double = 6) {
        soltar?.cancel()
        soltar = Task { try? await Task.sleep(for: .seconds(segundos)); if !Task.isCancelled { quieta = false } }
    }

    // MARK: Qué tarjetas hay y en qué orden

    fileprivate static func armar(_ i: Inicio) -> [Tipo] {
        var vistos = Set<Int>()
        func nueva(_ c: Cancion?) -> Bool { guard let c else { return false }; return vistos.insert(c.id).inserted }
        var primeras: [Tipo] = []
        if let u = i.recientes.first, nueva(u) { primeras.append(.cancion(u, Razon(texto: "Sigue escuchando"), clave: "sigue")) }

        let porque: [Tipo] = i.porqueTeGusta.filter { nueva($0.cancion) }.map {
            .cancion($0.cancion, Razon(texto: "Porque te gusta", mini: $0.semilla.portadaUrl, sujeto: $0.semilla.nombre), clave: "porque")
        }
        var propias: [Tipo] = []
        if let r = i.tusFavoritas.first(where: { nueva($0) }) { propias.append(.cancion(r, Razon(texto: "En repetición"), clave: "repeticion")) }
        if let o = i.olvidadas.first(where: { nueva($0) }) { propias.append(.cancion(o, Razon(texto: "Vuelve a tu rotación"), clave: "rotacion")) }

        var otros: [Tipo] = []
        let deRecientes = Set(i.recientes.map(\.artista))
        if let a = i.artistas.first(where: { deRecientes.contains($0.nombre) }) ?? i.artistas.randomElement() {
            otros.append(.artista(a, porqueEscuchas: deRecientes.contains(a.nombre)))
        }
        if let al = i.albumesRecientes.filter({ $0.nombre.lowercased() != "single" }).randomElement() { otros.append(.album(al)) }
        if let m = i.mixes.first { otros.append(.mix(m)) }

        // Por turnos, para que los tipos queden repartidos; la ruleta, segunda
        let g = gustos()
        var grupos = [porque, propias, otros].map { l in l.sorted { (g[$0.clave] ?? 0) > (g[$1.clave] ?? 0) } }
        var picks: [Tipo] = []
        var k = 0
        while grupos.contains(where: { !$0.isEmpty }) {
            if !grupos[k % 3].isEmpty { picks.append(grupos[k % 3].removeFirst()) }
            k += 1
        }
        var final = primeras + picks
        if Biblioteca.compartida.favoritos.count > 1 || !i.recientes.isEmpty { final.insert(.ruleta, at: min(1, final.count)) }
        return Array(final.prefix(9))
    }

    private static let claveGustos = "tarjetas.gustos"
    private static func gustos() -> [String: Int] { UserDefaults.standard.dictionary(forKey: claveGustos) as? [String: Int] ?? [:] }
    fileprivate static func anotar(_ tipo: String) {
        var g = gustos()
        g[tipo, default: 0] += 1
        UserDefaults.standard.set(g, forKey: claveGustos)
    }
    private static func ordenar(_ l: [Tipo]) -> [Tipo] { l }

    @ViewBuilder
    private func tarjeta(_ t: Tipo) -> some View {
        switch t {
        case .ruleta:
            RuletaVista(estado: ruleta, alUsar: { detener() }, alTerminar: { reanudarLuego(20) })
        case .cancion(let c, let r, let clave):
            TarjetaHero(fondo: c.portadaUrl, razon: r, titulo: c.nombre, sub: c.artista, tipo: clave, destino: nil, textoVer: nil) {
                Reproductor.compartido.reproducirSuelta(c, contexto: "radio")
            }
        case .artista(let a, let porqueEscuchas):
            TarjetaHero(fondo: a.portadaUrl, razon: porqueEscuchas ? Razon(texto: "Porque escuchas", mini: a.portadaUrl, sujeto: a.nombre, redonda: true) : Razon(texto: "Artista para ti"),
                        titulo: a.nombre, sub: "Sus canciones, álbumes y artistas parecidos", tipo: "artista", destino: a.destino, textoVer: "Ver artista") {
                if let cs: [Cancion] = try? await API.get("/api/shuffle/artista/\(API.segmento(a.nombre))?cantidad=50"), !cs.isEmpty { Reproductor.compartido.reproducir(cs, contexto: "artista") }
            }
        case .album(let al):
            TarjetaHero(fondo: al.portadaUrl, razon: Razon(texto: "Más de", sujeto: al.artista), titulo: al.nombre,
                        sub: [al.artista, al.anio.map(String.init)].compactMap { $0 }.joined(separator: " · "), tipo: "album", destino: al.destino, textoVer: "Ver álbum") {
                if let a: Album = try? await API.get("/api/albumes/detalle?nombre=\(API.codificar(al.nombre))"), !a.canciones.isEmpty { Reproductor.compartido.reproducir(a.canciones, contexto: "album") }
            }
        case .mix(let m):
            TarjetaHero(fondo: m.portadas.first, razon: Razon(texto: "Hecho para ti"), titulo: m.titulo, sub: m.artistas.prefix(3).joined(separator: ", "),
                        tipo: "mix", destino: .mix(id: m.id, titulo: m.titulo), textoVer: "Ver mezcla") {
                if let cs: [Cancion] = try? await API.get("/api/mixes/\(API.segmento(m.id))?cantidad=50"), !cs.isEmpty { Reproductor.compartido.reproducir(cs, contexto: "mix") }
            }
        }
    }
}

/// La línea de la razón: «Porque te gusta [mini portada] Canción».
private struct LineaRazon: View {
    let razon: TarjetasInicio.Razon
    var body: some View {
        HStack(spacing: 7) {
            Text(razon.texto).foregroundStyle(.white.opacity(0.82))
            if let m = razon.mini {
                ImagenRemota(ruta: m, redonda: razon.redonda, pixeles: 80).frame(width: 20, height: 20)
                    .clipShape(razon.redonda ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 5)))
            }
            if let s = razon.sujeto { Text(s).fontWeight(.heavy).lineLimit(1) }
        }
        .font(.footnote.weight(.semibold))
    }
}

/// Una tarjeta grande: la portada de fondo, la razón, el nombre y la píldora «Reproducir».
private struct TarjetaHero: View {
    let fondo: String?
    let razon: TarjetasInicio.Razon
    let titulo: String
    let sub: String
    let tipo: String
    let destino: Destino?
    let textoVer: String?
    let reproducir: () async -> Void
    @State private var cargando = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ImagenRemota(ruta: fondo, pixeles: 900)
            LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.3),
                                   .init(color: .black.opacity(0.25), location: 0.55), .init(color: .black.opacity(0.85), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                LineaRazon(razon: razon)
                Text(titulo).font(.system(size: 30, weight: .heavy)).lineLimit(2).minimumScaleFactor(0.7).shadow(color: .black.opacity(0.4), radius: 10)
                if !sub.isEmpty { Text(sub).font(.subheadline).foregroundStyle(.white.opacity(0.78)).lineLimit(1) }
                HStack(spacing: 16) {
                    Button {
                        TarjetasInicio.anotar(tipo)
                        cargando = true
                        Task { await reproducir(); cargando = false }
                    } label: {
                        HStack(spacing: 6) {
                            if cargando { ProgressView().tint(.black).scaleEffect(0.8) } else { Image(systemName: "play.fill") }
                            Text("Reproducir")
                        }
                        .font(.subheadline.weight(.bold)).foregroundStyle(.black)
                        .padding(.horizontal, 16).frame(height: 36).background(.white.opacity(0.93), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    if let destino, let textoVer {
                        Button { TarjetasInicio.anotar(tipo); Navegacion.compartida.ir(destino) } label: {
                            Text(textoVer).font(.subheadline.weight(.bold)).foregroundStyle(.white.opacity(0.9))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 8)
            }
            .foregroundStyle(.white)
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.07)))
    }
}

// MARK: - La ruleta

/// Estado compartido de la ruleta (las copias del carrusel sin fin muestran lo mismo).
@MainActor @Observable
fileprivate final class EstadoRuleta {
    var candidatas: [Cancion] = []
    /// Posición del tambor, en portadas: la que queda frente al puntero.
    var reel: Double = 0
    var girando = false
    var elegida: Cancion?
    var chispas = false
    var golpe = 0
    var color1 = Color(red: 1, green: 0.36, blue: 0.54)
    var color2 = Color(red: 0.56, green: 0.49, blue: 1)
    @ObservationIgnored var extras: [Cancion] = []
    @ObservationIgnored private var pool: [Cancion] = []
    @ObservationIgnored private var cargado = Date.distantPast
    @ObservationIgnored private var ultimoColor = -1
    static let n = 10
    private var cantidad: Int { max(1, candidatas.count) }

    /// Me gusta + escuchado hace poco + lo más escuchado + favoritas olvidadas; solo con portada y sin repetidas.
    func canciones() async -> [Cancion] {
        if pool.isEmpty || Date().timeIntervalSince(cargado) > 120 {
            async let f: [Cancion]? = try? API.get("/api/usuario/favoritos")
            async let r: [Cancion]? = try? API.get("/api/usuario/recientes?limite=100")
            let todas = ((await f) ?? []) + ((await r) ?? []) + extras
            var vistos = Set<Int>()
            let nuevas = todas.filter { ($0.portadaUrl ?? "").isEmpty == false && vistos.insert($0.id).inserted }
            if !nuevas.isEmpty { pool = nuevas; cargado = Date() }
        }
        return pool
    }

    func preparar() async {
        let l = await canciones()
        guard candidatas.isEmpty, !l.isEmpty else { return }
        candidatas = Array(l.shuffled().prefix(Self.n))
        await colorear()
    }

    /// Dónde queda la portada i respecto al puntero: 0 enfrente, +1 la de abajo.
    func distancia(_ i: Int) -> Double {
        let n = Double(cantidad)
        var d = (Double(i) - reel).truncatingRemainder(dividingBy: n)
        if d < -n / 2 { d += n }
        if d >= n / 2 { d -= n }
        return d
    }

    private static func artistaBase(_ a: String) -> String {
        var t = a.lowercased()
        for sep in [",", " feat", " ft.", " & ", " x ", " y "] { if let r = t.range(of: sep) { t = String(t[..<r.lowerBound]) } }
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// Al azar pero variado: primero un artista que no salió en los últimos giros, luego una canción suya que no salió hace poco.
    private func elegir(_ l: [Cancion]) -> Cancion? {
        let d = UserDefaults.standard
        var ids = d.array(forKey: "ruleta.ids") as? [Int] ?? []
        var arts = d.stringArray(forKey: "ruleta.artistas") ?? []
        let porArtista = Dictionary(grouping: l) { Self.artistaBase($0.artista) }
        var artistas = Array(porArtista.keys)
        let frescos = artistas.filter { !arts.contains($0) }
        if !frescos.isEmpty { artistas = frescos }
        guard let art = artistas.randomElement(), let suyas = porArtista[art] else { return l.randomElement() }
        let nuevas = suyas.filter { !ids.contains($0.id) }
        guard let e = (nuevas.isEmpty ? suyas : nuevas).randomElement() else { return nil }
        ids = Array(([e.id] + ids.filter { $0 != e.id }).prefix(min(40, l.count / 2)))
        arts = Array(([art] + arts.filter { $0 != art }).prefix(min(8, max(0, porArtista.count - 1))))
        d.set(ids, forKey: "ruleta.ids"); d.set(arts, forKey: "ruleta.artistas")
        return e
    }

    private func colorear() async {
        let i = ((Int(reel.rounded()) % cantidad) + cantidad) % cantidad
        guard i != ultimoColor, candidatas.indices.contains(i), let ruta = candidatas[i].portadaUrl else { return }
        ultimoColor = i
        if let img = await CacheImagenes.compartida.imagen(CacheImagenes.rutaReducida(ruta, pixeles: 120)) {
            let c = ColoresPortada.calcular(img)
            withAnimation(.easeInOut(duration: 0.8)) { color1 = c.acento; color2 = c.acento.opacity(0.55) }
        }
    }

    /// Deriva despacio mientras espera.
    func derivar() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(33))
            if !girando, elegida == nil, candidatas.count > 1 {
                reel += 0.004
                if Int(reel * 250) % 25 == 0 { await colorear() }
            }
        }
    }

    func girar(alTerminar: @escaping () -> Void) async {
        let lista = await canciones()
        guard !girando, lista.count > 1, let e = elegir(lista) else { alTerminar(); return }
        girando = true
        elegida = nil
        chispas = false
        // Las portadas que no se ven se cambian por otras, para que cada giro traiga algo nuevo; la elegida entra escondida
        if candidatas.isEmpty { candidatas = Array(lista.shuffled().prefix(Self.n)) }
        var libres = lista.filter { s in s.id != e.id && !candidatas.contains { $0.id == s.id } }.shuffled()
        let escondidas = candidatas.indices.filter { abs(distancia($0)) > 2.5 }
        for i in escondidas where !libres.isEmpty { candidatas[i] = libres.removeLast() }
        var w = candidatas.firstIndex { $0.id == e.id } ?? -1
        if w < 0 { w = escondidas.randomElement() ?? 0; candidatas[w] = e }
        // Un largo distinto cada vez (de 3,5 a 9 s): vueltas completas primero y luego hasta la ganadora
        let dur = Double.random(in: 3.5...9)
        let inicio = reel
        let vueltas = Double(cantidad * max(2, Int(dur * 5 / Double(cantidad))))
        let resto = (Double(w) - (inicio + vueltas)).truncatingRemainder(dividingBy: Double(cantidad))
        let destino = inicio + vueltas + (resto < 0 ? resto + Double(cantidad) : resto)
        let t0 = Date()
        var ultimo = Int(inicio)
        let clic = UISelectionFeedbackGenerator()
        clic.prepare()
        while true {
            let p = min(1, Date().timeIntervalSince(t0) / dur)
            reel = inicio + (destino - inicio) * (1 - pow(1 - p, 2.4))
            let r = Int(reel.rounded())
            if r != ultimo {
                ultimo = r
                clic.selectionChanged()
                AudioServicesPlaySystemSound(1104)
                golpe += 1
                Task { await colorear() }
            }
            if p >= 1 { break }
            try? await Task.sleep(for: .milliseconds(16))
        }
        reel = destino.rounded()
        girando = false
        withAnimation(.spring(duration: 0.5, bounce: 0.5)) { elegida = e; chispas = true }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        AudioServicesPlaySystemSound(1057)
        // Suena sola y sigue con su radio
        Reproductor.compartido.reproducirSuelta(e, contexto: "radio")
        TarjetasInicio.anotar("ruleta")
        alTerminar()
    }
}

private struct RuletaVista: View {
    let estado: EstadoRuleta
    let alUsar: () -> Void
    let alTerminar: () -> Void
    @State private var deriva = false

    var body: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 0) {
                GeometryReader { area in
                    let foco = max(1, min(166, area.size.height * 0.63, area.size.width * 0.60))
                    ZStack {
                        tambor(foco: foco)
                        puntero.offset(x: -foco / 2 - 21)
                        chispas
                    }
                    .frame(width: area.size.width, height: area.size.height)
                    .clipped()
                }
                textos.padding(.horizontal, 20).padding(.bottom, 18)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .background { fondo }
        }
        .foregroundStyle(.white)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.08)))
        .task { await estado.preparar() }
        .task { await estado.derivar() }
        .onAppear { withAnimation(.easeInOut(duration: 12).repeatForever(autoreverses: true)) { deriva = true } }
    }

    private var fondo: some View {
        ZStack {
            Color(red: 0.05, green: 0.02, blue: 0.08)
            Circle().fill(estado.color1).frame(width: 300).blur(radius: 60).opacity(0.6)
                .offset(x: deriva ? 90 : 140, y: deriva ? -150 : -90)
            Circle().fill(estado.color2).frame(width: 280).blur(radius: 60).opacity(0.55)
                .offset(x: deriva ? -140 : -90, y: deriva ? 170 : 120)
        }
    }

    private func tambor(foco: CGFloat) -> some View {
        let resto = foco * 0.68
        let pitch = resto + 9
        return ZStack {
            ForEach(Array(estado.candidatas.enumerated()), id: \.offset) { i, c in
                let d = estado.distancia(i)
                let cerca = max(0, 1 - abs(d))
                let lado = resto + (foco - resto) * cerca
                let extra = (d < 0 ? -1 : 1) * (foco - resto) / 2 * min(1, abs(d))
                let enfrente = abs(d) < 0.5
                Portada(ruta: c.portadaUrl, tamano: lado, radio: 18)
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(enfrente ? 0.9 : 0), lineWidth: 3))
                    .shadow(color: enfrente && estado.elegida != nil ? estado.color1 : .black.opacity(0.5), radius: enfrente && estado.elegida != nil ? 22 : 12, y: 6)
                    .scaleEffect(enfrente && estado.chispas ? 1.06 : 1)
                    .offset(y: d * pitch + extra)
                    .opacity(abs(d) > 2.6 ? 0 : min(1, 1 - max(0, abs(d) - 1.6) * 0.8))
                    .zIndex(10 - abs(d))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.10),
                                     .init(color: .black, location: 0.90), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
    }

    private var puntero: some View {
        Triangulo().fill(Color(red: 1, green: 0.42, blue: 0.36)).frame(width: 22, height: 28).rotationEffect(.degrees(90))
            .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
            .keyframeAnimator(initialValue: 0.0, trigger: estado.golpe) { v, a in
                v.rotationEffect(.degrees(-a), anchor: .trailing).offset(x: -a / 4)
            } keyframes: { _ in
                KeyframeTrack { CubicKeyframe(16, duration: 0.03); SpringKeyframe(0, duration: 0.2, spring: .bouncy) }
            }
    }

    private var chispas: some View {
        ZStack {
            ForEach(0..<12, id: \.self) { i in
                let a = Double(i) / 12 * 2 * .pi
                Circle().fill(Color(hue: Double(i) / 12, saturation: 0.9, brightness: 1)).frame(width: 8, height: 8)
                    .offset(x: estado.chispas ? cos(a) * 120 : 0, y: estado.chispas ? sin(a) * 120 : 0)
                    .opacity(estado.chispas ? 0 : (estado.elegida == nil ? 0 : 1))
                    .animation(estado.chispas ? .easeOut(duration: 1) : nil, value: estado.chispas)
            }
        }
        .allowsHitTesting(false)
    }

    private var textos: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("La ruleta", systemImage: "sparkles").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.82))
            Text(estado.girando ? "Girando…" : estado.elegida?.nombre ?? "¿Qué suena ahora?")
                .font(.system(size: 28, weight: .heavy)).lineLimit(2).minimumScaleFactor(0.7)
            Text(estado.girando ? "Buscando entre tus Me gusta y lo que escuchas"
                 : estado.elegida.map { $0.artista } ?? "Gira y el azar elige una canción de tus Me gusta y lo que escuchas")
                .font(.subheadline).foregroundStyle(.white.opacity(0.78)).lineLimit(2)
            Button {
                alUsar()
                Task { await estado.girar(alTerminar: alTerminar) }
            } label: {
                Label(estado.elegida == nil ? "Girar" : "Otra vez", systemImage: "arrow.trianglehead.2.clockwise")
                    .font(.subheadline.weight(.bold)).foregroundStyle(Color(red: 0.1, green: 0.02, blue: 0.06))
                    .padding(.horizontal, 16).frame(height: 36)
                    .background(LinearGradient(colors: [Color(red: 1, green: 0.36, blue: 0.54), Color(red: 1, green: 0.7, blue: 0.25)], startPoint: .leading, endPoint: .trailing), in: Capsule())
                    .shadow(color: Color(red: 1, green: 0.36, blue: 0.54).opacity(0.45), radius: 10, y: 4)
            }
            .buttonStyle(.plain).disabled(estado.girando).padding(.top, 8)
        }
    }
}

private struct Triangulo: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}
