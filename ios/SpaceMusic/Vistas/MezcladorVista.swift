import SwiftUI

/// Mix de una playlist, como el de Spotify, dentro de la misma pantalla de la playlist (igual que la web):
///  · Botón «Mix»: lo activa o lo apaga para esa playlist (se guarda en el servidor; si no la editas, solo para ti).
///  · Con el Mix activo, entre cada canción aparece su transición (estilo, duración, BPM y tonalidad).
///  · Tocar una transición abre una hoja sencilla: estilos de un toque, duración con un deslizador, arrastrar la onda
///    para mover el punto de mezcla e igualar el tempo. Cada cambio se guarda solo y se escucha al instante.
@MainActor @Observable
final class MixPlaylist {
    let playlistId: Int
    var activo = false
    var editable = false
    var transiciones: [String: TransicionMezcla] = [:]
    var analisis: [Int: AnalisisMezcla] = [:]
    var cargado = false
    @ObservationIgnored private var guardado: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var sondeo: Task<Void, Never>?

    private struct Lote: Decodable { let analisis: [String: AnalisisMezcla]? }
    private struct Datos: Decodable { let transiciones: [String: TransicionMezcla]?; let activo: Bool?; let editable: Bool? }
    private struct Orden: Decodable { let ids: [Int]; let analizadas: Int? }

    init(playlistId: Int) { self.playlistId = playlistId }

    private var claveLocal: String { "mixLocal-\(playlistId)" }

    func cargar(_ canciones: [Cancion]) async {
        if let d: Datos = try? await API.get("/api/playlists/\(playlistId)/mezcla") {
            transiciones = d.transiciones ?? [:]
            editable = d.editable ?? false
            activo = editable ? (d.activo ?? false) : ((d.activo ?? false) || UserDefaults.standard.bool(forKey: claveLocal))
        }
        cargado = true
        Reproductor.compartido.fijarTransiciones(playlistId, transiciones, activo: activo)
        if activo { vigilar(canciones) }
    }

    func alternar(_ canciones: [Cancion]) async {
        activo.toggle()
        Reproductor.compartido.fijarTransiciones(playlistId, transiciones, activo: activo)
        Avisos.compartido.mostrar(activo ? "Mix activado: esta playlist suena mezclada como un DJ" : "Mix desactivado")
        if editable {
            do { try await enviar(["activo": activo]) } catch { Avisos.compartido.error(error) }
        } else { UserDefaults.standard.set(activo, forKey: claveLocal) }
        if activo { vigilar(canciones) } else { sondeo?.cancel() }
    }

    /// Pide los análisis que faltan (y vuelve a preguntar cada 10 s mientras falten).
    func vigilar(_ canciones: [Cancion]) {
        sondeo?.cancel()
        sondeo = Task { [weak self] in
            for _ in 0..<60 {
                guard let self, !Task.isCancelled, self.activo else { return }
                await self.traerAnalisis(canciones)
                if canciones.allSatisfy({ self.analisis[$0.id] != nil }) { return }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func traerAnalisis(_ canciones: [Cancion]) async {
        let faltan = canciones.map(\.id).filter { $0 > 0 && analisis[$0] == nil }
        var i = 0
        while i < faltan.count {
            let trozo = faltan[i..<min(faltan.count, i + 250)].map(String.init).joined(separator: ",")
            if let r: Lote = try? await API.get("/api/mezcla/lote?ids=\(trozo)") {
                for (k, v) in r.analisis ?? [:] {
                    if let id = Int(k) { analisis[id] = v; Reproductor.compartido.guardarAnalisis(id, v) }
                }
            }
            i += 250
        }
    }

    func plan(_ a: Cancion, _ b: Cancion) -> AutomixPlan.Plan? {
        guard let A = analisis[a.id], let B = analisis[b.id], A.esValido, B.esValido else { return nil }
        return AutomixPlan.planear(A, B, transiciones["\(a.id)-\(b.id)"] ?? TransicionMezcla())
    }

    /// Cambio en el editor: se usa enseguida en el reproductor y se guarda (si la playlist es tuya).
    func cambiar(_ a: Cancion, _ b: Cancion, _ t: TransicionMezcla) {
        let clave = "\(a.id)-\(b.id)"
        if t.vacia { transiciones.removeValue(forKey: clave) } else { transiciones[clave] = t }
        Reproductor.compartido.fijarTransiciones(playlistId, transiciones, activo: activo)
        guard editable else { return }
        var cuerpo: [String: Any] = [:]
        for (k, v) in transiciones {
            var x: [String: Any] = ["estilo": v.estilo ?? "auto"]
            if let c = v.compases { x["compases"] = c }
            if let s = v.salida { x["salida"] = s }
            if let e = v.entrada { x["entrada"] = e }
            if let tm = v.tempo { x["tempo"] = tm }
            cuerpo[k] = x
        }
        revision += 1
        let numero = revision, anterior = guardado, cambios = cuerpo
        guardado = Task {
            await anterior?.value
            guard numero == revision else { return }
            do { try await enviar(["transiciones": cambios]) } catch { Avisos.compartido.mostrar("No se pudo guardar el Mix. Vuelve a aplicar el cambio.") }
        }
    }

    private func enviar(_ cuerpo: [String: Any]) async throws {
        let _: Datos = try await API.enviar("PUT", "/api/playlists/\(playlistId)/mezcla", cuerpo)
    }

    /// Orden inteligente por tempo y tonalidad (devuelve el orden nuevo ya guardado).
    func ordenar(_ canciones: [Cancion]) async -> [Cancion]? {
        do {
            let r: Orden = try await API.enviar("POST", "/api/playlists/\(playlistId)/mezcla/ordenar", ["ids": canciones.map(\.id)])
            let porId = Dictionary(canciones.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let nuevo = r.ids.compactMap { porId[$0] }
            let _: Playlist = try await API.enviar("PUT", "/api/playlists/\(playlistId)/orden", ["ids": nuevo.map(\.id)])
            Avisos.compartido.mostrar("Playlist ordenada para mezclar")
            return nuevo
        } catch { Avisos.compartido.error(error); return nil }
    }

    /// Escuchar una transición: empieza la canción unos segundos antes del punto de mezcla.
    func escuchar(_ canciones: [Cancion], _ i: Int, _ t: TransicionMezcla) {
        guard i + 1 < canciones.count, let A = analisis[canciones[i].id], let B = analisis[canciones[i + 1].id] else { return }
        let p = AutomixPlan.planear(A, B, t)
        let previo = (p.estilo == "subida" || p.ritmo != 1) ? 8 * (A.periodo ?? 0.5) * 4 : 0
        let desde = max(0, p.salida - previo - 12)
        let r = Reproductor.compartido
        r.ultimaPlaylistVista = playlistId
        if !activo { activo = true; Reproductor.compartido.fijarTransiciones(playlistId, transiciones, activo: true) }
        if r.contexto == "playlist", r.actual?.id == canciones[i].id, r.playlistMezcla == playlistId {
            r.buscar(desde)
            if !r.quiereReproducir { r.alternar() }
        } else {
            r.reproducir(canciones, desde: i, contexto: "playlist")
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(900))
                guard r.actual?.id == canciones[i].id, r.playlistMezcla == playlistId, r.quiereReproducir else { return }
                r.buscar(desde)
            }
        }
    }
}

/// Botón «Mix» de la cabecera de la playlist (se enciende en el mismo lugar, sin abrir otra pantalla).
struct BotonMix: View {
    let mix: MixPlaylist
    let canciones: [Cancion]
    var body: some View {
        Button { Task { await mix.alternar(canciones) } } label: {
            Label(mix.activo ? "Mix activado" : "Mix", systemImage: "arrow.triangle.merge")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(mix.activo ? .white : Tema.texto)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background {
                    if mix.activo { Capsule().fill(LinearGradient(colors: [.mint, .teal], startPoint: .leading, endPoint: .trailing)) }
                    else { Capsule().stroke(.white.opacity(0.3)) }
                }
        }
        .buttonStyle(.plain)
        .disabled(!mix.cargado)
        .accessibilityAddTraits(mix.activo ? .isSelected : [])
        .accessibilityHint("Mezcla esta playlist como un DJ")
    }
}

/// Aviso debajo de la cabecera mientras el Mix está activo (con «Orden inteligente»).
struct BarraMix: View {
    let mix: MixPlaylist
    let canciones: [Cancion]
    let alOrdenar: ([Cancion]) -> Void
    @State private var preguntar = false
    @Environment(\.accessibilityReduceMotion) private var reducirMovimiento
    var body: some View {
        let analizadas = canciones.filter { mix.analisis[$0.id]?.esValido == true }.count
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.merge").foregroundStyle(.mint)
                .symbolEffect(.pulse, options: .repeating, isActive: !reducirMovimiento && Reproductor.compartido.mezclando != nil)
            VStack(alignment: .leading, spacing: 1) {
                Text("Mix activado").font(.subheadline.weight(.bold))
                Text(analizadas < canciones.count ? "Analizando \(analizadas)/\(canciones.count) canciones…" : "Las canciones se mezclan como un DJ")
                    .font(.caption).foregroundStyle(Tema.secundario)
            }
            Spacer()
            if mix.editable && canciones.count > 2 {
                Button { preguntar = true } label: { Label("Ordenar", systemImage: "wand.and.stars").font(.footnote.weight(.semibold)) }
                    .buttonStyle(.bordered).tint(.mint)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(LinearGradient(colors: [.mint.opacity(0.16), .teal.opacity(0.16)], startPoint: .leading, endPoint: .trailing)))
        .confirmationDialog("¿Reordenar por tempo y tonalidad para que mezclen mejor?", isPresented: $preguntar, titleVisibility: .visible) {
            Button("Orden inteligente") { Task { if let n = await mix.ordenar(canciones) { alOrdenar(n) } } }
        }
    }
}

/// La transición entre dos canciones de la lista (una pastilla, como en Spotify).
struct TransicionMixFila: View {
    @Environment(\.accessibilityReduceMotion) private var reducirMovimiento
    let mix: MixPlaylist
    let a: Cancion, b: Cancion
    let abrir: () -> Void
    var body: some View {
        Button(action: abrir) {
            HStack(spacing: 8) {
                linea
                if let p = mix.plan(a, b), let A = mix.analisis[a.id], let B = mix.analisis[b.id] {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.merge").foregroundStyle(.mint)
                .symbolEffect(.pulse, options: .repeating, isActive: !reducirMovimiento && Reproductor.compartido.mezclando?.cancion.id == b.id)
                        Text("\(AutomixPlan.nombre(p.estilo)) · \(Int((Double(p.compases) * p.barra).rounded())) s").fontWeight(.semibold)
                        Text("\(Int((A.bpm ?? 0).rounded()))→\(Int((B.bpm ?? 0).rounded())) · \(A.camelot ?? "")→\(B.camelot ?? "")")
                            .foregroundStyle(p.tono >= 0.85 ? .green : p.tono >= 0.6 ? .yellow : .red)
                    }
                    .font(.caption).lineLimit(1)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(p.auto ? Color.white.opacity(0.07) : Color.mint.opacity(0.2)))
                    .overlay(Capsule().stroke(Color.mint.opacity(0.35)))
                } else {
                    Text("Analizando la transición…").font(.caption).foregroundStyle(Tema.secundario)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .overlay(Capsule().stroke(.white.opacity(0.12)))
                }
                linea
            }
        }
        .buttonStyle(.plain)
        .disabled(mix.plan(a, b) == nil)
        .accessibilityLabel("Transición de \(a.nombre) a \(b.nombre)")
    }
    private var linea: some View {
        Rectangle().fill(LinearGradient(colors: [.clear, .mint.opacity(0.45), .clear], startPoint: .leading, endPoint: .trailing)).frame(height: 1)
    }
}

/// Hoja de una transición (como la de Spotify): las dos ondas encimadas, estilos de un toque, duración, tempo.
/// Cada cambio se guarda solo y, si «Escuchar al cambiar» está activo, suena al momento.
struct EditorTransicion: View {
    let mix: MixPlaylist
    let canciones: [Cancion]
    let i: Int
    @State private var t: TransicionMezcla
    @State private var compasesVista: Double
    @State private var arrastre: Double?
    @State private var tareaOir: Task<Void, Never>?
    @AppStorage("mixEscucharAlCambiarV2") private var alCambiar = false
    @State private var anterior: TransicionMezcla?
    @Environment(\.dismiss) private var cerrar

    init(mix: MixPlaylist, canciones: [Cancion], i: Int) {
        self.mix = mix; self.canciones = canciones; self.i = i
        let inicial = mix.transiciones["\(canciones[i].id)-\(canciones[i + 1].id)"] ?? TransicionMezcla()
        _t = State(initialValue: inicial)
        _compasesVista = State(initialValue: Double(mix.plan(canciones[i], canciones[i + 1])?.compases ?? 16))
    }

    private var a: Cancion { canciones[i] }
    private var b: Cancion { canciones[i + 1] }

    var body: some View {
        NavigationStack {
            if let A = mix.analisis[a.id], let B = mix.analisis[b.id], A.esValido, B.esValido {
                let p = AutomixPlan.planear(A, B, arrastre.map { (s: Double) -> TransicionMezcla in var x = t; x.salida = s; return x } ?? t)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("\(a.nombre) → \(b.nombre)").font(.subheadline).foregroundStyle(Tema.secundario).lineLimit(1)
                        OndasEncimadas(A: A, B: B, plan: p)
                            .frame(height: 132)
                            .gesture(DragGesture(minimumDistance: 4)
                                .onChanged { g in
                                    guard mix.editable else { return }
                                    let L = Double(p.compases) * p.barra
                                    let ventana = max(12, L * 0.5) * 2 + L
                                    let dt = -Double(g.translation.width / 320) * ventana
                                    let base = t.salida ?? AutomixPlan.planear(A, B, t).salida
                                    arrastre = min(max(AutomixPlan.alCompas(A, base + dt), (A.duracion ?? 0) * 0.3), (A.duracion ?? 0) - 4)
                                }
                                .onEnded { _ in
                                    if let x = arrastre { t.salida = x; arrastre = nil; cambio() }
                                })
                        HStack {
                            Label("Sale en \(Formato.duracion(Int(p.salida)))", systemImage: "circle.fill").foregroundStyle(.mint)
                            Spacer()
                            Label("Entra en \(Formato.duracion(Int(p.entrada)))", systemImage: "circle.fill").foregroundStyle(.blue)
                        }.font(.caption).labelStyle(PuntoEtiqueta())
                        if mix.editable { Text("Arrastra la onda para mover dónde empieza la mezcla.").font(.caption).foregroundStyle(Tema.secundario) }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(["auto", "mezcla", "filtro", "fundido", "subida", "eco", "corte"], id: \.self) { k in
                                    let e = AutomixPlan.estilos.first { $0.id == k }
                                    let elegido = (t.estilo ?? "auto") == k
                                    Button {
                                        t.estilo = k
                                        if k == "auto" { t.compases = nil }
                                        cambio()
                                    } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(e?.nombre ?? k).font(.subheadline.weight(.bold))
                                            Text(k == "auto" ? "Elige: \(AutomixPlan.nombre(p.estilo))" : (e?.desc ?? ""))
                                                .font(.caption2).foregroundStyle(Tema.secundario).lineLimit(2).multilineTextAlignment(.leading)
                                        }
                                        .frame(width: 124, alignment: .leading).padding(10)
                                        .background(RoundedRectangle(cornerRadius: 12).fill(elegido ? Color.mint.opacity(0.18) : Tema.tarjeta))
                                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(elegido ? Color.mint : Tema.linea, lineWidth: 1.5))
                                    }
                                    .buttonStyle(.plain).disabled(!mix.editable)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Duración")
                                Spacer()
                                let pv = AutomixPlan.planear(A, B, { () -> TransicionMezcla in var x = t; x.compases = Int(compasesVista); return x }())
                                Text("\(Int((Double(pv.compases) * pv.barra).rounded())) s · \(pv.compases) compases").bold().monospacedDigit()
                            }.font(.subheadline)
                            Slider(value: $compasesVista, in: 1...32, step: 1, onEditingChanged: { editando in
                                if !editando { t.compases = Int(compasesVista); cambio() }
                            })
                            .tint(.mint).disabled(!mix.editable)
                        }

                        VStack(alignment: .leading, spacing: 12) {
                            Text("Puntos de mezcla").font(.headline)
                            Text("Ajusta cada canción por separado. Tu música no se interrumpe al editar.")
                                .font(.caption).foregroundStyle(Tema.secundario)
                            HStack { Text("Salida"); Spacer(); Text(Formato.duracion(Int(p.salida))).monospacedDigit() }
                            Slider(value: Binding(get: { t.salida ?? p.salida }, set: { t.salida = $0 }), in: 0...max(1, (A.duracion ?? 1) - 4), onEditingChanged: { editando in
                                // Al soltar: al compás más cercano y se guarda una sola vez
                                if !editando, let x = t.salida { t.salida = AutomixPlan.alCompas(A, x); cambio() }
                            }).disabled(!mix.editable)
                            HStack { Text("Entrada"); Spacer(); Text(Formato.duracion(Int(p.entrada))).monospacedDigit() }
                            Slider(value: Binding(get: { t.entrada ?? p.entrada }, set: { t.entrada = $0 }), in: 0...max(1, (B.duracion ?? 2) * 0.49), onEditingChanged: { editando in
                                if !editando, let x = t.entrada { t.entrada = AutomixPlan.alCompas(B, x); cambio() }
                            }).disabled(!mix.editable)
                            HStack {
                                ForEach([4, 8, 16, 32], id: \.self) { n in
                                    Button("\(n) comp.") { t.compases = n; compasesVista = Double(n); cambio() }
                                        .buttonStyle(.bordered).disabled(!mix.editable)
                                }
                            }
                            if let anterior {
                                Button("Deshacer último ajuste") { let actual = t; t = anterior; self.anterior = actual; compasesVista = Double(t.compases ?? 16); mix.cambiar(a, b, t) }
                            }
                        }.padding(16).background(Tema.tarjeta, in: RoundedRectangle(cornerRadius: 18)).tint(.mint)

                        Toggle(isOn: Binding(get: { t.tempo != false && p.tempoOk }, set: { t.tempo = $0; cambio() })) {
                            VStack(alignment: .leading) {
                                Text("Igualar el tempo")
                                Text("\(Int((A.bpm ?? 0).rounded())) → \(Int((B.bpm ?? 0).rounded())) BPM\(p.tempoOk ? "" : " · demasiado lejos para igualar")")
                                    .font(.caption).foregroundStyle(Tema.secundario)
                            }
                        }
                        .disabled(!p.tempoOk || !mix.editable).tint(.mint)

                        Toggle(isOn: $alCambiar) {
                            VStack(alignment: .leading) {
                                Text("Escuchar al cambiar")
                                Text("Cada cambio suena al momento").font(.caption).foregroundStyle(Tema.secundario)
                            }
                        }.tint(.mint)

                        Button { mix.escuchar(canciones, i, t) } label: {
                            Label("Escuchar la transición", systemImage: "play.fill").font(.headline).foregroundStyle(.white)
                                .frame(maxWidth: .infinity).frame(height: 48)
                                .background(Capsule().fill(LinearGradient(colors: [.mint, .teal], startPoint: .leading, endPoint: .trailing)))
                        }.buttonStyle(.plain)
                        if mix.editable {
                            Button("Restablecer (automático)") {
                                t = TransicionMezcla()
                                compasesVista = Double(AutomixPlan.planear(A, B, t).compases)
                                cambio()
                            }.font(.subheadline).frame(maxWidth: .infinity)
                        } else {
                            Text("Solo quien edita la playlist puede cambiarla").font(.caption).foregroundStyle(Tema.secundario).frame(maxWidth: .infinity)
                        }
                    }
                    .padding()
                }
                .navigationTitle("Transición")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { cerrar() }.bold() } }
            } else {
                Text("Esta transición aún no tiene análisis").foregroundStyle(Tema.secundario)
            }
        }
        .onDisappear { tareaOir?.cancel() }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    /// Guarda y, si se pidió, suena al momento (con una pequeña espera por si sigue cambiando).
    private func cambio() {
        anterior = mix.transiciones["\(a.id)-\(b.id)"] ?? TransicionMezcla()
        mix.cambiar(a, b, t)
        guard alCambiar else { return }
        tareaOir?.cancel()
        let copia = t
        tareaOir = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { mix.escuchar(canciones, i, copia) }
        }
    }
}

private struct PuntoEtiqueta: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.icon.font(.system(size: 7)); configuration.title.foregroundStyle(Tema.secundario) }
    }
}

/// Las dos canciones en una línea de tiempo común: arriba el final de A, abajo el inicio de B, y la zona de mezcla.
struct OndasEncimadas: View {
    let A: AnalisisMezcla, B: AnalisisMezcla
    let plan: AutomixPlan.Plan
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let L = Double(plan.compases) * plan.barra
            let antes = max(12, L * 0.5), despues = max(12, L * 0.5)
            let ventana = antes + L + despues
            let x = { (t: Double) in CGFloat((t + antes) / ventana) * w }
            ctx.fill(Path(CGRect(x: x(0), y: 0, width: x(L) - x(0), height: h)), with: .color(.white.opacity(0.06)))
            func fila(_ an: AnalisisMezcla, desde: Double, ritmo: Double, y0: CGFloat, alto: CGFloat, color: Color, sale: Bool) {
                let onda = an.onda ?? []
                guard !onda.isEmpty, let dur = an.duracion else { return }
                let paso = dur / Double(onda.count)
                let bw = max(1.5, CGFloat(paso / ritmo / ventana) * w - 0.5)
                for (k, v) in onda.enumerated() {
                    let t = (Double(k) * paso - desde) / ritmo
                    if t < -antes || t > L + despues { continue }
                    let enMezcla = t >= 0 && t <= L
                    let op = sale ? (t > L ? 0.15 : enMezcla ? 1 - 0.6 * (t / L) : 1) : (t < 0 ? 0.15 : enMezcla ? 0.4 + 0.6 * (t / L) : 1)
                    let a = max(1, CGFloat(v) * (alto - 6))
                    ctx.fill(Path(CGRect(x: x(t), y: y0 + (alto - a) / 2, width: bw, height: a)), with: .color(color.opacity(op)))
                }
            }
            fila(A, desde: plan.salida, ritmo: plan.ritmo, y0: 4, alto: h / 2 - 6, color: Color(red: 1, green: 0.31, blue: 0.48), sale: true)
            fila(B, desde: plan.entrada, ritmo: 1, y0: h / 2 + 2, alto: h / 2 - 6, color: Color(red: 0.31, green: 0.64, blue: 1), sale: false)
            for k in 0...max(0, plan.compases) {
                ctx.fill(Path(CGRect(x: x(Double(k) * plan.barra), y: h / 2 - 2, width: 1, height: 4)), with: .color(.white.opacity(0.2)))
            }
            ctx.fill(Path(CGRect(x: x(0) - 1, y: 0, width: 2, height: h)), with: .color(.white))
            ctx.fill(Path(CGRect(x: x(L) - 1, y: 0, width: 2, height: h)), with: .color(.white))
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.07)))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityLabel("Formas de onda de la transición")
    }
}
