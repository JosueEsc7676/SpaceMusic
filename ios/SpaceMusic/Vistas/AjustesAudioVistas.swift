import SwiftUI

/// Barras animadas que siguen el nivel de la música (el «Visualizador» de la web en Reproduciendo ahora).
struct Visualizador: View {
    var barras = 5
    var alto: CGFloat = 18
    @State private var r = Reproductor.compartido
    @State private var audio = ProcesadorAudio.compartido

    var body: some View {
        if audio.visualizador {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !r.sonando)) { contexto in
                let t = contexto.date.timeIntervalSinceReferenceDate
                let nivel = r.sonando ? Double(audio.nivel) : 0
                HStack(alignment: .bottom, spacing: 2.5) {
                    ForEach(0..<barras, id: \.self) { i in
                        // Cada barra oscila a su ritmo y crece con el nivel real de la música.
                        let vaiven = 0.55 + 0.45 * abs(sin(t * (3.1 + Double(i) * 1.7) + Double(i)))
                        Capsule()
                            .fill(.white.opacity(0.85))
                            .frame(width: 3, height: max(3, alto * min(1, nivel * vaiven * 1.4)))
                    }
                }
                .frame(height: alto, alignment: .bottom)
            }
            .accessibilityHidden(true)
        }
    }
}

/// Ecualizador de 5 bandas con los mismos ajustes predefinidos de la web.
struct EcualizadorVista: View {
    @State private var audio = ProcesadorAudio.compartido
    private let nombres = ["60 Hz", "230 Hz", "910 Hz", "3,6 kHz", "14 kHz"]

    var body: some View {
        Form {
            Section {
                Toggle("Ecualizador", isOn: $audio.ecualizador).tint(Tema.celeste)
            } footer: {
                Text("Se aplica a todo lo que suena en SpaceMusic, también con la pantalla apagada y en las descargas.")
            }
            Section("Ajustes predefinidos") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ProcesadorAudio.presets, id: \.nombre) { p in
                            let activo = audio.ganancias == p.ganancias
                            Button(p.nombre) { audio.aplicarPreset(p.ganancias); if !audio.ecualizador { audio.ecualizador = true } }
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .foregroundStyle(activo ? Color.black : Tema.texto)
                                .background(Capsule().fill(activo ? Color.white : Tema.tarjeta))
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            Section("Bandas") {
                ForEach(0..<5, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(nombres[i])
                            Spacer()
                            Text(String(format: "%+.0f dB", audio.ganancias[i])).monospacedDigit().foregroundStyle(Tema.secundario)
                        }
                        .font(.subheadline)
                        Slider(value: Binding(get: { audio.ganancias[i] }, set: { v in
                            var g = audio.ganancias; g[i] = v.rounded(); audio.ganancias = g
                        }), in: -12...12, step: 1)
                        .tint(Tema.celeste)
                        .accessibilityLabel(nombres[i])
                    }
                }
                Button("Restablecer (plano)") { audio.aplicarPreset([0, 0, 0, 0, 0]) }
            }
            .disabled(!audio.ecualizador)
        }
        .navigationTitle("Ecualizador")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Ajustes de reproducción de la web que viven en el iPhone.
struct AjustesReproduccion: View {
    @State private var audio = ProcesadorAudio.compartido
    @State private var descargas = Descargas.compartido
    @AppStorage("acento") private var acento = Tema.acentoPorDefecto
    @AppStorage("tema") private var tema = "noche"
    @AppStorage("iconosColor") private var iconosColor = false
    @AppStorage("buscador") private var buscador = "barra"
    @State private var guardar = Descargas.compartido.guardarAlEscuchar
    @AppStorage("calidadAudio") private var calidad = "auto"
    @AppStorage("calidadDescargas") private var calidadDescargas = "alta"

    @AppStorage(Cristal.clave) private var cristal = true

    var body: some View {
        NavigationLink { PersonalizarVista() } label: {
            Label { VStack(alignment: .leading, spacing: 2) { Text("Personalizar todo").font(.body.weight(.semibold)); Text("Temas, colores, letra, barra, Inicio, mensajes…").font(.caption).foregroundStyle(Tema.secundario) } }
            icon: { Image(systemName: "paintpalette.fill").foregroundStyle(Tema.celeste) }
        }
        if Cristal.disponible {
            Toggle(isOn: $cristal) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Diseño Liquid Glass")
                    Text(cristal == Cristal.activo ? "Barra y mini reproductor de vidrio (iOS 26). Apágalo para volver al diseño clásico."
                         : "Se aplica al volver a abrir la app.").font(.caption).foregroundStyle(Tema.secundario)
                }
            }
        }
        Picker("Calidad del audio", selection: $calidad) {
            Text("Automática").tag("auto")
            Text("Alta").tag("alta")
            Text("Ligera (menos datos)").tag("ligera")
        }
        Text("Automática usa audio ligero con datos móviles y alta calidad con Wi-Fi. Se aplica a la siguiente canción.")
            .font(.caption).foregroundStyle(Tema.secundario)
        Picker("Calidad de las nuevas descargas", selection: $calidadDescargas) {
            Text("Alta").tag("alta")
            Text("Ligera (menos espacio)").tag("ligera")
        }
        Toggle(isOn: Binding(get: { Biblioteca.compartida.bajarFavoritos }, set: { Biblioteca.compartida.bajarFavoritos = $0 })) {
            VStack(alignment: .leading) {
                Text("Descargas automáticas")
                Text("Descarga tus favoritos actuales y los nuevos. Al desactivar, conservas las canciones descargadas.").font(.caption).foregroundStyle(Tema.secundario)
            }
        }
        Toggle(isOn: $guardar) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Guardar lo que escuchas")
                Text("Para oírlo sin conexión (\(descargas.automaticas.count) de \(Descargas.limiteAutomaticas))").font(.caption).foregroundStyle(Tema.secundario)
            }
        }
        .onChange(of: guardar) { _, v in descargas.guardarAlEscuchar = v }
        if !descargas.automaticas.isEmpty {
            Button("Borrar lo guardado al escuchar", role: .destructive) { descargas.borrarAutomaticas() }
        }
        Toggle("Visualizador", isOn: $audio.visualizador)
        NavigationLink { EcualizadorVista() } label: {
            LabeledContent("Ecualizador", value: audio.ecualizador ? "Activado" : "Desactivado")
        }
        VStack(alignment: .leading, spacing: 10) {
            Text("Color de la app")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 7), spacing: 12) {
                ForEach(Tema.acentos, id: \.nombre) { a in
                    Button { acento = a.nombre } label: {
                        Circle().fill(a.color).frame(width: 30, height: 30)
                            .overlay(Circle().strokeBorder(Color.white, lineWidth: acento == a.nombre ? 3 : 0).padding(-4))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(a.nombre)
                    .accessibilityAddTraits(acento == a.nombre ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
        // Tema: doce estilos con una vista previa (fondo, brillo y tarjetas)
        VStack(alignment: .leading, spacing: 10) {
            Text("Tema")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                ForEach(Tema.temas, id: \.id) { t in
                    Button { tema = t.id } label: {
                        VStack(spacing: 6) {
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(t.fondo)
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(RadialGradient(colors: [t.halo.opacity(t.id == "noche" ? 0.12 : 0.5), .clear], center: .top, startRadius: 0, endRadius: 60))
                                VStack(spacing: 3) {
                                    RoundedRectangle(cornerRadius: 3).fill(t.elevado.opacity(0.9)).frame(height: 7)
                                    RoundedRectangle(cornerRadius: 5).fill(Tema.celeste.opacity(0.8)).frame(height: 10)
                                }
                                .padding(5)
                            }
                            .aspectRatio(0.62, contentMode: .fit)
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tema == t.id ? Tema.celeste : Color.white.opacity(0.14), lineWidth: tema == t.id ? 2.5 : 1))
                            Text(t.nombre).font(.caption2.weight(.semibold)).foregroundStyle(tema == t.id ? Tema.celeste : Tema.secundario)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Tema \(t.nombre)")
                    .accessibilityAddTraits(tema == t.id ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
        Toggle(isOn: $iconosColor) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Iconos de la barra en color")
                Text("Usan el color de la app en vez de blanco").font(.caption).foregroundStyle(Tema.secundario)
            }
        }
        Picker("Buscador", selection: $buscador) {
            Text("En la barra de abajo").tag("barra")
            Text("Siempre separado a la derecha").tag("separado")
            Text("Arriba de la pantalla").tag("arriba")
        }
    }
}

/// Tú → Ajustes → «Reproducción, audio y diseño»: todo lo que cambia cómo suena y se ve la app, en un solo lugar.
struct AjustesAppVista: View {
    @State private var reproductor = Reproductor.compartido

    var body: some View {
        Form {
            Section {
                Toggle("Al terminar, seguir con canciones parecidas", isOn: $reproductor.radioAutomatica).tint(Tema.celeste)
                Toggle(isOn: $reproductor.automix) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Automix")
                        Text("Mezcla las canciones como un DJ: en el compás y con el tempo igualado")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.tint(Tema.celeste)
                AjustesReproduccion()
            } footer: {
                Text("La calidad, las descargas automáticas y el ecualizador se aplican solo en este iPhone.")
            }
        }
        .navigationTitle("Reproducción y diseño")
        .navigationBarTitleDisplayMode(.inline)
    }
}
