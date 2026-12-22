#if targetEnvironment(simulator)
import SwiftUI

/// Capturas automáticas de cada pantalla (solo en el simulador; esto no existe en la app del iPhone).
/// `.github/workflows/capturas.yml` abre la app con estas variables de entorno contra `CI/demo/servidor_demo.py`:
/// SM_SERVIDOR, SM_TOKEN y SM_USUARIO (sesión de mentira), SM_DISENO, SM_MODO, SM_RUTA, SM_DESPLAZAR y SM_CANCION.
enum Capturas {
    private static let e = ProcessInfo.processInfo.environment
    static var sesion: (servidor: String, token: String, usuario: Data)? {
        guard let s = e["SM_SERVIDOR"], let t = e["SM_TOKEN"], let u = e["SM_USUARIO"] else { return nil }
        return (s, t, Data(u.utf8))
    }

    /// Antes de crear la app: el diseño y el modo.
    static func preparar() {
        guard sesion != nil else { return }
        P.borrarTodo()
        UserDefaults.standard.removeObject(forKey: "p.version")
        if let d = e["SM_DISENO"], !d.isEmpty { Disenos.aplicar(d) }
        if let m = e["SM_MODO"], !m.isEmpty { UserDefaults.standard.set(m, forKey: "p.modo") }
        // Lo que «sonaba» la última vez, para ver también el mini reproductor
        if let c = e["SM_CANCION"], !c.isEmpty { UserDefaults.standard.set(Data(c.utf8), forKey: "reproductor.ultima") }
    }

    /// Ya abierta: va a la pantalla pedida y baja lo que se pida.
    @MainActor
    static func colocar() async {
        guard sesion != nil else { return }
        try? await Task.sleep(for: .milliseconds(700))
        switch e["SM_RUTA"] ?? "" {
        case "", "inicio": break
        case "reproductor": Navegacion.compartida.reproductorAbierto = true
        case "buscar": Navegacion.compartida.pestana = .buscar
        case let ruta: Navegacion.compartida.abrir(ruta: "#/" + ruta)
        }
        // Avisa a capturas.py de que la pantalla ya está puesta (un Mac lento tarda mucho más en abrir la app)
        defer { try? Data().write(to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("listo")) }
        guard let n = Double(e["SM_DESPLAZAR"] ?? ""), n > 0 else { return }
        try? await Task.sleep(for: .milliseconds(3000))
        let ventana = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        if let s = ventana.flatMap({ mayor(en: $0) }) {
            s.setContentOffset(CGPoint(x: 0, y: min(CGFloat(n), max(0, s.contentSize.height - s.bounds.height + s.adjustedContentInset.bottom))), animated: false)
        }
    }

    /// La lista vertical más alta que se ve.
    @MainActor
    private static func mayor(en v: UIView) -> UIScrollView? {
        var mejor: UIScrollView?
        func buscar(_ v: UIView) {
            if let s = v as? UIScrollView, s.contentSize.height > s.bounds.height, s.bounds.height > 300, s.window != nil,
               s.contentSize.height > (mejor?.contentSize.height ?? 0) { mejor = s }
            v.subviews.forEach(buscar)
        }
        buscar(v)
        return mejor
    }
}
#endif
