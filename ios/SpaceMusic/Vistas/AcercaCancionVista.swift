import SwiftUI
import AVFoundation

/// «Acerca de la canción» (estilo Sci-Fi): fondo cósmico con la portada desenfocada (contenido dentro de la pantalla),
/// portada con halo de neón, y el texto de la IA en dos tarjetas de vidrio («De qué trata» y «Contexto»), con un botón
/// para escucharlo con la voz natural.
struct AcercaCancionVista: View {
    let cancion: Cancion
    @Environment(\.dismiss) private var cerrar
    @State private var texto: String?
    @State private var error: String?
    @State private var voz: AVAudioPlayer?
    @State private var leyendo = false
    @State private var cargandoVoz = false
    @State private var brillo = false

    private var parrafos: [String] {
        (texto ?? "").components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        GeometryReader { g in
            ScrollView {
                VStack(spacing: 18) {
                    portada
                    VStack(spacing: 6) {
                        Label("Acerca de la canción", systemImage: "sparkles")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(Capsule().fill(LinearGradient(colors: [.purple, .pink], startPoint: .leading, endPoint: .trailing)))
                        Text(cancion.nombre)
                            .font(.system(size: 28, weight: .black))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(LinearGradient(colors: [.white, Color(red: 0.85, green: 0.8, blue: 1)], startPoint: .top, endPoint: .bottom))
                        Text(subtitulo).font(.callout).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                    }
                    botonOir
                    if texto != nil {
                        if let primero = parrafos.first { tarjeta("De qué trata", icono: "text.quote", texto: primero) }
                        if parrafos.count > 1 { tarjeta("Contexto", icono: "clock.arrow.circlepath", texto: parrafos.dropFirst().joined(separator: "\n\n")) }
                    } else if let error {
                        Text(error).font(.body).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                    } else {
                        VStack(spacing: 10) {
                            OrbeSciFi(pensando: true).frame(width: 70, height: 70)
                            Text("La IA está escuchando la canción…").font(.footnote).foregroundStyle(.white.opacity(0.7))
                        }
                        .padding(.top, 10)
                    }
                    Label("Escrito por IA a partir de la letra y de lo que se sabe de la canción. Puede tener errores.", systemImage: "info.circle")
                        .font(.caption2).foregroundStyle(.white.opacity(0.5))
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }
                .frame(width: max(0, g.size.width - 40))
                .padding(.horizontal, 20)
                .padding(.top, 56)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(.white)
        .background { fondo.ignoresSafeArea() }
        .overlay(alignment: .top) {
            Button { voz?.stop(); cerrar() } label: {
                Image(systemName: "chevron.down").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 46, height: 30).background(.ultraThinMaterial, in: Capsule())
            }
            .padding(.top, 8)
            .accessibilityLabel("Cerrar")
        }
        .task { await cargar() }
        .onAppear { withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { brillo = true } }
        .onDisappear { voz?.stop() }
    }

    private var subtitulo: String {
        [cancion.artista, cancion.album == "Single" ? nil : cancion.album, cancion.anio.map(String.init)].compactMap { $0 }.joined(separator: " · ")
    }

    /// Fondo: negro espacial, la portada muy desenfocada (recortada a la pantalla) y estrellas.
    private var fondo: some View {
        GeometryReader { g in
            ZStack {
                Color(red: 0.02, green: 0.01, blue: 0.05)
                ImagenRemota(ruta: cancion.portadaUrl)
                    .frame(width: g.size.width, height: g.size.height)
                    .clipped()
                    .blur(radius: 70)
                    .saturation(1.6)
                    .opacity(0.55)
                RadialGradient(colors: [Color.purple.opacity(0.35), .clear], center: .top, startRadius: 0, endRadius: g.size.height * 0.6)
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                Estrellas()
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
    }

    private var portada: some View {
        Portada(ruta: cancion.portadaUrl, tamano: 230, radio: 26)
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
                .stroke(LinearGradient(colors: [.cyan, .purple, .pink], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2)
                .opacity(0.8))
            .shadow(color: .purple.opacity(brillo ? 0.75 : 0.4), radius: brillo ? 34 : 22)
            .shadow(color: .cyan.opacity(0.25), radius: 50)
            .rotation3DEffect(.degrees(brillo ? 4 : -4), axis: (x: 0.4, y: 1, z: 0))
    }

    private var botonOir: some View {
        Button { Task { await oir() } } label: {
            HStack(spacing: 10) {
                if leyendo { Ondas().frame(width: 24, height: 16) } else { Image(systemName: cargandoVoz ? "hourglass" : "play.fill") }
                Text(leyendo ? "Pausar" : (cargandoVoz ? "Preparando la voz…" : "Escuchar"))
            }
            .font(.subheadline.weight(.heavy))
            .foregroundStyle(Color(red: 0.05, green: 0.02, blue: 0.1))
            .padding(.horizontal, 22).frame(height: 46)
            .background(Capsule().fill(LinearGradient(colors: [Color(red: 0.56, green: 0.85, blue: 1), Color(red: 0.78, green: 0.72, blue: 1), Color(red: 1, green: 0.55, blue: 0.78)],
                                                      startPoint: .leading, endPoint: .trailing)))
            .shadow(color: .purple.opacity(0.45), radius: 14, y: 6)
        }
        .disabled(texto == nil || cargandoVoz)
        .opacity(texto == nil ? 0.4 : 1)
    }

    private func tarjeta(_ titulo: String, icono: String, texto: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(titulo.uppercased(), systemImage: icono)
                .font(.caption.weight(.heavy))
                .foregroundStyle(LinearGradient(colors: [.cyan, Color(red: 0.85, green: 0.72, blue: 1)], startPoint: .leading, endPoint: .trailing))
            Text(texto)
                .font(.system(size: 18, weight: .medium))
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .stroke(LinearGradient(colors: [.white.opacity(0.35), .purple.opacity(0.25), .clear], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
    }

    private func cargar() async {
        do {
            let r: AcercaCancion = try await API.get("/api/canciones/\(cancion.id)/acerca", tiempo: 60)
            if r.texto.isEmpty { error = r.error ?? "Sin información por ahora." } else { texto = r.texto }
        } catch { self.error = error.localizedDescription }
    }

    private func oir() async {
        if let voz, voz.isPlaying { voz.pause(); leyendo = false; return }
        if let voz { voz.play(); leyendo = true; return }
        cargandoVoz = true
        defer { cargandoVoz = false }
        guard let d = await RadioIA.compartida.traerAudio("/api/canciones/\(cancion.id)/acerca/voz", espera: 40),
              let p = try? AVAudioPlayer(data: d) else {
            Avisos.compartido.mostrar("La voz no está disponible ahora")
            return
        }
        voz = p
        p.play()
        leyendo = true
        let dur = p.duration
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(dur + 0.3))
            if voz === p, !p.isPlaying { leyendo = false }
        }
    }
}
