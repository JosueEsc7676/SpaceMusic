import SwiftUI

/// Apartados de la biblioteca: cada uno abre su propia pantalla.
enum SeccionBiblioteca: Hashable { case playlists, albumes, artistas, importadas }

/// Lo guardado de otras personas y de internet (lo usan la portada de la biblioteca y sus apartados).
@MainActor
@Observable
final class ContenidoBiblioteca {
    static let compartido = ContenidoBiblioteca()
    private(set) var guardadas: [Playlist] = []
    private(set) var albumes: [Album] = []
    private(set) var internet = GuardadasInternet()
    @ObservationIgnored private var cuenta: Int?

    func cargar() async {
        let actual = Sesion.compartida.usuario?.id
        if cuenta != actual { guardadas = []; albumes = []; internet = GuardadasInternet(); cuenta = actual }
        Importaciones.compartidas.cargar()
        let biblioteca = Biblioteca.compartida
        await biblioteca.cargar()
        await cargarInternet()
        // Playlists guardadas de otras personas: una sola petición; solo se piden una por una las que no aparecen ahí.
        let todas = biblioteca.playlistsGuardadas
        let publicas: [Playlist] = (try? await API.get("/api/playlists/guardadas")) ?? []
        var porId = Dictionary(publicas.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = todas.filter { porId[$0] == nil }
        let sueltas = await withTaskGroup(of: Playlist?.self) { grupo in
            var indice = 0
            var resultado: [Playlist] = []
            for id in ids.prefix(4) {
                grupo.addTask { try? await API.get("/api/playlists/\(id)") }
                indice += 1
            }
            while let p = await grupo.next() {
                if let p { resultado.append(p) }
                if indice < ids.count, !Task.isCancelled {
                    let id = ids[indice]
                    grupo.addTask { try? await API.get("/api/playlists/\(id)") }
                    indice += 1
                }
            }
            return resultado
        }
        for p in sueltas { porId[p.id] = p }
        let nombres = biblioteca.albumesGuardados
        var nuevos: [Album] = []
        if !nombres.isEmpty, let lista: [Album] = try? await API.get("/api/albumes/guardados") {
            nuevos = nombres.compactMap { n in lista.first { $0.nombre == n } }
        }
        guard cuenta == Sesion.compartida.usuario?.id, !Task.isCancelled else { return }
        guardadas = todas.compactMap { porId[$0] }
        albumes = nuevos
    }

    func cargarInternet() async {
        let antes = cuenta
        if let r: GuardadasInternet = try? await API.get("/api/externo/guardadas"), antes == cuenta { internet = r }
    }
}

// MARK: - Filas

/// Fila de un apartado: ícono, nombre, cuántas hay y flecha.
struct FilaApartado: View {
    let titulo: String
    let icono: String
    var cuenta: Int? = nil
    let destino: Destino
    var ultima = false

    var body: some View {
        NavigationLink(value: destino) {
            HStack(spacing: 14) {
                Image(systemName: icono).font(.title3).foregroundStyle(Tema.celeste).frame(width: 32)
                Text(titulo).font(.title3)
                Spacer()
                if let cuenta, cuenta > 0 { Text("\(cuenta)").font(.body).monospacedDigit().foregroundStyle(Tema.secundario) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Tema.secundario)
            }
            .frame(height: 50)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if !ultima { Rectangle().fill(Tema.linea).frame(height: 0.5).padding(.leading, 46) }
            }
        }
        .buttonStyle(.plain)
    }
}

struct FilaPlaylist: View {
    let playlist: Playlist
    var body: some View {
        NavigationLink(value: Destino.playlist(playlist.id)) {
            HStack(spacing: 12) {
                PortadaPlaylist(playlist: playlist, radio: 8).frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.nombre).font(.body.weight(.medium)).lineLimit(1)
                    HStack(spacing: 4) {
                        if playlist.publica { Image(systemName: "globe").font(.caption2) }
                        Text(playlist.propia ? Formato.canciones(playlist.cancionesCount) : "De \(playlist.autor ?? "otra persona")")
                    }
                    .font(.subheadline).foregroundStyle(Tema.secundario).lineLimit(1)
                }
            }
        }
    }
}

struct FilaInternet: View {
    let guardada: GuardadaInternet
    var body: some View {
        NavigationLink(value: guardada.destino) {
            HStack(spacing: 12) {
                if guardada.tipo == "artista" {
                    ImagenRemota(ruta: guardada.portada, icono: "music.mic", redonda: true).frame(width: 56, height: 56).clipShape(Circle())
                } else {
                    Portada(ruta: guardada.portada, tamano: 56, radio: 8, icono: guardada.tipo == "album" ? "square.stack" : "music.note.list")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(guardada.nombre).font(.body.weight(.medium)).lineLimit(1)
                    Text(guardada.detalle).font(.subheadline).foregroundStyle(Tema.secundario).lineLimit(1)
                }
            }
        }
    }
}

// MARK: - Pantalla de cada apartado

struct SeccionBibliotecaVista: View {
    let seccion: SeccionBiblioteca
    @State private var contenido = ContenidoBiblioteca.compartido
    @State private var biblioteca = Biblioteca.compartida
    @State private var creando = false
    @State private var filtro = ""

    private func pasa(_ t: String) -> Bool { BuscadorLista.pasa(filtro, t) }

    var body: some View {
        List {
            switch seccion {
            case .playlists: playlists
            case .albumes: albumes
            case .artistas: artistas
            case .importadas: SeccionImportadas()
            }
        }
        .listStyle(.plain)
        .modifier(BuscadorSeccion(texto: $filtro, activo: seccion != .importadas, pista: "Buscar en " + titulo.lowercased()))
        .navigationTitle(titulo)
        .toolbar {
            if seccion == .playlists {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { creando = true } label: { Image(systemName: "plus") }.accessibilityLabel("Nueva playlist")
                }
            }
        }
        .refreshable { await contenido.cargar() }
        .task { await contenido.cargar() }
        .onReceive(NotificationCenter.default.publisher(for: .internetGuardadas)) { _ in Task { await contenido.cargarInternet() } }
        .sheet(isPresented: $creando) { EditarPlaylistHoja(playlist: nil) }
    }

    private var titulo: String {
        switch seccion {
        case .playlists: return "Playlists"
        case .albumes: return "Álbumes"
        case .artistas: return "Artistas"
        case .importadas: return "Importadas"
        }
    }

    @ViewBuilder private var playlists: some View {
        ForEach(biblioteca.playlists.filter { pasa($0.nombre) }) { FilaPlaylist(playlist: $0) }
        if !contenido.guardadas.isEmpty {
            Section("Guardadas") { ForEach(contenido.guardadas.filter { pasa($0.nombre) }) { FilaPlaylist(playlist: $0) } }
        }
        if !contenido.internet.playlists.isEmpty {
            Section("De internet") { ForEach(contenido.internet.playlists.filter { pasa($0.nombre) }) { FilaInternet(guardada: $0) } }
        }
        if biblioteca.playlists.isEmpty && contenido.guardadas.isEmpty && contenido.internet.playlists.isEmpty {
            vacio("music.note.list", "Aún no tienes playlists", "Toca + para crear la primera.")
        }
    }

    @ViewBuilder private var albumes: some View {
        ForEach(contenido.albumes.filter { pasa($0.nombre + " " + $0.artista) }) { a in
            NavigationLink(value: Destino.album(a.nombre)) {
                HStack(spacing: 12) {
                    Portada(ruta: a.portadaUrl, tamano: 56, radio: 8, icono: "square.stack")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.nombre).font(.body.weight(.medium)).lineLimit(1)
                        Text(a.artista).font(.subheadline).foregroundStyle(Tema.secundario).lineLimit(1)
                    }
                }
            }
        }
        if !contenido.internet.albumes.isEmpty {
            Section("De internet") { ForEach(contenido.internet.albumes.filter { pasa($0.nombre + " " + $0.detalle) }) { FilaInternet(guardada: $0) } }
        }
        if contenido.albumes.isEmpty && contenido.internet.albumes.isEmpty {
            vacio("square.stack", "Aún no guardas álbumes", "Toca + en la página de un álbum.")
        }
    }

    @ViewBuilder private var artistas: some View {
        ForEach(contenido.internet.artistas.filter { pasa($0.nombre) }) { FilaInternet(guardada: $0) }
        if contenido.internet.artistas.isEmpty {
            vacio("music.mic", "Aún no sigues artistas", "Toca «Seguir» en la página de un artista.")
        }
    }

    private func vacio(_ icono: String, _ t: String, _ d: String) -> some View {
        EstadoVista(icono: icono, titulo: t, texto: d).frame(maxWidth: .infinity)
            .listRowSeparator(.hidden).listRowBackground(Color.clear)
    }
}

/// Buscador del sistema bajo el título, escondido hasta deslizar hacia abajo.
private struct BuscadorSeccion: ViewModifier {
    @Binding var texto: String
    let activo: Bool
    let pista: String
    func body(content: Content) -> some View {
        if activo {
            content.searchable(text: $texto, placement: .navigationBarDrawer(displayMode: .automatic), prompt: Text(pista))
        } else {
            content
        }
    }
}
