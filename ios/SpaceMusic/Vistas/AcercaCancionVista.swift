import SwiftUI
import AVFoundation

/// «Acerca de la canción» a pantalla completa (como en la web): portada desenfocada de fondo, de qué trata y un dato
/// de contexto escritos por la IA del servidor, y un botón para escucharlo con la voz natural del locutor.
struct AcercaCancionVista: View {
    let cancion: Cancion
    @Environment(\.dismiss) private var cerrar
    @State private var texto: String?
    @State private var error: String?
    @State private var voz: AVAudioPlayer?
    @State private var leyendo = false
    @State private var cargandoVoz = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ImagenRemota(ruta: cancion.portadaUrl)
                .scaledToFill()
                .blur(radius: 60)
                .saturation(1.7)
                .brightness(-0.35)
                .scaleEffect(1.3)
                .ignoresSafeArea()
            LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.7)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Portada(ruta: cancion.portadaUrl, tamano: 240, radio: 22)
                        .shadow(color: .black.opacity(0.55), radius: 30, y: 20)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 8)
                    Label("Acerca de la canción", systemImage: "sparkles")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(Capsule().fill(LinearGradient(colors: [.purple, .pink], startPoint: .leading, endPoint: .trailing)))
                    Text(cancion.nombre).font(.system(size: 30, weight: .heavy))
                    Text([cancion.artista, cancion.album == "Single" ? nil : cancion.album, cancion.anio.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                        .font(.title3).foregroundStyle(.white.opacity(0.75))
                    Button { Task { await oir() } } label: {
                        Label(leyendo ? "Pausar" : (cargandoVoz ? "Preparando…" : "Escuchar"), systemImage: leyendo ? "pause.fill" : "play.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 20).frame(height: 44)
                            .background(Capsule().fill(.white))
                    }
                    .disabled(texto == nil || cargandoVoz)
                    .opacity(texto == nil ? 0.4 : 1)
                    .padding(.vertical, 6)
                    if let texto {
                        ForEach(Array(texto.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.enumerated()), id: \.offset) { _, p in
                            Text(p).font(.system(size: 19, weight: .medium)).lineSpacing(5)
                        }
                    } else if let error {
                        Text(error).foregroundStyle(.white.opacity(0.7))
                    } else {
                        ProgressView().tint(.white).padding(.vertical, 10)
                    }
                    Label("Escrito por IA a partir de la letra y de lo que se sabe de la canción. Puede tener errores.", systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                        .padding(.top, 10)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 24)
                .padding(.top, 50)
                .padding(.bottom, 40)
            }
            VStack {
                Button { voz?.stop(); cerrar() } label: {
                    Image(systemName: "chevron.down").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 44, height: 30).background(.ultraThinMaterial, in: Capsule())
                }
                .padding(.top, 8)
                Spacer()
            }
        }
        .task { await cargar() }
        .onDisappear { voz?.stop() }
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
        guard var r = try? API.peticion("/api/canciones/\(cancion.id)/acerca/voz") else { return }
        r.timeoutInterval = 40
        guard let (d, resp) = try? await API.sesionURL.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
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
