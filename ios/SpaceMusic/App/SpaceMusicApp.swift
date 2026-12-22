import SwiftUI
import UserNotifications

@main
struct SpaceMusicApp: App {
    @UIApplicationDelegateAdaptor(Delegado.self) private var delegado
    @Environment(\.scenePhase) private var fase
    @AppStorage("acento") private var acento = Tema.acentoPorDefecto
    @AppStorage("tema") private var tema = "noche"
    @AppStorage("iconosColor") private var iconosColor = false
    @AppStorage("buscador") private var buscador = "barra"
    /// Personalizar: al salir de esa pantalla sube la versión y la app se redibuja con lo elegido.
    @AppStorage("p.version") private var pVersion = 0
    @AppStorage("p.modo") private var modo = "oscuro"
    @AppStorage("p.fuente") private var fuente = "sistema"
    @AppStorage("p.tamTexto") private var tamTexto = "m"
    @AppStorage("p.animaciones") private var animaciones = "completas"
    /// Animación del logo al abrir la app (solo al arrancar, no al volver de segundo plano).
    @State private var bienvenida = true

    #if targetEnvironment(simulator)
    init() { Capturas.preparar() }
    #endif

    var body: some Scene {
        WindowGroup {
            ZStack {
                // Fondo del tema con su brillo de color arriba
                Tema.fondo.ignoresSafeArea()
                if tema != "noche" {
                    RadialGradient(colors: [Tema.temaActual.halo.opacity(Tema.brillo), .clear], center: .top, startRadius: 0, endRadius: 520)
                        .ignoresSafeArea().allowsHitTesting(false)
                }
                Raiz()
                    #if targetEnvironment(simulator)
                    .task { await Capturas.colocar(); bienvenida = false }
                    #endif
                    .tint(Tema.celeste)
                    // Al cambiar el color, el tema o el buscador se redibuja todo con lo nuevo.
                    .id("\(acento)|\(tema)|\(iconosColor)|\(buscador)|\(pVersion)")
                    .fontDesign(P.fuente(fuente))
                    .dynamicTypeSize(P.tamTexto(tamTexto))
                    .transaction { if animaciones == "ninguna" { $0.disablesAnimations = true; $0.animation = nil } }
                if bienvenida {
                    Bienvenida { bienvenida = false }
                        .zIndex(1)
                }
            }
            .preferredColorScheme(modo == "claro" ? .light : modo == "auto" ? nil : .dark)
        }
        .onChange(of: fase) { _, nueva in
            if nueva != .active { Reproductor.compartido.guardarEstado() }
            Eventos.compartido.appActiva = nueva == .active
            if nueva == .background { SegundoPlano.programar() }
            if nueva == .active {
                Task.detached(priority: .userInitiated) { await API.calentar() }
                Despertador.compartido.vigilar()
                Task { await Actualizaciones.compartida.revisar(avisar: false) }
                Eventos.compartido.conectar()
                // El control de otros dispositivos: la conexión pudo morir con el iPhone bloqueado
                ControlRemoto.compartido.despertar()
                // Partes de canciones marcadas (pudieron cambiar en otro dispositivo)
                Task { await Fragmentos.compartidos.cargar() }
                Task { await Eventos.compartido.actualizarResumen() }
                Task { await Biblioteca.compartida.renovarSesionSiHaceFalta() }
                // En casa (solo administradores): conexión directa al servidor por la Wi-Fi
                Task { await Casa.revisar() }
            } else if nueva == .background, !Reproductor.compartido.sonando {
                // Sin música, iOS suspende la app: se cierra la conexión en vivo
                Eventos.compartido.desconectar()
            }
        }
    }
}

/// Abre la pantalla correcta al tocar una notificación.
final class Delegado: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        SegundoPlano.registrar()
        // Barra de pestañas siempre con fondo: en pantallas como los álbumes iOS la dejaba transparente
        // (apariencia «al borde del desplazamiento») y los íconos quedaban encima de la lista.
        if !Cristal.activo {
            let barra = UITabBarAppearance()
            barra.configureWithDefaultBackground()
            barra.backgroundEffect = UIBlurEffect(style: .systemChromeMaterial)
            barra.backgroundColor = UIColor { $0.userInterfaceStyle == .light ? UIColor.white.withAlphaComponent(0.7) : UIColor.black.withAlphaComponent(0.55) }
            UITabBar.appearance().standardAppearance = barra
            UITabBar.appearance().scrollEdgeAppearance = barra
        }
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let ruta = response.notification.request.content.userInfo["ruta"] as? String
        Task { @MainActor in
            if let ruta { Navegacion.compartida.abrir(ruta: ruta) }
            completionHandler()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

/// Muestra la entrada o la app según haya sesión.
struct Raiz: View {
    @State private var sesion = Sesion.compartida

    var body: some View {
        Group {
            if sesion.conectado {
                Principal()
                    .transition(.opacity)
            } else {
                Entrada().siempreOscuro().background(Color.black.ignoresSafeArea())
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: sesion.conectado)
        .background(Tema.fondo.ignoresSafeArea())
    }
}
