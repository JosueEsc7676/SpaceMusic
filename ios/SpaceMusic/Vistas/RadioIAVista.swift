import SwiftUI

/// Radio con IA (diseño como el de la web): portada animada «Con IA», campo para pedir un artista/género/ánimo,
/// sugerencias de un toque y las estaciones como tarjetas de colores. Al tocar una suena con su locutor.
struct RadioIAVista: View {
    @State private var radio = RadioIA.compartida
    @State private var semilla = ""
    @State private var voz = "es-MX-JorgeNeural"
    @State private var creando = false
    @State private var girar = false

    private let sugerencias = ["Bad Bunny", "Drake", "Reguetón", "Para entrenar", "Románticas", "Salsa", "Corridos", "Para estudiar", "Fiesta", "De los 80"]
    private let columnas = [GridItem(.adaptive(minimum: 150), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                djHero
                respuestasDJ
                if let p = radio.perfil { DisclosureGroup("Cómo se prepara tu selección") { loQueSabe(p) } }
                cabecera
                Text("Tus estaciones").font(.title2.weight(.heavy))
                if radio.estaciones.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 40))
                        Text("Crea tu primera estación").font(.headline)
                        Text("Escribe arriba un artista o elige una sugerencia.").font(.subheadline).foregroundStyle(Tema.secundario)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 30)
                } else {
                    LazyVGrid(columns: columnas, spacing: 18) {
                        ForEach(radio.estaciones) { e in tarjeta(e) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 120)
        }
        .navigationTitle("Sci-Fi")
        .navigationBarTitleDisplayMode(.inline)
        .task { await radio.cargar(); await radio.cargarDJ() }
        .overlay(alignment: .top) { if radio.alAire { AlAire(nombre: radio.sonando?.nombre ?? "Sci-Fi", texto: radio.djTexto) } }
        .animation(.spring(duration: 0.45), value: radio.alAire)
    }

    /// Sci-Fi: orbe animado, botón grande y su voz.
    private var djHero: some View {
        VStack(spacing: 18) {
            Text("TU MÚSICA, CON OTRA MIRADA").font(.system(size: 10, weight: .heavy)).tracking(2)
            HStack(alignment: .center, spacing: 12) {
                Text("dj").font(.system(size: 110, weight: .black, design: .rounded)).tracking(-12)
                Image(systemName: "waveform").font(.system(size: 40, weight: .bold))
            }.frame(height: 145).accessibilityHidden(true)
            Text("Sci-Fi").font(.title2.weight(.heavy))
            Text("Tus favoritos. Tu próximo descubrimiento. Una DJ que conecta los dos.")
                .font(.body).multilineTextAlignment(.center)
            Button { Task { await radio.escucharDJ() } } label: {
                Label(radio.djPreparando ? radio.estadoPreparacionDJ : (radio.djActivo ? "Cambiar de ambiente" : "Escuchar a Sci-Fi"), systemImage: "play.fill")
                    .font(.headline).foregroundStyle(.white).padding(.horizontal, 24).frame(minHeight: 52)
                    .background(Color(red: 0.06, green: 0.18, blue: 0.25), in: Capsule())
            }.disabled(radio.djPreparando).accessibilityIdentifier("dj.escuchar")
            if radio.djPreparando { Button("Cancelar preparación") { radio.cancelarPreparacionDJ() }.font(.footnote.weight(.semibold)) }
            if !radio.vocesDJ.isEmpty {
                Menu {
                    ForEach(radio.vocesDJ) { v in Button(v.nombre) { Task { await radio.cambiarVozDJ(v.id) } } }
                } label: {
                    Label(radio.vocesDJ.first { $0.id == radio.vozDJ }?.nombre ?? "F3", systemImage: "mic.fill").font(.footnote)
                }
                Button("Escuchar esta voz") { Task { await radio.probarVozDJ() } }.font(.footnote.weight(.semibold))
                Text("Supertonic 2 · voz generada en tu servidor").font(.caption2)
            }
        }
        .foregroundStyle(Color(red: 0.06, green: 0.18, blue: 0.25))
        .frame(maxWidth: .infinity).padding(.vertical, 28).padding(.horizontal, 22)
        .background(LinearGradient(colors: [Color(red: 0.62, green: 0.88, blue: 0.84), Color(red: 0.38, green: 0.64, blue: 0.82)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 24))
    }

    private var respuestasDJ: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let c = Reproductor.compartido.actual, Reproductor.compartido.contexto == "dj" {
                Text(c.nombre + " · " + c.artista).font(.headline).lineLimit(2)
                HStack {
                    Button { Task { await radio.responderDJ(c.id, valor: 1) } } label: { Label("Más de esto", systemImage: "heart") }
                    Button { Task { await radio.responderDJ(c.id, valor: -1) } } label: { Label("Menos de esto", systemImage: "forward") }
                }.buttonStyle(.bordered).font(.subheadline)
                Text("Se aplica a las próximas sesiones. No cambia tus Me gusta.").font(.caption).foregroundStyle(Tema.secundario)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func loQueSabe(_ p: PerfilDJ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Lo que Sci-Fi sabe de ti").font(.title2.weight(.heavy))
            grupo("A esta hora escuchas", p.aEstaHora)
            grupo("Tus artistas del año", p.artistas)
            grupo("Tus géneros", p.generos)
            grupo("Buscaste hace poco", p.busquedas)
            grupo("Le das saltar a", p.evitar)
            Text("\(p.reproducciones ?? 0) reproducciones este año. Cuanto más escuchas, mejor te conoce.")
                .font(.caption).foregroundStyle(Tema.secundario)
        }
    }

    @ViewBuilder private func grupo(_ titulo: String, _ l: [String]?) -> some View {
        if let l, !l.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(titulo.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(Tema.secundario)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(l.prefix(8)), id: \.self) { x in
                            Text(x).font(.footnote.weight(.semibold))
                                .padding(.horizontal, 11).padding(.vertical, 6)
                                .background(Capsule().fill(Color.purple.opacity(0.22)))
                                .foregroundStyle(Color(red: 0.85, green: 0.82, blue: 1))
                        }
                    }
                }
            }
        }
    }

    private var cabecera: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Con IA", systemImage: "sparkles")
                .font(.caption.weight(.bold))
                .padding(.horizontal, 11).padding(.vertical, 5)
                .background(Capsule().fill(.white.opacity(0.16)))
            Text("Estaciones").font(.system(size: 30, weight: .heavy))
            Text("Una estación de un artista, género o ánimo, con un locutor que presenta cada canción.")
                .font(.subheadline).foregroundStyle(.white.opacity(0.82))
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.7))
                TextField("", text: $semilla, prompt: Text("Drake, salsa, para entrenar…").foregroundStyle(.white.opacity(0.55)))
                    .submitLabel(.go)
                    .onSubmit { crear(semilla) }
            }
            .padding(.horizontal, 14).frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.14)))
            HStack(spacing: 8) {
                Menu {
                    ForEach(radio.voces) { v in Button(v.nombre) { voz = v.id } }
                } label: {
                    Label(radio.voces.first { $0.id == voz }?.nombre ?? "Voz", systemImage: "mic.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.1)))
                }
                Button { crear(semilla) } label: {
                    Label(creando ? "Creando…" : "Crear y escuchar", systemImage: "play.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16).frame(minHeight: 46)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white))
                }
                .disabled(creando)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(sugerencias, id: \.self) { s in
                        Button(s) { crear(s) }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(Capsule().fill(.white.opacity(0.13)))
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .background {
            ZStack {
                Color(red: 0.04, green: 0.04, blue: 0.08)
                AngularGradient(colors: [.purple, .pink, .orange, .mint, .cyan, .purple], center: .center)
                    .blur(radius: 50)
                    .scaleEffect(1.8)
                    .rotationEffect(.degrees(girar ? 360 : 0))
                    .opacity(0.9)
                LinearGradient(colors: [.black.opacity(0.3), .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .onAppear { withAnimation(.linear(duration: 18).repeatForever(autoreverses: false)) { girar = true } }
    }

    private func colores(_ texto: String) -> [Color] {
        var h = 0
        for u in texto.unicodeScalars { h = (h * 31 + Int(u.value)) % 360 }
        return [Color(hue: Double(h) / 360, saturation: 0.75, brightness: 0.95),
                Color(hue: Double((h + 55) % 360) / 360, saturation: 0.8, brightness: 0.7)]
    }

    private func tarjeta(_ e: EstacionRadio) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { Task { await radio.sonar(e) } } label: {
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(colors: colores(e.semilla), startPoint: .topLeading, endPoint: .bottomTrailing)
                    RadialGradient(colors: [.white.opacity(0.35), .clear], center: .topLeading, startRadius: 0, endRadius: 140)
                    Text(e.semilla)
                        .font(.system(size: 22, weight: .heavy))
                        .foregroundStyle(.white)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .shadow(color: .black.opacity(0.25), radius: 8)
                        .padding(14)
                    if radio.sonando?.id == e.id {
                        Ondas().frame(width: 30, height: 22).padding(14)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    Image(systemName: "play.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .background(.ultraThinMaterial, in: Circle())
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
            }
            .buttonStyle(.plain)
            Text(e.nombre).font(.subheadline.weight(.bold)).lineLimit(1)
            Text(e.descripcion ?? (e.locutor ? "Con locutor: \(e.vozNombre ?? "")" : "Sin locutor"))
                .font(.caption).foregroundStyle(Tema.secundario).lineLimit(2)
        }
        .contextMenu {
            Button { Task { await radio.sonar(e) } } label: { Label("Escuchar", systemImage: "play.fill") }
            Button { Task { await radio.cambiar(e, locutor: !e.locutor) } } label: {
                Label(e.locutor ? "Quitar el locutor" : "Poner el locutor", systemImage: e.locutor ? "mic.slash" : "mic")
            }
            Menu {
                ForEach(radio.voces) { v in Button(v.nombre) { Task { await radio.cambiar(e, voz: v.id) } } }
            } label: { Label("Voz del locutor", systemImage: "waveform") }
            Button(role: .destructive) { Task { await radio.borrar(e) } } label: { Label("Borrar estación", systemImage: "trash") }
        }
    }

    private func crear(_ texto: String) {
        let s = texto.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count >= 2, !creando else { return }
        creando = true
        Task {
            defer { creando = false }
            do {
                let e = try await radio.crear(s, voz: voz)
                semilla = ""
                await radio.sonar(e)
            } catch { Avisos.compartido.error(error) }
        }
    }
}

/// Barras animadas (ondas de radio).
struct Ondas: View {
    @State private var animar = false
    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(0..<5, id: \.self) { i in
                Capsule().fill(.white)
                    .frame(width: 3, height: animar ? CGFloat([18, 8, 22, 12, 16][i]) : CGFloat([6, 16, 8, 20, 6][i]))
                    .animation(.easeInOut(duration: 0.5 + Double(i) * 0.08).repeatForever(autoreverses: true), value: animar)
            }
        }
        .onAppear { animar = true }
    }
}

/// Aviso flotante «En el aire» mientras habla el DJ, con subtítulos de lo que dice.
struct AlAire: View {
    let nombre: String
    var texto = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Ondas().frame(width: 26, height: 16)
                Text(nombre.isEmpty ? "Sci-Fi" : nombre).font(.subheadline.weight(.bold)).lineLimit(1)
                Text("En el aire").font(.caption).opacity(0.85)
            }
            if !texto.isEmpty { Text(texto).font(.footnote.weight(.medium)).fixedSize(horizontal: false, vertical: true) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: 420, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LinearGradient(colors: [.purple.opacity(0.92), .pink.opacity(0.9)], startPoint: .leading, endPoint: .trailing)))
        .padding(.horizontal, 16)
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        .padding(.top, 6)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// Tarjeta de Sci-Fi en el inicio (navega con la misma ruta que el resto de la app).
struct BannerRadioIA: View {
    @State private var girar = false
    var body: some View {
        NavigationLink { RadioIAVista() } label: {
            HStack(spacing: 14) {
                Text("dj").font(.system(size: 44, weight: .black, design: .rounded)).tracking(-5).frame(width: 60, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text("DJ Sci-Fi").font(.headline.weight(.heavy))
                    Text("Tus favoritos y algo que aún no conoces. Entra a escuchar.").font(.caption).opacity(0.85).lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).opacity(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .foregroundStyle(Color(red: 0.06, green: 0.18, blue: 0.25))
            .background(LinearGradient(colors: [Color(red: 0.62, green: 0.88, blue: 0.84), Color(red: 0.38, green: 0.64, blue: 0.82)], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 22))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("inicio.dj")
        .accessibilityHint("Abre tu DJ personal y sus controles")
    }
}

/// Orbe de Sci-Fi: núcleo luminoso que late y anillos que giran (más rápido mientras «piensa»).
struct OrbeSciFi: View {
    var pensando: Bool
    @State private var giro = false
    @State private var latido = false
    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            ZStack {
                Circle().stroke(Color.cyan.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .padding(d * 0.1)
                    .rotationEffect(.degrees(giro ? 360 : 0))
                Ellipse().stroke(Color.purple.opacity(0.5), lineWidth: 1.5)
                    .frame(width: d, height: d * 0.32)
                    .rotationEffect(.degrees(giro ? -360 : 0))
                Ellipse().stroke(Color.pink.opacity(0.4), lineWidth: 1.5)
                    .frame(width: d * 0.32, height: d)
                    .rotationEffect(.degrees(giro ? 360 : 0))
                Circle()
                    .fill(RadialGradient(colors: [.white, Color(red: 0.78, green: 0.72, blue: 1), .purple, .pink, Color(red: 0.17, green: 0.06, blue: 0.36)],
                                         center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: d * 0.32))
                    .frame(width: d * 0.56, height: d * 0.56)
                    .shadow(color: .purple.opacity(0.7), radius: d * 0.12)
                    .shadow(color: .pink.opacity(0.4), radius: d * 0.25)
                    .scaleEffect(latido ? 1.07 : 1)
            }
            .frame(width: d, height: d)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            withAnimation(.linear(duration: pensando ? 1.6 : 8).repeatForever(autoreverses: false)) { giro = true }
            withAnimation(.easeInOut(duration: pensando ? 0.5 : 1.6).repeatForever(autoreverses: true)) { latido = true }
        }
        .id(pensando)
        .accessibilityHidden(true)
    }
}

/// Una estrella del fondo (posición relativa 0–1 y tamaño).
private struct Estrella {
    let x: CGFloat
    let y: CGFloat
    let lado: CGFloat
    let par: Bool
}

private func estrellasFijas() -> [Estrella] {
    var l: [Estrella] = []
    for i in 0..<40 {
        let x = CGFloat((i * 73) % 100) / 100
        let y = CGFloat((i * 37 + 11) % 100) / 100
        let lado = CGFloat(1 + (i % 3))
        l.append(Estrella(x: x, y: y, lado: lado, par: i % 2 == 0))
    }
    return l
}

/// Fondo de estrellas que titilan.
struct Estrellas: View {
    @State private var brillo = false
    private let puntos: [Estrella] = estrellasFijas()

    private func opacidad(_ e: Estrella) -> Double {
        if brillo { return e.par ? 0.25 : 0.8 }
        return e.par ? 0.8 : 0.25
    }

    var body: some View {
        GeometryReader { g in
            ForEach(0..<puntos.count, id: \.self) { i in
                let e = puntos[i]
                Circle()
                    .fill(Color.white)
                    .frame(width: e.lado, height: e.lado)
                    .position(x: g.size.width * e.x, y: g.size.height * e.y)
                    .opacity(opacidad(e))
            }
        }
        .onAppear { withAnimation(.easeInOut(duration: 3).repeatForever(autoreverses: true)) { brillo = true } }
        .allowsHitTesting(false)
    }
}
