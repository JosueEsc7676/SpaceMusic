import PhotosUI
import SwiftUI

/// Lista de conversaciones. Solo se puede escribir a amigos (se siguen los dos).
struct MensajesVista: View {
    @State private var conversaciones: [Conversacion]?
    @State private var amigos: [PerfilMini] = []
    @State private var error: String?
    @State private var nuevo = false
    @State private var eventos = Eventos.compartido
    @State private var actividad: [Actividad] = []
    @State private var busqueda = ""
    /// Chats fijados y silenciados (solo en este iPhone).
    @AppStorage("chats.fijados") private var fijadosTexto = ""
    @AppStorage("chats.silenciados") private var silenciadosTexto = ""
    @State private var porBorrar: Conversacion?

    private var fijados: Set<String> { Set(fijadosTexto.split(separator: ",").map(String.init)) }
    private var silenciados: Set<String> { Set(silenciadosTexto.split(separator: ",").map(String.init)) }
    private func alternar(_ u: String, en texto: inout String) {
        var s = Set(texto.split(separator: ",").map(String.init))
        if s.contains(u) { s.remove(u) } else { s.insert(u) }
        texto = s.sorted().joined(separator: ",")
    }
    /// Lo que escucha cada amigo (para el anillo y la vista previa de la fila).
    private func escucha(_ u: String) -> Actividad? { actividad.first { $0.usuario?.username.lowercased() == u.lowercased() } }

    private var visibles: [Conversacion] {
        let q = busqueda.trimmingCharacters(in: .whitespaces).lowercased()
        let lista = (conversaciones ?? []).filter { q.isEmpty || $0.usuario.nombre.lowercased().contains(q) || $0.usuario.username.lowercased().contains(q) }
        return lista.filter { fijados.contains($0.id) } + lista.filter { !fijados.contains($0.id) }
    }

    var body: some View {
        List {
            Section { AccesosSocialesMensajes().listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 12, trailing: 12)).listRowSeparator(.hidden) }
            if !actividad.isEmpty && busqueda.isEmpty {
                Section { activos.listRowInsets(EdgeInsets()).listRowSeparator(.hidden) }
            }
            if let conversaciones {
                if conversaciones.isEmpty {
                    EstadoVista(icono: "bubble.left.and.bubble.right", titulo: "Sin mensajes",
                                texto: "Cuando tú y otra persona se sigan, podrán escribirse y compartir canciones.")
                        .listRowSeparator(.hidden)
                }
                ForEach(visibles) { c in
                    NavigationLink(value: Destino.chat(c.usuario.username)) { fila(c) }
                        .listRowBackground(fijados.contains(c.id) ? Color.tinta.opacity(0.04) : Color.clear)
                        .swipeActions(edge: .leading) {
                            Button { alternar(c.id, en: &fijadosTexto) } label: {
                                Label(fijados.contains(c.id) ? "Desfijar" : "Fijar", systemImage: fijados.contains(c.id) ? "pin.slash.fill" : "pin.fill")
                            }
                            .tint(.orange)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { porBorrar = c } label: { Label("Eliminar", systemImage: "trash") }
                            Button { alternar(c.id, en: &silenciadosTexto) } label: {
                                Label(silenciados.contains(c.id) ? "Activar" : "Silenciar", systemImage: silenciados.contains(c.id) ? "bell.fill" : "bell.slash.fill")
                            }
                            .tint(.indigo)
                        }
                        .contextMenu {
                            Button { alternar(c.id, en: &fijadosTexto) } label: { Label(fijados.contains(c.id) ? "Desfijar" : "Fijar arriba", systemImage: "pin") }
                            Button { alternar(c.id, en: &silenciadosTexto) } label: { Label(silenciados.contains(c.id) ? "Activar avisos" : "Silenciar", systemImage: "bell.slash") }
                            NavigationLink(value: Destino.perfil(c.usuario.username)) { Label("Ver perfil", systemImage: "person") }
                        }
                }
                if !busqueda.isEmpty && visibles.isEmpty {
                    Text("Nadie se llama así en tus chats").font(.footnote).foregroundStyle(Tema.secundario).listRowSeparator(.hidden)
                }
            } else if let error {
                EstadoVista(icono: "wifi.exclamationmark", titulo: "No se pudo cargar", texto: error) { Task { await cargar() } }
            } else {
                Cargando().listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .searchable(text: $busqueda, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Buscar en tus chats")
        .confirmationDialog("¿Eliminar el chat con \(porBorrar?.usuario.nombre ?? "")?", isPresented: Binding(get: { porBorrar != nil }, set: { if !$0 { porBorrar = nil } }), titleVisibility: .visible) {
            Button("Ocultar de la lista", role: .destructive) {
                if let c = porBorrar { withAnimation { conversaciones?.removeAll { $0.id == c.id } } }
                porBorrar = nil
            }
        } message: { Text("Se quita de esta lista hasta que haya un mensaje nuevo. Los mensajes no se borran para la otra persona.") }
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

    /// Fila de amigos con anillo de color si están escuchando algo ahora mismo (como las historias).
    private var activos: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(actividad.filter { $0.usuario != nil }.sorted { $0.ahora && !$1.ahora }, id: \.usuario!.username) { a in
                    let u = a.usuario!
                    NavigationLink(value: Destino.chat(u.username)) {
                        VStack(spacing: 5) {
                            Avatar(ruta: u.fotoPerfil, nombre: u.nombre, tamano: 58)
                                .padding(3)
                                .overlay(Circle().strokeBorder(a.ahora ? AnyShapeStyle(AngularGradient(colors: [Tema.celeste, Tema.lila, .pink, Tema.celeste], center: .center))
                                                                       : AnyShapeStyle(Color.tinta.opacity(0.15)), lineWidth: 2.5))
                                .overlay(alignment: .bottomTrailing) {
                                    if a.ahora {
                                        Image(systemName: "waveform").font(.system(size: 9, weight: .bold)).foregroundStyle(Tema.sobreTinta)
                                            .frame(width: 20, height: 20).background(Circle().fill(Tema.celeste))
                                            .overlay(Circle().stroke(Tema.fondo, lineWidth: 2))
                                    }
                                }
                            Text(u.nombre.split(separator: " ").first.map(String.init) ?? u.nombre).font(.caption2.weight(.medium)).lineLimit(1)
                            if let c = a.cancion, a.ahora {
                                Text(c.nombre).font(.system(size: 9)).foregroundStyle(Tema.secundario).lineLimit(1)
                            }
                        }
                        .frame(width: 70)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(a.ahora ? "\(u.nombre), escuchando \(a.cancion?.nombre ?? "música")" : u.nombre)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
    }

    private func fila(_ c: Conversacion) -> some View {
        let act = escucha(c.usuario.username)
        return HStack(spacing: 12) {
            Avatar(ruta: c.usuario.fotoPerfil, nombre: c.usuario.nombre, tamano: 54)
                .overlay(alignment: .bottomTrailing) {
                    if act?.ahora == true {
                        Circle().fill(Color.green).frame(width: 14, height: 14).overlay(Circle().stroke(Tema.fondo, lineWidth: 2.5))
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(c.usuario.nombre).font(.body.weight(c.noLeidos > 0 ? .bold : .semibold)).lineLimit(1)
                    if fijados.contains(c.id) { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.orange) }
                    if silenciados.contains(c.id) { Image(systemName: "bell.slash.fill").font(.caption2).foregroundStyle(Tema.secundario) }
                    Spacer()
                    Text(Formato.hace(c.ultimo?.fecha)).font(.caption).foregroundStyle(c.noLeidos > 0 ? Tema.celeste : Tema.secundario)
                }
                HStack(spacing: 6) {
                    if let can = c.ultimo?.cancion {
                        // Vista previa de la canción compartida
                        Portada(ruta: can.portadaUrl, tamano: 18, radio: 4)
                        Text((c.ultimo?.mio == true ? "Tú: " : "") + can.nombre).font(.subheadline)
                            .foregroundStyle(c.noLeidos > 0 ? Tema.texto : Tema.secundario).lineLimit(1)
                    } else if act?.ahora == true, let can = act?.cancion, c.noLeidos == 0 {
                        Image(systemName: "waveform").font(.caption).foregroundStyle(.green)
                        Text("Escuchando \(can.nombre)").font(.subheadline).foregroundStyle(.green.opacity(0.9)).lineLimit(1)
                    } else {
                        Text(resumen(c.ultimo)).font(.subheadline)
                            .foregroundStyle(c.noLeidos > 0 ? Tema.texto : Tema.secundario).lineLimit(1)
                    }
                    Spacer()
                    if c.noLeidos > 0 {
                        Text("\(c.noLeidos)").font(.caption2.weight(.bold)).foregroundStyle(Tema.sobreTinta)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(silenciados.contains(c.id) ? Color.gray : Tema.celeste))
                    }
                }
            }
        }
        .padding(.vertical, 5)
    }

    private func resumen(_ m: Mensaje?) -> String {
        guard let m else { return "" }
        let prefijo = m.mio ? "Tú: " : ""
        if m.borrado { return prefijo + "Mensaje eliminado" }
        if let c = m.cancion { return prefijo + "🎵 \(c.nombre)" }
        if m.tipo == "IMAGEN" { return prefijo + "📷 Foto" }
        if m.tipo == "AUDIO" { return prefijo + "🎤 Mensaje de voz" }
        return prefijo + m.texto
    }

    private func cargar() async {
        do {
            let c: [Conversacion] = try await API.get("/api/mensajes", tiempo: 20)
            conversaciones = c
            if let a: [Actividad] = try? await API.get("/api/amigos/actividad") { actividad = a }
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
    /// Mensaje al que se está respondiendo (se muestra encima de la barra).
    @State private var respondiendo: Mensaje?
    @State private var escuchaAhora: Actividad?
    @State private var verInfo = false
    /// «escribiendo…»: se apaga solo si no vuelve a avisar en unos segundos.
    @State private var otroEscribe = false
    @State private var ultimoAvisoEscribiendo = Date.distantPast

    var body: some View {
        VStack(spacing: 0) {
            if chat == nil, let error {
                EstadoVista(icono: "wifi.exclamationmark", titulo: "No se pudo abrir", texto: error) { Task { await cargar() } }
                    .frame(maxHeight: .infinity)
            } else if chat == nil {
                Cargando().frame(maxHeight: .infinity)
            } else {
                lista
                if let m = respondiendo {
                    HStack(spacing: 10) {
                        Capsule().fill(Tema.celeste).frame(width: 3, height: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.mio ? "Respondiéndote a ti" : "Respondiendo a \(chat?.usuario?.nombre ?? username)").font(.caption.weight(.bold)).foregroundStyle(Tema.celeste)
                            Text(textoCorto(m)).font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
                        }
                        Spacer()
                        Button { withAnimation { respondiendo = nil } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Tema.secundario) }
                            .accessibilityLabel("Cancelar respuesta")
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.ultraThinMaterial)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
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
                Button { verInfo = true } label: {
                    HStack(spacing: 8) {
                        Avatar(ruta: chat?.usuario?.fotoPerfil, nombre: chat?.usuario?.nombre ?? username, tamano: 32)
                            .overlay(alignment: .bottomTrailing) {
                                if escuchaAhora?.ahora == true {
                                    Circle().fill(Color.green).frame(width: 10, height: 10).overlay(Circle().stroke(Tema.fondo, lineWidth: 2))
                                }
                            }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(chat?.usuario?.nombre ?? username).font(.subheadline.weight(.semibold)).foregroundStyle(Tema.texto).lineLimit(1)
                            if otroEscribe {
                                Text("escribiendo…").font(.caption2).foregroundStyle(Tema.celeste).lineLimit(1)
                            } else if escuchaAhora?.ahora == true, let c = escuchaAhora?.cancion {
                                Label("\(c.nombre) · \(c.artista)", systemImage: "waveform").font(.caption2).foregroundStyle(.green).lineLimit(1)
                            } else if let hace = escuchaAhora?.hace {
                                Text("Activo \(hace)").font(.caption2).foregroundStyle(Tema.secundario).lineLimit(1)
                            } else {
                                Text("@\(username)").font(.caption2).foregroundStyle(Tema.secundario).lineLimit(1)
                            }
                        }
                        .frame(maxWidth: 190, alignment: .leading)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Información del chat con \(chat?.usuario?.nombre ?? username)")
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
                    Button { verInfo = true } label: { Label("Información del chat", systemImage: "info.circle") }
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
                .background(Capsule().fill(Color.tinta.opacity(0.08)))
                .overlay(Capsule().strokeBorder(Color.tinta.opacity(0.14), lineWidth: 0.5))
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
        .sheet(isPresented: $verInfo) { InfoChatVista(username: username, chat: chat, mensajes: mensajes, escucha: escuchaAhora) { verInfo = false; confirmarBloqueo = true } }
        .onChange(of: eventos.ultimaReaccion) { _, m in
            guard let m, let i = mensajes.firstIndex(where: { $0.id == m.id }) else { return }
            withAnimation(.spring(duration: 0.3)) { mensajes[i].reacciones = m.reacciones }
        }
        .task {
            let a: [Actividad]? = try? await API.get("/api/amigos/actividad")
            escuchaAhora = a?.first { $0.usuario?.username.lowercased() == username.lowercased() }
        }
        .onChange(of: eventos.ultimoBorrado) { _, id in
            guard let id, let i = mensajes.firstIndex(where: { $0.id == id }) else { return }
            withAnimation { marcarBorrado(i) }
        }
        .task(id: eventos.ultimoEscribiendo?.cuando) {
            guard let e = eventos.ultimoEscribiendo, e.por.lowercased() == username.lowercased(), Date().timeIntervalSince(e.cuando) < 5 else { return }
            withAnimation { otroEscribe = true }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { withAnimation { otroEscribe = false } }
        }
        .onChange(of: texto) { _, t in
            guard !t.isEmpty, Date().timeIntervalSince(ultimoAvisoEscribiendo) > 3 else { return }
            ultimoAvisoEscribiendo = Date()
            Task { try? await API.hacer("POST", "/api/mensajes/\(API.segmento(username))/escribiendo") }
        }
        .task { await cargar() }
        .onAppear { eventos.chatAbierto = username }
        .onDisappear { if eventos.chatAbierto == username { eventos.chatAbierto = nil } }
        .onChange(of: eventos.ultimoMensaje?.mensaje.id) { _, _ in
            guard let ev = eventos.ultimoMensaje, ev.con.lowercased() == username.lowercased() else { return }
            if !mensajes.contains(where: { $0.id == ev.mensaje.id }) {
                withAnimation { mensajes.append(ev.mensaje); if !ev.mensaje.mio { otroEscribe = false } }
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
                    ForEach(Array(mensajes.enumerated()), id: \.element.id) { i, m in
                        let antes = i > 0 ? mensajes[i - 1] : nil
                        let despues = i + 1 < mensajes.count ? mensajes[i + 1] : nil
                        if diaDe(m) != antes.map(diaDe) {
                            Text(diaDe(m)).font(.caption.weight(.semibold)).foregroundStyle(Tema.secundario)
                                .padding(.horizontal, 12).padding(.vertical, 4)
                                .background(Capsule().fill(Color.tinta.opacity(0.07)))
                                .padding(.vertical, 10)
                        }
                        Burbuja(mensaje: m,
                                alBorrar: { Task { await borrar(m) } },
                                alResponder: { withAnimation(.spring(duration: 0.3)) { respondiendo = m }; escribiendo = true },
                                alReaccionar: { e in Task { await reaccionar(m, e) } },
                                finDeGrupo: despues == nil || despues?.mio != m.mio || despues.map(diaDe) != diaDe(m))
                            .padding(.top, antes != nil && antes?.mio != m.mio ? 8 : 0)
                            .id(m.id)
                    }
                    if let ultimo = mensajes.last, ultimo.mio, ultimo.leido {
                        Text("Visto").font(.caption2).foregroundStyle(Tema.secundario)
                            .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 4)
                    }
                    if otroEscribe {
                        HStack(spacing: 5) {
                            Image(systemName: "ellipsis").font(.title3.weight(.bold)).foregroundStyle(Tema.secundario)
                                .symbolEffect(.variableColor.iterative, options: .repeating)
                        }
                        .padding(.horizontal, 14).frame(height: 36)
                        .background(Capsule().fill(Color.tinta.opacity(0.10)))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                        .accessibilityLabel("\(chat?.usuario?.nombre ?? username) está escribiendo")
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
                    Image(systemName: "stop.fill").font(.body.weight(.bold)).foregroundStyle(Tema.sobreTinta)
                        .frame(width: 38, height: 38).background(Circle().fill(Color.tinta))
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
                    Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(Tema.sobreTinta)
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
                        Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(Tema.sobreTinta)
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

    private func textoCorto(_ m: Mensaje) -> String {
        if let c = m.cancion { return "🎵 \(c.nombre)" }
        if m.tipo == "IMAGEN" { return "📷 Foto" }
        if m.tipo == "AUDIO" { return "🎤 Mensaje de voz" }
        return m.texto
    }

    /// «Hoy», «Ayer» o la fecha, para los separadores entre días.
    private func diaDe(_ m: Mensaje) -> String {
        guard let f = Formato.fecha(m.fecha) else { return "" }
        let cal = Calendar.current
        if cal.isDateInToday(f) { return "Hoy" }
        if cal.isDateInYesterday(f) { return "Ayer" }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "es")
        fmt.dateFormat = cal.isDate(f, equalTo: Date(), toGranularity: .year) ? "EEEE d 'de' MMMM" : "d 'de' MMMM 'de' y"
        return fmt.string(from: f).capitalized(with: Locale(identifier: "es"))
    }

    private func reaccionar(_ m: Mensaje, _ emoji: String) async {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        do {
            let nuevo: Mensaje = try await API.enviar("POST", "/api/mensajes/item/\(m.id)/reaccion", ["emoji": emoji])
            if let i = mensajes.firstIndex(where: { $0.id == m.id }) { withAnimation(.spring(duration: 0.3)) { mensajes[i].reacciones = nuevo.reacciones } }
        } catch {
            Avisos.compartido.error(error)
        }
    }

    private func enviar(cancion: Cancion?) async {
        let t = texto.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !enviando, !t.isEmpty || cancion != nil else { return }
        enviando = true
        defer { enviando = false }
        var cuerpo: [String: Any] = ["texto": cancion == nil ? t : ""]
        if let cancion { cuerpo["cancionId"] = cancion.id }
        if let r = respondiendo { cuerpo["respuestaA"] = r.id }
        do {
            let m: Mensaje = try await API.enviar("POST", "/api/mensajes/\(API.segmento(username))", cuerpo)
            if cancion == nil, texto.trimmingCharacters(in: .whitespacesAndNewlines) == t { texto = "" }
            withAnimation { respondiendo = nil }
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
        case "gris": AnyShapeStyle(Tema.superficie)
        default: AnyShapeStyle(LinearGradient(colors: [Tema.celeste, Tema.celeste, Tema.lila.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }
    var alBorrar: (() -> Void)? = nil
    var alResponder: (() -> Void)? = nil
    var alReaccionar: ((String) -> Void)? = nil
    /// Último mensaje seguido de la misma persona: solo ese lleva la hora.
    var finDeGrupo = true
    @State private var confirmar = false
    @State private var desliz: CGFloat = 0
    static let emojis = ["❤️", "😂", "😮", "😢", "🔥", "👍", "🎵", "😍"]

    var body: some View {
        HStack {
            if mensaje.mio { Spacer(minLength: 50) }
            VStack(alignment: mensaje.mio ? .trailing : .leading, spacing: 6) {
                if mensaje.borrado {
                    Label("Mensaje eliminado", systemImage: "nosign")
                        .font(.subheadline.italic())
                        .foregroundStyle(Tema.secundario)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.tinta.opacity(0.15)))
                } else {
                if let cita = mensaje.respuesta {
                    // Cita del mensaje al que responde
                    HStack(spacing: 8) {
                        Capsule().fill(Tema.celeste).frame(width: 3)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(cita.mio ? "Tú" : "Respuesta").font(.caption2.weight(.bold)).foregroundStyle(Tema.celeste)
                            Text(cita.texto).font(.caption).foregroundStyle(Tema.secundario).lineLimit(2)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.tinta.opacity(0.07)))
                    .frame(maxWidth: 260, alignment: .leading)
                }
                if mensaje.tipo == "IMAGEN" { FotoMensaje(url: mensaje.urlArchivo) }
                if mensaje.tipo == "AUDIO" {
                    AudioMensaje(clave: "m\(mensaje.id)", url: mensaje.urlArchivo, duracion: mensaje.duracion, mio: mensaje.mio)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(mensaje.mio ? AnyShapeStyle(Tema.celeste.opacity(0.85)) : AnyShapeStyle(Tema.superficie)))
                        .foregroundStyle(mensaje.mio ? Tema.sobreTinta : Tema.texto)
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
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.tinta.opacity(0.08)))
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
                                .fill(mensaje.mio ? estiloMio : AnyShapeStyle(Color.tinta.opacity(0.10)))
                        )
                        .foregroundStyle(mensaje.mio && P.txt("burbujas", "degradado") != "gris" ? Tema.sobreTinta : Tema.texto)
                        .textSelection(.enabled)
                }
                }
                if !mensaje.reacciones.isEmpty {
                    // Reacciones pegadas debajo de la burbuja
                    HStack(spacing: 2) {
                        ForEach(mensaje.reacciones, id: \.self) { x in Text(x.emoji).font(.system(size: 13)) }
                    }
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(Tema.superficie))
                    .overlay(Capsule().stroke(Tema.fondo, lineWidth: 2))
                    .padding(.top, -12)
                    .padding(.horizontal, 10)
                    .accessibilityLabel("Reacciones: \(mensaje.reacciones.map(\.emoji).joined(separator: " "))")
                }
                if P.si("chatHora") && finDeGrupo { Text(Formato.hora(mensaje.fecha)).font(.caption2).foregroundStyle(Tema.secundario) }
            }
            .offset(x: desliz)
            // Deslizar a la derecha para responder (como en las apps de mensajes)
            .overlay(alignment: .leading) {
                if desliz > 8 {
                    Image(systemName: "arrowshape.turn.up.left.fill").font(.footnote).foregroundStyle(Tema.secundario)
                        .opacity(Double(min(1, desliz / 60))).offset(x: -24 + desliz / 3)
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 18)
                    .onChanged { g in
                        guard !mensaje.borrado, alResponder != nil, abs(g.translation.width) > abs(g.translation.height) * 1.5 else { return }
                        desliz = min(max(0, g.translation.width), 72)
                    }
                    .onEnded { _ in
                        if desliz > 56 { UIImpactFeedbackGenerator(style: .light).impactOccurred(); alResponder?() }
                        withAnimation(.spring(duration: 0.3)) { desliz = 0 }
                    }
            )
            .contextMenu {
                if !mensaje.borrado, let alReaccionar {
                    ControlGroup {
                        ForEach(Self.emojis, id: \.self) { e in Button(e) { alReaccionar(e) } }
                    }
                    .controlGroupStyle(.compactMenu)
                }
                if !mensaje.borrado, let alResponder {
                    Button { alResponder() } label: { Label("Responder", systemImage: "arrowshape.turn.up.left") }
                }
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
                Image(systemName: icono(n.tipo)).font(.title3).foregroundStyle(Tema.sobreTinta)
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


/// Información del chat: la persona, lo que escucha, las canciones y fotos que se han mandado y las opciones.
struct InfoChatVista: View {
    let username: String
    let chat: Chat?
    let mensajes: [Mensaje]
    let escucha: Actividad?
    var alBloquear: () -> Void
    @Environment(\.dismiss) private var cerrar

    private var canciones: [Cancion] {
        var vistas = Set<Int>()
        return mensajes.reversed().compactMap(\.cancion).filter { vistas.insert($0.id).inserted }
    }
    private var fotos: [Mensaje] { mensajes.filter { $0.tipo == "IMAGEN" && !$0.borrado }.reversed() }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 8) {
                        Avatar(ruta: chat?.usuario?.fotoPerfil, nombre: chat?.usuario?.nombre ?? username, tamano: 96)
                        Text(chat?.usuario?.nombre ?? username).font(.title2.weight(.bold))
                        Text("@\(username)").font(.subheadline).foregroundStyle(Tema.secundario)
                        if escucha?.ahora == true, let c = escucha?.cancion {
                            Button { Reproductor.compartido.reproducir([c], desde: 0) } label: {
                                HStack(spacing: 10) {
                                    Portada(ruta: c.portadaUrl, tamano: 40, radio: 6)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Label("Escuchando ahora", systemImage: "waveform").font(.caption2.weight(.bold)).foregroundStyle(.green)
                                        Text(c.nombre).font(.subheadline.weight(.semibold)).lineLimit(1)
                                        Text(c.artista).font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Tema.celeste)
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.tinta.opacity(0.06)))
                            }
                            .buttonStyle(.plain)
                        }
                        HStack(spacing: 12) {
                            Button { cerrar(); Navegacion.compartida.ir(.perfil(username)) } label: { boton("person.fill", "Perfil") }
                            Button { cerrar(); Hojas.compartidas.dedicar = Reproductor.compartido.actual } label: { boton("heart.text.square.fill", "Dedicar") }
                                .disabled(Reproductor.compartido.actual == nil)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                if !canciones.isEmpty {
                    Section("Canciones compartidas (\(canciones.count))") {
                        ForEach(canciones.prefix(30)) { c in
                            Button { Reproductor.compartido.reproducir(canciones, desde: canciones.firstIndex(of: c) ?? 0) } label: {
                                HStack(spacing: 12) {
                                    Portada(ruta: c.portadaUrl, tamano: 44, radio: 6)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(c.nombre).font(.subheadline.weight(.medium)).lineLimit(1)
                                        Text(c.artista).font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !fotos.isEmpty {
                    Section("Fotos (\(fotos.count))") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                            ForEach(fotos.prefix(24)) { m in
                                FotoMensaje(url: m.urlArchivo).frame(height: 100).clipped()
                            }
                        }
                    }
                }
                Section {
                    Button(role: .destructive) { alBloquear() } label: { Label(chat?.bloqueado == true ? "Bloqueado" : "Bloquear", systemImage: "hand.raised") }
                        .disabled(chat?.bloqueado == true)
                }
            }
            .navigationTitle("Información")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { cerrar() } } }
        }
        .presentationDetents([.large])
    }

    private func boton(_ icono: String, _ texto: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icono).font(.title3)
            Text(texto).font(.caption2.weight(.medium))
        }
        .foregroundStyle(Tema.celeste)
        .frame(width: 80, height: 58)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.tinta.opacity(0.07)))
    }
}
