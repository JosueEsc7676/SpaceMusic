import SwiftUI
import UIKit
import ImageIO

/// Descarga y guarda en memoria las portadas y fotos.
actor CacheImagenes {
    static let compartida = CacheImagenes()

    nonisolated(unsafe) private let memoria = NSCache<NSString, UIImage>()
    private var enCurso: [String: Task<UIImage?, Never>] = [:]

    init() { memoria.countLimit = 400; memoria.totalCostLimit = 64 * 1024 * 1024 }

    /// El servidor ya ofrece miniaturas: evita descargar el original en cada fila.
    nonisolated static func rutaReducida(_ ruta: String, pixeles: Int) -> String {
        guard ruta.hasPrefix("/api/portada/db/"), var partes = URLComponents(string: ruta) else { return ruta }
        var parametros = partes.queryItems ?? []
        parametros.removeAll { $0.name == "s" }
        parametros.append(URLQueryItem(name: "s", value: String(pixeles)))
        partes.queryItems = parametros
        return partes.string ?? ruta
    }

    nonisolated private func clave(_ ruta: String) -> String { Sesion.compartida.servidor + "|" + ruta }

    /// Portada guardada en el iPhone para las canciones descargadas (se ve sin internet). La clave es la ruta sin el tamaño.
    nonisolated static func archivoOffline(_ ruta: String) -> URL? {
        var base = ruta
        if var p = URLComponents(string: ruta) { p.queryItems = (p.queryItems ?? []).filter { $0.name != "s" }; if p.queryItems?.isEmpty == true { p.queryItems = nil }; base = p.string ?? ruta }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PortadasDescargadas", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(CopiaLocal.huella(base) + ".jpg")
    }

    /// Guarda la portada (640 px) de una canción descargada.
    func guardarOffline(_ ruta: String) async {
        if PortadaMusical.cancion(ruta) != nil {
            if let img = await imagen(ruta), let destino = CacheImagenes.archivoOffline(ruta) {
                try? img.jpegData(compressionQuality: 0.94)?.write(to: destino, options: .atomic)
            }
            return
        }
        guard let destino = CacheImagenes.archivoOffline(ruta), !FileManager.default.fileExists(atPath: destino.path),
              var r = try? API.peticion(CacheImagenes.rutaReducida(ruta, pixeles: 640)) else { return }
        r.setValue("image/*", forHTTPHeaderField: "Accept")
        guard let (d, resp) = try? await API.sesionURL.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200, d.count > 500 else { return }
        try? d.write(to: destino, options: .atomic)
    }
    nonisolated func enMemoria(_ ruta: String) -> UIImage? { PortadaMusical.cancion(ruta) != nil ? nil : memoria.object(forKey: clave(ruta) as NSString) }

    private var escrituras = 0
    private func miniatura(_ ruta: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ArteInicio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(CopiaLocal.huella(clave(Self.rutaReducida(ruta, pixeles: 640))) + ".jpg")
    }

    private func recordar(_ imagen: UIImage, en f: URL) {
        if FileManager.default.fileExists(atPath: f.path) { return }
        try? imagen.jpegData(compressionQuality: 0.82)?.write(to: f, options: .atomic)
        escrituras += 1
        if escrituras == 1 || escrituras % 100 == 0 {
            let dir = f.deletingLastPathComponent()
            Task.detached(priority: .background) {
                guard let archivos = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles), archivos.count > 900 else { return }
                let orden = archivos.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast) }
                for (url, _) in orden.sorted(by: { $0.1 > $1.1 }).dropFirst(900) where url.pathExtension == "jpg" { try? FileManager.default.removeItem(at: url) }
            }
        }
    }

    func imagen(_ ruta: String) async -> UIImage? {
        let f = miniatura(ruta)
        let local = await MainActor.run { SinServidor.compartido.activo || !Conexion.compartida.disponible }
        if local, let img = UIImage(contentsOfFile: f.path) { return img }
        if local, let url = Self.archivoOffline(ruta), let img = UIImage(contentsOfFile: url.path) { return img }
        if !(local && ruta.hasPrefix("/")), let img = await original(ruta) {
            recordar(img, en: f)
            return img
        }
        if let img = UIImage(contentsOfFile: f.path) { return img }
        if ruta.hasPrefix("/"), let alternativa = await PortadaMusical.compartida.alternativa(ruta),
           let img = await descargar(alternativa) { recordar(img, en: f); return img }
        if PortadaMusical.esMiniatura(ruta), let img = await descargar(ruta) { recordar(img, en: f); return img }
        return nil
    }

    private func original(_ ruta: String) async -> UIImage? {
        if let c = PortadaMusical.cancion(ruta) {
            if let oficial = await PortadaMusical.compartida.resolver(c) {
                if let img = await descargar(oficial) { return img }
            }
            if let f = Self.archivoOffline(ruta), let img = UIImage(contentsOfFile: f.path) { return img }
            guard await MainActor.run(body: { SinServidor.compartido.activo }) else { return nil }
            return await descargar(ruta)
        }
        return await descargar(ruta)
    }

    private func descargar(_ ruta: String) async -> UIImage? {
        let llave = clave(ruta)
        if let i = memoria.object(forKey: llave as NSString) { return i }
        if let t = enCurso[llave] { return await t.value }
        let t = Task<UIImage?, Never> {
            guard var r = try? API.peticion(ruta) else { return nil }
            r.setValue("image/*", forHTTPHeaderField: "Accept")
            r.cachePolicy = .returnCacheDataElseLoad
            if ruta.hasPrefix("/") { r.timeoutInterval = 5 }
            // Sin internet (o si falla): la portada guardada con la descarga
            var datos: Data?
            if let (d, resp) = try? await API.sesionURL.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 { datos = d }
            else if let f = CacheImagenes.archivoOffline(ruta) { datos = try? Data(contentsOf: f) }
            guard let d = datos,
                  let fuente = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let miniatura = CGImageSourceCreateThumbnailAtIndex(fuente, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 900
                  ] as CFDictionary) else { return nil }
            return UIImage(cgImage: miniatura)
        }
        enCurso[llave] = t
        let img = await t.value
        enCurso[llave] = nil
        if let img { memoria.setObject(img, forKey: llave as NSString, cost: Int(img.size.width * img.size.height * 4)) }
        return img
    }

    /// Reduce imágenes enormes (máximo 900 px) para ahorrar memoria.
    private static func tamano(_ s: CGSize) -> CGSize {
        let m = max(s.width, s.height)
        guard m > 900 else { return s }
        let f = 900 / m
        return CGSize(width: s.width * f, height: s.height * f)
    }
}

/// Imagen del servidor con un fondo mientras carga.
struct ImagenRemota: View {
    let ruta: String?
    var icono = "music.note"
    var redonda = false
    var pixeles = 640
    var posicionVertical: CGFloat = 0.5

    @State private var imagen: UIImage?

    var body: some View {
        GeometryReader { espacio in
          ZStack {
            if let imagen {
                let escala = max(espacio.size.width / max(imagen.size.width, 1), espacio.size.height / max(imagen.size.height, 1))
                Image(uiImage: imagen).resizable().scaledToFill()
                    .frame(width: espacio.size.width, height: espacio.size.height)
                    .offset(y: (espacio.size.height - imagen.size.height * escala) * (min(max(posicionVertical, 0), 1) - 0.5))
            } else {
                LinearGradient(colors: [Color(white: 0.16), Color(white: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: icono).font(.title2).foregroundStyle(.white.opacity(0.35))
            }
        }
          .frame(width: espacio.size.width, height: espacio.size.height)
          .clipped()
        }
        .clipShape(redonda ? AnyShape(Circle()) : AnyShape(Rectangle()))
        .task(id: ruta.map { CacheImagenes.rutaReducida($0, pixeles: pixeles) + (SinServidor.compartido.activo ? "|local" : "") }) {
            guard let ruta, !ruta.isEmpty else { imagen = nil; return }
            let reducida = CacheImagenes.rutaReducida(ruta, pixeles: pixeles)
            if let i = CacheImagenes.compartida.enMemoria(reducida) { imagen = i; return }
            imagen = nil
            let nueva = await CacheImagenes.compartida.imagen(reducida)
            guard !Task.isCancelled else { return }
            imagen = nueva
        }
    }
}

/// La portada de lo que suena: al cambiar de canción la nueva aparece sobre la anterior, sin golpe ni hueco gris.
/// Si las canciones se están mezclando, el cambio es más lento, como la propia mezcla.
struct ImagenSuave: View {
    let ruta: String?
    var pixeles = 640
    @State private var imagen: UIImage?
    @State private var anterior: UIImage?
    @State private var nivel = 1.0
    @State private var vuelta = 0

    /// Segundos del fundido en este momento.
    @MainActor static var duracion: Double { Reproductor.compartido.cambioMezclado ? 2.8 : 0.55 }

    var body: some View {
        GeometryReader { g in
            ZStack {
                if imagen == nil {
                    LinearGradient(colors: [Color(white: 0.16), Color(white: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.title2).foregroundStyle(.white.opacity(0.35))
                }
                if let anterior { capa(anterior, g.size).opacity(imagen == nil ? 1 - nivel : 1) }
                if let imagen { capa(imagen, g.size).opacity(nivel) }
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
        .task(id: ruta.map { CacheImagenes.rutaReducida($0, pixeles: pixeles) + (SinServidor.compartido.activo ? "|local" : "") }) {
            var nueva: UIImage?
            if let ruta, !ruta.isEmpty {
                let r = CacheImagenes.rutaReducida(ruta, pixeles: pixeles)
                if let i = CacheImagenes.compartida.enMemoria(r) { nueva = i } else { nueva = await CacheImagenes.compartida.imagen(r) }
            }
            guard !Task.isCancelled, nueva !== imagen else { return }
            cambiar(nueva)
        }
    }

    private func capa(_ i: UIImage, _ t: CGSize) -> some View {
        Image(uiImage: i).resizable().scaledToFill().frame(width: t.width, height: t.height)
    }

    private func cambiar(_ nueva: UIImage?) {
        guard let previa = imagen else { imagen = nueva; nivel = 1; return }
        anterior = previa
        imagen = nueva
        nivel = 0
        vuelta += 1
        let k = vuelta
        withAnimation(.easeInOut(duration: Self.duracion)) { nivel = 1 } completion: { if k == vuelta { anterior = nil } }
    }
}

/// Portada cuadrada de la canción que suena, con el cambio suave.
struct PortadaSuave: View {
    let ruta: String?
    let tamano: CGFloat
    var radio: CGFloat = 8
    var body: some View {
        ImagenSuave(ruta: ruta, pixeles: tamano <= 60 ? 160 : 640)
            .frame(width: tamano, height: tamano)
            .clipShape(RoundedRectangle(cornerRadius: radio, style: .continuous))
    }
}

/// Portada cuadrada con esquinas redondeadas.
struct Portada: View {
    let ruta: String?
    var tamano: CGFloat? = nil
    var radio: CGFloat = 8
    var icono = "music.note"

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { ImagenRemota(ruta: ruta, icono: icono, pixeles: (tamano ?? 300) <= 60 ? 160 : 640) }
            .frame(width: tamano, height: tamano)
            // Personalizar → Esquinas de las portadas (las que van sin esquinas se quedan así)
            .clipShape(RoundedRectangle(cornerRadius: radio == 0 ? 0 : (P.radioPortadas ?? radio), style: .continuous))
            .modifier(AdornoDiseno(activo: (tamano ?? 300) > 60))
    }
}

/// Mosaico de hasta 4 portadas (playlists y mixes sin imagen propia).
struct Mosaico: View {
    let rutas: [String]
    var radio: CGFloat = 8

    var body: some View {
        GeometryReader { g in
            let lado = g.size.width / 2
            if rutas.count >= 4 {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ImagenRemota(ruta: rutas[0]).frame(width: lado, height: lado)
                        ImagenRemota(ruta: rutas[1]).frame(width: lado, height: lado)
                    }
                    HStack(spacing: 0) {
                        ImagenRemota(ruta: rutas[2]).frame(width: lado, height: lado)
                        ImagenRemota(ruta: rutas[3]).frame(width: lado, height: lado)
                    }
                }
            } else {
                ImagenRemota(ruta: rutas.first, icono: "music.note.list").frame(width: g.size.width, height: g.size.width)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: radio, style: .continuous))
    }
}

/// Foto de perfil redonda con la inicial si no hay foto.
struct Avatar: View {
    let ruta: String?
    let nombre: String
    var tamano: CGFloat = 40

    var body: some View {
        ZStack {
            if let ruta, !ruta.isEmpty {
                ImagenRemota(ruta: ruta, icono: "person.fill", redonda: true)
            } else {
                Circle().fill(LinearGradient(colors: [Tema.lila, Tema.celeste], startPoint: .topLeading, endPoint: .bottomTrailing))
                Text(String(nombre.prefix(1)).uppercased())
                    .font(.system(size: tamano * 0.42, weight: .bold, design: .rounded))
                    .foregroundStyle(.black.opacity(0.75))
            }
        }
        .frame(width: tamano, height: tamano)
        .clipShape(Circle())
    }
}


/// La miniatura original sigue en la canción para el modo sin servidor.
actor PortadaMusical {
    static let compartida = PortadaMusical()
    private final class Registro: NSObject {
        let pista: Cancion
        init(_ pista: Cancion) { self.pista = pista }
    }
    private nonisolated(unsafe) static let registros: NSCache<NSString, Registro> = {
        let cache = NSCache<NSString, Registro>()
        cache.countLimit = 12000
        return cache
    }()
    nonisolated static func esMiniatura(_ ruta: String) -> Bool {
        guard let host = URL(string: ruta)?.host?.lowercased() else { return false }
        return host.hasSuffix(".googleusercontent.com") || host.hasSuffix(".ytimg.com") || host.hasSuffix(".ggpht.com")
    }
    nonisolated static func registrar(_ c: Cancion, ruta: String) {
        registros.setObject(Registro(c), forKey: ruta as NSString)
    }
    nonisolated static func cancion(_ ruta: String) -> Cancion? {
        registros.object(forKey: ruta as NSString)?.pista
    }

    private nonisolated(unsafe) static let referencias: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 6000
        return cache
    }()
    nonisolated static func sugerir(_ ruta: String?, _ texto: String, artista: Bool = false, secundaria: Bool = false) {
        guard let ruta, ruta.hasPrefix("/"), !texto.isEmpty else { return }
        let k = CacheImagenes.rutaReducida(ruta, pixeles: 640) as NSString
        if secundaria && referencias.object(forKey: k) != nil { return }
        referencias.setObject(((artista ? "a" : "c") + texto) as NSString, forKey: k)
    }
    private var solicitudesArte = 0
    func alternativa(_ ruta: String) async -> String? {
        let k = CacheImagenes.rutaReducida(ruta, pixeles: 640) as NSString
        guard let ref = Self.referencias.object(forKey: k) as String? else { return nil }
        while solicitudesArte >= 3 {
            if Task.isCancelled { return nil }
            try? await Task.sleep(for: .milliseconds(120))
        }
        solicitudesArte += 1
        defer { solicitudesArte -= 1 }
        let texto = String(ref.dropFirst())
        if ref.first == "a" {
            let opciones = await BusquedaDirecta.coleccionesDe(texto, "artistas")
            return opciones.first { CoincidenciaMusical.normal($0.nombre) == CoincidenciaMusical.normal(texto) }?.imagen
        }
        guard let pagina = try? await BusquedaDirecta.buscar(texto) else { return nil }
        return pagina.canciones.first?["portada"] as? String
    }

    private var consultas: [Int: Task<String?, Never>] = [:]
    private var faltan: [Int: Date] = [:]
    private var activas = 0
    private struct Apple: Decodable {
        struct Pista: Decodable {
            let trackName: String?
            let artistName: String?
            let artworkUrl100: String?
            let collectionName: String?
            let trackTimeMillis: Double?
        }
        let results: [Pista]
    }
    private struct Deezer: Decodable {
        struct Pista: Decodable {
            struct Autor: Decodable { let name: String }
            struct Disco: Decodable { let cover_xl: String? }
            let title: String
            let artist: Autor
            let album: Disco
            let duration: Double?
        }
        let data: [Pista]
    }

    func resolver(_ c: Cancion) async -> String? {
        let archivo = CopiaLocal.archivo("arte-oficial-v1-\(c.id)")
        if let d = CopiaLocal.leer(archivo), let ruta = String(data: d, encoding: .utf8), ruta.hasPrefix("https://") { return ruta }
        if await MainActor.run(body: { SinServidor.compartido.activo }) { return nil }
        if let t = consultas[c.id] { return await t.value }
        if let fecha = faltan[c.id], fecha > Date() { return nil }
        let t = Task { await self.consultar(c) }
        consultas[c.id] = t
        let ruta = await t.value
        consultas[c.id] = nil
        if let ruta { CopiaLocal.guardar(Data(ruta.utf8), en: archivo) }
        else { faltan[c.id] = Date().addingTimeInterval(60) }
        return ruta
    }

    private func consultar(_ c: Cancion) async -> String? {
        while activas >= 3 {
            if Task.isCancelled { return nil }
            try? await Task.sleep(for: .milliseconds(100))
        }
        activas += 1
        defer { activas -= 1 }
        let q = CoincidenciaMusical.artista(c.artista) + " " + CoincidenciaMusical.titulo(c.nombre)
        if let a: Apple = await pedir("https://itunes.apple.com/search?entity=song&media=music&limit=12", "term", q) {
            var primera: String?
            for p in a.results {
                guard let url = p.artworkUrl100, url.hasPrefix("https://"),
                      CoincidenciaMusical.coincide(c, p.trackName ?? "", p.artistName ?? "", p.trackTimeMillis.map { $0 / 1000 }) else { continue }
                let hd = url.replacingOccurrences(of: "100x100bb", with: "1000x1000bb")
                if CoincidenciaMusical.normal(p.collectionName ?? "") == CoincidenciaMusical.normal(c.album) { return hd }
                if primera == nil { primera = hd }
            }
            if let primera { return primera }
        }
        if let d: Deezer = await pedir("https://api.deezer.com/search?limit=10", "q", q) {
            for p in d.data where CoincidenciaMusical.coincide(c, p.title, p.artist.name, p.duration) {
                if let url = p.album.cover_xl, url.hasPrefix("https://") { return url }
            }
        }
        return nil
    }

    private func pedir<T: Decodable>(_ base: String, _ parametro: String, _ valor: String) async -> T? {
        guard var u = URLComponents(string: base) else { return nil }
        u.queryItems = (u.queryItems ?? []) + [URLQueryItem(name: parametro, value: valor)]
        guard let url = u.url, let (d, r) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 5)),
              (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }
}


/// Detalles de las portadas según el diseño (Personalizar → Diseño): brillo en Neón, borde y sombra dura en
/// Brutalista y marco de foto instantánea en Retro. Las portadas pequeñas (listas) se quedan como están.
struct AdornoDiseno: ViewModifier {
    let activo: Bool
    func body(content: Content) -> some View {
        switch activo ? P.txt("diseno", "clasico") : "" {
        case "neon":
            content.shadow(color: Tema.celeste.opacity(0.55), radius: 12)
                .overlay(RoundedRectangle(cornerRadius: P.radioPortadas ?? 8, style: .continuous).stroke(Tema.celeste.opacity(0.7), lineWidth: 1))
        case "brutal":
            content.overlay(Rectangle().stroke(Color.white, lineWidth: 3))
                .background(Rectangle().fill(Tema.celeste).offset(x: 5, y: 5))
        case "retro":
            content.padding(5).padding(.bottom, 12).background(Color(red: 0.94, green: 0.89, blue: 0.78))
                .shadow(color: .black.opacity(0.45), radius: 6, y: 4)
        default:
            content
        }
    }
}
