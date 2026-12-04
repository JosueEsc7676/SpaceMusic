import SwiftUI

/// Mezclador de una playlist (como «Mix» de Spotify), igual que la web (#/mezclador/id): BPM y tonalidad de cada
/// canción, la transición entre cada par (estilo, compases, salida y entrada en el compás, tempo igualado) con las
/// formas de onda, «Orden inteligente» por tempo y tonalidad y escuchar la transición. Lo guardado lo usa el Automix.
struct MezcladorVista: View {
    let playlistId: Int

    @State private var playlist: Playlist?
    @State private var canciones: [Cancion] = []
    @State private var analisis: [Int: AnalisisMezcla] = [:]
    @State private var transiciones: [String: TransicionMezcla] = [:]
    @State private var editable = false
    @State private var editando: Int?
    @State private var error: String?
    @State private var reproductor = Reproductor.compartido

    private struct Lote: Decodable { let analisis: [String: AnalisisMezcla]?; let pendientes: Int? }
    private struct Datos: Decodable { let transiciones: [String: TransicionMezcla]?; let editable: Bool? }
    private struct Orden: Decodable { let ids: [Int]; let analizadas: Int? }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                cabecera
                if !reproductor.automix {
                    Text("El Automix está apagado: actívalo en Tú › Ajustes › Reproducción para oír estas transiciones.")
                        .font(.footnote).foregroundStyle(.orange)
                }
                LazyVStack(spacing: 0) {
                    ForEach(Array(canciones.enumerated()), id: \.element.id) { i, c in
                        fila(c)
                        if i + 1 < canciones.count { transicion(i) }
                    }
                }
            }
            .padding()
        }
        .background(Tema.fondo)
        .navigationTitle("Mix")
        .navigationBarTitleDisplayMode(.inline)
        .task { await cargar() }
        .sheet(item: Binding(get: { editando.map { Indice(id: $0) } }, set: { editando = $0?.id })) { x in
            EditorTransicion(a: canciones[x.id], b: canciones[x.id + 1], A: analisis[canciones[x.id].id], B: analisis[canciones[x.id + 1].id],
                             inicial: transiciones["\(canciones[x.id].id)-\(canciones[x.id + 1].id)"] ?? TransicionMezcla(),
                             editable: editable,
                             escuchar: { t, desde in escuchar(x.id, t, desde) },
                             guardar: { t in Task { await guardar(x.id, t) } })
                .presentationDetents([.large])
        }
    }

    private struct Indice: Identifiable { let id: Int }

    private var cabecera: some View {
        let analizadas = canciones.filter { analisis[$0.id]?.esValido == true }.count
        return VStack(alignment: .leading, spacing: 8) {
            Text("MIX").font(.caption.weight(.heavy)).tracking(2)
                .foregroundStyle(LinearGradient(colors: [.pink, .purple], startPoint: .leading, endPoint: .trailing))
            Text(playlist?.nombre ?? "Playlist").font(.largeTitle.weight(.bold))
            Text("Transiciones como un DJ: tempo igualado, entrada en el compás y cambio de graves. \(analizadas)/\(canciones.count) canciones analizadas.")
                .font(.subheadline).foregroundStyle(Tema.secundario)
            HStack {
                Button {
                    reproductor.automix = true
                    reproductor.ultimaPlaylistVista = playlistId
                    reproductor.reproducir(canciones, desde: 0, contexto: "playlist")
                } label: { Label("Reproducir mezcla", systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent).tint(.pink)
                if editable {
                    Button { Task { await ordenar() } } label: { Label("Orden inteligente", systemImage: "wand.and.stars") }
                        .buttonStyle(.bordered)
                }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(Tema.peligro) }
        }
    }

    private func fila(_ c: Cancion) -> some View {
        let a = analisis[c.id]
        let detalle = a?.esValido == true ? "\(Int((a?.bpm ?? 0).rounded())) BPM · \(a?.camelot ?? "")" : (a?.valido == false ? "Sin compás claro" : "Analizando…")
        return FilaCancion(cancion: c, detalle: detalle) {
            reproductor.ultimaPlaylistVista = playlistId
            if let i = canciones.firstIndex(of: c) { reproductor.reproducir(canciones, desde: i, contexto: "playlist") }
        }
    }

    private func transicion(_ i: Int) -> some View {
        let a = canciones[i], b = canciones[i + 1]
        let clave = "\(a.id)-\(b.id)"
        return Button { editando = i } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 1).fill(LinearGradient(colors: [.pink, .blue], startPoint: .top, endPoint: .bottom))
                    .frame(width: 2, height: 38).padding(.leading, 26)
                if let A = analisis[a.id], let B = analisis[b.id], A.esValido, B.esValido {
                    let p = AutomixPlan.planear(A, B, transiciones[clave] ?? TransicionMezcla())
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(p.auto ? "Auto · " : "")\(AutomixPlan.nombre(p.estilo)) · \(p.compases) compases")
                            .font(.footnote.weight(.semibold)).foregroundStyle(p.auto ? Tema.texto : .purple)
                        Text("\(Int((A.bpm ?? 0).rounded()))→\(Int((B.bpm ?? 0).rounded())) BPM\(p.ritmo != 1 ? " · tempo igualado" : p.tempoOk ? "" : " · tempos lejanos") · \(A.camelot ?? "")→\(B.camelot ?? "")")
                            .font(.caption).foregroundStyle(p.tono >= 0.85 ? .green : p.tono >= 0.6 ? .orange : .red)
                    }
                } else {
                    Text("Transición pendiente del análisis").font(.caption).foregroundStyle(Tema.secundario)
                }
                Spacer()
                Image(systemName: "slider.horizontal.3").foregroundStyle(Tema.secundario)
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    private func cargar() async {
        reproductor.ultimaPlaylistVista = playlistId
        do {
            let p: Playlist = try await API.get("/api/playlists/\(playlistId)")
            playlist = p
            canciones = p.canciones.filter { $0.id > 0 }
            if let d: Datos = try? await API.get("/api/playlists/\(playlistId)/mezcla") {
                transiciones = d.transiciones ?? [:]
                editable = d.editable ?? false
            }
            for _ in 0..<60 {
                await traerAnalisis()
                if canciones.allSatisfy({ analisis[$0.id] != nil }) || Task.isCancelled { break }
                try? await Task.sleep(for: .seconds(10))
            }
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }

    private func traerAnalisis() async {
        let faltan = canciones.map(\.id).filter { analisis[$0] == nil }
        guard !faltan.isEmpty else { return }
        var i = 0
        while i < faltan.count {
            let trozo = faltan[i..<min(faltan.count, i + 250)].map(String.init).joined(separator: ",")
            if let r: Lote = try? await API.get("/api/mezcla/lote?ids=\(trozo)") {
                for (k, v) in r.analisis ?? [:] {
                    if let id = Int(k) { analisis[id] = v; reproductor.guardarAnalisis(id, v) }
                }
            }
            i += 250
        }
    }

    private func ordenar() async {
        do {
            let r: Orden = try await API.enviar("POST", "/api/playlists/\(playlistId)/mezcla/ordenar", ["ids": canciones.map(\.id)])
            let porId = Dictionary(canciones.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let nuevo = r.ids.compactMap { porId[$0] }
            let _: Playlist = try await API.enviar("PUT", "/api/playlists/\(playlistId)/orden", ["ids": nuevo.map(\.id)])
            withAnimation { canciones = nuevo }
            Avisos.compartido.mostrar("Playlist ordenada para mezclar")
        } catch { Avisos.compartido.error(error) }
    }

    private func guardar(_ i: Int, _ t: TransicionMezcla) async {
        let clave = "\(canciones[i].id)-\(canciones[i + 1].id)"
        var nuevas = transiciones
        if t.vacia { nuevas.removeValue(forKey: clave) } else { nuevas[clave] = t }
        var cuerpo: [String: Any] = [:]
        for (k, v) in nuevas {
            var x: [String: Any] = ["estilo": v.estilo ?? "auto"]
            if let c = v.compases { x["compases"] = c }
            if let s = v.salida { x["salida"] = s }
            if let e = v.entrada { x["entrada"] = e }
            if let tm = v.tempo { x["tempo"] = tm }
            cuerpo[k] = x
        }
        do {
            let r: Datos = try await API.enviar("PUT", "/api/playlists/\(playlistId)/mezcla", ["transiciones": cuerpo])
            transiciones = r.transiciones ?? nuevas
            reproductor.fijarTransiciones(playlistId, transiciones)
            Avisos.compartido.mostrar("Transición guardada")
        } catch { Avisos.compartido.error(error) }
    }

    private func escuchar(_ i: Int, _ t: TransicionMezcla, _ desde: Double) {
        var prueba = transiciones
        prueba["\(canciones[i].id)-\(canciones[i + 1].id)"] = t
        reproductor.fijarTransiciones(playlistId, prueba)
        reproductor.automix = true
        reproductor.ultimaPlaylistVista = playlistId
        reproductor.reproducir(canciones, desde: i, contexto: "playlist")
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            reproductor.buscar(desde)
        }
        Avisos.compartido.mostrar("Escuchando la transición…")
    }
}

/// Editor de una transición: formas de onda con compases, estilo, duración, puntos y tempo.
struct EditorTransicion: View {
    let a: Cancion, b: Cancion
    let A: AnalisisMezcla?, B: AnalisisMezcla?
    @State var t: TransicionMezcla
    let editable: Bool
    let escuchar: (TransicionMezcla, Double) -> Void
    let guardar: (TransicionMezcla) -> Void
    @Environment(\.dismiss) private var cerrar

    init(a: Cancion, b: Cancion, A: AnalisisMezcla?, B: AnalisisMezcla?, inicial: TransicionMezcla, editable: Bool,
         escuchar: @escaping (TransicionMezcla, Double) -> Void, guardar: @escaping (TransicionMezcla) -> Void) {
        self.a = a; self.b = b; self.A = A; self.B = B; _t = State(initialValue: inicial)
        self.editable = editable; self.escuchar = escuchar; self.guardar = guardar
    }

    var body: some View {
        NavigationStack {
            if let A, let B, A.esValido, B.esValido {
                let p = AutomixPlan.planear(A, B, t)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 8) {
                            Text("\(Int((A.bpm ?? 0).rounded())) → \(Int((B.bpm ?? 0).rounded())) BPM").chip()
                            Text("\(A.camelot ?? "") → \(B.camelot ?? "") · \(p.tono >= 0.85 ? "compatibles" : p.tono >= 0.6 ? "a medias" : "chocan")")
                                .chip(color: p.tono >= 0.85 ? .green : p.tono >= 0.6 ? .orange : .red)
                        }
                        Text("Sale: \(a.nombre) desde \(Formato.duracion(Int(p.salida)))").font(.footnote).foregroundStyle(Tema.secundario)
                        OndaMezcla(an: A, punto: p.salida, largo: Double(p.compases) * (A.periodo ?? 0.5) * 4, color: .pink) { x in
                            t.salida = min(max(AutomixPlan.alCompas(A, x), (A.duracion ?? 0) * 0.3), (A.duracion ?? 0) - 4)
                        }
                        mover(A, actual: p.salida) { t.salida = min($0, (A.duracion ?? 0) - 4) }
                        Text("Entra: \(b.nombre) en \(Formato.duracion(Int(p.entrada)))").font(.footnote).foregroundStyle(Tema.secundario)
                        OndaMezcla(an: B, punto: p.entrada, largo: Double(p.compases) * p.barra, color: .blue) { x in
                            t.entrada = min(AutomixPlan.alCompas(B, x), (B.duracion ?? 0) * 0.5)
                        }
                        mover(B, actual: p.entrada) { t.entrada = min($0, (B.duracion ?? 0) * 0.5) }
                        Text("ESTILO").font(.caption.weight(.heavy)).foregroundStyle(Tema.secundario)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                            ForEach(AutomixPlan.estilos) { e in
                                Button {
                                    t.estilo = e.id
                                    if e.id == "auto" { t.compases = nil }
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(e.id == "auto" ? "Automático · \(AutomixPlan.nombre(p.estilo))" : e.nombre).font(.subheadline.weight(.bold))
                                        Text(e.desc).font(.caption2).foregroundStyle(Tema.secundario).multilineTextAlignment(.leading)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                                    .background(RoundedRectangle(cornerRadius: 12).fill((t.estilo ?? "auto") == e.id ? Color.purple.opacity(0.25) : Tema.tarjeta))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke((t.estilo ?? "auto") == e.id ? Color.purple : Tema.linea))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Text("DURACIÓN").font(.caption.weight(.heavy)).foregroundStyle(Tema.secundario)
                        HStack(spacing: 6) {
                            ForEach([1, 2, 4, 8, 16, 32], id: \.self) { n in
                                Button { t.compases = n } label: {
                                    VStack(spacing: 1) {
                                        Text("\(n)").font(.headline)
                                        Text("\(Int((Double(n) * p.barra).rounded())) s").font(.caption2).foregroundStyle(Tema.secundario)
                                    }
                                    .frame(maxWidth: .infinity).padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(p.compases == n ? Color.purple.opacity(0.25) : Tema.tarjeta))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Toggle(isOn: Binding(get: { t.tempo != false }, set: { t.tempo = $0 })) {
                            VStack(alignment: .leading) {
                                Text("Igualar tempo")
                                Text(p.tempoOk ? "La que sale va al BPM de la nueva, sin cambiar el tono" : "Los tempos están muy lejos")
                                    .font(.caption).foregroundStyle(Tema.secundario)
                            }
                        }
                        .disabled(!p.tempoOk).tint(.purple)
                        Button {
                            let previo = (p.estilo == "subida" || p.ritmo != 1) ? 8 * (A.periodo ?? 0.5) * 4 : 0
                            escuchar(t, max(0, p.salida - previo - 12))
                            cerrar()
                        } label: { Label("Escuchar transición", systemImage: "play.fill").frame(maxWidth: .infinity) }
                            .buttonStyle(.bordered)
                    }
                    .padding()
                }
                .navigationTitle("Transición")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { cerrar() } }
                    if editable {
                        ToolbarItem(placement: .confirmationAction) { Button("Guardar") { guardar(t); cerrar() }.bold() }
                        ToolbarItem(placement: .bottomBar) { Button("Volver a automático") { t = TransicionMezcla() } }
                    }
                }
            } else {
                Text("Esta transición aún no tiene análisis").foregroundStyle(Tema.secundario)
            }
        }
    }

    private func mover(_ an: AnalisisMezcla, actual: Double, _ fijar: @escaping (Double) -> Void) -> some View {
        HStack {
            ForEach([-8, -1, 1, 8], id: \.self) { n in
                Button(n == -1 ? "− compás" : n == 1 ? "+ compás" : (n > 0 ? "+\(n)" : "\(n)")) {
                    let comp = an.compases ?? []
                    guard !comp.isEmpty else { return }
                    var k = comp.firstIndex { $0 >= actual - 0.05 } ?? (comp.count - 1)
                    k = max(0, min(comp.count - 1, k + n))
                    fijar(comp[k])
                }
                .buttonStyle(.bordered).font(.caption)
            }
        }
    }
}

/// Forma de onda con los compases, el punto elegido (toca para moverlo, se ajusta al compás) y la zona de mezcla.
struct OndaMezcla: View {
    let an: AnalisisMezcla
    let punto: Double
    let largo: Double
    let color: Color
    let tocar: (Double) -> Void

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let dur = max(1, an.duracion ?? 1)
            let x = { (t: Double) in CGFloat(t / dur) * w }
            Canvas { ctx, _ in
                ctx.fill(Path(CGRect(x: x(punto), y: 0, width: max(1, x(min(dur, punto + largo)) - x(punto)), height: h)), with: .color(color.opacity(0.18)))
                for (k, c) in (an.compases ?? []).enumerated() {
                    ctx.fill(Path(CGRect(x: x(c), y: 0, width: 1, height: h)), with: .color(.gray.opacity(k % 8 == 0 ? 0.35 : 0.12)))
                }
                let onda = an.onda ?? []
                let bw = w / CGFloat(max(1, onda.count))
                for (k, v) in onda.enumerated() {
                    let t = Double(k) / Double(max(1, onda.count)) * dur
                    let alto = max(1, CGFloat(v) * (h - 6))
                    ctx.fill(Path(CGRect(x: CGFloat(k) * bw, y: (h - alto) / 2, width: max(1, bw - 1), height: alto)),
                             with: .color(.white.opacity(t >= punto && t <= punto + largo ? 1 : 0.45)))
                }
                ctx.fill(Path(CGRect(x: x(punto) - 1, y: 0, width: 2, height: h)), with: .color(color))
            }
            .contentShape(Rectangle())
            .onTapGesture { p in tocar(Double(p.x / w) * dur) }
        }
        .frame(height: 70)
        .background(RoundedRectangle(cornerRadius: 10).fill(Tema.tarjeta))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

private extension Text {
    func chip(color: Color = Tema.texto) -> some View {
        self.font(.caption.weight(.bold)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(Tema.tarjeta))
    }
}
