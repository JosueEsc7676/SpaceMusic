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
    /// Registro en el servidor de lo que el iPhone encontró por su cuenta (para reproducirlo y darle «Me gusta»).
    @State private var registro: Task<Void, Never>?
    @State private var biblioteca = Biblioteca.compartida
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
            registro = nil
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
                    if !Task.isCancelled { externas = x?.busqueda }
                    if let directa = x, let pagina = directa.pagina, !Task.isCancelled {
                        // Encontrada por el iPhone: se registra en el servidor (solo datos, ~0,1 s) y se piden más páginas
                        await registrarYAmpliar(q, pagina)
                    } else if let y = x?.busqueda, !y.pendientes.isEmpty, !Task.isCancelled {
                        // Respaldo por el servidor: las fuentes lentas se agregan cuando termina
                        try? await Task.sleep(for: .seconds(9))
                        if !Task.isCancelled, let z: BusquedaExterna = try? await API.get("/api/externo/buscar?q=\(API.codificar(q))", tiempo: 45) { externas = z }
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

    /// Primero busca el propio iPhone (directo, ~1 s, sin esperar al servidor); si falla, la búsqueda del servidor.
    private static func buscarEnInternet(_ q: String, admin: Bool) async -> (busqueda: BusquedaExterna, pagina: BusquedaDirecta.Pagina?)? {
        guard admin, await BusquedaDirecta.disponible() else { return nil }
        if let p = try? await BusquedaDirecta.buscar(q), !p.canciones.isEmpty, let b = BusquedaDirecta.comoBusqueda(p.canciones) {
            return (b, p)
        }
        guard let b: BusquedaExterna = try? await API.get("/api/externo/buscar?q=\(API.codificar(q))", tiempo: 45) else { return nil }
        return (b, nil)
    }

    /// Registra lo encontrado (el servidor devuelve lo mismo con «ya lo tienes») y trae 2 páginas más (hasta ~60).
    private func registrarYAmpliar(_ q: String, _ primera: BusquedaDirecta.Pagina) async {
        var pagina = primera
        for vuelta in 0..<3 {
            let lote = pagina.canciones
            let t = Task<BusquedaExterna?, Never> {
                let r: BusquedaExterna? = try? await API.enviarLista("/api/externo/registrar", lote)
                return r
            }
            registro = Task { _ = await t.value }
            if let r = await t.value, !Task.isCancelled, r.disponible, !r.canciones.isEmpty {
                externas = vuelta == 0 ? r : (externas.map { $0.agregando(r) } ?? r)
            }
            guard vuelta < 2, !Task.isCancelled, let sig = pagina.siguiente,
                  let mas = try? await BusquedaDirecta.buscar(q, continuacion: sig), !mas.canciones.isEmpty else { return }
            pagina = mas
        }
    }

    /// Espera a que el servidor conozca la canción (si se toca justo al aparecer) y luego hace la acción.
    private func trasRegistro(_ accion: @escaping @MainActor () -> Void) {
        let r = registro
        Task { @MainActor in _ = await r?.value; accion() }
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
                    FilaCancion(cancion: c, detalle: meta?.fuenteNombre == "Internet" ? nil : meta?.fuenteNombre) {
                        // Ya está en la biblioteca: suena la tuya (con letra y portada)
                        if let id = meta?.enBiblioteca {
                            Task {
                                if let tuya: Cancion = try? await API.get("/api/canciones/\(id)") { Reproductor.compartido.reproducir([tuya], contexto: "buscar") }
                                else { Reproductor.compartido.reproducir(x.canciones, desde: i, contexto: "externo") }
                            }
                        } else {
                            trasRegistro { Reproductor.compartido.reproducir(x.canciones, desde: i, contexto: "externo") }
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
                    // «Me gusta» sin descargarla al servidor
                    Button { trasRegistro { Biblioteca.compartida.alternarFavorito(c) } } label: {
                        Image(systemName: biblioteca.esFavorita(c.id) ? "heart.fill" : "heart")
                            .font(.title3).foregroundStyle(biblioteca.esFavorita(c.id) ? Tema.celeste : .primary)
                            .frame(width: 36, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(biblioteca.esFavorita(c.id) ? "Quitar de Me gusta" : "Me gusta")
                    if meta?.guardable == true {
                        Button { trasRegistro { Task { await guardar(c.id) } } } label: {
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

    init(disponible: Bool, canciones: [Cancion], radios: [Cancion], meta: [Meta], pendientes: [String]) {
        self.disponible = disponible; self.canciones = canciones; self.radios = radios; self.meta = meta; self.pendientes = pendientes
    }

    /// Une otra página al final (sin repetir canciones).
    func agregando(_ otra: BusquedaExterna) -> BusquedaExterna {
        var b = self
        let ya = Set(canciones.map(\.id))
        for (i, c) in otra.canciones.enumerated() where !ya.contains(c.id) {
            b.canciones.append(c)
            b.meta.append(otra.meta.indices.contains(i) ? otra.meta[i] : Meta(fuenteNombre: nil, guardable: true, enBiblioteca: nil))
        }
        return b
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Claves.self)
        disponible = (try? c.decode(Bool.self, forKey: .disponible)) ?? false
        canciones = (try? c.decode([Cancion].self, forKey: .canciones)) ?? []
        radios = (try? c.decode([Cancion].self, forKey: .radios)) ?? []
        meta = (try? c.decode([Meta].self, forKey: .canciones)) ?? []
        pendientes = (try? c.decode([String].self, forKey: .pendientes)) ?? []
    }
}

/// Búsqueda de música de internet hecha por el propio iPhone, directo a YouTube Music (la misma consulta que hace
/// su página web), sin esperar al servidor: ~1 s por página de 20 canciones. Lo encontrado se registra después en
/// el servidor (`/api/externo/registrar`), que es quien saca el audio. Si algo falla se usa la búsqueda del servidor.
enum BusquedaDirecta {
    struct Pagina { var canciones: [[String: Any]]; var siguiente: String? }

    private static let version = "1.20241127.01.00"
    /// Sin cookies ni caché: cada búsqueda es anónima.
    private static let sesion: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        return URLSession(configuration: c)
    }()
    @MainActor private static var estado: (cuando: Date, disponible: Bool)?

    /// La música de internet está activada en el servidor para esta cuenta (se pregunta como mucho cada 10 min).
    @MainActor static func disponible() async -> Bool {
        if let e = estado, Date().timeIntervalSince(e.cuando) < 600 { return e.disponible }
        struct Estado: Decodable { var disponible: Bool? }
        let r: Estado? = try? await API.get("/api/externo/estado", tiempo: 10)
        let d = r?.disponible ?? false
        if r != nil { estado = (Date(), d) }
        return d
    }

    /// Una página de canciones; con `continuacion` trae la siguiente.
    static func buscar(_ q: String, continuacion: String? = nil) async throws -> Pagina {
        var direccion = "https://music.youtube.com/youtubei/v1/search?prettyPrint=false"
        var cuerpo: [String: Any] = [:]
        if let continuacion {
            direccion += "&ctoken=\(continuacion)&continuation=\(continuacion)&type=next"
        } else {
            cuerpo["query"] = q
            cuerpo["params"] = "EgWKAQIIAWoMEA4QChADEAQQCRAF" // solo canciones
        }
        cuerpo["context"] = ["client": ["clientName": "WEB_REMIX", "clientVersion": version, "hl": "es",
                                        "gl": Locale.current.region?.identifier ?? "US"]]
        guard let url = URL(string: direccion) else { throw URLError(.badURL) }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        r.setValue("67", forHTTPHeaderField: "X-YouTube-Client-Name")
        r.setValue(version, forHTTPHeaderField: "X-YouTube-Client-Version")
        r.httpBody = try JSONSerialization.data(withJSONObject: cuerpo)
        let (datos, resp) = try await sesion.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let json = try JSONSerialization.jsonObject(with: datos)
        var estantes: [[String: Any]] = []
        buscarEstantes(json, &estantes)
        var pagina = Pagina(canciones: [], siguiente: nil)
        for s in estantes {
            for it in s["contents"] as? [Any] ?? [] { if let f = fila(it) { pagina.canciones.append(f) } }
            for c in s["continuations"] as? [[String: Any]] ?? [] {
                if let t = (c["nextContinuationData"] as? [String: Any])?["continuation"] as? String { pagina.siguiente = t }
            }
        }
        return pagina
    }

    private static func buscarEstantes(_ o: Any, _ r: inout [[String: Any]]) {
        if let d = o as? [String: Any] {
            for (k, v) in d {
                if k == "musicShelfRenderer" || k == "musicShelfContinuation", let s = v as? [String: Any] { r.append(s) }
                else { buscarEstantes(v, &r) }
            }
        } else if let a = o as? [Any] {
            for v in a { buscarEstantes(v, &r) }
        }
    }

    /// Una fila de resultados → {videoId, titulo, artista, album, duracion, portada}.
    private static func fila(_ it: Any) -> [String: Any]? {
        guard let r = (it as? [String: Any])?["musicResponsiveListItemRenderer"] as? [String: Any] else { return nil }
        let columnas: [[[String: Any]]] = (r["flexColumns"] as? [[String: Any]] ?? []).map {
            (($0["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"] as? [String: Any])?["runs"] as? [[String: Any]] ?? []
        }
        guard let primera = columnas.first, !primera.isEmpty else { return nil }
        let vid = ((r["playlistItemData"] as? [String: Any])?["videoId"] as? String)
            ?? (((primera[0]["navigationEndpoint"] as? [String: Any])?["watchEndpoint"] as? [String: Any])?["videoId"] as? String)
        guard let vid, vid.count == 11 else { return nil }
        let titulo = primera.compactMap { $0["text"] as? String }.joined()
        // Segunda columna: «Artista • Álbum • 3:25» (sin sesión no trae enlaces: se separa por «•»)
        var grupos: [String] = [""]
        for run in columnas.count > 1 ? columnas[1] : [] {
            let t = run["text"] as? String ?? ""
            if t.trimmingCharacters(in: .whitespaces) == "•" { grupos.append("") } else { grupos[grupos.count - 1] += t }
        }
        var partes = grupos.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var duracion = 0
        if let u = partes.last, let s = segundos(u) { duracion = s; partes.removeLast() }
        let miniaturas = (((r["thumbnail"] as? [String: Any])?["musicThumbnailRenderer"] as? [String: Any])?["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let portada = (miniaturas?.last?["url"] as? String)?.replacingOccurrences(of: #"=w\d+-h\d+"#, with: "=w544-h544", options: .regularExpression)
        var m: [String: Any] = ["videoId": vid, "titulo": titulo, "artista": partes.first ?? "", "duracion": duracion]
        if partes.count > 1 { m["album"] = partes[1] }
        if let portada { m["portada"] = portada }
        return m
    }

    private static func segundos(_ t: String) -> Int? {
        guard t.range(of: #"^\d+(:\d{2}){1,2}$"#, options: .regularExpression) != nil else { return nil }
        return t.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }

    /// El mismo id negativo que calcula el servidor (FNV-1a de «youtube:<videoId>», 50 bits).
    static func idExterno(_ clave: String) -> Int {
        var h: UInt64 = 1469598103934665603
        for b in clave.utf8 { h ^= UInt64(b); h = h &* 1099511628211 }
        return -Int((h & ((1 << 50) - 1)) + 1)
    }

    /// Lo encontrado con el formato de la búsqueda del servidor (para mostrarlo al instante).
    static func comoBusqueda(_ l: [[String: Any]]) -> BusquedaExterna? {
        let canciones: [[String: Any]] = l.compactMap { m in
            guard let vid = m["videoId"] as? String else { return nil }
            let artista = (m["artista"] as? String) ?? ""
            var c: [String: Any] = ["id": idExterno("youtube:" + vid), "nombre": m["titulo"] as? String ?? "",
                                    "artista": artista.isEmpty ? "Artista desconocido" : artista,
                                    "album": m["album"] as? String ?? "Single", "genero": "",
                                    "duracionSegundos": m["duracion"] as? Int ?? 0, "formato": "m4a",
                                    "fuente": "youtube", "fuenteNombre": "Internet", "guardable": true]
            if let p = m["portada"] { c["portadaUrl"] = p }
            return c
        }
        guard let d = try? JSONSerialization.data(withJSONObject: ["disponible": true, "canciones": canciones]) else { return nil }
        return try? JSONDecoder().decode(BusquedaExterna.self, from: d)
    }
}
