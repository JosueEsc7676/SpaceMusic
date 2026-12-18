import SwiftUI

/// Biblioteca: apartados arriba y lo más reciente debajo. Crear e importar están en el botón «+».
struct BibliotecaVista: View {
    @State private var biblioteca = Biblioteca.compartida
    @State private var contenido = ContenidoBiblioteca.compartido
    @State private var importaciones = Importaciones.compartidas
    @State private var descargas = Descargas.compartido
    @State private var creando = false
    @State private var importando = false

    private enum Arte { case playlist(Playlist), portada(String?, Bool), mosaico([String]) }
    private struct Reciente: Identifiable {
        let id: String
        let titulo: String
        let detalle: String
        let destino: Destino
        let arte: Arte
        var fecha: Date? = nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                apartados
                let lista = recientes
                if !lista.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Recientes").font(.title2.weight(.bold))
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 18) {
                            ForEach(lista) { tarjeta($0) }
                        }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
        }
        .navigationTitle("Biblioteca")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { creando = true } label: { Label("Nueva playlist", systemImage: "plus") }
                    Button { importando = true } label: { Label("Importar música", systemImage: "square.and.arrow.down.on.square") }
                } label: { Image(systemName: "plus") }
                .accessibilityLabel("Agregar a la biblioteca")
            }
        }
        .refreshable { await contenido.cargar() }
        .task { await contenido.cargar() }
        .onReceive(NotificationCenter.default.publisher(for: .internetGuardadas)) { _ in Task { await contenido.cargarInternet() } }
        .sheet(isPresented: $creando) { EditarPlaylistHoja(playlist: nil) }
        .sheet(isPresented: $importando) { CentroImportar() }
    }

    private var apartados: some View {
        let playlists = biblioteca.playlists.count + contenido.guardadas.count + contenido.internet.playlists.count
        let albumes = contenido.albumes.count + contenido.internet.albumes.count
        return VStack(spacing: 0) {
            FilaApartado(titulo: "Me gusta", icono: "heart.fill", cuenta: biblioteca.visibles.count, destino: .favoritos)
            FilaApartado(titulo: "Playlists", icono: "music.note.list", cuenta: playlists, destino: .seccion(.playlists))
            FilaApartado(titulo: "Artistas", icono: "music.mic", cuenta: contenido.internet.artistas.count, destino: .seccion(.artistas))
            FilaApartado(titulo: "Álbumes", icono: "square.stack", cuenta: albumes, destino: .seccion(.albumes))
            FilaApartado(titulo: "Descargas", icono: "arrow.down.circle", cuenta: descargas.canciones.count, destino: .descargas)
            FilaApartado(titulo: "Historial", icono: "clock", destino: .historial)
            FilaApartado(titulo: "Importadas", icono: "square.and.arrow.down.on.square", cuenta: importaciones.listas.count,
                         destino: .seccion(.importadas), ultima: true)
        }
    }

    /// Lo que tiene fecha va primero (lo más nuevo arriba); lo guardado sin fecha, después.
    private var recientes: [Reciente] {
        var conFecha: [Reciente] = []
        var sinFecha: [Reciente] = []
        func agregar(_ r: Reciente) { if r.fecha == nil { sinFecha.append(r) } else { conFecha.append(r) } }
        for p in biblioteca.playlists + contenido.guardadas {
            agregar(Reciente(id: "p\(p.id)", titulo: p.nombre, detalle: p.propia ? "Playlist" : (p.autor ?? "Playlist"), destino: .playlist(p.id),
                             arte: .playlist(p), fecha: Formato.fecha(p.fechaActualizacion)))
        }
        for l in importaciones.listas {
            agregar(Reciente(id: "i" + l.id, titulo: l.nombre, detalle: (l.plataforma ?? .spotify).nombre, destino: .importada(l.id),
                             arte: .mosaico(Array(l.canciones.compactMap(\.portadaUrl).prefix(4))), fecha: l.fecha))
        }
        for a in contenido.albumes {
            agregar(Reciente(id: "a" + a.id, titulo: a.nombre, detalle: a.artista, destino: .album(a.nombre), arte: .portada(a.portadaUrl, false)))
        }
        for x in contenido.internet.albumes + contenido.internet.playlists + contenido.internet.artistas {
            agregar(Reciente(id: "g" + x.id, titulo: x.nombre, detalle: x.detalle, destino: x.destino, arte: .portada(x.portada, x.tipo == "artista")))
        }
        conFecha.sort { ($0.fecha ?? .distantPast) > ($1.fecha ?? .distantPast) }
        return Array((conFecha + sinFecha).prefix(12))
    }

    private func tarjeta(_ x: Reciente) -> some View {
        NavigationLink(value: x.destino) {
            VStack(alignment: .leading, spacing: 3) {
                arte(x.arte).padding(.bottom, 4)
                Text(x.titulo).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(x.detalle).font(.subheadline).foregroundStyle(Tema.secundario).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func arte(_ a: Arte) -> some View {
        switch a {
        case .playlist(let p): PortadaPlaylist(playlist: p, radio: 10)
        case .mosaico(let rutas): Mosaico(rutas: rutas, radio: 10)
        case .portada(let ruta, let redonda):
            ImagenRemota(ruta: ruta, icono: redonda ? "music.mic" : "square.stack").aspectRatio(1, contentMode: .fit)
                .clipShape(redonda ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 10, style: .continuous)))
        }
    }
}

/// Crear o editar una playlist.
struct EditarPlaylistHoja: View {
    let playlist: Playlist?
    var alGuardar: ((Playlist) -> Void)? = nil

    @Environment(\.dismiss) private var cerrar
    @State private var nombre = ""
    @State private var descripcion = ""
    @State private var publica = false
    @State private var guardando = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Nombre", text: $nombre)
                TextField("Descripción (opcional)", text: $descripcion, axis: .vertical).lineLimit(2...5)
                Toggle("Pública (la ven otras personas)", isOn: $publica).tint(Tema.celeste)
            }
            .navigationTitle(playlist == nil ? "Nueva playlist" : "Editar playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { cerrar() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(playlist == nil ? "Crear" : "Guardar", action: guardar)
                        .disabled(nombre.trimmingCharacters(in: .whitespaces).isEmpty || guardando)
                }
            }
            .onAppear {
                if let p = playlist {
                    nombre = p.nombre
                    descripcion = p.descripcion ?? ""
                    publica = p.publica
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func guardar() {
        guardando = true
        Task {
            defer { guardando = false }
            do {
                let n = nombre.trimmingCharacters(in: .whitespaces)
                let p: Playlist
                if let actual = playlist {
                    p = try await API.enviar("PUT", "/api/playlists/\(actual.id)",
                                             ["nombre": n, "descripcion": descripcion, "publica": publica])
                    await Biblioteca.compartida.recargarPlaylists()
                } else {
                    p = try await Biblioteca.compartida.crearPlaylist(nombre: n, descripcion: descripcion, publica: publica)
                }
                alGuardar?(p)
                cerrar()
            } catch {
                Avisos.compartido.error(error)
            }
        }
    }
}
