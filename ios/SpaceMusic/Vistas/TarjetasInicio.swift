import SwiftUI

/// Tarjetas del inicio (arriba, en el lugar del Mix destacado; como la web, tarjetas-inicio.js): pasan solas y sin fin
/// recomendando el Mix del día, artistas, álbumes y canciones, y «La ruleta»: una máquina de discos cuya tira de portadas corre y frena en una
/// azar una canción de tus Me gusta, una playlist o un álbum, y la pone a sonar. Al tocarlas se detienen; siguen unos
/// segundos después. El orden aprende: los tipos de tarjeta que más tocas salen primero.
struct TarjetasInicio: View {
    let inicio: Inicio

    fileprivate enum Tipo: Equatable {
        case ruleta, mix(Mix), artista(Artista), album(Album), cancion(Cancion)
        var clave: String {
            switch self { case .ruleta: "ruleta"; case .mix: "mix"; case .artista: "artista"; case .album: "album"; case .cancion: "cancion" }
        }
        static func == (a: Tipo, b: Tipo) -> Bool { a.clave == b.clave }
    }

    @State private var tipos: [Tipo] = []
    /// Posición en la lista con copias: [última] + tarjetas + [primera] (así se puede seguir sin fin hacia los dos lados).
    @State private var pos = 1
    @State private var quieta = false
    @State private var soltar: Task<Void, Never>?
    @State private var ruleta = EstadoRuleta()

    static func suficientes(_ i: Inicio) -> Bool { armar(i).count > 1 }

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
                .frame(height: 250)
                .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in detener() }.onEnded { _ in reanudarLuego() })
                .onChange(of: pos) { _, nueva in
                    // En una copia: se salta (sin animación) a la tarjeta real
                    if nueva == 0 || nueva == n + 1 {
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(380))
                            var t = Transaction(); t.disablesAnimations = true
                            withTransaction(t) { pos = nueva == 0 ? n : 1 }
                        }
                    }
                }
                HStack(spacing: 6) {
                    let actual = ((pos - 1) % n + n) % n
                    ForEach(0..<n, id: \.self) { i in
                        Capsule().fill(.white.opacity(i == actual ? 0.85 : 0.25)).frame(width: i == actual ? 18 : 7, height: 7)
                    }
                }
                .animation(.easeInOut(duration: 0.3), value: pos)
            }
        }
        .onAppear { if tipos.isEmpty { tipos = Self.ordenar(Self.armar(inicio));  } }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6.5))
                if Task.isCancelled { return }
                if !quieta, !ruleta.girando, tipos.count > 1 { withAnimation(.easeInOut(duration: 0.6)) { pos += 1 } }
            }
        }
    }

    private func detener() { quieta = true; soltar?.cancel() }
    private func reanudarLuego() {
        soltar?.cancel()
        soltar = Task { try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled { quieta = false } }
    }

    // MARK: Qué tarjetas hay y en qué orden

    fileprivate static func armar(_ i: Inicio) -> [Tipo] {
        var r: [Tipo] = []
        // La ruleta elige de tus Me gusta y de lo que escuchaste hace poco
        if Biblioteca.compartida.favoritos.count > 1 || !i.recientes.isEmpty { r.append(.ruleta) }
        r += i.mixes.prefix(2).map { .mix($0) }
        r += i.artistas.shuffled().prefix(2).map { .artista($0) }
        r += i.albumesRecientes.filter { $0.nombre.lowercased() != "single" }.shuffled().prefix(2).map { .album($0) }
        var vistos = Set<Int>()
        r += (i.tendencias + i.top + i.recienAgregadas).shuffled().filter { vistos.insert($0.id).inserted }.prefix(2).map { .cancion($0) }
        return r
    }

    private static let claveGustos = "tarjetas.gustos"
    fileprivate static func anotar(_ tipo: String) {
        var g = UserDefaults.standard.dictionary(forKey: claveGustos) as? [String: Int] ?? [:]
        g[tipo, default: 0] += 1
        UserDefaults.standard.set(g, forKey: claveGustos)
    }

    /// Primero los tipos que más tocas (a igualdad, la ruleta y el mix delante), sin repetir el mismo tipo seguido.
    private static func ordenar(_ l: [Tipo]) -> [Tipo] {
        let g = UserDefaults.standard.dictionary(forKey: claveGustos) as? [String: Int] ?? [:]
        let base = ["ruleta": 3, "mix": 2, "artista": 1, "album": 1, "cancion": 1]
        var orden = l.enumerated().sorted { a, b in
            let pa = (g[a.element.clave] ?? 0) * 3 + (base[a.element.clave] ?? 0)
            let pb = (g[b.element.clave] ?? 0) * 3 + (base[b.element.clave] ?? 0)
            return pa != pb ? pa > pb : a.offset < b.offset
        }.map(\.element)
        var final: [Tipo] = []
        while !orden.isEmpty {
            let i = orden.firstIndex { $0.clave != final.last?.clave } ?? 0
            final.append(orden.remove(at: i))
        }
        return final
    }

    @ViewBuilder
    private func tarjeta(_ t: Tipo) -> some View {
        switch t {
        case .ruleta:
            RuletaVista(estado: ruleta, alUsar: { detener() }, alTerminar: { reanudarLuego() })
        case .mix(let m):
            TarjetaRecomendacion(color: Color(red: 0.36, green: 0.23, blue: 0.69), icono: "sparkles", eyebrow: m.id == inicio.mixes.first?.id ? "Mix del día" : "Hecho para ti",
                                 titulo: m.titulo, sub: m.artistas.prefix(3).joined(separator: ", "), destino: .mix(id: m.id, titulo: m.titulo), tipo: "mix") {
                Portada(ruta: m.portadas.first, tamano: 130, radio: 14, icono: "sparkles")
            } reproducir: {
                if let cs: [Cancion] = try? await API.get("/api/mixes/\(API.segmento(m.id))?cantidad=50"), !cs.isEmpty { Reproductor.compartido.reproducir(cs, contexto: "mix") }
            }
        case .artista(let a):
            TarjetaRecomendacion(color: Color(red: 0.12, green: 0.44, blue: 0.42), icono: "music.mic", eyebrow: "Artista para ti",
                                 titulo: a.nombre, sub: "Sus canciones, álbumes y artistas parecidos", destino: a.destino, tipo: "artista") {
                ImagenRemota(ruta: a.portadaUrl, icono: "music.mic", redonda: true).frame(width: 130, height: 130).clipShape(Circle())
            } reproducir: {
                if let cs: [Cancion] = try? await API.get("/api/shuffle/artista/\(API.segmento(a.nombre))?cantidad=50"), !cs.isEmpty { Reproductor.compartido.reproducir(cs, contexto: "artista") }
            }
        case .album(let al):
            TarjetaRecomendacion(color: Color(red: 0.54, green: 0.29, blue: 0.12), icono: "square.stack", eyebrow: "Álbum recomendado",
                                 titulo: al.nombre, sub: [al.artista, al.anio.map(String.init)].compactMap { $0 }.joined(separator: " · "), destino: al.destino, tipo: "album") {
                Portada(ruta: al.portadaUrl, tamano: 130, radio: 14, icono: "square.stack")
            } reproducir: {
                if let a: Album = try? await API.get("/api/albumes/detalle?nombre=\(API.codificar(al.nombre))"), !a.canciones.isEmpty { Reproductor.compartido.reproducir(a.canciones, contexto: "album") }
            }
        case .cancion(let c):
            TarjetaRecomendacion(color: Color(red: 0.48, green: 0.14, blue: 0.31), icono: "music.note", eyebrow: "Canción para ti",
                                 titulo: c.nombre, sub: c.artista, destino: nil, tipo: "cancion") {
                Portada(ruta: c.portadaUrl, tamano: 130, radio: 14)
            } reproducir: {
                Reproductor.compartido.reproducirSuelta(c, contexto: "inicio")
            }
        }
    }
}

/// Una tarjeta de recomendación: arte, qué es, nombre, detalle y «Reproducir».
private struct TarjetaRecomendacion<Arte: View>: View {
    let color: Color
    let icono: String
    let eyebrow: String
    let titulo: String
    let sub: String
    let destino: Destino?
    let tipo: String
    @ViewBuilder var arte: () -> Arte
    let reproducir: () async -> Void
    @State private var cargando = false

    var body: some View {
        HStack(spacing: 16) {
            if let destino {
                Button { TarjetasInicio.anotar(tipo); Navegacion.compartida.ir(destino) } label: { arte() }.buttonStyle(.plain)
            } else { arte() }
            VStack(alignment: .leading, spacing: 5) {
                Label(eyebrow, systemImage: icono).font(.caption.weight(.heavy)).textCase(.uppercase).foregroundStyle(.white.opacity(0.78))
                Text(titulo).font(.title2.weight(.bold)).lineLimit(2).minimumScaleFactor(0.8)
                Text(sub).font(.subheadline).foregroundStyle(.white.opacity(0.74)).lineLimit(2)
                Button {
                    TarjetasInicio.anotar(tipo)
                    cargando = true
                    Task { await reproducir(); cargando = false }
                } label: {
                    HStack(spacing: 6) {
                        if cargando { ProgressView().tint(.black) } else { Image(systemName: "play.fill") }
                        Text("Reproducir")
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 18).frame(height: 40).background(.white, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RadialGradient(colors: [color, color.opacity(0.45), Color(white: 0.05)], center: .topLeading, startRadius: 10, endRadius: 420),
                    in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.07)))
    }
}

// MARK: - La ruleta

/// Estado compartido de la ruleta (las copias del carrusel sin fin muestran lo mismo).
@MainActor @Observable
fileprivate final class EstadoRuleta {
    var tira: [Cancion] = []
    /// Posición de la tira (en portadas): la que queda en el centro de la ventana.
    var posicion: Double = 1
    var girando = false
    var elegida: Cancion?
    var color = Color(red: 0.76, green: 0.09, blue: 0.36)
    var chispas = false
    @ObservationIgnored private var pool: [Cancion] = []
    @ObservationIgnored private var cargado = Date.distantPast
    static let largo = 30

    /// Me gusta + escuchado hace poco, sin repetidas ni en vivo.
    func canciones() async -> [Cancion] {
        if pool.isEmpty || Date().timeIntervalSince(cargado) > 120 {
            async let f: [Cancion]? = try? API.get("/api/usuario/favoritos")
            async let r: [Cancion]? = try? API.get("/api/usuario/recientes?limite=100")
            let todas = ((await f) ?? []) + ((await r) ?? [])
            var vistos = Set<Int>()
            let nuevas = todas.filter { vistos.insert($0.id).inserted }
            if !nuevas.isEmpty { pool = nuevas; cargado = Date() }
        }
        return pool
    }

    func muestra() async {
        let l = await canciones()
        guard !l.isEmpty, !girando, tira.isEmpty else { return }
        tira = Array(l.shuffled().prefix(3))
        posicion = 1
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

    func girar(alTerminar: @escaping () -> Void) async {
        let lista = await canciones()
        guard !girando, let e = elegir(lista) else { alTerminar(); return }
        let k = Self.largo - 2
        var nueva = (0..<Self.largo).map { _ in lista.randomElement() ?? e }
        nueva[k] = e
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { tira = nueva; posicion = 1; elegida = nil; chispas = false }
        girando = true
        try? await Task.sleep(for: .milliseconds(60))
        // Corre y frena justo en la elegida
        withAnimation(.timingCurve(0.12, 0.8, 0.16, 1, duration: 4)) { posicion = Double(k) }
        try? await Task.sleep(for: .seconds(4.05))
        girando = false
        withAnimation(.spring(duration: 0.5)) { elegida = e; chispas = true }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        // Suena sola: la elegida y después el resto al azar
        Reproductor.compartido.reproducir([e] + lista.filter { $0.id != e.id }.shuffled(), desde: 0, contexto: "ruleta")
        TarjetasInicio.anotar("ruleta")
        if let ruta = e.portadaUrl {
            var img = await CacheImagenes.compartida.imagen(CacheImagenes.rutaReducida(ruta, pixeles: 120))
            if img == nil { img = await CacheImagenes.compartida.imagen(ruta) }
            if let img { withAnimation(.easeInOut(duration: 0.8)) { color = ColoresPortada.calcular(img).acento } }
        }
        alTerminar()
    }
}

private struct RuletaVista: View {
    let estado: EstadoRuleta
    let alUsar: () -> Void
    let alTerminar: () -> Void
    @State private var brillo = false
    @State private var focos = false

    var body: some View {
        HStack(spacing: 16) {
            maquina
            VStack(alignment: .leading, spacing: 5) {
                Label("La ruleta", systemImage: "sparkles").font(.caption.weight(.heavy)).textCase(.uppercase).foregroundStyle(.white.opacity(0.8))
                Text(estado.girando ? "Girando…" : estado.elegida?.nombre ?? "¿Qué suena ahora?").font(.title3.weight(.bold)).lineLimit(2)
                Text(estado.girando ? "Buscando entre tus Me gusta y lo que escuchaste"
                     : estado.elegida.map { $0.artista } ?? "Una canción al azar de tus Me gusta y de lo que escuchaste hace poco")
                    .font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(3)
                Button {
                    alUsar()
                    Task { await estado.girar(alTerminar: alTerminar) }
                } label: {
                    Label(estado.elegida == nil ? "Girar" : "Otra vez", systemImage: "arrow.trianglehead.2.clockwise")
                        .font(.subheadline.weight(.bold)).foregroundStyle(Color(red: 0.1, green: 0.02, blue: 0.06))
                        .padding(.horizontal, 16).frame(height: 40)
                        .background(LinearGradient(colors: [Color(red: 1, green: 0.24, blue: 0.5), Color(red: 1, green: 0.7, blue: 0.25)], startPoint: .leading, endPoint: .trailing), in: Capsule())
                        .shadow(color: Color(red: 1, green: 0.24, blue: 0.5).opacity(0.5), radius: 10, y: 4)
                }
                .buttonStyle(.plain).disabled(estado.girando).padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                RadialGradient(colors: [estado.color, estado.color.opacity(0.5), Color(red: 0.05, green: 0.02, blue: 0.08)], center: .topLeading, startRadius: 10, endRadius: 420)
                AngularGradient(colors: [.clear, .white.opacity(0.14), .clear, .clear, .white.opacity(0.1), .clear], center: .center)
                    .rotationEffect(.degrees(brillo ? 360 : 0)).scaleEffect(2.2).blendMode(.plusLighter)
            }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        )
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.08)))
        .onAppear {
            withAnimation(.linear(duration: 9).repeatForever(autoreverses: false)) { brillo = true }
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { focos = true }
            Task { await estado.muestra() }
        }
    }

    /// Máquina de discos: marco con luces, franja de colores arriba y una ventana donde corre la tira de portadas.
    private var maquina: some View {
        let paso: CGFloat = 112, alto: CGFloat = 102, ventana: CGFloat = 150
        return ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.23, green: 0.07, blue: 0.25), Color(red: 0.08, green: 0.02, blue: 0.11)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.15), lineWidth: 1.5))
                .shadow(color: estado.color.opacity(0.7), radius: 16)
            // Franja de colores
            Capsule().fill(LinearGradient(colors: [.pink, .orange, .yellow, .green, .cyan, .purple], startPoint: .leading, endPoint: .trailing))
                .frame(width: 96, height: 4).shadow(color: .pink.opacity(0.8), radius: 4).offset(y: -84)
            // Luces a los lados
            HStack {
                columnaLuces(par: true)
                Spacer()
                columnaLuces(par: false)
            }
            .padding(.horizontal, 5).padding(.vertical, 22)
            // Ventana con la tira
            ZStack(alignment: .top) {
                VStack(spacing: paso - alto) {
                    ForEach(Array(estado.tira.enumerated()), id: \.offset) { i, c in
                        Portada(ruta: c.portadaUrl, tamano: alto, radio: 11)
                            .shadow(color: i == EstadoRuleta.largo - 2 && estado.elegida != nil ? estado.color : .black.opacity(0.5), radius: 10)
                            .scaleEffect(i == EstadoRuleta.largo - 2 && estado.elegida != nil ? 1.06 : 1)
                    }
                }
                .offset(y: -CGFloat(estado.posicion) * paso + (ventana - alto) / 2)
                .blur(radius: estado.girando ? 1.2 : 0)
            }
            .frame(width: 124, height: ventana, alignment: .top)
            .clipped()
            .background(Color(red: 0.02, green: 0.01, blue: 0.04))
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2), .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.8), lineWidth: 2).frame(width: alto + 6, height: alto + 6))
            // Chispas al elegir
            ForEach(0..<10, id: \.self) { i in
                let a = Double(i) / 10 * 2 * .pi
                Circle().fill(Color(hue: Double(i) / 10, saturation: 0.9, brightness: 1)).frame(width: 7, height: 7)
                    .offset(x: estado.chispas ? cos(a) * 95 : 0, y: estado.chispas ? sin(a) * 105 : 0)
                    .opacity(estado.chispas ? 0 : (estado.elegida == nil ? 0 : 1))
                    .animation(estado.chispas ? .easeOut(duration: 0.9) : nil, value: estado.chispas)
            }
        }
        .frame(width: 150, height: 190)
    }

    private func columnaLuces(par: Bool) -> some View {
        VStack {
            ForEach(0..<6, id: \.self) { i in
                let encendida = (i % 2 == 0) == par ? focos : !focos
                Circle().fill(Color(red: 1, green: 0.83, blue: 0.42)).frame(width: 6, height: 6)
                    .opacity(encendida ? 1 : 0.25)
                    .shadow(color: .orange.opacity(encendida ? 0.9 : 0), radius: 4)
                if i < 5 { Spacer(minLength: 0) }
            }
        }
        .animation(estado.girando ? .easeInOut(duration: 0.15) : .default, value: focos)
    }
}
