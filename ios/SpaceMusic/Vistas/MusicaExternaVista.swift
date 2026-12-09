import SwiftUI

/// Administración → YouTube Music: escuchar en streaming cualquier canción de YouTube Music desde el buscador.
/// Usa bibliotecas no oficiales (ytmusicapi y yt-dlp) en el servidor. Solo para administradores.
/// (Antes: Internet Archive, Audius, Jamendo y radios; se quitaron en la 3.33.)
struct MusicaExternaVista: View {
    @State private var datos: ValorAdmin?
    @State private var activo = false
    @State private var soundcloud = false
    @State private var paraTodos = false
    @State private var soloInternet = false
    @State private var descargasCelular = false
    @State private var alcance = "todos"
    @State private var error: String?
    @State private var cargado = false

    var body: some View {
        Form {
            if let error { Section { Text(error).foregroundStyle(Tema.peligro) } }
            Section {
                Toggle("Activar YouTube Music", isOn: $activo).tint(Tema.celeste)
                    .onChange(of: activo) { _, v in if cargado { Task { await guardar(["activo": v, "fuentes": ["youtube": true]]) } } }
            } footer: {
                Text("Búsqueda completa (canciones, artistas, álbumes y playlists) en streaming, sin descargarlas al servidor, y filas «para ti» en el inicio. Tus canciones no cambian.")
            }
            Section {
                Toggle("SoundCloud", isOn: $soundcloud).tint(Tema.celeste)
                    .onChange(of: soundcloud) { _, v in if cargado { Task { await guardar(["fuentes": ["soundcloud": v]]) } } }
            } footer: {
                Text("Remixes, artistas independientes y sesiones completas (no oficial). Las de disquera que solo dan 30 s se ocultan. La primera vez tarda unos segundos en empezar.")
            }
            Section {
                Toggle("Para todas las cuentas", isOn: $paraTodos).tint(Tema.celeste)
                    .onChange(of: paraTodos) { _, v in if cargado { Task { await guardar(["paraTodos": v]) } } }
            } footer: {
                Text("Si está apagado, solo los administradores ven la música de internet.")
            }
            Section {
                Toggle("Solo música de internet", isOn: $soloInternet).tint(Tema.celeste)
                    .onChange(of: soloInternet) { _, v in if cargado { Task { await guardar(["soloInternet": v]) } } }
            } footer: {
                Text("Más rápido: la música del servidor queda oculta en web, Android e iPhone. Búsqueda e inicio solo de internet y tus Me gusta pasan a su versión de internet (se buscan de a poco). Tus archivos no se borran: al apagarlo vuelve todo.")
            }
            Section {
                Toggle("Descargar solo en el celular", isOn: $descargasCelular).tint(Tema.celeste)
                    .onChange(of: descargasCelular) { _, v in if cargado { Task { await guardar(["descargasCelular": v]) } } }
                if descargasCelular {
                    Picker("¿Para quién?", selection: $alcance) {
                        Text("Todas las cuentas").tag("todos")
                        Text("Solo para mí").tag("admin")
                    }
                    .onChange(of: alcance) { _, v in if cargado { Task { await guardar(["descargasCelularAlcance": v]) } } }
                }
            } header: {
                Text("Descargas de canciones de internet")
            } footer: {
                Text(descargasCelular
                     ? "Se descargan solo en el dispositivo: no ocupan espacio en el servidor (sin «＋» ni guardado automático). Las que agregues a una playlist sí se guardan en el servidor." + (alcance == "admin" ? " «Solo para mí»: aplica a las cuentas de administrador; las demás siguen guardando en el servidor." : "")
                     : "Al descargarlas o con «＋» se guardan también en el servidor (carpeta «Internet»).")
            }
            if datos?["youtubeInstalado"].verdadero == false {
                Section { Text("ytmusicapi no está instalado en el servidor.").foregroundStyle(Tema.peligro) }
            }
        }
        .navigationTitle("Música de internet")
        .navigationBarTitleDisplayMode(.inline)
        .task { await cargar() }
    }

    private func cargar() async {
        do {
            let d: ValorAdmin = try await API.get("/api/admin/externo")
            aplicar(d)
        } catch { self.error = error.localizedDescription }
    }

    private func aplicar(_ d: ValorAdmin) {
        datos = d
        cargado = false
        activo = d["activo"].verdadero && d["fuentes"]["youtube"].verdadero
        soundcloud = d["fuentes"]["soundcloud"].verdadero
        paraTodos = d["paraTodos"].verdadero
        soloInternet = d["soloInternet"].verdadero
        descargasCelular = d["descargasCelular"].verdadero
        alcance = d["descargasCelularAlcance"].cadena == "admin" ? "admin" : "todos"
        DispatchQueue.main.async { cargado = true }
    }

    private func guardar(_ cuerpo: [String: Any]) async {
        do {
            let d: ValorAdmin = try await API.enviar("PUT", "/api/admin/externo", cuerpo)
            aplicar(d)
            _ = await BusquedaDirecta.estadoActual(renovar: true)
            Avisos.compartido.mostrar("Guardado")
        } catch { self.error = error.localizedDescription }
    }
}
