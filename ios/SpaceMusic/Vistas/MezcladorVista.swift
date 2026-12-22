import SwiftUI

/// Mix de una playlist, como el de Spotify, dentro de la misma pantalla de la playlist (igual que la web):
///  · Botón «Mix»: lo activa o lo apaga para esa playlist (se guarda en el servidor; si no la editas, solo para ti).
///  · Con el Mix activo, cada canción muestra su BPM y tonalidad, y entre ellas aparece su transición.
///  · Tocar una transición abre el editor (EditorTransicionVista): ondas, estilos, volumen, ecualizador, filtro,
///    efectos, bucles y tempo. Se escucha ahí mismo y se guarda con «Guardar».
@MainActor @Observable
final class MixPlaylist {
    let playlistId: Int
    var activo = false
    var editable = false
    var transiciones: [String: TransicionMezcla] = [:]
    var analisis: [Int: AnalisisMezcla] = [:]
    var cargado = false
    /// Ondas detalladas de las canciones del editor.
    private(set) var ondas: [Int: OndaDetalle] = [:]
    @ObservationIgnored private var pidiendoOndas: Set<Int> = []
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
            transiciones = AjustesMixLocal.aplicar(playlistId, d.transiciones ?? [:])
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
        guardar()
    }

    /// El mismo estilo, duración y piezas en todas las transiciones (cada una conserva sus puntos de mezcla).
    func aplicarATodas(_ t: TransicionMezcla, _ canciones: [Cancion]) {
        for (a, b) in zip(canciones, canciones.dropFirst()) {
            let clave = "\(a.id)-\(b.id)"
            var x = t
            x.salida = transiciones[clave]?.salida
            x.entrada = transiciones[clave]?.entrada
            x.samples = transiciones[clave]?.samples   // cada transición conserva los suyos
            if x.vacia { transiciones.removeValue(forKey: clave) } else { transiciones[clave] = x }
        }
        guardar()
    }

    private func guardar() {
        Reproductor.compartido.fijarTransiciones(playlistId, transiciones, activo: activo)
        guard editable else { return }
        AjustesMixLocal.guardar(playlistId, transiciones)
        var cuerpo: [String: Any] = [:]
        for (k, v) in transiciones {
            var x: [String: Any] = ["estilo": v.estilo ?? "auto"]
            if let c = v.compases { x["compases"] = c }
            if let s = v.salida { x["salida"] = s }
            if let e = v.entrada { x["entrada"] = e }
            if let tm = v.tempo { x["tempo"] = tm }
            if v.estilo == TransicionDJ.personalizada {
                for (campo, valor) in [("volumen", v.volumen), ("ecualizador", v.ecualizador), ("filtro", v.filtro), ("efecto", v.efecto)] {
                    if let valor, campo != "efecto" || !AjustesMixLocal.exclusivos.contains(valor) { x[campo] = valor }
                }
                if let n = v.bucle { x["bucle"] = n }
            }
            if let l = v.samples, !l.isEmpty { x["samples"] = l.map(\.json) }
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

    /// Análisis de una canción que no está en la playlist (para sacarle samples). Si falta, se espera hasta un minuto.
    func traerAnalisis(de id: Int) async -> Bool {
        for _ in 0..<12 {
            if let a = analisis[id] { return a.esValido }
            guard let a: AnalisisMezcla = try? await API.get("/api/canciones/\(id)/mezcla") else { return false }
            if a.preparando != true { analisis[id] = a; return a.esValido }
            if a.disponible == false { return false }
            try? await Task.sleep(for: .seconds(5))
            if Task.isCancelled { return false }
        }
        return false
    }

    /// Pide la onda detallada (la primera vez el servidor tarda unos segundos en calcularla).
    func pedirOnda(_ id: Int) async {
        guard id > 0, ondas[id] == nil, !pidiendoOndas.contains(id) else { return }
        pidiendoOndas.insert(id)
        defer { pidiendoOndas.remove(id) }
        if let o: OndaDetalle = try? await API.get("/api/canciones/\(id)/onda", tiempo: 60) { ondas[id] = o }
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
}

/// Botón «Mix» de la cabecera de la playlist (se enciende en el mismo lugar, sin abrir otra pantalla).
struct BotonMix: View {
    let mix: MixPlaylist
    let canciones: [Cancion]
    var body: some View {
        Button { Task { await mix.alternar(canciones) } } label: {
            Label("Mix", systemImage: "slider.vertical.3")
                .font(.subheadline.weight(.bold)).lineLimit(1).fixedSize()
                .foregroundStyle(mix.activo ? Color.tinta : Tema.texto)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background {
                    if mix.activo { Capsule().fill(LinearGradient(colors: [.mint, .teal], startPoint: .leading, endPoint: .trailing)) }
                    else { Capsule().stroke(Color.tinta.opacity(0.3)) }
                }
        }
        .buttonStyle(.plain)
        .disabled(!mix.cargado)
        .accessibilityAddTraits(mix.activo ? .isSelected : [])
        .accessibilityLabel(mix.activo ? "Mix activado" : "Mix")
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
            Image(systemName: "waveform.path").font(.title3).foregroundStyle(.mint)
                .symbolEffect(.pulse, options: .repeating, isActive: !reducirMovimiento && Reproductor.compartido.mezclando != nil)
            VStack(alignment: .leading, spacing: 1) {
                Text("Mix activado").font(.subheadline.weight(.bold))
                Text(analizadas < canciones.count ? "Analizando \(analizadas)/\(canciones.count) canciones…" : "Toca una transición para editarla")
                    .font(.caption).foregroundStyle(Tema.secundario).lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer()
            if mix.editable && canciones.count > 2 {
                Button { preguntar = true } label: { Label("Ordenar", systemImage: "wand.and.stars").font(.footnote.weight(.semibold)).lineLimit(1).fixedSize() }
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

/// Etiqueta de tonalidad (rueda Camelot): cada clave tiene su color y las que combinan quedan en tonos vecinos.
struct EtiquetaTono: View {
    let camelot: String
    private var color: Color {
        let n = Double(camelot.dropLast()).map { $0 - 1 } ?? 0
        return Color(hue: n / 12, saturation: camelot.hasSuffix("A") ? 0.42 : 0.55, brightness: 0.95)
    }
    var body: some View {
        Text(camelot).font(.system(size: 11, weight: .heavy, design: .rounded)).foregroundStyle(Tema.sobreTinta)
            .padding(.horizontal, 6).padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(color))
            .fixedSize()
            .accessibilityLabel("Tonalidad \(camelot)")
    }
}

/// BPM arriba; tonalidad y duración abajo (a la derecha de cada canción mezclada).
struct DatosMezcla: View {
    let analisis: AnalisisMezcla?
    let duracion: Int
    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if let a = analisis, a.esValido, let bpm = a.bpm {
                Text("\(Int(bpm.rounded())) bpm").font(.footnote.weight(.semibold)).foregroundStyle(Tema.texto)
            } else {
                Text("— bpm").font(.footnote).foregroundStyle(Tema.secundario)
            }
            HStack(spacing: 5) {
                if let c = analisis?.camelot, !c.isEmpty { EtiquetaTono(camelot: c) }
                Text(Formato.duracion(duracion)).font(.footnote).foregroundStyle(Tema.secundario)
            }
        }
        .monospacedDigit().fixedSize()
    }
}

/// La transición entre dos canciones de la lista: una pastilla sobre el hilo que las une.
struct TransicionMixFila: View {
    @Environment(\.accessibilityReduceMotion) private var reducirMovimiento
    let mix: MixPlaylist
    let a: Cancion, b: Cancion
    let abrir: () -> Void
    var body: some View {
        let p = mix.plan(a, b)
        let sonando = Reproductor.compartido.mezclando?.cancion.id == b.id
        HStack(spacing: 0) {
            // El hilo que une las dos canciones
            Rectangle().fill(Color.tinta.opacity(0.14)).frame(width: 2, height: 44).padding(.leading, 23).padding(.trailing, 10)
                .allowsHitTesting(false)
            Button(action: abrir) {
                HStack(spacing: 8) {
                    if let p {
                        Image(systemName: p.auto ? "sparkles" : p.estilo == TransicionDJ.personalizada ? "slider.vertical.3" : "waveform")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(p.auto ? Tema.sobreTinta : .mint)
                            .frame(width: 24, height: 24)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(p.auto ? Color.mint : Color.mint.opacity(0.18)))
                            .symbolEffect(.pulse, options: .repeating, isActive: !reducirMovimiento && sonando)
                        Text(p.auto ? "Auto" : AutomixPlan.nombre(p.estilo)).font(.subheadline.weight(.semibold))
                        Text("\(Int(p.largo.rounded())) s").font(.footnote).foregroundStyle(Tema.secundario).monospacedDigit()
                        // Qué tan bien combinan sus tonalidades
                        Circle().fill(p.tono >= 0.85 ? Color.green : p.tono >= 0.6 ? .yellow : .orange).frame(width: 6, height: 6)
                        Text("Editar").font(.footnote.weight(.bold)).foregroundStyle(.mint)
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Tema.secundario)
                    } else {
                        ProgressView().controlSize(.mini)
                        Text("Analizando…").font(.footnote).foregroundStyle(Tema.secundario)
                    }
                }
                .lineLimit(1).fixedSize()
                .padding(.leading, 8).padding(.trailing, 12)
                .frame(minHeight: 40)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Tema.superficie))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(sonando ? Color.mint : Tema.linea))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(p == nil)
            .accessibilityLabel("Transición de \(a.nombre) a \(b.nombre): \(p.map { $0.auto ? "automática" : AutomixPlan.nombre($0.estilo) } ?? "analizando")")
            .accessibilityHint("Abre el editor de esta transición")
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
    }
}

/// Solo los parámetros que el servidor aún no reconoce quedan en este dispositivo.
@MainActor enum AjustesMixLocal {
    static let exclusivos: Set<String> = ["freno","giro","barrido","flanger","ruido","pulsos","estela"]
    private static func clave(_ id: Int) -> String { "ajustesDJ-\(Sesion.compartida.usuario?.id ?? -1)-\(id)" }

    static func guardar(_ id: Int, _ lista: [String: TransicionMezcla]) {
        let locales = lista.filter { exclusivos.contains($0.value.efecto ?? "") || $0.value.samples?.contains(where: { $0.barrido }) == true }
        UserDefaults.standard.set(try? JSONEncoder().encode(locales), forKey: clave(id))
    }

    static func aplicar(_ id: Int, _ lista: [String: TransicionMezcla]) -> [String: TransicionMezcla] {
        guard let data = UserDefaults.standard.data(forKey: clave(id)),
              let locales = try? JSONDecoder().decode([String: TransicionMezcla].self, from: data) else { return lista }
        var salida = lista
        for (k, local) in locales {
            guard var v = lista[k] else { continue }
            if v.estilo == TransicionDJ.personalizada, v.efecto == nil, exclusivos.contains(local.efecto ?? ""),
               v.compases == local.compases, v.volumen == local.volumen, v.filtro == local.filtro, v.ecualizador == local.ecualizador {
                v.efecto = local.efecto
            }
            if var samples = v.samples {
                for i in samples.indices {
                    let s = samples[i]
                    samples[i].barrido = local.samples?.contains(where: { $0.id == s.id && $0.cancion == s.cancion && $0.barrido }) == true
                }
                v.samples = samples
            }
            salida[k] = v
        }
        return salida
    }
}
