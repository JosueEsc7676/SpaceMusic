import SwiftUI

/// Editor de la transición entre dos canciones de una playlist con Mix: las dos ondas sincronizadas, estilos de un
/// toque y, por separado, volumen, ecualizador, filtro, efectos y bucles. Se escucha aquí mismo; nada se guarda
/// hasta tocar «Guardar» y al cerrar vuelve la música que sonaba. Con las flechas de arriba se pasa a la transición
/// anterior o siguiente, y con el pellizco se acerca la onda para afinar mezclas largas.
struct EditorTransicionVista: View {
    let mix: MixPlaylist
    let canciones: [Cancion]

    @State private var indice: Int
    @State private var t: TransicionMezcla
    @State private var inicial: TransicionMezcla
    @State private var pasos: [TransicionMezcla] = []
    @State private var pieza: PiezaDJ?
    @State private var personal: PiezasDJ?
    @State private var elegida = LienzoTransicion.Pista.b
    @State private var zoom = 1.0
    @State private var centro = 0.5
    @State private var confirmarSalir = false
    @State private var confirmarTodas = false
    @State private var confirmarCambio = false
    @State private var irA: Int?
    @State private var tareaOir: Task<Void, Never>?
    @State private var repetir = false
    @State private var paradaManual = false
    @State private var estilos: [EstiloPropio] = EstiloPropio.cargar()
    @State private var pidiendoNombre = false
    @State private var nombreEstilo = ""
    @State private var samplesAbierto = false
    @State private var reproductor = Reproductor.compartido
    @State private var avisos = Avisos.compartido
    @AppStorage("mixEscucharAlCambiarV2") private var alCambiar = false
    @AppStorage("mixAjustarTiempoV1") private var ajustar = true
    @Environment(\.dismiss) private var cerrar

    init(mix: MixPlaylist, canciones: [Cancion], i: Int, pieza: PiezaDJ? = nil) {
        self.mix = mix
        self.canciones = canciones
        let k = min(max(0, i), max(0, canciones.count - 2))
        let guardada: TransicionMezcla
        if canciones.count > k + 1 {
            guardada = mix.transiciones["\(canciones[k].id)-\(canciones[k + 1].id)"] ?? TransicionMezcla()
        } else {
            guardada = TransicionMezcla()
        }
        _indice = State(initialValue: k)
        _t = State(initialValue: guardada)
        _inicial = State(initialValue: guardada)
        _pieza = State(initialValue: pieza)
    }

    private var i: Int { min(max(indice, 0), max(0, canciones.count - 2)) }
    private var a: Cancion { canciones[min(i, max(0, canciones.count - 1))] }
    private var b: Cancion { canciones[min(i + 1, max(0, canciones.count - 1))] }
    private var cambiada: Bool { t != inicial && !(t.vacia && inicial.vacia) }
    private var puedeAnterior: Bool { i > 0 }
    private var puedeSiguiente: Bool { i + 1 < canciones.count - 1 }

    private static let estilosRapidos = ["auto", "fundido", "subida", "mezcla", "filtro", "eco", "corte"]
    private static let duraciones = [32, 16, 8, 4, 2, 1]

    var body: some View {
        NavigationStack {
            Group {
                if let A = mix.analisis[a.id], let B = mix.analisis[b.id], A.esValido, B.esValido {
                    contenido(A, B, AutomixPlan.planear(A, B, t))
                } else {
                    EstadoVista(icono: "waveform", titulo: "Aún no está lista", texto: "Esta transición todavía se está analizando. Vuelve en un momento.")
                }
            }
            .background(Tema.fondo.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { barra }
            // Los avisos de la app salen en la pantalla principal, que aquí queda tapada
            .overlay(alignment: .bottom) {
                if let aviso = avisos.texto {
                    Text(aviso).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Capsule().fill(Color(white: 0.2)))
                        .padding(.horizontal).padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .animation(.spring(duration: 0.3), value: avisos.texto)
        }
        .preferredColorScheme(.dark)
        .task(id: "\(a.id)-\(b.id)") {
            await mix.pedirOnda(a.id)
            await mix.pedirOnda(b.id)
        }
        .onChange(of: reproductor.previaSonando) { _, sonando in
            guard !sonando, repetir, !paradaManual else { return }
            guard let A = mix.analisis[a.id], let B = mix.analisis[b.id] else { return }
            let plan = AutomixPlan.planear(A, B, t)
            let saliente = a, entrante = b
            tareaOir?.cancel()
            tareaOir = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled, repetir, !reproductor.previaSonando else { return }
                reproductor.escucharTransicion(saliente, entrante, plan)
            }
        }
        .onDisappear {
            tareaOir?.cancel()
            repetir = false
            guard !samplesAbierto else { return }
            BotonesSamples.compartido.cerrar()
            reproductor.cerrarPrevia()
        }
        .fullScreenCover(isPresented: $samplesAbierto) {
            if let A = mix.analisis[a.id], let B = mix.analisis[b.id] {
                let p = AutomixPlan.planear(A, B, t)
                SamplesVista(mix: mix, a: a, b: b, A: A, B: B, plan: p, puedeDeshacer: !pasos.isEmpty,
                             cambiar: { l, puente in ponerSamples(l, puente: puente) },
                             alternarPrevia: { alternar(p) },
                             escuchar: { paradaManual = false; reproductor.escucharTransicion(a, b, p) }, deshacer: deshacer)
            }
        }
        .sensoryFeedback(.selection, trigger: t.estilo)
        .confirmationDialog("¿Salir sin guardar los cambios?", isPresented: $confirmarSalir, titleVisibility: .visible) {
            Button("Descartar cambios", role: .destructive) { cerrar() }
            Button("Guardar") { guardar() }
        }
        .confirmationDialog("¿Usar este estilo en todas las transiciones de la playlist?", isPresented: $confirmarTodas, titleVisibility: .visible) {
            Button("Aplicar a todas") {
                mix.cambiar(a, b, t)
                mix.aplicarATodas(t, canciones)
                Avisos.compartido.mostrar("Aplicada a toda la playlist")
                cerrar()
            }
        } message: { Text("Reemplaza el estilo y la duración de cada una. Los puntos de salida y entrada no cambian.") }
        .confirmationDialog("¿Guardar los cambios de esta transición?", isPresented: $confirmarCambio, titleVisibility: .visible) {
            Button("Guardar y seguir") {
                guardarSilencioso()
                if let d = irA { moverA(d) }
                irA = nil
            }
            Button("Descartar y seguir", role: .destructive) {
                if let d = irA { moverA(d) }
                irA = nil
            }
            Button("Cancelar", role: .cancel) { irA = nil }
        } message: { Text("Solo cambia la transición que estás editando.") }
        .alert("Guardar estilo", isPresented: $pidiendoNombre) {
            TextField("Nombre del estilo", text: $nombreEstilo)
            Button("Guardar") { guardarEstiloActual() }
            Button("Cancelar", role: .cancel) { nombreEstilo = "" }
        } message: {
            Text("Se guarda como está ahora: volumen, ecualizador, filtro, efectos y bucle.")
        }
    }

    // MARK: Barra

    @ToolbarContentBuilder private var barra: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button { if cambiada { confirmarSalir = true } else { cerrar() } } label: { Image(systemName: "xmark") }
                .accessibilityLabel("Cerrar")
        }
        ToolbarItem(placement: .principal) {
            HStack(spacing: 16) {
                Button { pedirIr(i - 1) } label: { Image(systemName: "chevron.left") }
                    .disabled(!puedeAnterior)
                    .accessibilityLabel("Transición anterior")
                Text("\(i + 1) de \(max(1, canciones.count - 1))")
                    .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Tema.secundario)
                Button { pedirIr(i + 1) } label: { Image(systemName: "chevron.right") }
                    .disabled(!puedeSiguiente)
                    .accessibilityLabel("Transición siguiente")
            }
        }
        if mix.editable {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { deshacer() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(pasos.isEmpty)
                    .accessibilityLabel("Deshacer")
                Menu {
                    Button { cambio { $0 = TransicionMezcla() } } label: { Label("Volver a automática", systemImage: "sparkles") }.disabled(t.vacia)
                    Button { confirmarTodas = true } label: { Label("Aplicar a toda la playlist", systemImage: "square.stack.3d.down.right") }
                    Divider()
                    Toggle(isOn: $ajustar) { Label("Ajustar al tiempo", systemImage: "metronome") }
                    Toggle(isOn: $alCambiar) { Label("Escuchar al cambiar", systemImage: "ear") }
                } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel("Más opciones")
                Button("Guardar") { guardar() }.bold().tint(.mint).disabled(!cambiada)
            }
        }
    }

    // MARK: Contenido

    private func contenido(_ A: AnalisisMezcla, _ B: AnalisisMezcla, _ p: AutomixPlan.Plan) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    if pieza == nil { cancion(a, A) }
                    ondas(A, B, p)
                    if pieza == nil {
                        cancion(b, B)
                        fichas(p)
                        explicacion(A, B, p)
                        if mix.editable { filasPiezas(p) } else {
                            Text("Solo quien edita la playlist puede cambiar sus transiciones.").font(.footnote).foregroundStyle(Tema.secundario)
                        }
                        filaRitmo(A, B, p)
                    }
                }
                .padding(.vertical, 10)
            }
            .scrollBounceBehavior(.basedOnSize)
            if pieza != nil { opciones(p).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
    }

    private func cancion(_ c: Cancion, _ an: AnalisisMezcla) -> some View {
        HStack(spacing: 12) {
            Portada(ruta: c.portadaUrl, tamano: 46, radio: 7)
            VStack(alignment: .leading, spacing: 3) {
                Text(c.nombre).font(.body.weight(.semibold)).lineLimit(1)
                Text(c.artista).font(.subheadline).foregroundStyle(Tema.secundario).lineLimit(1)
            }
            Spacer(minLength: 8)
            DatosMezcla(analisis: an, duracion: c.duracionSegundos)
        }
        .padding(.horizontal)
    }

    private func ondas(_ A: AnalisisMezcla, _ B: AnalisisMezcla, _ p: AutomixPlan.Plan) -> some View {
        VStack(spacing: 12) {
            LienzoTransicion(A: A, B: B, ondaA: mix.ondas[a.id], ondaB: mix.ondas[b.id], plan: p, sonando: reproductor.previaSonando,
                             editable: mix.editable, ajustar: ajustar, elegida: $elegida, zoom: $zoom, centro: $centro,
                             posicion: { reproductor.posicionVisualPrevia }, mover: { pista, s in
                cambio { x in
                    if pista == .a { x.salida = s } else { x.entrada = s }
                }
            })
            HStack(spacing: 10) {
                menuDuracion(A, p)
                Button { alternar(p) } label: {
                    Label(reproductor.previaSonando ? "Detener" : reproductor.preparandoPrevia ? "Cargando" : "Escuchar",
                          systemImage: reproductor.previaSonando || reproductor.preparandoPrevia ? "stop.fill" : "play.fill")
                        .font(.subheadline.weight(.bold)).foregroundStyle(.black)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 108, height: 42)
                        .background(Capsule().fill(.white))
                }
                .buttonStyle(.plain)
                Button { repetir.toggle() } label: {
                    Image(systemName: repetir ? "repeat.1" : "repeat")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(repetir ? .black : Tema.texto)
                        .frame(width: 42, height: 42)
                        .background(Circle().fill(repetir ? Color.mint : Color.white.opacity(0.1)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(repetir ? "Repetir activado" : "Repetir la transición")
                .accessibilityAddTraits(repetir ? .isSelected : [])
            }
            HStack(spacing: 8) {
                zoomControls(p)
                Spacer(minLength: 4)
                nudgeControls(A, B, p)
            }
            .padding(.horizontal, 4)
        }
    }

    private func menuDuracion(_ A: AnalisisMezcla, _ p: AutomixPlan.Plan) -> some View {
        Menu {
            ForEach(Self.duraciones, id: \.self) { n in
                Button { durar(n, A, p) } label: {
                    if p.compases == n { Label(compases(n), systemImage: "checkmark") } else { Text(compases(n)) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(compases(p.compases)).font(.subheadline.weight(.semibold))
                Text("\(Int(p.largo.rounded())) s").font(.footnote).foregroundStyle(Tema.secundario)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Tema.secundario)
            }
            .monospacedDigit().lineLimit(1).fixedSize()
            .foregroundStyle(Tema.texto)
            .padding(.horizontal, 16).frame(height: 42)
            .fondoCristal(Capsule(), relleno: Color(white: 0.14), interactivo: true)
        }
        .disabled(!mix.editable)
        .accessibilityLabel("Duración de la mezcla: \(compases(p.compases))")
    }

    private func compases(_ n: Int) -> String { n == 1 ? "1 compás" : "\(n) compases" }

    /// Acercar y alejar las ondas. El centro se mueve arrastrando la franja de tiempos.
    private func zoomControls(_ p: AutomixPlan.Plan) -> some View {
        let maxZoom = max(1, p.largo / max(2, p.barra))
        return HStack(spacing: 6) {
            botonZoom("minus.magnifyingglass", activo: zoom > 1.01) { zoom = max(1, zoom / 1.6) }
                .accessibilityLabel("Alejar las ondas")
            Text("\(zoom, specifier: "%.1f")×")
                .font(.caption2.weight(.bold)).monospacedDigit().foregroundStyle(Tema.secundario)
                .frame(minWidth: 32)
            botonZoom("plus.magnifyingglass", activo: zoom < maxZoom - 0.01) { zoom = min(maxZoom, zoom * 1.6) }
                .accessibilityLabel("Acercar las ondas")
            if zoom > 1.01 {
                botonZoom("arrow.counterclockwise", activo: true) { zoom = 1; centro = 0.5 }
                    .accessibilityLabel("Ver la mezcla completa")
            }
        }
    }

    private func botonZoom(_ icono: String, activo: Bool, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Image(systemName: icono).font(.footnote.weight(.bold))
                .foregroundStyle(activo ? Tema.texto : Tema.secundario)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .disabled(!activo)
    }

    /// Afinar el punto de mezcla de 10 en 10 milisegundos, sin ajustar al tiempo.
    private func nudgeControls(_ A: AnalisisMezcla, _ B: AnalisisMezcla, _ p: AutomixPlan.Plan) -> some View {
        HStack(spacing: 6) {
            let paso = p.barra * (elegida == .a ? p.ritmo : 1)
            Menu {
                Button("Adelantar un compás") { moverFino(A, B, p, elegida, paso) }
                Button("Retroceder un compás") { moverFino(A, B, p, elegida, -paso) }
            } label: {
                Text(elegida == .a ? "Sale ▾" : "Entra ▾")
            }.disabled(!mix.editable)
                .font(.caption2.weight(.bold)).foregroundStyle(Tema.secundario)
            botonFino("−10 ms") { moverFino(A, B, p, elegida, -0.01) }
            botonFino("+10 ms") { moverFino(A, B, p, elegida, 0.01) }
        }
    }

    private func botonFino(_ texto: String, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Text(texto).font(.caption2.weight(.bold)).monospacedDigit()
                .foregroundStyle(Tema.texto)
                .padding(.horizontal, 8).frame(height: 30)
                .background(Capsule().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .disabled(!mix.editable)
        .accessibilityLabel("Mover la canción \(texto)")
    }

    private func moverFino(_ A: AnalisisMezcla, _ B: AnalisisMezcla, _ p: AutomixPlan.Plan, _ pista: LienzoTransicion.Pista, _ d: Double) {
        let base = pista == .a ? p.salida : p.entrada
        let limite = pista == .a ? (A.duracion ?? base) : (B.duracion ?? base)
        let nuevo = min(max(0, base + d), max(0, limite - 0.5))
        guard nuevo != base else { return }
        cambio { x in
            if pista == .a { x.salida = nuevo } else { x.entrada = nuevo }
        }
    }

    /// Estilos de un toque, tus estilos guardados y el azar.
    private func fichas(_ p: AutomixPlan.Plan) -> some View {
        let actual = t.estilo ?? "auto"
        return ScrollViewReader { lector in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ficha("Personalizada", "slider.vertical.3", actual == TransicionDJ.personalizada) {
                        if actual != TransicionDJ.personalizada {
                            personalizar(p, personal ?? p.piezas)
                        } else {
                            withAnimation(.snappy) { pieza = .volumen }
                        }
                    }
                    .id(TransicionDJ.personalizada)
                    ForEach(Self.estilosRapidos, id: \.self) { e in
                        ficha(e == "auto" ? "Auto" : AutomixPlan.nombre(e), e == "auto" ? "sparkles" : nil, actual == e) {
                            if actual == TransicionDJ.personalizada { personal = p.piezas }
                            cambio { $0.usar(e) }
                        }
                        .contextMenu {
                            Button("Escuchar sin aplicar", systemImage: "headphones") {
                                guard let A = mix.analisis[a.id], let B = mix.analisis[b.id] else { return }
                                tareaOir?.cancel()
                                var prueba = t
                                prueba.usar(e)
                                paradaManual = true
                                reproductor.escucharTransicion(a, b, AutomixPlan.planear(A, B, prueba))
                            }
                        }
                        .id(e)
                    }
                    ForEach(estilos) { e in
                        ficha(e.nombre, "star.fill", actual == TransicionDJ.personalizada && p.piezas == e.piezas) {
                            personalizar(p, e.piezas)
                            Avisos.compartido.mostrar("Estilo \(e.nombre)")
                        }
                        .contextMenu {
                            Button("Eliminar \(e.nombre)", role: .destructive) {
                                estilos.removeAll { $0.id == e.id }
                                EstiloPropio.guardar(estilos)
                            }
                        }
                        .id("estilo-\(e.id.uuidString)")
                    }
                    ficha("Guardar estilo", "plus", false) {
                        nombreEstilo = ""
                        pidiendoNombre = true
                    }
                    .id("guardar-estilo")
                    ficha("Sorpréndeme", "dice", false) {
                        personalizar(p, .aleatoria())
                    }
                    .id("sorprendeme")
                }
                .padding(.horizontal)
            }
            .onAppear { if !["auto", TransicionDJ.personalizada].contains(actual) { lector.scrollTo(actual, anchor: .center) } }
        }
        .disabled(!mix.editable)
    }

    private func ficha(_ nombre: String, _ icono: String?, _ activa: Bool, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            HStack(spacing: 7) {
                if let icono { Image(systemName: icono).font(.footnote.weight(.bold)) }
                Text(nombre).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(activa ? Color.black : Tema.texto)
            .padding(.horizontal, 16).frame(height: 40)
            .background(Capsule().fill(activa ? Color.mint : Color.white.opacity(0.09)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(activa ? .isSelected : [])
    }

    private func filasPiezas(_ p: AutomixPlan.Plan) -> some View {
        VStack(spacing: 0) {
            ForEach(PiezaDJ.allCases) { q in
                let apagada = ["ninguno", "0"].contains(q.valor(p.piezas))
                Button { withAnimation(.snappy) { pieza = q } } label: {
                    HStack(spacing: 12) {
                        Capsule().fill(q.color).frame(width: 4, height: 18)
                        Text(q.nombre).font(.body.weight(.medium))
                        Spacer()
                        Text(q.nombreValor(p.piezas)).font(.subheadline).foregroundStyle(apagada ? Tema.secundario : Tema.texto)
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Tema.secundario)
                    }
                    .padding(.horizontal, 16).frame(height: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider().overlay(Tema.linea).padding(.leading, 32)
            }
            Button { samplesAbierto = true } label: {
                HStack(spacing: 12) {
                    Capsule().fill(SamplesVista.color).frame(width: 4, height: 18)
                    Text("Samples").font(.body.weight(.medium))
                    Spacer()
                    Text(p.samples.isEmpty ? "Ninguno" : p.samples.count == 1 ? "1 trozo" : "\(p.samples.count) trozos")
                        .font(.subheadline).foregroundStyle(p.samples.isEmpty ? Tema.secundario : Tema.texto)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Tema.secundario)
                }
                .padding(.horizontal, 16).frame(height: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Tema.tarjeta))
        .padding(.horizontal)
    }

    private func filaRitmo(_ A: AnalisisMezcla, _ B: AnalisisMezcla, _ p: AutomixPlan.Plan) -> some View {
        let x = Int((A.bpm ?? 0).rounded()), y = Int((B.bpm ?? 0).rounded())
        return Toggle(isOn: Binding(get: { t.tempo != false && p.tempoOk }, set: { v in cambio { $0.tempo = v ? nil : false } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sincronizar ritmos").font(.body.weight(.medium))
                Text(p.tempoOk ? "Lleva la primera de \(x) a \(y) bpm, sin cambiar el tono" : "\(x) y \(y) bpm: demasiado lejos para igualarlas")
                    .font(.caption).foregroundStyle(Tema.secundario)
            }
        }
        .tint(.mint)
        .disabled(!p.tempoOk || !mix.editable)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Tema.tarjeta))
        .padding(.horizontal)
    }

    /// Qué tan bien combinan las dos canciones y qué se va a hacer con ellas.
    private func explicacion(_ A: AnalisisMezcla, _ B: AnalisisMezcla, _ p: AutomixPlan.Plan) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(AutomixPlan.explicacion(A, B, p))
            if AjustesMixLocal.exclusivos.contains(p.piezas.efecto) || p.samples.contains(where: { $0.barrido }) {
                Text("Los efectos nuevos y el barrido de samples se guardan en este iPhone.")
            }
            if t.estilo == TransicionDJ.personalizada {
                Text("En la web y en Android esta transición se oye como un fundido simple" + (p.samples.isEmpty ? "." : ", sin los samples."))
            } else if !p.samples.isEmpty {
                Text("En la web y en Android esta transición se oye sin los samples.")
            }
        }
        .font(.caption).foregroundStyle(Tema.secundario)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
    }

    // MARK: Opciones de una pieza (se pasa de una a otra deslizando)

    private func opciones(_ p: AutomixPlan.Plan) -> some View {
        VStack(spacing: 8) {
            TabView(selection: $pieza) {
                ForEach(PiezaDJ.allCases) { q in
                    tarjeta(q, p).padding(.horizontal, 12).tag(Optional(q))
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            HStack(spacing: 7) {
                ForEach(PiezaDJ.allCases) { q in
                    Capsule().fill(q == pieza ? q.color : Color.white.opacity(0.25)).frame(width: q == pieza ? 18 : 7, height: 7)
                }
            }
            .animation(.snappy, value: pieza)
            .accessibilityHidden(true)
        }
        .containerRelativeFrame(.vertical) { alto, _ in min(430, alto * 0.54) }
        .padding(.bottom, 6)
    }

    private func tarjeta(_ q: PiezaDJ, _ p: AutomixPlan.Plan) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Capsule().fill(q.color).frame(width: 4, height: 20)
                Text(q.nombre).font(.headline)
                Spacer()
                Button("Listo") { withAnimation(.snappy) { pieza = nil } }.font(.subheadline.weight(.bold)).foregroundStyle(.mint)
            }
            .padding(.horizontal, 18).frame(height: 54)
            Divider().overlay(Tema.linea)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(q.opciones.filter { $0.id != TransicionDJ.puente || !p.samples.isEmpty }) { o in
                        opcion(o, activa: q.valor(p.piezas) == o.id) {
                            var x = p.piezas
                            q.poner(o.id, en: &x)
                            personalizar(p, x)
                        }
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(white: 0.12)))
    }

    private func opcion(_ o: PiezaDJ.Opcion, activa: Bool, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(o.nombre).font(.body.weight(activa ? .semibold : .regular))
                    Text(o.desc).font(.caption).foregroundStyle(Tema.secundario).multilineTextAlignment(.leading)
                }
                Spacer()
                if activa { Image(systemName: "checkmark").font(.body.weight(.bold)).foregroundStyle(.mint) }
            }
            .padding(.horizontal, 18).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(activa ? .isSelected : [])
    }

    // MARK: Cambios

    /// Pasa a «Personalizada» partiendo de lo que se ve: la duración y los puntos de mezcla no se mueven.
    private func personalizar(_ p: AutomixPlan.Plan, _ piezas: PiezasDJ) {
        personal = piezas
        cambio { x in
            if x.estilo != TransicionDJ.personalizada {
                x.compases = p.compases
                x.salida = p.salida
                x.entrada = p.entrada
            }
            x.personalizar(piezas)
        }
    }

    /// Los samples cuentan desde el inicio de la mezcla: al poner el primero se fijan sus puntos y su duración.
    private func ponerSamples(_ l: [SampleDJ], puente: Bool) {
        guard let A = mix.analisis[a.id], let B = mix.analisis[b.id] else { return }
        let p = AutomixPlan.planear(A, B, t)
        cambio { x in
            if !l.isEmpty { x.compases = p.compases; x.salida = p.salida; x.entrada = p.entrada }
            x.samples = l.isEmpty ? nil : l
            if puente {
                var q = p.piezas
                q.volumen = TransicionDJ.puente; q.bucle = 0; q.ecualizador = "ninguno"; q.filtro = "ninguno"
                x.personalizar(q)
            }
        }
    }

    private func durar(_ n: Int, _ A: AnalisisMezcla, _ p: AutomixPlan.Plan) {
        cambio { x in
            // Los estilos hechos necesitan 4 compases; más corto, pasa a personalizada con las mismas piezas
            if n < 4, x.estilo != TransicionDJ.personalizada {
                x.entrada = p.entrada
                x.salida = p.salida
                x.personalizar(p.piezas)
            }
            x.compases = n
            // Si a la que sale no le alcanza, la mezcla empieza antes
            let necesita = Double(n) * p.barra * p.ritmo
            let fin = (A.duracion ?? 0) - 0.5
            if let s = x.salida, fin - s < necesita { x.salida = max(0, AutomixPlan.compasAntes(A, fin - necesita)) }
        }
    }

    private func cambio(_ hacer: (inout TransicionMezcla) -> Void) {
        guard mix.editable else { return }
        var nueva = t
        hacer(&nueva)
        guard nueva != t else { return }
        pasos.append(t)
        if pasos.count > 50 { pasos.removeFirst() }
        t = nueva
        oirSiToca(nueva)
    }

    private func deshacer() {
        guard let x = pasos.popLast() else { return }
        t = x
        Avisos.compartido.mostrar("Cambio deshecho")
        oirSiToca(x)
    }

    /// Guarda sin cerrar (al pasar a la transición anterior o siguiente).
    private func guardarSilencioso() {
        guard cambiada else { return }
        mix.cambiar(a, b, t)
        inicial = t
        pasos = []
    }

    private func guardar() {
        mix.cambiar(a, b, t)
        Avisos.compartido.mostrar("Transición guardada")
        cerrar()
    }

    private func guardarEstiloActual() {
        guard let A = mix.analisis[a.id], let B = mix.analisis[b.id] else { return }
        let plan = AutomixPlan.planear(A, B, t)
        let nombre = nombreEstilo.trimmingCharacters(in: .whitespacesAndNewlines)
        let nuevo = EstiloPropio(nombre: nombre.isEmpty ? "Mi estilo \(estilos.count + 1)" : nombre, piezas: plan.piezas)
        if let idx = estilos.firstIndex(where: { $0.nombre.caseInsensitiveCompare(nuevo.nombre) == .orderedSame }) {
            estilos[idx].piezas = nuevo.piezas
        } else {
            estilos.append(nuevo)
            if estilos.count > 12 { estilos.removeFirst() }
        }
        EstiloPropio.guardar(estilos)
        nombreEstilo = ""
        Avisos.compartido.mostrar("Estilo guardado")
    }

    // MARK: Navegación entre transiciones

    private func pedirIr(_ destino: Int) {
        guard destino >= 0, destino < canciones.count - 1, destino != i else { return }
        if cambiada {
            irA = destino
            confirmarCambio = true
        } else {
            moverA(destino)
        }
    }

    private func moverA(_ destino: Int) {
        guard destino >= 0, destino < canciones.count - 1 else { return }
        tareaOir?.cancel()
        tareaOir = nil
        reproductor.detenerPrevia()
        paradaManual = false
        repetir = false
        indice = destino
        let clave = "\(canciones[destino].id)-\(canciones[destino + 1].id)"
        let nueva = mix.transiciones[clave] ?? TransicionMezcla()
        inicial = nueva
        t = nueva
        pasos = []
        pieza = nil
        personal = nil
        elegida = .b
        zoom = 1
        centro = 0.5
    }

    // MARK: Escuchar

    private func alternar(_ p: AutomixPlan.Plan) {
        tareaOir?.cancel()
        if reproductor.previaSonando || reproductor.preparandoPrevia {
            paradaManual = true
            reproductor.detenerPrevia()
        } else {
            paradaManual = false
            reproductor.escucharTransicion(a, b, p)
        }
    }

    private func oirSiToca(_ nueva: TransicionMezcla) {
        guard alCambiar, let A = mix.analisis[a.id], let B = mix.analisis[b.id] else { return }
        let p = AutomixPlan.planear(A, B, nueva)
        tareaOir?.cancel()
        paradaManual = false
        tareaOir = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { reproductor.escucharTransicion(a, b, p) }
        }
    }
}
