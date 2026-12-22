import PhotosUI
import SwiftUI

/// Lista de conversaciones. Solo se puede escribir a amigos (se siguen los dos).
struct MensajesVista: View {
    @State private var conversaciones: [Conversacion]?
    @State private var amigos: [PerfilMini] = []
    @State private var error: String?
    @State private var nuevo = false
    @State private var eventos = Eventos.compartido

    var body: some View {
        List {
            Section { AccesosSocialesMensajes().listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 12, trailing: 12)).listRowSeparator(.hidden) }
            if let conversaciones {
                if conversaciones.isEmpty {
                    EstadoVista(icono: "bubble.left.and.bubble.right", titulo: "Sin mensajes",
                                texto: "Cuando tú y otra persona se sigan, podrán escribirse y compartir canciones.")
                        .listRowSeparator(.hidden)
                }
                ForEach(conversaciones) { c in
                    NavigationLink(value: Destino.chat(c.usuario.username)) { fila(c) }
                }
            } else if let error {
                EstadoVista(icono: "wifi.exclamationmark", titulo: "No se pudo cargar", texto: error) { Task { await cargar() } }
            } else {
                Cargando().listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .navigationTitle("Mensajes")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { nuevo = true } label: { Image(systemName: "square.and.pencil") }
            }
        }
        .refreshable { await cargar() }
        .task { await cargar() }
        .onChange(of: eventos.ultimoMensaje?.mensaje.id) { _, _ in Task { await cargar() } }
        .sheet(isPresented: $nuevo) { nuevoMensaje }
    }

    private func fila(_ c: Conversacion) -> some View {
        HStack(spacing: 12) {
            Avatar(ruta: c.usuario.fotoPerfil, nombre: c.usuario.nombre, tamano: 52)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(c.usuario.nombre).font(.body.weight(c.noLeidos > 0 ? .bold : .medium)).lineLimit(1)
                    Spacer()
                    Text(Formato.hace(c.ultimo?.fecha)).font(.caption).foregroundStyle(Tema.secundario)
                }
                HStack {
                    Text(resumen(c.ultimo)).font(.subheadline)
                        .foregroundStyle(c.noLeidos > 0 ? Tema.texto : Tema.secundario).lineLimit(1)
                    Spacer()
                    if c.noLeidos > 0 {
                        Text("\(c.noLeidos)").font(.caption2.weight(.bold)).foregroundStyle(.black)
                            .padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(Tema.celeste))
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func resumen(_ m: Mensaje?) -> String {
        guard let m else { return "" }
        let prefijo = m.mio ? "Tú: " : ""
        if let c = m.cancion { return prefijo + "🎵 \(c.nombre)" }
        return prefijo + m.texto
    }

    private func cargar() async {
        do {
            let c: [Conversacion] = try await API.get("/api/mensajes", tiempo: 20)
            conversaciones = c
            error = nil
            await eventos.actualizarResumen()
        } catch is CancellationError {
        } catch {
            if conversaciones == nil { self.error = error.localizedDescription }
        }
    }

    private var nuevoMensaje: some View {
        NavigationStack {
            List {
                if amigos.isEmpty {
                    Text("Para escribir a alguien tienen que seguirse los dos.").foregroundStyle(Tema.secundario)
                }
                ForEach(amigos) { a in
                    Button {
                        nuevo = false
                        Navegacion.compartida.ir(.chat(a.username))
                    } label: {
                        HStack(spacing: 12) {
                            Avatar(ruta: a.fotoPerfil, nombre: a.nombre, tamano: 40)
                            Text(a.nombre).foregroundStyle(Tema.texto)
                        }
                    }
                }
            }
            .navigationTitle("Nuevo mensaje")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { nuevo = false } } }
            .task { amigos = (try? await API.get("/api/mensajes/amigos")) ?? [] }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Conversación con una persona, en tiempo real.
struct ChatVista: View {
    let username: String
    @State private var chat: Chat?
    @State private var mensajes: [Mensaje] = []
    @State private var texto = ""
    @State private var error: String?
    @State private var enviando = false
    @State private var cargandoMas = false
    @State private var creandoSyncPlay = false
    @State private var eventos = Eventos.compartido
    @FocusState private var escribiendo: Bool
    @State private var eligiendoFoto = false
    @State private var foto: PhotosPickerItem?
    @State private var grabadora = GrabadoraVoz()
    /// Nota de voz grabada que todavía no se envía (se puede escuchar, descartar o enviar).
    @State private var vozPendiente: (datos: Data, duracion: Int)?
    @State private var confirmarBloqueo = false

    var body: some View {
        VStack(spacing: 0) {
            if chat == nil, let error {
                EstadoVista(icono: "wifi.exclamationmark", titulo: "No se pudo abrir", texto: error) { Task { await cargar() } }
                    .frame(maxHeight: .infinity)
            } else if chat == nil {
                Cargando().frame(maxHeight: .infinity)
            } else {
                lista
                barra
            }
        }
        .navigationTitle(chat?.usuario?.nombre ?? username)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            // La foto en el centro con el nombre debajo (como una tarjeta de contacto)
            ToolbarItem(placement: .principal) {
                NavigationLink(value: Destino.perfil(username)) {
                    VStack(spacing: 2) {
                        Avatar(ruta: chat?.usuario?.fotoPerfil, nombre: chat?.usuario?.nombre ?? username, tamano: 34)
                            .overlay(Circle().strokeBorder(Tema.celeste.opacity(0.9), lineWidth: 1.5).padding(-3))
                        Text(chat?.usuario?.nombre ?? username).font(.caption.weight(.semibold)).foregroundStyle(Tema.texto).lineLimit(1)
                    }
                }
                .accessibilityLabel("Ver perfil de \(chat?.usuario?.nombre ?? username)")
            }
            // SyncPlay y las opciones juntos, en una cápsula
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 4) {
                Menu {
                    Button { Task { await iniciarSyncPlay() } } label: { Label("Iniciar SyncPlay", systemImage: "person.2.wave.2") }
                        .disabled(creandoSyncPlay || chat?.puedeEscribir == false)
                    NavigationLink { JuntosVista() } label: { Label("Mis SyncPlay", systemImage: "headphones") }
                } label: {
                    Group { if creandoSyncPlay { ProgressView() } else { Image(systemName: "headphones") } }
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Tema.celeste.opacity(0.22)))
                        .foregroundStyle(Tema.celeste)
                }
                .accessibilityLabel("SyncPlay con este amigo")
                Menu {
                    NavigationLink(value: Destino.perfil(username)) { Label("Ver perfil", systemImage: "person") }
                    if chat?.bloqueado == true {
                        Button { Task { await bloquear(false) } } label: { Label("Desbloquear", systemImage: "lock.open") }
                    } else {
                        Button(role: .destructive) { confirmarBloqueo = true } label: { Label("Bloquear", systemImage: "hand.raised") }
                    }
                } label: { Image(systemName: "ellipsis").frame(width: 32, height: 32) }
                .accessibilityLabel("Más opciones")
                }
                .padding(3)
                .background(Capsule().fill(Color.white.opacity(0.08)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
            }
        }
        // Halo suave del color de la app detrás de la cabecera
        .background(alignment: .top) {
            RadialGradient(colors: [Tema.celeste.opacity(0.22), .clear], center: .top, startRadius: 0, endRadius: 260)
                .frame(height: 260).ignoresSafeArea().allowsHitTesting(false)
        }
        .confirmationDialog("Bloquear a \(chat?.usuario?.nombre ?? username)", isPresented: $confirmarBloqueo, titleVisibility: .visible) {
            Button("Bloquear", role: .destructive) { Task { await bloquear(true) } }
            Button("Cancelar", role: .cancel) {}
        } message: { Text("Ya no podrá escribirte y tú tampoco a esta persona. No se le avisa.") }
        .photosPicker(isPresented: $eligiendoFoto, selection: $foto, matching: .images)
        .onChange(of: foto) { _, nueva in
            guard let nueva else { return }
            foto = nil
            Task { await enviarFoto(nueva) }
        }
        .onChange(of: eventos.ultimoBorrado) { _, id in
            guard let id, let i = mensajes.firstIndex(where: { $0.id == id }) else { return }
            withAnimation { marcarBorrado(i) }
        }
        .task { await cargar() }
        .onAppear { eventos.chatAbierto = username }
        .onDisappear { if eventos.chatAbierto == username { eventos.chatAbierto = nil } }
        .onChange(of: eventos.ultimoMensaje?.mensaje.id) { _, _ in
            guard let ev = eventos.ultimoMensaje, ev.con.lowercased() == username.lowercased() else { return }
            if !mensajes.contains(where: { $0.id == ev.mensaje.id }) {
                withAnimation { mensajes.append(ev.mensaje) }
            }
            if !ev.mensaje.mio { Task { try? await API.hacer("POST", "/api/mensajes/\(API.segmento(username))/leidos") } }
        }
        .onChange(of: eventos.ultimoVisto?.cuando) { _, _ in
            guard eventos.ultimoVisto?.por.lowercased() == username.lowercased() else { return }
            Task { await cargar() }
        }
    }

    private var lista: some View {
        ScrollViewReader { lector in
            ScrollView {
                LazyVStack(spacing: 6) {
                    if chat?.hayMas == true {
                        Button(cargandoMas ? "Cargando…" : "Ver mensajes anteriores") { Task { await anteriores() } }
                            .font(.caption).padding(.vertical, 8)
                            .disabled(cargandoMas)
                    }
                    ForEach(mensajes) { m in
                        Burbuja(mensaje: m) { Task { await borrar(m) } }.id(m.id)
                    }
                    if let ultimo = mensajes.last, ultimo.mio, ultimo.leido {
                        Text("Visto").font(.caption2).foregroundStyle(Tema.secundario)
                            .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 4)
                    }
                    Color.clear.frame(height: 1).id("fin")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: mensajes.last?.id) { _, _ in withAnimation { lector.scrollTo("fin", anchor: .bottom) } }
            .onChange(of: escribiendo) { _, si in if si { withAnimation { lector.scrollTo("fin", anchor: .bottom) } } }
            .onAppear { lector.scrollTo("fin", anchor: .bottom) }
        }
    }

    @ViewBuilder
    private var barra: some View {
        if chat?.puedeEscribir == false {
            Text(chat?.bloqueado == true ? "Bloqueaste a esta persona. Desbloquéala desde ⋯ para volver a escribirle."
                                         : "Solo pueden escribirse si se siguen los dos.")
                .font(.footnote).foregroundStyle(Tema.secundario).multilineTextAlignment(.center).padding()
        } else if grabadora.grabando {
            // Grabando un mensaje de voz
            HStack(spacing: 12) {
                Button { grabadora.cancelar() } label: {
                    Image(systemName: "trash").font(.body.weight(.semibold)).frame(width: 38, height: 38).fondoCristal(Circle(), interactivo: true)
                }
                .accessibilityLabel("Cancelar el mensaje de voz")
                Circle().fill(Color.red).frame(width: 10, height: 10)
                Text("Grabando · \(Formato.duracion(Int(grabadora.segundos)))").font(.subheadline.monospacedDigit())
                Spacer()
                Button { vozPendiente = grabadora.terminar() } label: {
                    Image(systemName: "stop.fill").font(.body.weight(.bold)).foregroundStyle(.black)
                        .frame(width: 38, height: 38).background(Circle().fill(Color.white))
                }
                .accessibilityLabel("Terminar de grabar")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
        } else if let voz = vozPendiente {
            // Escuchar la nota de voz antes de enviarla
            HStack(spacing: 10) {
                Button { VozMensajes.compartida.detener(); vozPendiente = nil } label: {
                    Image(systemName: "trash").font(.body.weight(.semibold)).foregroundStyle(.red)
                        .frame(width: 38, height: 38).fondoCristal(Circle(), interactivo: true)
                }
                .accessibilityLabel("Descartar el mensaje de voz")
                AudioMensaje(clave: "previa", url: nil, datos: voz.datos, duracion: voz.duracion, mio: false)
                    .fondoCristal(Capsule())
                Spacer(minLength: 0)
                Button { Task { await enviarVoz() } } label: {
                    Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(.black)
                        .frame(width: 38, height: 38).background(Circle().fill(Tema.celeste))
                }
                .disabled(enviando)
                .accessibilityLabel("Enviar el mensaje de voz")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
        } else {
            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    Button { eligiendoFoto = true } label: { Label("Enviar una foto", systemImage: "photo") }
                    if let c = Reproductor.compartido.actual {
                        Button { Task { await enviar(cancion: c) } } label: { Label("Enviar la canción que suena", systemImage: "music.note") }
                        Button { Hojas.compartidas.dedicar = c } label: { Label("Dedicar esta canción", systemImage: "heart.text.square") }
                    }
                    Button { Task { await iniciarCoincidimos() } } label: { Label("Iniciar Coincidimos", systemImage: "person.2") }
                    NavigationLink(value: Destino.dedicatorias) { Label("Mis dedicatorias", systemImage: "heart.text.square") }
                } label: {
                    Image(systemName: "plus").font(.body.weight(.semibold)).frame(width: 38, height: 38).fondoCristal(Circle(), interactivo: true)
                }
                .accessibilityLabel("Compartir música y conectar")
                .disabled(enviando)
                TextField("Mensaje", text: $texto, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($escribiendo)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .fondoCristal(RoundedRectangle(cornerRadius: 20, style: .continuous))
                if texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    // Sin texto: el botón graba un mensaje de voz (como en las apps de mensajes)
                    Button { Task { _ = await grabadora.empezar() } } label: {
                        Image(systemName: "mic.fill").font(.body.weight(.semibold))
                            .frame(width: 38, height: 38).fondoCristal(Circle(), interactivo: true)
                    }
                    .disabled(enviando)
                    .accessibilityLabel("Grabar mensaje de voz")
                } else {
                    Button { Task { await enviar(cancion: nil) } } label: {
                        Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(.black)
                            .frame(width: 38, height: 38).background(Circle().fill(Tema.celeste))
                    }
                    .disabled(enviando)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
        }
    }

    private func cargar() async {
        do {
            let c: Chat = try await API.get("/api/mensajes/\(API.segmento(username))", tiempo: 20)
            guard !Task.isCancelled else { return }
            chat = c
            // Conserva los mensajes anteriores y los recibidos mientras cargaba.
            var unidos = Dictionary(mensajes.map { ($0.id, $0) }, uniquingKeysWith: { _, nuevo in nuevo })
            for mensaje in c.mensajes { unidos[mensaje.id] = mensaje }
            mensajes = unidos.values.sorted { $0.id < $1.id }
            error = nil
            await eventos.actualizarResumen()
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func anteriores() async {
        guard let primero = mensajes.first, !cargandoMas else { return }
        cargandoMas = true
        defer { cargandoMas = false }
        if let c: Chat = try? await API.get("/api/mensajes/\(API.segmento(username))?antes=\(primero.id)") {
            guard !Task.isCancelled else { return }
            let ids = Set(mensajes.map(\.id))
            mensajes = c.mensajes.filter { !ids.contains($0.id) } + mensajes
            chat?.hayMas = c.hayMas
        }
    }

    private func iniciarSyncPlay() async {
        guard !creandoSyncPlay else { return }
        creandoSyncPlay = true
        defer { creandoSyncPlay = false }
        do {
            let (_, mensaje) = try await EscuchaJuntos.compartida.invitarPorMensaje(username)
            if !mensajes.contains(where: { $0.id == mensaje.id }) { mensajes.append(mensaje) }
            Avisos.compartido.mostrar("Invitación SyncPlay enviada")
        } catch { Avisos.compartido.error(error) }
    }

    private func iniciarCoincidimos() async {
        guard !enviando else { return }
        enviando = true; defer { enviando = false }
        do {
            let r: RespuestaId = try await API.enviar("POST", "/api/coincidimos", ["username": username])
            Navegacion.compartida.ir(.sesionCoincidimos(r.id))
        } catch { Avisos.compartido.error(error) }
    }

    private func subir(_ datos: Data, nombre: String, tipo: String, duracion: Int?) async {
        enviando = true
        defer { enviando = false }
        do {
            var campos: [String: String] = [:]
            if let duracion { campos["duracion"] = String(duracion) }
            let m: Mensaje = try await API.subir("/api/mensajes/\(API.segmento(username))/archivo",
                                                  archivos: [ArchivoSubida(campo: "file", nombre: nombre, tipo: tipo, datos: datos)], campos: campos)
            if !mensajes.contains(where: { $0.id == m.id }) { withAnimation { mensajes.append(m) } }
        } catch { Avisos.compartido.error(error) }
    }

    private func enviarFoto(_ item: PhotosPickerItem) async {
        guard let datos = try? await item.loadTransferable(type: Data.self), let jpg = Fotos.jpeg(datos, maximo: 1600) else {
            Avisos.compartido.mostrar("No se pudo leer la foto"); return
        }
        await subir(jpg, nombre: "foto.jpg", tipo: "image/jpeg", duracion: nil)
    }

    private func enviarVoz() async {
        guard let voz = vozPendiente else { return }
        VozMensajes.compartida.detener()
        vozPendiente = nil
        await subir(voz.datos, nombre: "voz.m4a", tipo: "audio/mp4", duracion: voz.duracion)
    }

    private func marcarBorrado(_ i: Int) {
        mensajes[i].borrado = true
        mensajes[i].tipo = nil
        mensajes[i].adjuntoUrl = nil
        mensajes[i].cancion = nil
        mensajes[i].texto = "Mensaje eliminado"
    }

    /// El tuyo se elimina para los dos; el recibido, solo de tu conversación.
    private func borrar(_ m: Mensaje) async {
        do {
            try await API.hacer("DELETE", "/api/mensajes/item/\(m.id)")
            guard let i = mensajes.firstIndex(where: { $0.id == m.id }) else { return }
            withAnimation { if m.mio { marcarBorrado(i) } else { mensajes.remove(at: i) } }
        } catch { Avisos.compartido.error(error) }
    }

    private func bloquear(_ b: Bool) async {
        do {
            try await API.hacer("POST", "/api/mensajes/bloqueos", ["username": username, "bloquear": b])
            Avisos.compartido.mostrar(b ? "Bloqueaste a \(chat?.usuario?.nombre ?? username)" : "Desbloqueado")
            await cargar()
        } catch { Avisos.compartido.error(error) }
    }

    private func enviar(cancion: Cancion?) async {
        let t = texto.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !enviando, !t.isEmpty || cancion != nil else { return }
        enviando = true
        defer { enviando = false }
        var cuerpo: [String: Any] = ["texto": cancion == nil ? t : ""]
        if let cancion { cuerpo["cancionId"] = cancion.id }
        do {
            let m: Mensaje = try await API.enviar("POST", "/api/mensajes/\(API.segmento(username))", cuerpo)
            if cancion == nil, texto.trimmingCharacters(in: .whitespacesAndNewlines) == t { texto = "" }
            if !mensajes.contains(where: { $0.id == m.id }) { withAnimation { mensajes.append(m) } }
        } catch {
            Avisos.compartido.error(error)
        }
    }
}

/// Burbuja de un mensaje; si trae canción se puede reproducir.
struct Burbuja: View {
    let mensaje: Mensaje
    /// Personalizar → Mensajes: color y esquinas de tus burbujas.
    private var esquina: CGFloat { CGFloat(P.num("chatEsquinas", 20)) }
    private var estiloMio: AnyShapeStyle {
        switch P.txt("burbujas", "degradado") {
        case "acento": AnyShapeStyle(Tema.celeste)
        case "gris": AnyShapeStyle(Color(white: 0.23))
        default: AnyShapeStyle(LinearGradient(colors: [Tema.celeste, Tema.celeste, Tema.lila.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }
    var alBorrar: (() -> Void)? = nil
    @State private var confirmar = false

    var body: some View {
        HStack {
            if mensaje.mio { Spacer(minLength: 50) }
            VStack(alignment: mensaje.mio ? .trailing : .leading, spacing: 6) {
                if mensaje.borrado {
                    Label("Mensaje eliminado", systemImage: "nosign")
                        .font(.subheadline.italic())
                        .foregroundStyle(Tema.secundario)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.15)))
                } else {
                if mensaje.tipo == "IMAGEN" { FotoMensaje(url: mensaje.urlArchivo) }
                if mensaje.tipo == "AUDIO" {
                    AudioMensaje(clave: "m\(mensaje.id)", url: mensaje.urlArchivo, duracion: mensaje.duracion, mio: mensaje.mio)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(mensaje.mio ? AnyShapeStyle(Tema.celeste.opacity(0.85)) : AnyShapeStyle(Color(white: 0.17))))
                        .foregroundStyle(mensaje.mio ? Color.black : Tema.texto)
                }
                if let c = mensaje.cancion {
                    Button { Reproductor.compartido.reproducirSuelta(c, contexto: "mensajes") } label: {
                        HStack(spacing: 10) {
                            Portada(ruta: c.portadaUrl, tamano: 48, radio: 6)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.nombre).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(c.artista).font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
                            }
                            Image(systemName: "play.circle.fill").font(.title2)
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .contextMenu { OpcionesCancion(cancion: c) }
                }
                if let sala = InvitacionSyncPlay.sala(en: mensaje.texto, servidor: Sesion.compartida.servidor) {
                    Button { Navegacion.compartida.ir(.salaJuntos(sala)) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("SyncPlay", systemImage: "headphones").font(.headline)
                            Text(mensaje.mio ? "Invitaste a escuchar juntos" : "Te invitaron a escuchar juntos").font(.subheadline)
                            Label("Abrir SyncPlay y unirme", systemImage: "arrow.up.right").font(.subheadline.weight(.bold))
                        }
                        .foregroundStyle(Tema.texto)
                        .padding(16)
                        .background(RoundedRectangle(cornerRadius: 18).fill(Tema.celeste.opacity(0.18)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Abre la invitación. El servidor comprueba si puedes unirte.")
                } else if mensaje.textoVisible {
                    Text(mensaje.texto)
                        .font(.system(size: 17 * P.num("chatTexto", 100) / 100))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        // Las tuyas con degradado del color de la app; las del amigo, de cristal (con la «colita» hacia cada lado)
                        .background(
                            UnevenRoundedRectangle(topLeadingRadius: esquina, bottomLeadingRadius: mensaje.mio ? esquina : 6,
                                                   bottomTrailingRadius: mensaje.mio ? 6 : esquina, topTrailingRadius: esquina, style: .continuous)
                                .fill(mensaje.mio ? estiloMio : AnyShapeStyle(Color.white.opacity(0.10)))
                        )
                        .foregroundStyle(mensaje.mio && P.txt("burbujas", "degradado") != "gris" ? Color.black : Tema.texto)
                        .textSelection(.enabled)
                }
                }
                if P.si("chatHora") { Text(Formato.hora(mensaje.fecha)).font(.caption2).foregroundStyle(Tema.secundario) }
            }
            .contextMenu {
                if !mensaje.borrado, alBorrar != nil {
                    Button(role: .destructive) { if mensaje.mio { confirmar = true } else { alBorrar?() } } label: {
                        Label(mensaje.mio ? "Eliminar para todos" : "Eliminar para mí", systemImage: "trash")
                    }
                }
            }
            .confirmationDialog("Eliminar mensaje", isPresented: $confirmar, titleVisibility: .visible) {
                Button("Eliminar para todos", role: .destructive) { alBorrar?() }
                Button("Cancelar", role: .cancel) {}
            } message: { Text("El mensaje también se eliminará para la otra persona.") }
            if !mensaje.mio { Spacer(minLength: 50) }
        }
    }
}

/// Campana: nuevos seguidores, amigos, canciones nuevas, playlists y avisos.
struct NotificacionesVista: View {
    @State private var lista: [Notificacion]?
    @State private var errorCarga: String?
    @State private var eventos = Eventos.compartido

    var body: some View {
        List {
            if let errorCarga { EstadoVista(icono: "wifi.exclamationmark", titulo: "No se pudieron cargar las notificaciones", texto: errorCarga) { Task { await cargar() } } }
            if let lista {
                if lista.isEmpty {
                    EstadoVista(icono: "bell", titulo: "Sin notificaciones").listRowSeparator(.hidden)
                }
                ForEach(lista) { n in
                    Button { abrir(n) } label: { fila(n) }
                        .buttonStyle(.plain)
                        .listRowBackground(n.leida ? Color.clear : Tema.celeste.opacity(0.07))
                }
                .onDelete { idx in
                    let ids = idx.map { lista[$0].id }
                    Task {
                        do {
                            for id in ids { try await API.hacer("DELETE", "/api/notificaciones/\(id)") }
                            self.lista?.removeAll { ids.contains($0.id) }
                        } catch { errorCarga = error.localizedDescription; await cargar() }
                    }
                }
            } else if errorCarga == nil {
                Cargando().listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .navigationTitle("Notificaciones")
        .toolbar {
            if lista?.isEmpty == false {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Vaciar") {
                        Task {
                            do { try await API.hacer("DELETE", "/api/notificaciones"); lista = []; eventos.notificacionesLeidas() }
                            catch { errorCarga = error.localizedDescription }
                        }
                    }
                }
            }
        }
        .refreshable { await cargar() }
        .task { await cargar() }
    }

    private func cargar() async {
        do {
            let nuevas: [Notificacion] = try await API.get("/api/notificaciones")
            lista = nuevas; errorCarga = nil
            try await API.hacer("POST", "/api/notificaciones/leidas")
            eventos.notificacionesLeidas()
        } catch { if !Task.isCancelled { errorCarga = error.localizedDescription } }
    }

    private func abrir(_ n: Notificacion) {
        if n.tipo == "ACTUALIZACION" {
            Navegacion.compartida.abrir(ruta: "#/actualizacion")
            return
        }
        if let r = n.ruta, !r.isEmpty { Navegacion.compartida.abrir(ruta: r) }
        else if let u = n.de?.username { Navegacion.compartida.ir(.perfil(u)) }
    }

    private func fila(_ n: Notificacion) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if let de = n.de {
                Avatar(ruta: de.fotoPerfil, nombre: de.nombre, tamano: 42)
            } else {
                Image(systemName: icono(n.tipo)).font(.title3).foregroundStyle(.black)
                    .frame(width: 42, height: 42).background(Circle().fill(Tema.aurora))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(n.texto).font(.subheadline).foregroundStyle(Tema.texto)
                Text(Formato.hace(n.fecha)).font(.caption).foregroundStyle(Tema.secundario)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func icono(_ tipo: String) -> String {
        switch tipo {
        case "ACTUALIZACION": return "sparkles"
        case "CANCIONES": return "music.note"
        case "PLAYLIST": return "music.note.list"
        case "SEGUIDOR": return "person.badge.plus"
        case "AMIGO": return "person.2.fill"
        case "COLABORADOR": return "checkmark.seal.fill"
        case "AVISO": return "megaphone.fill"
        default: return "bell.fill"
        }
    }
}


/// Entradas sociales a mano en la cabecera de Mensajes, sin ocupar la barra de escritura.
///
/// Son botones (no NavigationLink): dentro de una fila de List, SwiftUI convierte toda la fila en una sola
/// zona táctil y activaba los tres enlaces a la vez. Se abrían SyncPlay, Coincidimos y Dedicatorias apiladas,
/// y «Atrás» recorría las tres antes de volver a Mensajes. Con `.borderless` cada botón tiene su propia zona
/// y abre una sola pantalla, encima de Mensajes.
struct AccesosSocialesMensajes: View {
    var body: some View {
        HStack(spacing: 8) {
            boton("SyncPlay", "headphones", Tema.celeste, .juntos)
            boton("Coincidimos", "person.2", Tema.lila, .coincidimos)
            boton("Dedicatorias", "heart.text.square", Tema.rosa, .dedicatorias)
        }
    }

    private func boton(_ titulo: String, _ icono: String, _ color: Color, _ destino: Destino) -> some View {
        Button { AccesosSocialesMensajes.abrir(destino) } label: { acceso(titulo, icono, color) }
            .buttonStyle(.borderless)
            .accessibilityLabel(titulo)
            .accessibilityAddTraits(.isButton)
    }

    /// Abre la pantalla una sola vez sobre Mensajes (un toque doble no la apila dos veces).
    @MainActor static func abrir(_ destino: Destino) {
        let nav = Navegacion.compartida
        if nav.pestana == .mensajes, let r = nav.rutas[.mensajes], !r.isEmpty { return }
        nav.ir(destino)
    }
    private func acceso(_ titulo: String, _ icono: String, _ color: Color) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icono).font(.title3).foregroundStyle(color)
            Text(titulo).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 76)
        .background(RoundedRectangle(cornerRadius: 16).fill(color.opacity(0.10)))
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}
