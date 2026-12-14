import SwiftUI

/// Pestañas de la app con el mini reproductor encima.
struct Principal: View {
    @State private var nav = Navegacion.compartida
    @State private var eventos = Eventos.compartido
    @State private var reproductor = Reproductor.compartido
    @State private var avisos = Avisos.compartido
    @State private var conexion = Conexion.compartida
    @State private var altoBarra: CGFloat = 0

    var body: some View {
        conCristal(pestanas)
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

    /// Liquid Glass (iOS 26): barra de pestañas de vidrio con el mini reproductor sobre ella.
    @ViewBuilder
    private func conCristal<V: View>(_ v: V) -> some View {
        if #available(iOS 26, *), Cristal.activo {
            // Como Apple Music: al bajar la barra se encoge (el mini reproductor queda junto a ella) y al subir vuelve.
            // Buscar queda dentro de la barra; al minimizarla, la lupa aparece junto al mini reproductor.
            v.modifier(AccesorioReproductor(hayCancion: reproductor.actual != nil, visible: eventos.chatAbierto == nil))
                .tabBarMinimizeBehavior(.onScrollDown)
        } else {
            v
        }
    }

    private var pestanas: some View {
        TabView(selection: $nav.pestana) {
            pila(.inicio) { InicioVista() }
                .tabItem { Label("Inicio", systemImage: "house.fill") }
                .tag(Pestana.inicio)
            pila(.buscar) { BuscarVista() }
                .tabItem { Label("Buscar", systemImage: "magnifyingglass") }
                .tag(Pestana.buscar)
            pila(.biblioteca) { BibliotecaVista() }
                .tabItem { Label("Biblioteca", systemImage: "square.stack.fill") }
                .tag(Pestana.biblioteca)
            pila(.mensajes) { MensajesVista() }
                .tabItem { Label("Mensajes", systemImage: "bubble.left.and.bubble.right.fill") }
                .tag(Pestana.mensajes)
                .badge(eventos.mensajesSinLeer)
            pila(.perfil) { MiPerfilVista() }
                .tabItem { Label("Tú", systemImage: "person.crop.circle.fill") }
                .tag(Pestana.perfil)
                .badge(eventos.notificacionesSinLeer)
        }
    }

    /// iOS 26: la lupa es una pestaña aparte (rol de búsqueda), a la derecha del mini reproductor al minimizar la barra.
    @available(iOS 26, *)
    private var pestanasConLupa: some View {
        TabView(selection: $nav.pestana) {
            Tab("Inicio", systemImage: "house.fill", value: Pestana.inicio) { pila(.inicio) { InicioVista() } }
            Tab("Biblioteca", systemImage: "square.stack.fill", value: Pestana.biblioteca) { pila(.biblioteca) { BibliotecaVista() } }
            Tab("Mensajes", systemImage: "bubble.left.and.bubble.right.fill", value: Pestana.mensajes) { pila(.mensajes) { MensajesVista() } }
                .badge(eventos.mensajesSinLeer)
            Tab("Tú", systemImage: "person.crop.circle.fill", value: Pestana.perfil) { pila(.perfil) { MiPerfilVista() } }
                .badge(eventos.notificacionesSinLeer)
            Tab("Buscar", systemImage: "magnifyingglass", value: Pestana.buscar, role: .search) { pila(.buscar) { BuscarVista() } }
        }
    }

    private func arrancar() async {
            Descargas.compartido.cargar()
            Reproductor.compartido.restaurar()
            Despertador.compartido.vigilar()
            if !conexion.disponible { nav.pestana = .biblioteca }
            await Biblioteca.compartida.renovarSesionSiHaceFalta()
            guard !Task.isCancelled, Sesion.compartida.conectado else { return }
            // Se guarda la dirección de respaldo por si un día la principal no responde
            Task { await Respaldo.recordar(); await Casa.revisar() }
            Eventos.compartido.conectar()
            await EscuchaJuntos.compartida.retomar()
            Eventos.pedirPermiso()
            await Biblioteca.compartida.cargar()
            // Descargas automáticas (Wi-Fi y cargando): se revisa ahora y cada 10 minutos mientras la app está abierta
            Task { @MainActor in
                while !Task.isCancelled {
                    await DescargasAutomaticas.revisar()
                    try? await Task.sleep(for: .seconds(600))
                }
            }
            if await GustosHoja.debePreguntar() {
                Hojas.compartidas.gustosInicial = true
                Hojas.compartidas.gustos = true
            }
    }

    private func pila<V: View>(_ p: Pestana, @ViewBuilder _ raiz: () -> V) -> some View {
        NavigationStack(path: nav.ruta(p)) {
            raiz()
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
                    .background(Capsule().fill(Color(white: 0.18)))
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
                    LinearGradient(stops: [.init(color: .black.opacity(0), location: 0), .init(color: .black.opacity(0.92), location: 0.35),
                                           .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom)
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
                                        .font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                } else {
                                    Text(c.artista).font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Abrir reproductor: \(c.nombre)")
                    Button { dispositivos = true } label: {
                        Image(systemName: r.remoto != nil ? "hifispeaker.fill" : "airplayaudio").frame(width: 36, height: 40)
                            // Punto: está sonando música en otro de tus dispositivos (se puede controlar desde aquí)
                            .overlay(alignment: .topTrailing) {
                                if r.remoto == nil, ControlRemoto.compartido.sonandoEnOtro != nil {
                                    Circle().fill(Tema.celeste).frame(width: 7, height: 7).offset(x: -4, y: 6)
                                }
                            }
                    }
                    .accessibilityLabel(ControlRemoto.compartido.sonandoEnOtro.map { "Dispositivos y SyncPlay. Sonando en \($0.nombre)" } ?? "Dispositivos y SyncPlay")
                    Button { biblioteca.alternarFavorito(c) } label: {
                        Image(systemName: biblioteca.esFavorita(c.id) ? "heart.fill" : "heart")
                            .foregroundStyle(biblioteca.esFavorita(c.id) ? Tema.rosa : Tema.texto)
                            .frame(width: 36, height: 40)
                    }
                    Button { r.alternar() } label: {
                        Group {
                            if r.esperaVisible && !r.sonando { ProgressView() } else {
                                Image(systemName: r.sonando ? "pause.fill" : "play.fill")
                            }
                        }
                        .font(.title3)
                        .frame(width: 40, height: 40)
                    }
                    Button { r.siguiente() } label: {
                        Image(systemName: "forward.fill").font(.body).frame(width: 36, height: 40)
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                ProgressView(value: r.duracion > 0 ? min(r.tiempo / r.duracion, 1) : 0)
                    .progressViewStyle(.linear)
                    .tint(r.mezclando != nil ? .mint : .white)
                    .scaleEffect(x: 1, y: 0.6)
                    .modifier(Parpadeo(activo: r.mezclando != nil && !reducirMovimiento))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(white: 0.13))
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
