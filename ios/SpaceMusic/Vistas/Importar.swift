import SwiftUI
import UniformTypeIdentifiers

// MARK: - Plataformas

/// De dónde se trae la música. Los íconos son genéricos (no se usan logos de otras marcas).
enum PlataformaImportar: String, CaseIterable, Identifiable, Codable {
    case spotify, youtube, deezer, apple, archivo, texto
    var id: String { rawValue }

    var nombre: String {
        switch self {
        case .spotify: return "Spotify"
        case .youtube: return "YouTube Music"
        case .deezer: return "Deezer"
        case .apple: return "Apple Music"
        case .archivo: return "Archivo"
        case .texto: return "Lista escrita"
        }
    }

    var icono: String {
        switch self {
        case .spotify: return "dot.radiowaves.right"
        case .youtube: return "play.rectangle.fill"
        case .deezer: return "waveform"
        case .apple: return "music.note"
        case .archivo: return "doc.text"
        case .texto: return "text.alignleft"
        }
    }

    var detalle: String {
        switch self {
        case .spotify: return "Playlist, álbum, canción o artista"
        case .youtube: return "Playlist, álbum o artista"
        case .deezer: return "Playlist, álbum, canción o artista"
        case .apple: return "Playlist o álbum público"
        case .archivo: return "JSON de Spotify, CSV o TXT"
        case .texto: return "Pega «Artista - Canción»"
        }
    }

    var ejemplo: String {
        switch self {
        case .spotify: return "https://open.spotify.com/playlist/…"
        case .youtube: return "https://music.youtube.com/playlist?list=…"
        case .deezer: return "https://www.deezer.com/playlist/…"
        case .apple: return "https://music.apple.com/…/playlist/…"
        default: return "Pega un enlace"
        }
    }

    var usaEnlace: Bool { [.spotify, .youtube, .deezer, .apple].contains(self) }

    /// Reconoce la plataforma por el enlace pegado.
    static func detectar(_ texto: String) -> PlataformaImportar? {
        guard let host = URL(string: texto.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased() else { return nil }
        if host.contains("spotify") { return .spotify }
        if host.contains("youtube") || host.contains("youtu.be") { return .youtube }
        if host.contains("deezer") || host.contains("dzr.page.link") { return .deezer }
        if host.contains("music.apple.com") || host.contains("itunes.apple.com") { return .apple }
        return nil
    }
}

// MARK: - Listas importadas (guardadas en el iPhone, sin audio)

struct ListaImportada: Codable, Identifiable, Hashable {
    let id: String
    var nombre: String
    var canciones: [Cancion]
    /// Opcionales: las listas de la 1.144 no los tienen.
    var plataforma: PlataformaImportar?
    var fecha: Date?
    var total: Int?
}

@MainActor
@Observable
final class Importaciones {
    static let compartidas = Importaciones()
    private(set) var listas: [ListaImportada] = []
    @ObservationIgnored private var cargadaPara: URL?
    /// Mismo archivo que la 1.144: las listas que ya importaste siguen ahí.
    private var archivo: URL? { CopiaLocal.archivo("spotify-local-1") }

    func cargar() {
        guard let archivo, cargadaPara != archivo else { return }
        cargadaPara = archivo
        if let d = CopiaLocal.leer(archivo), let l = try? JSONDecoder().decode([ListaImportada].self, from: d) { listas = l } else { listas = [] }
    }

    func guardar(_ nueva: ListaImportada) {
        cargar()
        listas = [nueva] + listas.filter { $0.id != nueva.id }
        escribir()
    }

    func quitar(_ id: String) { listas.removeAll { $0.id == id }; escribir() }

    func renombrar(_ id: String, _ nombre: String) {
        guard let i = listas.firstIndex(where: { $0.id == id }), !nombre.isEmpty else { return }
        listas[i].nombre = nombre
        escribir()
    }

    private func escribir() {
        if let d = try? JSONEncoder().encode(listas) { CopiaLocal.guardar(d, en: archivo) }
    }
}

// MARK: - Sección en la biblioteca

/// Contenido del apartado «Importadas»: el botón para traer música y tus listas importadas.
struct SeccionImportadas: View {
    @State private var importaciones = Importaciones.compartidas
    @State private var abrir = false
    @State private var renombrando: ListaImportada?
    @State private var nombre = ""

    var body: some View {
        Section {
            Button { abrir = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "square.and.arrow.down.on.square").font(.title3.weight(.semibold)).foregroundStyle(Tema.sobreTinta)
                        .frame(width: 56, height: 56).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.tinta))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Importar música").font(.body.weight(.semibold))
                        Text("Spotify, YouTube Music, Deezer, Apple Music o un archivo").font(.caption).foregroundStyle(Tema.secundario).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Tema.secundario)
                }
            }
            .buttonStyle(.plain)
            ForEach(importaciones.listas) { lista in
                NavigationLink(value: Destino.importada(lista.id)) { FilaListaImportada(lista: lista) }
                    .contextMenu {
                        Button { Reproductor.compartido.reproducir(lista.canciones, contexto: "externo") } label: { Label("Reproducir", systemImage: "play.fill") }
                        Button { nombre = lista.nombre; renombrando = lista } label: { Label("Cambiar nombre", systemImage: "pencil") }
                        Button { Descargas.compartido.descargar(lista.canciones) } label: { Label("Descargar en el iPhone", systemImage: "arrow.down.circle") }
                        Button(role: .destructive) { importaciones.quitar(lista.id) } label: { Label("Quitar", systemImage: "trash") }
                    }
            }
            .onDelete { i in i.map { importaciones.listas[$0].id }.forEach(importaciones.quitar) }
        } footer: {
            Text("Las listas se guardan en este iPhone. El audio solo se descarga si tú lo pides.")
        }
        .onAppear { importaciones.cargar() }
        .sheet(isPresented: $abrir) { CentroImportar() }
        .alert("Cambiar nombre", isPresented: Binding(get: { renombrando != nil }, set: { if !$0 { renombrando = nil } })) {
            TextField("Nombre", text: $nombre)
            Button("Guardar") { if let r = renombrando { importaciones.renombrar(r.id, nombre.trimmingCharacters(in: .whitespaces)) } }
            Button("Cancelar", role: .cancel) {}
        }
    }
}

private struct FilaListaImportada: View {
    let lista: ListaImportada
    var body: some View {
        HStack(spacing: 12) {
            Mosaico(rutas: Array(lista.canciones.compactMap(\.portadaUrl).prefix(4)), radio: 8).frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(lista.nombre).font(.body).lineLimit(1)
                HStack(spacing: 5) {
                    Image(systemName: (lista.plataforma ?? .spotify).icono).font(.caption2)
                    Text(detalle).lineLimit(1)
                }
                .font(.caption).foregroundStyle(Tema.secundario)
            }
        }
    }
    private var detalle: String {
        var t = (lista.plataforma ?? .spotify).nombre + " · " + Formato.canciones(lista.canciones.count)
        if let total = lista.total, total > lista.canciones.count { t += " de \(total)" }
        if let f = lista.fecha { t += " · " + f.formatted(.dateTime.day().month(.abbreviated)) }
        return t
    }
}

struct ListaImportadaVista: View {
    let id: String
    @State private var buscador = BuscadorLista()
    @State private var importaciones = Importaciones.compartidas
    @State private var orden = OrdenLista.original

    var body: some View {
        Group {
            if let lista = importaciones.listas.first(where: { $0.id == id }) {
                let cs = orden.aplicar(lista.canciones)
                ScrollView {
                    VStack(spacing: 18) {
                        Encabezado(titulo: lista.nombre, subtitulo: "De \((lista.plataforma ?? .spotify).nombre)", detalle: Formato.canciones(cs.count),
                                   canciones: cs, contexto: "externo", orden: $orden, buscador: buscador) {
                            Mosaico(rutas: Array(lista.canciones.compactMap(\.portadaUrl).prefix(4)), radio: 0)
                        } extra: { EmptyView() }
                        ListaCanciones(canciones: cs, contexto: "externo", buscador: buscador)
                    }
                    .padding(.bottom, 20)
                }
                .ignoresSafeArea(edges: .top)
                .buscadorOculto(buscador, activo: !cs.isEmpty)
            } else {
                EstadoVista(icono: "square.and.arrow.down.on.square", titulo: "Esta lista ya no está", texto: "Se quitó de este iPhone.")
            }
        }
        .onAppear { importaciones.cargar() }
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Pantalla para importar

/// Una canción leída de la otra plataforma (aún sin buscar).
struct TemaImportado: Hashable {
    var titulo: String
    var artista: String
    var segundos: Double?
    var texto: String { titulo + " · " + artista }
}


struct CentroImportar: View {
    private enum Paso { case elegir, buscando, revisar }
    private enum Vista: String, CaseIterable { case encontradas = "Encontradas", faltan = "Sin coincidencia" }

    @Environment(\.dismiss) private var cerrar
    @State private var paso = Paso.elegir
    @State private var plataforma: PlataformaImportar = .spotify
    @State private var enlace = ""
    @State private var texto = ""
    @State private var elegirArchivo = false
    @State private var aMeGusta = false
    @State private var descargar = false
    @State private var error = ""
    // Búsqueda
    @State private var tarea: Task<Void, Never>?
    @State private var nombre = ""
    @State private var temas: [TemaImportado] = []
    @State private var hechas = 0
    @State private var actual = ""
    @State private var encontradas: [Cancion] = []
    @State private var faltan: [TemaImportado] = []
    @State private var elegidas: Set<Int> = []
    @State private var vista = Vista.encontradas
    @State private var reintentando: Set<String> = []
    @State private var guardando = false
    @FocusState private var enfocado: Bool

    private var detectada: PlataformaImportar? { PlataformaImportar.detectar(enlace) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    switch paso {
                    case .elegir: elegir
                    case .buscando: buscando
                    case .revisar: revisar
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 14)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Tema.fondo)
            .navigationTitle(paso == .revisar ? "Revisar" : "Importar música")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { tarea?.cancel(); cerrar() } }
                if paso == .revisar {
                    ToolbarItem(placement: .topBarLeading) { Button("Atrás") { paso = .elegir } }
                }
            }
            .safeAreaInset(edge: .bottom) { if paso == .revisar { barraGuardar } }
            .fileImporter(isPresented: $elegirArchivo, allowedContentTypes: [.json, .commaSeparatedText, .plainText, .text]) { r in
                if let u = try? r.get() { empezar { try LectorImportar.archivo(u) } }
            }
        }
        .onDisappear { tarea?.cancel() }
    }

    // MARK: Paso 1: elegir de dónde

    private var elegir: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Trae tu música").font(.title.bold())
                Text("Pega un enlace o elige de dónde viene. Buscamos cada canción y tú decides cuáles guardar.")
                    .font(.subheadline).foregroundStyle(Tema.secundario)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(PlataformaImportar.allCases) { p in tarjeta(p) }
            }

            if plataforma == .texto { cajaTexto } else if plataforma.usaEnlace { cajaEnlace }

            VStack(spacing: 0) {
                Toggle(isOn: $aMeGusta) { opcion("heart", "Agregar también a Me gusta", "Quedan en tus favoritos de todos tus dispositivos") }
                Divider().overlay(Tema.linea).padding(.vertical, 10)
                Toggle(isOn: $descargar) { opcion("arrow.down.circle", "Descargar en el iPhone", "Para escucharlas sin conexión") }
            }
            .tint(Color.tinta)
            .padding(14).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Tema.tarjeta))

            if !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Tema.peligro)
            }
        }
    }

    private func tarjeta(_ p: PlataformaImportar) -> some View {
        let sel = plataforma == p
        return Button {
            plataforma = p; error = ""
            if p == .archivo { elegirArchivo = true } else { enfocado = true }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: p.icono).font(.title3.weight(.semibold))
                    .foregroundStyle(sel ? Tema.sobreTinta : Color.tinta)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(sel ? Color.tinta : Color.tinta.opacity(0.1)))
                Text(p.nombre).font(.subheadline.weight(.semibold)).foregroundStyle(Tema.texto)
                Text(p.detalle).font(.caption2).foregroundStyle(Tema.secundario).lineLimit(2).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Tema.tarjeta))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(sel ? Color.tinta : Tema.linea, lineWidth: sel ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(sel ? .isSelected : [])
    }

    private var cajaEnlace: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "link").foregroundStyle(Tema.secundario)
                TextField(plataforma.ejemplo, text: $enlace)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .focused($enfocado).submitLabel(.go).onSubmit { continuarEnlace() }
                Button("Pegar") {
                    if let t = UIPasteboard.general.string { enlace = t.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
                .font(.footnote.weight(.semibold)).padding(.horizontal, 10).frame(height: 30)
                .background(Capsule().fill(Color.tinta.opacity(0.12))).buttonStyle(.plain)
            }
            .padding(.horizontal, 14).frame(height: 52)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Tema.tarjeta))
            if let d = detectada {
                Label("Enlace de \(d.nombre)", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(Tema.secundario)
            }
            botonPrincipal(plataforma == .youtube || detectada == .youtube ? "Agregar a tu biblioteca" : "Buscar canciones",
                           activo: !enlace.trimmingCharacters(in: .whitespaces).isEmpty) { continuarEnlace() }
        }
        .onChange(of: enlace) { _, v in if let d = PlataformaImportar.detectar(v) { plataforma = d } }
    }

    private var cajaTexto: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                if texto.isEmpty {
                    Text("Bad Bunny - Tití Me Preguntó\nColdplay - Yellow\n…").foregroundStyle(Tema.secundario.opacity(0.7)).padding(.top, 8).padding(.leading, 5)
                }
                TextEditor(text: $texto).focused($enfocado).scrollContentBackground(.hidden).frame(minHeight: 150)
            }
            .padding(10).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Tema.tarjeta))
            Text("Una canción por línea. Sirve para copiar listas de cualquier app (TIDAL, Amazon Music, notas…).")
                .font(.caption).foregroundStyle(Tema.secundario)
            botonPrincipal("Buscar canciones", activo: !texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                let t = texto
                empezar { ("Mi lista", LectorImportar.lineas(t)) }
            }
        }
    }

    private func opcion(_ icono: String, _ t: String, _ d: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icono).font(.headline).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(t).font(.subheadline.weight(.medium))
                Text(d).font(.caption).foregroundStyle(Tema.secundario)
            }
        }
    }

    private func botonPrincipal(_ t: String, activo: Bool, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Text(t).font(.headline).foregroundStyle(Tema.sobreTinta).frame(maxWidth: .infinity).frame(height: 50)
                .background(Capsule().fill(Color.tinta.opacity(activo ? 1 : 0.35)))
        }
        .buttonStyle(.plain).disabled(!activo)
    }

    private func continuarEnlace() {
        let e = enlace.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !e.isEmpty else { return }
        enfocado = false
        switch detectada ?? plataforma {
        case .youtube: importarYouTube(e)
        case .deezer: empezar { try await LectorImportar.deezer(e) }
        case .apple: empezar { try await LectorImportar.apple(e) }
        default: empezar { try await LectorImportar.spotify(e) }
        }
    }

    /// YouTube Music ya es la fuente de SpaceMusic. Con servidor, el enlace se guarda tal cual en tu biblioteca (se ve en
    /// todos tus dispositivos); sin él, el iPhone lee la lista directo y la guarda como importada.
    private func importarYouTube(_ e: String) {
        guard tarea == nil else { return }
        plataforma = .youtube
        reiniciar()
        tarea = Task { @MainActor in
            defer { tarea = nil }
            await SinServidor.compartido.comprobar()
            if !SinServidor.compartido.activo, !Task.isCancelled,
               let r: GuardadaInternet = try? await API.enviar("POST", "/api/externo/importar", ["enlace": e]) {
                Avisos.compartido.mostrar("«\(r.nombre)» está en tu biblioteca")
                NotificationCenter.default.post(name: .internetGuardadas, object: nil)
                cerrar()
                Navegacion.compartida.ir(r.destino)
                return
            }
            do {
                let (n, canciones) = try await LectorImportar.youtube(e)
                try Task.checkCancellation()
                var vistos = Set<Int>()
                encontradas = canciones.filter { vistos.insert($0.id).inserted }
                guard !encontradas.isEmpty else { throw URLError(.cannotParseResponse) }
                temas = encontradas.map { TemaImportado(titulo: $0.nombre, artista: $0.artista, segundos: nil) }
                nombre = n; hechas = temas.count
                elegidas = Set(encontradas.map(\.id))
                paso = .revisar
            } catch {
                paso = .elegir
                self.error = Task.isCancelled ? "" : "No se pudo leer ese enlace de YouTube Music. Revisa que sea público."
            }
        }
    }

    private func reiniciar() {
        error = ""; nombre = ""; temas = []; hechas = 0; actual = ""
        encontradas = []; faltan = []; elegidas = []; vista = .encontradas
        paso = .buscando
    }

    // MARK: Paso 2: buscando

    private var buscando: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(nombre.isEmpty ? "Leyendo…" : nombre).font(.title2.bold()).lineLimit(2)
                Text(temas.isEmpty ? "Leyendo las canciones de \(plataforma.nombre)…" : "Buscando cada canción")
                    .font(.subheadline).foregroundStyle(Tema.secundario)
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(hechas)").font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("de \(max(temas.count, hechas))").font(.title3).foregroundStyle(Tema.secundario)
                    Spacer()
                    Text(temas.isEmpty ? "" : "\(Int(Double(hechas) / Double(max(1, temas.count)) * 100)) %").font(.headline).monospacedDigit()
                }
                BarraImportar(valor: temas.isEmpty ? 0 : Double(hechas) / Double(temas.count))
                Text(actual.isEmpty ? " " : actual).font(.footnote).foregroundStyle(Tema.secundario).lineLimit(1)
                HStack(spacing: 10) {
                    chip("checkmark", "\(encontradas.count) encontradas")
                    chip("xmark", "\(faltan.count) sin coincidencia")
                }
            }
            .padding(16).background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Tema.tarjeta))
            Button { tarea?.cancel() } label: {
                Text(encontradas.isEmpty ? "Cancelar" : "Detener y revisar lo encontrado").font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity).frame(height: 46).background(Capsule().stroke(Tema.linea, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }

    private func chip(_ icono: String, _ t: String) -> some View {
        Label(t, systemImage: icono).font(.caption.weight(.semibold)).padding(.horizontal, 10).frame(height: 28)
            .background(Capsule().fill(Color.tinta.opacity(0.08)))
    }

    // MARK: Paso 3: revisar y guardar

    private var revisar: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Mosaico(rutas: Array(encontradas.compactMap(\.portadaUrl).prefix(4)), radio: 10).frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Nombre de la lista", text: $nombre).font(.title3.bold())
                    Text("\(plataforma.nombre) · \(encontradas.count) de \(temas.count) encontradas").font(.caption).foregroundStyle(Tema.secundario)
                }
            }
            Picker("Ver", selection: $vista) {
                ForEach(Vista.allCases, id: \.self) { v in Text(v == .encontradas ? "Encontradas (\(encontradas.count))" : "Sin coincidencia (\(faltan.count))") }
            }
            .pickerStyle(.segmented)

            if vista == .encontradas {
                if encontradas.isEmpty {
                    EstadoVista(icono: "magnifyingglass", titulo: "No se encontró ninguna", texto: "Revisa «Sin coincidencia» y vuelve a buscar.")
                } else {
                    HStack {
                        Text("\(elegidas.count) elegidas").font(.footnote).foregroundStyle(Tema.secundario)
                        Spacer()
                        Button(elegidas.count == encontradas.count ? "Quitar todas" : "Elegir todas") {
                            elegidas = elegidas.count == encontradas.count ? [] : Set(encontradas.map(\.id))
                        }
                        .font(.footnote.weight(.semibold))
                    }
                    LazyVStack(spacing: 4) { ForEach(encontradas) { c in filaEncontrada(c) } }
                }
            } else {
                if faltan.isEmpty {
                    EstadoVista(icono: "checkmark.circle", titulo: "Se encontraron todas")
                } else {
                    Text("Toca «Buscar» para intentarlo solo con el título.").font(.footnote).foregroundStyle(Tema.secundario)
                    LazyVStack(spacing: 4) { ForEach(faltan, id: \.self) { t in filaFalta(t) } }
                }
            }
        }
    }

    private func filaEncontrada(_ c: Cancion) -> some View {
        let sel = elegidas.contains(c.id)
        return Button {
            if sel { elegidas.remove(c.id) } else { elegidas.insert(c.id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: sel ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(sel ? Color.tinta : Tema.secundario)
                Portada(ruta: c.portadaUrl, tamano: 46, radio: 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.nombre).font(.subheadline).lineLimit(1)
                    Text(c.artista).font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
                }
                Spacer(minLength: 0)
                if c.duracionSegundos > 0 { Text(Formato.duracion(c.duracionSegundos)).font(.caption).foregroundStyle(Tema.secundario).monospacedDigit() }
            }
            .padding(.vertical, 6).contentShape(Rectangle())
            .opacity(sel ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { Reproductor.compartido.reproducir([c], contexto: "externo") } label: { Label("Escuchar", systemImage: "play.fill") }
        }
    }

    private func filaFalta(_ t: TemaImportado) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "questionmark").font(.subheadline.weight(.semibold)).frame(width: 46, height: 46)
                .background(RoundedRectangle(cornerRadius: 6).fill(Tema.tarjeta))
            VStack(alignment: .leading, spacing: 2) {
                Text(t.titulo).font(.subheadline).lineLimit(1)
                Text(t.artista).font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
            }
            Spacer(minLength: 0)
            if reintentando.contains(t.texto) { ProgressView() } else {
                Button("Buscar") { Task { await reintentar(t) } }
                    .font(.caption.weight(.semibold)).padding(.horizontal, 12).frame(height: 30)
                    .background(Capsule().fill(Color.tinta.opacity(0.12))).buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }

    private var barraGuardar: some View {
        VStack(spacing: 6) {
            Button { Task { await guardar() } } label: {
                HStack { if guardando { ProgressView().tint(Tema.sobreTinta) }
                    Text(elegidas.isEmpty ? "Elige canciones para guardar" : "Guardar \(Formato.canciones(elegidas.count))") }
                    .font(.headline).foregroundStyle(Tema.sobreTinta).frame(maxWidth: .infinity).frame(height: 52)
                    .background(Capsule().fill(Color.tinta.opacity(elegidas.isEmpty ? 0.35 : 1)))
            }
            .buttonStyle(.plain).disabled(elegidas.isEmpty || guardando)
            if aMeGusta || descargar {
                Text([aMeGusta ? "se agregan a Me gusta" : nil, descargar ? "se descargan en el iPhone" : nil].compactMap { $0 }.joined(separator: " y ").capitalizedFirst)
                    .font(.caption).foregroundStyle(Tema.secundario)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 10).background(.ultraThinMaterial)
    }

    // MARK: Lógica

    private func empezar(_ leer: @escaping () async throws -> (String, [TemaImportado])) {
        guard tarea == nil else { return }
        reiniciar()
        tarea = Task { @MainActor in
            defer { tarea = nil }
            do {
                let (n, lista) = try await leer()
                var vistos = Set<String>()
                let unicos = lista.filter { vistos.insert(CoincidenciaMusical.normal($0.texto)).inserted }
                guard !unicos.isEmpty else { throw URLError(.cannotParseResponse) }
                nombre = n; temas = unicos
                await buscarTodas(unicos)
                elegidas = Set(encontradas.map(\.id))
                if encontradas.isEmpty && !faltan.isEmpty { vista = .faltan }
                paso = .revisar
            } catch {
                if !encontradas.isEmpty { elegidas = Set(encontradas.map(\.id)); paso = .revisar; return }
                paso = .elegir
                self.error = Task.isCancelled ? "" : "No se pudo leer. Revisa que el enlace sea público o que el archivo sea de la lista."
            }
        }
    }

    /// Cuatro búsquedas a la vez (más rápido) sin saturar la conexión.
    private func buscarTodas(_ lista: [TemaImportado]) async {
        let locales = GenerosLocales.pistas
        var siguiente = 0
        var ids = Set<Int>()
        await withTaskGroup(of: (TemaImportado, Cancion?).self) { grupo in
            while siguiente < min(4, lista.count) {
                let t = lista[siguiente]; siguiente += 1
                grupo.addTask { await BuscadorImportar.buscar(t, locales: locales) }
            }
            while let r = await grupo.next() {
                if Task.isCancelled { grupo.cancelAll(); break }
                hechas += 1
                actual = r.0.texto
                if let c = r.1 {
                    if ids.insert(c.id).inserted {
                        encontradas.append(c)
                    }
                } else { faltan.append(r.0) }
                if siguiente < lista.count {
                    let t = lista[siguiente]; siguiente += 1
                    grupo.addTask { await BuscadorImportar.buscar(t, locales: locales) }
                }
            }
        }
    }

    private func reintentar(_ t: TemaImportado) async {
        reintentando.insert(t.texto)
        defer { reintentando.remove(t.texto) }
        let c = await BuscadorImportar.buscarFlexible(t)
        guard let c else { Avisos.compartido.mostrar("Tampoco se encontró «\(t.titulo)»"); return }
        faltan.removeAll { $0 == t }
        if !encontradas.contains(where: { $0.id == c.id }) { encontradas.append(c); elegidas.insert(c.id) }
        Avisos.compartido.mostrar("Encontrada: \(c.nombre)")
    }

    private func guardar() async {
        guardando = true
        defer { guardando = false }
        let lista = encontradas.filter { elegidas.contains($0.id) }
        let clave = CopiaLocal.huella(plataforma.rawValue + nombre + lista.map { String($0.id) }.joined(separator: ","))
        let titulo = nombre.trimmingCharacters(in: .whitespaces).isEmpty ? plataforma.nombre : nombre
        Importaciones.compartidas.guardar(ListaImportada(id: clave, nombre: titulo, canciones: lista, plataforma: plataforma, fecha: Date(), total: temas.count))
        if descargar { Descargas.compartido.descargar(lista) }
        // No espera al servidor: se registran (y los Me gusta se mandan) cuando esté disponible
        Biblioteca.compartida.guardarImportadas(lista, meGusta: aMeGusta)
        Avisos.compartido.mostrar("«\(titulo)» está en tu biblioteca")
        cerrar()
    }
}

/// Barra de progreso blanca y redondeada.
struct BarraImportar: View {
    var valor: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.tinta.opacity(0.12))
                Capsule().fill(Color.tinta).frame(width: max(6, g.size.width * min(1, max(0, valor))))
            }
        }
        .frame(height: 6)
        .animation(.easeOut(duration: 0.25), value: valor)
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - Buscar cada canción

enum BuscadorImportar {
    /// Primero lo que ya está en el iPhone; luego internet directo (no hace falta el servidor).
    static func buscar(_ t: TemaImportado, locales: [Cancion]) async -> (TemaImportado, Cancion?) {
        if Task.isCancelled { return (t, nil) }
        let coincide: (Cancion) -> Bool = { CoincidenciaMusical.coincide($0, t.titulo, t.artista, t.segundos) }
        if let c = locales.first(where: coincide) { return (t, c) }
        if let c = await enInternet(t.titulo + " " + t.artista, coincide) { return (t, c) }
        // «Canción - Artista» escrito al revés
        let invertida: (Cancion) -> Bool = { CoincidenciaMusical.coincide($0, t.artista, t.titulo, t.segundos) }
        if t.segundos == nil, let c = locales.first(where: invertida) { return (t, c) }
        return (t, nil)
    }

    /// Segundo intento: sin exigir la duración y aceptando el primer resultado con el mismo título.
    static func buscarFlexible(_ t: TemaImportado) async -> Cancion? {
        let titulo = CoincidenciaMusical.normal(CoincidenciaMusical.titulo(t.titulo))
        let artista = CoincidenciaMusical.normal(CoincidenciaMusical.artista(t.artista))
        let parecida: (Cancion) -> Bool = { c in
            let n = CoincidenciaMusical.normal(CoincidenciaMusical.titulo(c.nombre))
            let a = CoincidenciaMusical.normal(c.artista)
            return (n == titulo || n.hasPrefix(titulo) || titulo.hasPrefix(n)) && (artista.isEmpty || a.contains(artista) || artista.contains(a))
        }
        if let c = await enInternet(t.titulo + " " + t.artista, parecida) { return c }
        return await enInternet(t.titulo, parecida)
    }

    private static func enInternet(_ q: String, _ filtro: (Cancion) -> Bool) async -> Cancion? {
        let directa = await BusquedaDirecta.paraImportar
        if directa {
            // Dos intentos: una consulta suelta puede fallar con muchas seguidas
            for intento in 0..<2 {
                if Task.isCancelled { return nil }
                if let p = try? await BusquedaDirecta.buscar(q) {
                    if let c = BusquedaDirecta.comoBusqueda(p.canciones)?.canciones.first(where: filtro) { return c }
                    break
                }
                if intento == 0 { try? await Task.sleep(for: .milliseconds(700)) }
            }
        }
        if await SinServidor.compartido.activo { return nil }
        let r: BusquedaExterna? = try? await API.get("/api/externo/buscar?q=\(API.codificar(q))", tiempo: directa ? 8 : 30)
        return r?.canciones.first(where: filtro)
    }
}

// MARK: - Leer las listas de cada plataforma

enum LectorImportar {
    typealias Objeto = [String: Any]

    private static let sesion: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"]
        return URLSession(configuration: c)
    }()

    // Spotify: página pública del reproductor (embed) con los datos en __NEXT_DATA__
    static func spotify(_ texto: String) async throws -> (String, [TemaImportado]) {
        guard var u = URL(string: texto.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw URLError(.badURL) }
        // Enlaces cortos (spotify.link): se sigue la redirección
        if u.host?.lowercased() == "spotify.link", let r = try? await sesion.data(from: u).1, let final = r.url { u = final }
        guard u.host?.lowercased() == "open.spotify.com",
              let tipo = u.pathComponents.dropLast().last, ["playlist", "album", "artist", "track"].contains(tipo),
              u.lastPathComponent.range(of: "^[a-zA-Z0-9]{22}$", options: .regularExpression) != nil,
              let url = URL(string: "https://open.spotify.com/embed/\(tipo)/\(u.lastPathComponent)") else { throw URLError(.badURL) }
        let (d, _) = try await sesion.data(from: url)
        let html = String(decoding: d, as: UTF8.self)
        guard let json = script(html, id: "__NEXT_DATA__") else { throw URLError(.cannotParseResponse) }
        var obj = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? Objeto ?? [:]
        for k in ["props", "pageProps", "state", "data", "entity"] { obj = obj[k] as? Objeto ?? [:] }
        let filas = tipo == "track" ? [obj] : (obj["trackList"] as? [Objeto] ?? [])
        return (obj["title"] as? String ?? obj["name"] as? String ?? "Spotify", filas.compactMap { t in
            let autor = (t["artists"] as? [Objeto])?.first?["name"] as? String
            guard let titulo = (t["title"] ?? t["name"]) as? String, let artista = autor ?? (t["subtitle"] as? String), !artista.isEmpty else { return nil }
            return TemaImportado(titulo: titulo, artista: artista, segundos: (t["duration"] as? Double).map { $0 / 1000 })
        })
    }

    // YouTube Music: playlist, álbum, artista o una canción suelta, leídos directo (sin el servidor)
    static func youtube(_ texto: String) async throws -> (String, [Cancion]) {
        guard let c = URLComponents(string: texto.trimmingCharacters(in: .whitespacesAndNewlines)), let host = c.host?.lowercased(),
              host.hasSuffix("youtube.com") || host == "youtu.be" else { throw URLError(.badURL) }
        func dato(_ n: String) -> String? { c.queryItems?.first { $0.name == n }?.value.flatMap { $0.isEmpty ? nil : $0 } }
        let partes = c.path.split(separator: "/").map(String.init)
        // Las listas «RD…» son radios que cambian a cada rato: si viene una canción, se importa la canción
        if let l = dato("list"), !l.hasPrefix("RD") || dato("v") == nil {
            return try await BusquedaDirecta.canciones(de: l.hasPrefix("VL") ? l : "VL" + l, tipo: .playlist)
        }
        if partes.count > 1, ["browse", "channel"].contains(partes[0]) {
            let id = partes[1]
            return try await BusquedaDirecta.canciones(de: id, tipo: id.hasPrefix("MPRE") ? .album : id.hasPrefix("UC") ? .artista : .playlist)
        }
        guard let v = dato("v") ?? (host == "youtu.be" ? partes.first : partes.count > 1 && partes[0] == "shorts" ? partes[1] : nil),
              v.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil,
              let u = URL(string: "https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3D" + v) else { throw URLError(.badURL) }
        let (d, _) = try await sesion.data(from: u)
        guard let o = try JSONSerialization.jsonObject(with: d) as? Objeto, let titulo = o["title"] as? String else { throw URLError(.cannotParseResponse) }
        let autor = (o["author_name"] as? String ?? "").replacingOccurrences(of: " - Topic", with: "")
        guard let cancion = DirectoYT.cancion(videoId: v, titulo: titulo, artista: autor, album: "Single", duracion: 0,
                                              portada: "https://i.ytimg.com/vi/\(v)/hqdefault.jpg") else { throw URLError(.cannotParseResponse) }
        return (titulo, [cancion])
    }

    // Deezer: API pública (sin cuenta)
    static func deezer(_ texto: String) async throws -> (String, [TemaImportado]) {
        guard var u = URL(string: texto.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw URLError(.badURL) }
        // Enlaces cortos (link.deezer.com, dzr.page.link): se sigue la redirección
        if !(u.host ?? "").contains("www.deezer.com") && !(u.host ?? "").hasPrefix("deezer.com") {
            let (_, r) = try await sesion.data(from: u)
            if let final = r.url { u = final }
        }
        let partes = u.pathComponents.filter { $0 != "/" }
        guard let i = partes.lastIndex(where: { ["playlist", "album", "track", "artist"].contains($0) }), i + 1 < partes.count,
              let id = Int(partes[i + 1]) else { throw URLError(.badURL) }
        let tipo = partes[i]
        func pedir(_ ruta: String) async throws -> Objeto {
            let (d, _) = try await sesion.data(from: URL(string: "https://api.deezer.com/" + ruta)!)
            let o = try JSONSerialization.jsonObject(with: d) as? Objeto ?? [:]
            if o["error"] != nil { throw URLError(.resourceUnavailable) }
            return o
        }
        func tema(_ t: Objeto) -> TemaImportado? {
            guard let titulo = t["title"] as? String, let artista = (t["artist"] as? Objeto)?["name"] as? String else { return nil }
            return TemaImportado(titulo: titulo, artista: artista, segundos: (t["duration"] as? Double) ?? (t["duration"] as? Int).map(Double.init))
        }
        switch tipo {
        case "track":
            let t = try await pedir("track/\(id)")
            return (t["title"] as? String ?? "Deezer", [tema(t)].compactMap { $0 })
        case "artist":
            let a = try await pedir("artist/\(id)")
            let top = try await pedir("artist/\(id)/top?limit=50")
            return ((a["name"] as? String).map { "Lo mejor de " + $0 } ?? "Deezer", (top["data"] as? [Objeto] ?? []).compactMap(tema))
        default:
            let o = try await pedir("\(tipo)/\(id)")
            var filas = (o["tracks"] as? Objeto)?["data"] as? [Objeto] ?? []
            // Playlists largas: se piden por páginas (hasta 1000 canciones)
            var desde = filas.count
            let total = (o["nb_tracks"] as? Int) ?? filas.count
            while tipo == "playlist", desde < min(total, 1000) {
                let p = try await pedir("playlist/\(id)/tracks?index=\(desde)&limit=100")
                let mas = p["data"] as? [Objeto] ?? []
                if mas.isEmpty { break }
                filas += mas; desde += mas.count
            }
            return (o["title"] as? String ?? "Deezer", filas.compactMap(tema))
        }
    }

    // Apple Music: página pública con los datos en «serialized-server-data»
    static func apple(_ texto: String) async throws -> (String, [TemaImportado]) {
        guard let u = URL(string: texto.trimmingCharacters(in: .whitespacesAndNewlines)), (u.host ?? "").contains("apple.com") else { throw URLError(.badURL) }
        let (d, _) = try await sesion.data(from: u)
        let html = String(decoding: d, as: UTF8.self)
        guard let json = script(html, id: "serialized-server-data"),
              let raiz = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { throw URLError(.cannotParseResponse) }
        var temas: [TemaImportado] = []
        var vistos = Set<String>()
        func recorrer(_ o: Any) {
            if let d = o as? Objeto {
                if let titulo = d["title"] as? String, let artista = d["artistName"] as? String {
                    let t = TemaImportado(titulo: titulo, artista: artista, segundos: (d["duration"] as? Double).map { $0 / 1000 })
                    if vistos.insert(t.texto).inserted { temas.append(t) }
                    return
                }
                d.values.forEach(recorrer)
            } else if let l = o as? [Any] { l.forEach(recorrer) }
        }
        recorrer(raiz)
        var nombre = "Apple Music"
        if let r = html.range(of: "<meta property=\"og:title\" content=\""), let fin = html[r.upperBound...].firstIndex(of: "\"") {
            nombre = String(html[r.upperBound..<fin]).replacingOccurrences(of: " on Apple Music", with: "")
                .replacingOccurrences(of: " en Apple Music", with: "").replacingOccurrences(of: "&amp;", with: "&")
        }
        // La primera fila suele ser la cabecera de la playlist o el álbum (su título y su autor)
        if let p = temas.first, p.titulo == nombre { temas.removeFirst() }
        return (nombre, temas)
    }

    // Archivos: JSON de Spotify (biblioteca o playlists), CSV (Exportify, TuneMyMusic, Soundiiz…) o TXT
    static func archivo(_ u: URL) throws -> (String, [TemaImportado]) {
        let permiso = u.startAccessingSecurityScopedResource()
        defer { if permiso { u.stopAccessingSecurityScopedResource() } }
        let datos = try Data(contentsOf: u)
        let nombreArchivo = u.deletingPathExtension().lastPathComponent
        switch u.pathExtension.lowercased() {
        case "json":
            let raiz = try JSONSerialization.jsonObject(with: datos) as? Objeto ?? [:]
            let listas = raiz["playlists"] as? [Objeto] ?? []
            let filas = listas.flatMap { $0["items"] as? [Objeto] ?? [] }.compactMap { $0["track"] as? Objeto }
            let pistas = (raiz["tracks"] as? [Objeto] ?? []) + filas
            let nombre = listas.count == 1 ? listas.first?["name"] as? String : nil
            return (nombre ?? "Spotify · Mi colección", pistas.compactMap { t in
                guard let titulo = (t["trackName"] ?? t["track"]) as? String, let autor = (t["artistName"] ?? t["artist"]) as? String else { return nil }
                return TemaImportado(titulo: titulo, artista: autor)
            })
        case "csv":
            return (nombreArchivo, csv(String(decoding: datos, as: UTF8.self)))
        default:
            return (nombreArchivo, lineas(String(decoding: datos, as: UTF8.self)))
        }
    }

    /// «Artista - Canción» por línea (también «Canción by Artista» y «Canción · Artista»).
    static func lineas(_ texto: String) -> [TemaImportado] {
        texto.components(separatedBy: .newlines).compactMap { l in
            var s = l.trimmingCharacters(in: .whitespaces)
            s = s.replacingOccurrences(of: #"^\s*(\d+[\.\)]|[-•*])\s*"#, with: "", options: .regularExpression)
            guard !s.isEmpty else { return nil }
            for sep in [" - ", " – ", " — "] {
                if let r = s.range(of: sep) {
                    return TemaImportado(titulo: String(s[r.upperBound...]).trimmingCharacters(in: .whitespaces),
                                         artista: String(s[..<r.lowerBound]).trimmingCharacters(in: .whitespaces))
                }
            }
            for sep in [" by ", " · ", " de "] {
                if let r = s.range(of: sep, options: .backwards) {
                    return TemaImportado(titulo: String(s[..<r.lowerBound]).trimmingCharacters(in: .whitespaces),
                                         artista: String(s[r.upperBound...]).trimmingCharacters(in: .whitespaces))
                }
            }
            return nil
        }
    }

    static func csv(_ texto: String) -> [TemaImportado] {
        var filas = filasCSV(texto)
        guard !filas.isEmpty else { return [] }
        let cab = filas.removeFirst().map { $0.lowercased() }
        func col(_ nombres: [String]) -> Int? { cab.firstIndex { c in nombres.contains { c == $0 || c.hasPrefix($0) } } }
        guard let t = col(["track name", "title", "título", "titulo", "song", "name", "track"]),
              let a = col(["artist name", "artist", "artista", "artists"]) else { return lineas(texto) }
        let dur = col(["duration (ms)", "track duration (ms)", "duration_ms"])
        return filas.compactMap { f in
            guard f.count > max(t, a) else { return nil }
            let artista = f[a].components(separatedBy: CharacterSet(charactersIn: ",;")).first ?? f[a]
            guard !f[t].isEmpty, !artista.isEmpty else { return nil }
            let s = dur.flatMap { f.count > $0 ? Double(f[$0]) : nil }.map { $0 / 1000 }
            return TemaImportado(titulo: f[t], artista: artista.trimmingCharacters(in: .whitespaces), segundos: s)
        }
    }

    private static func filasCSV(_ texto: String) -> [[String]] {
        var filas: [[String]] = [], fila: [String] = [], campo = "", comillas = false
        let sep: Character = texto.prefix(500).filter { $0 == ";" }.count > texto.prefix(500).filter { $0 == "," }.count ? ";" : ","
        var i = texto.startIndex
        while i < texto.endIndex {
            let ch = texto[i]
            if comillas {
                if ch == "\"" {
                    let sig = texto.index(after: i)
                    if sig < texto.endIndex && texto[sig] == "\"" { campo.append("\""); i = sig } else { comillas = false }
                } else { campo.append(ch) }
            } else if ch == "\"" { comillas = true }
            else if ch == sep { fila.append(campo); campo = "" }
            else if ch == "\n" || ch == "\r\n" || ch == "\r" { fila.append(campo); campo = ""; if fila.contains(where: { !$0.isEmpty }) { filas.append(fila) }; fila = [] }
            else { campo.append(ch) }
            i = texto.index(after: i)
        }
        fila.append(campo)
        if fila.contains(where: { !$0.isEmpty }) { filas.append(fila) }
        return filas.map { $0.map { $0.trimmingCharacters(in: .whitespaces) } }
    }

    private static func script(_ html: String, id: String) -> String? {
        guard let marca = html.range(of: "id=\"\(id)\""), let a = html[marca.upperBound...].firstIndex(of: ">"),
              let b = html[a...].range(of: "</script>") else { return nil }
        return String(html[html.index(after: a)..<b.lowerBound])
    }
}
