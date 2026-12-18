import SwiftUI

struct BuscarVista: View {
    @State private var texto = ""
    @State private var intento = 0
    @State private var resultado: Busqueda?
    @State private var generos: [Genero] = []
    @State private var buscando = false
    /// Búsquedas de internet en curso (canciones / artistas, álbumes y playlists).
    @State private var buscandoNet = false
    @State private var buscandoCol = false
    @State private var colecciones: ColeccionesInternet?
    @State private var error: String?
    @State private var pestana: PestanaBusqueda = .todo
    /// Canciones de internet (para las cuentas que la tienen activada).
    @State private var externas: BusquedaExterna?
    @State private var guardadas: Set<Int> = []
    /// Registro en el servidor de lo que el iPhone encontró por su cuenta (para reproducirlo y darle «Me gusta»).
    @State private var registro: Task<Void, Never>?
    @State private var biblioteca = Biblioteca.compartida
    @AppStorage("busquedasRecientes") private var recientesGuardadas = ""

    private var recientes: [String] { recientesGuardadas.split(separator: "\n").map(String.init) }

    private var consulta: String { texto.trimmingCharacters(in: .whitespaces) }
    private var clave: String { texto + "\n" + String(intento) }
    /// Algo de internet ya está en pantalla (canciones, artistas, álbumes o playlists).
    private var hayInternet: Bool { (externas?.canciones.isEmpty == false) || (colecciones?.vacia == false) }
    private var cargandoAlgo: Bool { buscando || buscandoNet || buscandoCol }
    private static var sinResultados: Busqueda { try! JSONDecoder().decode(Busqueda.self, from: Data("{}".utf8)) }

    var body: some View {
        ScrollView {
            if consulta.isEmpty {
                explorar
            } else if let r = resultado ?? (hayInternet ? Self.sinResultados : nil) {
                resultados(r)
            } else if let error, !buscandoNet, !buscandoCol {
                EstadoVista(icono: "wifi.exclamationmark", titulo: "No se pudo buscar", texto: error) { intento += 1 }
            } else if !cargandoAlgo {
                resultados(Self.sinResultados)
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
        // 1) Tu biblioteca del servidor (en «solo internet» sus canciones, artistas y álbumes quedan ocultos)
        .task(id: clave) {
            let q = consulta
            resultado = nil
            error = nil
            buscando = !q.isEmpty
            guard !q.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(280))
            if Task.isCancelled { return }
            defer { if !Task.isCancelled { buscando = false } }
            do {
                async let est = BusquedaDirecta.estadoActual()
                var r: Busqueda = try await API.get("/api/buscar?q=\(API.codificar(q))")
                let e = await est
                if e.disponible && e.soloInternet { r.canciones = []; r.artistas = []; r.albumes = []; r.estilo = nil }
                if !Task.isCancelled { resultado = r; error = nil }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                // Sin servidor no se muestra el error: la música de internet sigue funcionando desde el iPhone
                self.error = SinServidor.compartido.activo ? nil : error.localizedDescription
                var local = Self.sinResultados
                local.canciones = GenerosLocales.pistas.filter { ($0.nombre + " " + $0.artista + " " + $0.album).localizedStandardContains(q) }
                let opciones = generos.isEmpty ? GenerosLocales.lista() : generos
                local.generos = opciones.filter { $0.nombre.localizedStandardContains(q) }
                resultado = local
            }
        }
        // 2) Canciones de internet: las busca el propio iPhone (~1 s), sin esperar al servidor
        .task(id: clave) {
            let q = consulta
            externas = nil
            registro = nil
            buscandoNet = !q.isEmpty
            guard !q.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(280))
            if Task.isCancelled { return }
            guard await BusquedaDirecta.estadoActual().disponible, !Task.isCancelled else { buscandoNet = false; return }
            let x = await Self.buscarEnInternet(q)
            if Task.isCancelled { return }
            externas = x?.busqueda
            buscandoNet = false
            // Las primeras se dejan listas: al tocarlas suenan sin esperar
            if let primeras = x?.busqueda.canciones.prefix(3) {
                Task.detached(priority: .utility) { for c in primeras { if let v = c.ytId { _ = try? await DirectoYT.audio(v) } } }
            }
            if let directa = x, let pagina = directa.pagina {
                // Encontrada por el iPhone: se registra en el servidor (solo datos, ~0,1 s) y se piden más páginas
                await registrarYAmpliar(q, pagina)
            } else if let y = x?.busqueda, !y.pendientes.isEmpty {
                // Respaldo por el servidor: las fuentes lentas se agregan cuando termina
                try? await Task.sleep(for: .seconds(9))
                if !Task.isCancelled, let z: BusquedaExterna = try? await API.get("/api/externo/buscar?q=\(API.codificar(q))", tiempo: 45) { externas = z }
            }
        }
        // 3) Artistas, álbumes y playlists de internet (también directo desde el iPhone)
        .task(id: clave) {
            let q = consulta
            colecciones = nil
            buscandoCol = !q.isEmpty
            guard !q.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(280))
            if Task.isCancelled { return }
            guard await BusquedaDirecta.estadoActual().disponible, !Task.isCancelled else { buscandoCol = false; return }
            let c = await ColeccionesInternet.buscar(q)
            if Task.isCancelled { return }
            colecciones = c
            buscandoCol = false
        }
        .task { if generos.isEmpty { generos = GenerosLocales.lista()
            if let lista: [Genero] = try? await API.get("/api/generos"), !lista.isEmpty { generos = lista } } }
    }

    /// Primero busca el propio iPhone (directo, ~1 s, sin esperar al servidor); si falla, la búsqueda del servidor.
    private static func buscarEnInternet(_ q: String) async -> (busqueda: BusquedaExterna, pagina: BusquedaDirecta.Pagina?)? {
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
                if SinServidor.compartido.activo { return nil }
                let r: BusquedaExterna? = try? await API.enviarLista("/api/externo/registrar", lote)
                return r
            }
            registro = Task { _ = await t.value }
            if let r = await t.value, !Task.isCancelled, r.disponible, !r.canciones.isEmpty {
                for (i, c) in r.canciones.enumerated() where r.meta.indices.contains(i) {
                    if let local = r.meta[i].enBiblioteca { Biblioteca.compartida.vincular(c.id, con: local) }
                }
                externas = vuelta == 0 ? r : (externas.map { $0.agregando(r) } ?? r)
            } else if vuelta > 0, !Task.isCancelled, let r = BusquedaDirecta.comoBusqueda(lote) {
                externas = externas?.agregando(r) ?? r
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
            let net = colecciones ?? ColeccionesInternet()
            let internetCanciones: BusquedaExterna? = externas.flatMap { $0.disponible && !($0.canciones.isEmpty && $0.radios.isEmpty) ? $0 : nil }
            if r.vacia && !hayInternet {
                if cargandoAlgo { Cargando() }
                else { EstadoVista(icono: "magnifyingglass", titulo: "Sin resultados para “\(texto)”", texto: "Revisa la ortografía o prueba con menos palabras.") }
            } else {
                switch pestana {
                case .todo:
                    todo(r)
                    if let x = internetCanciones { seccionExterna(x) }
                    coleccionesTodo(net, r)
                case .canciones:
                    if !r.canciones.isEmpty { ListaCanciones(canciones: r.canciones, contexto: "buscar") }
                    if let x = internetCanciones { seccionExterna(x) }
                    else if r.canciones.isEmpty { vacio("music.note", "No hay canciones") }
                case .artistas:
                    if !r.artistas.isEmpty { cuadricula(minimo: 110) { ForEach(r.artistas) { TarjetaArtista(artista: $0, ancho: 105) } } }
                    if !net.artistas.isEmpty { cuadricula(minimo: 110) { ForEach(net.artistas) { TarjetaInternet(item: $0, tipo: .artista, ancho: 105) } } }
                    if r.artistas.isEmpty && net.artistas.isEmpty { vacio("music.mic", "No hay artistas") }
                case .albumes:
                    if !r.albumes.isEmpty { cuadricula(minimo: 150) { ForEach(r.albumes) { TarjetaAlbum(album: $0, ancho: 156) } } }
                    if !net.albumes.isEmpty { cuadricula(minimo: 150) { ForEach(net.albumes) { TarjetaInternet(item: $0, tipo: .album, ancho: 156) } } }
                    if r.albumes.isEmpty && net.albumes.isEmpty { vacio("square.stack", "No hay álbumes") }
                case .playlists:
                    if !r.playlists.isEmpty { cuadricula(minimo: 150) { ForEach(r.playlists) { TarjetaPlaylist(playlist: $0, ancho: 156) } } }
                    if !net.playlists.isEmpty { cuadricula(minimo: 150) { ForEach(net.playlists) { TarjetaInternet(item: $0, tipo: .playlist, ancho: 156) } } }
                    if r.playlists.isEmpty && net.playlists.isEmpty { vacio("music.note.list", "No hay playlists") }
                case .personas:
                    if r.usuarios.isEmpty { vacio("person.2", "No encontramos a nadie con ese nombre") }
                    else { VStack(spacing: 12) { ForEach(r.usuarios) { FilaPersona(persona: $0) } }.padding(.horizontal) }
                }
                if buscando && resultado == nil {
                    Label("Buscando en tu biblioteca…", systemImage: "hourglass").font(.footnote).foregroundStyle(Tema.secundario).padding(.horizontal)
                }
            }
        }
        .padding(.vertical)
    }

    /// «En internet»: canciones gratis (con «＋» para guardar las de licencia libre en el servidor) y radios en vivo.
    @ViewBuilder
    private func seccionExterna(_ x: BusquedaExterna) -> some View {
        VStack(alignment: .leading, spacing: 12) {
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
                        } else if c.ytId != nil {
                            // Suena al instante, directo de YouTube (el registro en el servidor sigue de fondo)
                            Reproductor.compartido.reproducir(x.canciones, desde: i, contexto: "externo")
                        } else {
                            trasRegistro { Reproductor.compartido.reproducir(x.canciones, desde: i, contexto: "externo") }
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        // Solo con música del servidor e internet a la vez (con «solo internet» no hay biblioteca que mostrar)
                        if meta?.enBiblioteca != nil, !BusquedaDirecta.actual.soloInternet {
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
                    if c.ytId != nil {
                        DescargaDirectaBoton(cancion: c, servidor: meta?.guardable == true && !SinServidor.compartido.activo && !BusquedaDirecta.actual.descargasCelular) {
                            trasRegistro { Task { await guardar(c.id) } }
                        }
                    } else if meta?.guardable == true {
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

    /// Sin resultados todavía: si algo sigue buscando se espera; si no, el aviso.
    @ViewBuilder
    private func vacio(_ icono: String, _ titulo: String) -> some View {
        if cargandoAlgo { Cargando() } else { EstadoVista(icono: icono, titulo: titulo) }
    }

    /// Pestaña «Todo»: artistas, álbumes y playlists de internet (con sus canciones, sencillos y portadas al entrar).
    @ViewBuilder
    private func coleccionesTodo(_ n: ColeccionesInternet, _ r: Busqueda) -> some View {
        LazyVStack(alignment: .leading, spacing: 28) {
            if !n.artistas.isEmpty {
                Carrusel(titulo: r.artistas.isEmpty ? "Artistas" : "Más artistas") {
                    ForEach(Array(n.artistas.prefix(10))) { TarjetaInternet(item: $0, tipo: .artista, ancho: 120) }
                }
            }
            if !n.albumes.isEmpty {
                Carrusel(titulo: r.albumes.isEmpty ? "Álbumes y sencillos" : "Más álbumes y sencillos") {
                    ForEach(Array(n.albumes.prefix(10))) { TarjetaInternet(item: $0, tipo: .album) }
                }
            }
            if !n.playlists.isEmpty {
                Carrusel(titulo: r.playlists.isEmpty ? "Playlists" : "Más playlists") {
                    ForEach(Array(n.playlists.prefix(10))) { TarjetaInternet(item: $0, tipo: .playlist) }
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
    @MainActor private static var estado: (cuando: Date, valor: EstadoInternet)?

    /// Lo último que se supo del estado (sin esperar; al abrir la app, lo guardado la vez anterior).
    @MainActor static var actual: EstadoInternet { estado?.valor ?? EstadoInternet.guardado }

    /// Estado de la música de internet para esta cuenta (se pregunta como mucho cada 10 min, o al momento con `renovar`).
    @MainActor static func estadoActual(renovar: Bool = false) async -> EstadoInternet {
        if SinServidor.compartido.activo { return actual }
        if !renovar, let e = estado, Date().timeIntervalSince(e.cuando) < 600 { return e.valor }
        if let r: EstadoInternet = try? await API.get("/api/externo/estado", tiempo: 10) {
            estado = (Date(), r)
            r.guardar()
            return r
        }
        return actual
    }

    /// Para importar no se espera al servidor: vale lo último que se supo; si nunca contestó, se busca directo igual.
    @MainActor static var paraImportar: Bool {
        estado?.valor.disponible ?? (UserDefaults.standard.data(forKey: "estadoInternet") == nil || EstadoInternet.guardado.disponible)
    }

    /// La música de internet está activada en el servidor para esta cuenta.
    @MainActor static func disponible() async -> Bool { await estadoActual().disponible }

    /// Una página de canciones; con `continuacion` trae la siguiente.
    static func buscar(_ q: String, continuacion: String? = nil) async throws -> Pagina {
        let json: Any
        if let continuacion {
            json = try await pedir([:], continuacion: continuacion)
        } else {
            json = try await pedir(["query": q, "params": "EgWKAQIIAWoMEA4QChADEAQQCRAF"]) // solo canciones
        }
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

    /// Filtros de la búsqueda de YouTube Music por tipo.
    private static let filtros = ["artistas": "EgWKAQIgAWoMEA4QChADEAQQCRAF",
                                  "albumes": "EgWKAQIYAWoMEA4QChADEAQQCRAF",
                                  "playlists": "EgeKAQQoAEABagwQDhAKEAMQBBAJEAU="]

    /// Artistas, álbumes y playlists a la vez (3 consultas en paralelo, ~1 s).
    static func colecciones(_ q: String) async -> ColeccionesInternet {
        async let a = coleccionesDe(q, "artistas")
        async let b = coleccionesDe(q, "albumes")
        async let p = coleccionesDe(q, "playlists")
        return ColeccionesInternet(artistas: await a, albumes: await b, playlists: await p)
    }

    static func coleccionesDe(_ q: String, _ tipo: String) async -> [ItemInternet] {
        guard let params = filtros[tipo], let json = try? await pedir(["query": q, "params": params]) else { return [] }
        var estantes: [[String: Any]] = []
        buscarEstantes(json, &estantes)
        var r: [ItemInternet] = []
        var vistos = Set<String>()
        for s in estantes {
            for it in s["contents"] as? [Any] ?? [] {
                if let c = coleccion(it, tipo), vistos.insert(c.id).inserted { r.append(c) }
            }
        }
        return r
    }

    /// Una fila de artista, álbum o playlist → id para abrirlo (browseId), nombre, detalle e imagen.
    private static func coleccion(_ it: Any, _ tipo: String) -> ItemInternet? {
        guard let r = (it as? [String: Any])?["musicResponsiveListItemRenderer"] as? [String: Any],
              let id = ((r["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any])?["browseId"] as? String else { return nil }
        let columnas: [[[String: Any]]] = (r["flexColumns"] as? [[String: Any]] ?? []).map {
            (($0["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"] as? [String: Any])?["runs"] as? [[String: Any]] ?? []
        }
        guard let primera = columnas.first, !primera.isEmpty else { return nil }
        let nombre = (primera.compactMap { $0["text"] as? String }.joined().components(separatedBy: "\n").first ?? "")
            .trimmingCharacters(in: .whitespaces)
        guard !nombre.isEmpty else { return nil }
        var grupos: [String] = [""]
        for run in columnas.count > 1 ? columnas[1] : [] {
            let t = run["text"] as? String ?? ""
            if t.trimmingCharacters(in: .whitespaces) == "•" { grupos.append("") } else { grupos[grupos.count - 1] += t }
        }
        var partes = grupos.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let tipos: Set<String> = ["artista", "artist", "álbum", "album", "sencillo", "single", "ep", "playlist", "lista de reproducción"]
        var subtipo: String?
        if let p = partes.first, tipos.contains(p.lowercased()) { subtipo = p; partes.removeFirst() }
        let detalle: String
        switch tipo {
        case "artistas": detalle = "Artista"
        case "albumes": detalle = ([subtipo ?? "Álbum"] + partes).joined(separator: " • ")
        default: detalle = partes.joined(separator: " • ")
        }
        let miniaturas = (((r["thumbnail"] as? [String: Any])?["musicThumbnailRenderer"] as? [String: Any])?["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let imagen = (miniaturas?.last?["url"] as? String)?.replacingOccurrences(of: #"=w\d+-h\d+"#, with: "=w544-h544", options: .regularExpression)
            .replacingOccurrences(of: #"=s\d+$"#, with: "=s544", options: .regularExpression)
        let limpio = tipo == "playlists" && id.hasPrefix("VL") ? String(id.dropFirst(2)) : id
        return ItemInternet(id: limpio, nombre: nombre, detalle: detalle, imagen: imagen)
    }

    /// Una consulta a la búsqueda de YouTube Music (la misma que usa su página web).
    private static func pedir(_ datos: [String: Any], continuacion: String? = nil, accion: String = "search") async throws -> Any {
        var direccion = "https://music.youtube.com/youtubei/v1/\(accion)?prettyPrint=false"
        var cuerpo = datos
        if let continuacion {
            direccion += "&ctoken=\(continuacion)&continuation=\(continuacion)&type=next"
        }
        cuerpo["context"] = ["client": ["clientName": "WEB_REMIX", "clientVersion": version, "hl": "es",
                                        "gl": DirectoYT.region]]
        guard let url = URL(string: direccion) else { throw URLError(.badURL) }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        r.setValue("67", forHTTPHeaderField: "X-YouTube-Client-Name")
        r.setValue(version, forHTTPHeaderField: "X-YouTube-Client-Version")
        r.httpBody = try JSONSerialization.data(withJSONObject: cuerpo)
        let (respuesta, resp) = try await sesion.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONSerialization.jsonObject(with: respuesta)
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
                                    "fuente": "youtube", "fuenteNombre": "Internet", "guardable": true, "ytId": vid]
            if let p = m["portada"] { c["portadaUrl"] = p }
            return c
        }
        guard let d = try? JSONSerialization.data(withJSONObject: ["disponible": true, "canciones": canciones]) else { return nil }
        return try? JSONDecoder().decode(BusquedaExterna.self, from: d)
    }
}

/// Estado de la música de internet para esta cuenta (lo decide el administrador).
struct EstadoInternet: Codable {
    var disponible = false
    /// Solo música de internet: la del servidor queda oculta (búsqueda, inicio y Me gusta).
    var soloInternet = false
    /// Las canciones de internet se descargan solo en el iPhone (no se guardan en el servidor).
    var descargasCelular = false
    var paraTodos = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.campos()
        disponible = c.bool("disponible") ?? false
        soloInternet = c.bool("soloInternet") ?? false
        descargasCelular = c.bool("descargasCelular") ?? false
        paraTodos = c.bool("paraTodos") ?? false
    }

    /// Lo último guardado (para que el inicio arranque ya en el modo correcto).
    static var guardado: EstadoInternet {
        guard let d = UserDefaults.standard.data(forKey: "estadoInternet"),
              let e = try? JSONDecoder().decode(EstadoInternet.self, from: d) else { return EstadoInternet() }
        return e
    }

    func guardar() {
        if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: "estadoInternet") }
    }
}

/// Artista, álbum o playlist de internet (se abre con su id y se escucha en streaming, sin guardarlo en el servidor).
struct ItemInternet: Decodable, Identifiable, Hashable {
    var id: String
    var nombre: String
    var detalle: String
    var imagen: String?

    init(id: String, nombre: String, detalle: String, imagen: String?) {
        self.id = id; self.nombre = nombre; self.detalle = detalle; self.imagen = imagen
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.campos()
        id = c.texto("id") ?? ""
        nombre = c.texto("nombre") ?? ""
        imagen = c.texto("portada") ?? c.texto("foto")
        var partes: [String] = []
        if let s = c.texto("subtipo"), !s.isEmpty, s != "Álbum" { partes.append(s) }
        for k in ["anio", "artista", "autor"] { if let s = c.texto(k), !s.isEmpty { partes.append(s) } }
        if let n = c.entero("cantidad"), n > 0 { partes.append(Formato.canciones(n)) }
        detalle = partes.joined(separator: " • ")
    }
}

enum TipoInternet: String { case artista, album, playlist }

/// Artistas, álbumes y playlists de internet de una búsqueda.
struct ColeccionesInternet: Decodable {
    var artistas: [ItemInternet] = []
    var albumes: [ItemInternet] = []
    var playlists: [ItemInternet] = []
    var vacia: Bool { artistas.isEmpty && albumes.isEmpty && playlists.isEmpty }

    init() {}
    init(artistas: [ItemInternet], albumes: [ItemInternet], playlists: [ItemInternet]) {
        self.artistas = artistas; self.albumes = albumes; self.playlists = playlists
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.campos()
        artistas = c.lista("artistas"); albumes = c.lista("albumes"); playlists = c.lista("playlists")
    }

    /// Directo desde el iPhone; si no responde, la búsqueda del servidor.
    @MainActor static func buscar(_ q: String) async -> ColeccionesInternet {
        let d = await BusquedaDirecta.colecciones(q)
        if !d.vacia { return d }
        let r: ColeccionesInternet? = try? await API.get("/api/externo/colecciones?q=\(API.codificar(q))", tiempo: 45)
        return r ?? ColeccionesInternet()
    }
}

/// Tarjeta de artista (redonda), álbum o playlist de internet.
struct TarjetaInternet: View {
    let item: ItemInternet
    let tipo: TipoInternet
    var ancho: CGFloat = 150

    private var destino: Destino {
        switch tipo {
        case .artista: return .artistaInternet(item.id)
        case .album: return .albumInternet(item.id)
        case .playlist: return .playlistInternet(item.id)
        }
    }

    var body: some View {
        NavigationLink(value: destino) {
            if tipo == .artista {
                VStack(spacing: 8) {
                    ImagenRemota(ruta: item.imagen, icono: "music.mic", redonda: true).frame(width: ancho, height: ancho)
                    Text(item.nombre).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("Artista").font(.caption).foregroundStyle(Tema.secundario)
                }
                .frame(width: ancho)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Portada(ruta: item.imagen, tamano: ancho, radio: 10, icono: tipo == .album ? "square.stack" : "music.note.list")
                    Text(item.nombre).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(item.detalle.isEmpty ? (tipo == .album ? "Álbum" : "Playlist") : item.detalle)
                        .font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
                }
                .frame(width: ancho, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Página de un artista, álbum o playlist de internet (`/api/externo/yt/...`).
struct PaginaInternet: Decodable {
    var nombre: String
    var imagen: String?
    var detalle: String
    var descripcion: String?
    var canciones: [Cancion]
    var albumes: [ItemInternet]
    var sencillos: [ItemInternet]
    var relacionados: [ItemInternet]

    init(from decoder: Decoder) throws {
        let c = try decoder.campos()
        nombre = c.texto("nombre") ?? ""
        imagen = c.texto("portada") ?? c.texto("foto")
        descripcion = c.texto("descripcion")
        canciones = c.lista("canciones")
        albumes = c.lista("albumes")
        sencillos = c.lista("sencillos")
        relacionados = c.lista("relacionados")
        var partes = ["artista", "autor", "anio"].compactMap { c.texto($0) }.filter { !$0.isEmpty }
        if !canciones.isEmpty { partes.append(Formato.canciones(canciones.count)) }
        detalle = partes.joined(separator: " • ")
    }
}

/// Artista (populares, álbumes, sencillos y parecidos), álbum o playlist de internet, como los de tu biblioteca.
struct PaginaInternetVista: View {
    let tipo: TipoInternet
    let id: String
    @State private var pagina: PaginaInternet?
    @State private var error: String?
    @State private var intento = 0
    @State private var verDescripcion = false

    var body: some View {
        ScrollView {
            if let pagina {
                contenido(pagina)
            } else if let error {
                EstadoVista(icono: "globe", titulo: "No se pudo cargar", texto: error) { intento += 1 }
            } else {
                Cargando()
            }
        }
        .navigationTitle(pagina?.nombre ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: intento) {
            error = nil
            do {
                let p: PaginaInternet = try await API.get("/api/externo/yt/\(tipo.rawValue)/\(API.segmento(id))", tiempo: 45)
                pagina = p
            } catch is CancellationError {
            } catch {
                if pagina == nil { self.error = error.localizedDescription }
            }
        }
    }

    @ViewBuilder
    private func contenido(_ p: PaginaInternet) -> some View {
        LazyVStack(alignment: .leading, spacing: 26) {
            VStack(spacing: 12) {
                if tipo == .artista {
                    ImagenRemota(ruta: p.imagen, icono: "music.mic", redonda: true).frame(width: 190, height: 190)
                } else {
                    Portada(ruta: p.imagen, tamano: 220, radio: 14, icono: tipo == .album ? "square.stack" : "music.note.list")
                }
                Text(p.nombre).font(.system(.title2, design: .rounded).weight(.heavy)).multilineTextAlignment(.center)
                if tipo != .artista, !p.detalle.isEmpty {
                    Text(p.detalle).font(.subheadline).foregroundStyle(Tema.secundario).multilineTextAlignment(.center)
                }
                if let d = p.descripcion, !d.isEmpty {
                    Text(d).font(.footnote).foregroundStyle(Tema.secundario).lineLimit(verDescripcion ? nil : 3)
                        .multilineTextAlignment(.center)
                        .onTapGesture { withAnimation(.snappy) { verDescripcion.toggle() } }
                }
                if !p.canciones.isEmpty {
                    HStack(spacing: 10) {
                        Button { Reproductor.compartido.reproducir(p.canciones, contexto: "externo") } label: {
                            Label("Reproducir", systemImage: "play.fill")
                        }.buttonStyle(BotonPrincipal())
                        Button { Reproductor.compartido.reproducir(p.canciones, contexto: "externo", mezclar: true) } label: {
                            Label("Aleatorio", systemImage: "shuffle")
                        }.buttonStyle(BotonSecundario())
                    }
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal)

            if !p.canciones.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    if tipo == .artista { Text("Populares").titulo().padding(.horizontal) }
                    ListaCanciones(canciones: p.canciones, contexto: "externo", numerada: tipo == .album, mostrarPortada: tipo != .album)
                }
            } else {
                EstadoVista(icono: "music.note", titulo: "No hay canciones disponibles")
            }
            if !p.albumes.isEmpty {
                Carrusel(titulo: "Álbumes") { ForEach(p.albumes) { TarjetaInternet(item: $0, tipo: .album) } }
            }
            if !p.sencillos.isEmpty {
                Carrusel(titulo: "Sencillos y EP") { ForEach(p.sencillos) { TarjetaInternet(item: $0, tipo: .album) } }
            }
            if !p.relacionados.isEmpty {
                Carrusel(titulo: "Artistas parecidos") { ForEach(p.relacionados) { TarjetaInternet(item: $0, tipo: .artista, ancho: 120) } }
            }
        }
        .padding(.vertical)
    }
}

/// Filas de internet hechas para ti (`/api/externo/para-ti`): mix, más de tus artistas, lanzamientos y parecidos.
struct ParaTiInternet: Decodable {
    struct Fila: Decodable {
        var titulo: String
        var subtitulo: String?
        var tipo: String
        var canciones: [Cancion]
        var albumes: [ItemInternet]
        var artistas: [ItemInternet]
        init(from decoder: Decoder) throws {
            let c = try decoder.campos()
            titulo = c.texto("titulo") ?? ""
            subtitulo = c.texto("subtitulo")
            tipo = c.texto("tipo") ?? "canciones"
            canciones = c.lista("canciones")
            albumes = c.lista("albumes")
            artistas = c.lista("artistas")
        }
    }
    var listo: Bool
    var filas: [Fila]
    init(from decoder: Decoder) throws {
        let c = try decoder.campos()
        listo = c.bool("listo") ?? false
        filas = c.lista("filas")
    }
}

/// Las filas «para ti» en el inicio.
struct FilasParaTi: View {
    let filas: [ParaTiInternet.Fila]
    var body: some View {
        ForEach(Array(filas.enumerated()), id: \.offset) { _, f in
            switch f.tipo {
            case "canciones":
                if !f.canciones.isEmpty {
                    Carrusel(titulo: f.titulo) { ForEach(f.canciones) { TarjetaCancion(cancion: $0, lista: f.canciones, contexto: "externo") } }
                }
            case "albumes":
                if !f.albumes.isEmpty {
                    Carrusel(titulo: f.titulo) { ForEach(f.albumes) { TarjetaInternet(item: $0, tipo: .album) } }
                }
            default:
                if !f.artistas.isEmpty {
                    Carrusel(titulo: f.titulo) { ForEach(f.artistas) { TarjetaInternet(item: $0, tipo: .artista, ancho: 120) } }
                }
            }
        }
    }
}


extension BusquedaDirecta {
    /// Nombre y canciones de una playlist (hasta 1000, por páginas de 100), un álbum o un artista, sin el servidor.
    static func canciones(de id: String, tipo: TipoInternet) async throws -> (String, [Cancion]) {
        struct Leida: Decodable { var nombre: String; var canciones: [Cancion] }
        let pagina = try await pedir(["browseId": id], accion: "browse")
        var filas: [[String: Any]] = []
        var ficha = tipo == .playlist ? continuacion(pagina) : nil
        while let f = ficha, filas.count < 900 {
            try Task.checkCancellation()
            guard let mas = try? await pedir(["continuation": f], accion: "browse") else { break }
            let nuevas = CatalogoDirecto.objetos(mas, "musicResponsiveListItemRenderer")
            if nuevas.isEmpty { break }
            filas += nuevas.map { ["musicResponsiveListItemRenderer": $0] }
            ficha = continuacion(mas)
        }
        let resto: [String: Any] = ["musicPlaylistShelfRenderer": ["contents": filas]]
        let raiz: [Any] = [pagina, resto]
        let datos = try CatalogoDirecto.convertir(raiz, tipo: tipo.rawValue, id: id, identificar: idExterno)
        let l = try JSONDecoder().decode(Leida.self, from: datos)
        return (l.nombre, l.canciones)
    }

    private static func continuacion(_ o: Any) -> String? {
        CatalogoDirecto.objetos(o, "continuationCommand").last?["token"] as? String
    }

    static func detalle<T: Decodable>(_ tipo: TipoInternet, id: String?, nombre: String, ruta: String) async throws -> T {
        let sinServidor = await MainActor.run { SinServidor.compartido.activo }
        if id == nil && !sinServidor {
            do { return try await API.get(ruta, tiempo: 6) }
            catch is CancellationError { throw CancellationError() }
            catch { try Task.checkCancellation() }
        }
        let copia = CopiaLocal.archivo("catalogo-directo-" + ruta)
        do {
            var clave = id ?? ""
            if clave.isEmpty {
                let texto = tipo == .artista ? CoincidenciaMusical.artista(nombre) : nombre
                let lista = await coleccionesDe(texto, tipo == .artista ? "artistas" : "albumes")
                guard let item = lista.first(where: { CoincidenciaMusical.normal($0.nombre) == CoincidenciaMusical.normal(texto) }) else { throw URLError(.resourceUnavailable) }
                clave = item.id
            }
            if tipo == .playlist, !clave.hasPrefix("VL") { clave = "VL" + clave }
            let pagina = try await pedir(["browseId":clave], accion:"browse")
            let datos = try CatalogoDirecto.convertir(pagina, tipo: tipo.rawValue, id: clave, identificar: idExterno)
            let modelo = try JSONDecoder().decode(T.self, from: datos)
            try Task.checkCancellation()
            CopiaLocal.guardar(datos, en: copia)
            return modelo
        } catch {
            try Task.checkCancellation()
            if let copia, let d = try? Data(contentsOf: copia), let x = try? JSONDecoder().decode(T.self, from: d) { return x }
            if let x: T = API.copiaGuardada(ruta) { return x }
            if id != nil && !sinServidor { return try await API.get(ruta, tiempo: 8) }
            throw ErrorAPI(mensaje:"No se pudo cargar esta colección. Revisa tu conexión a internet.",estado:0)
        }
    }
}

private struct DescargaDirectaBoton: View {
    let cancion: Cancion
    let servidor: Bool
    let guardarServidor: () -> Void
    @State private var descargas = Descargas.compartido

    var body: some View {
        let lista = descargas.descargada(cancion.id)
        Button {
            if lista { Avisos.compartido.mostrar("Ya está en Descargas") }
            else { descargas.descargar([cancion]) }
        } label: {
            Group {
                if let p = descargas.enCurso[cancion.id], !lista {
                    ProgressView(value: p).progressViewStyle(.circular)
                } else {
                    Image(systemName: lista ? "checkmark.circle.fill" : descargas.fallidas[cancion.id] == nil ? "arrow.down.circle" : "arrow.clockwise.circle").font(.title3)
                }
            }.frame(width: 40, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(lista ? "Descargada" : "Descargar en este iPhone")
        .contextMenu {
            if servidor { Button("Guardar en el servidor", action: guardarServidor) }
            if lista { Button("Quitar descarga", role: .destructive) { descargas.borrar(cancion) } }
        }
    }
}

@MainActor
enum GenerosLocales {
    static var pistas: [Cancion] {
        var vistos = Set<Int>()
        let d = Descargas.compartido
        return (d.canciones + d.automaticas + Biblioteca.compartida.visibles).filter { vistos.insert($0.id).inserted }
    }
    static func lista() -> [Genero] {
        let inicio: Inicio? = API.copiaGuardada("/api/inicio")
        let copia: [Genero]? = API.copiaGuardada("/api/generos")
        var lista = copia ?? inicio?.generos ?? []
        var vistos = Set(lista.map { $0.nombre.lowercased() })
        let nombres = pistas.map(\.genero) + ["Pop","Rock","Reggaetón","Hip Hop","Electrónica","Bachata","Salsa","Regional mexicano","Indie","Jazz","R&B","Metal","Trap","Cumbia","K-Pop","Clásica"]
        for nombre in nombres where !nombre.isEmpty && vistos.insert(nombre.lowercased()).inserted {
            if let d = try? JSONEncoder().encode(["nombre":nombre]), let g = try? JSONDecoder().decode(Genero.self, from:d) { lista.append(g) }
        }
        return lista
    }
    static func detalle(_ nombre: String) async throws -> GeneroDetalle {
        let ruta = "/api/generos/\(API.segmento(nombre))"
        if !SinServidor.compartido.activo, let g: GeneroDetalle = try? await API.get(ruta), !g.canciones.isEmpty { return g }
        let copia: GeneroDetalle? = API.copiaGuardada(ruta)
        var g = try copia ?? JSONDecoder().decode(GeneroDetalle.self, from: JSONEncoder().encode(["nombre":nombre]))
        var canciones = pistas.filter { $0.genero.localizedStandardContains(nombre) } + g.canciones
        if canciones.count < 12, Conexion.compartida.disponible, BusquedaDirecta.actual.disponible,
           let pagina = try? await BusquedaDirecta.buscar(nombre + " éxitos"), let b = BusquedaDirecta.comoBusqueda(pagina.canciones) {
            canciones += b.canciones
        }
        var vistos = Set<Int>()
        g.canciones = canciones.filter { vistos.insert($0.id).inserted }
        g.total = g.canciones.count
        return g
    }
}
