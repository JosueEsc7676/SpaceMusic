import SwiftUI
import UniformTypeIdentifiers

/// Artista, álbum o playlist de internet guardado en tu biblioteca (un acceso: no se descarga nada).
/// Los artistas guardados son los que sigues: te llega una notificación cuando sacan algo nuevo.
struct GuardadaInternet: Decodable, Identifiable, Hashable {
    var tipo: String
    var ytId: String
    var nombre: String
    var portada: String?
    var detalle: String
    var id: String { tipo + ytId }

    init(from decoder: Decoder) throws {
        let c = try decoder.campos()
        tipo = c.texto("tipo") ?? "playlist"
        ytId = c.texto("ytId") ?? ""
        nombre = c.texto("nombre") ?? ""
        portada = c.texto("portada")
        detalle = c.texto("detalle") ?? ""
    }

    var destino: Destino {
        switch tipo {
        case "artista": return .artistaInternet(ytId)
        case "album": return .albumInternet(ytId)
        default: return .playlistInternet(ytId)
        }
    }
}

struct GuardadasInternet: Decodable {
    var artistas: [GuardadaInternet] = []
    var albumes: [GuardadaInternet] = []
    var playlists: [GuardadaInternet] = []
    var vacia: Bool { artistas.isEmpty && albumes.isEmpty && playlists.isEmpty }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.campos()
        artistas = c.lista("artistas"); albumes = c.lista("albumes"); playlists = c.lista("playlists")
    }
}

extension Notification.Name { static let internetGuardadas = Notification.Name("internetGuardadas") }

/// «Seguir» (artistas) o «Guardar en biblioteca» (álbumes y playlists) de internet.
struct BotonGuardarInternet: View {
    let tipo: String
    let ytId: String
    var circular = false
    @State private var guardada = false
    @State private var trabajando = false

    private struct Estado: Decodable { let guardada: Bool }

    var body: some View {
        Button { Task { await alternar() } } label: {
            if circular {
                Image(systemName: guardada ? "checkmark" : "plus").font(.title3.weight(.semibold))
                    .frame(width: 56, height: 56).background(.ultraThinMaterial, in: Circle())
            } else {
                Label(tipo == "artista" ? (guardada ? "Siguiendo" : "Seguir") : (guardada ? "En tu biblioteca" : "Guardar"),
                      systemImage: guardada ? "checkmark" : "plus")
                    .font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 36)
                    .background(.ultraThinMaterial, in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .disabled(trabajando)
        .accessibilityLabel(tipo == "artista" ? (guardada ? "Dejar de seguir" : "Seguir") : (guardada ? "Quitar de tu biblioteca" : "Guardar en tu biblioteca"))
        .task(id: ytId) {
            if let e: Estado = try? await API.get("/api/externo/guardadas/\(tipo)/\(API.segmento(ytId))") { guardada = e.guardada }
        }
    }

    private func alternar() async {
        trabajando = true
        defer { trabajando = false }
        do {
            try await API.hacer(guardada ? "DELETE" : "POST", "/api/externo/guardadas/\(tipo)/\(API.segmento(ytId))")
            guardada.toggle()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            Avisos.compartido.mostrar(tipo == "artista" ? (guardada ? "Lo sigues: te avisaremos cuando saque algo nuevo" : "Ya no lo sigues")
                                                        : (guardada ? "Guardado en tu biblioteca" : "Quitado de tu biblioteca"))
            NotificationCenter.default.post(name: .internetGuardadas, object: nil)
        } catch { Avisos.compartido.error(error) }
    }
}

/// En la biblioteca: lo de internet que guardaste y el botón para importar un enlace de YouTube Music.
struct SeccionInternetBiblioteca: View {
    @State private var g = GuardadasInternet()
    @State private var importando = false
    @State private var enlace = ""

    var body: some View {
        Group {
            Section {
                Button { enlace = ""; importando = true } label: {
                    Label("Importar de YouTube Music", systemImage: "link")
                }
            } footer: { Text("Pega el enlace de una playlist, un álbum o un artista: queda en tu biblioteca sin descargar nada.") }
            ImportacionesSpotify()
            fila("Artistas que sigues", g.artistas)
            fila("Álbumes de internet", g.albumes)
            fila("Playlists de internet", g.playlists)
        }
        .task { await cargar() }
        .onReceive(NotificationCenter.default.publisher(for: .internetGuardadas)) { _ in Task { await cargar() } }
        .alert("Importar de YouTube Music", isPresented: $importando) {
            TextField("https://music.youtube.com/…", text: $enlace).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            Button("Importar") { Task { await importar() } }
            Button("Cancelar", role: .cancel) {}
        } message: { Text("Enlace de una playlist, un álbum o un artista.") }
    }

    @ViewBuilder
    private func fila(_ titulo: String, _ l: [GuardadaInternet]) -> some View {
        if !l.isEmpty {
            Section(titulo) {
                ForEach(l) { x in
                    NavigationLink(value: x.destino) {
                        HStack(spacing: 12) {
                            if x.tipo == "artista" {
                                ImagenRemota(ruta: x.portada, icono: "music.mic", redonda: true).frame(width: 52, height: 52).clipShape(Circle())
                            } else {
                                Portada(ruta: x.portada, tamano: 52, radio: 6, icono: x.tipo == "album" ? "square.stack" : "music.note.list")
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(x.nombre).font(.body).lineLimit(1)
                                Text(x.detalle).font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
    }

    private func cargar() async {
        if let r: GuardadasInternet = try? await API.get("/api/externo/guardadas") { g = r }
    }

    private func importar() async {
        let e = enlace.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !e.isEmpty else { return }
        do {
            let r: GuardadaInternet = try await API.enviar("POST", "/api/externo/importar", ["enlace": e])
            Avisos.compartido.mostrar("«\(r.nombre)» está en tu biblioteca")
            await cargar()
            Navegacion.compartida.ir(r.destino)
        } catch { Avisos.compartido.error(error) }
    }
}

/// «Escuchado hace poco» en este iPhone: cuánto ocupa, reproducirlo entero (también sin datos) y vaciarlo.
struct PanelEscuchadas: View {
    @State private var descargas = Descargas.compartido
    @State private var espacio: Int64 = 0
    @State private var confirmar = false

    var body: some View {
        if !descargas.automaticas.isEmpty {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundStyle(Tema.celeste)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Escuchado hace poco en este iPhone").font(.subheadline.weight(.semibold))
                    Text("\(Formato.canciones(descargas.automaticas.count)) sin datos · ocupa \(ByteCountFormatter.string(fromByteCount: espacio, countStyle: .file))")
                        .font(.caption).foregroundStyle(Tema.secundario)
                    ProgressView(value: Double(min(espacio, 1_500_000_000)), total: 1_500_000_000).tint(Tema.celeste)
                }
                Spacer(minLength: 4)
                Button { Reproductor.compartido.reproducir(descargas.automaticas, contexto: "historial") } label: {
                    Image(systemName: "play.fill").font(.headline).foregroundStyle(.black).frame(width: 40, height: 40).background(.white, in: Circle())
                }
                .buttonStyle(.plain).accessibilityLabel("Reproducir todo")
                Button { confirmar = true } label: {
                    Image(systemName: "trash").font(.headline).frame(width: 40, height: 40).background(Tema.tarjeta, in: Circle())
                }
                .buttonStyle(.plain).accessibilityLabel("Vaciar")
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Tema.celeste.opacity(0.12)))
            .padding(.horizontal)
            .task(id: descargas.automaticas.count) { espacio = descargas.espacioAutomaticas() }
            .confirmationDialog("¿Vaciar lo escuchado hace poco?", isPresented: $confirmar, titleVisibility: .visible) {
                Button("Vaciar", role: .destructive) { descargas.borrarAutomaticas(); Avisos.compartido.mostrar("Listo: espacio liberado") }
            } message: { Text("Se borran del iPhone \(Formato.canciones(descargas.automaticas.count)) (\(ByteCountFormatter.string(fromByteCount: espacio, countStyle: .file))). Lo que descargaste a mano no se toca.") }
        }
    }
}


private struct ListaSpotifyLocal: Codable, Identifiable {
    let id: String
    let nombre: String
    let canciones: [Cancion]
}

private struct ImportacionesSpotify: View {
    @State private var listas: [ListaSpotifyLocal] = []
    @State private var abrir = false
    private var archivo: URL? { CopiaLocal.archivo("spotify-local-1") }

    var body: some View {
        Section {
            Button { abrir = true } label: {
                Label("Importar de Spotify", systemImage: "square.and.arrow.down")
            }
            ForEach(listas) { lista in
                NavigationLink {
                    ScrollView {
                        VStack(spacing: 18) {
                            Encabezado(titulo: lista.nombre, detalle: Formato.canciones(lista.canciones.count), canciones: lista.canciones, contexto: "externo") {
                                Mosaico(rutas: Array(lista.canciones.compactMap(\.portadaUrl).prefix(4)), radio: 12)
                            } extra: { BotonDescargarLista(canciones: lista.canciones) }
                            ListaCanciones(canciones: lista.canciones, contexto: "externo")
                        }
                    }
                } label: {
                    Label(lista.nombre + " · " + String(lista.canciones.count), systemImage: "music.note.list")
                }
            }.onDelete { indices in
                listas.remove(atOffsets: indices)
                if let d = try? JSONEncoder().encode(listas) { CopiaLocal.guardar(d, en: archivo) }
            }
        } footer: { Text("Estas listas se guardan en este iPhone sin descargar el audio.") }
        .task(id: archivo) {
            listas = []
            if let archivo, let d = try? Data(contentsOf: archivo), let guardadas = try? JSONDecoder().decode([ListaSpotifyLocal].self, from: d) { listas = guardadas }
        }
        .sheet(isPresented: $abrir) {
            ImportarSpotify { nueva in
                guard let archivo else { throw URLError(.cannotCreateFile) }
                let resultado = [nueva] + listas.filter { $0.id != nueva.id }
                try JSONEncoder().encode(resultado).write(to: archivo, options: .atomic)
                listas = resultado
            }
        }
    }
}

private struct ImportarSpotify: View {
    struct TemaSpotify {
        var titulo: String
        var artista: String
        var segundos: Double?
    }
    var guardar: (ListaSpotifyLocal) throws -> Void
    @Environment(\.dismiss) private var cerrar
    @State private var enlace = ""
    @State private var estado = ""
    @State private var tarea: Task<Void, Never>?
    @State private var archivo = false
    @State private var resultado: ListaSpotifyLocal?
    @State private var omitidas: [String] = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://open.spotify.com/…", text: $enlace)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    Button("Buscar coincidencias") { empezar(nil) }.disabled(enlace.isEmpty)
                    Button("Abrir archivo JSON de Spotify") { archivo = true }
                } footer: {
                    Text("Usa un enlace público de playlist, álbum, canción o artista. Solo se ven los temas que Spotify muestra en su reproductor. También puedes elegir el JSON de tu biblioteca o tus playlists. Las canciones se buscan por título y artista en internet.")
                }.disabled(tarea != nil)
                if !estado.isEmpty { Text(estado) }
                if let tarea {
                    ProgressView()
                    Button("Cancelar búsqueda") { tarea.cancel() }
                }
                if let resultado {
                    Button("Guardar \(resultado.canciones.count) en Biblioteca") {
                        do { try guardar(resultado); cerrar() } catch { estado = error.localizedDescription }
                    }
                    ForEach(resultado.canciones) { c in Text(c.nombre + " · " + c.artista) }
                }
                if !omitidas.isEmpty {
                    Section("Sin coincidencia o repetidas") {
                        ForEach(omitidas.indices, id: \.self) { Text(omitidas[$0]) }
                    }
                }
            }
            .navigationTitle("Importar de Spotify")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cerrar") { cerrar() } }
            .fileImporter(isPresented: $archivo, allowedContentTypes: [.json]) { r in
                if let u = try? r.get() { empezar(u) }
            }
        }.onDisappear { tarea?.cancel() }
    }

    private func empezar(_ fichero: URL?) {
        guard tarea == nil else { return }
        resultado = nil
        omitidas = []
        estado = "Leyendo canciones…"
        tarea = Task { @MainActor in
            defer { tarea = nil }
            do {
                let (nombre, temas) = try await Self.leer(enlace, fichero)
                guard !temas.isEmpty else { throw URLError(.cannotParseResponse) }
                var canciones: [Cancion] = []
                var vistos = Set<Int>()
                let locales = GenerosLocales.pistas
                for (i, t) in temas.enumerated() {
                    try Task.checkCancellation()
                    estado = "Buscando \(i+1) de \(temas.count) · \(t.titulo)"
                    let coincide: (Cancion) -> Bool = { CoincidenciaMusical.coincide($0, t.titulo, t.artista, t.segundos) }
                    var c = locales.first { $0.ytId != nil && coincide($0) }
                    if c == nil, BusquedaDirecta.actual.disponible,
                       let p = try? await BusquedaDirecta.buscar(t.titulo + " " + t.artista) {
                        c = BusquedaDirecta.comoBusqueda(p.canciones)?.canciones.first(where: coincide)
                    }
                    if let c, vistos.insert(c.id).inserted { canciones.append(c) }
                    else { omitidas.append(t.titulo + " · " + t.artista) }
                }
                try Task.checkCancellation()
                estado = "\(canciones.count) de \(temas.count) canciones disponibles · \(nombre)"
                if !canciones.isEmpty {
                    let clave = CopiaLocal.huella(nombre + canciones.map { String($0.id) }.joined(separator: ","))
                    resultado = ListaSpotifyLocal(id: clave, nombre: nombre, canciones: canciones)
                }
            } catch {
                estado = Task.isCancelled ? "Búsqueda cancelada" : "No se pudo leer la lista. Verifica el enlace público o el archivo JSON."
            }
        }
    }

    nonisolated static func leer(_ texto: String, _ fichero: URL?) async throws -> (String, [TemaSpotify]) {
        typealias Objeto = [String:Any]
        if let fichero {
            let permiso = fichero.startAccessingSecurityScopedResource()
            defer { if permiso { fichero.stopAccessingSecurityScopedResource() } }
            let raiz = try JSONSerialization.jsonObject(with: Data(contentsOf: fichero)) as? Objeto ?? [:]
            let listas = raiz["playlists"] as? [Objeto] ?? []
            let filas = listas.flatMap { $0["items"] as? [Objeto] ?? [] }.compactMap { $0["track"] as? Objeto }
            let pistas = (raiz["tracks"] as? [Objeto] ?? []) + filas
            let nombre = listas.count == 1 ? listas.first?["name"] as? String : nil
            return (nombre ?? "Spotify · Mi colección", pistas.compactMap { t in
                guard let titulo = (t["trackName"] ?? t["track"]) as? String, let autor = (t["artistName"] ?? t["artist"]) as? String else { return nil }
                return TemaSpotify(titulo: titulo, artista: autor)
            })
        }
        guard let u = URL(string: texto.trimmingCharacters(in: .whitespacesAndNewlines)), u.host?.lowercased() == "open.spotify.com",
              let tipo = u.pathComponents.dropLast().last, ["playlist","album","artist","track"].contains(tipo),
              u.lastPathComponent.range(of: "^[a-zA-Z0-9]{22}$", options: .regularExpression) != nil,
              let url = URL(string: "https://open.spotify.com/embed/\(tipo)/\(u.lastPathComponent)") else { throw URLError(.badURL) }
        let (d, _) = try await URLSession.shared.data(from: url)
        let html = String(decoding: d, as: UTF8.self)
        guard let marca = html.range(of: "id=\"__NEXT_DATA__\""),
              let a = html[marca.upperBound...].firstIndex(of: ">"),
              let b = html[a...].range(of: "</script>") else { throw URLError(.cannotParseResponse) }
        var obj = try JSONSerialization.jsonObject(with: Data(html[html.index(after:a)..<b.lowerBound].utf8)) as? Objeto ?? [:]
        for k in ["props","pageProps","state","data","entity"] { obj = obj[k] as? Objeto ?? [:] }
        let filas = tipo == "track" ? [obj] : (obj["trackList"] as? [Objeto] ?? [])
        return (obj["title"] as? String ?? "Spotify", filas.compactMap { t in
            let autor = (t["artists"] as? [Objeto])?.first?["name"] as? String
            guard let titulo = (t["title"] ?? t["name"]) as? String, let artista = autor ?? (t["subtitle"] as? String), !artista.isEmpty else { return nil }
            return TemaSpotify(titulo: titulo, artista: artista, segundos: (t["duration"] as? Double).map { $0 / 1000 })
        })
    }
}
