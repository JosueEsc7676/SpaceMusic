import SwiftUI

struct BuscarVista: View {
    @State private var texto = ""
    @State private var intento = 0
    @State private var resultado: Busqueda?
    @State private var generos: [Genero] = []
    @State private var buscando = false
    @State private var error: String?
    @State private var pestana: PestanaBusqueda = .todo
    /// Música de internet (YouTube Music, no oficial) solo para administradores.
    @State private var externas: BusquedaExterna?
    @State private var guardadas: Set<Int> = []
    @AppStorage("busquedasRecientes") private var recientesGuardadas = ""

    private var recientes: [String] { recientesGuardadas.split(separator: "\n").map(String.init) }

    var body: some View {
        ScrollView {
            if texto.trimmingCharacters(in: .whitespaces).isEmpty {
                explorar
            } else if buscando {
                Cargando()
            } else if let r = resultado {
                resultados(r)
            } else if let error {
                EstadoVista(icono: "wifi.exclamationmark", titulo: "No se pudo buscar", texto: error) { intento += 1 }
            } else {
                Cargando()
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Buscar")
        .searchable(text: $texto, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Canciones, artistas, géneros o ánimo")
        .onSubmit(of: .search) { guardarReciente(texto) }
        .onChange(of: texto) { _, _ in pestana = .todo }
        .task(id: texto + "\n" + String(intento)) {
            let q = texto.trimmingCharacters(in: .whitespaces)
            resultado = nil
            externas = nil
            error = nil
            buscando = !q.isEmpty
            guard !q.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(280))
            if Task.isCancelled { return }
            defer { if !Task.isCancelled { buscando = false } }
            do {
                // La de internet arranca a la vez que la del servidor (antes esperaba a que terminara)
                let admin = Sesion.compartida.esAdmin
                async let deInternet = Self.buscarEnInternet(q, admin: admin)
                let r: Busqueda = try await API.get("/api/buscar?q=\(API.codificar(q))")
                if !Task.isCancelled { resultado = r; error = nil }
                if admin, !Task.isCancelled {
                    buscando = false
                    let x = await deInternet
                    if !Task.isCancelled { externas = x }
                    // YouTube Music llega primero; SoundCloud (más lenta) se agrega cuando el servidor la termina
                    if let x, !x.pendientes.isEmpty, !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(9))
                        if !Task.isCancelled, let y = await Self.buscarEnInternet(q, admin: admin) { externas = y }
                    }
                }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                resultado = nil
            }
        }
        .task { if generos.isEmpty { generos = (try? await API.get("/api/generos")) ?? [] } }
    }

    private static func buscarEnInternet(_ q: String, admin: Bool) async -> BusquedaExterna? {
        guard admin else { return nil }
        return try? await API.get("/api/externo/buscar?q=\(API.codificar(q))", tiempo: 45)
    }

    private var explorar: some View {
        VStack(alignment: .leading, spacing: 22) {
            if !recientes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Búsquedas recientes").titulo()
                        Spacer()
                        Button("Borrar") { recientesGuardadas = "" }.font(.subheadline)
                    }
                    FlujoEtiquetas(etiquetas: recientes) { texto = $0 }
                }
                .padding(.horizontal)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Prueba con un ánimo").titulo()
                FlujoEtiquetas(etiquetas: ["música relajante", "para el gym", "fiesta", "romántica", "para estudiar", "triste"]) { texto = $0 }
            }
            .padding(.horizontal)
            if !generos.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Explorar todo").titulo()
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(generos) { TarjetaGenero(genero: $0) }
                    }
                }
                .padding(.horizontal)
            }
        }
        .padding(.vertical)
    }

    /// Pestañas de resultados, las mismas de la web (`#/buscar?q=…&tab=…`).
    enum PestanaBusqueda: String, CaseIterable, Identifiable {
        case todo = "Todo", canciones = "Canciones", artistas = "Artistas", albumes = "Álbumes", playlists = "Playlists", personas = "Personas"
        var id: String { rawValue }
    }

    @ViewBuilder
    private func resultados(_ r: Busqueda) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(PestanaBusqueda.allCases) { p in
                        Button { withAnimation(.snappy) { pestana = p } } label: {
                            Text(p.rawValue).font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .foregroundStyle(pestana == p ? Color.black : Tema.texto)
                                .background { if pestana == p { Capsule().fill(Color.white) } }
                                .fondoCristal(Capsule(), relleno: pestana == p ? .clear : Tema.tarjeta, interactivo: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(pestana == p ? .isSelected : [])
                    }
                }
                .padding(.horizontal)
            }
            if r.vacia {
                EstadoVista(icono: "magnifyingglass", titulo: "Sin resultados para “\(texto)”", texto: "Revisa la ortografía o prueba con menos palabras.")
            } else {
                switch pestana {
                case .todo: todo(r)
                case .canciones:
                    if r.canciones.isEmpty { EstadoVista(icono: "music.note", titulo: "No hay canciones") }
                    else { ListaCanciones(canciones: r.canciones, contexto: "buscar") }
                case .artistas:
                    if r.artistas.isEmpty { EstadoVista(icono: "music.mic", titulo: "No hay artistas") }
                    else { cuadricula(minimo: 110) { ForEach(r.artistas) { TarjetaArtista(artista: $0, ancho: 105) } } }
                case .albumes:
                    if r.albumes.isEmpty { EstadoVista(icono: "square.stack", titulo: "No hay álbumes") }
                    else { cuadricula(minimo: 150) { ForEach(r.albumes) { TarjetaAlbum(album: $0, ancho: 156) } } }
                case .playlists:
                    if r.playlists.isEmpty { EstadoVista(icono: "music.note.list", titulo: "No hay playlists") }
                    else { cuadricula(minimo: 150) { ForEach(r.playlists) { TarjetaPlaylist(playlist: $0, ancho: 156) } } }
                case .personas:
                    if r.usuarios.isEmpty { EstadoVista(icono: "person.2", titulo: "No encontramos a nadie con ese nombre") }
                    else { VStack(spacing: 12) { ForEach(r.usuarios) { FilaPersona(persona: $0) } }.padding(.horizontal) }
                }
            }
            if pestana == .todo || pestana == .canciones, let x = externas, x.disponible, !(x.canciones.isEmpty && x.radios.isEmpty) {
                seccionExterna(x)
            }
        }
        .padding(.vertical)
    }

    /// «En internet»: canciones gratis (con «＋» para guardar las de licencia libre en el servidor) y radios en vivo.
    @ViewBuilder
    private func seccionExterna(_ x: BusquedaExterna) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Label("En internet", systemImage: "globe").font(.title3.weight(.bold))
                Spacer()
                Text("Gratis").font(.caption.weight(.semibold)).foregroundStyle(Tema.secundario)
            }
            .padding(.horizontal)
            ForEach(Array(x.canciones.enumerated()), id: \.offset) { i, c in
                let meta = x.meta.indices.contains(i) ? x.meta[i] : nil
                HStack(spacing: 4) {
                    FilaCancion(cancion: c, detalle: meta?.fuenteNombre) {
                        // Ya está en la biblioteca: suena la tuya (con letra y portada)
                        if let id = meta?.enBiblioteca {
                            Task {
                                if let tuya: Cancion = try? await API.get("/api/canciones/\(id)") { Reproductor.compartido.reproducir([tuya], contexto: "buscar") }
                                else { Reproductor.compartido.reproducir(x.canciones, desde: i, contexto: "externo") }
                            }
                        } else {
                            Reproductor.compartido.reproducir(x.canciones, desde: i, contexto: "externo")
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        if meta?.enBiblioteca != nil {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.black, .green)
                                .offset(x: 36, y: 34)
                                .accessibilityLabel("Ya está en tu biblioteca")
                        }
                    }
                    if meta?.guardable == true {
                        Button { Task { await guardar(c.id) } } label: {
                            Image(systemName: guardadas.contains(c.id) ? "checkmark.circle.fill" : "plus.circle")
                                .font(.title3).frame(width: 40, height: 44)
                        }
                        .buttonStyle(.plain)
                        .disabled(guardadas.contains(c.id))
                        .accessibilityLabel("Guardar en el servidor")
                    }
                }
                .padding(.horizontal)
            }
            if !x.radios.isEmpty {
                Label("Radios en vivo", systemImage: "dot.radiowaves.left.and.right").font(.headline).padding(.horizontal).padding(.top, 6)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(x.radios.enumerated()), id: \.offset) { _, c in
                            Button { Reproductor.compartido.reproducir([c], contexto: "externo") } label: {
                                HStack(spacing: 10) {
                                    Portada(ruta: c.portadaUrl, tamano: 44, radio: 8, icono: "dot.radiowaves.left.and.right")
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(c.nombre).font(.subheadline.weight(.semibold)).lineLimit(1)
                                        Text(c.artista).font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
                                    }
                                    .frame(width: 140, alignment: .leading)
                                }
                                .padding(8)
                                .fondoCristal(RoundedRectangle(cornerRadius: 14, style: .continuous), interactivo: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
        .padding(.top, 8)
    }

    private func guardar(_ id: Int) async {
        do {
            try await API.hacer("POST", "/api/externo/\(id)/guardar")
            guardadas.insert(id)
            Avisos.compartido.mostrar("Guardada en el servidor")
        } catch { Avisos.compartido.error(error) }
    }

    private func cuadricula<C: View>(minimo: CGFloat, @ViewBuilder _ contenido: () -> C) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimo), spacing: 14)], alignment: .leading, spacing: 18) { contenido() }
            .padding(.horizontal)
    }

    @ViewBuilder
    private func todo(_ r: Busqueda) -> some View {
        LazyVStack(alignment: .leading, spacing: 28) {
            if let e = r.estilo, !e.canciones.isEmpty {
                // Género o ánimo ("banda", "relajante"): su música lista para escuchar, como en la web.
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Según lo que buscaste", systemImage: "sparkles").font(.caption.weight(.bold)).foregroundStyle(Tema.lila)
                        Text(e.titulo).font(.system(.title2, design: .rounded).weight(.heavy))
                        Text(Formato.canciones(e.total ?? e.canciones.count) + " en el servidor").font(.subheadline).foregroundStyle(Tema.secundario)
                        HStack(spacing: 10) {
                            Button { guardarReciente(texto); Reproductor.compartido.reproducir(e.canciones, contexto: "buscar") } label: {
                                Label("Reproducir", systemImage: "play.fill")
                            }.buttonStyle(BotonPrincipal())
                            Button { guardarReciente(texto); Reproductor.compartido.reproducir(e.canciones, contexto: "buscar", mezclar: true) } label: {
                                Label("Aleatorio", systemImage: "shuffle")
                            }.buttonStyle(BotonSecundario())
                        }
                        .padding(.top, 6)
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LinearGradient(
                        colors: [Tema.lila.opacity(0.18), Tema.celeste.opacity(0.08), Tema.rosa.opacity(0.14)], startPoint: .topLeading, endPoint: .bottomTrailing)))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
                    .padding(.horizontal)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(Array(e.canciones.prefix(20))) { TarjetaCancion(cancion: $0, lista: e.canciones, contexto: "buscar") }
                        }
                        .padding(.horizontal)
                    }
                }
            }

            if let principal = resultadoPrincipal(r) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Resultado principal").titulo().padding(.horizontal)
                    principal.padding(.horizontal)
                }
            }

            if !r.canciones.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Canciones").titulo()
                        Spacer()
                        if r.canciones.count > 5 {
                            Button("Mostrar todo") { withAnimation(.snappy) { pestana = .canciones } }
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.25)))
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                    LazyVStack(spacing: 10) {
                        ForEach(Array(r.canciones.prefix(5))) { c in
                            FilaCancion(cancion: c) {
                                guardarReciente(texto)
                                Reproductor.compartido.reproducirSuelta(c, contexto: "buscar")
                            }
                        }
                    }
                    .padding(.horizontal)
                }
            }
            if !r.artistas.isEmpty {
                Carrusel(titulo: "Artistas") { ForEach(Array(r.artistas.prefix(6))) { TarjetaArtista(artista: $0) } }
            }
            if !r.albumes.isEmpty {
                Carrusel(titulo: "Álbumes") { ForEach(Array(r.albumes.prefix(6))) { TarjetaAlbum(album: $0) } }
            }
            if !r.playlists.isEmpty {
                Carrusel(titulo: "Playlists") { ForEach(Array(r.playlists.prefix(6))) { TarjetaPlaylist(playlist: $0) } }
            }
            if !r.usuarios.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Personas").titulo()
                    ForEach(Array(r.usuarios.prefix(6))) { FilaPersona(persona: $0) }
                }
                .padding(.horizontal)
            }
            if !r.generos.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Géneros").titulo()
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(r.generos) { TarjetaGenero(genero: $0) }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    /// Igual que la web: el artista si su nombre empieza por lo buscado (o no hay canciones); si no, la primera canción.
    private func resultadoPrincipal(_ r: Busqueda) -> AnyView? {
        let consulta = texto.trimmingCharacters(in: .whitespaces).lowercased()
        if let a = r.artistas.first, a.nombre.lowercased().hasPrefix(consulta) || r.canciones.isEmpty {
            return AnyView(TarjetaResultado(titulo: a.nombre, etiqueta: "Artista", detalle: nil, ruta: a.portadaUrl, redonda: true,
                                            destino: .artista(a.nombre)) {
                guardarReciente(texto)
                Task {
                    if let cs: [Cancion] = try? await API.get("/api/shuffle/artista/\(API.segmento(a.nombre))?cantidad=50"), !cs.isEmpty {
                        Reproductor.compartido.reproducir(cs, contexto: "artista")
                    }
                }
            })
        }
        if let c = r.canciones.first {
            return AnyView(TarjetaResultado(titulo: c.nombre, etiqueta: "Canción", detalle: c.artista, ruta: c.portadaUrl, redonda: false, destino: nil) {
                guardarReciente(texto)
                Reproductor.compartido.reproducirSuelta(c, contexto: "buscar")
            })
        }
        return nil
    }

    private func guardarReciente(_ q: String) {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        var lista = recientes.filter { $0.lowercased() != t.lowercased() }
        lista.insert(t, at: 0)
        recientesGuardadas = lista.prefix(8).joined(separator: "\n")
    }
}

/// Etiquetas que se acomodan en varias líneas.
struct FlujoEtiquetas: View {
    let etiquetas: [String]
    let accion: (String) -> Void

    var body: some View {
        Flujo(espacio: 8) {
            ForEach(etiquetas, id: \.self) { e in
                Button { accion(e) } label: {
                    Text(e).font(.subheadline)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(Tema.tarjeta))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Distribución en filas que saltan de línea.
struct Flujo: Layout {
    var espacio: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ancho = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, alto: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let t = s.sizeThatFits(.unspecified)
            if x + t.width > ancho, x > 0 { x = 0; y += alto + espacio; alto = 0 }
            x += t.width + espacio
            maxX = max(maxX, x)
            alto = max(alto, t.height)
        }
        return CGSize(width: min(maxX, ancho), height: y + alto)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, alto: CGFloat = 0
        for s in subviews {
            let t = s.sizeThatFits(.unspecified)
            if x + t.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += alto + espacio; alto = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(t))
            x += t.width + espacio
            alto = max(alto, t.height)
        }
    }
}

/// Tarjeta grande de "Resultado principal" (artista redondo o canción) con botón de reproducir.
struct TarjetaResultado: View {
    let titulo: String
    let etiqueta: String
    let detalle: String?
    let ruta: String?
    let redonda: Bool
    let destino: Destino?
    let reproducir: () -> Void

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let destino {
                    NavigationLink(value: destino) { contenido }.buttonStyle(.plain)
                } else {
                    Button(action: reproducir) { contenido }.buttonStyle(.plain)
                }
            }
            Button(action: reproducir) {
                Image(systemName: "play.fill").font(.title3).foregroundStyle(.black)
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(Color.white))
                    .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .padding(16)
            .accessibilityLabel("Reproducir \(titulo)")
        }
    }

    private var contenido: some View {
        VStack(alignment: .leading, spacing: 12) {
            if redonda {
                ImagenRemota(ruta: ruta, icono: "music.mic", redonda: true).frame(width: 92, height: 92)
            } else {
                Portada(ruta: ruta, tamano: 92, radio: 8)
            }
            Text(titulo).font(.system(.title2, design: .rounded).weight(.heavy)).lineLimit(2)
            HStack(spacing: 8) {
                Text(etiqueta).font(.caption.weight(.bold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.1)))
                if let detalle { Text(detalle).font(.subheadline).foregroundStyle(Tema.secundario).lineLimit(1) }
            }
        }
        .padding(18)
        .padding(.trailing, 60)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Tema.tarjeta))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Respuesta de /api/externo/buscar: canciones y radios con el mismo formato que las del servidor (id negativo).
struct BusquedaExterna: Decodable {
    struct Meta: Decodable { var fuenteNombre: String?; var guardable: Bool?; var enBiblioteca: Int? }
    var disponible: Bool
    var canciones: [Cancion]
    var radios: [Cancion]
    var meta: [Meta]
    /// Fuentes que el servidor aún está consultando (se vuelve a preguntar en unos segundos).
    var pendientes: [String]

    private enum Claves: String, CodingKey { case disponible, canciones, radios, pendientes }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Claves.self)
        disponible = (try? c.decode(Bool.self, forKey: .disponible)) ?? false
        canciones = (try? c.decode([Cancion].self, forKey: .canciones)) ?? []
        radios = (try? c.decode([Cancion].self, forKey: .radios)) ?? []
        meta = (try? c.decode([Meta].self, forKey: .canciones)) ?? []
        pendientes = (try? c.decode([String].self, forKey: .pendientes)) ?? []
    }
}
