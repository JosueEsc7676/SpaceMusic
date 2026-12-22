import SwiftUI

/// Pestañas de la app con el mini reproductor encima.
struct Principal: View {
    @State private var nav = Navegacion.compartida
    @State private var eventos = Eventos.compartido
    @State private var reproductor = Reproductor.compartido
    @State private var avisos = Avisos.compartido
    @State private var conexion = Conexion.compartida
    @State private var altoBarra: CGFloat = 0
    @State private var barra = EstadoBarra.compartido
    /// Dónde va la lupa (Ajustes → Apariencia): en la barra, siempre separada o arriba de las pantallas.
    private let buscador = UserDefaults.standard.string(forKey: "buscador") ?? "barra"
    /// Personalizar → Barra de navegación.
    private let ocultarMensajes = P.si("ocultarMensajes", false)
    private let globos = P.si("globos")

    init() {
        // Iconos de la barra en color (diseño clásico; en el de vidrio el sistema usa el color de la app al elegir)
        if Tema.iconosColor { UITabBar.appearance().unselectedItemTintColor = UIColor(Tema.celeste).withAlphaComponent(0.55) }
    }

    var body: some View {
        conCristal
        // Pantalla completa como Apple Music y Spotify (sin la tarjeta de hoja ni bandas arriba y abajo).
        // Se cierra deslizando hacia abajo; el fondo transparente deja ver la app mientras se arrastra.
        .fullScreenCover(isPresented: $nav.reproductorAbierto) {
            ReproductorVista()
                .presentationBackground(.clear)
        }
        .sheet(isPresented: $nav.verActualizacion) { ActualizacionVista() }
        .hojasGlobales(activas: !nav.reproductorAbierto)
        .task { await arrancar() }
        .onChange(of: RadioIA.compartida.alAire) { _, habla in if habla { nav.reproductorAbierto = true } }
    }

    /// Liquid Glass (iOS 26): como Apple Music, al bajar la barra se separa en tres piezas: el círculo de la pestaña,
    /// el mini reproductor y el círculo de la lupa. Al subir vuelve a ser una sola barra.
    @ViewBuilder
    private var conCristal: some View {
        if #available(iOS 26, *), Cristal.activo {
            pestanasConLupa.modifier(AccesorioReproductor(hayCancion: reproductor.actual != nil, visible: eventos.chatAbierto == nil))
                .tabBarMinimizeBehavior(P.si("barraMinimizar") ? .onScrollDown : .never)
        } else {
            pestanas
        }
    }

    private var pestanas: some View {
        TabView(selection: $nav.pestana) {
            pila(.inicio) { InicioVista() }
                .tabItem { Label("Inicio", systemImage: "house.fill") }
                .tag(Pestana.inicio)
            if buscador != "arriba" {
                pila(.buscar) { BuscarVista() }
                    .tabItem { Label("Buscar", systemImage: "magnifyingglass") }
                    .tag(Pestana.buscar)
            }
            pila(.biblioteca) { BibliotecaVista() }
                .tabItem { Label("Biblioteca", systemImage: "square.stack.fill") }
                .tag(Pestana.biblioteca)
            if !ocultarMensajes {
                pila(.mensajes) { MensajesVista() }
                    .tabItem { Label("Mensajes", systemImage: "bubble.left.and.bubble.right.fill") }
                    .tag(Pestana.mensajes)
                    .badge(globos ? eventos.mensajesSinLeer : 0)
            }
            pila(.perfil) { MiPerfilVista() }
                .tabItem { Label("Tú", systemImage: "person.crop.circle.fill") }
                .tag(Pestana.perfil)
                .badge(globos ? eventos.notificacionesSinLeer : 0)
        }
    }

    /// iOS 26, como en la web: la lupa va DENTRO de la barra; solo mientras se desliza hacia abajo (barra minimizada)
    /// se aparta en su propio círculo a la derecha (tres piezas: pestaña, reproductor y lupa). Al volver a subir,
    /// regresa a la barra. Se logra dándole a Buscar el rol de búsqueda solo mientras la barra está minimizada.
    @available(iOS 26, *)
    private var pestanasConLupa: some View {
        TabView(selection: $nav.pestana) {
            Tab("Inicio", systemImage: "house.fill", value: Pestana.inicio) { pila(.inicio) { InicioVista() } }
            Tab("Biblioteca", systemImage: "square.stack.fill", value: Pestana.biblioteca) { pila(.biblioteca) { BibliotecaVista() } }
            if !ocultarMensajes {
                Tab("Mensajes", systemImage: "bubble.left.and.bubble.right.fill", value: Pestana.mensajes) { pila(.mensajes) { MensajesVista() } }
                    .badge(globos ? eventos.mensajesSinLeer : 0)
            }
            Tab("Tú", systemImage: "person.crop.circle.fill", value: Pestana.perfil) { pila(.perfil) { MiPerfilVista() } }
                .badge(globos ? eventos.notificacionesSinLeer : 0)
            if buscador != "arriba" {
                Tab("Buscar", systemImage: "magnifyingglass", value: Pestana.buscar,
                    role: buscador == "separado" || barra.minimizada ? .search : nil) { pila(.buscar) { BuscarVista() } }
            }
        }
    }

    private func arrancar() async {
            Descargas.compartido.cargar()
            Reproductor.compartido.restaurar()
            Despertador.compartido.vigilar()
            // Personalizar → Pestaña al abrir la app
            switch P.txt("pestanaInicial", "inicio") {
            case "biblioteca": nav.pestana = .biblioteca
            case "mensajes" where !ocultarMensajes: nav.pestana = .mensajes
            case "perfil": nav.pestana = .perfil
            case "buscar" where buscador != "arriba": nav.pestana = .buscar
            default: break
            }
            if !conexion.disponible { nav.pestana = .biblioteca }
            await Biblioteca.compartida.renovarSesionSiHaceFalta()
            guard !Task.isCancelled, Sesion.compartida.conectado else { return }
            // Se guarda la dirección de respaldo por si un día la principal no responde
            Task { await Respaldo.recordar(); await Casa.revisar() }
            Eventos.compartido.conectar()
            await EscuchaJuntos.compartida.retomar()
            Eventos.pedirPermiso()
            await Biblioteca.compartida.cargar()
            if await GustosHoja.debePreguntar() {
                Hojas.compartidas.gustosInicial = true
                Hojas.compartidas.gustos = true
            }
    }

    private func pila<V: View>(_ p: Pestana, @ViewBuilder _ raiz: () -> V) -> some View {
        NavigationStack(path: nav.ruta(p)) {
            raiz()
                .fondoTema()
                .toolbar {
                    // Buscador arriba: la lupa en la esquina de cada pantalla principal
                    if buscador == "arriba", p != .buscar {
                        ToolbarItem(placement: .topBarLeading) {
                            NavigationLink { BuscarVista().fondoTema() } label: { Image(systemName: "magnifyingglass") }
                                .accessibilityLabel("Buscar")
                        }
                    }
                }
                .destinos()
        }
        // Las listas de cualquier pantalla (también las abiertas dentro de la pestaña) terminan por encima
        // del mini reproductor: el margen se mide con la barra real, así el último elemento siempre se puede tocar.
        .contentMargins(.bottom, altoBarra, for: .scrollContent)
        .overlay(alignment: .bottom) {
            barraInferior
                .background { GeometryReader { g in Color.clear.preference(key: AltoBarraInferior.self, value: g.size.height) } }
                .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        .onPreferenceChange(AltoBarraInferior.self) { altoBarra = $0 }
    }

    private var barraInferior: some View {
            VStack(spacing: 8) {
                // Solo sin internet: si lo que falla es el servidor, la app se ve igual (la música sigue desde el iPhone)
                if !conexion.disponible {
                    // Botón (no NavigationLink): la barra queda fuera de la pila de navegación.
                    Button { Navegacion.compartida.pestana = .biblioteca } label: {
                        Label("Sin conexión · Tu música descargada", systemImage: "wifi.slash").font(.caption)
                    }
                }
                if let t = avisos.texto {
                    HStack(spacing: 12) {
                        Text(t).font(.subheadline.weight(.medium))
                        if let a = avisos.accion {
                            Button(a.titulo) { avisos.ejecutarAccion() }
                                .font(.subheadline.weight(.bold)).foregroundStyle(Tema.celeste)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Capsule().fill(Tema.superficie))
                    .contentShape(Capsule())
                    .onTapGesture { avisos.ejecutarAccion() }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if reproductor.actual != nil, eventos.chatAbierto == nil, !Cristal.activo {
                    MiniReproductor()
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.vertical, avisos.texto != nil || (reproductor.actual != nil && eventos.chatAbierto == nil && !Cristal.activo) ? 4 : 0)
            // Fondo hasta la barra de pestañas: las filas ya no asoman entre el mini reproductor y las pestañas.
            .background(alignment: .bottom) {
                if reproductor.actual != nil, eventos.chatAbierto == nil, !Cristal.activo {
                    LinearGradient(stops: [.init(color: Tema.fondo.opacity(0), location: 0), .init(color: Tema.fondo.opacity(0.92), location: 0.35),
                                           .init(color: Tema.fondo, location: 1)], startPoint: .top, endPoint: .bottom)
                        .allowsHitTesting(false)
                }
            }
            .animation(.spring(duration: 0.3), value: avisos.texto)
            .animation(.spring(duration: 0.3), value: reproductor.actual?.id)
    }
}

/// Alto de la barra inferior (aviso + mini reproductor) para reservar ese espacio en las listas.
private struct AltoBarraInferior: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Barra pequeña con la canción que suena.
struct MiniReproductor: View {
    @State private var r = Reproductor.compartido
    @State private var biblioteca = Biblioteca.compartida
    @State private var dispositivos = false
    @Environment(\.accessibilityReduceMotion) private var reducirMovimiento

    var body: some View {
        if let c = r.actual {
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    Button { Navegacion.compartida.reproductorAbierto = true } label: {
                        HStack(spacing: 10) {
                            PortadaSuave(ruta: c.portadaUrl, tamano: 42, radio: 6)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.nombre).font(.subheadline.weight(.semibold)).lineLimit(1)
                                if let d = r.remoto {
                                    // Como Spotify Connect: la música suena en otro dispositivo y se controla desde aquí
                                    Label("En \(d.nombre)", systemImage: "hifispeaker.fill")
                                        .font(.caption.weight(.semibold)).foregroundStyle(Color.tinta).lineLimit(1)
                                } else {
                                    Text(c.artista).font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Abrir reproductor: \(c.nombre)")
                    if P.si("miniDispositivos") { Button { dispositivos = true } label: {
                        Image(systemName: r.remoto != nil ? "hifispeaker.fill" : "airplayaudio").frame(width: 36, height: 40)
                            // Punto: está sonando música en otro de tus dispositivos (se puede controlar desde aquí)
                            .overlay(alignment: .topTrailing) {
                                if r.remoto == nil, ControlRemoto.compartido.sonandoEnOtro != nil {
                                    Circle().fill(Tema.celeste).frame(width: 7, height: 7).offset(x: -4, y: 6)
                                }
                            }
                    }
                    .accessibilityLabel(ControlRemoto.compartido.sonandoEnOtro.map { "Dispositivos y SyncPlay. Sonando en \($0.nombre)" } ?? "Dispositivos y SyncPlay") }
                    if P.si("miniCorazon") { Button { biblioteca.alternarFavorito(c) } label: {
                        Image(systemName: biblioteca.esFavorita(c.id) ? "heart.fill" : "heart")
                            .foregroundStyle(biblioteca.esFavorita(c.id) ? Tema.rosa : Tema.texto)
                            .frame(width: 36, height: 40)
                    } }
                    Button { r.alternar() } label: {
                        Group {
                            if r.esperaVisible && !r.sonando { ProgressView() } else {
                                Image(systemName: r.sonando ? "pause.fill" : "play.fill")
                            }
                        }
                        .font(.title3)
                        .frame(width: 40, height: 40)
                    }
                    if P.si("miniSiguiente") { Button { r.siguiente() } label: {
                        Image(systemName: "forward.fill").font(.body).frame(width: 36, height: 40)
                    } }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                ProgressView(value: r.duracion > 0 ? min(r.tiempo / r.duracion, 1) : 0)
                    .progressViewStyle(.linear)
                    .tint(Color.tinta)
                    .scaleEffect(x: 1, y: 0.6)
                    .modifier(Parpadeo(activo: r.mezclando != nil && !reducirMovimiento))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Tema.superficie)
                    .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
            )
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .sheet(isPresented: $dispositivos) { DispositivosVista() }
            .gesture(DragGesture(minimumDistance: 20).onEnded { g in
                if g.translation.width < -60 { r.siguiente() }
                else if g.translation.width > 60 { r.anterior() }
                else if g.translation.height < -30 { Navegacion.compartida.reproductorAbierto = true }
            })
        }
    }
}
