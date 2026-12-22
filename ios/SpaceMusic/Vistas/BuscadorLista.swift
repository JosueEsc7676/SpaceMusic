import SwiftUI

/// Buscador de una lista, oculto como en Apple Music: aparece arriba al deslizar hacia abajo y se esconde al subir.
/// Mientras se busca, la cabecera grande se recoge para dejar sitio a los resultados.
@MainActor
@Observable
final class BuscadorLista {
    var texto = ""
    var visible = false
    var enfocado = false

    var consulta: String { texto.trimmingCharacters(in: .whitespacesAndNewlines) }
    var buscando: Bool { enfocado || !consulta.isEmpty }

    /// `y`: cuánto se ha tirado de la lista hacia abajo desde su posición normal (negativo al subir).
    func mover(_ y: CGFloat) {
        if y > 40 { if !visible { visible = true } }
        else if y < -16, visible, !buscando { visible = false }
    }

    func cerrar() { texto = ""; enfocado = false; visible = false }

    func pasa(_ c: Cancion) -> Bool { Self.pasa(consulta, c.nombre + " " + c.artista + " " + c.album) }

    static func pasa(_ consulta: String, _ texto: String) -> Bool {
        let q = consulta.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty || texto.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// Alto que ocupan la hora, los botones de arriba y el buscador.
    static var altoArriba: CGFloat {
        let ventana = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        return (ventana?.safeAreaInsets.top ?? 47) + 44 + 66
    }
}

extension View {
    /// Pone el buscador oculto en una lista que llega hasta arriba (después de `ignoresSafeArea(edges: .top)`).
    func buscadorOculto(_ b: BuscadorLista, activo: Bool = true) -> some View {
        modifier(BuscadorOculto(buscador: b, activo: activo))
    }
}

private struct TironLista: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

/// En iOS 17 la cabecera informa de cuánto se movió la lista; desde iOS 18 lo dice el propio ScrollView.
struct SensorTiron: View {
    var body: some View {
        GeometryReader { g in Color.clear.preference(key: TironLista.self, value: g.frame(in: .scrollView).minY) }
    }
}

private struct BuscadorOculto: ViewModifier {
    @Bindable var buscador: BuscadorLista
    let activo: Bool
    @FocusState private var foco: Bool

    func body(content: Content) -> some View {
        conSensor(content)
            .scrollDismissesKeyboard(.immediately)
            .overlay(alignment: .top) {
                if activo, buscador.visible {
                    campo.transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.28), value: buscador.visible)
            .animation(.snappy(duration: 0.28), value: buscador.buscando)
            .onChange(of: foco) { _, v in buscador.enfocado = v }
            .accessibilityAction(named: "Buscar en esta lista") { if activo { buscador.visible = true } }
    }

    @ViewBuilder private func conSensor(_ content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { g in
                -(g.contentOffset.y + g.contentInsets.top)
            } action: { _, y in buscador.mover(y) }
        } else {
            content.onPreferenceChange(TironLista.self) { [buscador] y in MainActor.assumeIsolated { buscador.mover(y) } }
        }
    }

    private var campo: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.tinta.opacity(0.75))
                TextField("Buscar", text: $buscador.texto)
                    .focused($foco).autocorrectionDisabled().submitLabel(.search)
                if !buscador.texto.isEmpty {
                    Button { buscador.texto = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.tinta.opacity(0.6)) }
                        .accessibilityLabel("Borrar búsqueda")
                }
            }
            .padding(.horizontal, 14).frame(height: 42)
            .fondoCristal(Capsule(), relleno: Tema.superficie)
            if buscador.buscando {
                Button { foco = false; buscador.cerrar() } label: {
                    Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 42, height: 42)
                        .fondoCristal(Circle(), relleno: Tema.superficie)
                }
                .accessibilityLabel("Cerrar búsqueda")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.tinta)
        .padding(.horizontal, 18).padding(.top, 6)
    }
}
