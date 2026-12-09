import SwiftUI

/// Tarjetas del inicio (como la web, tarjetas-inicio.js): pasan solas recomendando el mix del día, un artista, un álbum
/// o una canción, y la «Ruleta de Me gusta» gira las portadas de tus favoritas y elige una al azar.
/// Al tocarlas se quedan quietas; vuelven a moverse unos segundos después de soltarlas.
struct TarjetasInicio: View {
    let inicio: Inicio

    private enum Tipo { case ruleta, mix(Mix), artista(Artista), album(Album), cancion(Cancion) }

    @State private var actual: Int? = 0
    @State private var quieta = false
    @State private var soltar: Task<Void, Never>?
    @State private var tipos: [Tipo] = []

    var body: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(Array(tipos.enumerated()), id: \.offset) { i, t in
                        tarjeta(t)
                            .containerRelativeFrame(.horizontal) { ancho, _ in ancho - 40 }
                            .id(i)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $actual)
            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in detener() }.onEnded { _ in reanudarLuego() })
            HStack(spacing: 6) {
                ForEach(tipos.indices, id: \.self) { i in
                    Capsule().fill(.white.opacity(i == (actual ?? 0) ? 0.85 : 0.25))
                        .frame(width: i == (actual ?? 0) ? 18 : 7, height: 7)
                        .onTapGesture { withAnimation { actual = i } }
                }
            }
            .animation(.easeInOut(duration: 0.3), value: actual)
        }
        .onAppear { if tipos.isEmpty { tipos = armar() } }
        .task {
            // Pasan solas cada 6,5 s mientras nadie las toca
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6.5))
                if Task.isCancelled { return }
                if !quieta, tipos.count > 1 { withAnimation(.easeInOut(duration: 0.6)) { actual = ((actual ?? 0) + 1) % tipos.count } }
            }
        }
    }

    private func detener() { quieta = true; soltar?.cancel() }
    private func reanudarLuego() {
        soltar?.cancel()
        soltar = Task { try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled { quieta = false } }
    }

    private func armar() -> [Tipo] {
        var r: [Tipo] = []
        if Biblioteca.compartida.favoritos.count > 1 { r.append(.ruleta) }
        if let m = inicio.mixes.first { r.append(.mix(m)) }
        if let a = inicio.artistas.randomElement() { r.append(.artista(a)) }
        if let al = inicio.albumesRecientes.filter({ $0.nombre.lowercased() != "single" }).randomElement() { r.append(.album(al)) }
        if let c = (inicio.tendencias + inicio.top + inicio.recienAgregadas).randomElement() { r.append(.cancion(c)) }
        return r.count > 1 ? r : []
    }

    @ViewBuilder
    private func tarjeta(_ t: Tipo) -> some View {
        switch t {
        case .ruleta:
            RuletaMeGusta(alUsar: { detener() }, alTerminar: { reanudarLuego() })
        case .mix(let m):
            TarjetaRecomendacion(color: Color(red: 0.36, green: 0.23, blue: 0.69), icono: "sparkles", eyebrow: "Mix del día",
                                 titulo: m.titulo, sub: m.artistas.prefix(3).joined(separator: ", "), destino: .mix(id: m.id, titulo: m.titulo)) {
                Portada(ruta: m.portadas.first, tamano: 110, radio: 12, icono: "sparkles")
            } reproducir: {
                if let cs: [Cancion] = try? await API.get("/api/mixes/\(API.segmento(m.id))?cantidad=50"), !cs.isEmpty { Reproductor.compartido.reproducir(cs, contexto: "mix") }
            }
        case .artista(let a):
            TarjetaRecomendacion(color: Color(red: 0.12, green: 0.44, blue: 0.42), icono: "music.mic", eyebrow: "Artista para ti",
                                 titulo: a.nombre, sub: "Sus canciones, álbumes y artistas parecidos", destino: a.destino) {
                ImagenRemota(ruta: a.portadaUrl, icono: "music.mic", redonda: true).frame(width: 110, height: 110).clipShape(Circle())
            } reproducir: {
                if let cs: [Cancion] = try? await API.get("/api/shuffle/artista/\(API.segmento(a.nombre))?cantidad=50"), !cs.isEmpty { Reproductor.compartido.reproducir(cs, contexto: "artista") }
            }
        case .album(let al):
            TarjetaRecomendacion(color: Color(red: 0.54, green: 0.29, blue: 0.12), icono: "square.stack", eyebrow: "Álbum recomendado",
                                 titulo: al.nombre, sub: [al.artista, al.anio.map(String.init)].compactMap { $0 }.joined(separator: " · "), destino: al.destino) {
                Portada(ruta: al.portadaUrl, tamano: 110, radio: 12, icono: "square.stack")
            } reproducir: {
                if let a: Album = try? await API.get("/api/albumes/detalle?nombre=\(API.codificar(al.nombre))"), !a.canciones.isEmpty { Reproductor.compartido.reproducir(a.canciones, contexto: "album") }
            }
        case .cancion(let c):
            TarjetaRecomendacion(color: Color(red: 0.48, green: 0.14, blue: 0.31), icono: "music.note", eyebrow: "Canción para ti",
                                 titulo: c.nombre, sub: c.artista, destino: nil) {
                Portada(ruta: c.portadaUrl, tamano: 110, radio: 12)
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
    @ViewBuilder var arte: () -> Arte
    let reproducir: () async -> Void
    @State private var cargando = false

    var body: some View {
        HStack(spacing: 14) {
            if let destino { NavigationLink(value: destino) { arte() }.buttonStyle(.plain) } else { arte() }
            VStack(alignment: .leading, spacing: 4) {
                Label(eyebrow, systemImage: icono).font(.caption.weight(.bold)).textCase(.uppercase).foregroundStyle(.white.opacity(0.75))
                Text(titulo).font(.title3.weight(.bold)).lineLimit(2)
                Text(sub).font(.subheadline).foregroundStyle(.white.opacity(0.72)).lineLimit(2)
                Button {
                    cargando = true
                    Task { await reproducir(); cargando = false }
                } label: {
                    HStack(spacing: 6) {
                        if cargando { ProgressView().tint(.black) } else { Image(systemName: "play.fill") }
                        Text("Reproducir")
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 16).frame(height: 36).background(.white, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(height: 160)
        .background(LinearGradient(colors: [color, color.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// «Ruleta de Me gusta»: una tira de portadas de tus favoritas que gira y frena en la elegida al azar; la tarjeta
/// toma el color de su portada y muestra sus datos para reproducirla.
private struct RuletaMeGusta: View {
    let alUsar: () -> Void
    let alTerminar: () -> Void

    @State private var favoritas: [Cancion] = []
    @State private var tira: [Cancion] = []
    @State private var desplazamiento: CGFloat = 0
    @State private var girando = false
    @State private var elegida: Cancion?
    @State private var color = Color(red: 0.69, green: 0.14, blue: 0.37)
    private let lado: CGFloat = 70
    private let separacion: CGFloat = 8
    private let posicionElegida = 30

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    HStack(spacing: separacion) {
                        if tira.isEmpty {
                            ForEach(0..<8, id: \.self) { _ in
                                Image(systemName: "heart.fill").font(.title).foregroundStyle(.white.opacity(0.3)).frame(width: lado, height: lado)
                            }
                        } else {
                            ForEach(Array(tira.enumerated()), id: \.offset) { _, c in Portada(ruta: c.portadaUrl, tamano: lado, radio: 10) }
                        }
                    }
                    .offset(x: desplazamiento)
                    RoundedRectangle(cornerRadius: 12).stroke(.white, lineWidth: 3)
                        .frame(width: lado + 8, height: lado + 8)
                        .shadow(color: elegida == nil ? .white.opacity(0.5) : color, radius: girando ? 14 : 10)
                        .scaleEffect(girando ? 1.05 : 1)
                        .animation(girando ? .easeInOut(duration: 0.35).repeatForever(autoreverses: true) : .default, value: girando)
                        .position(x: g.size.width / 2, y: g.size.height / 2)
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .leading)
                .clipped()
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18), .init(color: .black, location: 0.82), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
                .onAppear { anchoVentana = g.size.width }
            }
            .frame(height: lado + 10)
            HStack(alignment: .bottom, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Ruleta de Me gusta", systemImage: "shuffle").font(.caption.weight(.bold)).textCase(.uppercase).foregroundStyle(.white.opacity(0.75))
                    Text(girando ? "Girando…" : elegida?.nombre ?? "¿Qué suena ahora?").font(.headline).lineLimit(1)
                    Text(girando ? "Eligiendo una de tus favoritas" : elegida.map { $0.artista } ?? "Gira y deja que el azar elija")
                        .font(.caption).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let elegida, !girando {
                    Button { reproducir(elegida) } label: {
                        Image(systemName: "play.fill").font(.headline).foregroundStyle(.black).frame(width: 40, height: 40).background(.white, in: Circle())
                    }.buttonStyle(.plain).accessibilityLabel("Reproducir \(elegida.nombre)")
                }
                Button { Task { await girar() } } label: {
                    Label(elegida == nil ? "Girar la ruleta" : "Otra vez", systemImage: "arrow.trianglehead.2.clockwise")
                        .font(.subheadline.weight(.semibold)).padding(.horizontal, 12).frame(height: 40)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain).disabled(girando)
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(height: 160)
        .background(LinearGradient(colors: [color, color.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .animation(.easeInOut(duration: 0.8), value: color)
    }

    @State private var anchoVentana: CGFloat = 300

    private func girar() async {
        alUsar()
        if favoritas.isEmpty { favoritas = ((try? await API.get("/api/usuario/favoritos")) ?? [Cancion]()) }
        guard let e = favoritas.randomElement() else { alTerminar(); return }
        let relleno = (0..<34).compactMap { _ in favoritas.randomElement() }
        var lista = Array(relleno.prefix(posicionElegida))
        lista.append(e)
        lista.append(contentsOf: relleno.dropFirst(posicionElegida))
        var sin = Transaction(); sin.disablesAnimations = true
        withTransaction(sin) { tira = lista; desplazamiento = 0; elegida = nil }
        girando = true
        let paso = lado + separacion
        let destino = -(CGFloat(posicionElegida) * paso) + anchoVentana / 2 - lado / 2
        withAnimation(.timingCurve(0.08, 0.72, 0.16, 1, duration: 3.4)) { desplazamiento = destino }
        try? await Task.sleep(for: .seconds(3.45))
        girando = false
        elegida = e
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        // La tarjeta toma el color de la portada elegida
        if let ruta = e.portadaUrl {
            var img = await CacheImagenes.compartida.imagen(CacheImagenes.rutaReducida(ruta, pixeles: 120))
            if img == nil { img = await CacheImagenes.compartida.imagen(ruta) }
            if let img { color = ColoresPortada.calcular(img).acento.opacity(0.9) }
        }
        alTerminar()
    }

    private func reproducir(_ c: Cancion) {
        // Suena la elegida y después el resto de tus Me gusta al azar
        Reproductor.compartido.reproducir([c] + favoritas.filter { $0.id != c.id }.shuffled(), desde: 0, contexto: "favoritos")
    }
}
