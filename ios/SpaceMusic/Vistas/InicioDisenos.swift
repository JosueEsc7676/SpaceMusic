import SwiftUI

// Inicio de cada diseño (Personalizar → Diseño). El contenido es el mismo de siempre (secciones, orden y sin repetidos,
// ver `InicioVista.armar`), pero cada diseño lo coloca a su manera: `Ficha` es cualquier cosa que se toca (canción,
// álbum, artista, mezcla…) y `Bloque` una sección.

struct Ficha: Identifiable {
    enum Accion { case cancion(Cancion), destino(Destino), mezcla(ruta: String, contexto: String) }
    let id: String
    var titulo: String
    var sub: String = ""
    var portada: String? = nil
    var simbolo: String? = nil
    var redonda = false
    /// Por qué sale («Sigue escuchando», «Hecho para ti»…): solo en lo destacado.
    var etiqueta: String? = nil
    var duracion: Int? = nil
    var accion: Accion

    init(_ c: Cancion, etiqueta: String? = nil) {
        id = "c\(c.id)"; titulo = c.nombre; sub = c.artista; portada = c.portadaUrl; duracion = c.duracionSegundos
        self.etiqueta = etiqueta; accion = .cancion(c)
    }
    init(_ a: Album) { id = "al" + a.id; titulo = a.nombre; sub = a.artista; portada = a.portadaUrl; accion = .destino(a.destino) }
    init(_ a: Artista) { id = "ar" + a.id; titulo = a.nombre; sub = "Artista"; portada = a.portadaUrl; redonda = true; accion = .destino(a.destino) }
    init(_ m: Mix, etiqueta: String? = nil) {
        id = "m" + m.id; titulo = m.titulo; sub = m.subtitulo ?? m.artistas.joined(separator: ", "); portada = m.portadas.first
        self.etiqueta = etiqueta; accion = .destino(.mix(id: m.id, titulo: m.titulo))
    }
    init(_ p: Playlist) {
        id = "p\(p.id)"; titulo = p.nombre; sub = p.propia ? Formato.canciones(p.cancionesCount) : "De \(p.autor ?? "alguien")"
        portada = (p.portadaUrl?.isEmpty == false ? p.portadaUrl : nil) ?? p.portadas.first; accion = .destino(.playlist(p.id))
    }
    init(_ g: Genero) { id = "g" + g.nombre; titulo = g.nombre; sub = Formato.canciones(g.totalCanciones); portada = g.portadaUrl; accion = .destino(.genero(g.nombre)) }
    init(_ i: ItemInternet, artista: Bool) {
        id = "i" + i.id; titulo = i.nombre; sub = artista ? "Artista" : i.detalle; portada = i.imagen; redonda = artista
        accion = .destino(artista ? .artistaInternet(i.id) : .albumInternet(i.id))
    }
    init(titulo: String, sub: String = "", simbolo: String, accion: Accion) {
        id = "s" + titulo; self.titulo = titulo; self.sub = sub; self.simbolo = simbolo; self.accion = accion
    }
}

struct Bloque: Identifiable {
    enum Clase { case musica, nombres, accesos, ranking }
    let id: String
    let titulo: String
    var clase: Clase = .musica
    let fichas: [Ficha]
}

struct DatosDiseno {
    let saludo: String
    let total: Int
    var destacadas: [Ficha] = []
    var bloques: [Bloque] = []
}

/// Toque de una ficha: reproduce la canción o abre su pantalla.
struct BotonFicha<Etiqueta: View>: View {
    let ficha: Ficha
    @ViewBuilder var etiqueta: () -> Etiqueta

    var body: some View {
        Group {
            switch ficha.accion {
            case .cancion(let c):
                Button { Reproductor.compartido.reproducirSuelta(c, contexto: "inicio") } label: { etiqueta().contentShape(Rectangle()) }
                    .contextMenu { OpcionesCancion(cancion: c) }
            case .destino(let d):
                NavigationLink(value: d) { etiqueta().contentShape(Rectangle()) }
            case .mezcla(let ruta, let contexto):
                Button { Task { await mezclar(ruta, contexto) } } label: { etiqueta().contentShape(Rectangle()) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ficha.sub.isEmpty ? ficha.titulo : "\(ficha.titulo), \(ficha.sub)")
    }

    private func mezclar(_ ruta: String, _ contexto: String) async {
        do {
            let canciones: [Cancion] = try await API.get(ruta)
            if canciones.isEmpty { Avisos.compartido.mostrar("Todavía no hay canciones para esta mezcla") }
            else { Reproductor.compartido.reproducir(canciones, contexto: contexto) }
        } catch { Avisos.compartido.error(error) }
    }
}

/// Portada de una ficha a la medida exacta que pide cada diseño (o su símbolo si no tiene).
struct ArteFicha: View {
    let ficha: Ficha
    var ancho: CGFloat? = nil
    var alto: CGFloat? = nil
    var radio: CGFloat = 0

    var body: some View {
        Color.clear
            .frame(width: ancho, height: alto)
            .overlay {
                if let s = ficha.simbolo {
                    ZStack {
                        Tema.celeste.opacity(0.16)
                        Image(systemName: s).font(.system(size: min(ancho ?? 60, alto ?? 60) * 0.4, weight: .semibold)).foregroundStyle(Tema.celeste)
                    }
                } else {
                    ImagenRemota(ruta: ficha.portada, icono: ficha.redonda ? "music.mic" : "music.note", pixeles: (ancho ?? 400) <= 70 ? 160 : 640)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radio, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Pone elementos uno tras otro y salta de línea cuando no caben.
struct FlujoInicio: Layout {
    var separacion: CGFloat = 8
    var linea: CGFloat = 8

    private func colocar(_ ancho: CGFloat, _ vistas: Subviews) -> (puntos: [CGPoint], alto: CGFloat) {
        var x: CGFloat = 0, y: CGFloat = 0, altoLinea: CGFloat = 0
        var puntos: [CGPoint] = []
        for v in vistas {
            let t = v.sizeThatFits(ProposedViewSize(width: ancho, height: nil))
            if x > 0, x + t.width > ancho { x = 0; y += altoLinea + linea; altoLinea = 0 }
            puntos.append(CGPoint(x: x, y: y))
            x += t.width + separacion
            altoLinea = max(altoLinea, t.height)
        }
        return (puntos, y + altoLinea)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ancho = proposal.width ?? 320
        return CGSize(width: ancho, height: colocar(ancho, subviews).alto)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = colocar(bounds.width, subviews)
        for (i, v) in subviews.enumerated() {
            v.place(at: CGPoint(x: bounds.minX + r.puntos[i].x, y: bounds.minY + r.puntos[i].y), anchor: .topLeading,
                    proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

/// Elige el Inicio del diseño.
struct InicioDiseno: View {
    let id: String
    let datos: DatosDiseno

    /// Diseños con su propio Inicio (los demás usan el de siempre).
    /// Fondo propio de los diseños que siempre son oscuros (Retro, Neón y Brutalista).
    static func fondo(_ id: String) -> Color? {
        switch id {
        case "retro": Color(hex: "#1d140c")
        case "neon": Color(hex: "#07000f")
        case "brutal": .black
        default: nil
        }
    }
    static let propios: Set<String> = ["minimal", "cristal", "panel", "editorial", "retro", "neon", "brutal", "claro"]

    var body: some View {
        switch id {
        case "minimal": InicioMinimal(d: datos)
        case "cristal": InicioModerno(d: datos)
        case "panel": InicioPanel(d: datos)
        case "editorial": InicioRevista(d: datos)
        case "retro": InicioRetro(d: datos)
        case "neon": InicioNeon(d: datos)
        case "brutal": InicioBrutal(d: datos)
        default: InicioClaro(d: datos)
        }
    }
}

private func fechaLarga() -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "es")
    f.dateFormat = "EEEE d 'de' MMMM"
    let t = f.string(from: Date())
    return t.prefix(1).uppercased() + t.dropFirst()
}

// MARK: - Minimal: tipografía, aire y líneas finas

private struct InicioMinimal: View {
    let d: DatosDiseno
    @State private var abiertos: Set<String> = []

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 52) {
            Text(d.saludo).font(.system(size: 38, weight: .light)).tracking(-0.8)
                .padding(.top, 8)
            if let f = d.destacadas.first {
                BotonFicha(ficha: f) {
                    HStack(alignment: .center, spacing: 18) {
                        ArteFicha(ficha: f, ancho: 92, alto: 92, radio: 3)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(f.etiqueta ?? "Para ti").font(.footnote).foregroundStyle(Tema.secundario)
                            Text(f.titulo).font(.system(size: 22, weight: .regular)).lineLimit(2)
                            Text(f.sub).font(.subheadline).foregroundStyle(Tema.secundario).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            ForEach(d.bloques) { b in
                VStack(alignment: .leading, spacing: 0) {
                    Text(b.titulo).font(.footnote).foregroundStyle(Tema.secundario).padding(.bottom, 14)
                    if b.clase == .nombres {
                        // Artistas y géneros: solo sus nombres, como un párrafo
                        FlujoInicio(separacion: 18, linea: 12) {
                            ForEach(b.fichas.prefix(12)) { f in
                                BotonFicha(ficha: f) { Text(f.titulo).font(.system(size: 24, weight: .light)).lineLimit(1) }
                            }
                        }
                    } else {
                        let todas = abiertos.contains(b.id)
                        ForEach(b.fichas.prefix(todas ? 20 : 4)) { f in
                            BotonFicha(ficha: f) {
                                HStack(alignment: .firstTextBaseline, spacing: 14) {
                                    Text(f.titulo).font(.body).lineLimit(1).layoutPriority(1)
                                    Spacer(minLength: 8)
                                    Text(f.sub).font(.footnote).foregroundStyle(Tema.secundario).lineLimit(1)
                                }
                                .padding(.vertical, 13)
                            }
                            Rectangle().fill(Color.tinta.opacity(0.1)).frame(height: 0.5)
                        }
                        if b.fichas.count > 4 {
                            Button(todas ? "Menos" : "Más") {
                                withAnimation(.easeInOut(duration: 0.25)) { if todas { abiertos.remove(b.id) } else { abiertos.insert(b.id) } }
                            }
                            .font(.footnote).foregroundStyle(Tema.secundario).buttonStyle(.plain).padding(.top, 14)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.bottom, 40)
    }
}

// MARK: - Moderno: portada a sangre, vidrio y fondo del color de la música

private struct InicioModerno: View {
    let d: DatosDiseno
    @State private var pagina: String?

    private var actual: Ficha? { d.destacadas.first { $0.id == pagina } ?? d.destacadas.first }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 34) {
            if !d.destacadas.isEmpty { portadas }
            ForEach(Array(d.bloques.enumerated()), id: \.element.id) { i, b in
                VStack(alignment: .leading, spacing: 14) {
                    Text(b.titulo).font(.system(size: 24, weight: .bold, design: .rounded)).padding(.horizontal, 20)
                    if b.clase == .accesos { pastillas(b) }
                    else if b.clase == .nombres { redondas(b) }
                    else if i % 3 == 2 || b.clase == .ranking { lista(b) }
                    else { grandes(b, ancho: i % 3 == 0 ? 250 : 168) }
                }
            }
        }
        .padding(.bottom, 30)
        .background(alignment: .top) {
            // Toda la pantalla toma el color de lo que está arriba
            ArteFicha(ficha: actual ?? Ficha(titulo: "", simbolo: "circle", accion: .destino(.favoritos)), ancho: nil, alto: 1100)
                .blur(radius: 90)
                .opacity(0.55)
                .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom))
                .animation(.easeInOut(duration: 0.6), value: pagina)
                .allowsHitTesting(false)
        }
    }

    private var portadas: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(d.saludo).font(.system(size: 32, weight: .heavy, design: .rounded)).padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(d.destacadas) { f in
                        BotonFicha(ficha: f) {
                            ArteFicha(ficha: f, alto: 400, radio: 34)
                                .containerRelativeFrame(.horizontal) { a, _ in a - 56 }
                                .overlay(alignment: .bottom) {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(f.etiqueta ?? "Para ti").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
                                            Text(f.titulo).font(.system(size: 20, weight: .bold, design: .rounded)).lineLimit(1)
                                            Text(f.sub).font(.subheadline).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "play.fill").font(.title3).foregroundStyle(.black)
                                            .frame(width: 48, height: 48).background(Circle().fill(.white))
                                    }
                                    .foregroundStyle(.white)
                                    .padding(.leading, 18).padding([.vertical, .trailing], 12)
                                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                                    .siempreOscuro()
                                    .padding(10)
                                }
                        }
                        .id(f.id)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $pagina)
        }
    }

    private func pastillas(_ b: Bloque) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(b.fichas) { f in
                    BotonFicha(ficha: f) {
                        HStack(spacing: 10) {
                            ArteFicha(ficha: f, ancho: 38, alto: 38, radio: 19)
                            Text(f.titulo).font(.subheadline.weight(.semibold)).lineLimit(1)
                        }
                        .padding(5).padding(.trailing, 14)
                        .fondoCristal(Capsule())
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func grandes(_ b: Bloque, ancho: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(b.fichas) { f in
                    BotonFicha(ficha: f) {
                        VStack(alignment: .leading, spacing: 9) {
                            ArteFicha(ficha: f, ancho: ancho, alto: ancho, radio: 26)
                                .shadow(color: .black.opacity(0.22), radius: 14, y: 8)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(f.titulo).font(.system(.subheadline, design: .rounded).weight(.bold)).lineLimit(1)
                                Text(f.sub).font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
                            }
                            .padding(.horizontal, 6)
                        }
                        .frame(width: ancho, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 4)
        }
    }

    private func redondas(_ b: Bloque) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 16) {
                ForEach(b.fichas) { f in
                    BotonFicha(ficha: f) {
                        VStack(spacing: 8) {
                            ArteFicha(ficha: f, ancho: 96, alto: 96, radio: 48)
                            Text(f.titulo).font(.caption.weight(.semibold)).lineLimit(1)
                        }
                        .frame(width: 96)
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func lista(_ b: Bloque) -> some View {
        VStack(spacing: 0) {
            ForEach(b.fichas.prefix(5)) { f in
                BotonFicha(ficha: f) {
                    HStack(spacing: 14) {
                        ArteFicha(ficha: f, ancho: 52, alto: 52, radio: 14)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.titulo).font(.body.weight(.semibold)).lineLimit(1)
                            Text(f.sub).font(.subheadline).foregroundStyle(Tema.secundario).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "play.fill").font(.footnote).foregroundStyle(Tema.secundario).padding(.trailing, 8)
                    }
                    .padding(8)
                }
            }
        }
        .padding(8)
        .fondoCristal(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .padding(.horizontal, 16)
    }
}

// MARK: - Panel: un tablero de cuadros con mucha información

private struct InicioPanel: View {
    let d: DatosDiseno
    @State private var eventos = Eventos.compartido
    @State private var biblioteca = Biblioteca.compartida

    private var grupos: [[Bloque]] {
        let b = d.bloques.filter { $0.clase != .accesos }
        return stride(from: 0, to: b.count, by: 2).map { Array(b[$0..<min($0 + 2, b.count)]) }
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(d.saludo).font(.headline)
                Spacer()
                Text(fechaLarga()).font(.caption).foregroundStyle(Tema.secundario)
            }
            .padding(.horizontal, 4)
            HStack(spacing: 10) {
                dato(Formato.numero(d.total), "canciones", "music.note")
                dato("\(eventos.mensajesSinLeer)", "mensajes", "bubble.left.fill")
                dato("\(eventos.notificacionesSinLeer)", "avisos", "bell.fill")
            }
            if let f = d.destacadas.first {
                BotonFicha(ficha: f) {
                    HStack(spacing: 14) {
                        ArteFicha(ficha: f, ancho: 96, alto: 96, radio: 6)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(f.etiqueta ?? "Para ti").font(.caption2.weight(.semibold)).foregroundStyle(Tema.celeste)
                            Text(f.titulo).font(.title3.weight(.bold)).lineLimit(2)
                            Text(f.sub).font(.footnote).foregroundStyle(Tema.secundario).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "play.fill").foregroundStyle(Tema.sobreTinta).frame(width: 40, height: 40)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Tema.celeste))
                    }
                    .padding(10).background(cuadro)
                }
            }
            if let a = d.bloques.first(where: { $0.clase == .accesos }) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                    ForEach(a.fichas.prefix(8)) { f in
                        BotonFicha(ficha: f) {
                            VStack(spacing: 6) {
                                ArteFicha(ficha: f, ancho: 44, alto: 44, radio: 6)
                                Text(f.titulo).font(.caption2).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 9).padding(.horizontal, 4).background(cuadro)
                        }
                    }
                }
            }
            ForEach(Array(grupos.enumerated()), id: \.offset) { _, g in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(g) { b in ventana(b, ancha: g.count == 1) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 20)
    }

    private var cuadro: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Tema.elevado)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Tema.linea))
    }
    private func dato(_ n: String, _ t: String, _ icono: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icono).font(.caption).foregroundStyle(Tema.celeste)
            Text(n).font(.title3.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(t).font(.caption2).foregroundStyle(Tema.secundario)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(10).background(cuadro)
    }
    private func ventana(_ b: Bloque, ancha: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(b.titulo).font(.caption.weight(.bold)).foregroundStyle(Tema.secundario).lineLimit(1)
            ForEach(b.fichas.prefix(5)) { f in
                BotonFicha(ficha: f) {
                    HStack(spacing: 8) {
                        ArteFicha(ficha: f, ancho: 32, alto: 32, radio: f.redonda ? 16 : 4)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(f.titulo).font(.caption.weight(.semibold)).lineLimit(1)
                            Text(f.sub).font(.caption2).foregroundStyle(Tema.secundario).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(cuadro)
    }
}

// MARK: - Revista: papel, cabecera, historia de portada y artículos numerados

private struct InicioRevista: View {
    let d: DatosDiseno

    private func serif(_ t: CGFloat, _ peso: Font.Weight = .bold) -> Font { .system(size: t, weight: peso, design: .serif) }
    private var regla: some View { Rectangle().fill(Color.tinta).frame(height: 1) }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 38) {
            VStack(spacing: 8) {
                Rectangle().fill(Color.tinta).frame(height: 4)
                Text("SpaceMusic").font(serif(50, .black)).tracking(-2).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
                regla
                HStack {
                    Text(fechaLarga())
                    Spacer()
                    Text(d.saludo).italic()
                }
                .font(serif(13, .regular))
                regla
            }
            if let f = d.destacadas.first {
                BotonFicha(ficha: f) {
                    VStack(alignment: .leading, spacing: 12) {
                        ArteFicha(ficha: f, alto: 380)
                        Text(f.etiqueta ?? "En portada").font(serif(15, .regular)).italic().foregroundStyle(Tema.celeste)
                        Text(f.titulo).font(serif(46, .black)).tracking(-1.4).lineSpacing(-6).fixedSize(horizontal: false, vertical: true)
                        Text("Por \(f.sub)").font(serif(18, .regular)).foregroundStyle(Tema.secundario)
                    }
                }
            }
            ForEach(Array(d.bloques.enumerated()), id: \.element.id) { i, b in
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        regla
                        Text(b.titulo).font(serif(30, .heavy)).tracking(-0.6)
                    }
                    if b.clase == .nombres { indice(b) }
                    else if i % 2 == 1 || b.clase == .ranking { articulos(b) }
                    else { pareja(b) }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 30)
    }

    /// Una pieza grande y dos pequeñas al lado.
    private func pareja(_ b: Bloque) -> some View {
        HStack(alignment: .top, spacing: 16) {
            if let f = b.fichas.first {
                BotonFicha(ficha: f) {
                    VStack(alignment: .leading, spacing: 8) {
                        ArteFicha(ficha: f, alto: 230)
                        Text(f.titulo).font(serif(24)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        Text(f.sub).font(serif(14, .regular)).italic().foregroundStyle(Tema.secundario).lineLimit(1)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                ForEach(b.fichas.dropFirst().prefix(2)) { f in
                    BotonFicha(ficha: f) {
                        VStack(alignment: .leading, spacing: 5) {
                            ArteFicha(ficha: f, alto: 104)
                            Text(f.titulo).font(serif(15)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            Text(f.sub).font(serif(12, .regular)).italic().foregroundStyle(Tema.secundario).lineLimit(1)
                        }
                    }
                }
            }
            .frame(width: 122)
        }
    }

    private func articulos(_ b: Bloque) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(b.fichas.prefix(5).enumerated()), id: \.element.id) { n, f in
                BotonFicha(ficha: f) {
                    HStack(alignment: .center, spacing: 14) {
                        Text("\(n + 1)").font(serif(40, .light)).italic().foregroundStyle(Tema.celeste).frame(width: 34, alignment: .leading)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(f.titulo).font(serif(20)).lineLimit(2)
                            Text(f.sub).font(serif(14, .regular)).italic().foregroundStyle(Tema.secundario).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        ArteFicha(ficha: f, ancho: 62, alto: 62)
                    }
                    .padding(.vertical, 11)
                }
                if n < min(5, b.fichas.count) - 1 { Rectangle().fill(Color.tinta.opacity(0.18)).frame(height: 0.5) }
            }
        }
    }

    private func indice(_ b: Bloque) -> some View {
        FlujoInicio(separacion: 14, linea: 6) {
            ForEach(b.fichas.prefix(12)) { f in
                BotonFicha(ficha: f) { Text(f.titulo).font(serif(22, .regular)).underline(true, color: Tema.celeste).lineLimit(1) }
            }
        }
    }
}

// MARK: - Retro: radio con aguja, casete y discos en una repisa de madera

private struct InicioRetro: View {
    let d: DatosDiseno
    private let crema = Color(hex: "#efe2c4"), cafe = Color(hex: "#2b1d12"), naranja = Color(hex: "#d9672b")

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 36) {
            dial
            if let f = d.destacadas.first { casete(f) }
            ForEach(Array(d.bloques.enumerated()), id: \.element.id) { i, b in
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Circle().fill(naranja).frame(width: 9, height: 9)
                        Text(b.titulo).font(.system(size: 17, weight: .bold, design: .monospaced)).foregroundStyle(crema)
                    }
                    .padding(.horizontal, 20)
                    if b.clase == .nombres || b.clase == .accesos { teclas(b) }
                    else if b.clase == .ranking || i % 3 == 2 { contraportada(b) }
                    else { repisa(b) }
                }
            }
        }
        .padding(.bottom, 30)
        .siempreOscuro()
    }

    /// El dial de una radio antigua: números y una aguja.
    private var dial: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(d.saludo).font(.system(size: 24, weight: .bold, design: .monospaced)).foregroundStyle(cafe).lineLimit(1).minimumScaleFactor(0.7)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(["88", "92", "96", "100", "104", "108"], id: \.self) { n in
                        VStack(spacing: 4) {
                            HStack(alignment: .bottom, spacing: 0) {
                                ForEach(0..<5, id: \.self) { k in
                                    Rectangle().fill(cafe).frame(width: 1.5, height: k == 2 ? 16 : 8).frame(maxWidth: .infinity)
                                }
                            }
                            Text(n).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(cafe)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                GeometryReader { g in
                    Rectangle().fill(naranja).frame(width: 3, height: 40).offset(x: g.size.width * 0.62, y: -4)
                }
            }
            .frame(height: 36)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(LinearGradient(colors: [Color(hex: "#f7ecd2"), Color(hex: "#e3cf9f")], startPoint: .top, endPoint: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(hex: "#6b4526"), lineWidth: 4))
        .padding(.horizontal, 16)
    }

    private func casete(_ f: Ficha) -> some View {
        BotonFicha(ficha: f) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    ArteFicha(ficha: f, ancho: 54, alto: 54, radio: 3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.titulo).font(.system(size: 18, weight: .bold, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.7)
                        Text(f.sub).font(.system(size: 13, design: .monospaced)).lineLimit(1)
                        Rectangle().fill(cafe.opacity(0.35)).frame(height: 1).padding(.top, 4)
                    }
                    Text("A").font(.system(size: 26, weight: .black, design: .monospaced))
                }
                .foregroundStyle(cafe)
                .padding(12)
                .background(crema)
                HStack(spacing: 2) {
                    ForEach([naranja, Color(hex: "#e0a03a"), Color(hex: "#4f8a7b")], id: \.self) { c in Rectangle().fill(c) }
                }
                .frame(height: 9)
                HStack(spacing: 44) {
                    carrete
                    RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.55)).frame(width: 74, height: 34)
                        .overlay { Image(systemName: "play.fill").foregroundStyle(crema) }
                    carrete
                }
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                .background(Color(hex: "#3a3027"))
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.black.opacity(0.5), lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 14, y: 10)
        }
        .padding(.horizontal, 26)
    }
    private var carrete: some View {
        ZStack {
            Circle().fill(crema)
            ForEach(0..<6, id: \.self) { i in
                Rectangle().fill(Color(hex: "#3a3027")).frame(width: 5, height: 9).offset(y: -15).rotationEffect(.degrees(Double(i) * 60))
            }
            Circle().fill(Color(hex: "#3a3027")).frame(width: 18, height: 18)
        }
        .frame(width: 44, height: 44)
    }

    /// Discos asomando de su funda sobre una tabla de madera.
    private func repisa(_ b: Bloque) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 44) {
                ForEach(b.fichas) { f in
                    BotonFicha(ficha: f) {
                        VStack(alignment: .leading, spacing: 22) {
                            ZStack(alignment: .leading) {
                                ZStack {
                                    Circle().fill(Color(white: 0.07))
                                    ForEach(1..<6, id: \.self) { k in Circle().stroke(Color.white.opacity(0.07), lineWidth: 1).padding(CGFloat(k) * 8) }
                                    Circle().fill(naranja).frame(width: 40, height: 40)
                                    Circle().fill(Color(white: 0.07)).frame(width: 7, height: 7)
                                }
                                .frame(width: 130, height: 130).offset(x: 40)
                                ArteFicha(ficha: f, ancho: 138, alto: 138, radio: 2)
                                    .shadow(color: .black.opacity(0.5), radius: 5, x: 3)
                            }
                            .frame(width: 138, height: 138, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.titulo).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(crema).lineLimit(1)
                                Text(f.sub).font(.system(size: 11, design: .monospaced)).foregroundStyle(crema.opacity(0.65)).lineLimit(1)
                            }
                        }
                        .frame(width: 138, alignment: .leading)
                    }
                }
            }
            .padding(.leading, 20).padding(.trailing, 60)
        }
        .background(alignment: .top) {
            LinearGradient(colors: [Color(hex: "#a8713c"), Color(hex: "#6b4322"), Color(hex: "#3d2512")], startPoint: .top, endPoint: .bottom)
                .frame(height: 13).offset(y: 138)
        }
    }

    /// Lista de temas como la parte de atrás de un disco.
    private func contraportada(_ b: Bloque) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(b.fichas.prefix(6).enumerated()), id: \.element.id) { n, f in
                BotonFicha(ficha: f) {
                    HStack(spacing: 10) {
                        Text(n < 3 ? "A\(n + 1)" : "B\(n - 2)").foregroundStyle(naranja).fontWeight(.bold)
                        Text(f.titulo).lineLimit(1).fontWeight(.semibold)
                        Spacer(minLength: 6)
                        Text(f.duracion.map { Formato.duracion($0) } ?? f.sub).lineLimit(1).opacity(0.7)
                    }
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundStyle(cafe)
                    .padding(.vertical, 10)
                }
                if n < min(6, b.fichas.count) - 1 { Rectangle().fill(cafe.opacity(0.2)).frame(height: 1) }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(crema)
        .padding(.horizontal, 20)
    }

    private func teclas(_ b: Bloque) -> some View {
        FlujoInicio(separacion: 8, linea: 8) {
            ForEach(b.fichas.prefix(10)) { f in
                BotonFicha(ficha: f) {
                    Text(f.titulo).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(cafe).lineLimit(1)
                        .padding(.horizontal, 13).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 5).fill(crema))
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color(hex: "#a08a5c")).offset(y: 3))
                }
            }
        }
        .padding(.horizontal, 20)
    }
}

// MARK: - Neón: horizonte con cuadrícula, contornos encendidos y dos colores

private struct InicioNeon: View {
    let d: DatosDiseno
    private let rosa = Color(hex: "#ff3fa4"), cian = Color(hex: "#27e8ff")

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 36) {
            horizonte
            ForEach(Array(d.bloques.enumerated()), id: \.element.id) { i, b in
                let color = i % 2 == 0 ? cian : rosa
                VStack(alignment: .leading, spacing: 16) {
                    Text(b.titulo).font(.system(size: 21, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                        .shadow(color: color, radius: 9).padding(.horizontal, 20)
                    if b.clase == .nombres || b.clase == .accesos { letreros(b, color) }
                    else if b.clase == .ranking || i % 3 == 2 { barras(b, color) }
                    else { aros(b, color, cuadrado: i % 2 == 0) }
                }
            }
        }
        .padding(.bottom, 30)
        .siempreOscuro()
    }

    private var horizonte: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                // Sol a rayas y suelo en perspectiva
                Circle().fill(LinearGradient(colors: [Color(hex: "#ffd166"), rosa], startPoint: .top, endPoint: .bottom))
                    .frame(width: 200, height: 200)
                    .mask {
                        VStack(spacing: 0) {
                            Rectangle().frame(height: 96)
                            ForEach(0..<7, id: \.self) { k in
                                Color.clear.frame(height: 3 + CGFloat(k))
                                Rectangle().frame(height: 9 - CGFloat(k) * 0.8)
                            }
                        }
                    }
                    .shadow(color: rosa.opacity(0.6), radius: 34)
                    .offset(y: -66)
                Canvas { ctx, t in
                    var p = Path()
                    for k in -9...9 {
                        p.move(to: CGPoint(x: t.width / 2 + CGFloat(k) * 15, y: 0))
                        p.addLine(to: CGPoint(x: t.width / 2 + CGFloat(k) * 92, y: t.height))
                    }
                    var y: CGFloat = 0, paso: CGFloat = 5
                    while y < t.height { p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: t.width, y: y)); y += paso; paso *= 1.42 }
                    ctx.stroke(p, with: .color(cian.opacity(0.75)), lineWidth: 1)
                }
                .frame(height: 92)
                .background(Color(hex: "#0a0014"))
                .overlay(alignment: .top) { Rectangle().fill(cian).frame(height: 1.5).shadow(color: cian, radius: 8) }
                .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom))
            }
            .frame(height: 262)
            .frame(maxWidth: .infinity)
            .clipped()
            .overlay(alignment: .top) {
                Text(d.saludo).font(.system(size: 36, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                    .shadow(color: rosa, radius: 12).shadow(color: rosa.opacity(0.7), radius: 2)
                    .lineLimit(1).minimumScaleFactor(0.7).padding(.top, 6).padding(.horizontal, 20)
            }
            .accessibilityElement(children: .combine)
            if let f = d.destacadas.first {
                BotonFicha(ficha: f) {
                    HStack(spacing: 16) {
                        ArteFicha(ficha: f, ancho: 104, alto: 104, radio: 12)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(f.etiqueta ?? "Para ti").font(.caption.weight(.semibold)).foregroundStyle(cian)
                            Text(f.titulo).font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(.white).lineLimit(2)
                            Text(f.sub).font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "play.fill").font(.title3).foregroundStyle(rosa)
                            .frame(width: 50, height: 50).overlay(Circle().strokeBorder(rosa, lineWidth: 2)).shadow(color: rosa, radius: 8)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(hex: "#10061c")))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(rosa, lineWidth: 1.5))
                    .shadow(color: rosa.opacity(0.5), radius: 16)
                }
                .padding(.horizontal, 18)
                .padding(.top, -22)
            }
        }
    }

    private func aros(_ b: Bloque, _ color: Color, cuadrado: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 18) {
                ForEach(b.fichas) { f in
                    BotonFicha(ficha: f) {
                        VStack(spacing: 11) {
                            ArteFicha(ficha: f, ancho: 126, alto: 126, radio: cuadrado ? 14 : 63)
                                .padding(5)
                                .overlay(RoundedRectangle(cornerRadius: cuadrado ? 19 : 68, style: .continuous).strokeBorder(color, lineWidth: 1.5))
                                .shadow(color: color.opacity(0.55), radius: 9)
                            VStack(spacing: 1) {
                                Text(f.titulo).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                Text(f.sub).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                            }
                        }
                        .frame(width: 136)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .padding(.vertical, -12)
    }

    /// Lista donde cada fila es la barra de un ecualizador.
    private func barras(_ b: Bloque, _ color: Color) -> some View {
        VStack(spacing: 9) {
            ForEach(Array(b.fichas.prefix(6).enumerated()), id: \.element.id) { n, f in
                BotonFicha(ficha: f) {
                    HStack(spacing: 12) {
                        ArteFicha(ficha: f, ancho: 46, alto: 46, radio: 8)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(f.titulo).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                            Text(f.sub).font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(6)
                    .background(alignment: .leading) {
                        GeometryReader { g in
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(LinearGradient(colors: [color.opacity(0.5), color.opacity(0.08)], startPoint: .leading, endPoint: .trailing))
                                .frame(width: g.size.width * (1 - CGFloat(n) * 0.09))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private func letreros(_ b: Bloque, _ color: Color) -> some View {
        FlujoInicio(separacion: 10, linea: 10) {
            ForEach(b.fichas.prefix(12)) { f in
                BotonFicha(ficha: f) {
                    Text(f.titulo).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                        .padding(.horizontal, 15).padding(.vertical, 9)
                        .background(Capsule().fill(color.opacity(0.12)))
                        .overlay(Capsule().strokeBorder(color, lineWidth: 1.3))
                        .shadow(color: color.opacity(0.45), radius: 6)
                }
            }
        }
        .padding(.horizontal, 20)
    }
}

// MARK: - Brutalista: letra gigante y bloques de color planos, de lado a lado

private struct InicioBrutal: View {
    let d: DatosDiseno
    private let colores = [Color(hex: "#c6ff4a"), Color(hex: "#ff6a3d"), Color(hex: "#f4f1ea"), Color(hex: "#9d8bff"), Color(hex: "#ffd23f")]

    private func gorda(_ t: CGFloat) -> Font { .system(size: t, weight: .black) }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            Text(d.saludo.replacingOccurrences(of: " ", with: "\n")).font(gorda(74)).tracking(-4).lineSpacing(-18)
                .foregroundStyle(.white).minimumScaleFactor(0.6)
                .padding(.horizontal, 14).padding(.bottom, 20)
            if let f = d.destacadas.first {
                BotonFicha(ficha: f) {
                    VStack(alignment: .leading, spacing: 0) {
                        ArteFicha(ficha: f, alto: 330)
                        HStack(alignment: .bottom) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.titulo).font(gorda(36)).tracking(-1.5).lineLimit(2).minimumScaleFactor(0.7)
                                Text(f.sub).font(.system(size: 17, weight: .bold)).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "play.fill").font(.system(size: 34, weight: .black))
                        }
                        .foregroundStyle(.black)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(colores[0])
                    }
                }
            }
            ForEach(Array(d.bloques.enumerated()), id: \.element.id) { i, b in
                let color = colores[(i + 1) % colores.count]
                VStack(alignment: .leading, spacing: 0) {
                    Text(b.titulo).font(gorda(32)).tracking(-1.4).lineLimit(2).foregroundStyle(.black)
                        .padding(.horizontal, 14).padding(.top, 26).padding(.bottom, 12)
                    if b.clase == .nombres { nombres(b) }
                    else if b.clase == .ranking || b.clase == .accesos || i % 2 == 1 { filas(b) }
                    else { mosaico(b) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(color)
            }
        }
        .siempreOscuro()
    }

    private func mosaico(_ b: Bloque) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 0), GridItem(.flexible(), spacing: 0)], spacing: 0) {
            ForEach(b.fichas.prefix(b.fichas.count >= 4 ? 4 : 2)) { f in
                BotonFicha(ficha: f) {
                    VStack(alignment: .leading, spacing: 0) {
                        ArteFicha(ficha: f).aspectRatio(1, contentMode: .fit)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(f.titulo).font(.system(size: 15, weight: .black)).lineLimit(1)
                            Text(f.sub).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        }
                        .foregroundStyle(.black).padding(10)
                    }
                    .overlay(Rectangle().strokeBorder(.black, lineWidth: 1.5))
                }
            }
        }
    }

    private func filas(_ b: Bloque) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(b.fichas.prefix(5).enumerated()), id: \.element.id) { n, f in
                BotonFicha(ficha: f) {
                    HStack(spacing: 12) {
                        Text("\(n + 1)").font(gorda(44)).tracking(-3).frame(width: 40, alignment: .leading)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(f.titulo).font(.system(size: 19, weight: .black)).tracking(-0.4).lineLimit(1)
                            Text(f.sub).font(.system(size: 14, weight: .medium)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        ArteFicha(ficha: f, ancho: 58, alto: 58)
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                }
                .overlay(alignment: .top) { Rectangle().fill(.black).frame(height: 1.5) }
            }
        }
    }

    private func nombres(_ b: Bloque) -> some View {
        VStack(alignment: .leading, spacing: -4) {
            ForEach(b.fichas.prefix(6)) { f in
                BotonFicha(ficha: f) {
                    Text(f.titulo).font(gorda(42)).tracking(-2).lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(.black)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 14).padding(.bottom, 24)
    }
}

// MARK: - Claro: tarjetas blancas con sombra suave sobre gris muy claro

private struct InicioClaro: View {
    let d: DatosDiseno

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 30) {
            VStack(alignment: .leading, spacing: 2) {
                Text(fechaLarga()).font(.subheadline.weight(.medium)).foregroundStyle(Tema.secundario)
                Text(d.saludo).font(.system(size: 34, weight: .bold))
            }
            .padding(.horizontal, 20)
            if !d.destacadas.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(d.destacadas) { f in
                            BotonFicha(ficha: f) {
                                VStack(alignment: .leading, spacing: 0) {
                                    ArteFicha(ficha: f, alto: 270)
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(f.etiqueta ?? "Para ti").font(.caption.weight(.semibold)).foregroundStyle(Tema.celeste)
                                            Text(f.titulo).font(.title3.weight(.bold)).lineLimit(1)
                                            Text(f.sub).font(.subheadline).foregroundStyle(Tema.secundario).lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "play.fill").foregroundStyle(.white).frame(width: 42, height: 42).background(Circle().fill(Tema.celeste))
                                    }
                                    .padding(16)
                                }
                                .containerRelativeFrame(.horizontal) { a, _ in a - 60 }
                                .background(Tema.elevado)
                                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                                .shadow(color: .black.opacity(0.1), radius: 14, y: 6)
                            }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.vertical, 20)
                }
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .padding(.vertical, -20)
            }
            ForEach(Array(d.bloques.enumerated()), id: \.element.id) { i, b in
                VStack(alignment: .leading, spacing: 12) {
                    Text(b.titulo).font(.title2.weight(.bold)).padding(.horizontal, 20)
                    if b.clase == .nombres { burbujas(b) }
                    else if b.clase == .accesos { accesos(b) }
                    else if b.clase == .ranking || i % 2 == 1 { grupo(b) }
                    else { tarjetas(b) }
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.bottom, 24)
    }

    private func tarjetas(_ b: Bloque) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(b.fichas) { f in
                    BotonFicha(ficha: f) {
                        VStack(alignment: .leading, spacing: 8) {
                            ArteFicha(ficha: f, ancho: 156, alto: 156, radio: 14).shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(f.titulo).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(f.sub).font(.footnote).foregroundStyle(Tema.secundario).lineLimit(1)
                            }
                        }
                        .frame(width: 156, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 12)
        }
        .padding(.bottom, -12)
    }

    private func grupo(_ b: Bloque) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(b.fichas.prefix(5).enumerated()), id: \.element.id) { n, f in
                BotonFicha(ficha: f) {
                    HStack(spacing: 12) {
                        ArteFicha(ficha: f, ancho: 48, alto: 48, radio: 9)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(f.titulo).font(.body.weight(.medium)).lineLimit(1)
                            Text(f.sub).font(.footnote).foregroundStyle(Tema.secundario).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "play.fill").font(.footnote).foregroundStyle(Tema.celeste)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                }
                if n < min(5, b.fichas.count) - 1 { Divider().padding(.leading, 74) }
            }
        }
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Tema.elevado).shadow(color: .black.opacity(0.07), radius: 12, y: 4))
        .padding(.horizontal, 20)
    }

    private func accesos(_ b: Bloque) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(b.fichas.prefix(8)) { f in
                BotonFicha(ficha: f) {
                    HStack(spacing: 10) {
                        ArteFicha(ficha: f, ancho: 46, alto: 46, radio: 10)
                        Text(f.titulo).font(.footnote.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Tema.elevado).shadow(color: .black.opacity(0.06), radius: 6, y: 2))
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private func burbujas(_ b: Bloque) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 16) {
                ForEach(b.fichas) { f in
                    BotonFicha(ficha: f) {
                        VStack(spacing: 7) {
                            ArteFicha(ficha: f, ancho: 88, alto: 88, radio: 44)
                            Text(f.titulo).font(.caption.weight(.medium)).lineLimit(1)
                        }
                        .frame(width: 88)
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }
}
