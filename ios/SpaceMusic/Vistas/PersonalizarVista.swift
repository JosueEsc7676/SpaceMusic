import SwiftUI

/// Personalización (Tú → Ajustes → Personalizar todo). Cada opción se guarda en UserDefaults con el prefijo «p.»
/// y la leen sus pantallas. Las de letra, tamaño y animaciones se aplican al momento; las demás, al salir de aquí.
enum P {
    private static var d: UserDefaults { .standard }
    static func si(_ k: String, _ def: Bool = true) -> Bool { d.object(forKey: "p." + k) as? Bool ?? def }
    static func num(_ k: String, _ def: Double) -> Double { d.object(forKey: "p." + k) as? Double ?? def }
    static func txt(_ k: String, _ def: String) -> String { d.string(forKey: "p." + k) ?? def }

    /// Esquinas de las portadas elegidas (nil: las de cada pantalla).
    static var radioPortadas: CGFloat? { (d.object(forKey: "p.radioPortadas") as? Double).map { CGFloat($0) } }
    /// Tamaño de las tarjetas de las filas (pequeño, mediano o grande).
    static func ancho(_ base: CGFloat) -> CGFloat {
        switch txt("tamPortadas", "mediano") { case "pequeno": base * 0.8; case "grande": base * 1.25; default: base }
    }
    static var artistasCuadradas: Bool { txt("artistasForma", "redonda") == "cuadrada" }
    static var cantidad: Int {
        let n = Int(txt("cantidad", "20")) ?? 20
        return txt("inicioVista", "carrusel") == "cuadricula" ? min(n, 9) : n
    }

    static func fuente(_ id: String) -> Font.Design {
        switch id { case "redondeada": .rounded; case "serif": .serif; case "mono": .monospaced; default: .default }
    }
    static func tamTexto(_ id: String) -> DynamicTypeSize {
        switch id { case "xs": .xSmall; case "s": .small; case "l": .large; case "xl": .xLarge; case "xxl": .xxLarge; case "xxxl": .xxxLarge; default: .medium }
    }

    /// Todas las claves (para restablecer y para los estilos rápidos).
    static func borrarTodo() {
        for k in d.dictionaryRepresentation().keys where k.hasPrefix("p.") && k != "p.version" { d.removeObject(forKey: k) }
        for k in ["tema", "acento", "iconosColor", "buscador"] { d.removeObject(forKey: k) }
    }
}

/// Diseños completos (los mismos de la web): cada uno cambia de una vez colores, letra, formas,
/// filas de Inicio, reproductor y detalles de las portadas (`AdornoDiseno`) y los títulos (`titulo()`).
enum Disenos {
    struct Diseno { let id: String; let nombre: String; let detalle: String; let colores: [Color]; let valores: [String: Any] }
    static let todos: [Diseno] = [
        Diseno(id: "clasico", nombre: "Clásico", detalle: "El de siempre", colores: [.black, Color(hex: "#1c1c1e"), Color(hex: "#7cc8ff")], valores: [:]),
        Diseno(id: "minimal", nombre: "Minimal", detalle: "Casi solo texto, sin brillos", colores: [.black, Color(hex: "#0b0b0b"), Color(hex: "#f5f5f7")],
               valores: ["tema": "carbon", "acento": "Perla", "p.brillo": 0.0, "p.radioPortadas": 4.0, "p.npEstilo": "minimal", "p.miniCorazon": false, "p.miniDispositivos": false, "p.burbujas": "gris"]),
        Diseno(id: "cristal", nombre: "Moderno", detalle: "Vidrio y todo redondeado", colores: [Color(hex: "#07040f"), Color(hex: "#241a3a"), Color(hex: "#b4a5ff")],
               valores: ["tema": "aurora", "acento": "Iris", "p.brillo": 40.0, "p.radioPortadas": 18.0, "p.fuente": "redondeada", "p.npEstilo": "inmersivo", "p.inicioVista": "grandes"]),
        Diseno(id: "panel", nombre: "Panel", detalle: "Mucha información junta", colores: [Color(hex: "#121214"), Color(hex: "#222226"), Color(hex: "#5b8cff")],
               valores: ["tema": "grafito", "acento": "Azul", "p.tamPortadas": "pequeno", "p.cantidad": "30", "p.inicioVista": "cuadricula", "p.radioPortadas": 6.0, "p.tamTexto": "s"]),
        Diseno(id: "editorial", nombre: "Revista", detalle: "Títulos enormes con letra clásica", colores: [Color(hex: "#0f0c07"), Color(hex: "#221d14"), Color(hex: "#f4c46a")],
               valores: ["tema": "noche", "acento": "Oro", "p.fuente": "serif", "p.radioPortadas": 0.0, "p.inicioVista": "grandes", "p.npEstilo": "inmersivo", "p.brillo": 0.0]),
        Diseno(id: "retro", nombre: "Retro", detalle: "Vinilos y fotos instantáneas", colores: [Color(hex: "#0f0c07"), Color(hex: "#342c1e"), Color(hex: "#f4c46a")],
               valores: ["tema": "arena", "acento": "Ámbar", "p.fuente": "mono", "p.npEstilo": "vinilo", "p.radioPortadas": 2.0, "p.brillo": 14.0]),
        Diseno(id: "neon", nombre: "Neón", detalle: "Bordes y textos que brillan", colores: [Color(hex: "#050008"), Color(hex: "#22102f"), Color(hex: "#ff4fb4")],
               valores: ["tema": "neon", "acento": "Fucsia", "p.brillo": 45.0, "iconosColor": true, "p.radioPortadas": 12.0, "p.npEstilo": "vinilo"]),
        Diseno(id: "brutal", nombre: "Brutalista", detalle: "Sin curvas y bordes gruesos", colores: [.black, Color(hex: "#161616"), Color(hex: "#b6f06a")],
               valores: ["tema": "carbon", "acento": "Lima", "p.radioPortadas": 0.0, "p.inicioVista": "cuadricula", "p.burbujas": "acento", "p.chatEsquinas": 4.0, "p.brillo": 0.0]),
        Diseno(id: "claro", nombre: "Claro", detalle: "Blanco natural, con tarjetas suaves", colores: [Color(hex: "#f5f5f7"), .white, Color(hex: "#2f7bf0")],
               valores: ["p.modo": "claro", "tema": "noche", "acento": "Azul", "p.brillo": 0.0, "p.radioPortadas": 12.0]),
    ]
    /// Claves de aspecto que vuelven a lo de fábrica al elegir un diseño (lo de Inicio y la barra se respeta).
    static let aspecto = ["tema", "acento", "iconosColor", "p.acentoPersonal", "p.brillo", "p.oled", "p.fuente", "p.tamTexto", "p.radioPortadas", "p.tamPortadas",
                          "p.artistasForma", "p.inicioVista", "p.npEstilo", "p.miniSiguiente", "p.miniCorazon", "p.miniDispositivos", "p.animaciones",
                          "p.burbujas", "p.chatTexto", "p.chatHora", "p.chatEsquinas", "p.cantidad"]
    static func aplicar(_ id: String) {
        guard let d = todos.first(where: { $0.id == id }) else { return }
        let u = UserDefaults.standard
        // El modo claro que puso «Claro» se quita al salir de él; el que elegiste tú se respeta
        if u.string(forKey: "p.diseno") == "claro" { u.removeObject(forKey: "p.modo") }
        aspecto.forEach { u.removeObject(forKey: $0) }
        for (k, v) in d.valores { u.set(v, forKey: k) }
        u.set(id, forKey: "p.diseno")
    }
}

/// Secciones de Inicio: las mismas 16 de la web, con su orden y cuáles se ven.
enum SeccionesInicio {
    static let todas: [(id: String, nombre: String, detalle: String)] = [
        ("destacado", "Tarjetas destacadas", "Lo de arriba, que pasa solo"),
        ("accesos", "Accesos rápidos", "Lo último que sonó, Me gusta y el DJ"),
        ("recientes", "Continúa escuchando", "Más de lo que sonó hace poco"),
        ("paraTi", "Para ti (internet)", "Mix para ti, más de tus artistas y lanzamientos"),
        ("mezclas", "Tus mezclas", "Hecho para ti, Mezcla del día y Aleatorio"),
        ("favoritas", "Lo que más escuchas", "Últimos 30 días"),
        ("dj", "DJ Nova", "La tarjeta del DJ con IA"),
        ("amigos", "Lo que escuchan tus amigos", "Actividad de tus amigos"),
        ("nuevas", "Recién llegadas", "Lo nuevo en el servidor"),
        ("tendencias", "Tendencias de la semana", "Lo más escuchado por todos"),
        ("resumen", "Tu resumen", "Tu semana y tu mes"),
        ("albumes", "Álbumes", "Álbumes de la biblioteca"),
        ("artistas", "Artistas", "Artistas de la biblioteca"),
        ("comunidad", "De la comunidad", "Playlists públicas"),
        ("generos", "Explora por género", "Cuadrícula de géneros"),
        ("experiencias", "Experiencias", "Rutas, Descubrir, Coincidimos y Sin internet"),
    ]
    static var orden: [String] {
        let guardado = (UserDefaults.standard.stringArray(forKey: "p.inicio.orden") ?? []).filter { id in todas.contains { $0.id == id } }
        var l = guardado
        for (i, s) in todas.enumerated() where !l.contains(s.id) { l.insert(s.id, at: min(i, l.count)) }
        return l
    }
    static func guardar(_ l: [String]) { UserDefaults.standard.set(l, forKey: "p.inicio.orden") }
    static var ocultas: Set<String> { Set(UserDefaults.standard.stringArray(forKey: "p.inicio.ocultas") ?? []) }
    static func visible(_ id: String) -> Bool { !ocultas.contains(id) }
    static func mostrar(_ id: String, _ si: Bool) {
        var o = ocultas
        if si { o.remove(id) } else { o.insert(id) }
        UserDefaults.standard.set(Array(o), forKey: "p.inicio.ocultas")
    }
}

/// Lo que ya salió en Inicio: una canción, álbum, artista o mezcla se muestra una sola vez.
final class UsadosInicio {
    private var claves = Set<String>()
    let activo = P.si("sinRepetir", true)
    private static func clavesCancion(_ c: Cancion) -> [String] {
        let artista = c.artista.lowercased().split(separator: ",").first.map(String.init) ?? ""
        return ["c:\(c.id)", "t:\(c.nombre.lowercased())|\(artista.trimmingCharacters(in: .whitespaces))"]
    }
    func marcar(_ c: Cancion) { Self.clavesCancion(c).forEach { claves.insert($0) } }
    func marcar(clave: String) { claves.insert(clave) }
    /// Las que aún no salieron (todas si «Evitar repetidos» está apagado), hasta «Elementos por fila».
    func tomar(_ l: [Cancion], minimo: Int = 3, limite: Int? = nil) -> [Cancion] {
        let nuevas = activo ? l.filter { c in !Self.clavesCancion(c).contains { claves.contains($0) } } : l
        let r = Array(nuevas.prefix(limite ?? P.cantidad))
        if r.count < minimo && activo { return [] }
        r.forEach(marcar)
        return r
    }
    func tomar<T>(_ l: [T], clave: (T) -> String, minimo: Int = 2) -> [T] {
        let nuevas = activo ? l.filter { !claves.contains(clave($0)) } : l
        let r = Array(nuevas.prefix(P.cantidad))
        if r.count < minimo && activo { return [] }
        r.forEach { claves.insert(clave($0)) }
        return r
    }
}

struct PersonalizarVista: View {
    // Tema y color
    @AppStorage("tema") private var tema = "noche"
    @AppStorage("acento") private var acento = Tema.acentoPorDefecto
    @AppStorage("p.acentoPersonal") private var acentoPersonal = "#7cc8ff"
    @AppStorage("iconosColor") private var iconosColor = false
    @AppStorage("p.brillo") private var brillo = 22.0
    @AppStorage("p.oled") private var oled = false
    @AppStorage("p.modo") private var modo = "oscuro"
    // Letra
    @AppStorage("p.fuente") private var fuente = "sistema"
    @AppStorage("p.tamTexto") private var tamTexto = "m"
    // Formas
    @AppStorage("p.radioPortadas") private var radioPortadas = 8.0
    @AppStorage("p.tamPortadas") private var tamPortadas = "mediano"
    @AppStorage("p.artistasForma") private var artistasForma = "redonda"
    // Barra
    @AppStorage("buscador") private var buscador = "barra"
    @AppStorage("p.ocultarMensajes") private var ocultarMensajes = false
    @AppStorage("p.pestanaInicial") private var pestanaInicial = "inicio"
    @AppStorage("p.barraMinimizar") private var barraMinimizar = true
    @AppStorage("p.globos") private var globos = true
    // Inicio
    @AppStorage("p.saludo") private var saludo = "normal"
    @AppStorage("p.saludoTexto") private var saludoTexto = "¿Qué escuchamos hoy?"
    @AppStorage("p.fecha") private var fecha = false
    @AppStorage("p.campana") private var campana = true
    @AppStorage("p.tarjetas") private var tarjetas = true
    @AppStorage("p.tarjetasVel") private var tarjetasVel = "normal"
    @AppStorage("p.accesos") private var accesos = "6"
    @AppStorage("p.cantidad") private var cantidad = "20"
    @AppStorage("p.sinRepetir") private var sinRepetir = true
    @State private var orden = SeccionesInicio.orden
    @State private var ocultas = SeccionesInicio.ocultas
    // Reproductor
    @AppStorage("p.miniSiguiente") private var miniSiguiente = true
    @AppStorage("p.miniCorazon") private var miniCorazon = true
    @AppStorage("p.miniDispositivos") private var miniDispositivos = true
    // Movimiento
    @AppStorage("p.animaciones") private var animaciones = "completas"
    // Mensajes
    @AppStorage("p.burbujas") private var burbujas = "degradado"
    @AppStorage("p.chatTexto") private var chatTexto = 100.0
    @AppStorage("p.chatHora") private var chatHora = true
    @AppStorage("p.chatEsquinas") private var chatEsquinas = 20.0

    @AppStorage("p.diseno") private var diseno = "clasico"
    @AppStorage("p.inicioVista") private var inicioVista = "carrusel"
    @AppStorage("p.npEstilo") private var npEstilo = "clasico"
    @AppStorage("p.version") private var version = 0
    @State private var cambio = false
    @State private var confirmarReset = false
    @Environment(\.dismiss) private var cerrar

    var body: some View {
        Form {
            Section {
                Text("Elige un diseño completo y luego ajústalo como quieras. La letra, el tamaño y las animaciones cambian al momento; lo demás, al salir de esta pantalla.")
                    .font(.footnote).foregroundStyle(Tema.secundario)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(Disenos.todos, id: \.id) { d in
                        Button { Disenos.aplicar(d.id); cambio = true } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                ZStack(alignment: .topLeading) {
                                    RoundedRectangle(cornerRadius: d.id == "brutal" ? 0 : 10).fill(d.colores[0])
                                    VStack(alignment: .leading, spacing: 5) {
                                        Capsule().fill(d.colores[2]).frame(width: 50, height: 6)
                                        HStack(spacing: 5) {
                                            RoundedRectangle(cornerRadius: d.id == "brutal" ? 0 : 4).fill(d.colores[1]).frame(width: 30, height: 30)
                                            RoundedRectangle(cornerRadius: d.id == "brutal" ? 0 : 4).fill(d.colores[1]).frame(width: 30, height: 30)
                                        }
                                    }
                                    .padding(8)
                                }
                                .frame(height: 64)
                                .overlay(RoundedRectangle(cornerRadius: d.id == "brutal" ? 0 : 10).stroke(diseno == d.id ? Tema.celeste : Color.tinta.opacity(0.12), lineWidth: diseno == d.id ? 2.5 : 1))
                                Text(d.nombre).font(.subheadline.weight(.semibold))
                                Text(d.detalle).font(.caption2).foregroundStyle(Tema.secundario).lineLimit(2)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: { Text("Diseño") }

            Section {
                Picker("Modo", selection: $modo) { Text("Oscuro").tag("oscuro"); Text("Claro").tag("claro"); Text("Automático").tag("auto") }
                    .pickerStyle(.segmented)
            } header: { Text("Modo") } footer: { Text("Automático usa el modo claro u oscuro del iPhone. Retro, Neón y Brutalista tienen su propio fondo en Inicio.") }

            Section("Posiciones") {
                Picker("Filas de Inicio", selection: $inicioVista) { Text("Carrusel").tag("carrusel"); Text("Cuadrícula").tag("cuadricula"); Text("Tarjetas grandes").tag("grandes") }
                Picker("Reproductor completo", selection: $npEstilo) { Text("Clásico").tag("clasico"); Text("Vinilo").tag("vinilo"); Text("Minimal").tag("minimal"); Text("Portada de fondo").tag("inmersivo") }
            }

            Section("Tema y color") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                    ForEach(Tema.temas, id: \.id) { t in
                        Button { tema = t.id } label: {
                            VStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 10).fill(t.fondo)
                                    .overlay(alignment: .top) { RoundedRectangle(cornerRadius: 10).fill(RadialGradient(colors: [t.halo.opacity(0.5), .clear], center: .top, startRadius: 0, endRadius: 50)) }
                                    .overlay { RoundedRectangle(cornerRadius: 10).stroke(tema == t.id ? Tema.celeste : Color.tinta.opacity(0.15), lineWidth: tema == t.id ? 2.5 : 1) }
                                    .frame(height: 46)
                                Text(t.nombre).font(.caption2).lineLimit(1)
                            }
                        }.buttonStyle(.plain)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Color de la app")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 10) {
                        ForEach(Tema.acentos, id: \.nombre) { a in
                            Circle().fill(a.color).frame(width: 30, height: 30)
                                .overlay { if acento == a.nombre { Circle().stroke(Color.tinta, lineWidth: 2.5).padding(-4) } }
                                .onTapGesture { acento = a.nombre }
                                .accessibilityLabel(a.nombre)
                        }
                    }
                }
                ColorPicker("Tu propio color", selection: Binding(get: { Color(hex: acentoPersonal) }, set: { acentoPersonal = $0.hex; acento = "Personal" }), supportsOpacity: false)
                Toggle("Iconos de la barra con el color de la app", isOn: $iconosColor)
                VStack(alignment: .leading) {
                    Text("Brillo del tema: \(Int(brillo)) %")
                    Slider(value: $brillo, in: 0...60, step: 2)
                }
                Toggle("Negro puro (pantallas OLED)", isOn: $oled)
            }

            Section("Letra") {
                Picker("Tipo de letra", selection: $fuente) {
                    Text("Del sistema").tag("sistema"); Text("Redondeada").tag("redondeada"); Text("Clásica (serif)").tag("serif"); Text("Máquina (mono)").tag("mono")
                }
                Picker("Tamaño del texto", selection: $tamTexto) {
                    Text("Muy pequeño").tag("xs"); Text("Pequeño").tag("s"); Text("Normal").tag("m"); Text("Grande").tag("l")
                    Text("Más grande").tag("xl"); Text("Enorme").tag("xxl")
                }
            }

            Section("Formas y tamaños") {
                VStack(alignment: .leading) {
                    Text("Esquinas de las portadas: \(Int(radioPortadas)) pt")
                    Slider(value: $radioPortadas, in: 0...30, step: 1)
                }
                Picker("Tamaño de las portadas en las filas", selection: $tamPortadas) {
                    Text("Pequeño").tag("pequeno"); Text("Mediano").tag("mediano"); Text("Grande").tag("grande")
                }
                Picker("Fotos de artistas", selection: $artistasForma) { Text("Redondas").tag("redonda"); Text("Cuadradas").tag("cuadrada") }
            }

            Section("Barra de navegación") {
                Picker("Dónde va el buscador", selection: $buscador) {
                    Text("En la barra").tag("barra"); Text("Siempre separado").tag("separado"); Text("Arriba de la pantalla").tag("arriba")
                }
                Toggle("Ocultar la pestaña Mensajes", isOn: $ocultarMensajes)
                Picker("Pestaña al abrir la app", selection: $pestanaInicial) {
                    Text("Inicio").tag("inicio"); Text("Biblioteca").tag("biblioteca"); Text("Mensajes").tag("mensajes"); Text("Tú").tag("perfil"); Text("Buscar").tag("buscar")
                }
                Toggle("Minimizar la barra al deslizar (iOS 26)", isOn: $barraMinimizar)
                Toggle("Contadores de mensajes y avisos", isOn: $globos)
            }

            Section {
                Picker("Saludo", selection: $saludo) {
                    Text("«Buenas tardes»").tag("normal"); Text("Con tu nombre").tag("nombre"); Text("Tu propio texto").tag("personal"); Text("Solo «Inicio»").tag("no")
                }
                if saludo == "personal" { TextField("Tu saludo", text: $saludoTexto) }
                Toggle("Fecha arriba", isOn: $fecha)
                Toggle("Campana de notificaciones", isOn: $campana)
                Toggle("Tarjetas destacadas que pasan solas", isOn: $tarjetas)
                Picker("Velocidad de las tarjetas", selection: $tarjetasVel) {
                    Text("Lenta").tag("lenta"); Text("Normal").tag("normal"); Text("Rápida").tag("rapida"); Text("No pasan solas").tag("quieta")
                }
                Picker("Accesos rápidos", selection: $accesos) { Text("4").tag("4"); Text("6").tag("6"); Text("8").tag("8") }
                Picker("Elementos por fila", selection: $cantidad) { Text("10").tag("10"); Text("20").tag("20"); Text("30").tag("30") }
                Toggle(isOn: $sinRepetir) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Evitar contenido repetido")
                        Text("Una canción, álbum o artista sale una sola vez").font(.caption).foregroundStyle(Tema.secundario)
                    }
                }
            } header: { Text("Inicio") }

            Section {
                ForEach(orden, id: \.self) { id in
                    let s = SeccionesInicio.todas.first { $0.id == id }
                    Toggle(isOn: Binding(get: { !ocultas.contains(id) }, set: { si in
                        SeccionesInicio.mostrar(id, si); ocultas = SeccionesInicio.ocultas; cambio = true
                    })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s?.nombre ?? id)
                            Text(s?.detalle ?? "").font(.caption).foregroundStyle(Tema.secundario)
                        }
                    }
                }
                .onMove { desde, hasta in orden.move(fromOffsets: desde, toOffset: hasta); SeccionesInicio.guardar(orden); cambio = true }
            } header: { Text("Secciones de Inicio") } footer: { Text("Mantén presionada una sección y arrástrala para cambiar el orden.") }

            Section("Reproductor") {
                Toggle("Mini reproductor: botón Siguiente", isOn: $miniSiguiente)
                Toggle("Mini reproductor: corazón", isOn: $miniCorazon)
                Toggle("Mini reproductor: dispositivos", isOn: $miniDispositivos)
            }

            Section("Movimiento") {
                Picker("Animaciones", selection: $animaciones) { Text("Completas").tag("completas"); Text("Ninguna").tag("ninguna") }
            }

            Section("Mensajes") {
                Picker("Tus burbujas", selection: $burbujas) { Text("Degradado").tag("degradado"); Text("Color de la app").tag("acento"); Text("Gris").tag("gris") }
                VStack(alignment: .leading) {
                    Text("Tamaño del texto: \(Int(chatTexto)) %")
                    Slider(value: $chatTexto, in: 85...130, step: 5)
                }
                VStack(alignment: .leading) {
                    Text("Esquinas de las burbujas: \(Int(chatEsquinas)) pt")
                    Slider(value: $chatEsquinas, in: 4...26, step: 1)
                }
                Toggle("Hora en cada mensaje", isOn: $chatHora)
            }

            Section {
                Button("Restablecer todo", role: .destructive) { confirmarReset = true }
            }
        }
        .navigationTitle("Personalizar")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("¿Restablecer toda la personalización?", isPresented: $confirmarReset, titleVisibility: .visible) {
            Button("Restablecer", role: .destructive) { P.borrarTodo(); orden = SeccionesInicio.orden; ocultas = SeccionesInicio.ocultas; version += 1 }
        }
        .onChange(of: claveCambios) { _, _ in cambio = true }
        // Lo que no cambia al momento se aplica al salir (rehacer toda la app aquí te sacaría de esta pantalla)
        .onDisappear { if cambio { version += 1 } }
    }

    private var claveCambios: String {
        "\(diseno)\(inicioVista)\(npEstilo)\(tema)\(acento)\(acentoPersonal)\(iconosColor)\(brillo)\(oled)\(radioPortadas)\(tamPortadas)\(artistasForma)\(buscador)\(ocultarMensajes)\(barraMinimizar)\(globos)\(miniSiguiente)\(miniCorazon)\(miniDispositivos)\(burbujas)\(chatTexto)\(chatHora)\(chatEsquinas)"
    }

}

extension Color {
    init(hex: String) {
        let n = UInt32(hex.replacingOccurrences(of: "#", with: ""), radix: 16) ?? 0x7cc8ff
        self.init(red: Double((n >> 16) & 255) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
    }
    var hex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02x%02x%02x", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }
}
