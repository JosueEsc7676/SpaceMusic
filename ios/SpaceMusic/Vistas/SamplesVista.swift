import SwiftUI

/// Samples de una transición: cortar trozos de las dos canciones (o de otra), ponerlos en la mezcla, tocarlos en vivo
/// con ocho botones y cambiarles el tono, el sentido o el ritmo. Siempre suenan mientras una canción termina y entra la otra.
struct SamplesVista: View {
    let mix: MixPlaylist
    let a: Cancion, b: Cancion
    let A: AnalisisMezcla, B: AnalisisMezcla
    let plan: AutomixPlan.Plan
    let puedeDeshacer: Bool
    let cambiar: ([SampleDJ], Bool) -> Void
    let alternarPrevia: () -> Void
    let escuchar: () -> Void
    let deshacer: () -> Void

    enum Zona: String, CaseIterable { case cortar = "Cortar", mios = "Mis samples", botones = "Botones" }

    @State var zona = Zona.cortar
    @State private var elegido: String?
    @State private var origen: Cancion?
    @State private var buscando = false
    @AppStorage("ordenSamples") private var ordenSamples = 0
    private var ordenados: [SampleDJ] {
        mios.sorted {
            if ordenSamples == 0 && $0.favorito != $1.favorito { return $0.favorito }
            if ordenSamples == 2 && $0.bpm != $1.bpm { return $0.bpm < $1.bpm }
            return $0.nombre.localizedStandardCompare($1.nombre) == .orderedAscending
        }
    }
    @State private var mios = MisSamples.cargar()
    @State private var botones: [SampleDJ?] = []
    @State private var nombrando: SampleDJ?
    @State private var nombre = ""
    @State private var r = Reproductor.compartido
    @State private var tablero = BotonesSamples.compartido
    @State private var estudio = EstudioSamples.compartido
    @State private var avisos = Avisos.compartido
    @Environment(\.dismiss) private var cerrar

    static let color = Color(red: 0.35, green: 0.78, blue: 1.0)
    private var samples: [SampleDJ] { plan.samples }
    private var beat: Double { plan.barra / 4 }
    private var tiempos: Int { plan.compases * 4 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    CarrilSamples(plan: plan, elegido: $elegido, sonando: r.previaSonando, posicion: { r.posicionVisualPrevia }, mover: mover)
                        .padding(.horizontal)
                    acciones
                    if let s = samples.first(where: { $0.id == elegido }) {
                        ficha(s)
                    } else {
                        Picker("Sección", selection: $zona) { ForEach(Zona.allCases, id: \.self) { Text($0.rawValue) } }
                            .pickerStyle(.segmented).padding(.horizontal)
                        switch zona {
                        case .cortar: cortar
                        case .mios: misSamples
                        case .botones: panelBotones
                        }
                    }
                }
                .padding(.vertical, 12)
            }
            .background(Tema.fondo.ignoresSafeArea())
            .navigationTitle("Samples")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: deshacer) { Image(systemName: "arrow.uturn.backward") }.disabled(!puedeDeshacer).accessibilityLabel("Deshacer")
                }
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { cerrar() }.bold().tint(.mint) }
            }
            .overlay(alignment: .bottom) {
                if let t = avisos.texto {
                    Text(t).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                        .padding(.horizontal, 16).padding(.vertical, 10).background(Capsule().fill(Color(white: 0.2)))
                        .padding(.horizontal).padding(.bottom, 12).allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(.spring(duration: 0.3), value: avisos.texto)
            .animation(.snappy, value: elegido)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $buscando) {
            BuscarParaSample(mix: mix) { c in origen = c; buscando = false }
        }
        .alert("Guardar sample", isPresented: Binding(get: { nombrando != nil }, set: { if !$0 { nombrando = nil } })) {
            TextField("Nombre", text: $nombre)
            Button("Guardar") { guardarMio() }
            Button("Cancelar", role: .cancel) { nombrando = nil }
        }
        .onAppear { if botones.isEmpty { llenarBotones() } }
        .onChange(of: r.previaSonando) { _, suena in if !suena, tablero.grabando { terminarGrabacion() } }
        .onChange(of: estudio.sinSeparacion) { _, no in
            if no { avisos.mostrar("Este iPhone no puede separar la voz de ese trozo: suena completo") }
        }
        .onDisappear { tablero.callar() }
    }

    // MARK: Botones de arriba

    private var acciones: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button(action: alternarPrevia) {
                    Group {
                        if r.preparandoPrevia { HStack(spacing: 8) { ProgressView().tint(.black); Text("Preparando") } }
                        else { Label(r.previaSonando ? "Detener" : "Escuchar la mezcla", systemImage: r.previaSonando ? "stop.fill" : "play.fill") }
                    }
                    .font(.subheadline.weight(.bold)).foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity).frame(height: 44).background(Capsule().fill(.white))
                }
                .buttonStyle(.plain)
                if !samples.isEmpty {
                    Button { elegido = nil; cambiar([], false) } label: {
                        Image(systemName: "trash").font(.subheadline.weight(.bold)).frame(width: 44, height: 44)
                            .background(Circle().fill(Color.white.opacity(0.1)))
                    }
                    .buttonStyle(.plain).accessibilityLabel("Quitar todos los samples")
                }
            }
            HStack(spacing: 10) {
                idea("Sorpréndeme", "dice") {
                    let l = IdeasSamples.sorpresa(ideas(a, A), ideas(b, B), tiempos: tiempos)
                    aplicar(l, vacio: "No encontré trozos para esta mezcla")
                }
                idea("Puente", "point.topleft.down.to.point.bottomright.curvepath") {
                    let l = IdeasSamples.puente(ideas(a, A), ideas(b, B), tiempos: tiempos, beat: beat)
                    aplicar(l, puente: true, vacio: "No encontré trozos para el puente")
                }
            }
        }
        .padding(.horizontal)
    }

    private func idea(_ t: String, _ icono: String, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Label(t, systemImage: icono).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).frame(height: 40).background(Capsule().fill(Color.white.opacity(0.09)))
        }
        .buttonStyle(.plain)
    }

    private func aplicar(_ l: [SampleDJ], puente: Bool = false, vacio: String) {
        elegido = nil
        if l.isEmpty { avisos.mostrar(vacio) } else { cambiar(l, puente) }
    }

    private func ideas(_ c: Cancion, _ an: AnalisisMezcla) -> [SampleDJ] {
        IdeasSamples.sugerencias(an, mix.ondas[c.id], cancion: c.id, titulo: c.nombre)
    }

    // MARK: Cambios

    private func agregar(_ s: SampleDJ, en: Double? = nil) {
        guard samples.count < SampleDJ.maximo else { avisos.mostrar("Caben \(SampleDJ.maximo) samples en cada transición"); return }
        var x = s
        x.id = SampleDJ.nuevoId()
        // Al final de lo que ya hay, o al principio si no queda sitio
        let libre = samples.map { $0.fin(beat: beat) }.max() ?? 0
        x.en = en ?? (libre.rounded(.up) < Double(tiempos) ? libre.rounded(.up) : 0)
        cambiar(samples + [x], false)
        elegido = x.id
    }

    private func editar(_ id: String, _ hacer: (inout SampleDJ) -> Void) {
        guard let i = samples.firstIndex(where: { $0.id == id }) else { return }
        var l = samples
        hacer(&l[i])
        if l != samples { cambiar(l, false) }
    }

    private func mover(_ id: String, _ en: Double) { editar(id) { $0.en = min(Double(tiempos) - 0.25, max(0, en)) } }

    private func guardarMio() {
        guard var s = nombrando else { return }
        let n = nombre.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { s.nombre = String(n.prefix(40)) }
        s.id = SampleDJ.nuevoId(); s.en = 0; s.veces = 1
        mios.append(s)
        MisSamples.guardar(mios)
        mios = MisSamples.cargar()
        nombrando = nil
        avisos.mostrar("Guardado en Mis samples")
    }

    // MARK: Un sample de la mezcla

    private func ficha(_ s: SampleDJ) -> some View {
        VStack(spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.nombre).font(.headline).lineLimit(2)
                    Text("Empieza en el compás \(Int(s.en) / 4 + 1), beat \(Int(s.en) % 4 + 1)").font(.caption).foregroundStyle(Tema.secundario)
                }
                Spacer()
                Button("Cerrar") { elegido = nil }.font(.subheadline.weight(.bold)).foregroundStyle(.mint)
            }
            HStack(spacing: 8) {
                boton(tablero.cargando.contains(s.id) ? "Cargando" : "Oír", "speaker.wave.2.fill") { Task { await tablero.oir(s, beat: beat) } }
                boton("Duplicar", "plus.square.on.square") { agregar(s, en: s.fin(beat: beat) < Double(tiempos) ? s.fin(beat: beat) : nil) }
                boton("Guardar", "star") { nombre = s.nombre; nombrando = s }
                boton("Quitar", "trash") { elegido = nil; cambiar(samples.filter { $0.id != s.id }, false) }
            }
            Menu {
                ForEach([1, 2, 4, 8, 16], id: \.self) { cuartos in
                    Button(cuartos == 1 ? "¼ beat" : cuartos == 2 ? "½ beat" : "\(cuartos / 4) beats") {
                        editar(s.id) {
                            $0.beats = max(1, cuartos / 4)
                            $0.cortes = cuartos < 4 ? 4 / cuartos : 0
                            $0.veces = max(2, 4 / $0.beats)
                        }
                    }
                }
            } label: { Label("Bucle a tempo", systemImage: "repeat") }
            opcionLargo(s.beats) { n in editar(s.id) { $0.beats = n } }
            Stepper(value: Binding(get: { s.veces }, set: { v in editar(s.id) { $0.veces = v } }), in: 1...32) {
                dato("Se repite", s.veces == 1 ? "1 vez" : "\(s.veces) veces")
            }
            Stepper(value: Binding(get: { s.tono }, set: { v in editar(s.id) { $0.tono = v } }), in: -12...12) {
                dato("Tono", s.tono == 0 ? "Normal" : (s.tono > 0 ? "+" : "−") + "\(abs(s.tono)) " + (s.tono > 0 ? "más agudo" : "más grave"))
            }
            ControlVolumenSample(valor: s.volumen) { v in editar(s.id) { $0.volumen = v } }.id(s.id)
            VStack(alignment: .leading, spacing: 8) {
                Text("Cortado en pedacitos").font(.subheadline)
                Picker("Cortado", selection: Binding(get: { s.cortes }, set: { v in editar(s.id) { $0.cortes = v } })) {
                    ForEach(SampleDJ.cortesPosibles, id: \.self) { Text($0 == 0 ? "No" : "\($0)") }
                }
                .pickerStyle(.segmented)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Qué suena").font(.subheadline)
                Picker("Qué suena", selection: Binding(get: { s.parte }, set: { v in editar(s.id) { $0.parte = v } })) {
                    Text("Todo").tag("todo"); Text("Solo voz").tag("voz"); Text("Solo música").tag("musica")
                }
                .pickerStyle(.segmented)
                if s.parte != "todo" {
                    Text("En prueba: lo separa el iPhone y el resultado cambia según la canción.").font(.caption).foregroundStyle(Tema.secundario)
                }
            }
            Toggle("Barrido de filtro", isOn: Binding(get: { s.barrido }, set: { v in editar(s.id) { $0.barrido = v } })).tint(.mint)
            Toggle("Al revés", isOn: Binding(get: { s.reves }, set: { v in editar(s.id) { $0.reves = v } })).tint(.mint)
            Toggle("Eco al final", isOn: Binding(get: { s.eco }, set: { v in editar(s.id) { $0.eco = v } })).tint(.mint)
        }
        .font(.subheadline)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Tema.tarjeta))
        .padding(.horizontal)
    }

    private func dato(_ t: String, _ v: String) -> some View {
        HStack { Text(t); Spacer(); Text(v).foregroundStyle(Tema.secundario).monospacedDigit() }
    }

    private func boton(_ t: String, _ icono: String, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            VStack(spacing: 4) {
                Image(systemName: icono).font(.body.weight(.semibold)).frame(height: 20)
                Text(t).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity).frame(height: 52)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }

    private func opcionLargo(_ n: Int, _ poner: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Duración en beats").font(.subheadline)
            Picker("Duración", selection: Binding(get: { n }, set: poner)) {
                ForEach(SampleDJ.largos, id: \.self) { Text("\($0)") }
            }
            .pickerStyle(.segmented)
        }
    }

    // MARK: Cortar

    private var cancionOrigen: Cancion { origen ?? a }

    @ViewBuilder private var cortar: some View {
        let c = cancionOrigen
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                fuente(a, "La que sale"); fuente(b, "La que entra")
                Button { buscando = true } label: {
                    let otra = c.id != a.id && c.id != b.id
                    etiquetaFuente(otra ? c.nombre : "Otra…", otra ? "Elegida" : "Tu biblioteca", activa: otra)
                }
                .buttonStyle(.plain)
            }
            if let an = mix.analisis[c.id], an.esValido {
                SelectorTrozo(cancion: c, an: an, onda: mix.ondas[c.id], ideas: ideas(c, an), cargando: { tablero.cargando.contains($0) },
                              oir: { s in Task { await tablero.oir(s, beat: beat) } }, agregar: { agregar($0) })
                    .id(c.id)
            } else {
                ProgressView("Analizando la canción…").font(.footnote).padding(.vertical, 30)
            }
        }
        .padding(.horizontal)
        .task(id: c.id) { await mix.pedirOnda(c.id) }
    }

    private func fuente(_ c: Cancion, _ t: String) -> some View {
        Button { origen = c } label: { etiquetaFuente(c.nombre, t, activa: cancionOrigen.id == c.id) }.buttonStyle(.plain)
    }

    private func etiquetaFuente(_ t: String, _ sub: String, activa: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(t).font(.footnote.weight(.semibold)).lineLimit(1)
            Text(sub).font(.caption2).opacity(0.7).lineLimit(1)
        }
        .foregroundStyle(activa ? .black : Tema.texto)
        .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(activa ? Self.color : Color.white.opacity(0.08)))
        .accessibilityAddTraits(activa ? .isSelected : [])
    }

    // MARK: Mis samples

    @ViewBuilder private var misSamples: some View {
        if mios.isEmpty {
            EstadoVista(icono: "star", titulo: "Aún no guardas samples", texto: "Corta un trozo, añádelo a la mezcla y toca Guardar. Aquí los tendrás para cualquier playlist.")
                .frame(height: 220)
        } else {
            VStack(spacing: 0) {
                Picker("Orden", selection: $ordenSamples) {
                    Text("Favoritos").tag(0)
                    Text("Nombre").tag(1)
                    Text("BPM").tag(2)
                }.pickerStyle(.segmented).padding(10)
                ForEach(ordenados) { s in
                    HStack(spacing: 12) {
                        Button { Task { await tablero.oir(s, beat: beat) } } label: {
                            Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Self.color).frame(width: 36, height: 44)
                        }
                        .accessibilityLabel("Oír \(s.nombre)")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.nombre).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text("\(s.beats) beats · \(Int(s.bpm.rounded())) bpm").font(.caption).foregroundStyle(Tema.secundario)
                        }
                        Spacer()
                        Button {
                            if let i = mios.firstIndex(where: { $0.id == s.id }) {
                                mios[i].favorito.toggle()
                                MisSamples.guardar(mios)
                            }
                        } label: {
                            Image(systemName: s.favorito ? "star.fill" : "star").frame(width: 32, height: 44)
                        }.accessibilityLabel(s.favorito ? "Quitar de favoritos" : "Marcar favorito")
                        Button { mios.removeAll { $0.id == s.id }; MisSamples.guardar(mios) } label: {
                            Image(systemName: "trash").foregroundStyle(Tema.secundario).frame(width: 36, height: 44)
                        }
                        .accessibilityLabel("Borrar \(s.nombre)")
                        Button { agregar(s) } label: { Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(.mint).frame(width: 36, height: 44) }
                            .accessibilityLabel("Añadir \(s.nombre) a la mezcla")
                    }
                    .buttonStyle(.plain).padding(.horizontal, 14).frame(height: 58)
                    if s.id != ordenados.last?.id { Divider().overlay(Tema.linea).padding(.leading, 60) }
                }
            }
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Tema.tarjeta))
            .padding(.horizontal)
        }
    }

    // MARK: Botones en vivo

    private func llenarBotones() {
        var l = Array(mios.suffix(4))
        l += ideas(a, A) + ideas(b, B)
        botones = (0..<BotonesSamples.cuantos).map { $0 < l.count ? l[$0] : nil }
    }

    private var panelBotones: some View {
        VStack(spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(0..<botones.count, id: \.self) { i in almohadilla(i) }
            }
            HStack(spacing: 10) {
                Button {
                    if tablero.grabando { r.detenerPrevia() } else { tablero.empezarGrabacion(); escuchar() }
                } label: {
                    Label(tablero.grabando ? "Terminar (\(tablero.grabados.count))" : "Grabar sobre la mezcla", systemImage: tablero.grabando ? "stop.fill" : "record.circle")
                        .font(.subheadline.weight(.bold)).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 44)
                        .background(Capsule().fill(Color(red: 0.9, green: 0.2, blue: 0.25)))
                }
                .buttonStyle(.plain)
                Button { llenarBotones() } label: {
                    Image(systemName: "arrow.clockwise").font(.subheadline.weight(.bold)).frame(width: 44, height: 44)
                        .background(Circle().fill(Color.white.opacity(0.1)))
                }
                .buttonStyle(.plain).accessibilityLabel("Volver a llenar los botones")
            }
            Text("Toca los botones mientras suena la mezcla: caen siempre a tiempo. Con «Grabar» quedan guardados donde los tocaste. Mantén pulsado un botón para cambiar su sample.")
                .font(.caption).foregroundStyle(Tema.secundario)
        }
        .padding(.horizontal)
        .task {
            for s in botones.compactMap({ $0 }) { await tablero.precargar(s, beat: beat) }
        }
    }

    private func almohadilla(_ i: Int) -> some View {
        let s = botones[i]
        let suena = tablero.sonando.contains(i)
        let tinte = Color(hue: Double(i) / 8, saturation: 0.55, brightness: 1)
        return RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(s == nil ? Color.white.opacity(0.06) : tinte.opacity(suena ? 1 : 0.28))
            .overlay {
                if let s {
                    Text(s.nombre.components(separatedBy: " · ").first ?? s.nombre).font(.caption.weight(.bold)).multilineTextAlignment(.center)
                        .lineLimit(3).minimumScaleFactor(0.7).foregroundStyle(suena ? .black : .white).padding(6)
                } else { Image(systemName: "plus").foregroundStyle(Tema.secundario) }
            }
            .frame(height: 78)
            .scaleEffect(suena ? 0.96 : 1)
            .animation(.snappy(duration: 0.12), value: suena)
            .onTapGesture { if let s { Task { await tablero.tocar(i, s, plan: plan) } } }
            .sensoryFeedback(.impact(weight: .medium), trigger: suena) { _, nuevo in nuevo }
            .contextMenu {
                ForEach(mios) { m in Button(m.nombre) { botones[i] = m } }
                ForEach(ideas(a, A) + ideas(b, B)) { m in Button(m.nombre) { botones[i] = m } }
                if s != nil { Button("Dejar vacío", role: .destructive) { botones[i] = nil } }
            }
            .accessibilityElement().accessibilityAddTraits(.isButton)
            .accessibilityLabel("Botón \(i + 1): \(s?.nombre ?? "vacío")")
            .accessibilityAction { if let s { Task { await tablero.tocar(i, s, plan: plan) } } }
    }

    private func terminarGrabacion() {
        let l = tablero.terminarGrabacion()
        guard !l.isEmpty else { avisos.mostrar("No tocaste ningún botón durante la mezcla"); return }
        let caben = Array(l.prefix(max(0, SampleDJ.maximo - samples.count)))
        cambiar(samples + caben, false)
        avisos.mostrar(caben.count == l.count ? "Grabado: \(l.count) " + (l.count == 1 ? "toque" : "toques") : "Se guardaron \(caben.count) de \(l.count): no caben más")
    }
}

/// El volumen se aplica al soltar: así la prueba no se reinicia con cada milímetro.
private struct ControlVolumenSample: View {
    let valor: Double
    let poner: (Double) -> Void
    @State private var v = 0.9
    var body: some View {
        HStack(spacing: 12) {
            Text("Volumen")
            Slider(value: $v, in: 0.1...1.5) { moviendo in if !moviendo { poner((v * 20).rounded() / 20) } }.tint(SamplesVista.color)
            Text("\(Int((v * 100).rounded())) %").foregroundStyle(Tema.secundario).monospacedDigit().frame(width: 52, alignment: .trailing)
        }
        .onAppear { v = valor }
        .onChange(of: valor) { _, n in v = n }
    }
}

/// Los samples colocados en la mezcla: se arrastran de un tiempo a otro y se tocan para editarlos.
struct CarrilSamples: View {
    let plan: AutomixPlan.Plan
    @Binding var elegido: String?
    var sonando = false
    let posicion: () -> Double?
    let mover: (String, Double) -> Void
    @State private var arrastrado: String?
    @State private var dx: CGFloat = 0

    private static let alto: CGFloat = 32

    var body: some View {
        let beat = plan.barra / 4, tiempos = Double(max(1, plan.compases * 4))
        let filas = IdeasSamples.filas(plan.samples, beat: beat)
        VStack(spacing: 6) {
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.07))
                    Canvas { ctx, t in
                        let n = plan.compases
                        for k in 1..<max(2, n) where k < n {
                            let x = t.width * CGFloat(k) / CGFloat(n)
                            ctx.fill(Path(CGRect(x: x, y: 6, width: 1, height: t.height - 12)), with: .color(.white.opacity(k % 4 == 0 ? 0.2 : 0.08)))
                        }
                    }
                    if plan.piezas.volumen == TransicionDJ.puente {
                        Rectangle().fill(SamplesVista.color.opacity(0.1)).frame(width: w / 2).offset(x: w / 4)
                    }
                    ForEach(plan.samples.filter { $0.en < tiempos }) { s in
                        let x = w * CGFloat(s.en / tiempos)
                        let ancho = max(10, min(w - x, w * CGFloat((s.fin(beat: beat) - s.en) / tiempos)))
                        let activo = elegido == s.id
                        HStack(spacing: 0) {
                            Text(s.nombre.components(separatedBy: " · ").first ?? s.nombre).font(.system(size: 10, weight: .bold)).lineLimit(1).padding(.horizontal, 5)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(.black)
                        .frame(width: ancho - 1, height: Self.alto - 4)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(activo ? Color.mint : SamplesVista.color))
                        .clipped()
                        .contentShape(Rectangle())
                        .offset(x: x + (arrastrado == s.id ? dx : 0), y: 8 + CGFloat(filas[s.id] ?? 0) * Self.alto)
                        .onTapGesture { elegido = activo ? nil : s.id }
                        .gesture(DragGesture(minimumDistance: 6)
                            .onChanged { arrastrado = s.id; dx = $0.translation.width }
                            .onEnded { _ in
                                let en = s.en + Double(dx / w) * tiempos
                                arrastrado = nil; dx = 0
                                mover(s.id, en.rounded())
                            })
                        .accessibilityElement().accessibilityAddTraits(.isButton)
                        .accessibilityLabel("\(s.nombre), beat \(Int(s.en) + 1)")
                        .accessibilityAdjustableAction { d in mover(s.id, s.en + (d == .increment ? 1 : -1)) }
                    }
                    if plan.samples.isEmpty {
                        Text("Corta un trozo y añádelo, o toca Sorpréndeme").font(.footnote).foregroundStyle(Tema.secundario)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    TimelineView(.animation(paused: !sonando)) { _ in
                        let ahora = sonando ? posicion() : nil
                        if let s = ahora, s >= 0, s <= plan.largo {
                            Capsule().fill(.white).frame(width: 2.5).offset(x: w * CGFloat(s / max(0.1, plan.largo)))
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
            .frame(height: Self.alto * 3 + 16)
            HStack {
                Text("Termina la primera"); Spacer(); Text("\(plan.compases) compases · \(Int(plan.largo.rounded())) s"); Spacer(); Text("Entra la segunda")
            }
            .font(.caption2).foregroundStyle(Tema.secundario).lineLimit(1)
        }
    }
}

/// Elegir el trozo de una canción: arriba la canción entera y abajo el trozo de cerca, que cae siempre en un beat.
struct SelectorTrozo: View {
    let cancion: Cancion
    let an: AnalisisMezcla
    let onda: OndaDetalle?
    let ideas: [SampleDJ]
    let cargando: (String) -> Bool
    let oir: (SampleDJ) -> Void
    let agregar: (SampleDJ) -> Void

    @State private var inicio: Double?
    @State private var beats = 4
    @State private var corrida = 0.0
    @State private var titulo: String?

    private var periodo: Double { an.periodo ?? 0.5 }
    private var dura: Double { Double(beats) * periodo }
    private var total: Double { max(1, an.duracion ?? Double(cancion.duracionSegundos)) }
    private var desde: Double { inicio ?? ideas.first?.inicio ?? an.entrada ?? 0 }
    private var actual: SampleDJ {
        SampleDJ(cancion: cancion.id, nombre: titulo ?? "\(Formato.duracion(Int(desde))) · \(cancion.nombre)", inicio: desde, beats: beats, bpm: an.bpm ?? 120)
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Text("\(Int((an.bpm ?? 0).rounded())) bpm").font(.footnote.weight(.semibold))
                if let c = an.camelot, !c.isEmpty { EtiquetaTono(camelot: c) }
                Spacer()
                Text("Desde \(Formato.duracion(Int(desde)))").font(.footnote).foregroundStyle(Tema.secundario).monospacedDigit()
            }
            if !ideas.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(ideas.enumerated()), id: \.offset) { _, s in
                            let activa = abs(s.inicio - desde) < 0.01 && s.beats == beats
                            Button {
                                withAnimation(.snappy) { inicio = s.inicio; beats = s.beats }
                                titulo = s.nombre
                            } label: {
                                Label(s.nombre.components(separatedBy: " · ").first ?? "", systemImage: "sparkles")
                                    .font(.footnote.weight(.semibold)).foregroundStyle(activa ? .black : Tema.texto)
                                    .padding(.horizontal, 12).frame(height: 34)
                                    .background(Capsule().fill(activa ? SamplesVista.color : Color.white.opacity(0.09)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            completa
            cerca
            HStack(spacing: 10) {
                paso("chevron.left", -1)
                Picker("Duración en beats", selection: $beats) { ForEach(SampleDJ.largos, id: \.self) { Text("\($0)") } }.pickerStyle(.segmented)
                paso("chevron.right", 1)
            }
            Text("Duración en beats. Las flechas mueven el corte un beat.").font(.caption).foregroundStyle(Tema.secundario)
            HStack(spacing: 10) {
                Button { oir(actual) } label: {
                    Label("Oír", systemImage: "speaker.wave.2.fill").frame(maxWidth: .infinity).frame(height: 44)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                }
                Button { agregar(actual) } label: {
                    Label("Añadir a la mezcla", systemImage: "plus").foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity).frame(height: 44).background(Capsule().fill(.mint))
                }
            }
            .font(.subheadline.weight(.bold)).buttonStyle(.plain)
        }
    }

    private func paso(_ icono: String, _ n: Int) -> some View {
        Button { poner(desde + Double(n) * periodo) } label: {
            Image(systemName: icono).font(.footnote.weight(.bold)).frame(width: 36, height: 34)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.1)))
        }
        .buttonStyle(.plain).accessibilityLabel(n < 0 ? "Un beat antes" : "Un beat después")
    }

    private func poner(_ s: Double) {
        let x = min(max(0, s), max(0, total - dura - 0.2))
        inicio = AutomixPlan.alTiempo(an, x)
        titulo = nil
    }

    private func barras(_ ctx: GraphicsContext, _ t: CGSize, de a: Double, a b: Double, dentro: (Double) -> Bool) {
        var x: CGFloat = 0
        while x < t.width {
            let s0 = a + Double(x / t.width) * (b - a), s1 = a + Double((x + 3) / t.width) * (b - a)
            let v = LienzoTransicion.valores(an, onda, s0, s1)
            let h = max(1.5, CGFloat(min(1, max(v.0, v.1, v.2))) * (t.height - 8))
            ctx.fill(Path(roundedRect: CGRect(x: x, y: (t.height - h) / 2, width: 2, height: h), cornerRadius: 1),
                     with: .color(dentro(s0) ? SamplesVista.color : .white.opacity(0.28)))
            x += 3
        }
    }

    private var completa: some View {
        GeometryReader { g in
            Canvas { ctx, t in barras(ctx, t, de: 0, a: total) { $0 >= desde - total * 0.004 && $0 <= desde + dura + total * 0.004 } }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { poner(Double($0.location.x / max(1, g.size.width)) * total - dura / 2) })
        }
        .frame(height: 44)
        .accessibilityElement().accessibilityLabel("Canción completa. El trozo empieza en \(Formato.duracion(Int(desde)))")
        .accessibilityAdjustableAction { d in poner(desde + (d == .increment ? 4 : -4) * periodo) }
    }

    private var cerca: some View {
        let vista = max(6, dura * 2), a = desde + corrida + dura / 2 - vista / 2
        return GeometryReader { g in
            let w = g.size.width, caja = w * CGFloat(dura / vista)
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.05))
                Canvas { ctx, t in
                    for q in AutomixPlan.tiempos(an, a, a + vista) {
                        let x = CGFloat((q.t - a) / vista) * t.width
                        ctx.fill(Path(CGRect(x: x, y: 0, width: 1, height: t.height)), with: .color(.white.opacity(q.fuerte ? 0.22 : 0.08)))
                    }
                    let s0 = desde + corrida
                    barras(ctx, t, de: a, a: a + vista) { $0 >= s0 && $0 < s0 + dura }
                }
                RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(SamplesVista.color, lineWidth: 2).frame(width: caja)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { corrida = -Double($0.translation.width / max(1, w)) * vista }
                .onEnded { _ in let s = desde + corrida; corrida = 0; poner(s) })
        }
        .frame(height: 104)
        .accessibilityHidden(true)
    }
}

/// Buscar otra canción de la biblioteca para sacar un sample.
private struct BuscarParaSample: View {
    let mix: MixPlaylist
    let elegir: (Cancion) -> Void
    @State private var texto = ""
    @State private var lista: [Cancion] = []
    @State private var analizando: Int?
    @Environment(\.dismiss) private var cerrar

    var body: some View {
        NavigationStack {
            List(lista) { c in
                Button {
                    guard analizando == nil else { return }
                    analizando = c.id
                    Task {
                        let listo = await mix.traerAnalisis(de: c.id)
                        analizando = nil
                        if listo { elegir(c) } else { Avisos.compartido.mostrar("Esa canción aún no está analizada. Prueba en unos minutos."); cerrar() }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Portada(ruta: c.portadaUrl, tamano: 44, radio: 6)
                        VStack(alignment: .leading) {
                            Text(c.nombre).lineLimit(1)
                            Text(c.artista).font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
                        }
                        Spacer()
                        if analizando == c.id { ProgressView() }
                    }
                }
                .buttonStyle(.plain)
            }
            .overlay {
                if lista.isEmpty { EstadoVista(icono: "magnifyingglass", titulo: texto.isEmpty ? "Busca una canción" : "Sin resultados", texto: "Solo salen las de tu biblioteca: necesitan el análisis del ritmo.") }
            }
            .searchable(text: $texto, placement: .navigationBarDrawer(displayMode: .always), prompt: "Canción o artista")
            .navigationTitle("Elegir canción").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { cerrar() } } }
        }
        .preferredColorScheme(.dark)
        .task(id: texto) {
            let q = texto.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2 else { lista = []; return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let l: [Cancion] = try? await API.get("/api/canciones/buscar?q=\(API.codificar(q))&limite=40") else { return }
            if !Task.isCancelled { lista = l.filter { $0.id > 0 } }
        }
    }
}
