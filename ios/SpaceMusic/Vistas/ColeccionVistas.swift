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
    @State private var biblioteca = Biblioteca.compartida

    var body: some View {
        Cargador(cargar: { () async throws -> Album in try await API.get("/api/albumes/detalle?nombre=\(API.codificar(nombre))") }) { a, recargar in
            ScrollView {
                VStack(spacing: 22) {
                    Encabezado(titulo: a.nombre, subtitulo: a.artista,
                               detalle: [a.anio.map(String.init), Formato.canciones(a.canciones.count), Formato.duracionLarga(a.duracionTotal)]
                                   .compactMap { $0 }.joined(separator: " · "),
                               canciones: a.canciones, contexto: "album", conMenu: false) {
                        Portada(ruta: a.portadaUrl, radio: 12, icono: "square.stack")
                    } extra: {
                        Button { biblioteca.alternarAlbum(a.nombre) } label: {
                            Image(systemName: biblioteca.albumGuardado(a.nombre) ? "checkmark.circle.fill" : "plus.circle")
                                .font(.title2)
                                .foregroundStyle(biblioteca.albumGuardado(a.nombre) ? Tema.celeste : Tema.texto)
                        }
                        BotonDescargarLista(canciones: a.canciones)
                        Menu {
                            OpcionesLista(canciones: a.canciones)
                            Button { Navegacion.compartida.ir(.artista(a.artista)) } label: {
                                Label("Ir al artista", systemImage: "music.mic")
                            }
                            Button { Task { await crearPlaylist(con: a) } } label: {
                                Label("Crear playlist con este álbum", systemImage: "plus.rectangle.on.rectangle")
                            }
                            if let url = API.url("/#/album/\(API.segmento(a.nombre))") {
                                ShareLink(item: url, subject: Text(a.nombre), message: Text("\(a.nombre) · \(a.artista)")) {
                                    Label("Compartir enlace", systemImage: "square.and.arrow.up")
                                }
                            }
                        } label: { Image(systemName: "ellipsis").font(.title2).frame(width: 40, height: 40) }
                    }
                    ListaCanciones(canciones: a.canciones, contexto: "album", numerada: true, mostrarPortada: false)
                }
                .padding(.bottom, 20)
            }
            .refreshable { await recargar() }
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
    @State private var info: ArtistaInfo?
    @State private var bioCompleta = false
    private let rosa = Color(red: 0.98, green: 0.18, blue: 0.28)

    var body: some View {
        Cargador(cargar: { () async throws -> ArtistaDetalle in try await API.get("/api/artistas/\(API.segmento(nombre))") }) { a, recargar in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Como Apple Music: foto cuadrada de borde a borde, nombre abajo a la izquierda y el botón rosa de reproducir a la derecha
                    GeometryReader { g in
                        let ancho = g.size.width
                        let estirar = max(0, g.frame(in: .global).minY)
                        ZStack(alignment: .bottom) {
                            ImagenRemota(ruta: info?.imagen ?? a.portadaUrl, icono: "music.mic", pixeles: 1200, posicionVertical: 0.25)
                                .frame(width: ancho, height: ancho + estirar)
                                .clipped()
                                .offset(y: -estirar / 2)
                            LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .center, endPoint: .bottom)
                            HStack(alignment: .bottom) {
                                Text(a.nombre)
                                    .font(.system(size: 34, weight: .heavy))
                                    .foregroundStyle(.white)
                                    .lineLimit(2).minimumScaleFactor(0.6)
                                    .shadow(color: .black.opacity(0.3), radius: 12)
                                Spacer()
                                Button { Reproductor.compartido.reproducir(a.populares.isEmpty ? a.canciones : a.populares, contexto: "artista") } label: {
                                    Image(systemName: "play.fill").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                                        .frame(width: 50, height: 50).background(Circle().fill(rosa))
                                        .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                                }
                                .accessibilityLabel("Reproducir")
                            }
                            .padding(.horizontal, 20).padding(.bottom, 18)
                        }
                    }
                    .aspectRatio(1, contentMode: .fit)

                    VStack(alignment: .leading, spacing: 26) {
                        if let u = ultimoLanzamiento(a) { u.padding(.horizontal, 20) }
                        if !a.populares.isEmpty { cancionesPrincipales(a) }
                        if !a.albumes.isEmpty {
                            estante("Álbumes") { ForEach(a.albumes) { al in disco(al) } }
                        }
                        if !a.sencillos.isEmpty {
                            estante("Sencillos y EP") {
                                ForEach(Array(a.sencillos.enumerated()), id: \.offset) { i, c in
                                    Button { Reproductor.compartido.reproducir(a.sencillos, desde: i, contexto: "artista") } label: { tarjeta(c.portadaUrl, c.nombre, c.anio.map(String.init) ?? "") }
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                        if !a.apareceEn.isEmpty {
                            estante("Aparece en") {
                                ForEach(Array(a.apareceEn.prefix(20).enumerated()), id: \.offset) { i, c in
                                    Button { Reproductor.compartido.reproducir(a.apareceEn, desde: i, contexto: "artista") } label: { tarjeta(c.portadaUrl, c.nombre, c.artista) }
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                        if !a.relacionados.isEmpty {
                            estante("Artistas similares") {
                                ForEach(a.relacionados) { r in
                                    NavigationLink(value: Destino.artista(r.nombre)) {
                                        VStack(spacing: 8) {
                                            ImagenRemota(ruta: r.portadaUrl, icono: "music.mic", redonda: true, pixeles: 400)
                                                .frame(width: 120, height: 120).clipShape(Circle())
                                            Text(r.nombre).font(.footnote.weight(.medium)).lineLimit(1).frame(width: 120)
                                        }
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                        acercaDe(a)
                        HStack(spacing: 10) {
                            botonGris("Aleatorio", "shuffle") { Reproductor.compartido.reproducir(a.canciones, contexto: "artista", mezclar: true) }
                            NavigationLink(value: Destino.mix(id: "artista:" + a.nombre, titulo: "Mix de " + a.nombre)) {
                                Label("Mix", systemImage: "sparkles").font(.body.weight(.semibold)).foregroundStyle(rosa)
                                    .frame(maxWidth: .infinity, minHeight: 44).background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08)))
                            }
                            botonGris("Radio", "dot.radiowaves.left.and.right") {
                                Task {
                                    if let cs: [Cancion] = try? await API.get("/api/shuffle/artista/\(API.segmento(a.nombre))?cantidad=50") {
                                        Reproductor.compartido.reproducir(cs, contexto: "artista")
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .padding(.top, 20)
                    .padding(.bottom, 30)
                }
            }
            .ignoresSafeArea(edges: .top)
            .refreshable { await recargar() }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    BotonDescargarLista(canciones: a.canciones)
                    if let url = API.url("/#/artista/\(API.segmento(a.nombre))") {
                        ShareLink(item: url, subject: Text(a.nombre)) { Image(systemName: "square.and.arrow.up") }
                    }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { info = try? await API.get("/api/artistas/\(API.segmento(nombre))/info", tiempo: 30) }
    }

    /// «Último lanzamiento»: portada, fecha, nombre y número de canciones.
    private func ultimoLanzamiento(_ a: ArtistaDetalle) -> AnyView? {
        let album = a.albumes.filter { $0.anio != nil }.max { ($0.anio ?? 0) < ($1.anio ?? 0) }
        let sencillo = a.sencillos.enumerated().filter { $0.element.anio != nil }.max { ($0.element.anio ?? 0) < ($1.element.anio ?? 0) }
        if let al = album, (al.anio ?? 0) >= (sencillo?.element.anio ?? 0) {
            return AnyView(NavigationLink(value: Destino.album(al.nombre)) { filaUltimo(al.portadaUrl, al.anio, al.nombre, al.totalCanciones > 0 ? Formato.canciones(al.totalCanciones) : "Álbum") }.buttonStyle(.plain))
        }
        if let s = sencillo {
            return AnyView(Button { Reproductor.compartido.reproducir(a.sencillos, desde: s.offset, contexto: "artista") } label: { filaUltimo(s.element.portadaUrl, s.element.anio, s.element.nombre, "Sencillo") }.buttonStyle(.plain))
        }
        return nil
    }

    private func filaUltimo(_ portada: String?, _ anio: Int?, _ titulo: String, _ detalle: String) -> some View {
        HStack(spacing: 14) {
            Portada(ruta: portada, tamano: 112, radio: 8, icono: "square.stack").shadow(color: .black.opacity(0.35), radius: 10, y: 4)
            VStack(alignment: .leading, spacing: 3) {
                Text(anio.map(String.init) ?? "").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(titulo).font(.headline).lineLimit(2)
                Text(detalle).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    /// «Canciones principales»: filas de 4 en columnas que se deslizan de lado (como Apple Music).
    private func cancionesPrincipales(_ a: ArtistaDetalle) -> some View {
        let lista = Array(a.populares.prefix(20))
        let columnas = stride(from: 0, to: lista.count, by: 4).map { Array(lista[$0..<min($0 + 4, lista.count)]) }
        return VStack(alignment: .leading, spacing: 10) {
            encabezado("Canciones principales")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(Array(columnas.enumerated()), id: \.offset) { ci, col in
                        VStack(spacing: 0) {
                            ForEach(Array(col.enumerated()), id: \.offset) { ri, c in
                                let i = ci * 4 + ri
                                HStack(spacing: 12) {
                                    Button { Reproductor.compartido.reproducir(lista, desde: i, contexto: "artista") } label: {
                                        HStack(spacing: 12) {
                                            Portada(ruta: c.portadaUrl, tamano: 48, radio: 4)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(c.nombre).font(.subheadline).lineLimit(1)
                                                Text([c.album == "Single" ? "Sencillo" : c.album, c.anio.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                                                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    MenuCancion(cancion: c) { Image(systemName: "ellipsis").foregroundStyle(rosa).frame(width: 30, height: 40) }
                                }
                                .padding(.vertical, 6)
                                .overlay(alignment: .bottom) { if ri < col.count - 1 { Divider().padding(.leading, 60) } }
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(width: UIScreen.main.bounds.width * 0.86)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20)
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }

    private func encabezado(_ t: String) -> some View {
        HStack(spacing: 4) {
            Text(t).font(.title2.weight(.bold))
            Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
    }

    private func estante<C: View>(_ t: String, @ViewBuilder _ contenido: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            encabezado(t)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) { contenido() }.padding(.horizontal, 20)
            }
        }
    }

    private func disco(_ al: Album) -> some View {
        NavigationLink(value: Destino.album(al.nombre)) { tarjeta(al.portadaUrl, al.nombre, al.anio.map(String.init) ?? "") }.buttonStyle(.plain)
    }

    private func tarjeta(_ portada: String?, _ titulo: String, _ detalle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Portada(ruta: portada, tamano: 160, radio: 8, icono: "square.stack")
            Text(titulo).font(.subheadline).lineLimit(1)
            Text(detalle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 160, alignment: .leading)
    }

    private func botonGris(_ t: String, _ icono: String, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Label(t, systemImage: icono).font(.body.weight(.semibold)).foregroundStyle(rosa)
                .frame(maxWidth: .infinity, minHeight: 44).background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08)))
        }.buttonStyle(.plain)
    }

    /// «Acerca de»: biografía (4 líneas con MÁS) y datos, como Apple Music.
    private func acercaDe(_ a: ArtistaDetalle) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Acerca de \(a.nombre)").font(.title2.weight(.bold))
            if let bio = info?.bio {
                Text(bio).font(.subheadline).foregroundStyle(.primary.opacity(0.85)).lineLimit(bioCompleta ? nil : 4)
                Button(bioCompleta ? "MENOS" : "MÁS") { withAnimation { bioCompleta.toggle() } }
                    .font(.footnote.weight(.semibold)).foregroundStyle(rosa)
            } else {
                Text(info == nil ? "Buscando la biografía de \(a.nombre)…" : "\(a.nombre) tiene \(Formato.canciones(a.totalCanciones)) en SpaceMusic. Todavía no encontramos su biografía; se vuelve a buscar en unos días.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 12) {
                if let g = a.canciones.first?.genero, !g.isEmpty { dato("Género", g) }
                dato("En SpaceMusic", Formato.canciones(a.totalCanciones) + (a.totalReproducciones > 0 ? " · \(a.totalReproducciones) reproducciones" : ""))
                if let f = info?.fans, f > 0 { dato("Fans", "\(f.formatted()) en Deezer") }
            }
            .padding(.top, 6)
            if let u = info?.bioUrl, let url = URL(string: u) {
                Link("Fuente: \(info?.bioFuente ?? "Wikipedia")", destination: url).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
    }

    private func dato(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k).font(.footnote).foregroundStyle(.secondary)
            Text(v).font(.subheadline)
        }
    }
}

// MARK: - Playlist

struct PlaylistVista: View {
    let id: Int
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
    @Environment(\.dismiss) private var cerrar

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
            let nueva: Playlist = try await API.get("/api/playlists/\(id)")
            playlist = nueva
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
        ScrollView {
            VStack(spacing: 22) {
                Encabezado(titulo: p.nombre, subtitulo: p.propia ? nil : p.autor,
                           detalle: [p.publica ? "Pública" : "Privada", Formato.canciones(p.canciones.count), Formato.duracionLarga(p.duracionTotal)]
                               .joined(separator: " · "),
                           canciones: p.canciones, contexto: "playlist", conMenu: false) {
                    PortadaPlaylist(playlist: p, radio: 12)
                } extra: {
                    if !p.propia {
                        Button { biblioteca.alternarPlaylist(p.id) } label: {
                            Image(systemName: biblioteca.playlistGuardada(p.id) ? "checkmark.circle.fill" : "plus.circle")
                                .font(.title2)
                                .foregroundStyle(biblioteca.playlistGuardada(p.id) ? Tema.celeste : Tema.texto)
                        }
                    }
                    BotonDescargarLista(canciones: p.canciones)
                    menu(p)
                }
                if let d = p.descripcion, !d.isEmpty {
                    Text(d).font(.subheadline).foregroundStyle(Tema.secundario).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                }
                Colaboradores(playlist: p, invitar: { invitandoColaborador = true }, quitar: { u in Task { await quitarColaborador(u) } },
                              salir: { confirmarSalir = true })
                if let autor = p.autorUsername, !p.propia {
                    NavigationLink(value: Destino.perfil(autor)) {
                        Label("De \(p.autor ?? autor)", systemImage: "person.crop.circle")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                }
                if p.canciones.isEmpty {
                    EstadoVista(icono: "music.note.list", titulo: "Playlist vacía",
                                texto: "Agrega canciones desde el menú … de cualquier canción.")
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(Array(p.canciones.enumerated()), id: \.element.id) { i, c in
                            FilaCancion(cancion: c) {
                                Reproductor.compartido.reproducir(p.canciones, desde: i, contexto: "playlist")
                            }
                            .contextMenu {
                                OpcionesCancion(cancion: c)
                                if p.propia {
                                    Button(role: .destructive) { Task { await quitar(c) } } label: {
                                        Label("Quitar de esta playlist", systemImage: "minus.circle")
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                if p.propia, !recomendadas.isEmpty {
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
        .refreshable { await cargar() }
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
                Section { OpcionesLista(canciones: p.canciones) }
            }
            if p.propia {
                Button { editando = true } label: { Label("Editar nombre y privacidad", systemImage: "pencil") }
                Button { withAnimation { ordenando = true } } label: { Label("Ordenar o quitar canciones", systemImage: "arrow.up.arrow.down") }
                Button { eligiendoFoto = true } label: { Label("Cambiar portada", systemImage: "photo") }
                if p.portadaUrl != nil {
                    Button { Task { await quitarImagen() } } label: { Label("Quitar portada", systemImage: "photo.badge.minus") }
                }
            }
            Button { Task { await duplicar() } } label: {
                Label(p.propia ? "Duplicar" : "Guardar una copia en mi biblioteca", systemImage: "plus.square.on.square")
            }
            if let url = API.url("/#/playlist/\(p.id)") {
                ShareLink(item: url, subject: Text(p.nombre)) { Label("Compartir enlace", systemImage: "square.and.arrow.up") }
            }
            if p.propia {
                Divider()
                Button(role: .destructive) { confirmarBorrar = true } label: { Label("Borrar playlist", systemImage: "trash") }
            }
        } label: { Image(systemName: "ellipsis").font(.title2).frame(width: 40, height: 40) }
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
    var body: some View {
        Cargador(cargar: { () async throws -> GeneroDetalle in try await API.get("/api/generos/\(API.segmento(nombre))") }) { g, recargar in
            ScrollView {
                VStack(spacing: 22) {
                    Encabezado(titulo: g.nombre, detalle: Formato.canciones(g.total), canciones: g.canciones, contexto: "genero") {
                        Mosaico(rutas: Array(Set(g.canciones.compactMap(\.portadaUrl))).sorted().prefix(4).map { $0 }, radio: 12)
                    } extra: {
                        BotonDescargarLista(canciones: g.canciones)
                        NavigationLink(value: Destino.mix(id: "genero:" + g.clave, titulo: "Mix de " + g.nombre)) {
                            Image(systemName: "sparkles").font(.title2)
                        }
                        .accessibilityLabel("Mix de \(g.nombre)")
                        // Aleatorio con todo el género del servidor, no solo las canciones cargadas (`/api/shuffle/genero`).
                        Button {
                            Task {
                                if let cs: [Cancion] = try? await API.get("/api/shuffle/genero/\(API.segmento(g.nombre))?cantidad=50"), !cs.isEmpty {
                                    Reproductor.compartido.reproducir(cs, contexto: "genero")
                                } else { Avisos.compartido.mostrar("No se pudo crear la mezcla") }
                            }
                        } label: { Image(systemName: "dice").font(.title2) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Aleatorio de todo el género")
                    }
                    if !g.artistas.isEmpty {
                        Carrusel(titulo: "Artistas") { ForEach(g.artistas) { TarjetaArtista(artista: $0) } }
                    }
                    SeccionGenero(titulo: "Lo esencial", sub: "Lo más escuchado, con variedad de artistas", canciones: g.canciones)
                    ForEach(Array(g.secciones.enumerated()), id: \.offset) { _, sc in
                        SeccionGenero(titulo: sc.titulo, sub: sc.sub, canciones: sc.canciones)
                    }
                    if g.total > g.canciones.count { TodasDelGenero(clave: g.clave, total: g.total) }
                }
                .padding(.bottom, 20)
            }
            .refreshable { await recargar() }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct MixVista: View {
    let id: String
    let titulo: String
    @State private var version = 0
    @State private var guardando = false
    private var clave: String { version == 0 || id.hasPrefix("genero:") || id.hasPrefix("artista:") ? id : "aleatorio" }
    var body: some View {
        Cargador(cargar: { () async throws -> [Cancion] in try await API.get("/api/mixes/\(API.segmento(clave))?cantidad=40") }) { cs, recargar in
            ScrollView {
                VStack(spacing: 22) {
                    Encabezado(titulo: titulo, detalle: "Mix hecho para ti · \(Formato.canciones(cs.count))", canciones: cs, contexto: "mix") {
                        Mosaico(rutas: Array(cs.compactMap(\.portadaUrl).prefix(4)), radio: 12)
                    } extra: {
                        BotonDescargarLista(canciones: cs)
                        Button { Hojas.compartidas.agregarAPlaylist = cs } label: {
                            Image(systemName: "text.badge.plus").font(.title2)
                        }
                    }
                    Button("Guardar este mix como playlist") {
                        Task {
                            guard !guardando else { return }; guardando = true; defer { guardando = false }
                            do {
                                let nueva = try await Biblioteca.compartida.crearPlaylist(nombre: titulo, canciones: cs.map(\.id))
                                Navegacion.compartida.ir(.playlist(nueva.id))
                            } catch { Avisos.compartido.error(error) }
                        }
                    }.disabled(guardando || cs.isEmpty)
                    ListaCanciones(canciones: cs, contexto: "mix")
                }
                .padding(.bottom, 20)
            }
            .refreshable { await recargar() }
        }
        .id(version)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Renovar mix") { version += 1 } } }
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Favoritos, historial y descargas

struct FavoritosVista: View {
    var body: some View {
        Cargador(cargar: { () async throws -> [Cancion] in try await API.get("/api/usuario/favoritos") }) { cs, recargar in
            ScrollView {
                VStack(spacing: 22) {
                    Encabezado(titulo: "Tus favoritos", detalle: Formato.canciones(cs.count), canciones: cs, contexto: "favoritos") {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12).fill(LinearGradient(colors: [Tema.lila, Tema.rosa], startPoint: .topLeading, endPoint: .bottomTrailing))
                            Image(systemName: "heart.fill").font(.system(size: 80)).foregroundStyle(.white)
                        }
                    } extra: {
                        BotonDescargarLista(canciones: cs)
                    }
                    if cs.isEmpty {
                        EstadoVista(icono: "heart", titulo: "Aún no tienes favoritos", texto: "Toca el corazón en cualquier canción.")
                    }
                    ListaCanciones(canciones: cs, contexto: "favoritos")
                }
                .padding(.bottom, 20)
            }
            .refreshable { await recargar() }
        }
        .navigationTitle("Favoritos")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct HistorialVista: View {
    var body: some View {
        Cargador(cargar: { () async throws -> [Cancion] in try await API.get("/api/usuario/recientes?limite=100") }) { cs, recargar in
            ScrollView {
                if cs.isEmpty {
                    EstadoVista(icono: "clock", titulo: "Todavía no escuchas nada")
                }
                ListaCanciones(canciones: cs, contexto: "historial", enOrden: false).padding(.vertical)
            }
            .refreshable { await recargar() }
        }
        .navigationTitle("Historial")
    }
}

struct DescargasVista: View {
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
                            Image(systemName: "play.fill").font(.title2).foregroundStyle(.black).frame(width: 54, height: 54)
                                .background(Circle().fill(Color.white))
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
                    ListaCanciones(canciones: descargas.canciones, contexto: "descargas")
                    Button("Borrar todas las descargas", role: .destructive) { confirmar = true }
                        .frame(maxWidth: .infinity).padding(.top)
                }
            }
            .padding(.vertical)
        }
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
        .searchable(text: $filtro, prompt: "Buscar álbumes")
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
        .searchable(text: $filtro, prompt: "Buscar artistas")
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
