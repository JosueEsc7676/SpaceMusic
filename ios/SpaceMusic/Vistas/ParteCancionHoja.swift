import SwiftUI

/// «Escuchar solo una parte»: se elige de qué segundo a qué segundo suena la canción. Si es la que está sonando,
/// «Desde aquí» y «Hasta aquí» toman el segundo actual y «Probar» la pone desde el inicio elegido.
struct ParteCancionHoja: View {
    let cancion: Cancion
    @Environment(\.dismiss) private var cerrar
    @State private var reproductor = Reproductor.compartido
    @State private var inicio: Double = 0
    @State private var fin: Double = 0
    @State private var guardando = false
    @State private var listo = false

    private var esActual: Bool { reproductor.actual?.id == cancion.id && reproductor.remoto == nil }
    private var duracion: Double {
        let d = esActual && reproductor.duracion > 0 ? reproductor.duracion : Double(cancion.duracionSegundos)
        return max(0, d.rounded(.down))
    }
    private var previa: Fragmentos.Parte? { Fragmentos.compartidos.de(cancion.id) }
    private static let minimo = 3.0

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Portada(ruta: cancion.portadaUrl, tamano: 56, radio: 8)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(cancion.nombre).font(.headline).lineLimit(1)
                        Text(cancion.artista).font(.subheadline).foregroundStyle(Tema.secundario).lineLimit(1)
                    }
                }
                Text("Al ponerla sonará solo este tramo, también en tus otros dispositivos.")
                    .font(.subheadline).foregroundStyle(Tema.secundario)

                if duracion >= 10 {
                    barra
                    deslizador("Desde", valor: $inicio) { v in if fin - v < Self.minimo { fin = min(duracion, v + Self.minimo) } }
                    deslizador("Hasta", valor: $fin) { v in if v - inicio < Self.minimo { inicio = max(0, v - Self.minimo) } }
                    Text("Sonarán \(Formato.duracion(Int((fin - inicio).rounded())))")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Tema.secundario).monospacedDigit()
                    if esActual {
                        HStack(spacing: 10) {
                            boton("Desde aquí", "arrow.right.to.line") {
                                inicio = min(reproductor.tiempo.rounded(.down), duracion - Self.minimo)
                                if fin - inicio < Self.minimo { fin = min(duracion, inicio + Self.minimo) }
                            }
                            boton("Hasta aquí", "arrow.left.to.line") {
                                fin = max(reproductor.tiempo.rounded(.down), Self.minimo)
                                if fin - inicio < Self.minimo { inicio = max(0, fin - Self.minimo) }
                            }
                            boton("Probar", "play.fill") {
                                reproductor.buscar(inicio)
                                if !reproductor.sonando { reproductor.continuar() }
                            }
                        }
                    }
                } else {
                    Text("Esta canción es demasiado corta para elegir una parte.").foregroundStyle(Tema.secundario)
                }
                if previa != nil {
                    Button(role: .destructive) { Task { await quitar() } } label: {
                        Label("Quitar parte (sonará completa)", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(guardando)
                }
                Spacer()
            }
            .padding(20)
            .navigationTitle("Escuchar solo una parte")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { cerrar() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") { Task { await guardar() } }.bold()
                        .disabled(guardando || duracion < 10 || fin - inicio < Self.minimo)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            guard !listo else { return }
            listo = true
            inicio = min(previa?.inicio ?? 0, max(0, duracion - Self.minimo))
            fin = min(previa?.fin ?? duracion, duracion)
            if fin - inicio < Self.minimo { inicio = 0; fin = duracion }
        }
    }

    /// El tramo elegido sobre toda la canción (y dónde va la que suena).
    private var barra: some View {
        GeometryReader { g in
            let w = g.size.width, d = max(duracion, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.tinta.opacity(0.15))
                Capsule().fill(Color.tinta)
                    .frame(width: max(4, w * (fin - inicio) / d))
                    .offset(x: w * inicio / d)
                if esActual {
                    Rectangle().fill(Tema.celeste).frame(width: 2, height: 14)
                        .offset(x: min(w - 2, w * reproductor.tiempo / d))
                }
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    private func deslizador(_ titulo: String, valor: Binding<Double>, ajustar: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(titulo).font(.subheadline.weight(.semibold))
                Spacer()
                Text(Formato.duracion(Int(valor.wrappedValue))).font(.subheadline).monospacedDigit().foregroundStyle(Tema.secundario)
            }
            Slider(value: Binding(get: { valor.wrappedValue }, set: { v in valor.wrappedValue = v.rounded(); ajustar(v.rounded()) }),
                   in: 0...max(duracion, 1), step: 1)
                .tint(Color.tinta)
                .accessibilityLabel(titulo)
                .accessibilityValue(Formato.duracion(Int(valor.wrappedValue)))
        }
    }

    private func boton(_ titulo: String, _ icono: String, accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Label(titulo, systemImage: icono).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).frame(height: 40)
        }
        .buttonStyle(.bordered).tint(Color.tinta)
    }

    private func guardar() async {
        guardando = true
        defer { guardando = false }
        do {
            try await Fragmentos.compartidos.guardar(cancion.id, inicio: inicio, fin: fin)
            if esActual, reproductor.tiempo < inicio - 1 || reproductor.tiempo > fin { reproductor.buscar(inicio) }
            let completa = inicio < 1 && fin >= duracion - 1
            Avisos.compartido.mostrar(completa ? "Sonará completa" : "Sonará de \(Formato.duracion(Int(inicio))) a \(Formato.duracion(Int(fin)))")
            cerrar()
        } catch { Avisos.compartido.error(error) }
    }

    private func quitar() async {
        guardando = true
        defer { guardando = false }
        do {
            try await Fragmentos.compartidos.quitar(cancion.id)
            Avisos.compartido.mostrar("Volverá a sonar completa")
            cerrar()
        } catch { Avisos.compartido.error(error) }
    }
}
