import SwiftUI

// MARK: - Canciones

/// Fila de una canción. Al tocarla suena la lista desde esa canción.
struct FilaCancion: View {
    let cancion: Cancion
    var numero: Int? = nil
    var mostrarPortada = true
    var detalle: String? = nil
    /// Con el Mix de una playlist: BPM, tonalidad y duración a la derecha.
    var mezcla: DatosMezcla? = nil
    var accion: () -> Void

    @State private var reproductor = Reproductor.compartido
    @State private var descargas = Descargas.compartido
    @State private var ediciones = CancionesEditadas.compartidas

    var body: some View {
        let cancion = ediciones.actual(self.cancion)
        let esActual = reproductor.actual?.id == cancion.id
        HStack(spacing: 4) {
        Button(action: accion) {
            HStack(spacing: 12) {
                if let numero {
                    ZStack {
                        if esActual {
                            Image(systemName: reproductor.sonando ? "waveform" : "pause.fill")
                                .symbolEffect(.variableColor.iterative, isActive: reproductor.sonando)
                                .foregroundStyle(Tema.celeste)
                        } else {
                            Text("\(numero)").foregroundStyle(Tema.secundario)
                        }
                    }
                    .font(.subheadline.monospacedDigit())
                    .frame(width: 26)
                }
                if mostrarPortada {
                    Portada(ruta: cancion.portadaUrl, tamano: 48, radio: 6)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if esActual && numero == nil {
                            Circle().fill(Tema.celeste).frame(width: 6, height: 6)
                        }
                        Text(cancion.nombre)
                            .font(.body.weight(.medium))
                            .foregroundStyle(esActual ? Tema.celeste : Tema.texto)
                            .lineLimit(1)
                        if cancion.letraSincronizada, mezcla == nil {
                            // Igual que la etiqueta "LRC" de la web: tiene letra sincronizada.
                            Text("LRC")
                                .font(.system(size: 9, weight: .heavy))
                                .foregroundStyle(Tema.secundario)
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Tema.secundario.opacity(0.6)))
                                .fixedSize()
                                .accessibilityLabel("Letra sincronizada")
                        }
                    }
                    HStack(spacing: 4) {
                        if let p = descargas.enCurso[cancion.id], !descargas.descargada(cancion.id) {
                            ProgressView(value: p).progressViewStyle(.circular).controlSize(.mini)
                            Text(p == 0 ? "En espera" : p.formatted(.percent.precision(.fractionLength(0)))).font(.caption2)
                        } else if descargas.descargada(cancion.id) {
                            Image(systemName: "arrow.down.circle.fill").font(.caption2).foregroundStyle(Tema.celeste)
                        }
                        Text(detalle ?? cancion.artista).font(.subheadline).foregroundStyle(Tema.secundario).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let mezcla { mezcla }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        MenuCancion(cancion: cancion) {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(Tema.secundario)
                .frame(width: 36, height: 44)
                .contentShape(Rectangle())
        }
        }
        .contextMenu { OpcionesCancion(cancion: cancion) }
    }
}

/// Botón "…" con las opciones de una canción.
struct MenuCancion<Etiqueta: View>: View {
    let cancion: Cancion
    @ViewBuilder var etiqueta: () -> Etiqueta

    var body: some View {
        Menu { OpcionesCancion(cancion: cancion) } label: { etiqueta() }
    }
}

/// Las mismas opciones que en la web: favorito, cola, playlist, radio, enviar, ir al álbum/artista, descargar.
struct OpcionesCancion: View {
    let cancion: Cancion
    @State private var biblioteca = Biblioteca.compartida
    @State private var descargas = Descargas.compartido
    @State private var hojas = Hojas.compartidas

    var body: some View {
        Button { biblioteca.alternarFavorito(cancion) } label: {
            Label(biblioteca.esFavorita(cancion.id) ? "Quitar de Me gusta" : "Me gusta", systemImage: biblioteca.esFavorita(cancion.id) ? "heart.fill" : "heart")
        }
        Button { hojas.agregarAPlaylist = [cancion] } label: { Label("Agregar a playlist", systemImage: "text.badge.plus") }
        Menu {
            Button { Reproductor.compartido.agregarSiguiente(cancion); Avisos.compartido.mostrar("Sonará a continuación") } label: {
                Label("Reproducir a continuación", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            Button { Reproductor.compartido.agregarAlFinal([cancion]); Avisos.compartido.mostrar("Agregada a la cola") } label: { Label("Agregar a la cola", systemImage: "text.append") }
            Button { Reproductor.compartido.reproducirSuelta(cancion, contexto: "radio") } label: { Label("Iniciar radio", systemImage: "dot.radiowaves.left.and.right") }
        } label: { Label("Cola y radio", systemImage: "music.note.list") }
        Menu {
            Button { hojas.enviarCancion = cancion } label: { Label("Enviar a un amigo", systemImage: "paperplane") }
            Button { hojas.dedicar = cancion } label: { Label("Dedicar esta canción", systemImage: "heart.text.square") }
            if let url = API.url("/#/album/\(API.segmento(cancion.album))") {
                ShareLink(item: url, subject: Text(cancion.nombre), message: Text("\(cancion.nombre) · \(cancion.artista)")) { Label("Compartir enlace", systemImage: "square.and.arrow.up") }
            }
        } label: { Label("Compartir", systemImage: "square.and.arrow.up") }
        Button { hojas.parte = cancion } label: {
            Label(Fragmentos.compartidos.de(cancion.id) == nil ? "Escuchar solo una parte" : "Cambiar la parte que suena", systemImage: "scissors")
        }
        Menu {
            if descargas.descargada(cancion.id) {
                Button(role: .destructive) { descargas.borrar(cancion) } label: { Label("Quitar descarga", systemImage: "trash") }
            } else {
                Button { descargas.descargar([cancion]) } label: { Label("Descargar", systemImage: "arrow.down.circle") }
            }
            Button { Navegacion.compartida.ir(.artista(cancion.artista)) } label: { Label("Ver artista", systemImage: "music.mic") }
            if !["single", "sencillo", ""].contains(cancion.album.lowercased()) {
                Button { Navegacion.compartida.ir(.album(cancion.album)) } label: { Label("Ver álbum", systemImage: "square.stack") }
            }
            Divider()
            Button { hojas.reportar = cancion } label: { Label("Reportar un problema", systemImage: "flag") }
            if Sesion.compartida.puedeEditar {
                Button { hojas.editarCancion = cancion } label: { Label("Editar canción, portada y letra", systemImage: "square.and.pencil") }
            }
        } label: { Label("Más acciones", systemImage: "slider.horizontal.3") }
    }
}

/// Hojas que se abren desde cualquier menú de canción.
@MainActor
@Observable
final class Hojas {
    static let compartidas = Hojas()
    var agregarAPlaylist: [Cancion]?
    var enviarCancion: Cancion?
    var editarCancion: Cancion?
    var dedicar: Cancion?
    var reportar: Cancion?
    /// «Escuchar solo una parte» de una canción.
    var parte: Cancion?
    /// Elegir gustos (la primera vez, al crear la cuenta).
    var gustos: Bool = false
    var gustosInicial = false
}

extension View {
    /// Conecta las hojas globales (agregar a playlist, enviar a un amigo) a una pantalla raíz.
    func hojasGlobales(activas: Bool = true) -> some View { modifier(HojasGlobales(activas: activas)) }
}

private struct HojasGlobales: ViewModifier {
    /// Solo una pantalla a la vez muestra las hojas (la app o el reproductor abierto).
    let activas: Bool
    @State private var hojas = Hojas.compartidas

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(get: { activas && hojas.agregarAPlaylist != nil }, set: { if !$0 { hojas.agregarAPlaylist = nil } })) {
                AgregarAPlaylistHoja(canciones: hojas.agregarAPlaylist ?? [])
            }
            .sheet(isPresented: Binding(get: { activas && hojas.enviarCancion != nil }, set: { if !$0 { hojas.enviarCancion = nil } })) {
                if let c = hojas.enviarCancion { EnviarCancionHoja(cancion: c) }
            }
            .sheet(isPresented: Binding(get: { activas && hojas.editarCancion != nil }, set: { if !$0 { hojas.editarCancion = nil } })) {
                if let c = hojas.editarCancion { EditarCancionHoja(cancion: c) }
            }
            .sheet(isPresented: Binding(get: { activas && hojas.dedicar != nil }, set: { if !$0 { hojas.dedicar = nil } })) {
                if let c = hojas.dedicar { DedicarHoja(cancion: c) }
            }
            .sheet(isPresented: Binding(get: { activas && hojas.reportar != nil }, set: { if !$0 { hojas.reportar = nil } })) {
                if let c = hojas.reportar { ReportarHoja(cancion: c) }
            }
            .sheet(isPresented: Binding(get: { activas && hojas.parte != nil }, set: { if !$0 { hojas.parte = nil } })) {
                if let c = hojas.parte { ParteCancionHoja(cancion: c) }
            }
            .sheet(isPresented: Binding(get: { activas && hojas.gustos }, set: { if !$0 { hojas.gustos = false } })) {
                GustosHoja(inicial: hojas.gustosInicial)
            }
    }
}

// MARK: - Tarjetas

struct TarjetaAlbum: View {
    let album: Album
    var ancho: CGFloat = P.ancho(150)
    @Environment(\.escalaTarjeta) private var escalaTarjeta
    var body: some View {
        NavigationLink(value: album.destino) {
            VStack(alignment: .leading, spacing: 6) {
                Portada(ruta: album.portadaUrl, tamano: (ancho * escalaTarjeta), radio: 10, icono: "square.stack")
                Text(album.nombre).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text([album.artista, album.anio.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
            }
            .frame(width: (ancho * escalaTarjeta), alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}

struct TarjetaArtista: View {
    let artista: Artista
    var ancho: CGFloat = P.ancho(120)
    @Environment(\.escalaTarjeta) private var escalaTarjeta
    var body: some View {
        NavigationLink(value: artista.destino) {
            VStack(spacing: 8) {
                ImagenRemota(ruta: artista.portadaUrl, icono: "music.mic", redonda: !P.artistasCuadradas)
                    .frame(width: (ancho * escalaTarjeta), height: (ancho * escalaTarjeta))
                    .clipShape(RoundedRectangle(cornerRadius: P.artistasCuadradas ? (P.radioPortadas ?? 10) : (ancho * escalaTarjeta) / 2, style: .continuous))
                Text(artista.nombre).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("Artista").font(.caption).foregroundStyle(Tema.secundario)
            }
            .frame(width: (ancho * escalaTarjeta))
        }
        .buttonStyle(.plain)
    }
}

struct TarjetaPlaylist: View {
    let playlist: Playlist
    var ancho: CGFloat = 150
    @Environment(\.escalaTarjeta) private var escalaTarjeta
    var body: some View {
        NavigationLink(value: Destino.playlist(playlist.id)) {
            VStack(alignment: .leading, spacing: 6) {
                PortadaPlaylist(playlist: playlist).frame(width: (ancho * escalaTarjeta), height: (ancho * escalaTarjeta))
                Text(playlist.nombre).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(playlist.propia ? Formato.canciones(playlist.cancionesCount) : "De \(playlist.autor ?? "alguien")")
                    .font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
            }
            .frame(width: (ancho * escalaTarjeta), alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}

struct PortadaPlaylist: View {
    let playlist: Playlist
    var radio: CGFloat = 10
    var body: some View {
        if let p = playlist.portadaUrl, !p.isEmpty {
            Portada(ruta: p, radio: radio, icono: "music.note.list")
        } else {
            Mosaico(rutas: playlist.portadas, radio: radio)
        }
    }
}

struct TarjetaMix: View {
    let mix: Mix
    var ancho: CGFloat = P.ancho(150)
    @Environment(\.escalaTarjeta) private var escalaTarjeta
    var body: some View {
        NavigationLink(value: Destino.mix(id: mix.id, titulo: mix.titulo)) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    Mosaico(rutas: mix.portadas, radio: 10)
                    LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Text(mix.titulo).font(.headline).foregroundStyle(.white).lineLimit(2).padding(10)
                }
                .frame(width: (ancho * escalaTarjeta), height: (ancho * escalaTarjeta))
                Text(mix.subtitulo ?? mix.artistas.joined(separator: ", "))
                    .font(.caption).foregroundStyle(Tema.secundario).lineLimit(2)
            }
            .frame(width: (ancho * escalaTarjeta), alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}

/// Tarjeta de género como en la web (`.genre`): color propio que se funde con el negro, nombre arriba
/// y la portada pequeña girada en la esquina. El texto nunca queda debajo de la imagen ni fuera de la tarjeta.
struct TarjetaGenero: View {
    let genero: Genero
    @ScaledMetric(relativeTo: .headline) private var alto: CGFloat = 92

    var body: some View {
        let color = Tema.colorGenero(genero.nombre)
        NavigationLink(value: Destino.genero(genero.nombre)) {
            VStack(alignment: .leading, spacing: 4) {
                Text(genero.nombre)
                    .font(.system(.headline, design: .rounded).weight(.heavy))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 12).padding(.top, 12).padding(.trailing, 58)
            .frame(maxWidth: .infinity, minHeight: alto, alignment: .topLeading)
            .background {
                LinearGradient(colors: [Color(red: color.0, green: color.1, blue: color.2), Color(red: color.0 * 0.45, green: color.1 * 0.45, blue: color.2 * 0.45)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .overlay(alignment: .bottomTrailing) {
                if let ruta = genero.portadaUrl, !ruta.isEmpty {
                    Portada(ruta: ruta, tamano: 70, radio: 6)
                        .shadow(color: .black.opacity(0.4), radius: 9, y: 6)
                        .rotationEffect(.degrees(24))
                        .offset(x: 14, y: 8)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(genero.nombre), \(Formato.canciones(genero.totalCanciones))")
    }
}

/// Tarjeta pequeña de canción para carruseles (toca para reproducir).
struct TarjetaCancion: View {
    let cancion: Cancion
    let lista: [Cancion]
    var contexto = "inicio"
    var ancho: CGFloat = P.ancho(150)
    @Environment(\.escalaTarjeta) private var escalaTarjeta
    var body: some View {
        Button {
            Reproductor.compartido.reproducirSuelta(cancion, contexto: contexto)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Portada(ruta: cancion.portadaUrl, tamano: (ancho * escalaTarjeta), radio: 10)
                Text(cancion.nombre).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(cancion.artista).font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
            }
            .frame(width: (ancho * escalaTarjeta), alignment: .leading)
        }
        .buttonStyle(.plain)
        .contextMenu { OpcionesCancion(cancion: cancion) }
    }
}

/// Tamaño de las tarjetas (1 = normal): lo cambian las filas en cuadrícula o en tarjetas grandes.
private struct EscalaTarjetaClave: EnvironmentKey { static let defaultValue: CGFloat = 1 }
/// Cómo se ven las filas (Personalizar → Filas de Inicio): carrusel, cuadricula o grandes. Solo lo pone Inicio.
private struct VistaFilasClave: EnvironmentKey { static let defaultValue = "carrusel" }
extension EnvironmentValues {
    var escalaTarjeta: CGFloat { get { self[EscalaTarjetaClave.self] } set { self[EscalaTarjetaClave.self] = newValue } }
    var vistaFilas: String { get { self[VistaFilasClave.self] } set { self[VistaFilasClave.self] = newValue } }
}

/// Sección con título y fila horizontal.
struct Carrusel<Contenido: View>: View {
    let titulo: String
    var destino: Destino? = nil
    @ViewBuilder var contenido: () -> Contenido
    @Environment(\.vistaFilas) private var vista

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(titulo).titulo()
                Spacer()
                if let destino {
                    NavigationLink(value: destino) {
                        Text("Ver todo").font(.subheadline.weight(.semibold)).foregroundStyle(Tema.secundario)
                    }
                }
            }
            .padding(.horizontal)
            if vista == "cuadricula" {
                // Tres por fila: cada tarjeta se achica para caber
                let celda = (UIScreen.main.bounds.width - 32 - 20) / 3
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3), spacing: 14) { contenido() }
                    .environment(\.escalaTarjeta, celda / P.ancho(150))
                    .padding(.horizontal)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) { contenido() }
                        .padding(.horizontal)
                }
                .environment(\.escalaTarjeta, vista == "grandes" ? 1.65 : 1)
            }
        }
    }
}

struct FilaPersona: View {
    let persona: PerfilMini
    var detalle: String? = nil
    var body: some View {
        NavigationLink(value: Destino.perfil(persona.username)) {
            HStack(spacing: 12) {
                Avatar(ruta: persona.fotoPerfil, nombre: persona.nombre, tamano: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(persona.nombre).font(.body.weight(.medium)).foregroundStyle(Tema.texto)
                    Text(detalle ?? "@\(persona.username)" + (persona.amigos ? " · Amigos" : ""))
                        .font(.subheadline).foregroundStyle(Tema.secundario)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Tema.secundario)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Orden para ver una lista (no cambia el orden guardado).
enum OrdenLista: String, CaseIterable {
    case original = "Orden de la lista", titulo = "Título", artista = "Artista", album = "Álbum"

    func aplicar(_ cs: [Cancion]) -> [Cancion] {
        switch self {
        case .original: return cs
        case .titulo: return cs.sorted { $0.nombre.localizedStandardCompare($1.nombre) == .orderedAscending }
        case .artista: return cs.sorted { $0.artista.localizedStandardCompare($1.artista) == .orderedAscending }
        case .album: return cs.sorted { $0.album.localizedStandardCompare($1.album) == .orderedAscending }
        }
    }
}

/// Encabezado de playlist, Me gusta, mix o género: portada de borde a borde que se funde con el fondo,
/// textos centrados y tres botones (aleatorio, Reproducir y descargar). La pantalla debe ignorar el margen de arriba.
struct Encabezado<Arte: View, Extra: View>: View {
    let titulo: String
    var subtitulo: String? = nil
    var detalle: String? = nil
    let canciones: [Cancion]
    let contexto: String
    /// false cuando la pantalla ya trae su propio menú «…» (playlist): así hay un solo menú.
    var conMenu = true
    var orden: Binding<OrdenLista>? = nil
    /// Buscador oculto de la lista: al buscar, la portada y los botones se recogen.
    var buscador: BuscadorLista? = nil
    @ViewBuilder var arte: () -> Arte
    /// Botones propios de la pantalla, en una segunda fila.
    @ViewBuilder var extra: () -> Extra

    private var esMeGusta: Bool { contexto == "favoritos" }

    var body: some View {
        VStack(spacing: 0) {
            if buscador?.buscando == true {
                Color.clear.frame(height: BuscadorLista.altoArriba)
            } else {
                arte()
                    .frame(maxWidth: .infinity)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.66), .init(color: .black.opacity(0.35), location: 0.86),
                                                 .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    .accessibilityHidden(true)
                VStack(spacing: 4) {
                    Text(titulo).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                        .shadow(color: Tema.dinamico(.black.opacity(0.4), .clear), radius: 6)
                    if let subtitulo, !subtitulo.isEmpty { Text(subtitulo).font(.title3).foregroundStyle(Color.tinta.opacity(0.9)) }
                    if let detalle {
                        Text(detalle).font(.footnote.weight(.semibold)).foregroundStyle(Color.tinta.opacity(0.65)).multilineTextAlignment(.center)
                    }
                    HStack(spacing: 16) {
                        Button {
                            Reproductor.compartido.reproducir(canciones, contexto: contexto, mezclar: true)
                        } label: {
                            Image(systemName: "shuffle").font(.title3.weight(.semibold)).frame(width: 56, height: 56)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .accessibilityLabel("Aleatorio")
                        .disabled(canciones.isEmpty)
                        Button {
                            Reproductor.compartido.reproducir(canciones, contexto: contexto)
                        } label: {
                            Label("Reproducir", systemImage: "play.fill").font(.title3.weight(.semibold)).foregroundStyle(Tema.sobreTinta)
                                .lineLimit(1).fixedSize()
                                .padding(.horizontal, 32).frame(height: 56).background(Color.tinta, in: Capsule())
                        }
                        .disabled(canciones.isEmpty)
                        BotonDescarga(canciones: canciones, favoritos: esMeGusta)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 14)
                    EstadoDescarga(canciones: canciones, favoritos: esMeGusta).padding(.top, 8)
                    if Extra.self != EmptyView.self {
                        HStack(spacing: 10) { extra() }.padding(.top, 12)
                    }
                }
                .foregroundStyle(Color.tinta)
                .padding(.horizontal, 20)
                .padding(.top, -72)
            }
        }
        .background(alignment: .top) { if buscador != nil { SensorTiron() } }
        .toolbar {
            if conMenu {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        OpcionesLista(canciones: canciones, orden: orden, esMeGusta: esMeGusta)
                    } label: { Image(systemName: "ellipsis") }
                    .disabled(canciones.isEmpty)
                    .accessibilityLabel("Opciones de la lista")
                }
            }
        }
    }
}

/// Acciones para todas las canciones de una lista (van dentro del único menú «…» de cada pantalla).
struct OpcionesLista: View {
    let canciones: [Cancion]
    var orden: Binding<OrdenLista>? = nil
    var esMeGusta = false

    var body: some View {
        Section {
            Button { Descargas.compartido.descargar(canciones) } label: { Label("Descargar", systemImage: "arrow.down.circle") }
            if !esMeGusta {
                Button { Task { await Biblioteca.compartida.agregarFavoritos(canciones) } } label: {
                    Label("Agregar todas a Me gusta", systemImage: "heart")
                }
            }
            Button { Hojas.compartidas.agregarAPlaylist = canciones } label: {
                Label("Agregar a una playlist", systemImage: "text.badge.plus")
            }
        }
        if let orden {
            Picker(selection: orden) {
                ForEach(OrdenLista.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            } label: { Label("Ordenar por", systemImage: "arrow.up.arrow.down") }
            .pickerStyle(.menu)
        }
        Section {
            Button { Reproductor.compartido.agregarSiguiente(canciones) } label: {
                Label("Poner a continuación", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            Button { Reproductor.compartido.agregarAlFinal(canciones) } label: {
                Label("Poner después", systemImage: "text.line.last.and.arrowtriangle.forward")
            }
        }
    }
}

extension View {
    /// Fila de una lista: línea fina debajo y, en el margen, un corazón pequeño si la canción está en Me gusta.
    func filaDeLista(_ c: Cancion, margen: CGFloat = 60, linea: Bool = true) -> some View {
        overlay(alignment: .bottom) {
            if linea { Rectangle().fill(Tema.linea).frame(height: 0.5).padding(.leading, margen).offset(y: 5) }
        }
        .overlay(alignment: .leading) { MarcaMeGusta(id: c.id).offset(x: -12) }
    }
}

private struct MarcaMeGusta: View {
    let id: Int
    @State private var biblioteca = Biblioteca.compartida
    var body: some View {
        if biblioteca.esFavorita(id) {
            Image(systemName: "heart.fill").font(.system(size: 7)).foregroundStyle(Tema.secundario).accessibilityLabel("En Me gusta")
        }
    }
}

/// Lista de canciones dentro de una pantalla con scroll.
struct ListaCanciones: View {
    let canciones: [Cancion]
    let contexto: String
    var numerada = false
    var mostrarPortada = true
    /// Si es false, al tocar una canción suena sola y sigue la radio.
    var enOrden = true
    /// Buscador oculto de la pantalla, o el texto del buscador del sistema.
    var buscador: BuscadorLista? = nil
    var filtro = ""

    private var consulta: String { buscador?.consulta ?? filtro.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var visibles: [(offset: Int, element: Cancion)] {
        let q = consulta
        return Array(canciones.enumerated()).filter { fila in
            BuscadorLista.pasa(q, fila.element.nombre + " " + fila.element.artista + " " + fila.element.album)
        }
    }

    var body: some View {
        LazyVStack(spacing: 10) {
            if visibles.isEmpty, !consulta.isEmpty { Text("Sin coincidencias en esta lista").foregroundStyle(Tema.secundario) }
            ForEach(visibles, id: \.element.id) { i, c in
                FilaCancion(cancion: c, numero: numerada ? (c.numeroPista ?? i + 1) : nil, mostrarPortada: mostrarPortada) {
                    if enOrden {
                        Reproductor.compartido.reproducir(canciones, desde: i, contexto: contexto)
                    } else {
                        Reproductor.compartido.reproducirSuelta(c, contexto: contexto)
                    }
                }
                .filaDeLista(c, margen: mostrarPortada ? 60 : 38)
            }
        }
        .padding(.horizontal)
    }
}

/// Botón para descargar una lista entera.
struct BotonDescargarLista: View {
    let canciones: [Cancion]
    @State private var descargas = Descargas.compartido

    var body: some View {
        let todas = !canciones.isEmpty && canciones.allSatisfy { descargas.descargada($0.id) }
        let bajando = canciones.contains { descargas.enCurso[$0.id] != nil }
        Button {
            if !todas {
                descargas.descargar(canciones)
                Avisos.compartido.mostrar("Descargando \(Formato.canciones(canciones.count))")
            }
        } label: {
            Group {
                if bajando { ProgressView() } else {
                    Image(systemName: todas ? "arrow.down.circle.fill" : "arrow.down.circle")
                        .foregroundStyle(todas ? Tema.celeste : Tema.texto)
                }
            }
            .font(.title2)
            .frame(width: 40, height: 40)
        }
        .buttonStyle(.plain)
        .disabled(canciones.isEmpty)
    }
}
