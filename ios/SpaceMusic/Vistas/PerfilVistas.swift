import Charts
import CoreImage
import PhotosUI
import SwiftUI

/// Pestaña "Tú": tu perfil, notificaciones, estadísticas, ajustes y administración.
struct MiPerfilVista: View {
    @State private var sesion = Sesion.compartida
    @State private var eventos = Eventos.compartido
    @State private var reproductor = Reproductor.compartido
    @State private var confirmarSalir = false
    @State private var dispositivos = false

    var body: some View {
        List {
            if let u = sesion.usuario {
                Section {
                    NavigationLink(value: Destino.perfil(u.username)) {
                        HStack(spacing: 14) {
                            Avatar(ruta: u.fotoPerfil, nombre: u.nombre, tamano: 62)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(u.nombre).font(.title3.weight(.bold))
                                Text("Ver tu perfil").font(.subheadline).foregroundStyle(Tema.secundario)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            Section {
                NavigationLink(value: Destino.notificaciones) {
                    HStack {
                        Label("Notificaciones", systemImage: "bell")
                        Spacer()
                        if eventos.notificacionesSinLeer > 0 {
                            Text("\(eventos.notificacionesSinLeer)").font(.caption.weight(.bold))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(Tema.rosa)).foregroundStyle(Tema.sobreTinta)
                        }
                    }
                }
                NavigationLink(value: Destino.estadisticas) { Label("Tus estadísticas", systemImage: "chart.bar") }
                NavigationLink(value: Destino.resumen) { Label("Tu resumen", systemImage: "gift") }
            }
            Section("Tu música") {
                Button { Hojas.compartidas.gustosInicial = false; Hojas.compartidas.gustos = true } label: {
                    Label("Tus gustos", systemImage: "heart.circle")
                }
                .foregroundStyle(Tema.texto)
                NavigationLink { DespertadorVista() } label: { Label("Despertador", systemImage: "alarm") }
                NavigationLink(value: Destino.preparar) { Label("Preparar sin internet", systemImage: "airplane") }
            }
            Section("Descubre") {
                if UserDefaults.standard.object(forKey: "dj.visible") as? Bool ?? true {
                    NavigationLink(value: Destino.radioIA) { Label("DJ Nova", systemImage: "sparkles") }
                }
                NavigationLink(value: Destino.descubrir) { Label("Descubrir", systemImage: "wand.and.stars") }
                NavigationLink(value: Destino.rutas) { Label("Rutas musicales", systemImage: "safari") }
                NavigationLink(value: Destino.coincidimos) { Label("Coincidimos", systemImage: "person.2") }
                NavigationLink(value: Destino.dedicatorias) { Label("Dedicatorias", systemImage: "heart.text.square") }
            }
            // Cada ajuste en un solo lugar (antes «seguir con canciones parecidas» estaba aquí y en Reproducción)
            Section("Ajustes") {
                NavigationLink(value: Destino.cuenta) { Label("Cuenta y privacidad", systemImage: "person.badge.key") }
                NavigationLink { AjustesAppVista() } label: { Label("Reproducción, audio y apariencia", systemImage: "slider.horizontal.3") }
                NavigationLink { EstiloBloqueoVista() } label: { Label("Pantalla bloqueada", systemImage: "lock.iphone") }
                Button { dispositivos = true } label: { Label("Dispositivos y SyncPlay", systemImage: "airplayaudio") }
                    .foregroundStyle(Tema.texto)
            }
            if sesion.puedeEditar || sesion.esAdmin {
                Section("Administración") {
                    if sesion.puedeEditar {
                        NavigationLink(value: Destino.subir) { Label("Subir canciones", systemImage: "square.and.arrow.up") }
                    }
                    if sesion.esAdmin {
                        NavigationLink(value: Destino.admin) { Label("Panel de administración", systemImage: "gearshape.2") }
                        NavigationLink { SoporteTecnicoVista() } label: { Label("Soporte técnico", systemImage: "stethoscope") }
                    }
                }
            }
            Section {
                NavigationLink(value: Destino.novedades) { Label("Novedades", systemImage: "sparkles") }
                Button { Navegacion.compartida.verActualizacion = true } label: {
                    LabeledContent { Text(Actualizaciones.compartida.versionActual) } label: { Label("Versión de la app", systemImage: "info.circle") }
                }
                .foregroundStyle(Tema.texto)
                Button(role: .destructive) { confirmarSalir = true } label: { Label("Cerrar sesión", systemImage: "rectangle.portrait.and.arrow.right") }
            } header: { Text("Ayuda") } footer: {
                Text("SpaceMusic para iPhone \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") · \(sesion.servidor.replacingOccurrences(of: "https://", with: ""))")
            }
        }
        .navigationTitle("Tú")
        .sheet(isPresented: $dispositivos) { DispositivosVista() }
        .confirmationDialog("¿Cerrar sesión?", isPresented: $confirmarSalir, titleVisibility: .visible) {
            Button("Cerrar sesión", role: .destructive) {
                Biblioteca.compartida.limpiar()
                sesion.cerrar()
            }
        } message: { Text("Las canciones descargadas en este iPhone se borrarán.") }
    }
}

/// Perfil de cualquier persona (o el propio).
struct PerfilVista: View {
    let username: String
    @State private var perfil: Perfil?
    @State private var error: String?
    @State private var foto: PhotosPickerItem?
    @State private var eligiendo = false
    /// true si la foto elegida es para la portada, false para la foto de perfil.
    @State private var paraPortada = false
    @State private var ajustandoPortada = false
    @State private var posicionPortada = 50.0
    @State private var guardandoPortada = false
    @State private var editandoNombre = false
    @State private var nombre = ""

    @State private var verQR = false
    @State private var personalizar = false
    var body: some View {
        Group {
            if let p = perfil {
                contenido(p)
            } else if let error {
                EstadoVista(icono: "person.crop.circle.badge.exclamationmark", titulo: "No se pudo abrir el perfil", texto: error) {
                    Task { await cargar() }
                }
            } else {
                Cargando()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let p = perfil {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { verQR = true } label: { Image(systemName: "qrcode") }.accessibilityLabel("Código QR del perfil")
                    ShareLink(item: URL(string: Sesion.compartida.servidor + "/#/u/" + p.mini.username) ?? URL(string: "https://spacemusic.app")!) {
                        Image(systemName: "square.and.arrow.up")
                    }.accessibilityLabel("Compartir perfil")
                }
            }
        }
        .sheet(isPresented: $verQR) { if let p = perfil { QRPerfilHoja(perfil: p) } }
        .sheet(isPresented: $personalizar, onDismiss: { Task { await cargar() } }) { if let p = perfil { PersonalizarPerfilHoja(perfil: p) } }
        .task { if perfil == nil { await cargar() } }
        .photosPicker(isPresented: $eligiendo, selection: $foto, matching: .images)
        .onChange(of: foto) { _, i in if let i { Task { await subir(i, portada: paraPortada) } } }
        .sheet(isPresented: $ajustandoPortada) {
            NavigationStack {
                VStack(spacing: 24) {
                    ImagenRemota(ruta: perfil?.banner, icono: "photo", posicionVertical: CGFloat(posicionPortada / 100))
                        .frame(height: 170).clipped()
                    Text("Elige qué parte de la foto se muestra").font(.headline)
                    Slider(value: $posicionPortada, in: 0...100).accessibilityLabel("Posición vertical de la portada")
                    if let error { Text(error).foregroundStyle(Tema.peligro) }
                    Spacer()
                }
                .padding().navigationTitle("Ajustar portada").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { ajustandoPortada = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Guardar") {
                            Task {
                                guard !guardandoPortada else { return }; guardandoPortada = true
                                defer { guardandoPortada = false }
                                do {
                                    try await API.hacer("PUT", "/api/perfiles/yo/banner/posicion", ["pos": Int(posicionPortada.rounded())])
                                    await cargar(); ajustandoPortada = false
                                } catch { self.error = error.localizedDescription }
                            }
                        }.disabled(guardandoPortada)
                    }
                }
            }.presentationDetents([.medium, .large])
        }
        .alert("Tu nombre", isPresented: $editandoNombre) {
            TextField("Nombre", text: $nombre)
            Button("Guardar") { Task { await guardarNombre() } }
            Button("Cancelar", role: .cancel) {}
        }
    }

    private func cargar() async {
        do {
            perfil = try await API.get("/api/perfiles/\(API.segmento(username))")
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func contenido(_ p: Perfil) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                cabecera(p)
                if p.esYo {
                    Button { personalizar = true } label: { Label("Personalizar perfil", systemImage: "sparkles").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered).padding(.horizontal)
                }
                if let c = p.cancionMomento {
                    Button { MomentoPerfil.sonar(c, inicio: p.momentoInicio, duracion: p.momentoDuracion) } label: {
                        HStack(spacing: 12) {
                            ImagenRemota(ruta: c.portadaUrl, icono: "music.note").frame(width: 60, height: 60).clipShape(RoundedRectangle(cornerRadius: 10))
                            VStack(alignment: .leading, spacing: 2) {
                                Label("Canción del momento · \(p.momentoDuracion) s", systemImage: "heart.fill").font(.caption.weight(.bold)).foregroundStyle(Color.tinta.opacity(0.75))
                                Text(c.nombre).font(.headline).lineLimit(1)
                                Text(c.artista).font(.subheadline).foregroundStyle(Color.tinta.opacity(0.7)).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "play.circle.fill").font(.title)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 18).fill(Color.tinta.opacity(0.09)))
                        .contentShape(RoundedRectangle(cornerRadius: 18))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal)
                }
                if let a = p.aura {
                    HStack(spacing: 14) {
                        Circle().fill(RadialGradient(colors: [.white, Color(hexCadena: a.colores.first) , Color(hexCadena: a.colores.last)], center: UnitPoint(x: 0.35, y: 0.3), startRadius: 2, endRadius: 30))
                            .frame(width: 50, height: 50).shadow(color: Color(hexCadena: a.colores.first), radius: 14)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AURA MUSICAL").font(.caption2.weight(.heavy)).tracking(1).opacity(0.75)
                            Text(a.nombre).font(.headline)
                            Text(a.frase).font(.caption).opacity(0.8)
                        }
                        Spacer()
                    }
                    .padding(16)
                    .background(LinearGradient(colors: [Color(hexCadena: a.colores.first).opacity(0.55), Color(hexCadena: a.colores.last).opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18))
                    .padding(.horizontal)
                }
                if !p.artistasFijados.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Sus artistas").titulo()
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(p.artistasFijados, id: \.nombre) { a in
                                    NavigationLink(value: Destino.artista(a.nombre)) {
                                        VStack(spacing: 6) {
                                            ImagenRemota(ruta: a.imagen, icono: "music.mic", redonda: true).frame(width: 110, height: 110).clipShape(Circle())
                                            Text(a.nombre).font(.footnote.weight(.semibold)).lineLimit(1).frame(width: 110)
                                        }
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                if !p.insignias.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Insignias").titulo()
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(p.insignias, id: \.id) { i in
                                VStack(alignment: .leading, spacing: 6) {
                                    Image(systemName: Insignias.simbolo(i.icono)).font(.headline).foregroundStyle(Tema.sobreTinta)
                                        .frame(width: 38, height: 38).background(Circle().fill(Color(hexCadena: i.color)))
                                    Text(i.nombre).font(.subheadline.weight(.bold))
                                    Text(i.descripcion).font(.caption).foregroundStyle(Tema.secundario).lineLimit(2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                                .background(RoundedRectangle(cornerRadius: 16).fill(Color(hexCadena: i.color).opacity(0.14)))
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                if let a = p.actividad, let c = a.cancion {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(a.ahora ? "Escuchando ahora" : "Escuchó hace poco").titulo()
                        FilaCancion(cancion: c, detalle: a.ahora ? c.artista : "\(c.artista) · \(Formato.hace(a.hace))") {
                            Reproductor.compartido.reproducirSuelta(c, contexto: "perfil")
                        }
                    }
                    .padding(.horizontal)
                }
                if let comp = p.compatibilidad, !p.esYo {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Compatibilidad musical").titulo()
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(Int(comp.rounded()))%").font(.system(size: 40, weight: .heavy, design: .rounded))
                                .foregroundStyle(Tema.aurora)
                            if !p.artistasEnComun.isEmpty {
                                Text("En común: " + p.artistasEnComun.prefix(4).joined(separator: ", "))
                                    .font(.subheadline).foregroundStyle(Tema.secundario)
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                if !p.vibras.isEmpty {
                    // Vibras: insignias compactas en dos columnas (ícono de color, nombre y una línea)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Vibras").titulo()
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(Array(p.vibras.enumerated()), id: \.offset) { _, v in TarjetaVibra(vibra: v) }
                        }
                    }
                    .padding(.horizontal)
                }
                if !p.topCanciones.isEmpty {
                    let cs = p.topCanciones.compactMap(\.cancion)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Canciones más escuchadas").titulo().padding(.horizontal)
                        ListaCanciones(canciones: cs, contexto: "perfil", numerada: true)
                    }
                }
                if !p.topArtistas.isEmpty {
                    Carrusel(titulo: "Artistas favoritos") {
                        ForEach(Array(p.topArtistas.enumerated()), id: \.offset) { _, a in
                            NavigationLink(value: Destino.artista(a.artista)) {
                                VStack(spacing: 6) {
                                    ImagenRemota(ruta: a.portadaUrl, icono: "music.mic", redonda: true).frame(width: 100, height: 100)
                                    Text(a.artista).font(.caption.weight(.semibold)).lineLimit(1)
                                }
                                .frame(width: 100)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !p.topGeneros.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Géneros").titulo()
                        GraficaGeneros(generos: p.topGeneros)
                    }
                    .padding(.horizontal)
                }
                if !p.playlists.isEmpty {
                    Carrusel(titulo: "Playlists públicas") { ForEach(p.playlists) { TarjetaPlaylist(playlist: $0) } }
                }
            }
            .padding(.bottom, 24)
        }
        .refreshable { await cargar() }
    }

    private func cabecera(_ p: Perfil) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: .bottomLeading) {
                Group {
                    if let b = p.banner, !b.isEmpty {
                        ImagenRemota(ruta: b, icono: "photo", posicionVertical: CGFloat(p.bannerPos / 100))
                    } else {
                        LinearGradient(colors: [Tema.lila.opacity(0.6), Tema.celeste.opacity(0.4), Tema.rosa.opacity(0.5)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                }
                .frame(height: 170)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay(alignment: .topTrailing) {
                    if p.esYo {
                        Menu {
                            Button { paraPortada = true; eligiendo = true } label: { Label("Cambiar portada", systemImage: "photo") }
                            if p.banner != nil {
                                Button("Ajustar posición") { posicionPortada = p.bannerPos; ajustandoPortada = true }
                                Button(role: .destructive) { Task { await quitarPortada() } } label: {
                                    Label("Quitar portada", systemImage: "trash")
                                }
                            }
                        } label: {
                            Image(systemName: "camera.fill").padding(10).background(Circle().fill(.black.opacity(0.5)))
                        }
                        .padding(10)
                    }
                }
                Avatar(ruta: p.mini.fotoPerfil, nombre: p.mini.nombre, tamano: 96)
                    .overlay(Circle().stroke(Color.black, lineWidth: 4))
                    .overlay(alignment: .bottomTrailing) {
                        if p.esYo {
                            Button { paraPortada = false; eligiendo = true } label: {
                                Image(systemName: "camera.fill").font(.caption).padding(7)
                                    .background(Circle().fill(Color.tinta)).foregroundStyle(Tema.sobreTinta)
                            }
                        }
                    }
                    .offset(x: 16, y: 48)
            }
            .padding(.bottom, 44)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(p.mini.nombre).font(.system(.title, design: .rounded).weight(.heavy))
                    if p.esYo {
                        Button {
                            nombre = p.mini.nombre
                            editandoNombre = true
                        } label: { Image(systemName: "pencil").foregroundStyle(Tema.secundario) }
                    }
                }
                Text("@\(p.mini.username)" + (p.mini.meSigue && !p.esYo ? " · Te sigue" : ""))
                    .font(.subheadline).foregroundStyle(Tema.secundario)
                if let e = p.estado {
                    Text([e.emoji, e.texto].compactMap { $0 }.joined(separator: " "))
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(Color.tinta.opacity(0.1)))
                }
                if let b = p.biografia, !b.isEmpty { Text(b).font(.subheadline) }
                HStack(spacing: 18) {
                    NavigationLink(value: Destino.personas(username: p.mini.username, seguidores: true)) {
                        Text("**\(p.seguidores)** seguidores")
                    }
                    NavigationLink(value: Destino.personas(username: p.mini.username, seguidores: false)) {
                        Text("**\(p.siguiendo)** siguiendo")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Tema.texto)
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .padding(.horizontal)

            if !p.esYo {
                HStack(spacing: 10) {
                    Button { Task { await seguir(p) } } label: {
                        Text(p.mini.yoSigo ? "Siguiendo" : (p.mini.meSigue ? "Seguir también" : "Seguir"))
                    }
                    .buttonStyle(p.mini.yoSigo ? AnyButtonStyle(BotonSecundario()) : AnyButtonStyle(BotonPrincipal()))
                    if p.mini.amigos {
                        NavigationLink(value: Destino.chat(p.mini.username)) {
                            Label("Mensaje", systemImage: "bubble.left")
                        }
                        .buttonStyle(BotonSecundario())
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func seguir(_ p: Perfil) async {
        do {
            try await API.hacer(p.mini.yoSigo ? "DELETE" : "POST", "/api/perfiles/\(API.segmento(p.mini.username))/seguir")
            await cargar()
        } catch {
            Avisos.compartido.error(error)
        }
    }

    private func subir(_ item: PhotosPickerItem, portada esPortada: Bool) async {
        guard let datos = try? await item.loadTransferable(type: Data.self),
              let jpg = Fotos.jpeg(datos, maximo: esPortada ? 1800 : 600) else { return }
        do {
            let archivo = ArchivoSubida(campo: "file", nombre: esPortada ? "portada.jpg" : "foto.jpg", tipo: "image/jpeg", datos: jpg)
            let r: RespuestaOK = try await API.subir(esPortada ? "/api/perfiles/yo/banner" : "/api/auth/me/foto", archivos: [archivo])
            if !esPortada, let f = r.fotoPerfil, var u = Sesion.compartida.usuario {
                u.fotoPerfil = f
                Sesion.compartida.ponerUsuario(u)
            }
            await cargar()
        } catch {
            Avisos.compartido.error(error)
        }
        foto = nil
    }

    private func quitarPortada() async {
        do {
            try await API.hacer("DELETE", "/api/perfiles/yo/banner")
            await cargar()
        } catch {
            Avisos.compartido.error(error)
        }
    }

    private func guardarNombre() async {
        do {
            let r: RespuestaOK = try await API.enviar("PUT", "/api/auth/me", ["nombreDisplay": nombre.trimmingCharacters(in: .whitespaces)])
            if let u = r.usuario { Sesion.compartida.ponerUsuario(u) }
            await cargar()
        } catch {
            Avisos.compartido.error(error)
        }
    }
}

/// Permite usar dos estilos de botón según el estado.
struct AnyButtonStyle: ButtonStyle {
    private let crear: (Configuration) -> AnyView
    init<S: ButtonStyle>(_ s: S) { crear = { AnyView(s.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { crear(configuration) }
}

/// Seguidores o seguidos de una persona.
struct PersonasVista: View {
    let username: String
    let seguidores: Bool

    var body: some View {
        Cargador(cargar: { () async throws -> [PerfilMini] in
            try await API.get("/api/perfiles/\(API.segmento(username))/\(seguidores ? "seguidores" : "siguiendo")")
        }) { lista, recargar in
            List {
                if lista.isEmpty {
                    Text(seguidores ? "Nadie todavía" : "No sigue a nadie todavía").foregroundStyle(Tema.secundario)
                }
                ForEach(lista) { FilaPersona(persona: $0) }
            }
            .listStyle(.plain)
            .refreshable { await recargar() }
        }
        .navigationTitle(seguidores ? "Seguidores" : "Siguiendo")
    }
}

/// Una vibra del perfil: insignia compacta con su ícono en un círculo de color, el nombre y una línea.
struct TarjetaVibra: View {
    let vibra: Perfil.Vibra

    /// El servidor manda el nombre del ícono de la web; aquí se usa el símbolo equivalente del iPhone.
    static func simbolo(_ icono: String?) -> String {
        switch icono ?? "" {
        case "fire": "flame.fill"
        case "mic": "music.mic"
        case "star": "star.fill"
        case "wave": "waveform"
        case "moon": "moon.stars.fill"
        case "sparkles": "sparkles"
        case "heart": "heart.fill"
        case "sun": "sun.max.fill"
        case "disc": "opticaldisc.fill"
        case "compass": "safari.fill"
        case "clock": "flame"
        default: "music.note"
        }
    }

    var body: some View {
        let (r, g, b) = Tema.colorGenero(vibra.nombre)
        let color = Color(red: r, green: g, blue: b)
        HStack(spacing: 10) {
            Image(systemName: TarjetaVibra.simbolo(vibra.icono))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(Circle().fill(LinearGradient(colors: [color, color.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            VStack(alignment: .leading, spacing: 2) {
                Text(vibra.nombre).font(.subheadline.weight(.bold)).lineLimit(1)
                Text(vibra.descripcion).font(.caption2).foregroundStyle(Tema.secundario).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(color.opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(color.opacity(0.25)))
        .accessibilityElement(children: .combine)
    }
}

/// Géneros del perfil, fácil de leer: el favorito arriba y cada género con su barra y porcentaje.
/// Se omiten las etiquetas genéricas («Music», «Desconocido»…) y los porcentajes se reparten entre los que quedan.
struct GraficaGeneros: View {
    let generos: [Perfil.TopGenero]

    private static let genericos: Set<String> = ["music", "música", "musica", "desconocido", "unknown", "other", "otros", "otro", "varios", ""]

    private var limpios: [(nombre: String, porcentaje: Double)] {
        let validos = generos.filter { !GraficaGeneros.genericos.contains($0.genero.trimmingCharacters(in: .whitespaces).lowercased()) && $0.porcentaje > 0 }
        let suma = validos.reduce(0) { $0 + $1.porcentaje }
        guard suma > 0 else { return [] }
        return validos.prefix(5).map { ($0.genero, $0.porcentaje / suma * 100) }
    }

    private func color(_ nombre: String) -> Color {
        let (r, g, b) = Tema.colorGenero(nombre)
        return Color(red: r, green: g, blue: b)
    }

    var body: some View {
        let lista = limpios
        VStack(alignment: .leading, spacing: 14) {
            if let primero = lista.first {
                HStack(spacing: 12) {
                    Image(systemName: "crown.fill").font(.title3).foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(color(primero.nombre)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tu género favorito").font(.caption).foregroundStyle(Tema.secundario)
                        Text(primero.nombre).font(.title3.weight(.bold)).lineLimit(1)
                    }
                    Spacer()
                    Text("\(Int(primero.porcentaje.rounded()))%").font(.title3.weight(.heavy).monospacedDigit())
                        .foregroundStyle(color(primero.nombre))
                }
            }
            ForEach(Array(lista.enumerated()), id: \.offset) { i, g in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(i + 1). \(g.nombre)").font(.subheadline.weight(.semibold)).lineLimit(1)
                        Spacer()
                        Text("\(Int(g.porcentaje.rounded()))%").font(.subheadline.monospacedDigit()).foregroundStyle(Tema.secundario)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.tinta.opacity(0.08))
                            Capsule().fill(LinearGradient(colors: [color(g.nombre), color(g.nombre).opacity(0.65)], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(8, geo.size.width * g.porcentaje / 100))
                        }
                    }
                    .frame(height: 8)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Tema.tarjeta))
    }
}

// MARK: - Extras del perfil (3.48)

enum Insignias {
    static func simbolo(_ web: String) -> String {
        switch web {
        case "fire": return "flame.fill"
        case "clock": return "clock.fill"
        case "headphones": return "headphones"
        case "compass": return "safari.fill"
        case "sparkles": return "sparkles"
        case "heart": return "heart.fill"
        case "list": return "list.bullet"
        case "users": return "person.2.fill"
        case "star": return "star.fill"
        case "moon": return "moon.fill"
        case "sun": return "sun.max.fill"
        default: return "rosette"
        }
    }
}

extension Color {
    /// Color desde «#rrggbb» (gris si no se puede leer).
    init(hexCadena: String?) {
        let h = (hexCadena ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard h.count == 6, let v = UInt32(h, radix: 16) else { self = .gray; return }
        self = Color(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

/// Tarjeta para compartir el perfil con su código QR.
struct QRPerfilHoja: View {
    let perfil: Perfil
    private var url: String { Sesion.compartida.servidor + "/#/u/" + perfil.mini.username }
    var body: some View {
        VStack(spacing: 14) {
            Text(perfil.mini.nombre).font(.title.weight(.heavy))
            Text("@" + perfil.mini.username).foregroundStyle(.white.opacity(0.7))
            if let a = perfil.aura { Text(a.nombre).font(.subheadline.weight(.bold)).padding(.horizontal, 12).padding(.vertical, 5).background(Capsule().fill(.white.opacity(0.16))) }
            if let img = CodigoQR.imagen(url) {
                Image(uiImage: img).interpolation(.none).resizable().frame(width: 200, height: 200)
                    .padding(12).background(RoundedRectangle(cornerRadius: 18).fill(.white))
            }
            Text("Escanea para ver el perfil en SpaceMusic").font(.footnote).foregroundStyle(.white.opacity(0.7))
            ShareLink(item: URL(string: url) ?? URL(string: "https://spacemusic.app")!) { Label("Compartir enlace", systemImage: "square.and.arrow.up") }
                .buttonStyle(.borderedProminent)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [Color(hexCadena: perfil.aura?.colores.first ?? "#7c3aed"), Color(hexCadena: perfil.aura?.colores.last ?? "#ec4899"), .black], startPoint: .topLeading, endPoint: .bottom).ignoresSafeArea())
        .presentationDetents([.large])
    }
}

enum CodigoQR {
    static func imagen(_ texto: String) -> UIImage? {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(texto.utf8), forKey: "inputMessage")
        f.setValue("M", forKey: "inputCorrectionLevel")
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Editor de los extras: estado, canción del momento, artistas fijados y aura visible.
struct PersonalizarPerfilHoja: View {
    let perfil: Perfil
    @Environment(\.dismiss) private var cerrar
    @State private var estado = ""
    @State private var emoji = ""
    @State private var horas = 0
    @State private var cancion: Cancion?
    @State private var artistas: [String] = []
    @State private var mostrarAura = true
    @State private var inicio: Double = 0
    @State private var duracion = 30
    @State private var probando = false
    @State private var buscar = ""
    @State private var resultados: [Cancion] = []
    private let emojis = ["", "🎧", "🔥", "💜", "😴", "🎉", "🚗", "📚", "🏋️", "☕", "🌙"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Estado") {
                    Picker("Emoji", selection: $emoji) { ForEach(emojis, id: \.self) { Text($0.isEmpty ? "Sin emoji" : $0).tag($0) } }
                    TextField("¿Qué andas escuchando o haciendo?", text: $estado)
                    Picker("Dura", selection: $horas) {
                        Text("Sin fecha").tag(0); Text("4 horas").tag(4); Text("Hoy").tag(24); Text("Esta semana").tag(168)
                    }
                }
                Section("Canción del momento") {
                    if let c = cancion {
                        HStack { Text(c.nombre + " · " + c.artista).lineLimit(1); Spacer(); Button("Quitar") { cancion = nil }.buttonStyle(.borderless) }
                        Picker("Cuánto suena", selection: $duracion) { Text("30 segundos").tag(30); Text("45 segundos").tag(45) }
                            .pickerStyle(.segmented)
                        let maximo = Double(max(0, c.duracionSegundos - duracion))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Parte de la canción: desde \(Formato.duracion(Int(inicio))) hasta \(Formato.duracion(min(c.duracionSegundos, Int(inicio) + duracion)))").font(.footnote)
                            Slider(value: $inicio, in: 0...max(1, maximo), step: 1)
                        }
                        Button(probando ? "Detener" : "Escuchar esa parte") {
                            if probando { Reproductor.compartido.pausar(); probando = false }
                            else { probando = true; MomentoPerfil.sonar(c, inicio: Int(inicio), duracion: duracion) { probando = false } }
                        }.buttonStyle(.borderless)
                    }
                    if let actual = Reproductor.compartido.actual, actual.id > 0 {
                        Button("Usar la que suena: " + actual.nombre) { cancion = actual }
                    }
                    TextField("Buscar canción…", text: $buscar)
                        .onChange(of: buscar) { _, q in Task { await buscarCanciones(q) } }
                    ForEach(resultados.prefix(6)) { c in
                        Button { cancion = c; buscar = ""; resultados = [] } label: { Text(c.nombre + " · " + c.artista).lineLimit(1) }
                    }
                }
                Section {
                    ForEach(sugeridos, id: \.self) { a in
                        Button {
                            if let i = artistas.firstIndex(of: a) { artistas.remove(at: i) } else if artistas.count < 3 { artistas.append(a) }
                        } label: {
                            HStack { Text(a).foregroundStyle(Tema.texto); Spacer(); if artistas.contains(a) { Image(systemName: "checkmark") } }
                        }
                    }
                } header: { Text("Artistas fijados (hasta 3)") }
                Section { Toggle("Mostrar mi aura musical a los demás", isOn: $mostrarAura) }
            }
            .navigationTitle("Personaliza tu perfil")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { cerrar() } }
                ToolbarItem(placement: .confirmationAction) { Button("Guardar") { Task { await guardar() } } }
            }
            .onAppear {
                estado = perfil.estado?.texto ?? ""
                emoji = perfil.estado?.emoji ?? ""
                cancion = perfil.cancionMomento
                inicio = Double(perfil.momentoInicio)
                duracion = perfil.momentoDuracion
                artistas = perfil.artistasFijados.map(\.nombre)
            }
        }
    }

    private var sugeridos: [String] {
        var vistos = Set<String>()
        return (artistas + perfil.topArtistas.map(\.artista)).filter { !$0.isEmpty && vistos.insert($0).inserted }.prefix(12).map { $0 }
    }

    private func buscarCanciones(_ q: String) async {
        guard q.count >= 2 else { resultados = []; return }
        struct R: Decodable { let canciones: [Cancion] }
        if let r: R = try? await API.get("/api/buscar?q=" + (q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q)), buscar == q { resultados = r.canciones }
    }

    private func guardar() async {
        var cuerpo: [String: Any] = ["artistasFijados": artistas, "mostrarAura": mostrarAura]
        let t = estado.trimmingCharacters(in: .whitespaces)
        cuerpo["estado"] = t.isEmpty ? NSNull() : ["texto": t, "emoji": emoji.isEmpty ? NSNull() : emoji, "horas": horas] as [String: Any]
        cuerpo["cancionMomento"] = cancion.map { $0.id as Any } ?? NSNull()
        cuerpo["momentoInicio"] = Int(inicio)
        cuerpo["momentoDuracion"] = duracion
        do {
            try await API.hacer("PUT", "/api/perfiles/yo/extras", cuerpo)
            Avisos.compartido.mostrar("Perfil actualizado")
            cerrar()
        } catch { Avisos.compartido.error(error) }
    }
}

/// Canción del momento: suena solo la parte elegida (30 o 45 segundos) y se detiene sola.
@MainActor
enum MomentoPerfil {
    private static var turno = UUID()
    static func sonar(_ c: Cancion, inicio: Int, duracion: Int, alTerminar: (() -> Void)? = nil) {
        let r = Reproductor.compartido
        r.reproducir([c], desde: 0, contexto: "perfil")
        let t = UUID(); turno = t
        Task { @MainActor in
            // Espera a que cargue y salta a la parte elegida
            for _ in 0..<40 {
                if r.actual?.id == c.id, r.duracion > 0 { break }
                try? await Task.sleep(for: .milliseconds(150))
            }
            if inicio > 0 { r.buscar(Double(inicio)) }
            try? await Task.sleep(for: .seconds(Double(duracion)))
            if turno == t, r.actual?.id == c.id, r.contexto == "perfil" { r.pausar() }
            if turno == t { alTerminar?() }
        }
    }
}
