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
        var datos: OpcionesGustos? = try? await API.get("/api/gustos/opciones")
        if datos == nil, let inicio: Inicio = API.copiaGuardada("/api/inicio") {
            let filas = inicio.artistas.map { ["nombre":$0.nombre, "portadaUrl":$0.portadaUrl ?? ""] }
            let generos = inicio.generos.map { ["nombre":$0.nombre] }
            if let d = try? JSONEncoder().encode(["artistas":filas, "generos":generos]) { datos = try? JSONDecoder().decode(OpcionesGustos.self, from: d) }
        }
        if var op = datos {
            for i in op.artistas.indices {
                let nombre = op.artistas[i].nombre
                if op.artistas[i].portadaUrl?.isEmpty != false { op.artistas[i].portadaUrl = "/arte-local/" + API.segmento(nombre) }
                PortadaMusical.sugerir(op.artistas[i].portadaUrl, nombre, artista: true)
            }
            opciones = op
        }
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

    private var consultaHistoria: String {
        mes == 0 ? "semana=true" : "anio=\(anio)" + (mes.map { "&mes=\($0)" } ?? "")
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
                        Label(mes == nil ? "Ver tu Órbita \(anio)" : "Ver tu Órbita", systemImage: "play.fill")
                            .font(.headline).foregroundStyle(.black).padding(.horizontal, 20).frame(height: 46).background(.white, in: Capsule())
                    }.padding(.top, 6)
                } else {
                    Label("Tu Órbita del año se abre el 20 de diciembre", systemImage: "gift.fill")
                        .font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 8).background(.white.opacity(0.16), in: Capsule())
                }
            }
            .foregroundStyle(.white)
            .padding(20)
        }
        .frame(height: 300)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .fullScreenCover(isPresented: $verHistoria) { HistoriaVista(r: r, consulta: consultaHistoria) }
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

// MARK: - Historia animada del año (tipo Wrapped), nativa

/// La historia del resumen dentro de la app: diapositivas a pantalla completa, animadas, con tu música,
/// avance automático, tocar a los lados para ir y venir y mantener para pausar.
struct HistoriaVista: View {
    let r: ResumenEscucha
    let consulta: String
    @Environment(\.dismiss) private var cerrar
    @State private var i = 0
    @State private var progreso: Double = 0
    @State private var pausada = false
    @State private var relato: String?
    @State private var aparecer = false
    @State private var contador = 0
    private let duracion: Double = 7
    @State private var opciones: [ResumenEscucha.ArtistaTop] = []
    @State private var respuesta: String?

    private var c1: Color { Color(hexCadena: r.auraColores.first ?? "#7c3aed") }
    private var c2: Color { Color(hexCadena: r.auraColores.last ?? "#ec4899") }
    private var total: Int { diapositivas.count }

    private enum Diapo: Hashable { case intro, minutos, cambio, primera, aura, generos, personalidad, quiz, artista, artistas, cancion, canciones, serie, momento, descubrimiento, historia, final }
    private var diapositivas: [Diapo] {
        var d: [Diapo] = [.intro, .minutos]
        if let c = r.cambioPorcentaje, abs(c) >= 5 { d.append(.cambio) }
        if r.primeraCancion != nil, !r.titulo.contains("semana") { d.append(.primera) }
        if r.auraNombre != nil { d.append(.aura) }
        if r.topGeneros.filter({ $0.porcentaje > 0 }).count >= 2 { d.append(.generos) }
        d.append(.personalidad)
        if r.topArtistas.count >= 3 { d.append(.quiz) }
        if !r.topArtistas.isEmpty { d.append(.artista) }
        if r.topArtistas.count > 1 { d.append(.artistas) }
        if !r.topCanciones.isEmpty { d.append(.cancion) }
        if r.topCanciones.count > 1 { d.append(.canciones) }
        if r.serie.count >= 3, r.serie.filter({ $0.minutos > 0 }).count >= 2 { d.append(.serie) }
        d.append(.momento)
        if r.descubrimiento != nil { d.append(.descubrimiento) }
        d += [.historia, .final]
        return d
    }

    var body: some View {
        ZStack(alignment: .top) {
            fondo(diapositivas[i]).ignoresSafeArea()
            FormasVivas(colores: paleta(diapositivas[i])).id("f\(i)").ignoresSafeArea()
                .opacity(diapositivas[i] == .artista || diapositivas[i] == .descubrimiento ? 0.3 : 1)
                .transition(.opacity)
            contenido(diapositivas[i])
                .id(i)
                .padding(.horizontal, 26)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.asymmetric(insertion: .scale(scale: 1.15).combined(with: .opacity), removal: .scale(scale: 0.9).combined(with: .opacity)))
            // Barras de progreso y cerrar
            VStack(spacing: 10) {
                HStack(spacing: 4) {
                    ForEach(0..<total, id: \.self) { k in
                        GeometryReader { g in
                            Capsule().fill(.white.opacity(0.3))
                                .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: g.size.width * (k < i ? 1 : k == i ? progreso : 0)) }
                        }.frame(height: 3)
                    }
                }
                HStack {
                    Spacer()
                    Button { terminar() } label: {
                        Image(systemName: "xmark").font(.headline).foregroundStyle(.white).frame(width: 38, height: 38).background(.black.opacity(0.3), in: Circle())
                    }.accessibilityLabel("Cerrar")
                }
            }
            .padding(.horizontal, 12).padding(.top, 8)
        }
        .foregroundStyle(.white)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in pausada = true }
            .onEnded { g in
                pausada = false
                guard abs(g.translation.width) < 20, abs(g.translation.height) < 20 else {
                    if g.translation.height > 120 { terminar() }
                    return
                }
                if diapositivas[i] == .final || (diapositivas[i] == .quiz && respuesta == nil) { return }
                if g.location.x < UIScreen.main.bounds.width * 0.3 { ir(i - 1) } else { ir(i + 1) }
            })
        .task { await reloj() }
        .task { await cargarRelato() }
        .onAppear { ir(0) }
        .statusBarHidden()
    }

    private func ir(_ n: Int) {
        let nuevo = max(0, min(total - 1, n))
        withAnimation(.easeInOut(duration: 0.35)) { i = nuevo }
        progreso = 0
        aparecer = false
        withAnimation(.spring(duration: 0.8).delay(0.15)) { aparecer = true }
        let d = diapositivas[nuevo]
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        if d == .quiz { respuesta = nil; opciones = Array(r.topArtistas.prefix(3)).shuffled() }
        if d == .primera { sonar(r.primeraCancion) }
        if d == .intro || d == .cancion { sonar(r.topCanciones.first) }
        if d == .canciones { sonar(r.topCanciones.dropFirst().first) }
        if d == .artista, let a = r.topArtistas.first { sonar(r.topCanciones.first { $0.artista.localizedCaseInsensitiveContains(a.nombre) }) }
        if d == .minutos { contador = 0; Task { await contar() } }
    }

    /// «Órbita 2026», «Órbita de diciembre» u «Órbita semanal».
    private var nombreOrbita: String {
        let meses = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre"]
        if let m = r.mes, (1...12).contains(m) { return "Órbita de " + meses[m - 1] }
        if r.titulo.contains("semana") { return "Órbita semanal" }
        return "Órbita " + r.titulo.filter(\.isNumber)
    }

    /// Banda sonora: cada canción entra por su estribillo (de la letra sincronizada) con fundido; si es la misma, sigue.
    @State private var sonandoId: Int?
    private func sonar(_ c: Cancion?) {
        guard let c, c.id != sonandoId else { return }
        sonandoId = c.id
        let rep = Reproductor.compartido
        let vol = rep.volumen
        Task { @MainActor in
            if rep.sonando { for k in stride(from: 1.0, through: 0, by: -0.1) { rep.fijarVolumen(vol * k); try? await Task.sleep(for: .milliseconds(60)) } }
            guard sonandoId == c.id else { return }
            rep.reproducir([c], contexto: "resumen")
            let inicio = await estribillo(c)
            for _ in 0..<30 { if rep.duracion > 0 { break }; try? await Task.sleep(for: .milliseconds(150)) }
            if rep.actual?.id == c.id { rep.buscar(inicio ?? max(20, rep.duracion * 0.35)) }
            for k in stride(from: 0.0, through: 1, by: 0.08) { rep.fijarVolumen(vol * k); try? await Task.sleep(for: .milliseconds(90)) }
            rep.fijarVolumen(vol)
        }
    }

    private func estribillo(_ c: Cancion) async -> Double? {
        struct L: Decodable { let letraSincronizada: String? }
        guard let l: L = try? await API.get("/api/letras/\(c.id)", tiempo: 8), let lrc = l.letraSincronizada else { return nil }
        var lineas: [(Double, String)] = []
        for linea in lrc.components(separatedBy: .newlines) {
            guard linea.hasPrefix("["), let fin = linea.firstIndex(of: "]") else { continue }
            let marca = linea[linea.index(after: linea.startIndex)..<fin].split(separator: ":")
            guard marca.count == 2, let m = Double(marca[0]), let sg = Double(marca[1]) else { continue }
            let txt = linea[linea.index(after: fin)...].lowercased().folding(options: .diacriticInsensitive, locale: nil).filter { $0.isLetter || $0.isNumber || $0 == " " }.trimmingCharacters(in: .whitespaces)
            if txt.count > 6 { lineas.append((m * 60 + sg, txt)) }
        }
        var cuenta: [String: Int] = [:]
        lineas.forEach { cuenta[$0.1, default: 0] += 1 }
        let mejor = lineas.filter { $0.0 > 15 && (cuenta[$0.1] ?? 0) >= 2 }.max { (cuenta[$0.1] ?? 0) < (cuenta[$1.1] ?? 0) }
        return mejor.map { max(0, $0.0 - 1.5) }
    }

    private func contar() async {
        let fin = r.minutos
        for paso in 0...30 {
            try? await Task.sleep(for: .milliseconds(55))
            let t = Double(paso) / 30
            contador = Int(Double(fin) * (1 - pow(1 - t, 3)))
        }
    }

    private func reloj() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
            guard !pausada, diapositivas[i] != .final, !(diapositivas[i] == .quiz && respuesta == nil) else { continue }
            progreso += 0.05 / duracion
            if progreso >= 1 { ir(i + 1) }
        }
    }

    private func cargarRelato() async {
        struct H: Decodable { let texto: String? }
        if let h: H = try? await API.get("/api/resumen/historia?" + consulta, tiempo: 45), let t = h.texto, !t.isEmpty { relato = t }
        else { relato = "\(Formato.numero(r.minutos)) minutos, \(r.cancionesDistintas) canciones distintas y \(r.artistasDistintos) artistas. Gracias por dejar que la música te acompañe." }
    }

    private func terminar() { Reproductor.compartido.pausar(); cerrar() }

    private func responder(_ nombre: String) {
        guard respuesta == nil else { return }
        respuesta = nombre
        let bien = nombre == r.topArtistas.first?.nombre
        UINotificationFeedbackGenerator().notificationOccurred(bien ? .success : .error)
        let actual = i
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.7))
            if i == actual { ir(i + 1) }
        }
    }

    private func etiquetaSerie(_ p: String) -> String {
        let meses = ["Ene", "Feb", "Mar", "Abr", "May", "Jun", "Jul", "Ago", "Sep", "Oct", "Nov", "Dic"]
        let partes = p.split(separator: "-")
        if partes.count == 2, let m = Int(partes[1]), (1...12).contains(m) { return meses[m - 1] }
        if partes.count == 3, let d = Int(partes[2]) { return String(d) }
        return String(p.prefix(3))
    }

    /// Colores vivos de cada diapositiva (como las de Wrapped).
    private func paleta(_ d: Diapo) -> [Color] {
        func c(_ h: String) -> Color { Color(hexCadena: h) }
        switch d {
        case .intro, .aura, .historia, .final: return [c1, c2, c("#ffd43b")]
        case .minutos: return [c("#1ed760"), c("#2d46b9"), c("#c4f0ff")]
        case .cambio: return [c("#ff6437"), c("#7a1fff"), c("#ffe14d")]
        case .primera: return [c("#ff3d8b"), c("#ffb800"), .white]
        case .generos: return [c("#00c2a8"), c("#3d1fff"), c("#e8ff59")]
        case .personalidad: return [c("#ff5c00"), c("#ff2fa8"), c("#ffe600")]
        case .quiz: return [c("#7cff6b"), c("#00b3ff"), .white]
        case .artistas: return [c("#ff4fd8"), c("#6b2bff"), c("#ffd43b")]
        case .canciones: return [c("#1ed760"), c("#0052ff"), c("#ffd43b")]
        case .serie: return [c("#ffe14d"), c("#ff4f4f"), .white]
        case .momento: return [c("#ffb000"), c("#ff4500"), c("#ffe14d")]
        case .artista, .cancion, .descubrimiento: return [c1, c2, .white]
        }
    }

    // MARK: Diapositivas

    @ViewBuilder private func fondo(_ d: Diapo) -> some View {
        switch d {
        case .minutos: LinearGradient(colors: [Color(red: 0.02, green: 0.03, blue: 0.09), Color(red: 0.13, green: 0.4, blue: 0.9), Color(red: 0.1, green: 0.8, blue: 0.9)], startPoint: .bottomLeading, endPoint: .topTrailing)
        case .artista, .descubrimiento: Color.black
        case .artistas: LinearGradient(colors: [Color(red: 0.12, green: 0.1, blue: 0.3), Color(red: 0.51, green: 0.09, blue: 0.26)], startPoint: .top, endPoint: .bottom)
        case .canciones: LinearGradient(colors: [Color(red: 0.02, green: 0.31, blue: 0.23), Color(red: 0.12, green: 0.23, blue: 0.54)], startPoint: .top, endPoint: .bottom)
        case .momento: LinearGradient(colors: [Color(red: 0.06, green: 0.09, blue: 0.16), Color(red: 0.49, green: 0.18, blue: 0.07), Color(red: 0.98, green: 0.75, blue: 0.14)], startPoint: .top, endPoint: .bottom)
        case .cambio: Color(hexCadena: "#12002e")
        case .primera: Color(hexCadena: "#3a0018")
        case .generos: Color(hexCadena: "#001b2e")
        case .personalidad: Color(hexCadena: "#2b0033")
        case .quiz: Color(hexCadena: "#002a1c")
        case .serie: Color(hexCadena: "#1c0f00")
        default: ZStack { Color.black; LinearGradient(colors: [c1, c2.opacity(0.7), .black], startPoint: .topLeading, endPoint: .bottomTrailing) }
        }
    }

    private func entra(_ retraso: Double) -> some ViewModifier { EntradaHistoria(visible: aparecer, retraso: retraso) }

    @ViewBuilder private func contenido(_ d: Diapo) -> some View {
        switch d {
        case .intro:
            VStack(spacing: 14) {
                Text("SPACEMUSIC PRESENTA").font(.caption.weight(.heavy)).tracking(3).modifier(entra(0))
                Text(nombreOrbita).font(.system(size: 60, weight: .black)).multilineTextAlignment(.center).minimumScaleFactor(0.5).modifier(entra(0.2))
                Text("Tu \(r.mes == nil ? "año" : "mes") en órbita, contado por tu música.").font(.title3).multilineTextAlignment(.center).modifier(entra(0.5))
            }
        case .minutos:
            VStack(spacing: 12) {
                Text("ESCUCHASTE").font(.caption.weight(.heavy)).tracking(3).modifier(entra(0))
                Text(Formato.numero(contador)).font(.system(size: 96, weight: .black)).monospacedDigit().minimumScaleFactor(0.4).modifier(entra(0.2))
                Text("minutos de música").font(.title.weight(.bold)).modifier(entra(0.5))
                Text("\(r.reproducciones) reproducciones en \(r.diasActivos) días.").font(.body).opacity(0.85).modifier(entra(0.8))
            }
        case .cambio:
            let c = r.cambioPorcentaje ?? 0
            VStack(spacing: 14) {
                Text("COMPARADO CON ANTES").font(.caption.weight(.heavy)).tracking(3).modifier(entra(0))
                Text(String(format: "%+.0f%%", c)).font(.system(size: 110, weight: .black)).minimumScaleFactor(0.4)
                    .foregroundStyle(c > 0 ? Color(red: 0.79, green: 1, blue: 0.35) : Color(red: 0.6, green: 0.85, blue: 1)).modifier(entra(0.2))
                Text(c > 0 ? "más música que el período anterior" : "menos música que el período anterior").font(.title2.weight(.bold)).multilineTextAlignment(.center).modifier(entra(0.5))
                Text(c > 0 ? "La música te encontró más seguido." : "Menos cantidad, más intención.").opacity(0.85).modifier(entra(0.8))
            }
        case .primera:
            if let c = r.primeraCancion {
                VStack(spacing: 16) {
                    Text("TODO EMPEZÓ CON").font(.caption.weight(.heavy)).tracking(3).modifier(entra(0))
                    ZStack {
                        Circle().fill(surcosVinilo)
                        ImagenRemota(ruta: c.portadaUrl, icono: "music.note", pixeles: 400).frame(width: 110, height: 110).clipShape(Circle())
                    }
                    .frame(width: 270, height: 270).shadow(color: .black.opacity(0.6), radius: 30, y: 16)
                    .rotationEffect(.degrees(aparecer ? 360 : 0)).animation(.linear(duration: 6).repeatForever(autoreverses: false), value: aparecer)
                    .modifier(entra(0.2))
                    Text(c.nombre).font(.system(size: 32, weight: .black)).multilineTextAlignment(.center).modifier(entra(0.5))
                    Text("\(c.artista) · la primera que sonó").font(.title3).opacity(0.85).multilineTextAlignment(.center).modifier(entra(0.8))
                }
            }
        case .generos:
            let gens = Array(r.topGeneros.filter { $0.porcentaje > 0 }.prefix(5))
            VStack(alignment: .leading, spacing: 18) {
                Text("LO QUE MÁS SONÓ").font(.caption.weight(.heavy)).tracking(3).modifier(entra(0))
                Text("Tus géneros").font(.system(size: 44, weight: .black)).modifier(entra(0.15))
                ForEach(Array(gens.enumerated()), id: \.offset) { k, g in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { Text(g.nombre.capitalized).font(.title3.weight(.black)); Spacer(); Text("\(Int(g.porcentaje))%").font(.headline) }
                        GeometryReader { geo in
                            Capsule().fill(.white.opacity(0.15))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(LinearGradient(colors: [Color(red: 0.91, green: 1, blue: 0.35), .white], startPoint: .leading, endPoint: .trailing))
                                        .frame(width: aparecer ? geo.size.width * min(1, max(0.06, g.porcentaje / 100)) : 0)
                                        .animation(.spring(duration: 1.2).delay(0.6 + Double(k) * 0.25), value: aparecer)
                                }
                        }.frame(height: 18)
                    }.modifier(entra(0.4 + Double(k) * 0.25))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        case .personalidad:
            let p = Personalidad(r)
            VStack(spacing: 16) {
                Text("TU PERSONALIDAD MUSICAL").font(.caption.weight(.heavy)).tracking(3).modifier(entra(0))
                ZStack {
                    Circle().fill(AngularGradient(colors: [.orange, .yellow, .pink, .orange], center: .center))
                        .shadow(color: .pink, radius: 40)
                    Circle().fill(Color(red: 0.07, green: 0, blue: 0.09)).padding(20)
                    Text(p.codigo).font(.system(size: 40, weight: .black)).tracking(2)
                }
                .frame(width: 190, height: 190)
                .rotationEffect(.degrees(aparecer ? 8 : -8)).animation(.easeInOut(duration: 2).repeatForever(), value: aparecer)
                .modifier(entra(0.2))
                Text(p.nombre).font(.system(size: 40, weight: .black)).modifier(entra(0.5))
                Text(p.frase).font(.title3).multilineTextAlignment(.center).opacity(0.9).modifier(entra(0.8))
                VStack(spacing: 10) {
                    ForEach(Array(p.rasgos.enumerated()), id: \.offset) { k, x in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(x.0.uppercased()).font(.caption2.weight(.heavy)).tracking(1.2).opacity(0.85)
                            GeometryReader { geo in
                                Capsule().fill(.white.opacity(0.18)).overlay(alignment: .leading) {
                                    Capsule().fill(.white).frame(width: aparecer ? geo.size.width * Double(x.1) / 100 : 0)
                                        .animation(.spring(duration: 1.2).delay(1.3 + Double(k) * 0.2), value: aparecer)
                                }
                            }.frame(height: 10)
                        }
                    }
                }.frame(maxWidth: 340).modifier(entra(1))
            }
        case .quiz:
            VStack(spacing: 18) {
                Text("ANTES DE SEGUIR…").font(.caption.weight(.heavy)).tracking(3).modifier(entra(0))
                Text("¿Quién crees que fue tu artista n.º 1?").font(.system(size: 34, weight: .black)).multilineTextAlignment(.center).modifier(entra(0.2))
                VStack(spacing: 12) {
                    ForEach(opciones, id: \.nombre) { a in
                        let correcta = a.nombre == r.topArtistas.first?.nombre
                        Button { responder(a.nombre) } label: {
                            HStack(spacing: 14) {
                                ImagenRemota(ruta: a.portadaUrl, icono: "music.mic", redonda: true, pixeles: 200).frame(width: 52, height: 52).clipShape(Circle())
                                Text(a.nombre).font(.title3.weight(.heavy)).lineLimit(1)
                                Spacer(minLength: 0)
                                if respuesta != nil, correcta { Image(systemName: "checkmark.circle.fill").font(.title2) }
                            }
                            .padding(8).padding(.trailing, 8)
                            .foregroundStyle(respuesta != nil && correcta ? .black : .white)
                            .background(Capsule().fill(respuesta == nil ? Color.black.opacity(0.3) : correcta ? Color(red: 0.12, green: 0.84, blue: 0.38) : respuesta == a.nombre ? Color(red: 1, green: 0.23, blue: 0.36) : Color.black.opacity(0.2)))
                            .overlay(Capsule().stroke(.white.opacity(respuesta == nil ? 0.35 : 0), lineWidth: 2))
                            .opacity(respuesta != nil && !correcta && respuesta != a.nombre ? 0.45 : 1)
                            .scaleEffect(respuesta != nil && correcta ? 1.04 : 1)
                        }
                        .buttonStyle(.plain)
                        .disabled(respuesta != nil)
                    }
                }.modifier(entra(0.5))
                Text(respuesta == nil ? "Toca una respuesta" : respuesta == r.topArtistas.first?.nombre ? "¡Exacto! Te conoces bien." : "Casi… mira quién fue.")
                    .font(.headline).opacity(0.9).modifier(entra(0.8))
            }
            .animation(.spring(duration: 0.4), value: respuesta)
        case .serie:
            let serie = r.serie
            let maximo = max(1, serie.map(\.minutos).max() ?? 1)
            let pico = serie.max { $0.minutos < $1.minutos }
            VStack(alignment: .leading, spacing: 16) {
                Text("TU RITMO").font(.caption.weight(.heavy)).tracking(3).modifier(entra(0))
                Text("Así sonó tu \(r.mes == nil ? (r.titulo.contains("semana") ? "semana" : "año") : "mes")").font(.system(size: 38, weight: .black)).modifier(entra(0.15))
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(Array(serie.enumerated()), id: \.offset) { k, x in
                        VStack(spacing: 6) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 6)
                                .fill(x.periodo == pico?.periodo ? Color(red: 1, green: 0.88, blue: 0.3) : .white.opacity(0.75))
                                .shadow(color: x.periodo == pico?.periodo ? .yellow : .clear, radius: 14)
                                .frame(height: aparecer ? max(4, 300 * Double(x.minutos) / Double(maximo)) : 0)
                                .animation(.spring(duration: 1).delay(0.4 + Double(k) * 0.07), value: aparecer)
                            Text(etiquetaSerie(x.periodo)).font(.system(size: 10, weight: .heavy)).opacity(0.8).lineLimit(1).minimumScaleFactor(0.6)
                        }
                    }
                }.frame(height: 340)
                if let pico { Text("Tu punto más alto: **\(Formato.numero(pico.minutos)) minutos**").font(.title3).modifier(entra(1)) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        case .aura:
            VStack(spacing: 16) {
                Text("TU AURA MUSICAL").font(.caption.weight(.heavy)).tracking(3).modifier(entra(0))
                Circle().fill(RadialGradient(colors: [.white, c1, c2], center: UnitPoint(x: 0.35, y: 0.3), startRadius: 4, endRadius: 100))
                    .frame(width: 180, height: 180).shadow(color: c1, radius: 50).modifier(entra(0.2))
                Text(r.auraNombre ?? "").font(.system(size: 36, weight: .black)).multilineTextAlignment(.center).modifier(entra(0.5))
                HStack { ForEach(r.topGeneros.prefix(3), id: \.nombre) { g in Text(g.nombre).font(.subheadline.weight(.bold)).padding(.horizontal, 12).padding(.vertical, 6).background(.white.opacity(0.16), in: Capsule()) } }.modifier(entra(0.8))
            }
        case .artista:
            if let a = r.topArtistas.first {
                ZStack(alignment: .bottomLeading) {
                    ImagenRemota(ruta: a.portadaUrl, icono: "music.mic", pixeles: 1200, posicionVertical: 0.25)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).clipped().ignoresSafeArea()
                        .scaleEffect(aparecer ? 1.03 : 1.2).animation(.easeOut(duration: 8), value: aparecer)
                    LinearGradient(colors: [.clear, .black], startPoint: .center, endPoint: .bottom).ignoresSafeArea()
                    VStack(alignment: .leading, spacing: 8) {
                        Text(r.mes == nil ? "TU ARTISTA DEL AÑO" : "TU ARTISTA").font(.caption.weight(.heavy)).tracking(3).modifier(entra(0))
                        Text(a.nombre).font(.system(size: 54, weight: .black)).minimumScaleFactor(0.5).modifier(entra(0.2))
                        Text("\(a.minutos) minutos juntos").font(.title3).modifier(entra(0.5))
                    }.padding(.bottom, 60)
                }
                .padding(.horizontal, -26)
            }
        case .artistas:
            lista("TUS ARTISTAS FAVORITOS", r.topArtistas.prefix(5).map { ($0.nombre, "\($0.minutos) minutos", $0.portadaUrl, true) })
        case .cancion:
            if let c = r.topCanciones.first {
                VStack(spacing: 16) {
                    Text(r.mes == nil ? "TU CANCIÓN DEL AÑO" : "TU CANCIÓN").font(.caption.weight(.heavy)).tracking(3).modifier(entra(0))
                    DiscoGirando(ruta: c.portadaUrl).frame(width: 260, height: 260).modifier(entra(0.2))
                    Text(c.nombre).font(.system(size: 32, weight: .black)).multilineTextAlignment(.center).modifier(entra(0.5))
                    Text(c.artista).font(.title3).opacity(0.85).modifier(entra(0.8))
                }
            }
        case .canciones:
            lista("TUS CANCIONES MÁS ESCUCHADAS", r.topCanciones.prefix(5).map { ($0.nombre, $0.artista, $0.portadaUrl, false) })
        case .momento:
            VStack(spacing: 14) {
                Text("TU MOMENTO").font(.caption.weight(.heavy)).tracking(3).modifier(entra(0))
                Text(r.momento).font(.system(size: 50, weight: .black)).multilineTextAlignment(.center).modifier(entra(0.2))
                Text("Sobre todo los \(r.diaFavorito)" + (r.mesMasActivo.map { " · tu mes fue \($0)" } ?? "")).font(.title3).multilineTextAlignment(.center).modifier(entra(0.5))
                if r.racha > 1 { Text("Tu mejor racha: \(r.racha) días seguidos con música.").font(.body).opacity(0.85).modifier(entra(0.8)) }
            }
        case .descubrimiento:
            if let d = r.descubrimiento {
                VStack(spacing: 16) {
                    Text("TU GRAN DESCUBRIMIENTO").font(.caption.weight(.heavy)).tracking(3).modifier(entra(0))
                    ImagenRemota(ruta: d.portadaUrl, icono: "music.mic", redonda: true, pixeles: 600).frame(width: 230, height: 230).clipShape(Circle())
                        .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: 10)).modifier(entra(0.2))
                    Text(d.nombre).font(.system(size: 38, weight: .black)).multilineTextAlignment(.center).modifier(entra(0.5))
                    Text("Nuevo para ti · \(d.minutos) minutos").font(.title3).opacity(0.85).modifier(entra(0.8))
                }
            }
        case .historia:
            VStack(spacing: 18) {
                Text("TU HISTORIA").font(.caption.weight(.heavy)).tracking(3).modifier(entra(0))
                if let relato { Text(relato).font(.system(size: 26, weight: .bold)).multilineTextAlignment(.center).modifier(entra(0.2)) }
                else { ProgressView().tint(.white) }
            }
        case .final:
            VStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(r.titulo.uppercased()).font(.caption.weight(.heavy)).tracking(1.5).opacity(0.85)
                    HStack(spacing: 14) {
                        if let a = r.topArtistas.first { ImagenRemota(ruta: a.portadaUrl, icono: "music.mic", pixeles: 300).frame(width: 74, height: 74).clipShape(RoundedRectangle(cornerRadius: 14)) }
                        VStack(alignment: .leading) { Text("MINUTOS").font(.caption2.weight(.heavy)).opacity(0.7); Text(Formato.numero(r.minutos)).font(.title.weight(.black)) }
                        if let aura = r.auraNombre { VStack(alignment: .leading) { Text("AURA").font(.caption2.weight(.heavy)).opacity(0.7); Text(aura.components(separatedBy: " con ").first ?? aura).font(.headline.weight(.black)).lineLimit(2) } }
                    }
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) { Text("ARTISTAS").font(.caption2.weight(.heavy)).opacity(0.7); ForEach(Array(r.topArtistas.prefix(5).enumerated()), id: \.offset) { k, a in Text("\(k + 1). \(a.nombre)").font(.footnote.weight(.bold)).lineLimit(1) } }
                        VStack(alignment: .leading, spacing: 3) { Text("CANCIONES").font(.caption2.weight(.heavy)).opacity(0.7); ForEach(Array(r.topCanciones.prefix(5).enumerated()), id: \.offset) { k, c in Text("\(k + 1). \(c.nombre)").font(.footnote.weight(.bold)).lineLimit(1) } }
                    }
                    Text("SpaceMusic").font(.headline.weight(.black)).opacity(0.8)
                }
                .padding(22)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26))
                .modifier(entra(0.1))
                HStack(spacing: 10) {
                    Button { Reproductor.compartido.reproducir(r.topCanciones, contexto: "resumen"); cerrar() } label: {
                        Label("Escuchar tus favoritas", systemImage: "play.fill").font(.headline).foregroundStyle(.black).padding(.horizontal, 18).frame(height: 46).background(.white, in: Capsule())
                    }
                    Button { ir(0) } label: { Image(systemName: "arrow.counterclockwise").font(.headline).frame(width: 46, height: 46).background(.white.opacity(0.18), in: Circle()) }
                }
                .modifier(entra(0.4))
            }
        }
    }

    private func lista(_ titulo: String, _ filas: [(String, String, String?, Bool)]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(titulo).font(.caption.weight(.heavy)).tracking(3).modifier(entra(0))
            ForEach(Array(filas.enumerated()), id: \.offset) { k, f in
                HStack(spacing: 14) {
                    Text("\(k + 1)").font(.system(size: 30, weight: .black)).frame(width: 34)
                    ImagenRemota(ruta: f.2, icono: f.3 ? "music.mic" : "music.note", redonda: f.3, pixeles: 200)
                        .frame(width: 60, height: 60).clipShape(RoundedRectangle(cornerRadius: f.3 ? 30 : 10))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.0).font(.title3.weight(.heavy)).lineLimit(1)
                        Text(f.1).font(.subheadline).opacity(0.75).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .scaleEffect(k == 0 ? 1.06 : 1, anchor: .leading)
                .modifier(entra(0.3 + Double(filas.count - 1 - k) * 0.35))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Aparece subiendo y enfocándose (con retraso) cada vez que entra una diapositiva.
private struct EntradaHistoria: ViewModifier {
    let visible: Bool
    let retraso: Double
    func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible ? 0 : 30)
            .blur(radius: visible ? 0 : 6)
            .animation(.spring(duration: 0.8).delay(retraso), value: visible)
    }
}

private struct DiscoGirando: View {
    let ruta: String?
    @State private var angulo = 0.0
    var body: some View {
        ImagenRemota(ruta: ruta, icono: "music.note", pixeles: 600)
            .clipShape(Circle())
            .shadow(color: .black.opacity(0.6), radius: 30, y: 16)
            .rotationEffect(.degrees(angulo))
            .onAppear { withAnimation(.linear(duration: 14).repeatForever(autoreverses: false)) { angulo = 360 } }
    }
}

/// Personalidad musical: lealtad (cuánto pesa tu artista n.º 1), variedad y constancia.
private struct Personalidad {
    let codigo: String, nombre: String, frase: String
    let rasgos: [(String, Int)]
    init(_ r: ResumenEscucha) {
        let lealtad = Int(100 * min(1, Double(r.topArtistas.first?.minutos ?? 0) / Double(max(1, r.minutos)) * 2.5))
        let variedad = Int(100 * min(1, Double(r.artistasDistintos) / Double(max(1, r.cancionesDistintas)) * 1.6))
        let dias: Double = r.titulo.contains("semana") ? 7 : r.mes != nil ? 30 : 365
        let constancia = Int(100 * min(1, Double(r.diasActivos) / dias * 1.4))
        let noche = r.momento.contains("noche") || r.momento.contains("madrugada")
        let t: (String, String, String)
        if lealtad >= 70 { t = ("FIEL", "El Fiel", "Cuando algo te gusta, lo escuchas hasta el fondo. Tus artistas saben que estás ahí.") }
        else if variedad >= 70 { t = ("EXPL", "El Explorador", "Siempre buscando el siguiente sonido. Tu música no conoce fronteras.") }
        else if noche { t = ("NOCT", "El Nocturno", "Cuando todos duermen, tu música se enciende.") }
        else if constancia >= 70 { t = ("CONS", "El Constante", "Un día sin música no es un día completo para ti.") }
        else { t = ("ECLE", "El Ecléctico", "Un poco de todo, siempre en el momento justo.") }
        codigo = t.0; nombre = t.1; frase = t.2
        rasgos = [("Lealtad", lealtad), ("Variedad", variedad), ("Constancia", constancia)]
    }
}

/// Formas grandes de colores que flotan, giran y se mezclan detrás de cada diapositiva (al estilo Wrapped).
private struct FormasVivas: View {
    let colores: [Color]
    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            GeometryReader { g in
                let w = g.size.width, h = g.size.height
                ZStack {
                    Ellipse().fill(colores[0])
                        .frame(width: w * 1.3, height: w * 1.15)
                        .rotationEffect(.degrees(t * 9))
                        .offset(x: -w * 0.45 + sin(t * 0.4) * 40, y: -h * 0.38 + cos(t * 0.3) * 50)
                    Ellipse().fill(colores[1])
                        .frame(width: w * 1.1, height: w * 1.25)
                        .rotationEffect(.degrees(-t * 7))
                        .offset(x: w * 0.5 + cos(t * 0.35) * 40, y: h * 0.4 + sin(t * 0.45) * 50)
                    Rectangle().fill(colores[2].opacity(0.55))
                        .frame(width: w * 2.4, height: 64)
                        .rotationEffect(.degrees(-18 + sin(t * 0.6) * 5))
                        .offset(y: h * 0.18 + sin(t * 0.8) * 30)
                    Circle().stroke(colores[2].opacity(0.5), lineWidth: 18)
                        .frame(width: w * 0.6)
                        .scaleEffect(1 + sin(t * 0.9) * 0.08)
                        .offset(x: w * 0.3, y: -h * 0.28)
                }
                .frame(width: w, height: h)
                .blendMode(.screen)
                .blur(radius: 2)
            }
        }
        .opacity(0.85)
        .allowsHitTesting(false)
    }
}

/// Surcos de un vinilo.
private let surcosVinilo = RadialGradient(stops: (0..<40).flatMap { k -> [Gradient.Stop] in
    let p = Double(k) / 40
    return [Gradient.Stop(color: Color(white: 0.07), location: p), Gradient.Stop(color: Color(white: 0.12), location: p + 0.0125)]
}, center: .center, startRadius: 0, endRadius: 140)
