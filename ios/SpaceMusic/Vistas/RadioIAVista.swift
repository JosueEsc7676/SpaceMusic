import SwiftUI

/// Radio con IA (diseño como el de la web): portada animada «Con IA», campo para pedir un artista/género/ánimo,
/// sugerencias de un toque y las estaciones como tarjetas de colores. Al tocar una suena con su locutor.
struct RadioIAVista: View {
    @State private var radio = RadioIA.compartida
    @State private var semilla = ""
    @State private var voz = "es-MX-JorgeNeural"
    @State private var creando = false
    @State private var girar = false
    @State private var verPedido = false
    @State private var verAjustes = false

    private let sugerencias = ["Bad Bunny", "Drake", "Reguetón", "Para entrenar", "Románticas", "Salsa", "Corridos", "Para estudiar", "Fiesta", "De los 80"]
    private let columnas = [GridItem(.adaptive(minimum: 150), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                djHero
                respuestasDJ
                vocesVisibles
                VozEnIphoneSeccion()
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
        .navigationTitle("Nova")
        .navigationBarTitleDisplayMode(.inline)
        .task { await radio.cargar(); await radio.cargarDJ() }
        .overlay(alignment: .top) { if radio.alAire { AlAire(nombre: radio.sonando?.nombre ?? "Nova", texto: radio.djTexto) } }
        .animation(.spring(duration: 0.45), value: radio.alAire)
    }

    /// Nova como el DJ de Spotify: fondo vivo, «DJ», un botón grande para escuchar, «Cambiar de onda» y «Pídele algo».
    private var djHero: some View {
        VStack(spacing: 18) {
            HStack {
                Text("DJ").font(.system(size: 20, weight: .black)).padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 10))
                Spacer()
                Button { verAjustes = true } label: {
                    Image(systemName: "slider.horizontal.3").font(.headline).frame(width: 42, height: 42).background(.white.opacity(0.16), in: Circle())
                }.accessibilityLabel("Ajustes del DJ")
            }
            Spacer(minLength: 20)
            OndasDJ(activa: radio.djActivo || radio.djPreparando).frame(height: 70)
            Text("Nova").font(.system(size: 52, weight: .heavy)).tracking(-1).minimumScaleFactor(0.6)
            Text("Tu DJ personal con IA. Pone tus favoritas y lo que todavía no conoces, y te cuenta por qué.")
                .font(.body).multilineTextAlignment(.center).opacity(0.88)
            Spacer(minLength: 10)
            HStack(spacing: 12) {
                Button {
                    if radio.djPreparando { radio.cancelarPreparacionDJ() }
                    else if radio.djActivo && Reproductor.compartido.contexto == "dj" { Reproductor.compartido.alternar() }
                    else { Task { await radio.escucharDJ() } }
                } label: {
                    Image(systemName: radio.djPreparando ? "xmark" : (radio.djActivo && Reproductor.compartido.contexto == "dj" && Reproductor.compartido.quiereReproducir ? "pause.fill" : "play.fill"))
                        .font(.system(size: 28, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 72, height: 72).background(.white, in: Circle()).shadow(color: .black.opacity(0.4), radius: 16, y: 8)
                }.accessibilityIdentifier("dj.escuchar").accessibilityLabel(radio.djPreparando ? "Cancelar" : "Escuchar a Nova")
                if radio.djActivo && Reproductor.compartido.contexto == "dj" {
                    Button { Task { await radio.cambiarOnda() } } label: { Label("Cambiar de onda", systemImage: "shuffle") }
                        .buttonStyle(BotonVidrio())
                }
            }
            Button { verPedido = true } label: { Label("Pídele algo", systemImage: "mic.fill") }.buttonStyle(BotonVidrio())
            if radio.djPreparando { Text(radio.estadoPreparacionDJ).font(.footnote).opacity(0.85) }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 420).padding(.vertical, 18).padding(.horizontal, 20)
        .background { FondoDJ(rapido: radio.djActivo || radio.djPreparando) }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .sheet(isPresented: $verPedido) { PedidoDJHoja() }
        .sheet(isPresented: $verAjustes) { AjustesDJHoja() }
    }

    /// Voces de Nova a la vista: elegir con un toque y escuchar una muestra.
    private var vocesVisibles: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Voz").font(.title2.weight(.bold))
            if let a = radio.avisoGemini { Label(a, systemImage: "clock").font(.footnote).foregroundStyle(.yellow) }
            VStack(spacing: 0) {
                ForEach(Array(radio.vocesDJ.enumerated()), id: \.offset) { k, v in
                    HStack(spacing: 12) {
                        Button { Task { await radio.cambiarVozDJ(v.id) } } label: {
                            HStack(spacing: 12) {
                                Image(systemName: radio.vozDJ == v.id ? "largecircle.fill.circle" : "circle").foregroundStyle(radio.vozDJ == v.id ? Color.accentColor : .secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(v.nombre.components(separatedBy: " · ").first ?? v.nombre).font(.subheadline.weight(.semibold))
                                    Text(v.nombre.replacingOccurrences(of: " · español · Supertonic", with: " · voz local").components(separatedBy: " · ").dropFirst().joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Button { Task { if v.id == "telefono" { await radio.probarVozTelefono() } else { await radio.cambiarVozDJ(v.id); await radio.probarVozDJ() } } } label: {
                            Image(systemName: "play.fill").font(.footnote).frame(width: 36, height: 36).background(Circle().fill(Color.white.opacity(0.08)))
                        }.buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .overlay(alignment: .top) { if k > 0 { Divider().padding(.leading, 46) } }
                }
            }
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.05)))
        }
    }

    private var respuestasDJ: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let c = Reproductor.compartido.actual, Reproductor.compartido.contexto == "dj" {
                HStack(spacing: 12) {
                    ImagenRemota(ruta: c.portadaUrl, icono: "music.note").frame(width: 60, height: 60).clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(radio.alAire ? "Nova está hablando" : "Sonando con Nova").font(.caption.weight(.bold)).foregroundStyle(Tema.secundario)
                        Text(c.nombre).font(.headline).lineLimit(1)
                        Text(c.artista).font(.subheadline).foregroundStyle(Tema.secundario).lineLimit(1)
                    }
                }
                HStack {
                    Button { Task { await radio.responderDJ(c.id, valor: 1) } } label: { Label("Más de esto", systemImage: "heart") }
                    Button { Task { await radio.responderDJ(c.id, valor: -1) } } label: { Label("Menos de esto", systemImage: "forward") }
                }.buttonStyle(.bordered).font(.subheadline)
                if !radio.sesionBloques.isEmpty {
                    Text("Tu sesión").font(.title2.weight(.heavy)).padding(.top, 6)
                    ForEach(Array(radio.sesionBloques.enumerated()), id: \.offset) { _, b in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(b.tema).font(.headline)
                            Text(b.texto).font(.subheadline).foregroundStyle(Tema.secundario)
                            ForEach(b.canciones) { x in
                                HStack(spacing: 10) {
                                    ImagenRemota(ruta: x.portadaUrl, icono: "music.note").frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8))
                                    VStack(alignment: .leading) {
                                        Text(x.nombre).font(.subheadline.weight(.semibold)).lineLimit(1)
                                            .foregroundStyle(Reproductor.compartido.actual?.id == x.id ? Color.accentColor : Tema.texto)
                                        Text(x.artista).font(.caption).foregroundStyle(Tema.secundario).lineLimit(1)
                                    }
                                }
                            }
                        }.padding(.bottom, 8)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Toca y escucha: una sesión con lo que escuchas, a qué hora y lo que buscas.", systemImage: "play.fill")
                    Label("Cambia de onda con el botón DJ del reproductor.", systemImage: "shuffle")
                    Label("Pídele algo: «algo para entrenar», «corridos tristes».", systemImage: "mic.fill")
                }.font(.subheadline).foregroundStyle(Tema.secundario)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func loQueSabe(_ p: PerfilDJ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Lo que Nova sabe de ti").font(.title2.weight(.heavy))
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
                Text(nombre.isEmpty ? "Nova" : nombre).font(.subheadline.weight(.bold)).lineLimit(1)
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

/// Tarjeta de Nova en el inicio (navega con la misma ruta que el resto de la app).
struct BannerRadioIA: View {
    @State private var girar = false
    var body: some View {
        NavigationLink { RadioIAVista() } label: {
            HStack(spacing: 14) {
                Text("dj").font(.system(size: 44, weight: .black, design: .rounded)).tracking(-5).frame(width: 60, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text("DJ Nova").font(.headline.weight(.heavy))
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

/// Orbe de Nova: núcleo luminoso que late y anillos que giran (más rápido mientras «piensa»).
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

// MARK: - DJ como Spotify

/// Fondo vivo del DJ: manchas de color que flotan (más rápido mientras suena).
struct FondoDJ: View {
    var rapido = false
    var body: some View {
        TimelineView(.animation) { t in
            let x = t.date.timeIntervalSinceReferenceDate / (rapido ? 6 : 14)
            ZStack {
                Color(red: 0.11, green: 0.11, blue: 0.12)
                Circle().fill(Color(red: 0.13, green: 0.83, blue: 0.93).opacity(0.22)).frame(width: 320).blur(radius: 80)
                    .offset(x: -110 + sin(x) * 50, y: -200 + cos(x * 0.8) * 40)
                Circle().fill(Color(red: 0.55, green: 0.36, blue: 0.96).opacity(0.22)).frame(width: 340).blur(radius: 80)
                    .offset(x: 120 + cos(x * 0.9) * 50, y: 20 + sin(x * 1.1) * 50)
                Circle().fill(Color(red: 0.93, green: 0.28, blue: 0.6).opacity(0.14)).frame(width: 300).blur(radius: 80)
                    .offset(x: -60 + sin(x * 1.2) * 40, y: 240 + cos(x) * 40)
            }
        }
    }
}

/// Barras de sonido del DJ.
struct OndasDJ: View {
    var activa = false
    var body: some View {
        TimelineView(.animation) { t in
            let x = t.date.timeIntervalSinceReferenceDate * (activa ? 5 : 2)
            HStack(spacing: 6) {
                ForEach(0..<9, id: \.self) { i in
                    Capsule().fill(.white).frame(width: 8, height: 18 + 50 * abs(sin(x + Double(i) * 0.7)))
                }
            }.frame(maxHeight: .infinity)
        }.accessibilityHidden(true)
    }
}

struct BotonVidrio: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(.white)
            .padding(.horizontal, 18).frame(minHeight: 46)
            .background(.ultraThinMaterial, in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
    }
}

/// «Pídele algo a Nova»: texto (o dictado del teclado) e ideas de un toque.
struct PedidoDJHoja: View {
    @Environment(\.dismiss) private var cerrar
    @State private var texto = ""
    @FocusState private var foco: Bool
    private let ideas = ["Algo para entrenar", "Reguetón viejo", "Para concentrarme", "Sorpréndeme", "Mis favoritas de siempre", "Algo tranquilo para dormir", "Corridos", "Música para manejar de noche"]
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    TextField("Algo para entrenar, reguetón viejo…", text: $texto)
                        .textFieldStyle(.roundedBorder).focused($foco).submitLabel(.send)
                        .onSubmit { enviar(texto) }
                    Button { enviar(texto) } label: { Image(systemName: "arrow.up.circle.fill").font(.title) }
                        .disabled(texto.trimmingCharacters(in: .whitespaces).count < 2)
                }
                Text("Toca el micrófono del teclado para dictar.").font(.caption).foregroundStyle(Tema.secundario)
                FlowLayoutIdeas(ideas: ideas) { enviar($0) }
                Spacer()
            }
            .padding()
            .navigationTitle("Pídele algo a Nova")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { cerrar() } } }
            .onAppear { foco = true }
        }
        .presentationDetents([.medium, .large])
    }
    private func enviar(_ t: String) {
        cerrar()
        Task { await RadioIA.compartida.pedir(t) }
    }
}

private struct FlowLayoutIdeas: View {
    let ideas: [String]
    let alTocar: (String) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(ideas, id: \.self) { i in
                Button(i) { alTocar(i) }.buttonStyle(.bordered).font(.subheadline).lineLimit(1)
            }
        }
    }
}

/// Ajustes del DJ: voz (Gemini, local o del iPhone) y lo que sabe de ti.
struct AjustesDJHoja: View {
    @Environment(\.dismiss) private var cerrar
    @State private var radio = RadioIA.compartida
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(radio.vocesDJ) { v in
                        HStack {
                            Button { Task { await radio.cambiarVozDJ(v.id) } } label: {
                                HStack {
                                    Image(systemName: radio.vozDJ == v.id ? "checkmark.circle.fill" : "circle").foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading) {
                                        Text(v.nombre.components(separatedBy: " · ").first ?? v.nombre).foregroundStyle(Tema.texto)
                                        Text(v.nombre.components(separatedBy: " · ").dropFirst().joined(separator: " · ")).font(.caption).foregroundStyle(Tema.secundario)
                                    }
                                }
                            }.buttonStyle(.borderless)
                            Spacer()
                            Button { Task { if v.id == "telefono" { await radio.probarVozTelefono() } else { await radio.cambiarVozDJ(v.id); await radio.probarVozDJ() } } } label: {
                                Image(systemName: "play.circle")
                            }.buttonStyle(.borderless)
                        }
                    }
                    if let a = radio.avisoGemini { Label(a, systemImage: "clock").font(.footnote).foregroundStyle(.yellow) }
                } header: { Text("Voz de la DJ") } footer: {
                    Text("«Voz de tu teléfono» no usa el servidor: el texto llega y tu iPhone lo lee. Para más naturalidad, descarga una voz mejorada en Ajustes › Accesibilidad › Contenido leído › Voces › Español.")
                }
                if let p = radio.perfil {
                    Section("Cómo elige tu música") {
                        fila("A esta hora escuchas", p.aEstaHora)
                        fila("Tus artistas del año", p.artistas)
                        fila("Tus géneros", p.generos)
                        fila("Buscaste hace poco", p.busquedas)
                    }
                }
            }
            .navigationTitle("Ajustes de Nova")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { cerrar() } } }
            .task { await radio.cargarDJ() }
        }
    }
    @ViewBuilder private func fila(_ t: String, _ l: [String]?) -> some View {
        if let l, !l.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(t).font(.caption).foregroundStyle(Tema.secundario)
                Text(l.prefix(6).joined(separator: " · ")).font(.subheadline)
            }
        }
    }
}

/// «Voz de Nova en tu iPhone»: descarga los modelos de Supertonic (una vez) y Nova habla generando la voz en el teléfono.
struct VozEnIphoneSeccion: View {
    @State private var local = VozNovaLocal.compartida
    @State private var radio = RadioIA.compartida
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Voz en tu iPhone").font(.title2.weight(.bold))
            Text("Nova genera su voz aquí mismo, sin cargar al servidor y aunque el servidor esté ocupado.").font(.footnote).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) {
                if local.instalada {
                    Picker("Voz", selection: $local.estilo) { ForEach(VozNovaLocal.estilos) { Text($0.nombre).tag($0.id) } }
                        .pickerStyle(.segmented)
                    Toggle("Usar esta voz para Nova", isOn: Binding(get: { local.activa && radio.vozDJ == "telefono" }, set: { on in
                        local.activa = on
                        Task { await radio.cambiarVozDJ(on ? "telefono" : "supertonic-f3") }
                    }))
                    HStack {
                        Button { Task { await radio.probarVozLocal() } } label: { Label("Escuchar", systemImage: "play.fill") }.buttonStyle(.bordered)
                        Spacer()
                        Button(role: .destructive) { local.borrar() } label: { Text("Borrar (libera espacio)") }.font(.footnote)
                    }
                } else if local.descargando {
                    ProgressView(value: local.progreso) { Text("Descargando la voz… \(Int(local.progreso * 100)) %").font(.footnote) }
                    Button("Cancelar") { local.cancelar() }.font(.footnote)
                } else {
                    Button { local.descargar() } label: {
                        Label(local.tamanoTotal > 0 ? "Descargar la voz (\(ByteCountFormatter.string(fromByteCount: local.tamanoTotal, countStyle: .file)))" : "Descargar la voz", systemImage: "arrow.down.circle.fill")
                    }.buttonStyle(.borderedProminent)
                    Text("Se descarga una sola vez desde tu servidor. Mejor con Wi-Fi.").font(.caption).foregroundStyle(.secondary)
                    if let e = local.error { Text(e).font(.caption).foregroundStyle(.red) }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.05)))
        }
        .task { if !local.instalada { await local.consultarTamano() } }
    }
}
