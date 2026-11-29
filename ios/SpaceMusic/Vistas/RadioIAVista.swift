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
        .navigationTitle("Radio con IA")
        .navigationBarTitleDisplayMode(.inline)
        .task { await radio.cargar() }
        .overlay(alignment: .top) { if radio.alAire { AlAire(nombre: radio.sonando?.nombre ?? "") } }
        .animation(.spring(duration: 0.45), value: radio.alAire)
    }

    private var cabecera: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Con IA", systemImage: "sparkles")
                .font(.caption.weight(.bold))
                .padding(.horizontal, 11).padding(.vertical, 5)
                .background(Capsule().fill(.white.opacity(0.16)))
            Text("Radio con IA").font(.system(size: 34, weight: .heavy))
            Text("Pide un artista, un género o un ánimo. La IA elige las canciones de tu servidor y un locutor con voz natural presenta cada una.")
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

/// Aviso flotante «En el aire» mientras habla el locutor.
struct AlAire: View {
    let nombre: String
    var body: some View {
        HStack(spacing: 10) {
            Ondas().frame(width: 26, height: 16)
            Text("En el aire").font(.subheadline.weight(.bold))
            if !nombre.isEmpty { Text(nombre).font(.caption).opacity(0.85).lineLimit(1) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16).padding(.vertical, 9)
        .background(Capsule().fill(LinearGradient(colors: [.purple.opacity(0.9), .pink.opacity(0.9)], startPoint: .leading, endPoint: .trailing)))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        .padding(.top, 6)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// Tarjeta de la radio en el inicio.
struct BannerRadioIA: View {
    @State private var girar = false
    var body: some View {
        NavigationLink(value: Destino.radioIA) {
            HStack(spacing: 14) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 54, height: 54)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Radio con IA").font(.headline.weight(.heavy))
                    Text("Estaciones de tu artista favorito con un locutor de voz natural").font(.caption).opacity(0.85).lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).opacity(0.7)
            }
            .foregroundStyle(.white)
            .padding(16)
            .background {
                ZStack {
                    Color(red: 0.04, green: 0.04, blue: 0.08)
                    AngularGradient(colors: [.purple, .pink, .orange, .cyan, .purple], center: .center)
                        .blur(radius: 40).scaleEffect(2).rotationEffect(.degrees(girar ? 360 : 0)).opacity(0.85)
                    Color.black.opacity(0.4)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .onAppear { withAnimation(.linear(duration: 16).repeatForever(autoreverses: false)) { girar = true } }
    }
}
