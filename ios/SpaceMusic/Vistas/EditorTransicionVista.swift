import SwiftUI

/// Editor de la transición entre dos canciones de una playlist con Mix: las dos ondas sincronizadas, estilos de un
/// toque y, por separado, volumen, ecualizador, filtro, efectos y bucles. Se escucha aquí mismo; nada se guarda
/// hasta tocar «Guardar» y al cerrar vuelve la música que sonaba.
struct EditorTransicionVista: View {
    let mix: MixPlaylist
    let canciones: [Cancion]
    let i: Int

    @State private var t: TransicionMezcla
    private let inicial: TransicionMezcla
    @State private var pasos: [TransicionMezcla] = []
    @State private var pieza: PiezaDJ?
    @State private var personal: PiezasDJ?
    @State private var elegida = LienzoTransicion.Pista.b
    @State private var confirmarSalir = false
    @State private var confirmarTodas = false
    @State private var tareaOir: Task<Void, Never>?
    @State private var reproductor = Reproductor.compartido
    @State private var avisos = Avisos.compartido
    @AppStorage("mixEscucharAlCambiarV2") private var alCambiar = false
    @Environment(\.dismiss) private var cerrar

    init(mix: MixPlaylist, canciones: [Cancion], i: Int, pieza: PiezaDJ? = nil) {
        self.mix = mix
        self.canciones = canciones
        self.i = i
        let guardada = mix.transiciones["\(canciones[i].id)-\(canciones[i + 1].id)"] ?? TransicionMezcla()
        inicial = guardada
        _t = State(initialValue: guardada)
        _pieza = State(initialValue: pieza)
    }

    private var a: Cancion { canciones[i] }
    private var b: Cancion { canciones[i + 1] }
    private var cambiada: Bool { t != inicial && !(t.vacia && inicial.vacia) }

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
        .task { await mix.pedirOnda(a.id) }
        .task { await mix.pedirOnda(b.id) }
        .onDisappear { tareaOir?.cancel(); reproductor.cerrarPrevia() }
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
    }

    // MARK: Barra

    @ToolbarContentBuilder private var barra: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button { if cambiada { confirmarSalir = true } else { cerrar() } } label: { Image(systemName: "xmark") }
                .accessibilityLabel("Cerrar")
        }
        if mix.editable {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { deshacer() } label: { Label("Deshacer", systemImage: "arrow.uturn.backward") }.disabled(pasos.isEmpty)
                    Button { cambio { $0 = TransicionMezcla() } } label: { Label("Volver a automática", systemImage: "sparkles") }.disabled(t.vacia)
                    Button { confirmarTodas = true } label: { Label("Aplicar a toda la playlist", systemImage: "square.stack.3d.down.right") }
                    Divider()
                    Toggle(isOn: $alCambiar) { Label("Escuchar al cambiar", systemImage: "ear") }
                } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel("Más opciones")
            }
            ToolbarItem(placement: .confirmationAction) {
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
                             editable: mix.editable, elegida: $elegida, posicion: { reproductor.posicionPrevia }, mover: { pista, s in
                cambio { x in
                    if pista == .a { x.salida = s } else { x.entrada = s }
                }
            })
            HStack(spacing: 10) {
                menuDuracion(A, p)
                Button { alternar(p) } label: {
                    Label(reproductor.previaSonando ? "Detener" : "Escuchar", systemImage: reproductor.previaSonando ? "stop.fill" : "play.fill")
                        .font(.subheadline.weight(.bold)).foregroundStyle(.black)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 132, height: 42)
                        .background(Capsule().fill(.white))
                }
                .buttonStyle(.plain)
            }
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

    /// Estilos de un toque.
    private func fichas(_ p: AutomixPlan.Plan) -> some View {
        let actual = t.estilo ?? "auto"
        return ScrollViewReader { lector in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ficha("Personalizada", "slider.vertical.3", actual == TransicionDJ.personalizada) {
                        if actual != TransicionDJ.personalizada { personalizar(p, personal ?? p.piezas) }
                    }
                    .id(TransicionDJ.personalizada)
                    ForEach(Self.estilosRapidos, id: \.self) { e in
                        ficha(e == "auto" ? "Auto" : AutomixPlan.nombre(e), e == "auto" ? "sparkles" : nil, actual == e) {
                            if actual == TransicionDJ.personalizada { personal = p.piezas }
                            cambio { $0.usar(e) }
                        }
                        .id(e)
                    }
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
                Text(nombre).font(.subheadline.weight(.semibold))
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
                if q != .bucle { Divider().overlay(Tema.linea).padding(.leading, 32) }
            }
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
                    ForEach(q.opciones) { o in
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
        cambio { x in
            if x.estilo != TransicionDJ.personalizada {
                x.compases = p.compases
                x.salida = p.salida
                x.entrada = p.entrada
            }
            x.personalizar(piezas)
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
        oirSiToca(x)
    }

    private func guardar() {
        mix.cambiar(a, b, t)
        Avisos.compartido.mostrar("Transición guardada")
        cerrar()
    }

    // MARK: Escuchar

    private func alternar(_ p: AutomixPlan.Plan) {
        tareaOir?.cancel()
        if reproductor.previaSonando { reproductor.detenerPrevia() } else { reproductor.escucharTransicion(a, b, p) }
    }

    /// Lo que suena siempre es lo que se ve: si se cambia algo mientras suena, vuelve a empezar (con una pausa breve
    /// por si se siguen tocando cosas).
    private func oirSiToca(_ nueva: TransicionMezcla) {
        guard alCambiar || reproductor.previaSonando, let A = mix.analisis[a.id], let B = mix.analisis[b.id] else { return }
        let p = AutomixPlan.planear(A, B, nueva)
        tareaOir?.cancel()
        tareaOir = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { reproductor.escucharTransicion(a, b, p) }
        }
    }
}
