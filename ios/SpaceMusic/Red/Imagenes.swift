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
        guard let destino = CacheImagenes.archivoOffline(ruta), !FileManager.default.fileExists(atPath: destino.path),
              var r = try? API.peticion(CacheImagenes.rutaReducida(ruta, pixeles: 640)) else { return }
        r.setValue("image/*", forHTTPHeaderField: "Accept")
        guard let (d, resp) = try? await API.sesionURL.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200, d.count > 500 else { return }
        try? d.write(to: destino, options: .atomic)
    }
    nonisolated func enMemoria(_ ruta: String) -> UIImage? { memoria.object(forKey: clave(ruta) as NSString) }

    func imagen(_ ruta: String) async -> UIImage? {
        let llave = clave(ruta)
        if let i = memoria.object(forKey: llave as NSString) { return i }
        if let t = enCurso[llave] { return await t.value }
        let t = Task<UIImage?, Never> {
            guard var r = try? API.peticion(ruta) else { return nil }
            r.setValue("image/*", forHTTPHeaderField: "Accept")
            r.cachePolicy = .returnCacheDataElseLoad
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
        .task(id: ruta.map { CacheImagenes.rutaReducida($0, pixeles: pixeles) }) {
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
        .task(id: ruta.map { CacheImagenes.rutaReducida($0, pixeles: pixeles) }) {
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
            .clipShape(RoundedRectangle(cornerRadius: radio, style: .continuous))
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
