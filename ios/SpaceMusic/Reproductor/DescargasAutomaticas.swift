import SwiftUI

/// Tarjeta «Descargar Me gusta»: interruptor, progreso total, la canción que se está bajando y reintentar las que fallaron.
struct BotonFavoritosOffline: View {
    @State private var biblioteca = Biblioteca.compartida
    @State private var descargas = Descargas.compartido
    @State private var espacio: Int64 = 0

    var body: some View {
        let lista = biblioteca.visibles
        let total = lista.count
        let listas = lista.filter { descargas.descargada($0.id) }.count
        let bajando = lista.first { (descargas.enCurso[$0.id] ?? 0) > 0.005 }
        let enCola = lista.filter { descargas.enCurso[$0.id] != nil }.count
        let fallidas = lista.filter { descargas.fallidas[$0.id] != nil }
        let activo = biblioteca.bajarFavoritos
        let valor = total == 0 ? 0 : Double(listas) / Double(total)

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: listas == total && total > 0 && activo ? "checkmark" : "arrow.down")
                    .font(.headline.weight(.bold)).foregroundStyle(activo ? .black : .white)
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(activo ? Color.white : Color.white.opacity(0.1)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Descargar Me gusta").font(.subheadline.weight(.semibold))
                    Text(subtitulo(activo: activo, total: total, listas: listas, enCola: enCola))
                        .font(.caption).foregroundStyle(Tema.secundario).lineLimit(2)
                }
                Spacer(minLength: 8)
                Toggle("Descargar Me gusta", isOn: Binding(get: { biblioteca.bajarFavoritos }, set: { biblioteca.bajarFavoritos = $0 }))
                    .labelsHidden().tint(.white)
            }

            if activo && total > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    BarraImportar(valor: valor)
                    HStack {
                        Text("\(listas) de \(total) en el iPhone").monospacedDigit()
                        Spacer()
                        Text("\(Int((valor * 100).rounded())) %").monospacedDigit().fontWeight(.semibold)
                    }
                    .font(.caption).foregroundStyle(Tema.secundario)
                }

                if let c = bajando {
                    let p = descargas.enCurso[c.id] ?? 0
                    HStack(spacing: 10) {
                        Portada(ruta: c.portadaUrl, tamano: 38, radio: 6)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(c.nombre).font(.caption.weight(.semibold)).lineLimit(1)
                            BarraImportar(valor: p)
                        }
                        Text("\(Int((p * 100).rounded())) %").font(.caption2).monospacedDigit().foregroundStyle(Tema.secundario)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
                }

                if !fallidas.isEmpty && enCola == 0 {
                    boton("Reintentar \(Formato.canciones(fallidas.count))", "arrow.clockwise") { descargas.descargar(fallidas) }
                } else if listas < total && enCola == 0 {
                    boton("Descargar las que faltan", "arrow.down.circle") { descargas.descargar(lista) }
                } else if listas == total {
                    Label("Listas para escuchar sin conexión · descargas: \(ByteCountFormatter.string(fromByteCount: espacio, countStyle: .file))",
                          systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(Tema.secundario)
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Tema.tarjeta))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Tema.linea, lineWidth: 1))
        .animation(.easeOut(duration: 0.2), value: listas)
        .task(id: listas) { espacio = descargas.espacio() }
    }

    private func boton(_ t: String, _ icono: String, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Label(t, systemImage: icono).font(.caption.weight(.semibold)).padding(.horizontal, 14).frame(height: 34)
                .background(Capsule().stroke(Color.white.opacity(0.3), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func subtitulo(activo: Bool, total: Int, listas: Int, enCola: Int) -> String {
        guard activo else { return "Guárdalas en el iPhone para escucharlas sin conexión. Las nuevas se descargan solas." }
        if total == 0 { return "Las canciones que marques se descargarán solas" }
        if enCola > 0 { return "Descargando · faltan \(Formato.canciones(enCola))" }
        if listas == total { return "Todas descargadas" }
        return "En pausa · faltan \(Formato.canciones(total - listas))"
    }
}

/// Portada de «Me gusta» en blanco y negro (antes era rosa).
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
