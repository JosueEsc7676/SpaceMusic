import SwiftUI

/// Botón redondo de descarga de una lista. Al tocarlo se activa y toma el color de la app;
/// mientras baja muestra el avance en el borde y al terminar una marca.
/// En Me gusta queda activado: las canciones nuevas también se descargan solas.
struct BotonDescarga: View {
    let canciones: [Cancion]
    var favoritos = false
    @State private var descargas = Descargas.compartido
    @State private var biblioteca = Biblioteca.compartida
    @State private var confirmar = false

    var body: some View {
        let total = canciones.count
        let listas = canciones.filter { descargas.descargada($0.id) }.count
        let bajando = canciones.contains { descargas.enCurso[$0.id] != nil }
        let completa = total > 0 && listas == total
        let activo = favoritos ? biblioteca.bajarFavoritos : (completa || bajando)

        Button { tocar(activo: activo, completa: completa) } label: {
            ZStack {
                Circle().fill(activo ? AnyShapeStyle(Tema.celeste) : AnyShapeStyle(.ultraThinMaterial))
                if activo && bajando {
                    Circle().inset(by: 4).stroke(Color.black.opacity(0.18), lineWidth: 3)
                    Circle().inset(by: 4).trim(from: 0, to: max(0.03, Double(listas) / Double(max(total, 1))))
                        .stroke(Color.black, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: activo && completa ? "checkmark" : "arrow.down")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(activo ? Color.black : Color.white)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: 56, height: 56)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(canciones.isEmpty && !favoritos)
        .animation(.easeOut(duration: 0.2), value: activo)
        .animation(.easeOut(duration: 0.2), value: listas)
        .accessibilityLabel(favoritos ? "Descargar Me gusta" : "Descargar lista")
        .accessibilityValue(activo ? (completa ? "Descargada" : "Activada, \(listas) de \(total)") : "Desactivada")
        .confirmationDialog("¿Quitar las descargas de esta lista?", isPresented: $confirmar, titleVisibility: .visible) {
            Button("Quitar descargas", role: .destructive) { quitar() }
        } message: {
            Text(biblioteca.bajarFavoritos ? "Se borran de este iPhone. Las que tienes en Me gusta se conservan." : "Se borran de este iPhone, aunque también estén en otra lista.")
        }
    }

    private func tocar(activo: Bool, completa: Bool) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if favoritos {
            biblioteca.bajarFavoritos.toggle()
            Avisos.compartido.mostrar(biblioteca.bajarFavoritos ? "Descarga activada: las nuevas también se guardan"
                                                                : "Descarga desactivada. Lo ya descargado se conserva")
        } else if !activo {
            descargas.descargar(canciones)
            Avisos.compartido.mostrar("Descargando \(Formato.canciones(canciones.count))")
        } else if completa {
            confirmar = true
        } else {
            descargas.detenerEspera(Set(canciones.map(\.id)))
            Avisos.compartido.mostrar("Descarga detenida")
        }
    }

    private func quitar() {
        let conservar = biblioteca.bajarFavoritos ? Set(biblioteca.visibles.map(\.id)) : []
        descargas.borrar(canciones.filter { !conservar.contains($0.id) })
        Avisos.compartido.mostrar("Descargas quitadas")
    }
}

/// Una sola línea debajo de los botones, solo cuando hay algo que contar (avance, pendientes o fallos).
struct EstadoDescarga: View {
    let canciones: [Cancion]
    var favoritos = false
    @State private var descargas = Descargas.compartido
    @State private var biblioteca = Biblioteca.compartida

    var body: some View {
        let total = canciones.count
        let listas = canciones.filter { descargas.descargada($0.id) }.count
        let enCola = canciones.filter { descargas.enCurso[$0.id] != nil }.count
        let fallidas = canciones.filter { descargas.fallidas[$0.id] != nil }
        if enCola > 0 {
            Text("Descargando · \(listas) de \(total)")
                .font(.footnote).monospacedDigit().foregroundStyle(Tema.secundario)
        } else if !fallidas.isEmpty {
            enlace("No se descargaron \(fallidas.count) · Reintentar") { descargas.descargar(fallidas) }
        } else if favoritos, biblioteca.bajarFavoritos, listas < total {
            enlace("Faltan \(total - listas) · Descargar") { descargas.descargar(canciones) }
        }
    }

    private func enlace(_ t: String, _ accion: @escaping () -> Void) -> some View {
        Button(t, action: accion).buttonStyle(.plain).font(.footnote.weight(.semibold)).foregroundStyle(Tema.celeste)
    }
}

/// Portada de «Me gusta» en blanco y negro.
struct PortadaMeGusta: View {
    var tamano: CGFloat? = nil
    var radio: CGFloat = 12
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radio, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.02)], startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: radio, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1)
            GeometryReader { g in
                Image(systemName: "heart.fill").font(.system(size: g.size.width * 0.42)).foregroundStyle(.white)
                    .frame(width: g.size.width, height: g.size.height)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(width: tamano, height: tamano)
    }
}

/// La misma portada de borde a borde, para la cabecera de Me gusta.
struct ArteMeGusta: View {
    var body: some View {
        LinearGradient(colors: [Color(white: 0.36), Color(white: 0.14)], startPoint: .top, endPoint: .bottom)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                GeometryReader { g in
                    Image(systemName: "heart.fill").font(.system(size: g.size.width * 0.38)).foregroundStyle(.white)
                        .frame(width: g.size.width, height: g.size.height)
                }
            }
    }
}
