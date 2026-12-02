import WebKit
import SwiftUI

// comunidad.js de la web 3.1: reportar un problema, elegir gustos y «Tu año / tu mes en SpaceMusic».

// MARK: - Reportar un problema

struct ReportarHoja: View {
    let cancion: Cancion
    @Environment(\.dismiss) private var cerrar
    @State private var motivo = "audio"
    @State private var detalle = ""
    @State private var enviando = false
    private let motivos = [("audio", "No suena o se corta"), ("letra", "La letra está mal o desfasada"), ("datos", "Nombre, artista o álbum incorrecto"),
                           ("portada", "La portada no corresponde"), ("duplicada", "Está repetida"), ("otro", "Otro problema")]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Portada(ruta: cancion.portadaUrl, tamano: 48, radio: 6)
                        VStack(alignment: .leading) {
                            Text(cancion.nombre).lineLimit(1)
                            Text(cancion.artista).font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
                        }
                    }
                }
                Section("¿Qué pasa?") {
                    Picker("Motivo", selection: $motivo) { ForEach(motivos, id: \.0) { Text($0.1).tag($0.0) } }
                        .pickerStyle(.inline).labelsHidden()
                }
                Section {
                    TextField("Por ejemplo: se corta en el minuto 2", text: $detalle, axis: .vertical).lineLimit(2...5)
                } header: { Text("Cuéntanos más (opcional)") } footer: {
                    Text("El administrador lo revisará y te avisaremos cuando esté arreglado.")
                }
            }
            .navigationTitle("Reportar un problema")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { cerrar() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enviar") { Task { await enviar() } }.disabled(enviando) }
            }
        }
    }

    private func enviar() async {
        enviando = true
        defer { enviando = false }
        do {
            let r: RespuestaId = try await API.enviar("POST", "/api/reportes", [
                "cancionId": cancion.id, "motivo": motivo, "detalle": String(detalle.prefix(500)), "cliente": "iphone",
            ])
            Avisos.compartido.mostrar(r.repetido ? "Ya habías reportado esto: lo estamos revisando" : "Gracias, enviamos tu reporte")
            cerrar()
        } catch { Avisos.compartido.error(error) }
    }
}

// MARK: - Gustos

struct GustosHoja: View {
    var inicial = false
    @Environment(\.dismiss) private var cerrar
    @State private var opciones: OpcionesGustos?
    @State private var generos: Set<String> = []
    @State private var artistas: Set<String> = []
    @State private var buscar = ""
    @State private var guardando = false

    var body: some View {
        NavigationStack {
            ScrollView {
                if let op = opciones {
                    VStack(alignment: .leading, spacing: 18) {
                        Text((inicial ? "¡Bienvenido a SpaceMusic! " : "") + "Toca los géneros y artistas que te gustan: con eso armamos tu inicio y tus mixes. Puedes cambiarlo cuando quieras en Tú → Ajustes.")
                            .font(.subheadline).foregroundStyle(Tema.secundario)
                        HStack(alignment: .firstTextBaseline) {
                            Text("Géneros").titulo()
                            Spacer()
                            if !generos.isEmpty { Text("\(generos.count) elegidos").font(.subheadline).foregroundStyle(Tema.secundario) }
                        }
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(op.generos, id: \.nombre) { g in
                                let activo = generos.contains(g.nombre)
                                let color = Tema.colorGenero(g.nombre)
                                Button { withAnimation(.snappy(duration: 0.2)) { alternar(&generos, g.nombre) } } label: {
                                    Text(g.nombre)
                                        .font(.system(.subheadline, design: .rounded).weight(.heavy))
                                        .foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.8)
                                        .padding(.leading, 12).padding(.trailing, 50)
                                        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                                        .background {
                                            LinearGradient(colors: [Color(red: color.0, green: color.1, blue: color.2),
                                                                    Color(red: color.0 * 0.45, green: color.1 * 0.45, blue: color.2 * 0.45)],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                                        }
                                        .overlay(alignment: .bottomTrailing) {
                                            if let ruta = g.portadaUrl, !ruta.isEmpty {
                                                Portada(ruta: ruta, tamano: 46, radio: 5).rotationEffect(.degrees(22)).offset(x: 8, y: 8)
                                            }
                                        }
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white, lineWidth: activo ? 3 : 0) }
                                        .overlay(alignment: .topTrailing) {
                                            if activo {
                                                Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.black, .white).padding(6)
                                            }
                                        }
                                        .opacity(activo || generos.isEmpty ? 1 : 0.7)
                                        .scaleEffect(activo ? 0.97 : 1)
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(activo ? .isSelected : [])
                            }
                        }
                        Text("Artistas").titulo()
                        HStack {
                            Image(systemName: "magnifyingglass").foregroundStyle(Tema.secundario)
                            TextField("Buscar artista", text: $buscar).autocorrectionDisabled()
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .fondoCristal(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 14) {
                            ForEach(op.artistas.filter { buscar.isEmpty || $0.nombre.localizedCaseInsensitiveContains(buscar) }, id: \.nombre) { a in
                                let activo = artistas.contains(a.nombre)
                                Button { alternar(&artistas, a.nombre) } label: {
                                    VStack(spacing: 6) {
                                        ImagenRemota(ruta: a.portadaUrl, icono: "music.mic", redonda: true)
                                            .frame(width: 84, height: 84)
                                            .overlay(alignment: .bottomTrailing) {
                                                if activo {
                                                    Image(systemName: "checkmark.circle.fill").font(.title2)
                                                        .foregroundStyle(.black, Tema.celeste)
                                                }
                                            }
                                            .opacity(activo ? 1 : 0.75)
                                        Text(a.nombre).font(.caption.weight(.semibold)).lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(activo ? .isSelected : [])
                            }
                        }
                    }
                    .padding()
                } else { Cargando() }
            }
            .safeAreaInset(edge: .bottom) {
                if opciones != nil {
                    Button { Task { await guardar() } } label: {
                        Text(generos.isEmpty && artistas.isEmpty ? "Listo" : "Listo · \(generos.count + artistas.count) elegidos")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(BotonPrincipal())
                    .disabled(guardando)
                    .padding(.horizontal).padding(.bottom, 8)
                    .background(LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .center).allowsHitTesting(false))
                }
            }
            .navigationTitle(inicial ? "¿Qué música te gusta?" : "Tus gustos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(inicial ? "Omitir" : "Cancelar") {
                        // La primera vez, «Omitir» también cuenta como hecho (no se vuelve a preguntar).
                        if inicial { Task { try? await API.hacer("PUT", "/api/gustos", ["generos": [String](), "artistas": [String]()]) } }
                        cerrar()
                    }
                }
            }
            .task { await cargar() }
        }
    }

    private func alternar(_ conjunto: inout Set<String>, _ v: String) {
        if conjunto.contains(v) { conjunto.remove(v) } else { conjunto.insert(v) }
    }
    private func cargar() async {
        opciones = try? await API.get("/api/gustos/opciones")
        if let g: MisGustos = try? await API.get("/api/gustos") { generos = Set(g.generos); artistas = Set(g.artistas) }
    }
    private func guardar() async {
        guardando = true
        defer { guardando = false }
        do {
            try await API.hacer("PUT", "/api/gustos", ["generos": Array(generos), "artistas": Array(artistas)])
            Avisos.compartido.mostrar("¡Listo! Tu inicio se armará con lo que te gusta")
            cerrar()
        } catch { Avisos.compartido.error(error) }
    }

    /// A quien creó su cuenta hace menos de 30 días y no eligió sus gustos se le pregunta una vez (como la web).
    @MainActor
    static func debePreguntar() async -> Bool {
        guard let u = Sesion.compartida.usuario else { return false }
        let clave = "gustosPreguntado:\(Sesion.compartida.servidor)|\(u.id)"
        guard !UserDefaults.standard.bool(forKey: clave) else { return false }
        guard let reg = Formato.fecha(u.fechaRegistro), Date().timeIntervalSince(reg) < 30 * 86400 else { return false }
        guard let g: MisGustos = try? await API.get("/api/gustos") else { return false }
        UserDefaults.standard.set(true, forKey: clave)
        return !g.hecho
    }
}

// MARK: - Tu resumen

struct ResumenVista: View {
    @State private var anio = Calendar.current.component(.year, from: Date())
    /// nil: todo el año; 0: esta semana; 1–12: el mes.
    @State private var mes: Int? = ResumenVista.empezarEnSemana ? 0 : nil
    /// La notificación de los lunes abre «Tu semana».
    nonisolated(unsafe) static var empezarEnSemana = false
    @State private var anios: [Int] = [Calendar.current.component(.year, from: Date())]
    @State private var r: ResumenEscucha?
    @State private var error: String?
    @State private var tarjeta: UIImage?
    @State private var verHistoria = false
    private let meses = ["Enero", "Febrero", "Marzo", "Abril", "Mayo", "Junio", "Julio", "Agosto", "Septiembre", "Octubre", "Noviembre", "Diciembre"]
    private var mesesValidos: [Int] {
        let hoy = Date(), cal = Calendar.current
        return anio == cal.component(.year, from: hoy) ? Array(1...cal.component(.month, from: hoy)) : Array(1...12)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Picker("Año", selection: $anio) { ForEach(anios, id: \.self) { Text(String($0)).tag($0) } }
                    Picker("Período", selection: $mes) {
                        Text("Esta semana").tag(Int?.some(0))
                        Text("Todo el año").tag(Int?.none)
                        ForEach(mesesValidos, id: \.self) { m in Text(meses[m - 1]).tag(Int?.some(m)) }
                    }
                    Spacer()
                }
                .onChange(of: anio) { _, _ in mes = nil }
                if let error { EstadoVista(icono: "wifi.exclamationmark", titulo: "No se pudo cargar", texto: error) }
                if let r {
                    Text(r.titulo).font(.system(.largeTitle, design: .rounded).weight(.heavy))
                    if !r.suficiente {
                        EstadoVista(icono: "gift", titulo: "Aún no hay resumen", texto: r.nota ?? "Escucha más música en este período.")
                    } else {
                        if r.enCurso { Text("El período sigue en curso: los números se actualizan mientras escuchas.").font(.caption).foregroundStyle(Tema.secundario) }
                        contenido(r)
                    }
                } else if error == nil { Cargando() }
            }
            .padding()
        }
        .navigationTitle("Tu resumen")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(anio)-\(mes.map(String.init) ?? "año")") { await cargar() }
        .onAppear { ResumenVista.empezarEnSemana = false }
        .task { if let p: PeriodosResumen = try? await API.get("/api/resumen/periodos"), !p.anios.isEmpty { anios = p.anios } }
    }

    /// La historia del año se abre el 20 de diciembre; meses y semanas, siempre (admin: vista previa).
    private func historiaLista(_ r: ResumenEscucha) -> Bool { mes != nil || r.historiaAnualLista || Sesion.compartida.esAdmin }

    private var rutaHistoria: String {
        let q = mes == 0 ? "semana=1" : "anio=\(anio)" + (mes.map { "&mes=\($0)" } ?? "")
        return "/#/resumen?" + q + "&wrapped=1"
    }

    /// Tarjeta grande: foto de tu artista n.º 1, minutos, aura y botón para ver la historia animada.
    private func entrada(_ r: ResumenEscucha) -> some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [Color(hexCadena: r.auraColores.first ?? "#7c3aed"), Color(hexCadena: r.auraColores.last ?? "#ec4899"), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let a = r.topArtistas.first {
                ImagenRemota(ruta: a.portadaUrl, icono: "music.mic", pixeles: 700)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .mask(LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing))
                    .padding(.leading, 120)
            }
            LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 6) {
                Text(mes == nil ? "TU AÑO EN MÚSICA" : mes == 0 ? "TU SEMANA EN MÚSICA" : "TU MES EN MÚSICA").font(.caption.weight(.heavy)).tracking(1.4).opacity(0.85)
                Text("\(Formato.numero(r.minutos))").font(.system(size: 58, weight: .black)) + Text(" minutos").font(.title3.weight(.bold))
                if let a = r.topArtistas.first { Text("Tu artista: **\(a.nombre)**" + (r.auraNombre.map { " · Aura \($0.components(separatedBy: " con ").first ?? $0)" } ?? "")).font(.subheadline) }
                if historiaLista(r) {
                    Button { verHistoria = true } label: {
                        Label(mes == nil ? "Ver tu historia del año" : "Ver tu historia", systemImage: "play.fill")
                            .font(.headline).foregroundStyle(.black).padding(.horizontal, 20).frame(height: 46).background(.white, in: Capsule())
                    }.padding(.top, 6)
                } else {
                    Label("Tu historia del año se abre el 20 de diciembre", systemImage: "gift.fill")
                        .font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 8).background(.white.opacity(0.16), in: Capsule())
                }
            }
            .foregroundStyle(.white)
            .padding(20)
        }
        .frame(height: 300)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .fullScreenCover(isPresented: $verHistoria) { HistoriaWebVista(ruta: rutaHistoria) }
    }

    @ViewBuilder
    private func contenido(_ r: ResumenEscucha) -> some View {
        entrada(r)
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            dato("Minutos escuchados", Formato.numero(r.minutos), "\(r.reproducciones) reproducciones · \(r.diasActivos) días con música")
            dato("Canciones distintas", Formato.numero(r.cancionesDistintas), nil)
            dato("Artistas", Formato.numero(r.artistasDistintos), r.estilo)
            dato("Mejor racha", r.racha == 1 ? "1 día" : "\(r.racha) días", "seguidos escuchando")
            dato("Tu momento", r.momento, "sobre todo los \(r.diaFavorito)" + (r.mesMasActivo.map { " · tu mes: \($0)" } ?? ""))
        }
        if let cambio = r.cambioPorcentaje {
            dato("Comparado con el período anterior", String(format: "%+.0f %%", cambio), nil)
        }
        if let a = r.descubrimiento {
            NavigationLink(value: Destino.artista(a.nombre)) {
                Label("Tu descubrimiento: " + a.nombre, systemImage: "sparkles")
            }
        }
        if !r.topArtistas.isEmpty {
            Text("Tus artistas").titulo()
            ForEach(Array(r.topArtistas.enumerated()), id: \.offset) { i, a in
                NavigationLink(value: Destino.artista(a.nombre)) {
                    HStack(spacing: 12) {
                        Text("\(i + 1)").font(.title3.weight(.heavy)).foregroundStyle(Tema.secundario).frame(width: 24)
                        ImagenRemota(ruta: a.portadaUrl, icono: "music.mic", redonda: true).frame(width: 52, height: 52)
                        VStack(alignment: .leading) {
                            Text(a.nombre).font(.body.weight(.semibold)).lineLimit(1)
                            Text(a.minutos == 1 ? "1 minuto" : "\(a.minutos) minutos").font(.caption).foregroundStyle(Tema.secundario)
                        }
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
            }
        }
        if !r.topCanciones.isEmpty {
            Text("Tus canciones").titulo()
            ForEach(Array(r.topCanciones.enumerated()), id: \.offset) { i, c in
                FilaCancion(cancion: c, numero: i + 1) { Reproductor.compartido.reproducir(r.topCanciones, desde: i, contexto: "resumen") }
            }
        }
        if !r.topGeneros.isEmpty {
            Text("Tus géneros").titulo()
            ForEach(Array(r.topGeneros.enumerated()), id: \.offset) { _, g in
                HStack(spacing: 10) {
                    Text(g.nombre).font(.subheadline).frame(width: 110, alignment: .leading).lineLimit(1)
                    GeometryReader { geo in
                        Capsule().fill(Tema.aurora).frame(width: max(6, geo.size.width * g.porcentaje / 100))
                    }
                    .frame(height: 8)
                    Text("\(Int(g.porcentaje.rounded()))%").font(.caption.weight(.bold)).monospacedDigit()
                }
            }
        }
        if r.serie.count > 1 {
            Text(mes == nil ? "Minutos por mes" : "Minutos por día").titulo()
            let maximo = max(1, r.serie.map(\.minutos).max() ?? 1)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(r.serie.enumerated()), id: \.offset) { _, p in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3).fill(Tema.aurora)
                            .frame(height: max(3, 110 * CGFloat(p.minutos) / CGFloat(maximo)))
                        Text(etiqueta(p.periodo)).font(.system(size: 9)).foregroundStyle(Tema.secundario).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(p.periodo): \(p.minutos) minutos")
                }
            }
            .frame(height: 130, alignment: .bottom)
        }
        if let p = r.primeraCancion {
            Text("La primera canción del período fue **\(p.nombre)** de \(p.artista).").font(.subheadline).foregroundStyle(Tema.secundario)
        }
        HStack(spacing: 10) {
            if !r.topCanciones.isEmpty {
                Button { Reproductor.compartido.reproducir(r.topCanciones, contexto: "resumen") } label: { Label("Escuchar tus favoritas", systemImage: "play.fill") }
                    .buttonStyle(BotonPrincipal())
            }
            if let tarjeta {
                ShareLink(item: Image(uiImage: tarjeta), preview: SharePreview(r.titulo, image: Image(uiImage: tarjeta))) {
                    Label("Compartir tarjeta", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(BotonSecundario())
            }
        }
    }

    private func dato(_ k: String, _ v: String, _ sub: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(k).font(.caption.weight(.bold)).foregroundStyle(Tema.secundario).textCase(.uppercase)
            Text(v).font(.system(.title, design: .rounded).weight(.heavy)).minimumScaleFactor(0.6).lineLimit(2)
            if let sub { Text(sub).font(.caption).foregroundStyle(Tema.secundario).lineLimit(3) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Tema.tarjeta))
    }

    private func etiqueta(_ periodo: String) -> String {
        let partes = periodo.split(separator: "-")
        if mes == nil, partes.count >= 2, let m = Int(partes[1]), (1...12).contains(m) { return String(meses[m - 1].prefix(3)) }
        if partes.count >= 3, let d = Int(partes[2]) { return String(d) }
        return periodo
    }

    private func cargar() async {
        r = nil; error = nil; tarjeta = nil
        do {
            let ruta = mes == 0 ? "/api/resumen?semana=true" : "/api/resumen?anio=\(anio)" + (mes.map { "&mes=\($0)" } ?? "")
            let nuevo: ResumenEscucha = try await API.get(ruta)
            r = nuevo
            if nuevo.suficiente { tarjeta = TarjetaResumen.imagen(nuevo, usuario: Sesion.compartida.usuario?.username ?? "") }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

/// Tarjeta 1080×1350 con lo principal del resumen (como `compartir` de comunidad.js).
enum TarjetaResumen {
    @MainActor
    static func imagen(_ r: ResumenEscucha, usuario: String) -> UIImage? {
        let vista = VStack(alignment: .leading, spacing: 0) {
            Text("SpaceMusic").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.7)).padding(.top, 30)
            Text(r.titulo).font(.system(size: 21, weight: .bold)).foregroundStyle(.white).lineLimit(1).padding(.top, 8)
            Text(Formato.numero(r.minutos)).font(.system(size: 50, weight: .heavy)).foregroundStyle(.white).padding(.top, 22)
            Text("minutos escuchados").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.75))
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Artistas").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                    ForEach(Array(r.topArtistas.prefix(5).enumerated()), id: \.offset) { i, a in
                        Text("\(i + 1). \(a.nombre)").font(.system(size: 13, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Canciones").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                    ForEach(Array(r.topCanciones.prefix(5).enumerated()), id: \.offset) { i, c in
                        Text("\(i + 1). \(c.nombre)").font(.system(size: 13, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, 34)
            Spacer(minLength: 12)
            Group {
                Text("\(r.cancionesDistintas) canciones · \(r.artistasDistintos) artistas · racha de \(r.racha) días")
                if let g = r.topGeneros.first { Text("Género favorito: \(g.nombre)") }
                Text("Escuchas \(r.momento) · \(r.estilo)")
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.8)).lineLimit(1).padding(.bottom, 4)
            Text("@\(usuario)").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.55)).padding(.top, 18).padding(.bottom, 26)
        }
        .padding(.horizontal, 27)
        .frame(width: 360, height: 450, alignment: .topLeading)
        .background(LinearGradient(colors: [Color(red: 0.23, green: 0.05, blue: 0.09), Color(red: 0.07, green: 0.04, blue: 0.06), .black],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        let render = ImageRenderer(content: vista)
        render.scale = 3
        return render.uiImage
    }
}

// MARK: - Historia animada del año (tipo Wrapped)

/// La historia se dibuja con la misma página de la web (animaciones, música y tarjeta final), con tu sesión.
struct HistoriaWebVista: View {
    let ruta: String
    @Environment(\.dismiss) private var cerrar
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            WebHistoria(ruta: ruta).ignoresSafeArea()
            Button { Reproductor.compartido.pausar(); cerrar() } label: {
                Image(systemName: "chevron.down").font(.headline).foregroundStyle(.white)
                    .frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle())
            }
            .padding(.leading, 14).padding(.top, 6)
            .accessibilityLabel("Cerrar")
        }
        .onAppear { Reproductor.compartido.pausar() }
    }
}

private struct WebHistoria: UIViewRepresentable {
    let ruta: String
    func makeUIView(context: Context) -> WKWebView {
        let conf = WKWebViewConfiguration()
        conf.allowsInlineMediaPlayback = true
        conf.mediaTypesRequiringUserActionForPlayback = []
        let token = Sesion.compartida.token ?? ""
        let datos = (try? JSONSerialization.data(withJSONObject: [token])).flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        let js = "try{var t=\(datos)[0];if(t){localStorage.setItem('sm_token',t);}sessionStorage.setItem('sm_splash','1');sessionStorage.setItem('sm_historia_app','1');}catch(e){}"
        conf.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let w = WKWebView(frame: .zero, configuration: conf)
        w.isOpaque = false
        w.backgroundColor = .black
        w.scrollView.backgroundColor = .black
        if let u = URL(string: Sesion.compartida.servidor.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + ruta) { w.load(URLRequest(url: u)) }
        return w
    }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
