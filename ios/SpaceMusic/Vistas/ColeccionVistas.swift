import PhotosUI
import SwiftUI

/// Carga un dato del servidor y muestra carga, error o contenido.
struct Cargador<T, Contenido: View>: View {
    let cargar: () async throws -> T
    @ViewBuilder var contenido: (T, @escaping () async -> Void) -> Contenido

    @State private var valor: T?
    @State private var error: String?

    var body: some View {
        Group {
            if let valor {
                contenido(valor, { await traer() })
            } else if let error {
                ScrollView {
                    EstadoVista(icono: "exclamationmark.triangle", titulo: "No se pudo cargar", texto: error) {
                        Task { await traer() }
                    }
                }
            } else {
                Cargando()
            }
        }
        .task { if valor == nil { await traer() } }
        .onReceive(NotificationCenter.default.publisher(for: .cancionActualizada)) { _ in Task { await traer() } }
        .onReceive(NotificationCenter.default.publisher(for: .bibliotecaCambio)) { _ in Task { await traer() } }
    }

    private func traer() async {
        do {
            valor = try await cargar()
            error = nil
        } catch is CancellationError {
        } catch {
            if valor == nil { self.error = error.localizedDescription }
        }
    }
}

// MARK: - Álbum

struct AlbumVista: View {
    let nombre: String
    /// Álbum de internet (id): la misma pantalla con sus datos de internet.
    var internet: String? = nil
    @State private var biblioteca = Biblioteca.compartida
    @State private var info: AlbumInfoApple?
    @State private var notaCompleta = false

    var body: some View {
        Cargador(cargar: { () async throws -> Album in
            let ruta = internet.map { "/api/externo/yt/album/\(API.segmento($0))?formato=biblioteca" } ?? "/api/albumes/detalle?nombre=\(API.codificar(nombre))"
            return try await BusquedaDirecta.detalle(.album, id: internet, nombre: nombre, ruta: ruta)
        }) { a, recargar in
            let fondo = Color(hexCadena: info?.colorFondo ?? "#2c2c2e")
            ScrollView {
                VStack(spacing: 0) {
                    // Como Apple Music: la portada de borde a borde, título y artista centrados, y los tres botones
                    ZStack(alignment: .bottom) {
                        ImagenRemota(ruta: a.portadaUrl, icono: "square.stack", pixeles: 1200)
                            .aspectRatio(1, contentMode: .fit)
                            .frame(maxWidth: .infinity)
                            .mask(LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    }
                    VStack(spacing: 4) {
                        Text(a.nombre).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                        Button { Navegacion.compartida.ir(.artista(a.artista)) } label: { Text(a.artista).font(.title3) }.buttonStyle(.plain)
                        Text([info?.genero ?? a.canciones.first?.genero, (info?.anio ?? a.anio).map(String.init)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
                        HStack(spacing: 16) {
                            Button { Reproductor.compartido.reproducir(a.canciones, contexto: "album", mezclar: true) } label: {
                                Image(systemName: "shuffle").font(.title3.weight(.semibold)).frame(width: 56, height: 56).background(.ultraThinMaterial, in: Circle())
                            }.accessibilityLabel("Aleatorio")
                            Button { Reproductor.compartido.reproducir(a.canciones, contexto: "album") } label: {
                                Label("Reproducir", systemImage: "play.fill").font(.title3.weight(.semibold)).foregroundStyle(.black)
                                    .padding(.horizontal, 36).frame(height: 56).background(.white, in: Capsule())
                            }
                            if let internet {
                                BotonGuardarInternet(tipo: "album", ytId: internet, circular: true)
                            } else {
                                Button { biblioteca.alternarAlbum(a.nombre) } label: {
                                    Image(systemName: biblioteca.albumGuardado(a.nombre) ? "checkmark" : "plus").font(.title3.weight(.semibold))
                                        .frame(width: 56, height: 56).background(.ultraThinMaterial, in: Circle())
                                }.accessibilityLabel(biblioteca.albumGuardado(a.nombre) ? "Quitar de tu biblioteca" : "Agregar a tu biblioteca")
                            }
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 12)
                        if let d = info?.descripcion, !d.isEmpty {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(d).font(.subheadline).foregroundStyle(.white.opacity(0.8)).lineLimit(notaCompleta ? nil : 2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Button(notaCompleta ? "MENOS" : "MÁS") { withAnimation { notaCompleta.toggle() } }.font(.footnote.weight(.bold)).foregroundStyle(.white)
                            }
                            .padding(.top, 14)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.top, -70)
                    Divider().padding(.leading, 20).padding(.top, 14)
                    ListaCanciones(canciones: a.canciones, contexto: "album", numerada: true, mostrarPortada: false)
                        .padding(.top, 4)
                }
                .padding(.bottom, 20)
            }
            .background(LinearGradient(colors: [fondo.opacity(0.55), Color(red: 0.11, green: 0.11, blue: 0.12)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            .ignoresSafeArea(edges: .top)
            .refreshable { await recargar() }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    BotonDescargarLista(canciones: a.canciones)
                    Menu {
                        OpcionesLista(canciones: a.canciones)
                        Button { Navegacion.compartida.ir(.artista(a.artista)) } label: { Label("Ir al artista", systemImage: "music.mic") }
                        Button { Task { await crearPlaylist(con: a) } } label: { Label("Crear playlist con este álbum", systemImage: "plus.rectangle.on.rectangle") }
                        if let url = API.url("/#/album/\(API.segmento(a.nombre))") {
                            ShareLink(item: url, subject: Text(a.nombre), message: Text("\(a.nombre) · \(a.artista)")) { Label("Compartir enlace", systemImage: "square.and.arrow.up") }
                        }
                    } label: { Image(systemName: "ellipsis") }
                }
            }
            .task(id: a.nombre) { info = try? await API.get("/api/albumes/info?nombre=\(API.codificar(a.nombre))&artista=\(API.codificar(a.artista))", tiempo: 30) }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Como la web: una playlist nueva con el nombre del álbum y todas sus canciones, y se abre.
    private func crearPlaylist(con a: Album) async {
        do {
            let p = try await biblioteca.crearPlaylist(nombre: a.nombre, descripcion: "De \(a.artista)", publica: false)
            try await API.hacer("POST", "/api/playlists/\(p.id)/canciones", ["ids": a.canciones.map(\.id)])
            await biblioteca.recargarPlaylists()
            Avisos.compartido.mostrar("Playlist creada")
            Navegacion.compartida.ir(.playlist(p.id))
        } catch { Avisos.compartido.error(error) }
    }
}

// MARK: - Artista

struct ArtistaVista: View {
    let nombre: String
    /// Artista de internet (id): la misma pantalla con sus datos de internet.
    var internet: String? = nil
    @State private var info: ArtistaInfo?
    @State private var verInfo = false
    @State private var todasTop = false
    @State private var fijado = false
    /// Biblioteca + YouTube Music: canciones del artista que aún no están en el servidor (solo administradores).
    @State private var deYouTube: [Cancion] = []
    @State private var guardadasYT: Set<Int> = []

    var body: some View {
        Cargador(cargar: { () async throws -> ArtistaDetalle in
            let ruta = internet.map { "/api/externo/yt/artista/\(API.segmento($0))?formato=biblioteca" } ?? "/api/artistas/\(API.segmento(nombre))"
            return try await BusquedaDirecta.detalle(.artista, id: internet, nombre: nombre, ruta: ruta)
        }) { a, recargar in
            let fondo = Color(hexCadena: info?.colorFondo ?? "#3a3a3c")
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Foto grande, nombre centrado y los botones ⓘ · ▶ · ☆
                    ZStack(alignment: .bottom) {
                        GeometryReader { g in
                            let estirar = max(0, g.frame(in: .global).minY)
                            ImagenRemota(ruta: info?.imagen ?? a.portadaUrl, icono: "music.mic", pixeles: 1200, posicionVertical: 0.2)
                                .frame(width: g.size.width, height: g.size.height + estirar)
                                .clipped()
                                .offset(y: -estirar)
                        }
                        LinearGradient(colors: [.clear, fondo.opacity(0.4), Color.black.opacity(0.0)], startPoint: .center, endPoint: .bottom)
                        LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: fondoPagina(fondo), location: 1)], startPoint: .top, endPoint: .bottom)
                        VStack(spacing: 18) {
                            Text(a.nombre).font(.system(size: 40, weight: .heavy)).foregroundStyle(.white).multilineTextAlignment(.center).minimumScaleFactor(0.6)
                            if let yt = internet ?? a.ytId { BotonGuardarInternet(tipo: "artista", ytId: yt).foregroundStyle(.white) }
                            HStack(spacing: 30) {
                                Button { verInfo = true } label: { Image(systemName: "info").font(.title2.weight(.semibold)).frame(width: 56, height: 56).background(.ultraThinMaterial, in: Circle()) }
                                    .accessibilityLabel("Información del artista")
                                Button { Reproductor.compartido.reproducir(a.populares.isEmpty ? a.canciones : a.populares, contexto: "artista") } label: {
                                    Image(systemName: "play.fill").font(.system(size: 32, weight: .bold)).foregroundStyle(.black).frame(width: 84, height: 84).background(.white, in: Circle())
                                }.accessibilityLabel("Reproducir")
                                Button { Task { await alternarFijado(a.nombre) } } label: {
                                    Image(systemName: fijado ? "star.fill" : "star").font(.title2.weight(.semibold)).foregroundStyle(fijado ? Color(red: 0.98, green: 0.18, blue: 0.28) : .white)
                                        .frame(width: 56, height: 56).background(.ultraThinMaterial, in: Circle())
                                }.accessibilityLabel(fijado ? "Quitar de tu perfil" : "Fijar en tu perfil")
                            }
                            .buttonStyle(.plain).foregroundStyle(.white)
                        }
                        .padding(.bottom, 20)
                    }
                    .frame(height: UIScreen.main.bounds.width * 1.15)

                    VStack(alignment: .leading, spacing: 28) {
                        if let u = ultimoLanzamiento(a) { u }
                        if !a.populares.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                encabezado("Top canciones")
                                let lista = todasTop ? a.populares : Array(a.populares.prefix(5))
                                ForEach(Array(lista.enumerated()), id: \.offset) { i, c in
                                    HStack(spacing: 14) {
                                        Button { Reproductor.compartido.reproducir(a.populares, desde: i, contexto: "artista") } label: {
                                            HStack(spacing: 14) {
                                                Portada(ruta: c.portadaUrl, tamano: 52, radio: 4)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(c.nombre).font(.body).lineLimit(1)
                                                    Text([c.album == "Single" ? "Sencillo" : c.album, c.anio.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                                                        .font(.subheadline).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                                                }
                                                Spacer(minLength: 0)
                                            }.contentShape(Rectangle())
                                        }.buttonStyle(.plain)
                                        MenuCancion(cancion: c) { Image(systemName: "ellipsis").foregroundStyle(.white.opacity(0.8)).frame(width: 30, height: 40) }
                                    }
                                    .padding(.vertical, 6)
                                    .overlay(alignment: .bottom) { if i < lista.count - 1 { Divider().padding(.leading, 66) } }
                                }
                                if a.populares.count > 5 {
                                    Button(todasTop ? "Ver menos" : "Ver todas") { withAnimation { todasTop.toggle() } }
                                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color(red: 0.98, green: 0.18, blue: 0.28)).padding(.top, 4)
                                }
                            }
                        }
                        if !deYouTube.isEmpty { seccionYouTube(a.nombre) }
                        let imp = imprescindibles(a)
                        if !imp.isEmpty {
                            VStack(alignment: .leading, spacing: 0) {
                                Text("Álbumes imprescindibles").font(.title2.weight(.bold)).padding(.bottom, 8)
                                ForEach(Array(imp.enumerated()), id: \.offset) { k, x in
                                    NavigationLink(value: x.0.destino) {
                                        HStack(spacing: 16) {
                                            Portada(ruta: x.0.portadaUrl, tamano: 110, radio: 8, icono: "square.stack")
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(x.0.nombre).font(.headline.weight(.medium)).lineLimit(2)
                                                Text(x.1).font(.subheadline).foregroundStyle(.white.opacity(0.65)).lineLimit(2)
                                            }
                                            Spacer(minLength: 0)
                                            Image(systemName: "chevron.right").foregroundStyle(.white.opacity(0.6))
                                        }
                                        .padding(.vertical, 10)
                                        .overlay(alignment: .top) { if k > 0 { Divider().padding(.leading, 126) } }
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                        if !a.albumes.isEmpty { estante("Álbumes") { ForEach(a.albumes) { al in NavigationLink(value: al.destino) { tarjeta(al.portadaUrl, al.nombre, al.anio.map(String.init) ?? "") }.buttonStyle(.plain) } } }
                        if !a.discosCortos.isEmpty {
                            estante("Sencillos y EP") {
                                ForEach(a.discosCortos) { disco in
                                    NavigationLink(value: disco.destino) { tarjeta(disco.portadaUrl, disco.nombre, disco.anio.map(String.init) ?? "") }.buttonStyle(.plain)
                                }
                            }
                        }
                        if !a.sencillos.isEmpty {
                            estante("Sencillos y EP") {
                                ForEach(Array(a.sencillos.enumerated()), id: \.offset) { i, c in
                                    Button { Reproductor.compartido.reproducir(a.sencillos, desde: i, contexto: "artista") } label: { tarjeta(c.portadaUrl, c.nombre, c.anio.map(String.init) ?? "") }.buttonStyle(.plain)
                                }
                            }
                        }
                        if !a.apareceEn.isEmpty {
                            estante("Aparece en") {
                                ForEach(Array(a.apareceEn.prefix(20).enumerated()), id: \.offset) { i, c in
                                    Button { Reproductor.compartido.reproducir(a.apareceEn, desde: i, contexto: "artista") } label: { tarjeta(c.portadaUrl, c.nombre, c.artista) }.buttonStyle(.plain)
                                }
                            }
                        }
                        if !a.relacionados.isEmpty {
                            estante("Artistas similares") {
                                ForEach(a.relacionados) { r in
                                    NavigationLink(value: r.destino) {
                                        VStack(spacing: 8) {
                                            ImagenRemota(ruta: r.portadaUrl, icono: "music.mic", redonda: true, pixeles: 400).frame(width: 120, height: 120).clipShape(Circle())
                                            Text(r.nombre).font(.footnote.weight(.medium)).lineLimit(1).frame(width: 120)
                                        }
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Acerca de \(a.nombre)").font(.title2.weight(.bold))
                            Text(info?.bio ?? (info == nil ? "Buscando la biografía…" : "\(a.nombre) tiene \(Formato.canciones(a.totalCanciones)) en SpaceMusic."))
                                .font(.body).foregroundStyle(.white.opacity(0.85)).lineLimit(4)
                            Button("MÁS") { verInfo = true }.font(.footnote.weight(.bold)).foregroundStyle(.white)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 30)
                }
            }
            .foregroundStyle(.white)
            .background(fondoPagina(fondo).ignoresSafeArea())
            .ignoresSafeArea(edges: .top)
            .refreshable { await recargar() }
            .sheet(isPresented: $verInfo) { InfoArtistaHoja(a: a, info: info) }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if let url = API.url("/#/artista/\(API.segmento(a.nombre))") {
                        ShareLink(item: url, subject: Text(a.nombre)) { Image(systemName: "square.and.arrow.up") }
                    }
                    Menu {
                        Button { Reproductor.compartido.reproducir(a.canciones, contexto: "artista", mezclar: true) } label: { Label("Aleatorio", systemImage: "shuffle") }
                        NavigationLink(value: Destino.mix(id: "artista:" + a.nombre, titulo: "Mix de " + a.nombre)) { Label("Mix del artista", systemImage: "sparkles") }
                        Button {
                            Task { if let cs: [Cancion] = try? await API.get("/api/shuffle/artista/\(API.segmento(a.nombre))?cantidad=50") { Reproductor.compartido.reproducir(cs, contexto: "artista") } }
                        } label: { Label("Radio del artista", systemImage: "dot.radiowaves.left.and.right") }
                    } label: { Image(systemName: "ellipsis") }
                }
            }
            .task { await cargarFijado(a.nombre) }
            .task(id: a.nombre) {
                if let bio = a.descripcionDirecta, info == nil {
                    info = ArtistaInfo(imagen: a.portadaUrl, bio: bio)
                }
                if internet != nil, let extra: ArtistaInfo = try? await API.get("/api/artistas/\(API.segmento(a.nombre))/info", tiempo: 8) {
                    var combinado = extra
                    if (extra.bio ?? "").isEmpty { combinado.bio = a.descripcionDirecta }
                    info = combinado
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { if internet == nil { info = try? await API.get("/api/artistas/\(API.segmento(nombre))/info", tiempo: 45) } }
        .task(id: nombre) {
            // De internet o en «solo internet» la pantalla ya es de internet: sin la sección extra
            guard internet == nil else { return }
            let estado = await BusquedaDirecta.estadoActual()
            guard estado.disponible, !estado.soloInternet else { return }
            let r: ArtistaEnYouTube? = try? await API.get("/api/externo/artista?nombre=\(API.codificar(nombre))", tiempo: 45)
            deYouTube = r?.canciones ?? []
        }
    }

    private func seccionYouTube(_ artista: String) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                encabezado("Más canciones de \(artista)")
                Text("Aún no están en el servidor. Tócalas para escucharlas, dales Me gusta o guárdalas con ＋.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.55)).padding(.bottom, 4)
                let lista = Array(deYouTube.prefix(10))
                ForEach(Array(lista.enumerated()), id: \.offset) { i, c in
                    HStack(spacing: 14) {
                        Button { Reproductor.compartido.reproducir(deYouTube, desde: i, contexto: "artista") } label: {
                            HStack(spacing: 14) {
                                Portada(ruta: c.portadaUrl, tamano: 52, radio: 4)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.nombre).font(.body).lineLimit(1)
                                    Text(c.album == "Single" ? "Sencillo" : c.album)
                                        .font(.subheadline).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Button { Biblioteca.compartida.alternarFavorito(c) } label: {
                            Image(systemName: Biblioteca.compartida.esFavorita(c.id) ? "heart.fill" : "heart")
                                .font(.title3).foregroundStyle(Biblioteca.compartida.esFavorita(c.id) ? Tema.celeste : .white.opacity(0.85))
                                .frame(width: 34, height: 40)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Biblioteca.compartida.esFavorita(c.id) ? "Quitar de Me gusta" : "Me gusta")
                        Button { Task { await guardarDeYouTube(c) } } label: {
                            Image(systemName: guardadasYT.contains(c.id) ? "checkmark.circle.fill" : "plus.circle")
                                .font(.title3).foregroundStyle(.white.opacity(0.85)).frame(width: 34, height: 40)
                        }
                        .buttonStyle(.plain).disabled(guardadasYT.contains(c.id))
                        .accessibilityLabel(guardadasYT.contains(c.id) ? "Guardada en el servidor" : "Guardar en el servidor")
                    }
                    .padding(.vertical, 6)
                    .overlay(alignment: .bottom) { if i < lista.count - 1 { Divider().padding(.leading, 66) } }
                }
            }
    }

    private func guardarDeYouTube(_ c: Cancion) async {
        do {
            try await API.hacer("POST", "/api/externo/\(c.id)/guardar")
            guardadasYT.insert(c.id)
        } catch {}
    }

    private func fondoPagina(_ c: Color) -> Color { Color(uiColor: UIColor(c).mezclado(con: UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1), 0.62)) }

    private func imprescindibles(_ a: ArtistaDetalle) -> [(Album, String)] {
        func base(_ s: String) -> String { s.lowercased().folding(options: .diacriticInsensitive, locale: nil).replacingOccurrences(of: "deluxe", with: "").filter { $0.isLetter || $0.isNumber } }
        return (info?.imprescindibles ?? []).compactMap { x in
            a.albumes.first { base($0.nombre) == base(x.titulo) || base($0.nombre).hasPrefix(base(x.titulo)) }.map { ($0, x.descripcion ?? "") }
        }
    }

    private func ultimoLanzamiento(_ a: ArtistaDetalle) -> AnyView? {
        let album = a.albumes.filter { $0.anio != nil }.max { ($0.anio ?? 0) < ($1.anio ?? 0) }
        let sencillo = a.sencillos.enumerated().filter { $0.element.anio != nil }.max { ($0.element.anio ?? 0) < ($1.element.anio ?? 0) }
        func tarjetaUltimo(_ portada: String?, _ anio: Int?, _ titulo: String, _ detalle: String) -> some View {
            HStack(spacing: 16) {
                Portada(ruta: portada, tamano: 112, radio: 14, icono: "square.stack")
                VStack(alignment: .leading, spacing: 3) {
                    Text(anio.map(String.init) ?? "").font(.subheadline).foregroundStyle(.white.opacity(0.8))
                    Text(titulo).font(.headline).lineLimit(2)
                    Text(detalle).font(.subheadline).foregroundStyle(.white.opacity(0.8))
                }
                Spacer()
            }
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        if let al = album, (al.anio ?? 0) >= (sencillo?.element.anio ?? 0) {
            return AnyView(NavigationLink(value: al.destino) { tarjetaUltimo(al.portadaUrl, al.anio, al.nombre, al.totalCanciones > 0 ? Formato.canciones(al.totalCanciones) : "Álbum") }.buttonStyle(.plain))
        }
        if let s = sencillo {
            return AnyView(Button { Reproductor.compartido.reproducir(a.sencillos, desde: s.offset, contexto: "artista") } label: { tarjetaUltimo(s.element.portadaUrl, s.element.anio, s.element.nombre, "Sencillo") }.buttonStyle(.plain))
        }
        return nil
    }

    private func encabezado(_ t: String) -> some View {
        HStack(spacing: 4) {
            Text(t).font(.title2.weight(.bold))
            Image(systemName: "chevron.right").font(.headline.weight(.bold)).foregroundStyle(.white.opacity(0.8))
        }.padding(.bottom, 6)
    }

    private func estante<C: View>(_ t: String, @ViewBuilder _ contenido: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            encabezado(t)
            ScrollView(.horizontal, showsIndicators: false) { LazyHStack(alignment: .top, spacing: 12) { contenido() }.padding(.horizontal, 20) }
                .padding(.horizontal, -20)
        }
    }

    private func tarjeta(_ portada: String?, _ titulo: String, _ detalle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Portada(ruta: portada, tamano: 160, radio: 8, icono: "square.stack")
            Text(titulo).font(.subheadline).lineLimit(1)
            Text(detalle).font(.footnote).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
        }.frame(width: 160, alignment: .leading)
    }

    private func cargarFijado(_ n: String) async {
        guard let u = Sesion.compartida.usuario?.username, let p: Perfil = try? await API.get("/api/perfiles/\(API.segmento(u))") else { return }
        fijado = p.artistasFijados.contains { $0.nombre == n }
    }

    private func alternarFijado(_ n: String) async {
        guard let u = Sesion.compartida.usuario?.username, let p: Perfil = try? await API.get("/api/perfiles/\(API.segmento(u))") else { return }
        var l = p.artistasFijados.map(\.nombre)
        if l.contains(n) { l.removeAll { $0 == n } } else { l.append(n); if l.count > 3 { l.removeFirst() } }
        do {
            try await API.hacer("PUT", "/api/perfiles/yo/extras", ["artistasFijados": l])
            fijado = l.contains(n)
            Avisos.compartido.mostrar(fijado ? "\(n) fijado en tu perfil" : "Quitado de tu perfil")
        } catch { Avisos.compartido.error(error) }
    }
}

/// Hoja «ⓘ» del artista, como Apple Music: foto, nombre, De, Fecha de nacimiento, Género y Acerca de.
struct InfoArtistaHoja: View {
    let a: ArtistaDetalle
    let info: ArtistaInfo?
    @Environment(\.dismiss) private var cerrar
    var body: some View {
        let fondo = Color(hexCadena: info?.colorFondo ?? "#3a3a3c")
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ImagenRemota(ruta: info?.imagen ?? a.portadaUrl, icono: "music.mic", pixeles: 1200, posicionVertical: 0.2)
                    .frame(height: UIScreen.main.bounds.width)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    .padding(.horizontal, -20)
                Text(a.nombre).font(.system(size: 36, weight: .heavy)).padding(.top, -80)
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)], alignment: .leading, spacing: 16) {
                    if let o = info?.origen { dato("De", o) }
                    if let n = info?.nacimiento { dato("Fecha de nacimiento", n) } else if let f = info?.formacion { dato("Formación", f) }
                    if let g = info?.genero ?? a.canciones.first?.genero { dato("Género", g) }
                }
                Text("Acerca de").font(.title2.weight(.bold)).padding(.top, 8)
                Text(info?.bio ?? "\(a.nombre) tiene \(Formato.canciones(a.totalCanciones)) en SpaceMusic.").font(.body).foregroundStyle(.white.opacity(0.92)).lineSpacing(3)
                if let u = info?.bioUrl, let url = URL(string: u) { Link("Fuente: \(info?.bioFuente ?? "Wikipedia")", destination: url).font(.caption).foregroundStyle(.white.opacity(0.6)) }
            }
            .padding(.horizontal, 20).padding(.bottom, 40)
        }
        .foregroundStyle(.white)
        .background(Color(uiColor: UIColor(fondo).mezclado(con: UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1), 0.62)).ignoresSafeArea())
        .overlay(alignment: .topLeading) {
            Button { cerrar() } label: { Image(systemName: "xmark").font(.title3.weight(.semibold)).foregroundStyle(.white).frame(width: 48, height: 48).background(.ultraThinMaterial, in: Circle()) }
                .padding(16)
        }
        .presentationDragIndicator(.hidden)
    }
    private func dato(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(k).font(.subheadline).foregroundStyle(.white.opacity(0.55)); Text(v).font(.body) }
    }
}

extension UIColor {
    /// Mezcla con otro color (0 = este, 1 = el otro).
    func mezclado(con o: UIColor, _ t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0, r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1); o.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: 1)
    }
}

// MARK: - Playlist

struct PlaylistVista: View {
    @State private var buscador = BuscadorLista()
    let id: Int
    /// Playlist de internet (id): la misma pantalla, solo para escuchar y descargar.
    var internet: String? = nil
    @State private var playlist: Playlist?
    @State private var error: String?
    @State private var editando = false
    @State private var ordenando = false
    @State private var recomendadas: [Cancion] = []
    @State private var agregando: Set<Int> = []
    @State private var confirmarBorrar = false
    @State private var foto: PhotosPickerItem?
    @State private var eligiendoFoto = false
    @State private var biblioteca = Biblioteca.compartida
    @State private var invitandoColaborador = false
    @State private var usuarioColaborador = ""
    @State private var confirmarSalir = false
    @State private var mix: MixPlaylist?
    @State private var transicionAbierta: IndiceMix?
    @State private var orden = OrdenLista.original
    @Environment(\.dismiss) private var cerrar

    private struct IndiceMix: Identifiable { let id: Int }

    var body: some View {
        Group {
            if let p = playlist {
                if ordenando { listaOrden(p) } else { detalle(p) }
            } else if let error {
                EstadoVista(icono: "exclamationmark.triangle", titulo: "No se pudo cargar", texto: error) { Task { await cargar() } }
            } else {
                Cargando()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { if playlist == nil { await cargar() } }
        .onReceive(NotificationCenter.default.publisher(for: .cancionActualizada)) { _ in Task { await cargar() } }
        .onReceive(NotificationCenter.default.publisher(for: .bibliotecaCambio)) { n in
            // Solo si cambió esta playlist (o un cambio general)
            if n.object == nil || (n.object as? Int) == id { Task { await cargar() } }
        }
        .sheet(isPresented: $editando) {
            if let p = playlist { EditarPlaylistHoja(playlist: p) { nueva in Task { await cargar(); _ = nueva } } }
        }
        .photosPicker(isPresented: $eligiendoFoto, selection: $foto, matching: .images)
        .onChange(of: foto) { _, item in
            guard let item else { return }
            Task { await subirImagen(item) }
        }
        .alert("Invitar a colaborar", isPresented: $invitandoColaborador) {
            TextField("@usuario", text: $usuarioColaborador).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Invitar") { Task { await invitarColaborador() } }
            Button("Cancelar", role: .cancel) {}
        } message: { Text("Alguien que sigues o que te sigue. Podrá agregar y quitar canciones.") }
        .confirmationDialog("¿Salir de esta playlist?", isPresented: $confirmarSalir, titleVisibility: .visible) {
            Button("Salir", role: .destructive) { Task { await salirDeColaborar() } }
        } message: { Text("Ya no la verás en tu biblioteca ni podrás agregar canciones.") }
        .fullScreenCover(item: $transicionAbierta) { x in
            if let mix, let p = playlist, x.id + 1 < p.canciones.count { EditorTransicionVista(mix: mix, canciones: p.canciones, i: x.id) }
        }
        .confirmationDialog("¿Borrar esta playlist?", isPresented: $confirmarBorrar, titleVisibility: .visible) {
            Button("Borrar", role: .destructive) { Task { await borrar() } }
        } message: { Text("No se puede deshacer.") }
    }

    // MARK: Playlist colaborativa (web 3.1)
    private func invitarColaborador() async {
        let u = usuarioColaborador.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "@", with: "")
        guard !u.isEmpty else { return }
        do {
            let _: Playlist = try await API.enviar("POST", "/api/playlists/\(id)/colaboradores", ["username": u])
            usuarioColaborador = ""
            Avisos.compartido.mostrar("Invitación enviada: ya puede agregar canciones")
            await cargar()
        } catch { Avisos.compartido.error(error) }
    }
    private func quitarColaborador(_ u: PerfilMini) async {
        do { try await API.hacer("DELETE", "/api/playlists/\(id)/colaboradores/\(u.id)"); await cargar() }
        catch { Avisos.compartido.error(error) }
    }
    private func salirDeColaborar() async {
        guard let yo = Sesion.compartida.usuario?.id else { return }
        do {
            try await API.hacer("DELETE", "/api/playlists/\(id)/colaboradores/\(yo)")
            await biblioteca.recargarPlaylists()
            Avisos.compartido.mostrar("Saliste de la playlist")
            cerrar()
        } catch { Avisos.compartido.error(error) }
    }

    private func cargar() async {
        do {
            let nueva: Playlist
            if let internet { nueva = try await BusquedaDirecta.detalle(.playlist, id: internet, nombre: "", ruta: "/api/externo/yt/playlist/\(API.segmento(internet))?formato=biblioteca") }
            else { nueva = try await API.get("/api/playlists/\(id)") }
            playlist = nueva
            if internet == nil { Reproductor.compartido.ultimaPlaylistVista = nueva.id }
            if mix == nil, internet == nil { let m = MixPlaylist(playlistId: nueva.id); mix = m; await m.cargar(nueva.canciones) }
            error = nil
            if nueva.propia, let semilla = nueva.canciones.last {
                let excluir = nueva.canciones.map { String($0.id) }.joined(separator: ",")
                recomendadas = (try? await API.get("/api/radio/\(semilla.id)?cantidad=8&excluir=\(excluir)")) ?? []
            }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func detalle(_ p: Playlist) -> some View {
        // Con el Mix activo manda el orden de la mezcla
        let cs = mix?.activo == true ? p.canciones : orden.aplicar(p.canciones)
        let actualizada = Formato.hace(p.fechaActualizacion)
        let yo = Sesion.compartida.usuario?.nombreDisplay ?? Sesion.compartida.usuario?.username
        let datos = [p.publica ? "Pública" : "Privada", Formato.canciones(p.canciones.count), Formato.duracionLarga(p.duracionTotal),
                     actualizada.isEmpty ? "" : "Actualizada \(actualizada)"].filter { !$0.isEmpty }.joined(separator: " · ")
        let filas = Array(cs.enumerated()).filter { buscador.pasa($0.element) }
        let buscando = buscador.buscando
        return ScrollView {
            VStack(spacing: 18) {
                Encabezado(titulo: p.nombre, subtitulo: p.propia ? yo : nil, detalle: datos,
                           canciones: cs, contexto: "playlist", conMenu: false, buscador: buscador) {
                    if let u = p.portadaUrl, !u.isEmpty {
                        ImagenRemota(ruta: u, icono: "music.note.list", pixeles: 1200).aspectRatio(1, contentMode: .fit)
                    } else {
                        Mosaico(rutas: p.portadas, radio: 0)
                    }
                } extra: {
                    if let autor = p.autorUsername, !p.propia {
                        NavigationLink(value: Destino.perfil(autor)) {
                            Label("De \(p.autor ?? autor)", systemImage: "person.crop.circle").font(.subheadline.weight(.semibold)).lineLimit(1)
                        }
                    }
                    if let internet { BotonGuardarInternet(tipo: "playlist", ytId: internet, circular: false) }
                    if p.canciones.count > 1, let mix { BotonMix(mix: mix, canciones: p.canciones) }
                }
                if !buscando, let d = p.descripcion, !d.isEmpty {
                    Text(d).font(.subheadline).foregroundStyle(Tema.secundario).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                }
                if !buscando, !p.colaboradores.isEmpty {
                    Colaboradores(playlist: p, invitar: { invitandoColaborador = true }, quitar: { u in Task { await quitarColaborador(u) } },
                                  salir: { confirmarSalir = true })
                }
                if !buscando, let mix, mix.activo, p.canciones.count > 1 {
                    BarraMix(mix: mix, canciones: p.canciones) { nuevo in
                        if var q = playlist { q.canciones = nuevo; withAnimation { playlist = q } }
                    }
                    .padding(.horizontal)
                }
                if p.canciones.isEmpty {
                    EstadoVista(icono: "music.note.list", titulo: "Playlist vacía",
                                texto: "Agrega canciones desde el menú … de cualquier canción.")
                } else {
                    LazyVStack(spacing: mix?.activo == true ? 4 : 10) {
                        if filas.isEmpty { Text("Sin coincidencias en esta lista").foregroundStyle(Tema.secundario) }
                        ForEach(filas, id: \.element.id) { i, c in
                            // Canción y transición en un solo bloque: cada una con su propia zona para tocar
                            VStack(spacing: 4) {
                            FilaCancion(cancion: c, mezcla: mix?.activo == true ? DatosMezcla(analisis: mix?.analisis[c.id], duracion: c.duracionSegundos) : nil) {
                                Reproductor.compartido.reproducir(cs, desde: i, contexto: "playlist")
                            }
                            .filaDeLista(c, linea: mix?.activo != true)
                            .contextMenu {
                                OpcionesCancion(cancion: c)
                                if p.propia {
                                    Button(role: .destructive) { Task { await quitar(c) } } label: {
                                        Label("Quitar de esta playlist", systemImage: "minus.circle")
                                    }
                                }
                            }
                            if !buscando, let mix, mix.activo, i + 1 < p.canciones.count {
                                TransicionMixFila(mix: mix, a: c, b: p.canciones[i + 1]) { transicionAbierta = IndiceMix(id: i) }
                                    .zIndex(1)
                            }
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                if !buscando, p.propia, !recomendadas.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Recomendadas para esta playlist").titulo()
                        ForEach(recomendadas) { c in
                            HStack {
                                FilaCancion(cancion: c) { Reproductor.compartido.reproducirSuelta(c, contexto: "recomendadas") }
                                Button { Task { await agregarRecomendada(c) } } label: { Image(systemName: "plus.circle") }
                                    .disabled(agregando.contains(c.id)).accessibilityLabel("Agregar a esta playlist")
                            }
                        }
                    }.padding(.horizontal)
                }
            }
            .padding(.bottom, 20)
        }
        .ignoresSafeArea(edges: .top)
        .buscadorOculto(buscador, activo: !p.canciones.isEmpty)
        .refreshable { await cargar() }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !p.propia, internet == nil {
                    Button { biblioteca.alternarPlaylist(p.id) } label: {
                        Image(systemName: biblioteca.playlistGuardada(p.id) ? "checkmark" : "plus")
                    }
                    .accessibilityLabel(biblioteca.playlistGuardada(p.id) ? "Quitar de tu biblioteca" : "Guardar en tu biblioteca")
                }
                if internet == nil, let url = API.url("/#/playlist/\(p.id)") {
                    ShareLink(item: url, subject: Text(p.nombre)) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Compartir enlace")
                }
                menu(p)
            }
        }
    }

    private func agregarRecomendada(_ c: Cancion) async {
        guard !agregando.contains(c.id) else { return }; agregando.insert(c.id)
        defer { agregando.remove(c.id) }
        do {
            try await API.hacer("POST", "/api/playlists/\(id)/canciones", ["ids": [c.id]])
            recomendadas.removeAll { $0.id == c.id }
            await cargar(); await biblioteca.recargarPlaylists()
        } catch { Avisos.compartido.error(error) }
    }

    private func menu(_ p: Playlist) -> some View {
        Menu {
            if !p.canciones.isEmpty {
                OpcionesLista(canciones: p.canciones, orden: mix?.activo == true ? nil : $orden)
            }
            if p.propia {
                Button { invitandoColaborador = true } label: { Label("Invitar a colaborar", systemImage: "person.badge.plus") }
                Button { editando = true } label: { Label("Editar nombre y privacidad", systemImage: "pencil") }
                Button { withAnimation { ordenando = true } } label: { Label("Ordenar o quitar canciones", systemImage: "arrow.up.arrow.down") }
                Button { eligiendoFoto = true } label: { Label("Cambiar portada", systemImage: "photo") }
                if p.portadaUrl != nil {
                    Button { Task { await quitarImagen() } } label: { Label("Quitar portada", systemImage: "photo.badge.minus") }
                }
            }
            if internet == nil {
                Button { Task { await duplicar() } } label: {
                    Label(p.propia ? "Duplicar" : "Guardar una copia en mi biblioteca", systemImage: "plus.square.on.square")
                }
            }
            if p.propia {
                Divider()
                Button(role: .destructive) { confirmarBorrar = true } label: { Label("Borrar playlist", systemImage: "trash") }
            }
        } label: { Image(systemName: "ellipsis") }
        .accessibilityLabel("Opciones de la playlist")
    }

    private func listaOrden(_ p: Playlist) -> some View {
        List {
            ForEach(p.canciones) { c in
                HStack(spacing: 12) {
                    Portada(ruta: c.portadaUrl, tamano: 40, radio: 5)
                    VStack(alignment: .leading) {
                        Text(c.nombre).lineLimit(1)
                        Text(c.artista).font(.caption).foregroundStyle(Tema.secundario)
                    }
                }
            }
            .onMove { origen, destino in
                var cs = p.canciones
                cs.move(fromOffsets: origen, toOffset: destino)
                playlist?.canciones = cs
                Task { await guardarOrden(cs) }
            }
            .onDelete { idx in
                let quitadas = idx.map { p.canciones[$0] }
                let antes = p.canciones.map(\.id)
                playlist?.canciones.remove(atOffsets: idx)
                Task { for c in quitadas { await quitar(c, recargar: false, antes: antes) } }
            }
        }
        .environment(\.editMode, .constant(.active))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Listo") { withAnimation { ordenando = false } }
            }
        }
    }

    private func guardarOrden(_ cs: [Cancion]) async {
        do {
            let _: Playlist = try await API.enviar("PUT", "/api/playlists/\(id)/orden", ["ids": cs.map(\.id)])
        } catch {
            Avisos.compartido.error(error)
            await cargar()
        }
    }

    private func quitar(_ c: Cancion, recargar: Bool = true, antes: [Int]? = nil) async {
        let orden = antes ?? playlist?.canciones.map(\.id) ?? []
        do {
            try await API.hacer("DELETE", "/api/playlists/\(id)/canciones/\(c.id)")
            if recargar { await cargar() }
            await biblioteca.recargarPlaylists()
            // Como la web: «Deshacer» la vuelve a agregar en el mismo lugar.
            Avisos.compartido.mostrar("Quitada de la playlist", accion: ("Deshacer", {
                Task { await deshacerQuitar(c, orden: orden) }
            }))
        } catch {
            Avisos.compartido.error(error)
        }
    }

    private func deshacerQuitar(_ c: Cancion, orden: [Int]) async {
        do {
            try await API.hacer("POST", "/api/playlists/\(id)/canciones", ["ids": [c.id]])
            if orden.contains(c.id) {
                let _: Playlist = try await API.enviar("PUT", "/api/playlists/\(id)/orden", ["ids": orden])
            }
            await cargar(); await biblioteca.recargarPlaylists()
        } catch { Avisos.compartido.error(error) }
    }

    private func duplicar() async {
        do {
            let nueva: Playlist = try await API.enviar("POST", "/api/playlists/\(id)/duplicar")
            await biblioteca.recargarPlaylists()
            Avisos.compartido.mostrar("Copiada como “\(nueva.nombre)”")
        } catch {
            Avisos.compartido.error(error)
        }
    }

    private func borrar() async {
        do {
            try await API.hacer("DELETE", "/api/playlists/\(id)")
            await biblioteca.recargarPlaylists()
            cerrar()
        } catch {
            Avisos.compartido.error(error)
        }
    }

    private func subirImagen(_ item: PhotosPickerItem) async {
        guard let datos = try? await item.loadTransferable(type: Data.self),
              let jpg = Fotos.jpeg(datos, maximo: 1200) else { return }
        do {
            playlist = try await API.subir("/api/playlists/\(id)/imagen",
                                           archivos: [ArchivoSubida(campo: "file", nombre: "portada.jpg", tipo: "image/jpeg", datos: jpg)])
            await cargar()
            await biblioteca.recargarPlaylists()
        } catch {
            Avisos.compartido.error(error)
        }
        foto = nil
    }

    private func quitarImagen() async {
        do {
            let _: Playlist = try await API.enviar("DELETE", "/api/playlists/\(id)/imagen")
            await cargar()
        } catch {
            Avisos.compartido.error(error)
        }
    }
}

/// Convierte fotos a JPEG de tamaño razonable antes de subirlas.
enum Fotos {
    static func jpeg(_ datos: Data, maximo: CGFloat) -> Data? {
        guard let img = UIImage(data: datos) else { return nil }
        let m = max(img.size.width, img.size.height)
        let f = m > maximo ? maximo / m : 1
        let tam = CGSize(width: img.size.width * f, height: img.size.height * f)
        // Escala 1: sin esto se dibujaba a la escala de la pantalla (×3) y la foto pesaba 9 veces más
        let formato = UIGraphicsImageRendererFormat()
        formato.scale = 1
        let r = UIGraphicsImageRenderer(size: tam, format: formato)
        let nueva = r.image { _ in img.draw(in: CGRect(origin: .zero, size: tam)) }
        return nueva.jpegData(compressionQuality: 0.82)
    }
}

// MARK: - Género y mix

struct GeneroVista: View {
    let nombre: String
    @State private var buscador = BuscadorLista()
    var body: some View {
        Cargador(cargar: { () async throws -> GeneroDetalle in try await GenerosLocales.detalle(nombre) }) { g, recargar in
            ScrollView {
                VStack(spacing: 22) {
                    Encabezado(titulo: g.nombre, detalle: Formato.canciones(g.total), canciones: g.canciones, contexto: "genero", buscador: buscador) {
                        Mosaico(rutas: Array(Set(g.canciones.compactMap(\.portadaUrl))).sorted().prefix(4).map { $0 }, radio: 0)
                    } extra: {
                        NavigationLink(value: Destino.mix(id: "genero:" + g.clave, titulo: "Mix de " + g.nombre)) {
                            Label("Mix", systemImage: "sparkles").font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 36)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Mix de \(g.nombre)")
                        // Aleatorio con todo el género del servidor, no solo las canciones cargadas (`/api/shuffle/genero`).
                        Button {
                            Task {
                                if let cs: [Cancion] = try? await API.get("/api/shuffle/genero/\(API.segmento(g.nombre))?cantidad=50"), !cs.isEmpty {
                                    Reproductor.compartido.reproducir(cs, contexto: "genero")
                                } else if !g.canciones.isEmpty { Reproductor.compartido.reproducir(g.canciones.shuffled(), contexto: "genero") } else { Avisos.compartido.mostrar("No se pudo crear la mezcla") }
                            }
                        } label: {
                            Label("Al azar", systemImage: "dice").font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 36)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Aleatorio de todo el género")
                    }
                    if buscador.buscando {
                        ListaCanciones(canciones: unicas(g), contexto: "genero", buscador: buscador)
                    } else {
                        if !g.artistas.isEmpty {
                            Carrusel(titulo: "Artistas") { ForEach(g.artistas) { TarjetaArtista(artista: $0) } }
                        }
                        SeccionGenero(titulo: "Lo esencial", sub: "Lo más escuchado, con variedad de artistas", canciones: g.canciones)
                        ForEach(Array(g.secciones.enumerated()), id: \.offset) { _, sc in
                            SeccionGenero(titulo: sc.titulo, sub: sc.sub, canciones: sc.canciones)
                        }
                    }
                    if g.total > g.canciones.count { TodasDelGenero(clave: g.clave, total: g.total) }
                }
                .padding(.bottom, 20)
            }
            .ignoresSafeArea(edges: .top)
            .buscadorOculto(buscador, activo: !g.canciones.isEmpty)
            .refreshable { await recargar() }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Todas las canciones de la pantalla, sin repetir, para buscar en ellas.
    private func unicas(_ g: GeneroDetalle) -> [Cancion] {
        var vistos = Set<Int>()
        return (g.canciones + g.secciones.flatMap(\.canciones)).filter { vistos.insert($0.id).inserted }
    }
}

struct MixVista: View {
    let id: String
    let titulo: String
    @State private var buscador = BuscadorLista()
    @State private var version = 0
    @State private var guardando = false
    private var clave: String { version == 0 || id.hasPrefix("genero:") || id.hasPrefix("artista:") ? id : "aleatorio" }
    var body: some View {
        Cargador(cargar: { () async throws -> [Cancion] in
            if clave.hasPrefix("genero:") { return try await GenerosLocales.detalle(String(clave.dropFirst(7))).canciones.shuffled() }
            return try await API.get("/api/mixes/\(API.segmento(clave))?cantidad=40") }) { cs, recargar in
            ScrollView {
                VStack(spacing: 22) {
                    Encabezado(titulo: titulo, detalle: "Mix hecho para ti · \(Formato.canciones(cs.count))", canciones: cs, contexto: "mix", buscador: buscador) {
                        Mosaico(rutas: Array(cs.compactMap(\.portadaUrl).prefix(4)), radio: 0)
                    } extra: {
                        EmptyView()
                    }
                    if !buscador.buscando { Button("Guardar este mix como playlist") {
                        Task {
                            guard !guardando else { return }; guardando = true; defer { guardando = false }
                            do {
                                let nueva = try await Biblioteca.compartida.crearPlaylist(nombre: titulo, canciones: cs.map(\.id))
                                Navegacion.compartida.ir(.playlist(nueva.id))
                            } catch { Avisos.compartido.error(error) }
                        }
                    }.disabled(guardando || cs.isEmpty) }
                    ListaCanciones(canciones: cs, contexto: "mix", buscador: buscador)
                }
                .padding(.bottom, 20)
            }
            .ignoresSafeArea(edges: .top)
            .buscadorOculto(buscador, activo: !cs.isEmpty)
            .refreshable { await recargar() }
        }
        .id(version)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { version += 1 } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Renovar mix")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Favoritos, historial y descargas

struct FavoritosVista: View {
    @State private var buscador = BuscadorLista()
    @State private var biblioteca = Biblioteca.compartida
    @AppStorage("orden-favoritos") private var orden = OrdenLista.original

    var body: some View {
        let cs = orden.aplicar(biblioteca.visibles)
        ScrollView {
            VStack(spacing: 18) {
                Encabezado(titulo: "Me gusta", subtitulo: Sesion.compartida.usuario?.nombreDisplay ?? Sesion.compartida.usuario?.username,
                           detalle: Formato.canciones(cs.count), canciones: cs, contexto: "favoritos", orden: $orden, buscador: buscador) {
                    ArteMeGusta()
                } extra: {
                    EmptyView()
                }
                if cs.isEmpty {
                    EstadoVista(icono: "heart", titulo: "Aún no tienes favoritos", texto: "Toca el corazón en cualquier canción.")
                }
                ListaCanciones(canciones: cs, contexto: "favoritos", buscador: buscador)
            }
            .padding(.bottom, 20)
        }
        .ignoresSafeArea(edges: .top)
        .buscadorOculto(buscador, activo: !cs.isEmpty)
        .refreshable { await biblioteca.cargar() }
        .task { await biblioteca.cargar() }
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct HistorialVista: View {
    @State private var filtro = ""
    var body: some View {
        Cargador(cargar: { () async throws -> [Cancion] in try await API.get("/api/usuario/recientes?limite=100") }) { cs, recargar in
            ScrollView {
                if filtro.isEmpty { PanelEscuchadas().padding(.top, 8) }
                if cs.isEmpty {
                    EstadoVista(icono: "clock", titulo: "Todavía no escuchas nada")
                }
                ListaCanciones(canciones: cs, contexto: "historial", enOrden: false, filtro: filtro).padding(.vertical)
            }
            .refreshable { await recargar() }
        }
        .searchable(text: $filtro, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Buscar en tu historial")
        .navigationTitle("Historial")
    }
}

struct DescargasVista: View {
    @State private var filtro = ""
    @State private var descargas = Descargas.compartido
    @State private var espacio: Int64 = 0
    @State private var confirmar = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading) {
                        Text(Formato.canciones(descargas.canciones.count)).font(.headline)
                        Text(ByteCountFormatter.string(fromByteCount: espacio, countStyle: .file))
                            .font(.subheadline).foregroundStyle(Tema.secundario)
                    }
                    Spacer()
                    if !descargas.canciones.isEmpty {
                        Button { Reproductor.compartido.reproducir(descargas.canciones, contexto: "descargas", mezclar: true) } label: {
                            Image(systemName: "shuffle").font(.title3.weight(.semibold)).frame(width: 48, height: 48)
                                .background(Circle().fill(Tema.tarjeta))
                        }
                        Button { Reproductor.compartido.reproducir(descargas.canciones, contexto: "descargas") } label: {
                            Image(systemName: "play.fill").font(.title2).foregroundStyle(Tema.sobreTinta).frame(width: 54, height: 54)
                                .background(Circle().fill(Color.tinta))
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal)

                if !descargas.enCurso.isEmpty {
                    Label("Descargando \(Formato.canciones(descargas.enCurso.count))…", systemImage: "arrow.down.circle")
                        .font(.subheadline).foregroundStyle(Tema.celeste).padding(.horizontal)
                }
                if !descargas.enCurso.isEmpty {
                    Button("Cancelar descargas pendientes", role: .destructive) { descargas.cancelarPendientes() }.padding(.horizontal)
                }
                if !descargas.fallidas.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No se pudieron descargar \(descargas.fallidas.count) canciones").foregroundStyle(Tema.rosa)
                        ForEach(Array(descargas.fallidas.values).sorted { $0.nombre < $1.nombre }) { c in
                            Text("\(c.nombre): \(descargas.errores[c.id] ?? "Error de descarga")").font(.caption)
                        }
                        Button("Reintentar descargas") { descargas.reintentar() }
                    }.padding(.horizontal)
                }
                if descargas.canciones.isEmpty {
                    EstadoVista(icono: "arrow.down.circle", titulo: "Sin descargas",
                                texto: "Descarga canciones, álbumes o playlists para escucharlos sin conexión.")
                } else {
                    ListaCanciones(canciones: descargas.canciones, contexto: "descargas", filtro: filtro)
                    Button("Borrar todas las descargas", role: .destructive) { confirmar = true }
                        .frame(maxWidth: .infinity).padding(.top)
                }
            }
            .padding(.vertical)
        }
        .searchable(text: $filtro, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Buscar en tus descargas")
        .navigationTitle("Descargas")
        .onAppear { espacio = descargas.espacio() }
        .onChange(of: descargas.canciones.count) { _, _ in espacio = descargas.espacio() }
        .confirmationDialog("¿Borrar todas las descargas de este iPhone?", isPresented: $confirmar, titleVisibility: .visible) {
            Button("Borrar", role: .destructive) {
                descargas.borrarTodo()
            }
        }
    }
}

// MARK: - Todos los álbumes y artistas

/// El servidor filtra antes de paginar. No se pierden resultados al buscar en páginas no cargadas.
private struct CatalogoPorPaginas<Elemento: Decodable & Identifiable, Contenido: View>: View {
    let ruta: String
    let filtro: String
    let contenido: ([Elemento]) -> Contenido
    @State private var elementos: [Elemento] = []
    @State private var pagina = 0
    @State private var hayMas = true
    @State private var cargando = false
    @State private var error: String?
    @State private var generacion = UUID()

    var body: some View {
        ScrollView {
            contenido(elementos)
            if let error { Text(error).font(.footnote).foregroundStyle(.secondary).padding() }
            if cargando { ProgressView().padding() }
            else if hayMas { Button(error == nil ? "Cargar más" : "Reintentar") { Task { await cargar(reiniciar: false) } }.padding() }
            else if elementos.isEmpty { Text("No hay resultados").foregroundStyle(.secondary).padding() }
        }
        .task(id: filtro) {
            generacion = UUID()
            elementos = []; pagina = 0; hayMas = true; cargando = false
            if !filtro.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            if !Task.isCancelled { await cargar(reiniciar: false) }
        }
        .refreshable { await cargar(reiniciar: true) }
    }
    @MainActor private func cargar(reiniciar: Bool) async {
        if reiniciar { generacion = UUID(); elementos = []; pagina = 0; hayMas = true; cargando = false }
        guard !cargando else { return }
        let version = generacion
        cargando = true; error = nil
        defer { if generacion == version { cargando = false } }
        do {
            let nuevos: [Elemento] = try await API.get("\(ruta)?pagina=\(pagina)&tam=48&q=\(API.codificar(filtro))")
            guard version == generacion, !Task.isCancelled else { return }
            let vistos = Set(elementos.map(\.id))
            elementos.append(contentsOf: nuevos.filter { !vistos.contains($0.id) })
            pagina += 1; hayMas = nuevos.count == 48
        } catch {
            if version == generacion && !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

struct TodosAlbumesVista: View {
    @State private var filtro = ""
    var body: some View {
        CatalogoPorPaginas(ruta: "/api/albumes/pagina", filtro: filtro) { (lista: [Album]) in
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 18) {
                ForEach(lista) { TarjetaAlbum(album: $0, ancho: 160) }
            }.padding()
        }
        .searchable(text: $filtro, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Buscar álbumes")
        .navigationTitle("Álbumes")
    }
}

struct TodosArtistasVista: View {
    @State private var filtro = ""
    var body: some View {
        CatalogoPorPaginas(ruta: "/api/artistas/pagina", filtro: filtro) { (lista: [Artista]) in
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 14)], spacing: 18) {
                ForEach(lista) { TarjetaArtista(artista: $0, ancho: 105) }
            }.padding()
        }
        .searchable(text: $filtro, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Buscar artistas")
        .navigationTitle("Artistas")
    }
}

/// Sección de un género («Lo esencial», «Lo nuevo», «Clásicos»…), como la web 3.3.
struct SeccionGenero: View {
    let titulo: String
    let sub: String?
    let canciones: [Cancion]
    var body: some View {
        if !canciones.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(titulo).titulo()
                    if let sub { Text(sub).font(.caption).foregroundStyle(Tema.secundario) }
                }
                .padding(.horizontal)
                ListaCanciones(canciones: canciones, contexto: "genero")
            }
        }
    }
}

/// «Ver las N canciones» de un género, de 50 en 50 y en orden variado (`/api/generos/{clave}/todas`).
struct TodasDelGenero: View {
    let clave: String
    let total: Int
    @State private var canciones: [Cancion] = []
    @State private var pagina = 0
    @State private var hayMas = true
    @State private var cargando = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if canciones.isEmpty {
                Button { Task { await cargar() } } label: { Label("Ver las \(total) canciones", systemImage: "list.bullet") }
                    .buttonStyle(BotonSecundario())
                    .frame(maxWidth: .infinity)
                    .disabled(cargando)
            } else {
                Text("Todas (\(total))").titulo().padding(.horizontal)
                ListaCanciones(canciones: canciones, contexto: "genero")
                if hayMas {
                    Button { Task { await cargar() } } label: { Text(cargando ? "Cargando…" : "Cargar 50 más") }
                        .buttonStyle(BotonSecundario())
                        .frame(maxWidth: .infinity)
                        .disabled(cargando)
                }
            }
        }
    }

    private func cargar() async {
        cargando = true
        defer { cargando = false }
        do {
            let r: PaginaGenero = try await API.get("/api/generos/\(API.segmento(clave))/todas?pagina=\(pagina)&tam=50")
            canciones += r.canciones
            hayMas = r.hayMas
            pagina += 1
        } catch { Avisos.compartido.error(error) }
    }
}

/// Quién más puede agregar canciones a la playlist (colaborativa), como `colaboradoresHtml` de la web.
struct Colaboradores: View {
    let playlist: Playlist
    let invitar: () -> Void
    let quitar: (PerfilMini) -> Void
    let salir: () -> Void
    private var soyColaborador: Bool { playlist.colaboradores.contains { $0.id == Sesion.compartida.usuario?.id } }

    var body: some View {
        if playlist.propia || !playlist.colaboradores.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label(playlist.colaboradores.isEmpty ? "Playlist solo tuya" : "Colaboran", systemImage: "person.2.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Tema.secundario)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(playlist.colaboradores, id: \.id) { c in
                            HStack(spacing: 6) {
                                NavigationLink(value: Destino.perfil(c.username)) {
                                    HStack(spacing: 6) {
                                        Avatar(ruta: c.fotoPerfil, nombre: c.nombre, tamano: 26)
                                        Text(c.nombre).font(.subheadline).lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                                if playlist.propia {
                                    Button { quitar(c) } label: { Image(systemName: "xmark").font(.caption2.weight(.bold)) }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Quitar a \(c.nombre)")
                                }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(Tema.tarjeta))
                        }
                        if playlist.propia {
                            Button(action: invitar) { Label("Invitar amigos", systemImage: "plus") }
                                .buttonStyle(BotonSecundario())
                        } else if soyColaborador {
                            Button("Salir de la playlist", role: .destructive, action: salir).font(.subheadline)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
        }
    }
}

/// Respuesta de /api/externo/artista (canciones del artista en YouTube Music que no están en el servidor).
struct ArtistaEnYouTube: Decodable {
    var canciones: [Cancion]
}
