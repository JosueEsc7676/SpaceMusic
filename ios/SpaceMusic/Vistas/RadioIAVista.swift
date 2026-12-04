import SwiftUI
// 3.55: pantalla principal de Nova = sesión, fila «Voz de Nova» (VocesNovaVista) y estaciones en carrusel.

/// Radio con IA (diseño como el de la web): portada animada «Con IA», campo para pedir un artista/género/ánimo,
/// sugerencias de un toque y las estaciones como tarjetas de colores. Al tocar una suena con su locutor.
struct RadioIAVista: View {
    @State private var radio = RadioIA.compartida
    @State private var semilla = ""
    @State private var voz = "es-MX-JorgeNeural"
    @State private var creando = false
    @State private var verPedido = false
    @State private var verAjustes = false

    private let sugerencias = ["Bad Bunny", "Drake", "Reguetón", "Para entrenar", "Románticas", "Salsa", "Corridos", "Para estudiar", "Fiesta", "De los 80"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                djHero
                respuestasDJ
                filaVoz
                estaciones
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 120)
        }
        .navigationTitle("Nova")
        .navigationBarTitleDisplayMode(.inline)
        .task { await radio.cargar(); await radio.cargarDJ() }
        .animation(.spring(duration: 0.45), value: radio.alAire)
    }

    /// Tarjeta de Nova: sencilla, un solo color de acento, estado claro y botones grandes.
    private var djHero: some View {
        let r = Reproductor.compartido
        let suena = radio.djActivo && r.contexto == "dj"
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(Tema.novaOscuro)
                    OndasDJ(activa: suena || radio.djPreparando || radio.alAire, color: Tema.nova).frame(width: 30, height: 24)
                }.frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 0) {
                    Text("DJ CON IA").font(.caption.weight(.bold)).tracking(1).foregroundStyle(Tema.nova)
                    Text("Nova").font(.system(size: 32, weight: .heavy))
                }
                Spacer()
                Button { verAjustes = true } label: {
                    Image(systemName: "slider.horizontal.3").font(.headline).frame(width: 42, height: 42)
                        .background(Circle().stroke(.white.opacity(0.15)))
                }.buttonStyle(.plain).accessibilityLabel("Ajustes del DJ")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(radio.djPreparando ? "Preparando…" : radio.alAire ? "Nova está hablando" : suena ? (r.actual?.nombre ?? "Sonando con Nova") : "Lista para empezar")
                    .font(.headline).lineLimit(1)
                Text(radio.djPreparando ? radio.estadoPreparacionDJ : radio.alAire ? radio.djTexto : suena ? (r.actual?.artista ?? "") : "Toca «Escuchar» y Nova arma tu sesión con lo que te gusta.")
                    .font(.subheadline).foregroundStyle(Tema.secundario).lineLimit(3)
            }
            HStack(spacing: 10) {
                Button {
                    if radio.djPreparando { radio.cancelarPreparacionDJ() }
                    else if suena { r.alternar() }
                    else { Task { await radio.escucharDJ() } }
                } label: {
                    Label(radio.djPreparando ? "Cancelar" : (suena && r.quiereReproducir ? "Pausar" : (suena ? "Seguir" : "Escuchar")),
                          systemImage: radio.djPreparando ? "xmark" : (suena && r.quiereReproducir ? "pause.fill" : "play.fill"))
                        .font(.headline).foregroundStyle(Color(red: 0.02, green: 0.13, blue: 0.11))
                        .padding(.horizontal, 22).frame(height: 46)
                        .background(Capsule().fill(Tema.nova))
                }.buttonStyle(.plain).accessibilityIdentifier("dj.escuchar")
                if suena {
                    Button { Task { await radio.cambiarOnda() } } label: { Label("Otra onda", systemImage: "shuffle") }.buttonStyle(BotonVidrio())
                }
                Button { verPedido = true } label: { Label("Pedir", systemImage: "mic.fill") }.buttonStyle(BotonVidrio())
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Tema.superficieNova))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(suena || radio.djPreparando ? Tema.nova.opacity(0.5) : .white.opacity(0.08), lineWidth: 1))
        .sheet(isPresented: $verPedido) { PedidoDJHoja() }
        .sheet(isPresented: $verAjustes) { AjustesDJHoja() }
    }

    /// Una sola fila con la voz actual: abre «Voz de Nova» (voces, voz en el iPhone y pronunciación).
    private var filaVoz: some View {
        let actual = radio.vocesDJ.first { $0.id == radio.vozDJ }?.nombre.components(separatedBy: " · ").first ?? "Elegir"
        return NavigationLink { VocesNovaVista() } label: {
            HStack(spacing: 12) {
                Image(systemName: "waveform").font(.headline).foregroundStyle(Tema.nova)
                    .frame(width: 40, height: 40).background(Circle().fill(Tema.novaOscuro))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Voz de Nova").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    Text(actual).font(.caption).foregroundStyle(Tema.secundario)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Tema.secundario)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Tema.superficieNova))
        }
        .buttonStyle(.plain)
    }

    /// Estaciones: crear (campo + ideas) y tus estaciones en una fila que se desliza.
    private var estaciones: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Estaciones").font(.title2.weight(.bold))
            HStack(spacing: 8) {
                TextField("", text: $semilla, prompt: Text("Artista, género o ánimo").foregroundStyle(.white.opacity(0.45)))
                    .submitLabel(.go).onSubmit { crear(semilla) }
                    .padding(.horizontal, 14).frame(height: 46)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Tema.superficieNova))
                Button { crear(semilla) } label: {
                    Image(systemName: creando ? "hourglass" : "plus").font(.headline)
                        .foregroundStyle(Color(red: 0.02, green: 0.13, blue: 0.11))
                        .frame(width: 46, height: 46).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Tema.nova))
                }.buttonStyle(.plain).disabled(creando).accessibilityLabel("Crear estación")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(sugerencias, id: \.self) { s in
                        Button(s) { crear(s) }.font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .overlay(Capsule().stroke(.white.opacity(0.15)))
                    }
                }
            }
            if radio.estaciones.isEmpty {
                Text("Todavía no tienes estaciones. Escribe un artista o toca una idea.").font(.footnote).foregroundStyle(Tema.secundario)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(radio.estaciones) { e in tarjeta(e).frame(width: 140) }
                    }
                }
            }
        }
        .buttonStyle(.plain)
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

/// Fondo del DJ: liso, con un toque del color de Nova (sin animación: no gasta batería ni frena los toques).
struct FondoDJ: View {
    var rapido = false
    var body: some View {
        ZStack {
            Color(red: 0.07, green: 0.07, blue: 0.08)
            LinearGradient(colors: [Tema.nova.opacity(rapido ? 0.16 : 0.1), .clear], startPoint: .top, endPoint: .center)
        }
    }
}

/// Barras de sonido del DJ (solo se mueven mientras Nova está activa).
struct OndasDJ: View {
    var activa = false
    var color: Color = .white
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !activa)) { t in
            let x = t.date.timeIntervalSinceReferenceDate * 5
            GeometryReader { g in
                let n = 5, ancho = g.size.width / CGFloat(n * 2 - 1)
                HStack(spacing: ancho) {
                    ForEach(0..<n, id: \.self) { i in
                        Capsule().fill(color)
                            .frame(width: ancho, height: g.size.height * (activa ? 0.3 + 0.7 * abs(sin(x + Double(i) * 0.7)) : 0.35))
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.accessibilityHidden(true)
    }
}

/// Tarjeta de una voz de Nova: elegir (marca al instante) y «Escuchar» con estado (preparando / sonando / detener).
struct TarjetaVozNova: View {
    let voz: VozRadio
    @State private var radio = RadioIA.compartida
    private var partes: [String] { voz.nombre.replacingOccurrences(of: " · español · Supertonic", with: " · voz local").components(separatedBy: " · ") }
    var body: some View {
        let elegida = radio.vozDJ == voz.id
        let preparando = radio.vozPreparando == voz.id
        let sonando = radio.vozSonando == voz.id
        VStack(alignment: .leading, spacing: 10) {
            Button { Task { await radio.cambiarVozDJ(voz.id) } } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: elegida ? "checkmark.circle.fill" : "circle")
                        .font(.title3).foregroundStyle(elegida ? Tema.nova : .white.opacity(0.3))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(partes.first ?? voz.nombre).font(.subheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                        Text(partes.dropFirst().joined(separator: " · ")).font(.caption).foregroundStyle(Tema.secundario).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(elegida ? .isSelected : [])
            Button { Task { await radio.probarVozDJ(voz.id) } } label: {
                HStack(spacing: 6) {
                    if preparando { ProgressView().controlSize(.mini).tint(.white) } else { Image(systemName: sonando ? "stop.fill" : "play.fill").font(.caption) }
                    Text(preparando ? "Preparando…" : sonando ? "Detener" : "Escuchar").font(.footnote.weight(.semibold))
                }
                .foregroundStyle(sonando ? Color(red: 0.02, green: 0.13, blue: 0.11) : .white)
                .padding(.horizontal, 14).frame(height: 34)
                .background(Capsule().fill(sonando ? Tema.nova : .white.opacity(0.1)))
            }.buttonStyle(.plain)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(elegida ? Tema.nova.opacity(0.1) : Tema.superficieNova))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(elegida ? Tema.nova : .white.opacity(0.08), lineWidth: 1.5))
        .animation(.easeOut(duration: 0.2), value: elegida)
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
                            Button { Task { await radio.probarVozDJ(v.id) } } label: {
                                Image(systemName: radio.vozSonando == v.id ? "stop.circle" : radio.vozPreparando == v.id ? "hourglass" : "play.circle")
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
                    })).tint(Tema.nova)
                    HStack {
                        Button { Task { await radio.probarVozLocal() } } label: {
                            HStack(spacing: 6) {
                                if radio.vozPreparando == "local" { ProgressView().controlSize(.mini) } else { Image(systemName: "play.fill") }
                                Text(radio.vozPreparando == "local" ? "Generando…" : "Escuchar")
                            }
                        }.buttonStyle(.bordered).disabled(radio.vozPreparando == "local")
                        Spacer()
                        Button(role: .destructive) { local.borrar() } label: { Text("Borrar (libera espacio)") }.font(.footnote)
                    }
                } else if local.descargando {
                    ProgressView(value: local.progreso).tint(Tema.nova)
                    HStack {
                        Text(local.estadoDescarga.isEmpty ? "Descargando…" : local.estadoDescarga).font(.footnote).monospacedDigit()
                        Spacer()
                        Text("\(Int(local.progreso * 100)) %").font(.footnote.weight(.bold)).monospacedDigit()
                    }
                    Text("Puedes salir de esta pantalla; sigue descargando mientras la app esté abierta.").font(.caption).foregroundStyle(.secondary)
                    Button("Cancelar") { local.cancelar() }.font(.footnote)
                } else {
                    Button { local.descargar() } label: {
                        Label(local.tamanoTotal > 0 ? "Descargar la voz (\(ByteCountFormatter.string(fromByteCount: local.tamanoTotal, countStyle: .file)))" : "Descargar la voz", systemImage: "arrow.down.circle.fill")
                            .font(.headline).foregroundStyle(Color(red: 0.02, green: 0.13, blue: 0.11))
                            .frame(maxWidth: .infinity).frame(height: 46)
                            .background(Capsule().fill(Tema.nova))
                    }.buttonStyle(.plain)
                    Text("Se descarga una sola vez desde tu servidor. Mejor con Wi-Fi.").font(.caption).foregroundStyle(.secondary)
                }
                if let e = local.error, !local.descargando { Label(e, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange) }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Tema.superficieNova))
        }
        .task { if !local.instalada { await local.consultarTamano() } }
    }
}

/// «Voz de Nova»: elegir y escuchar cada voz, la voz generada en el iPhone y la pronunciación (antes todo estaba en la página principal).
struct VocesNovaVista: View {
    @State private var radio = RadioIA.compartida
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Toca una voz para elegirla. «Escuchar» pone una muestra corta.").font(.footnote).foregroundStyle(Tema.secundario)
                    if let a = radio.avisoGemini { Label(a, systemImage: "clock").font(.footnote).foregroundStyle(.yellow) }
                    if radio.vocesDJ.isEmpty { HStack { ProgressView(); Text("Cargando voces…").font(.subheadline).foregroundStyle(Tema.secundario) } }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 10)], spacing: 10) {
                        ForEach(radio.vocesDJ) { v in TarjetaVozNova(voz: v) }
                    }
                }
                VozEnIphoneSeccion()
                NavigationLink { PronunciacionNovaVista() } label: {
                    HStack {
                        Label("Mejorar pronunciación", systemImage: "character.bubble").foregroundStyle(.white)
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Tema.secundario)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Tema.superficieNova))
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 16).padding(.bottom, 120)
        }
        .navigationTitle("Voz de Nova")
        .navigationBarTitleDisplayMode(.inline)
        .task { await radio.cargarDJ() }
    }
}

/// Correcciones personales: no modifica pesos ni descarga otro modelo.
struct PronunciacionNovaVista: View {
    @State private var palabra = ""
    @State private var sonido = ""
    @State private var reglas = UserDefaults.standard.dictionary(forKey: "novaPronunciaciones") as? [String: String] ?? [:]
    var body: some View {
        Form {
            Section("Enséñale cómo pronunciar") {
                Text("Guarda cómo debe leer tu nombre, un artista o una palabra. Se aplicará a las próximas intervenciones de la voz descargada.").font(.footnote)
                TextField("Palabra o nombre", text: $palabra).autocorrectionDisabled()
                TextField("Cómo debe sonar", text: $sonido).autocorrectionDisabled()
                Button("Guardar pronunciación") {
                    let p = palabra.trimmingCharacters(in: .whitespacesAndNewlines)
                    let s = sonido.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !p.isEmpty, !s.isEmpty, reglas.count < 100 || reglas[p] != nil else { return }
                    reglas[p] = s; UserDefaults.standard.set(reglas, forKey: "novaPronunciaciones")
                    palabra = ""; sonido = ""
                }.disabled(palabra.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sonido.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || palabra.count > 80 || sonido.count > 120)
            }
            Section("Tus correcciones") {
                if reglas.isEmpty { Text("Todavía no hay correcciones").foregroundStyle(.secondary) }
                ForEach(reglas.keys.sorted(), id: \.self) { p in
                    HStack { VStack(alignment: .leading) { Text(p); Text(reglas[p] ?? "").foregroundStyle(.secondary) }; Spacer(); Button(role: .destructive) { reglas.removeValue(forKey: p); UserDefaults.standard.set(reglas, forKey: "novaPronunciaciones") } label: { Image(systemName: "trash") }.accessibilityLabel("Eliminar corrección de " + p) }
                }
            }
        }.navigationTitle("Pronunciación")
    }
}
