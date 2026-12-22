import AVKit
import CoreImage
import MediaPlayer
import SwiftUI

/// Reproductor a pantalla completa con el estilo de Apple Music:
/// portada a todo el ancho (desde arriba del todo) que se funde con el color de la canción, título y menú,
/// barra de tiempo, tres controles grandes, volumen del sistema y abajo Letra · AirPlay · Cola.
/// Se cierra deslizando hacia abajo. Aleatorio, repetir y radio viven en la cola; el resto, en el menú "…".
struct ReproductorVista: View {
    enum Panel { case portada, letra, cola }

    @State private var radio = RadioIA.compartida
    @State private var r = Reproductor.compartido
    @State private var biblioteca = Biblioteca.compartida
    @State private var letras = Letras.compartido
    @State private var panel: Panel = .portada
    @State private var arrastrando: Double?
    @State private var colores = ColoresPortada.neutros
    @State private var desplazamiento: CGFloat = 0
    @State private var altoControles: CGFloat = 340
    @State private var dispositivos = false
    @State private var letraAmpliada = false
    @State private var ajusteSincronia = false
    @State private var estiloBloqueo = false
    @State private var acerca = false
    @State private var pedidoDJ = false
    @Environment(\.accessibilityReduceMotion) private var reducirMovimiento

    var body: some View {
        GeometryReader { espacio in
            let altoPantalla = espacio.size.height + espacio.safeAreaInsets.top + espacio.safeAreaInsets.bottom
            let ocupadoAbajo = altoControles + espacio.safeAreaInsets.bottom
            // El fondo va detrás como capa aparte: ocupa toda la pantalla sin agrandar el contenido,
            // así los botones de abajo (Letra · AirPlay · Cola) siempre quedan a la vista.
            Group {
                if let c = r.actual {
                    if espacio.size.width > espacio.size.height {
                        horizontal(c, espacio.size)
                    } else {
                        vertical(c)
                    }
                } else {
                    EstadoVista(icono: "music.note", titulo: "No suena nada")
                }
            }
            .frame(width: espacio.size.width, height: espacio.size.height, alignment: .top)
            .overlay { if radio.alAire { presentacionDJ } }
            .overlay(alignment: .top) { agarradera }
            // Sonando con el DJ: la pastilla «DJ · Nova» queda arriba (tocar = cambiar de onda; mantener = pedirle algo)
            .background(alignment: .top) {
                fondo(ancho: espacio.size.width, alto: altoPantalla, ocupadoAbajo: ocupadoAbajo, horizontal: espacio.size.width > espacio.size.height)
            }
        }
        .background(colores.fondo.ignoresSafeArea())
        .offset(y: desplazamiento)
        .preferredColorScheme(.dark)
        .onAppear { desplazamiento = 0 }
        .onChange(of: r.actual?.id) { _, _ in arrastrando = nil }
        .onPreferenceChange(AltoControlesReproductor.self) { if $0 > 0 { altoControles = $0 } }
        .task(id: r.actual?.portadaUrl) { await calcularColores() }
        .accessibilityAction(.escape) { cerrar() }
        .sheet(isPresented: $dispositivos) { DispositivosVista() }
        .sheet(isPresented: $ajusteSincronia) { AjustarSincroniaVista() }
        .sheet(isPresented: $estiloBloqueo) { EstiloBloqueoVista() }
        .sheet(isPresented: $pedidoDJ) { PedidoDJHoja() }
        .fullScreenCover(isPresented: $acerca) { if let c = r.actual { AcercaCancionVista(cancion: c) } }
        .fullScreenCover(isPresented: $letraAmpliada) { if let c = r.actual { LetraAmpliadaVista(cancion: c) } }
        .hojasGlobales()
    }

    private var pastillaDJ: some View {
        HStack(spacing: 8) {
            Text("DJ").font(.system(size: 13, weight: .black))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(LinearGradient(colors: [Color(red: 0.13, green: 0.83, blue: 0.93), Color(red: 0.55, green: 0.36, blue: 0.96), Color(red: 0.93, green: 0.28, blue: 0.6)], startPoint: .leading, endPoint: .trailing)))
            Text(radio.djPreparando ? "Nova está cambiando de onda…" : "Nova · toca para cambiar de onda").font(.footnote.weight(.semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { Task { await radio.cambiarOnda() } }
        .onLongPressGesture(minimumDuration: 0.5) { pedidoDJ = true }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("DJ Nova: cambiar de onda")
    }

    /// Mientras Nova habla: su fondo vivo, ondas y lo que dice (subtítulos), como el DJ de Spotify.
    private var presentacionDJ: some View {
        VStack(spacing: 22) {
            Spacer()
            Text("DJ").font(.system(size: 22, weight: .black)).padding(.horizontal, 14).padding(.vertical, 6)
                .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 10))
            OndasDJ(activa: true, color: Tema.nova).frame(width: 110, height: 60)
            Text("Nova").font(.system(size: 54, weight: .black)).tracking(-2)
            ScrollView { Text(radio.djTexto).font(.title3.weight(.semibold)).multilineTextAlignment(.center).frame(maxWidth: .infinity) }
                .frame(maxHeight: 220)
            Button { radio.omitirLocucion() } label: {
                Text("Seguir con la música").font(.headline).foregroundStyle(.black).padding(.horizontal, 22).frame(height: 46).background(.white, in: Capsule())
            }
            Spacer()
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FondoDJ(rapido: true).ignoresSafeArea())
        .foregroundStyle(.white)
    }

    // MARK: - Cerrar deslizando

    private func cerrar() { Navegacion.compartida.reproductorAbierto = false }

    /// Arrastrar hacia abajo cierra; hacia los lados (solo sobre la portada) cambia de canción.
    private func gestoArrastre(cambiarCancion: Bool) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { g in
                if g.translation.height > 0, abs(g.translation.height) > abs(g.translation.width) {
                    desplazamiento = g.translation.height
                }
            }
            .onEnded { g in
                let vertical = abs(g.translation.height) > abs(g.translation.width)
                if vertical, desplazamiento > 140 || g.predictedEndTranslation.height > 420 {
                    cerrar()
                } else {
                    withAnimation(.spring(duration: 0.35)) { desplazamiento = 0 }
                    if cambiarCancion, !vertical {
                        if g.translation.width < -60 { r.siguiente() }
                        if g.translation.width > 60 { r.anterior() }
                    }
                }
            }
    }

    private var agarradera: some View {
        Capsule()
            .fill(.white.opacity(0.45))
            .frame(width: 38, height: 5)
            .frame(maxWidth: .infinity, minHeight: 30)
            .contentShape(Rectangle())
            .gesture(gestoArrastre(cambiarCancion: false))
            .accessibilityElement()
            .accessibilityLabel("Cerrar reproductor")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { cerrar() }
    }

    // MARK: - Distribución

    private func vertical(_ c: Cancion) -> some View {
        VStack(spacing: 0) {
            if panel == .portada {
                // Hueco transparente: la portada se ve detrás (ver `fondo`) y se funde con los controles.
                Color.clear
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(gestoArrastre(cambiarCancion: true))
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    infoCancion(c)
                    LetraBreve { withAnimation(.spring(duration: 0.4)) { panel = .letra } }
                    controles(c)
                }
                .padding(.horizontal, 26)
                .padding(.bottom, 8)
                .background { GeometryReader { g in Color.clear.preference(key: AltoControlesReproductor.self, value: g.size.height) } }
            } else {
                cabeceraCompacta(c)
                    .padding(.horizontal, 26)
                    .padding(.top, 30)
                    .contentShape(Rectangle())
                    .gesture(gestoArrastre(cambiarCancion: false))
                Group {
                    if panel == .letra { LetraCompleta() } else { ColaVista() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .mask(desvanecido)
                .transition(.opacity)
                controles(c)
                    .padding(.horizontal, 26)
                    .padding(.bottom, 8)
            }
        }
    }

    private func horizontal(_ c: Cancion, _ tamano: CGSize) -> some View {
        HStack(spacing: 24) {
            Group {
                switch panel {
                case .portada:
                    PortadaSuave(ruta: c.portadaUrl, tamano: max(0, min(tamano.height - 40, tamano.width * 0.42)), radio: 12)
                        .shadow(color: .black.opacity(0.45), radius: 20, y: 10)
                        .gesture(gestoArrastre(cambiarCancion: true))
                case .letra: LetraCompleta().mask(desvanecido)
                case .cola: ColaVista().mask(desvanecido)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    infoCancion(c)
                    controles(c)
                }
                .padding(.vertical, 20)
            }
            .frame(width: max(260, tamano.width * 0.44))
        }
        .padding(.horizontal, 24)
    }

    /// Fondo de toda la pantalla (incluidas la barra de estado y la del inicio).
    /// En modo portada, la imagen ocupa todo el ancho desde arriba y llega hasta justo encima del título,
    /// donde se desvanece en el color de la canción (como Apple Music).
    private func fondo(ancho: CGFloat, alto: CGFloat, ocupadoAbajo: CGFloat, horizontal: Bool) -> some View {
        ZStack(alignment: .top) {
            colores.fondo
            if panel != .portada || horizontal {
                ImagenSuave(ruta: r.actual?.portadaUrl)
                    .frame(width: ancho, height: alto)
                    .blur(radius: 70)
                    .opacity(0.5)
                    .scaleEffect(1.4)
                LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.5)], startPoint: .top, endPoint: .bottom)
            } else if P.txt("npEstilo", "clasico") != "clasico" {
                // Personalizar → Reproductor completo: vinilo que gira, portada pequeña o portada de fondo
                estiloPortada(ancho: ancho, alto: alto, ocupadoAbajo: ocupadoAbajo)
            } else {
                let altoArte = max(ancho, alto - ocupadoAbajo + 80)
                ImagenSuave(ruta: r.actual?.portadaUrl, pixeles: 900)
                    .frame(width: ancho, height: altoArte)
                    .clipped()
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.7),
                                                 .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    .accessibilityHidden(true)
            }
        }
        .frame(width: ancho, height: alto, alignment: .top)
        .clipped()
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.35), value: panel)
    }

    @ViewBuilder
    private func estiloPortada(ancho: CGFloat, alto: CGFloat, ocupadoAbajo: CGFloat) -> some View {
        let libre = max(120, alto - ocupadoAbajo)
        switch P.txt("npEstilo", "clasico") {
        case "inmersivo":
            ImagenSuave(ruta: r.actual?.portadaUrl, pixeles: 900)
                .frame(width: ancho, height: alto)
                .clipped()
                .overlay(LinearGradient(colors: [.black.opacity(0.25), .black.opacity(0.2), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                .accessibilityHidden(true)
        case "vinilo":
            let lado = min(ancho * 0.8, libre * 0.82)
            TimelineView(.animation(paused: !r.sonando)) { t in
                ZStack {
                    Circle().fill(Color(white: 0.06))
                    ForEach(1..<9) { i in Circle().stroke(Color.white.opacity(0.045), lineWidth: 1).padding(CGFloat(i) * lado / 22) }
                    ImagenSuave(ruta: r.actual?.portadaUrl, pixeles: 640)
                        .frame(width: lado * 0.6, height: lado * 0.6)
                        .clipShape(Circle())
                    Circle().fill(Color(white: 0.05)).frame(width: lado * 0.05, height: lado * 0.05)
                }
                .frame(width: lado, height: lado)
                .rotationEffect(.degrees(t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 7) / 7 * 360))
                .shadow(color: .black.opacity(0.6), radius: 24, y: 14)
            }
            .frame(width: ancho, height: libre)
            .padding(.top, 30)
            .accessibilityHidden(true)
        default:
            let lado = min(ancho * 0.62, libre * 0.7)
            ImagenSuave(ruta: r.actual?.portadaUrl, pixeles: 640)
                .frame(width: lado, height: lado)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
                .frame(width: ancho, height: libre)
                .padding(.top, 30)
                .accessibilityHidden(true)
        }
    }

    private var desvanecido: some View {
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.05),
                               .init(color: .black, location: 0.93), .init(color: .clear, location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }

    // MARK: - Partes

    private func infoCancion(_ c: Cancion) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(c.nombre)
                        .font(.title2.weight(.bold))
                        .lineLimit(1)
                    Visualizador()
                }
                Button { abrir(.artista(c.artista)) } label: {
                    Text(c.artista).font(.title3).foregroundStyle(colores.acento).lineLimit(1)
                }
                .buttonStyle(.plain)
            }
            .contentTransition(.opacity)
            .animation(.easeInOut(duration: 0.6), value: c.id)
            .frame(maxWidth: .infinity, alignment: .leading)
            botonAcerca
            botonFavorito(c)
            menuMas(c)
        }
        .padding(.bottom, 18)
    }

    private func cabeceraCompacta(_ c: Cancion) -> some View {
        HStack(spacing: 14) {
            PortadaSuave(ruta: c.portadaUrl, tamano: 64, radio: 8)
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                .onTapGesture { withAnimation(.spring(duration: 0.4)) { panel = .portada } }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Volver a la portada")
            VStack(alignment: .leading, spacing: 2) {
                Text(c.nombre).font(.headline).lineLimit(1)
                Text(c.artista).font(.subheadline).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            botonAcerca
            botonFavorito(c)
            menuMas(c)
        }
        .padding(.bottom, 6)
    }

    /// «Acerca de la canción» junto al título (chispa de IA), a la vista sin abrir menús.
    private var botonAcerca: some View {
        Button { acerca = true } label: {
            Image(systemName: "info")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.white.opacity(0.16)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Información de la canción")
    }

    /// Botón DJ (como Spotify): tocar cambia de onda; mantener abre el pedido por texto o voz.
    private var botonDJ: some View {
        Text("DJ").font(.system(size: 15, weight: .black))
            .foregroundStyle(.white)
            .padding(.horizontal, 12).frame(height: 34)
            .background(Capsule().fill(LinearGradient(colors: [Color(red: 0.13, green: 0.83, blue: 0.93), Color(red: 0.55, green: 0.36, blue: 0.96), Color(red: 0.93, green: 0.28, blue: 0.6)], startPoint: .leading, endPoint: .trailing)))
            .opacity(radio.djPreparando ? 0.6 : 1)
            .frame(width: 44, height: 44).frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { Task { await radio.cambiarOnda() } }
            .onLongPressGesture(minimumDuration: 0.5) { pedidoDJ = true }
            .accessibilityLabel("DJ: cambiar de onda")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Pedirle algo") { pedidoDJ = true }
    }

    private func botonFavorito(_ c: Cancion) -> some View {
        let fav = biblioteca.esFavorita(c.id)
        return Button { biblioteca.alternarFavorito(c) } label: {
            Image(systemName: fav ? "heart.fill" : "heart")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(fav ? Tema.rosa : .white)
                .symbolEffect(.bounce, value: fav)
                .frame(width: 32, height: 32)
                .background(Circle().fill(.white.opacity(0.14)))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fav ? "Quitar de Me gusta" : "Me gusta")
    }

    /// Menú "…": las opciones de canción de toda la app más las del reproductor.
    private func menuMas(_ c: Cancion) -> some View {
        Menu {
            OpcionesCancion(cancion: c)
            Divider()
            Button { acerca = true } label: { Label("Información de la canción", systemImage: "info.circle") }
            Menu {
                ForEach([5, 10, 15, 30, 45, 60], id: \.self) { minutos in
                    Button("\(minutos) minutos") { r.programarSueno(minutos: minutos) }
                }
                Button("Al terminar esta canción") { r.programarSueno(minutos: nil); r.dormirAlTerminar = true }
                if r.finTemporizador != nil || r.dormirAlTerminar {
                    Button("Desactivar", role: .destructive) { r.programarSueno(minutos: nil) }
                }
            } label: {
                Label(textoTemporizador, systemImage: "moon.zzz")
            }
            Menu {
            Button { letraAmpliada = true } label: { Label("Letra a pantalla completa", systemImage: "arrow.up.left.and.arrow.down.right") }
            // Los versos se eligen tocándolos en la letra (como en la web)
            Button {
                withAnimation(.spring(duration: 0.4)) { panel = .letra }
                letras.seleccionando = true
            } label: { Label("Compartir versos como imagen", systemImage: "square.and.arrow.up") }
            Button { estiloBloqueo = true } label: { Label("Personalizar la pantalla bloqueada", systemImage: "paintbrush") }
            if letras.sincronizada {
                Toggle(isOn: $r.letraEnBloqueo) { Label("Letra en la pantalla bloqueada", systemImage: "lock.iphone") }
                Button { ajusteSincronia = true } label: {
                    Label(Sesion.compartida.puedeEditar ? "Sincronía para todos" : "Ajuste personal de sincronía", systemImage: "clock.arrow.2.circlepath")
                }
            }
            } label: { Label("Letra", systemImage: "quote.bubble") }

        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Circle().fill(.white.opacity(0.14)))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Más opciones")
    }

    private var textoDesfase: String {
        letras.desfase == 0 ? "sin ajuste" : String(format: "%+.1f s", letras.desfase).replacingOccurrences(of: ".", with: ",")
    }

    private var textoTemporizador: String {
        if r.dormirAlTerminar { return "Temporizador: al terminar la canción" }
        if let fin = r.finTemporizador {
            let minutos = max(1, Int(ceil(fin.timeIntervalSinceNow / 60)))
            return "Temporizador: \(minutos) min"
        }
        return "Temporizador para dormir"
    }

    private func controles(_ c: Cancion) -> some View {
        VStack(spacing: 0) {
            barraTiempo
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Button { r.anterior() } label: {
                    Image(systemName: "backward.fill").font(.system(size: 32)).frame(width: 72, height: 64).contentShape(Rectangle())
                }
                .accessibilityLabel("Anterior")
                Spacer(minLength: 0)
                Button { r.alternar() } label: {
                    ZStack {
                        if r.esperaVisible && !r.sonando {
                            ProgressView().controlSize(.large).tint(.white)
                        } else {
                            Image(systemName: r.sonando ? "pause.fill" : "play.fill")
                                .font(.system(size: 46))
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                    .frame(width: 80, height: 72)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(r.sonando ? "Pausar" : "Reproducir")
                Spacer(minLength: 0)
                Button { r.siguiente() } label: {
                    Image(systemName: "forward.fill").font(.system(size: 32)).frame(width: 72, height: 64).contentShape(Rectangle())
                }
                .accessibilityLabel("Siguiente")
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .buttonStyle(.plain)
            .padding(.vertical, 10)

            if let e = r.error {
                Text(e).font(.caption).foregroundStyle(Tema.peligro).multilineTextAlignment(.center).padding(.bottom, 6)
            }

            if let d = r.remoto {
                // Suena en otro dispositivo: el mismo reproductor lo controla (también su volumen)
                VolumenRemoto()
                    .padding(.bottom, 8)
                Button { dispositivos = true } label: {
                    Label("Sonando en \(d.nombre)", systemImage: IconoDispositivo.de(d.plataforma))
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .padding(.bottom, 4)
            }

            HStack(spacing: 0) {
                if r.contexto == "dj" { botonDJ }
                botonPanel(.letra, icono: "quote.bubble", nombre: "Letra")
                Button { dispositivos = true } label: {
                    Image(systemName: r.remoto != nil ? "hifispeaker.fill" : "airplayaudio").frame(width: 44, height: 44).frame(maxWidth: .infinity)
                }
                .accessibilityLabel("Dispositivos y SyncPlay")
                botonPanel(.cola, icono: "list.bullet", nombre: "A continuación")
                    .overlay(alignment: .topTrailing) {
                        if r.aleatorio || r.repetir != .no {
                            Image(systemName: r.repetir == .una ? "repeat.1" : r.repetir == .todo ? "repeat" : "shuffle")
                                .font(.system(size: 10, weight: .bold))
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(.white.opacity(0.22)))
                                .offset(x: -18, y: -2)
                                .allowsHitTesting(false)
                        }
                    }
            }
            .padding(.top, 6)
        }
    }

    private func botonPanel(_ p: Panel, icono: String, nombre: String) -> some View {
        let activo = panel == p
        return Button {
            withAnimation(.spring(duration: 0.4)) { panel = activo ? .portada : p }
        } label: {
            Image(systemName: icono)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(activo ? colores.fondo : .white.opacity(0.85))
                .frame(width: 44, height: 44)
                .background(Circle().fill(activo ? Color.white.opacity(0.9) : .clear))
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(nombre)
        .accessibilityAddTraits(activo ? .isSelected : [])
    }

    private var barraTiempo: some View {
        let total = max(r.duracion, 1)
        let valor = min(max(arrastrando ?? r.tiempo, 0), total)
        let activa = arrastrando != nil
        let mezcla = r.mezclando != nil
        return VStack(spacing: 6) {
            GeometryReader { g in
                let ancho = max(g.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22))
                    // Mientras dos canciones se mezclan, la barra parpadea
                    Capsule().fill(mezcla && !activa ? AnyShapeStyle(Color.white) : AnyShapeStyle(.white.opacity(activa ? 1 : 0.8)))
                        .shadow(color: .white.opacity(mezcla && !activa ? 0.9 : 0), radius: 6)
                        .modifier(Parpadeo(activo: mezcla && !activa && !reducirMovimiento))
                        .frame(width: ancho * valor / total)
                }
                .animation(.easeInOut(duration: 0.6), value: r.actual?.id)
                .animation(.easeInOut(duration: 0.4), value: mezcla)
                .frame(height: activa ? 12 : 7)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { gesto in arrastrando = min(max(gesto.location.x / ancho, 0), 1) * total }
                    .onEnded { _ in
                        if let a = arrastrando { r.buscar(a) }
                        arrastrando = nil
                    })
            }
            .frame(height: 26)
            .animation(.spring(duration: 0.25), value: activa)
            HStack {
                Text(Formato.duracion(Int(valor))).monospacedDigit()
                Spacer()
                Text("-" + Formato.duracion(Int(max(0, total - valor)))).monospacedDigit()
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.white.opacity(activa ? 0.9 : 0.55))
        }
        .accessibilityElement()
        .accessibilityLabel("Posición")
        .accessibilityValue("\(Formato.duracion(Int(r.tiempo))) de \(Formato.duracion(Int(r.duracion)))" + (mezcla ? ", mezclando dos canciones" : ""))
        .accessibilityAdjustableAction { direccion in
            switch direccion {
            case .increment: r.buscar(min(r.tiempo + 10, r.duracion))
            case .decrement: r.buscar(max(r.tiempo - 10, 0))
            @unknown default: break
            }
        }
    }

    private var textoContexto: String {
        switch r.contexto {
        case "album": return "Desde el álbum"
        case "playlist": return "Desde la playlist"
        case "artista": return "Desde el artista"
        case "radio": return "Radio"
        case "mix": return "Mix"
        case "favoritos": return "Desde Me gusta"
        case "buscar": return "Desde la búsqueda"
        case "historial": return "Desde el historial"
        case "genero": return "Desde el género"
        case "descargas": return "Desde las descargas"
        default: return "Reproduciendo"
        }
    }

    private func abrir(_ d: Destino) {
        cerrar()
        Navegacion.compartida.ir(d)
    }

    private func calcularColores() async {
        guard let ruta = r.actual?.portadaUrl, !ruta.isEmpty else { colores = .neutros; return }
        let reducida = CacheImagenes.rutaReducida(ruta, pixeles: 640)
        guard let imagen = await CacheImagenes.compartida.imagen(reducida), !Task.isCancelled else { return }
        let nuevos = await Task.detached(priority: .userInitiated) { ColoresPortada.calcular(imagen) }.value
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: max(0.6, ImagenSuave.duracion))) { colores = nuevos }
    }
}

/// Alto de título + controles, para que la portada llegue justo hasta ellos.
private struct AltoControlesReproductor: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Colores sacados de la portada (como hace Apple Music): un fondo oscuro legible y un acento claro.
struct ColoresPortada: Equatable {
    var fondo: Color
    var acento: Color

    static let neutros = ColoresPortada(fondo: Color(white: 0.11), acento: .white.opacity(0.7))
    private static let contexto = CIContext(options: [.workingColorSpace: NSNull()])

    static func calcular(_ imagen: UIImage) -> ColoresPortada {
        guard let cg = imagen.cgImage else { return neutros }
        let ci = CIImage(cgImage: cg)
        guard let filtro = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: ci, kCIInputExtentKey: CIVector(cgRect: ci.extent)]),
              let salida = filtro.outputImage else { return neutros }
        var pixel = [UInt8](repeating: 0, count: 4)
        contexto.render(salida, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        let promedio = UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        promedio.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        // Oscuro para que el texto blanco siempre se lea; el acento conserva el tono de la portada.
        let fondo = UIColor(hue: h, saturation: min(s * 1.15, 0.85), brightness: min(max(b * 0.75, 0.16), 0.38), alpha: 1)
        let acento = s < 0.12 ? UIColor(white: 0.78, alpha: 1) : UIColor(hue: h, saturation: min(max(s, 0.3), 0.55), brightness: 0.97, alpha: 1)
        return ColoresPortada(fondo: Color(uiColor: fondo), acento: Color(uiColor: acento))
    }
}

/// Volumen del sistema (el mismo de los botones del iPhone).
struct VolumenSistema: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: .zero)
        v.showsRouteButton = false
        v.tintColor = .white
        let punto = UIGraphicsImageRenderer(size: CGSize(width: 14, height: 14)).image { ctx in
            UIColor.white.setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: 14, height: 14))
        }
        v.setVolumeThumbImage(punto, for: .normal)
        return v
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

/// Botón de AirPlay y Bluetooth.
struct SelectorSalida: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = UIColor.white.withAlphaComponent(0.85)
        v.activeTintColor = UIColor(Tema.celeste)
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

// MARK: - Letra

/// La línea que suena, debajo del título y el artista (como en la web del celular y Apple Music).
/// Tocarla abre la letra completa. Si la canción no tiene letra sincronizada no ocupa espacio.
struct LetraBreve: View {
    var abrir: () -> Void
    @State private var radio = RadioIA.compartida
    @State private var r = Reproductor.compartido
    @State private var letras = Letras.compartido
    @State private var actual: Int?

    var body: some View {
        if letras.sincronizada {
            let texto = actual.flatMap { letras.lineas.indices.contains($0) ? letras.lineas[$0].texto : nil } ?? ""
            Button(action: abrir) {
                Text(texto.isEmpty ? "• • •" : texto)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white.opacity(texto.isEmpty ? 0.5 : 0.95))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.3), value: actual)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, 10)
            .accessibilityHint("Abre la letra completa")
            .task(id: "\(letras.cancionId ?? 0)-\(letras.lineas.count)") {
                while !Task.isCancelled {
                    let i = LectorLRC.indice(letras.lineas, en: letras.tiempoLetra(r.tiempoExacto) + 0.15)
                    if i != actual { actual = i }
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
        }
    }
}

/// Letra sincronizada como Apple Music:
/// - la línea activa se calcula 10 veces por segundo con el tiempo exacto del audio (no cada medio segundo);
/// - se ilumina palabra por palabra (con los tiempos de la letra si los trae; si no, repartiendo la línea según su largo);
/// - las demás líneas quedan atenuadas y más desenfocadas cuanto más lejos están;
/// - la activa se coloca en el primer cuarto de la pantalla con un desplazamiento suave;
/// - al deslizar con el dedo todo se enfoca y la letra deja de seguir la canción unos segundos;
/// - tocar una línea salta a ese momento; las pausas largas muestran tres puntos que se van llenando.
/// Arriba: «Traducir» (traducción del iPhone debajo de cada línea) y «Versos» (se eligen tocándolos aquí mismo
/// para crear la imagen, como en la web, sin abrir otra ventana).
struct LetraCompleta: View {
    var ampliada = false
    @Environment(\.accessibilityReduceMotion) private var reducirMovimiento
    @State private var radio = RadioIA.compartida
    @State private var r = Reproductor.compartido
    @State private var letras = Letras.compartido
    @State private var actual: Int?
    @State private var manual = false
    @State private var manualHasta = Date.distantPast
    @State private var imagenVersos: ImagenVersos?
    @State private var preparando = false

    var body: some View {
        VStack(spacing: 0) {
            if letras.hayLetra && !letras.cargando && (TraducirLetra.disponible || letras.seleccionando) { barra }
            Group {
                if letras.cargando {
                    ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if letras.seleccionando && letras.hayLetra {
                    listaSeleccion
                } else if letras.sincronizada {
                    sincronizada
                } else if !letras.textoPlano.isEmpty {
                    textoPlano
                } else if let c = r.actual {
                    VStack(spacing: 14) {
                        Image(systemName: "quote.bubble").font(.largeTitle).foregroundStyle(.white.opacity(0.5))
                        Text(letras.mensaje ?? "Esta canción no tiene letra todavía")
                            .foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                        Button("Buscar la letra") { Task { await letras.buscarEnInternet(c, forzar: letras.mensaje != nil) } }
                            .buttonStyle(BotonSecundario())
                    }
                    .padding(.horizontal, 26)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .modifier(TraducirLetra())
        .safeAreaInset(edge: .bottom) { if letras.seleccionando { barraSeleccion } }
        .sheet(item: $imagenVersos, onDismiss: { letras.seleccionando = false }) { v in
            VistaImagenVersos(imagen: v.imagen, nombre: r.actual?.nombre ?? "Versos")
        }
        .animation(.easeInOut(duration: 0.25), value: letras.seleccionando)
    }

    // MARK: Barra de arriba: traducir y elegir versos

    private var barra: some View {
        HStack(spacing: 8) {
            if letras.traduciendo, let e = letras.errorTraduccion {
                Text(e).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            } else if letras.seleccionando {
                Text("Toca los bloques de la letra para tu imagen").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
            }
            Spacer(minLength: 0)
            if TraducirLetra.disponible && !letras.seleccionando {
                // Solo el icono (activo: fondo blanco); el nombre queda para VoiceOver
                Button { letras.traduciendo.toggle() } label: {
                    Image(systemName: "translate")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(letras.traduciendo ? Color.white : Color.white.opacity(0.12)))
                        .foregroundStyle(letras.traduciendo ? Color.black : Color.white)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(letras.traduciendo ? "Ver letra original" : "Traducir letra")
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 6)
        .padding(.bottom, 2)
    }

    private func chip(_ titulo: String, icono: String, activo: Bool, accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            // Ícono y texto siempre visibles (con Label a veces solo se veía el texto)
            HStack(spacing: 5) {
                Image(systemName: icono)
                Text(titulo)
            }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(activo ? Color.white : Color.white.opacity(0.12)))
                .foregroundStyle(activo ? Color.black : Color.white)
        }
        .buttonStyle(.plain)
    }

    // MARK: Elegir versos

    private var listaSeleccion: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(Array(letras.bloques.enumerated()), id: \.offset) { _, bloque in
                    let elegido = !bloque.isEmpty && Set(bloque.map(\.id)).isSubset(of: letras.elegidas)
                    Button { withAnimation(.easeOut(duration: 0.15)) { letras.alternarBloque(bloque) } } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(bloque, id: \.id) { v in
                                Text(v.texto)
                                    .font(.system(size: 19, weight: .bold, design: .rounded))
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        .foregroundStyle(.white.opacity(elegido ? 1 : 0.6))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 14)
                        .padding(.horizontal, 16)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(elegido ? 0.18 : 0.06)))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(elegido ? 0.7 : 0), lineWidth: 1.5))
                        .overlay(alignment: .topTrailing) {
                            if elegido {
                                Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.white).padding(10)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(elegido ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private var barraSeleccion: some View {
        HStack(spacing: 12) {
            Button("Cancelar") { letras.seleccionando = false }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.8))
            Spacer(minLength: 0)
            Text("\(letras.elegidas.count) de \(Letras.maxVersos)")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.white.opacity(0.6))
            Button {
                Task { await crearImagen() }
            } label: {
                ZStack {
                    Label("Crear imagen", systemImage: "photo").opacity(preparando ? 0 : 1)
                    if preparando { ProgressView().tint(.black) }
                }
            }
            .buttonStyle(BotonPrincipal())
            .disabled(letras.elegidas.isEmpty || preparando)
            .opacity(letras.elegidas.isEmpty ? 0.5 : 1)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func crearImagen() async {
        guard let c = r.actual, !letras.elegidas.isEmpty else { return }
        preparando = true
        defer { preparando = false }
        if let img = await TarjetaDedicatoria.imagen(cancion: c, lineas: letras.textosElegidos, completa: false, de: nil, para: nil, mensaje: nil) {
            imagenVersos = ImagenVersos(imagen: img)
        } else {
            Avisos.compartido.mostrar("No se pudo crear la imagen")
        }
    }

    // MARK: Letra en texto (sin tiempos)

    private var textoPlano: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(letras.versos, id: \.id) { v in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(v.texto)
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.88))
                        if letras.traduciendo, let t = letras.traducciones[v.id] {
                            Text(t).font(.system(size: 16, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.5))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 26)
            .padding(.vertical, 20)
        }
    }

    // MARK: Letra sincronizada

    private var sincronizada: some View {
        GeometryReader { espacio in
          ScrollViewReader { lector in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(letras.lineas) { l in
                        LineaLetraVista(linea: l, activa: l.id == actual, pasada: (actual ?? -1) > l.id,
                                        distancia: actual.map { abs(l.id - $0) } ?? 2, enfocada: manual, ampliada: ampliada,
                                        traduccion: letras.traduciendo ? letras.traducciones[l.id] : nil)
                            .id(l.id)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                manual = false
                                r.buscar(max(0, l.tiempo + letras.desfase))
                                if !r.sonando { r.continuar() }
                            }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityHint("Saltar a esta parte")
                    }
                }
                // Sin margen aquí: cada línea lleva el suyo y ocupa todo el ancho, así desplazar hasta la línea
                // activa nunca mueve la letra hacia los lados (antes quedaba pegada al borde izquierdo).
                .padding(.top, 24)
                .padding(.bottom, max(140, espacio.size.height * 0.6))
            }
            .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { _ in
                manual = true
                manualHasta = Date().addingTimeInterval(3)
            })
            .task(id: "\(letras.cancionId ?? 0)-\(letras.lineas.count)") {
                actual = nil
                while !Task.isCancelled {
                    let i = LectorLRC.indice(letras.lineas, en: letras.tiempoLetra(r.tiempoExacto) + 0.15)
                    let volverASeguir = manual && Date() >= manualHasta
                    if volverASeguir { manual = false }
                    if i != actual || volverASeguir {
                        let primera = actual == nil
                        actual = i
                        if !manual, let i {
                            if primera {
                                lector.scrollTo(i, anchor: UnitPoint(x: 0.5, y: 0.22))
                            } else {
                                withAnimation(.easeInOut(duration: reducirMovimiento ? 0 : 0.5)) {
                                    lector.scrollTo(i, anchor: UnitPoint(x: 0.5, y: 0.22))
                                }
                            }
                        }
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
        }
    }
}

/// Imagen de versos lista para compartir o guardar.
struct ImagenVersos: Identifiable {
    let id = UUID()
    let imagen: UIImage
}

struct VistaImagenVersos: View {
    let imagen: UIImage
    let nombre: String
    @Environment(\.dismiss) private var cerrar
    @State private var guardada = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Image(uiImage: imagen)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: .black.opacity(0.5), radius: 20, y: 8)
                        .padding(.horizontal, 28)
                    HStack(spacing: 12) {
                        ShareLink(item: Image(uiImage: imagen), preview: SharePreview(nombre, image: Image(uiImage: imagen))) {
                            Label("Compartir", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(BotonPrincipal())
                        Button {
                            UIImageWriteToSavedPhotosAlbum(imagen, nil, nil, nil)
                            guardada = true
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                        } label: {
                            Label(guardada ? "Guardada" : "Guardar en Fotos", systemImage: guardada ? "checkmark" : "arrow.down.to.line")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(BotonSecundario())
                        .disabled(guardada)
                    }
                    .padding(.horizontal, 28)
                }
                .padding(.vertical, 20)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Tus versos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { cerrar() } } }
        }
        .presentationDetents([.large])
    }
}

/// Una línea de la letra.
struct LineaLetraVista: View {
    let linea: LineaLetra
    let activa: Bool
    let pasada: Bool
    let distancia: Int
    /// Mientras el usuario desliza, todas las líneas se ven nítidas (como en Apple Music).
    let enfocada: Bool
    var ampliada = false
    /// Traducción de la línea (debajo, más pequeña).
    var traduccion: String? = nil
    @State private var radio = RadioIA.compartida
    @State private var r = Reproductor.compartido
    // Un poco más pequeña que antes (31): la pantalla se veía muy llena
    @ScaledMetric(relativeTo: .largeTitle) private var tamano: CGFloat = 27

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if linea.interludio {
                    PuntosInterludio(linea: linea, activa: activa)
                } else if activa {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                        karaoke(Letras.compartido.tiempoLetra(r.tiempoExacto))
                    }
                    .accessibilityLabel(linea.texto)
                } else {
                    // Mismo texto palabra por palabra que la línea activa: al activarse no cambia el corte de líneas
                    // (antes la línea se recolocaba y parecía vibrar).
                    karaoke(nil)
                }
            }
            .font(.system(size: ampliada ? tamano * 1.1 : tamano, weight: .bold, design: .rounded))
            .lineSpacing(ampliada ? 5 : 2)
            if let traduccion, !linea.interludio {
                Text(traduccion)
                    .font(.system(size: (ampliada ? tamano * 1.1 : tamano) * 0.6, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(activa ? 0.72 : 0.38))
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 26)
        .blur(radius: activa || enfocada ? 0 : min(Double(distancia) * 0.9, 3.2))
        .animation(.easeInOut(duration: 0.35), value: activa)
        .animation(.easeInOut(duration: 0.3), value: enfocada)
    }

    /// Cada palabra pasa de atenuada a blanca durante su propio tiempo, así la luz avanza con la voz.
    /// `t` nil: línea inactiva (toda atenuada). Con tiempo: cada palabra se ilumina en su momento.
    private func karaoke(_ t: Double?) -> Text {
        let palabras = LectorLRC.tiemposPalabras(linea)
        let base = pasada ? 0.3 : 0.36
        return palabras.reduce(Text("")) { texto, p in
            let progreso = t.map { min(max(($0 - p.inicio) / max(p.fin - p.inicio, 0.05), 0), 1) } ?? 0
            return texto + Text(p.texto).foregroundColor(.white.opacity(base + (1 - base) * progreso))
        }
    }
}

/// Tres puntos de las pausas sin letra: se llenan uno tras otro mientras dura la pausa.
struct PuntosInterludio: View {
    let linea: LineaLetra
    let activa: Bool
    @State private var radio = RadioIA.compartida
    @State private var r = Reproductor.compartido

    var body: some View {
        Group {
            if activa {
                TimelineView(.animation(minimumInterval: 1.0 / 20)) { contexto in
                    let progreso = min(max((Letras.compartido.tiempoLetra(r.tiempoExacto) - linea.tiempo) / max(linea.fin - linea.tiempo, 0.5), 0), 1)
                    let latido = 1 + 0.08 * sin(contexto.date.timeIntervalSinceReferenceDate * 3)
                    puntos { i in min(max(progreso * 3 - Double(i), 0), 1) }
                        .scaleEffect(latido, anchor: .leading)
                }
            } else {
                puntos { _ in 0 }
            }
        }
        .frame(height: 30, alignment: .leading)
        .accessibilityLabel("Pausa instrumental")
    }

    private func puntos(_ lleno: @escaping (Int) -> Double) -> some View {
        HStack(spacing: 9) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(.white.opacity(0.3 + 0.7 * lleno(i))).frame(width: 11, height: 11)
            }
        }
    }
}

// MARK: - Cola

/// Lo que sonará después, ordenado y sin huecos: modos arriba, la canción actual y la lista.
/// Mantén pulsada una canción para moverla; desliza a la izquierda para quitarla.
struct ColaVista: View {
    @State private var radio = RadioIA.compartida
    @State private var r = Reproductor.compartido

    var body: some View {
        List {
            HStack(spacing: 10) {
                modo("Aleatorio", icono: "shuffle", activo: r.aleatorio) { r.cambiarAleatorio() }
                modo(r.repetir == .una ? "Repetir una" : "Repetir", icono: r.repetir == .una ? "repeat.1" : "repeat", activo: r.repetir != .no) { r.cambiarRepetir() }
                modo("Radio", icono: "infinity", activo: r.radioAutomatica) { r.radioAutomatica.toggle() }
                modo("Automix", icono: "arrow.triangle.merge", activo: r.automix, color: Color(red: 1, green: 0.18, blue: 0.33)) {
                    r.automix.toggle()
                    Avisos.compartido.mostrar(r.automix ? "Automix activado: las canciones se mezclan como un DJ" : "Automix desactivado")
                }
                .modifier(Parpadeo(activo: r.automix && r.mezclando != nil))
            }
            .fila(arriba: 14, abajo: 4)
            Text((r.radioAutomatica ? "Al terminar la cola seguirán canciones parecidas." : "La reproducción se detiene al terminar la cola.")
                 + (r.mezclando != nil ? " Mezclando ahora con Automix." : r.automix ? " Automix: las canciones se mezclan como un DJ." : ""))
                .font(.footnote).foregroundStyle(.white.opacity(0.55))
                .fila(arriba: 0, abajo: 10)

            if let c = r.actual {
                encabezado("Sonando ahora").fila(arriba: 10, abajo: 4)
                cancion(c, actual: true).fila(arriba: 4, abajo: 4)
            }

            HStack {
                encabezado(r.siguientes.isEmpty ? "No hay más canciones" : "A continuación")
                Spacer()
                if !r.siguientes.isEmpty {
                    Button("Vaciar") { r.limpiarSiguientes() }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                        .buttonStyle(.plain)
                }
            }
            .fila(arriba: 18, abajo: 4)

            ForEach(Array(r.siguientes.enumerated()), id: \.offset) { i, c in
                cancion(c, actual: false)
                    .contentShape(Rectangle())
                    .onTapGesture { r.saltarA(r.indice + 1 + i) }
                    .contextMenu { OpcionesCancion(cancion: c) }
                    .fila(arriba: 4, abajo: 4)
            }
            .onMove { r.moverSiguientes(desde: $0, hacia: $1) }
            .onDelete { idx in for i in idx.sorted(by: >) { r.quitar(en: r.indice + 1 + i) } }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
    }

    private func encabezado(_ t: String) -> some View {
        Text(t).font(.title3.weight(.bold)).foregroundStyle(.white)
    }

    private func cancion(_ c: Cancion, actual: Bool) -> some View {
        HStack(spacing: 12) {
            Portada(ruta: c.portadaUrl, tamano: 48, radio: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.nombre).font(.body.weight(actual ? .semibold : .regular)).lineLimit(1)
                Text(c.artista).font(.subheadline).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            Spacer(minLength: 0)
            if actual {
                Image(systemName: r.sonando ? "waveform" : "pause.fill")
                    .symbolEffect(.variableColor.iterative, isActive: r.sonando)
                    .foregroundStyle(.white.opacity(0.8))
            } else {
                Image(systemName: "line.3.horizontal").foregroundStyle(.white.opacity(0.35))
                    .accessibilityHidden(true)
            }
        }
    }

    private func modo(_ nombre: String, icono: String, activo: Bool, color: Color? = nil, accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Image(systemName: icono)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(activo ? (color == nil ? Color.black : .white) : .white)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(Capsule().fill(activo ? (color ?? Color.white.opacity(0.85)) : .white.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(nombre)
        .accessibilityAddTraits(activo ? .isSelected : [])
    }
}

/// Parpadeo suave (Automix mezclando).
struct Parpadeo: ViewModifier {
    let activo: Bool
    func body(content: Content) -> some View {
        if activo {
            content.phaseAnimator([1.0, 0.35]) { c, o in c.opacity(o) } animation: { _ in .easeInOut(duration: 0.55) }
        } else { content }
    }
}

private extension View {
    /// Fila de la cola sin fondo, separadores ni márgenes de sistema (evita los huecos y bandas grises).
    func fila(arriba: CGFloat, abajo: CGFloat) -> some View {
        listRowInsets(EdgeInsets(top: arriba, leading: 26, bottom: abajo, trailing: 26))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// Volumen del otro dispositivo cuando el reproductor lo controla (se manda al soltar el control).
struct VolumenRemoto: View {
    @State private var radio = RadioIA.compartida
    @State private var r = Reproductor.compartido
    @State private var valor: Double = 1
    @State private var moviendo = false
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill").font(.caption).foregroundStyle(.white.opacity(0.6))
            Slider(value: $valor, in: 0...1) { editando in
                moviendo = editando
                if !editando { r.fijarVolumen(valor) }
            }
            .tint(.white)
            Image(systemName: "speaker.wave.3.fill").font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .onAppear { valor = r.volumenRemoto }
        .onChange(of: r.volumenRemoto) { _, v in if !moviendo { valor = v } }
        .accessibilityLabel("Volumen de \(r.remoto?.nombre ?? "el otro dispositivo")")
    }
}


/// Panel persistente: los botones no son acciones de un menú que se cierra al tocarlos.
private struct AjustarSincroniaVista: View {
    @Environment(\.dismiss) private var dismiss
    @State private var letras = Letras.compartido
    @State private var radio = RadioIA.compartida
    @State private var r = Reproductor.compartido
    @State private var ajuste: Double = 0
    @State private var guardando = false
    @State private var estado = ""
    private var compartido: Bool { Sesion.compartida.puedeEditar }

    private var verso: String {
        let t = letras.tiempoLetra(r.tiempoExacto)
        guard let i = letras.indice(en: t), letras.lineas.indices.contains(i) else { return "Escucha y ajusta hasta que coincida con la voz" }
        let texto = letras.lineas[i].texto
        return texto.isEmpty ? "• • •" : texto
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(r.actual?.nombre ?? "Canción actual").font(.headline)
                    Text(compartido ? "Vista previa. Al guardar se aplica a todos los usuarios y dispositivos." : "Ajuste personal: solo se guarda en este iPhone.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Ajuste en segundos") {
                    Text(String(format: "%+.1f s", ajuste).replacingOccurrences(of: ".", with: ","))
                        .font(.largeTitle.bold()).monospacedDigit()
                    Slider(value: $ajuste, in: -60...60, step: 0.1)
                        .accessibilityLabel("Ajuste de sincronía en segundos").disabled(guardando)
                    HStack {
                        paso(-0.5); paso(-0.1); paso(0.1); paso(0.5)
                    }.disabled(guardando)
                    Text("Negativo: letra antes. Positivo: letra después.").font(.caption).foregroundStyle(.secondary)
                    Button("Restablecer a cero") { ajuste = 0 }.disabled(guardando)
                }
                Section("Vista previa en vivo") {
                    TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                        Text(verso).font(.headline).frame(maxWidth: .infinity, minHeight: 55)
                    }
                    HStack {
                        Button("Volver 5 s") { r.buscar(max(0, r.tiempoExacto - 5)) }
                        Spacer()
                        Button(r.sonando ? "Pausar" : "Reproducir") { r.alternar() }
                    }.disabled(guardando)
                }
                if compartido {
                    Section {
                        Button("Guardar para todos") { guardar() }.disabled(guardando)
                        Button("Recargar ajuste guardado") { recargar() }.disabled(guardando)
                        if guardando { ProgressView() }
                        if !estado.isEmpty { Text(estado).font(.footnote).accessibilityLabel(estado) }
                    }
                }
            }
            .navigationTitle(compartido ? "Sincronía para todos" : "Sincronía personal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() }.disabled(guardando) } }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(guardando)
        .onAppear {
            letras.editandoSincronia = true
            ajuste = compartido ? letras.sincroniaGlobal : letras.desfase
            if compartido { letras.previsualizarGlobal(ajuste) }
        }
        .onChange(of: ajuste) { _, nuevo in
            if compartido { letras.previsualizarGlobal(nuevo); estado = "Vista previa: guarda para compartir el ajuste" }
            else { letras.ajustarDesfase(nuevo - letras.desfase) }
        }
        .onChange(of: letras.cancionId) { _, _ in dismiss() }
        .onDisappear { letras.terminarAjuste() }
    }

    private func paso(_ n: Double) -> some View {
        Button(String(format: "%+.1f", n).replacingOccurrences(of: ".", with: ",")) {
            ajuste = min(60, max(-60, ((ajuste + n) * 10).rounded() / 10))
        }.buttonStyle(.bordered)
    }
    private func guardar() {
        guardando = true
        Task { @MainActor in
            defer { guardando = false }
            do {
                try await letras.guardarSincroniaGlobal(ajuste)
                estado = "Guardado para todos. Puedes seguir comprobando sin cerrar."
            } catch { estado = error.localizedDescription }
        }
    }
    private func recargar() {
        guardando = true
        Task { @MainActor in
            defer { guardando = false }
            do {
                try await letras.recargarAjuste()
                ajuste = letras.sincroniaGlobal
                letras.previsualizarGlobal(ajuste)
                estado = "Ajuste actualizado desde el servidor"
            } catch { estado = error.localizedDescription }
        }
    }
}
