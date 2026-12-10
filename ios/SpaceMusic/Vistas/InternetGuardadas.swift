import SwiftUI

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
