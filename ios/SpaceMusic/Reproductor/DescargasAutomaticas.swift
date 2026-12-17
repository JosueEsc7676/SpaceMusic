import SwiftUI

struct BotonFavoritosOffline: View {
    private let biblioteca = Biblioteca.compartida
    private let descargas = Descargas.compartido
    var body: some View {
        let lista = biblioteca.visibles
        let pendientes = lista.filter { descargas.enCurso[$0.id] != nil }.count
        let listas = lista.filter { descargas.descargada($0.id) }.count
        VStack {
            Toggle(isOn: Binding(get: { biblioteca.bajarFavoritos }, set: { biblioteca.bajarFavoritos = $0 })) {
                Label("Descargar favoritos", systemImage: biblioteca.bajarFavoritos ? "arrow.down.circle.fill" : "arrow.down.circle")
            }
            if pendientes > 0 {
                ProgressView(value: Double(listas), total: Double(max(1, lista.count)))
                Text("Descargando · \(listas) de \(lista.count)").font(.caption)
            } else if biblioteca.bajarFavoritos && listas < lista.count {
                Button("Reintentar pendientes") { descargas.descargar(lista) }
            }
        }
    }
}
