import SwiftUI

/// Colores de SpaceMusic (los mismos de la web: fondo negro y aurora lila/celeste/rosa).
extension View {
    /// Fondo del tema elegido detrás de cada pantalla (iOS 18+; en iOS 17 queda el negro de siempre).
    @ViewBuilder
    func fondoTema() -> some View {
        if #available(iOS 18, *), Tema.temaGuardado != "noche" {
            self.containerBackground(for: .navigation) {
                ZStack {
                    Tema.fondo
                    RadialGradient(colors: [Tema.temaActual.halo.opacity(Tema.brillo), .clear], center: .top, startRadius: 0, endRadius: 520)
                }
                .ignoresSafeArea()
            }
        } else {
            self
        }
    }
}

enum Tema {
    /// Fondo del tema elegido (Ajustes → Apariencia → Tema). «Noche» es el negro de siempre.
    static var fondo: Color { P.si("oled", false) ? .black : temaActual.fondo }
    static var elevado: Color { P.si("oled", false) ? Color(white: 0.03) : temaActual.elevado }
    /// Intensidad del brillo de color de arriba (Personalizar → Tema y color).
    static var brillo: Double { P.num("brillo", 22) / 100 }
    /// Los cinco temas (los mismos de la web): fondo, superficie y el brillo de color de arriba.
    struct Estilo { let id: String; let nombre: String; let fondo: Color; let elevado: Color; let halo: Color }
    static let temas: [Estilo] = [
        Estilo(id: "noche", nombre: "Noche", fondo: .black, elevado: Color(red: 0.043, green: 0.043, blue: 0.055), halo: .white),
        Estilo(id: "oceano", nombre: "Océano", fondo: Color(red: 0.012, green: 0.031, blue: 0.059), elevado: Color(red: 0.055, green: 0.102, blue: 0.165), halo: Color(red: 0.25, green: 0.61, blue: 1.0)),
        Estilo(id: "aurora", nombre: "Aurora", fondo: Color(red: 0.027, green: 0.016, blue: 0.059), elevado: Color(red: 0.090, green: 0.067, blue: 0.149), halo: Color(red: 0.63, green: 0.43, blue: 1.0)),
        Estilo(id: "bosque", nombre: "Bosque", fondo: Color(red: 0.012, green: 0.039, blue: 0.024), elevado: Color(red: 0.055, green: 0.114, blue: 0.082), halo: Color(red: 0.24, green: 0.78, blue: 0.51)),
        Estilo(id: "atardecer", nombre: "Atardecer", fondo: Color(red: 0.051, green: 0.020, blue: 0.016), elevado: Color(red: 0.133, green: 0.071, blue: 0.055), halo: Color(red: 1.0, green: 0.50, blue: 0.28)),
        Estilo(id: "grafito", nombre: "Grafito", fondo: Color(hex: "#121214"), elevado: Color(hex: "#222226"), halo: Color(hex: "#c8c8d2")),
        Estilo(id: "vino", nombre: "Vino", fondo: Color(hex: "#0e0307"), elevado: Color(hex: "#221018"), halo: Color(hex: "#e64678")),
        Estilo(id: "medianoche", nombre: "Medianoche", fondo: Color(hex: "#02031a"), elevado: Color(hex: "#0d1030"), halo: Color(hex: "#5a6eff")),
        Estilo(id: "menta", nombre: "Menta", fondo: Color(hex: "#020d0c"), elevado: Color(hex: "#0c1f1d"), halo: Color(hex: "#3ce6c8")),
        Estilo(id: "arena", nombre: "Arena", fondo: Color(hex: "#0f0c07"), elevado: Color(hex: "#221d14"), halo: Color(hex: "#ebbe6e")),
        Estilo(id: "neon", nombre: "Neón", fondo: Color(hex: "#050008"), elevado: Color(hex: "#150a1f"), halo: Color(hex: "#ff28c8")),
        Estilo(id: "carbon", nombre: "Carbón", fondo: .black, elevado: Color(hex: "#0b0b0b"), halo: .white),
    ]
    static var temaGuardado: String { UserDefaults.standard.string(forKey: "tema") ?? "noche" }
    static var temaActual: Estilo { temas.first { $0.id == temaGuardado } ?? temas[0] }
    /// Iconos de la barra de pestañas con el color de la app (en vez de blanco).
    static var iconosColor: Bool { UserDefaults.standard.bool(forKey: "iconosColor") }
    static let tarjeta = Color.white.opacity(0.06)
    static let linea = Color.white.opacity(0.08)
    static let texto = Color(red: 0.98, green: 0.98, blue: 0.98)
    static let secundario = Color.white.opacity(0.6)
    static let lila = Color(red: 0.706, green: 0.647, blue: 1.0)
    /// Nova (el DJ): un solo color de acento, verde agua, sobre superficies oscuras lisas.
    static let nova = Color(red: 0.176, green: 0.831, blue: 0.749)
    static let novaOscuro = Color(red: 0.06, green: 0.18, blue: 0.17)
    static let superficieNova = Color(red: 0.086, green: 0.086, blue: 0.094)
    /// Color de acento elegido en «Color de la app» (los mismos de la web). Por defecto Cielo, el celeste de siempre.
    static var celeste: Color {
        if acentoGuardado == "Personal" { return Color(hex: P.txt("acentoPersonal", "#7cc8ff")) }
        return acentos.first { $0.nombre == acentoGuardado }?.color ?? acentos[2].color
    }
    static let acentoPorDefecto = "Cielo"
    static var acentoGuardado: String { UserDefaults.standard.string(forKey: "acento") ?? acentoPorDefecto }
    static let acentos: [(nombre: String, color: Color)] = [
        ("Perla", Color(red: 0.961, green: 0.961, blue: 0.969)), ("Iris", Color(red: 0.706, green: 0.647, blue: 1.0)),
        ("Cielo", Color(red: 0.486, green: 0.784, blue: 1.0)), ("Rosa", Color(red: 1.0, green: 0.639, blue: 0.784)),
        ("Coral", Color(red: 1.0, green: 0.561, blue: 0.471)), ("Ámbar", Color(red: 0.957, green: 0.769, blue: 0.416)),
        ("Lima", Color(hex: "#b6f06a")), ("Menta", Color(hex: "#5ee6c2")), ("Turquesa", Color(hex: "#3fd3e8")), ("Azul", Color(hex: "#5b8cff")),
        ("Violeta", Color(hex: "#9b6bff")), ("Fucsia", Color(hex: "#ff4fb4")), ("Rojo", Color(hex: "#ff5a5f")), ("Oro", Color(hex: "#e8c25a")),
    ]
    static let rosa = Color(red: 1.0, green: 0.639, blue: 0.784)
    static let peligro = Color(red: 1.0, green: 0.42, blue: 0.42)

    static let aurora = LinearGradient(colors: [lila, celeste, rosa], startPoint: .leading, endPoint: .trailing)

    /// Paleta de géneros de la web (`GENRE_COLORS` en ui.js), en el mismo orden.
    private static let coloresGenero: [UInt32] = [0x6c5ce7, 0x3a7bd5, 0xc2547a, 0xd07a4a, 0x3c9d9b, 0x8e5bd1, 0xb8863b, 0x4d6fd8,
                                                  0xa34fa0, 0x5c8a6a, 0xc96a5b, 0x4b9ec9, 0x7d6bb8, 0xb0596f, 0x5e7fa8, 0x9a7a52]

    /// Mismo color que `genreColor(nombre)` de la web: hash ×31 sobre el nombre sin acentos y en minúsculas.
    /// Devuelve los componentes (0…1) para poder oscurecerlos como el `color-mix` de la web.
    static func colorGenero(_ nombre: String) -> (Double, Double, Double) {
        let normal = nombre.folding(options: .diacriticInsensitive, locale: nil).lowercased()
        var h: UInt32 = 0
        for escalar in normal.unicodeScalars {
            let codigo = escalar.value <= 0xFFFF ? escalar.value : (0xD800 + ((escalar.value - 0x10000) >> 10))
            h = h &* 31 &+ codigo
        }
        let c = coloresGenero[Int(h % UInt32(coloresGenero.count))]
        return (Double((c >> 16) & 0xff) / 255, Double((c >> 8) & 0xff) / 255, Double(c & 0xff) / 255)
    }
}

extension View {
    /// Título de sección.
    func titulo() -> some View {
        // Revista: más grande; Panel: pequeño y en mayúsculas; Minimal: ligero; Neón: con brillo
        let d = P.txt("diseno", "clasico")
        let base: Font = d == "editorial" ? .system(.title, design: .serif).weight(.heavy).italic()
            : d == "panel" ? .system(.footnote, design: .default).weight(.bold)
            : d == "minimal" ? .system(.subheadline).weight(.regular)
            : .system(.title3, design: .rounded).weight(d == "brutal" ? .black : .bold)
        return font(base)
            .textCase(d == "panel" || d == "minimal" || d == "brutal" ? .uppercase : nil)
            .tracking(d == "minimal" ? 2 : 0)
            .foregroundStyle(Tema.texto)
            .shadow(color: d == "neon" ? Tema.celeste.opacity(0.8) : .clear, radius: 8)
    }
}

/// Botón principal blanco, como en la web.
struct BotonPrincipal: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .background(Capsule().fill(Color.white))
            .foregroundStyle(.black)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

struct BotonSecundario: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .modifier(BordeSecundario())
            .foregroundStyle(Tema.texto)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Botón secundario: cápsula de vidrio con Liquid Glass, o con borde en el diseño clásico.
private struct BordeSecundario: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *), Cristal.activo {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content.background(Capsule().strokeBorder(Color.white.opacity(0.25)))
        }
    }
}

/// Pantalla de carga, error o vacío.
struct EstadoVista: View {
    var icono = "music.note"
    let titulo: String
    var texto: String? = nil
    var reintentar: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icono).font(.system(size: 40)).foregroundStyle(Tema.secundario)
            Text(titulo).font(.headline)
            if let texto { Text(texto).font(.subheadline).foregroundStyle(Tema.secundario).multilineTextAlignment(.center) }
            if let reintentar {
                Button("Reintentar", action: reintentar).buttonStyle(BotonSecundario()).padding(.top, 4)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, minHeight: 300)
    }
}

struct Cargando: View {
    var body: some View {
        ProgressView().controlSize(.large).frame(maxWidth: .infinity, minHeight: 300)
    }
}

/// Aviso breve que aparece abajo ("Agregada a favoritos").
@MainActor
@Observable
final class Avisos {
    static let compartido = Avisos()
    private(set) var texto: String?
    /// Botón opcional del aviso (por ejemplo «Deshacer»).
    private(set) var accion: (titulo: String, hacer: () -> Void)?
    private var tarea: Task<Void, Never>?

    func mostrar(_ t: String, accion: (titulo: String, hacer: () -> Void)? = nil) {
        texto = t
        self.accion = accion
        tarea?.cancel()
        let espera: Double = accion == nil ? 2.2 : 6
        tarea = Task {
            try? await Task.sleep(for: .seconds(espera))
            if !Task.isCancelled { texto = nil; self.accion = nil }
        }
    }

    func ejecutarAccion() {
        let a = accion
        texto = nil; accion = nil; tarea?.cancel()
        a?.hacer()
    }

    func error(_ e: Error) {
        if e is CancellationError { return }
        mostrar(e.localizedDescription)
    }
}
