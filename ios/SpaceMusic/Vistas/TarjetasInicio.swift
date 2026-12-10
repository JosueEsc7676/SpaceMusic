import SwiftUI

/// Tarjetas del inicio (arriba, en el lugar del Mix destacado; como la web, tarjetas-inicio.js): pasan solas y sin fin
/// recomendando el Mix del día, artistas, álbumes y canciones, y «La ruleta»: una rueda de portadas que gira y elige al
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
        .onAppear { if tipos.isEmpty { tipos = Self.ordenar(Self.armar(inicio)); ruleta.fuentes = Self.fuentes(inicio) } }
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

    fileprivate static func fuentes(_ i: Inicio) -> [FuenteRuleta] {
        var f: [FuenteRuleta] = []
        if Biblioteca.compartida.favoritos.count > 1 { f.append(FuenteRuleta(nombre: "Me gusta", ruta: "/api/usuario/favoritos", esLista: true)) }
        for p in Biblioteca.compartida.playlists.filter({ $0.propia && $0.cancionesCount > 1 }).prefix(3) {
            f.append(FuenteRuleta(nombre: p.nombre, ruta: "/api/playlists/\(p.id)", esLista: false))
        }
        if let al = i.albumesRecientes.first(where: { $0.nombre.lowercased() != "single" }) {
            f.append(FuenteRuleta(nombre: al.nombre, ruta: "/api/albumes/detalle?nombre=\(API.codificar(al.nombre))", esLista: false))
        }
        return f
    }

    fileprivate static func armar(_ i: Inicio) -> [Tipo] {
        var r: [Tipo] = []
        if !fuentes(i).isEmpty { r.append(.ruleta) }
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

fileprivate struct FuenteRuleta: Equatable { let nombre: String; let ruta: String; let esLista: Bool }

/// Estado compartido de la ruleta (las copias del carrusel sin fin muestran lo mismo).
@MainActor @Observable
fileprivate final class EstadoRuleta {
    var fuentes: [FuenteRuleta] = []
    var fuente = 0
    var rueda: [Cancion] = []
    var angulo: Double = 0
    var girando = false
    var elegida: Cancion?
    var color = Color(red: 0.76, green: 0.09, blue: 0.36)
    var chispas = false
    @ObservationIgnored var listas: [Int: [Cancion]] = [:]
    static let n = 10

    private struct ConCanciones: Decodable { let canciones: [Cancion] }

    func canciones() async -> [Cancion] {
        if let l = listas[fuente] { return l }
        guard fuentes.indices.contains(fuente) else { return [] }
        let f = fuentes[fuente]
        var l: [Cancion] = []
        if f.esLista { l = (try? await API.get(f.ruta)) ?? [] }
        else if let x: ConCanciones = try? await API.get(f.ruta) { l = x.canciones }
        listas[fuente] = l
        return l
    }

    func muestra() async {
        let l = await canciones()
        guard !l.isEmpty, !girando else { return }
        let m = l.shuffled()
        rueda = (0..<Self.n).map { m[$0 % m.count] }
    }

    func girar(alTerminar: @escaping () -> Void) async {
        let lista = await canciones()
        guard let e = lista.randomElement(), !girando else { alTerminar(); return }
        let k = Int.random(in: 0..<Self.n)
        rueda = (0..<Self.n).map { $0 == k ? e : (lista.randomElement() ?? e) }
        elegida = nil
        chispas = false
        girando = true
        // 5 vueltas y frena con la elegida arriba, bajo la flecha
        let paso = 360.0 / Double(Self.n)
        let base = angulo - angulo.truncatingRemainder(dividingBy: 360)
        withAnimation(.timingCurve(0.12, 0.68, 0.14, 1, duration: 4.1)) { angulo = base + 360 * 5 + (360 - paso * Double(k)) }
        try? await Task.sleep(for: .seconds(4.15))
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

    var body: some View {
        HStack(spacing: 16) {
            rueda.frame(width: 170, height: 170)
            VStack(alignment: .leading, spacing: 5) {
                Label("La ruleta", systemImage: "sparkles").font(.caption.weight(.heavy)).textCase(.uppercase).foregroundStyle(.white.opacity(0.8))
                Text(estado.girando ? "Girando…" : estado.elegida?.nombre ?? "¿Qué suena ahora?").font(.title3.weight(.bold)).lineLimit(2)
                Text(estado.girando ? "Eligiendo de \(estado.fuentes.indices.contains(estado.fuente) ? estado.fuentes[estado.fuente].nombre : "")"
                     : estado.elegida.map { $0.artista } ?? "Gira y el azar elige y pone a sonar una canción")
                    .font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(2)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(estado.fuentes.enumerated()), id: \.offset) { i, f in
                            Button {
                                estado.fuente = i
                                Task { await estado.muestra() }
                            } label: {
                                Text(f.nombre).font(.caption.weight(.bold)).lineLimit(1).padding(.horizontal, 10).frame(height: 26)
                                    .foregroundStyle(i == estado.fuente ? Color.black : .white)
                                    .background(i == estado.fuente ? AnyShapeStyle(.white) : AnyShapeStyle(.black.opacity(0.25)), in: Capsule())
                            }.buttonStyle(.plain).disabled(estado.girando)
                        }
                    }
                }
                Button {
                    alUsar()
                    Task { await estado.girar(alTerminar: alTerminar) }
                } label: {
                    Label(estado.elegida == nil ? "Girar la ruleta" : "Otra vez", systemImage: "arrow.trianglehead.2.clockwise")
                        .font(.subheadline.weight(.bold)).foregroundStyle(Color(red: 0.1, green: 0.02, blue: 0.06))
                        .padding(.horizontal, 16).frame(height: 40)
                        .background(LinearGradient(colors: [Color(red: 1, green: 0.24, blue: 0.5), Color(red: 1, green: 0.7, blue: 0.25)], startPoint: .leading, endPoint: .trailing), in: Capsule())
                        .shadow(color: Color(red: 1, green: 0.24, blue: 0.5).opacity(0.5), radius: 10, y: 4)
                }
                .buttonStyle(.plain).disabled(estado.girando).padding(.top, 4)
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
            if estado.rueda.isEmpty { Task { await estado.muestra() } }
        }
    }

    private var rueda: some View {
        ZStack {
            // Aro de colores
            Circle().strokeBorder(AngularGradient(colors: [.pink, .orange, .yellow, .green, .cyan, .purple, .pink], center: .center), lineWidth: 6)
                .hueRotation(.degrees(brillo ? 360 : 0))
                .shadow(color: .pink.opacity(0.6), radius: 10)
            Circle().fill(.black.opacity(0.35)).padding(8)
            // Portadas alrededor
            ZStack {
                ForEach(Array(estado.rueda.enumerated()), id: \.offset) { i, c in
                    Portada(ruta: c.portadaUrl, tamano: 42, radio: 9)
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.3), lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
                        .offset(y: -56)
                        .rotationEffect(.degrees(360.0 / Double(EstadoRuleta.n) * Double(i)))
                }
            }
            .rotationEffect(.degrees(estado.angulo))
            // Centro: la elegida (o el ícono)
            ZStack {
                if let e = estado.elegida {
                    Portada(ruta: e.portadaUrl, tamano: 62, radio: 31)
                } else {
                    Circle().fill(RadialGradient(colors: [.white, Color(red: 1, green: 0.82, blue: 0.9), Color(red: 1, green: 0.24, blue: 0.5)], center: .topLeading, startRadius: 2, endRadius: 60))
                    Image(systemName: "shuffle").font(.title2.weight(.bold)).foregroundStyle(Color(red: 0.16, green: 0.02, blue: 0.08))
                }
            }
            .frame(width: 62, height: 62)
            .clipShape(Circle())
            .overlay(Circle().stroke(.white, lineWidth: 3.5))
            .shadow(color: estado.elegida == nil ? .black.opacity(0.5) : estado.color, radius: estado.elegida == nil ? 8 : 18)
            .scaleEffect(estado.elegida != nil ? 1.18 : (estado.girando ? 0.92 : 1))
            // Chispas al elegir
            ForEach(0..<10, id: \.self) { i in
                let a = Double(i) / 10 * 2 * .pi
                Circle().fill(Color(hue: Double(i) / 10, saturation: 0.9, brightness: 1)).frame(width: 7, height: 7)
                    .offset(x: estado.chispas ? cos(a) * 92 : 0, y: estado.chispas ? sin(a) * 92 : 0)
                    .opacity(estado.chispas ? 0 : 1)
                    .animation(estado.chispas ? .easeOut(duration: 0.9) : nil, value: estado.chispas)
                    .opacity(estado.elegida == nil && !estado.chispas ? 0 : 1)
            }
            // Flecha
            Triangulo().fill(.white).frame(width: 22, height: 20).rotationEffect(.degrees(180))
                .shadow(color: .black.opacity(0.6), radius: 3, y: 2)
                .rotationEffect(.degrees(estado.girando ? 8 : 0), anchor: .top)
                .animation(estado.girando ? .easeInOut(duration: 0.12).repeatForever(autoreverses: true) : .default, value: estado.girando)
                .offset(y: -88)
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
