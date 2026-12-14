import SwiftUI

extension PiezaDJ {
    var color: Color {
        switch self {
        case .volumen: .mint
        case .ecualizador: Color(red: 0.957, green: 0.769, blue: 0.416)
        case .filtro: Tema.rosa
        case .efecto: Tema.lila
        case .bucle: Color(red: 1.0, green: 0.561, blue: 0.36)
        }
    }
}

/// Las dos canciones en una línea de tiempo común: arriba la que sale, abajo la que entra y, en medio, la mezcla.
/// Se arrastra cada onda para elegir dónde sale o entra (al soltar cae en el tiempo más cercano, salvo que se
/// apague «Ajustar al tiempo»). Se puede acercar con dos dedos o mover la franja central para ver un tramo.
struct LienzoTransicion: View {
    enum Pista { case a, b }

    let A: AnalisisMezcla, B: AnalisisMezcla
    let ondaA: OndaDetalle?, ondaB: OndaDetalle?
    let plan: AutomixPlan.Plan
    var sonando = false
    var editable = true
    /// Al soltar la onda, ¿cae en el tiempo más cercano?
    var ajustar = true
    @Binding var elegida: Pista
    /// 1 = la mezcla completa; más de 1 = más cerca. `centro` va de 0 a 1.
    @Binding var zoom: Double
    @Binding var centro: Double
    /// Segundos desde el inicio de la mezcla de lo que suena ahora.
    let posicion: () -> Double?
    /// Nuevo segundo de salida (A) o de entrada (B).
    let mover: (Pista, Double) -> Void

    @State private var arrastrada: Pista?
    @State private var dx: CGFloat = 0
    @GestureState private var pellizco: CGFloat = 1
    @State private var centroArrastre: Double?

    private static let alto: CGFloat = 112
    private static let altoFranja: CGFloat = 30
    static let altoTotal: CGFloat = 254
    private static let azul = Color(red: 0.27, green: 0.42, blue: 1.0)
    private static let violeta = Color(red: 0.74, green: 0.56, blue: 1.0)

    /// Tramo de la mezcla que se ve: `desde` y `span` en segundos de la mezcla.
    private struct Ventana {
        let desde: Double
        let span: Double
        let x0: CGFloat
        let zona: CGFloat
        var fin: Double { desde + span }
        func x(_ t: Double) -> CGFloat { x0 + CGFloat((t - desde) / span) * zona }
        func segundos(_ x: CGFloat) -> Double { desde + Double((x - x0) / zona) * span }
    }

    var body: some View {
        GeometryReader { g in
            let v = ventana(g)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.07))
                    .frame(width: v.zona, height: Self.altoTotal).offset(x: v.x0)
                rejilla(v)
                VStack(spacing: 0) {
                    pista(.a, v)
                    tiempos(v).frame(height: Self.altoFranja)
                    pista(.b, v)
                }
                lineaTiempo(v)
                if editable { flechas }
                if v.span < plan.largo - 0.01 { panear(v) }
            }
        }
        .frame(height: Self.altoTotal)
        .sensoryFeedback(.selection, trigger: Int(dx / 12))
        .simultaneousGesture(
            MagnifyGesture(minimumScaleDelta: 0.01)
                .updating($pellizco) { valor, estado, _ in estado = valor.magnification }
                .onEnded { valor in
                    let L = max(0.1, plan.largo)
                    let maxZoom = max(1, L / max(2, plan.barra))
                    zoom = min(maxZoom, max(1, zoom * Double(valor.magnification)))
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityHint("Pellizca con dos dedos para acercar las ondas")
    }

    // MARK: Ventana visible

    private func ventana(_ g: GeometryProxy) -> Ventana {
        let x0 = g.size.width * 0.145
        let zona = g.size.width * 0.71
        let L = max(0.1, plan.largo)
        let sepMinima = max(2.0, plan.barra)
        let maxZoom = max(1, L / sepMinima)
        let z = min(maxZoom, max(1, zoom * Double(pellizco)))
        let span = max(0.1, L / z)
        let desdeMax = max(0, L - span)
        let desde = min(desdeMax, max(0, centro * L - span / 2))
        return Ventana(desde: desde, span: span, x0: x0, zona: zona)
    }

    // MARK: Piezas del dibujo

    private func rejilla(_ v: Ventana) -> some View {
        Canvas { ctx, size in
            var c = ctx
            c.clip(to: Path(CGRect(x: v.x0, y: 0, width: v.zona, height: size.height)))
            let beat = plan.barra / 4
            guard beat > 0.02, v.span > 0 else { return }
            let pxPorTiempo = Double(v.zona) / v.span * beat
            let cada = pxPorTiempo >= 5 ? 1 : 4
            let i0 = Int((v.desde / beat).rounded(.down)) - 1
            let i1 = Int((v.fin / beat).rounded(.up)) + 1
            for i in max(0, i0)...max(0, i1) where i % cada == 0 {
                let t = Double(i) * beat
                if t < 0 || t > plan.largo + 0.01 { continue }
                let fuerte = i % 4 == 0
                c.fill(Path(CGRect(x: v.x(t), y: 8, width: 1, height: size.height - 16)),
                       with: .color(.white.opacity(fuerte ? 0.1 : 0.035)))
            }
        }
        .allowsHitTesting(false)
    }

    private func pista(_ p: Pista, _ v: Ventana) -> some View {
        let esA = p == .a
        let an = esA ? A : B
        let onda = esA ? ondaA : ondaB
        let ritmo: Double = esA ? plan.ritmo : 1
        let pxPorSegundo = Double(v.zona) / v.span
        let corrida: Double = arrastrada == p ? Double(dx) / pxPorSegundo * ritmo : 0
        let desde: Double = (esA ? plan.salida : plan.entrada) - corrida
        let bucle: Double = esA && plan.piezas.bucle > 0 ? plan.barra / 4 * Double(plan.piezas.bucle) : 0
        return Canvas { ctx, size in
            var c = ctx
            c.clip(to: Path(CGRect(x: v.x0, y: 0, width: v.zona, height: size.height)))
            dibujarOnda(&c, size, esA: esA, an: an, onda: onda, desde: desde, ritmo: ritmo, bucle: bucle, v: v)
            if bucle > 0 { dibujarBucles(&c, size, bucle: bucle, v: v) }
            dibujarCurvas(&c, esA: esA, v: v, alto: size.height)
            let hora = Text(Formato.duracion(Int(desde.rounded()))).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
            ctx.draw(hora, at: CGPoint(x: v.x0 - 6, y: esA ? 8 : size.height - 8), anchor: .trailing)
        }
        .frame(height: Self.alto)
        .contentShape(Rectangle())
        .onTapGesture { if editable { elegida = p } }
        .gesture(DragGesture(minimumDistance: 10)
            .onChanged { g in
                guard editable else { return }
                if arrastrada == nil {
                    guard abs(g.translation.width) > abs(g.translation.height) else { return }
                    arrastrada = p
                    elegida = p
                }
                if arrastrada == p { dx = limitar(p, g.translation.width, v) }
            }
            .onEnded { _ in
                guard arrastrada == p else { return }
                let segundos = Double(dx) / pxPorSegundo
                let s = (esA ? plan.salida : plan.entrada) - segundos * ritmo
                arrastrada = nil
                dx = 0
                mover(p, ajustar ? AutomixPlan.alTiempo(an, s) : max(0, s))
            })
        .accessibilityElement()
        .accessibilityLabel(esA ? "La que sale: desde \(Formato.duracion(Int(plan.salida)))" : "La que entra: desde \(Formato.duracion(Int(plan.entrada)))")
        .accessibilityAdjustableAction { d in
            guard editable else { return }
            empujar(p, d == .increment ? 1 : -1)
        }
    }

    private func dibujarOnda(_ ctx: inout GraphicsContext, _ size: CGSize, esA: Bool, an: AnalisisMezcla, onda: OndaDetalle?, desde: Double,
                             ritmo: Double, bucle: Double, v: Ventana) {
        let L = plan.largo
        let medio = size.height / 2
        let alto = size.height / 2 - 14
        let paso: CGFloat = 1.5
        let ancho = Double(paso) / Double(v.zona) * v.span * ritmo
        // Contornos de las tres bandas: lo que suena y lo que no (antes de entrar o después de salir)
        var dentro = [Contorno(), Contorno(), Contorno()]
        var fuera = [Contorno(), Contorno(), Contorno()]
        var x: CGFloat = 0
        while x <= size.width {
            let t = v.segundos(x)
            let visible = esA ? t <= L : t >= 0
            let repite = bucle > 0 && t >= 0 && t <= L
            let s = desde + (repite ? t.truncatingRemainder(dividingBy: bucle) : t) * ritmo
            let valores = Self.valores(an, onda, s, s + ancho)
            let alturas: [Double] = [valores.0 * 0.95, valores.1 * 0.85, min(1, valores.2 * 1.25)]
            for k in 0..<3 {
                let h = CGFloat(alturas[k]) * alto
                dentro[k].agregar(x, visible ? h : 0)
                fuera[k].agregar(x, visible ? 0 : h)
            }
            x += paso
        }
        let colores = [Self.azul, Self.violeta, Color.white]
        for k in 0..<3 {
            ctx.fill(fuera[k].camino(medio), with: .color(colores[k].opacity(0.2)))
            ctx.fill(dentro[k].camino(medio), with: .color(colores[k].opacity(0.92)))
        }
    }

    /// Bloques del bucle: el primero, resaltado, es el que se repite.
    private func dibujarBucles(_ ctx: inout GraphicsContext, _ size: CGSize, bucle: Double, v: Ventana) {
        guard bucle > 0.02 else { return }
        let c = PiezaDJ.bucle.color
        let primero = Int((max(0, v.desde) / bucle).rounded(.down))
        let ultimo = Int((min(plan.largo, v.fin) / bucle).rounded(.up))
        guard ultimo >= primero else { return }
        for k in primero...ultimo {
            let t0 = Double(k) * bucle
            if t0 >= plan.largo - 0.01 { continue }
            let t1 = min(plan.largo, t0 + bucle)
            let x0 = v.x(max(0, t0))
            let x1 = v.x(t1)
            let r = CGRect(x: x0 + 0.5, y: 8, width: max(1, x1 - x0 - 1), height: size.height - 16)
            let forma = Path(roundedRect: r, cornerRadius: min(5, r.width / 4))
            ctx.fill(forma, with: .color(c.opacity(k == 0 ? 0.34 : 0.13)))
            if k == 0 { ctx.stroke(forma, with: .color(c), lineWidth: 1.5) }
        }
    }

    /// Líneas de volumen, ecualizador y filtro sobre cada onda (1 = completo, arriba).
    private func dibujarCurvas(_ ctx: inout GraphicsContext, esA: Bool, v: Ventana, alto: CGFloat) {
        let L = max(0.1, plan.largo)
        let s0 = max(0, v.desde), s1 = min(L, v.fin)
        guard s1 > s0 else { return }
        let n = 120
        var volumen = Path(), ecualizador = Path(), filtro = Path()
        func y(_ x: Double) -> CGFloat { 5 + CGFloat(1 - min(1, max(0, x))) * (alto - 10) }
        var a = ValoresDJ(), b = ValoresDJ()
        for i in 0...n {
            let s = s0 + (s1 - s0) * Double(i) / Double(n)
            TransicionDJ.curvas(plan.piezas, s: s, largo: L, beat: plan.barra / 4, A: &a, B: &b)
            let valores = esA ? a : b
            // El nivel parejo se ve en la línea, igual que lo aplica el motor
            let niveles = AutomixPlan.nivelesEn(plan, k: s / L)
            let nivel = esA ? niveles.a : niveles.b
            let x = v.x(s)
            let eq = 1 + Double(min(valores.graves, valores.medios, valores.agudos)) / 26
            let altos = 1 - log(Double(valores.pasaAltos) / 20) / log(80.0)
            let bajos = 1 + log(Double(valores.pasaBajos) / 20_000) / log(20_000.0 / 300)
            let p1 = CGPoint(x: x, y: y(Double(valores.ganancia) * nivel))
            let p2 = CGPoint(x: x, y: y(eq))
            let p3 = CGPoint(x: x, y: y(min(altos, bajos)))
            if i == 0 {
                // Como en una mesa: la que entra sube desde el silencio
                if esA || v.desde > 0.01 {
                    volumen.move(to: p1)
                } else {
                    volumen.move(to: CGPoint(x: x, y: y(0)))
                    volumen.addLine(to: p1)
                }
                ecualizador.move(to: p2)
                filtro.move(to: p3)
            } else {
                volumen.addLine(to: p1)
                ecualizador.addLine(to: p2)
                filtro.addLine(to: p3)
            }
        }
        if plan.piezas.ecualizador != "ninguno" {
            ctx.stroke(ecualizador, with: .color(PiezaDJ.ecualizador.color), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [4, 3]))
        }
        if plan.piezas.filtro != "ninguno" {
            ctx.stroke(filtro, with: .color(PiezaDJ.filtro.color), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [1.5, 3]))
        }
        ctx.stroke(volumen, with: .color(PiezaDJ.volumen.color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }

    private struct Golpe { let t: Double; let fuerte: Bool }

    /// Los golpes de cada canción, frente a frente: si coinciden van en verde agua; si no, en naranja.
    private func tiempos(_ v: Ventana) -> some View {
        let pxPorSegundo = Double(v.zona) / v.span
        let ca: Double = arrastrada == .a ? Double(dx) / pxPorSegundo : 0
        let cb: Double = arrastrada == .b ? Double(dx) / pxPorSegundo : 0
        return Canvas { ctx, size in
            var c = ctx
            c.clip(to: Path(CGRect(x: v.x0, y: 0, width: v.zona, height: size.height)))
            let beat = plan.barra / 4
            guard beat > 0.02, pxPorSegundo * beat >= 3 else { return }   // mezclas muy largas: serían una mancha
            let r = plan.ritmo
            let tMin = v.desde, tMax = v.fin
            let arriba: [Golpe] = AutomixPlan.tiempos(A, plan.salida + (tMin - ca) * r, plan.salida + (tMax - ca) * r)
                .map { Golpe(t: ($0.t - plan.salida) / r + ca, fuerte: $0.fuerte) }
            let abajo: [Golpe] = AutomixPlan.tiempos(B, plan.entrada + tMin - cb, plan.entrada + tMax - cb)
                .map { Golpe(t: $0.t - plan.entrada + cb, fuerte: $0.fuerte) }
            func pintar(_ l: [Golpe], frente: [Golpe], enLoAlto: Bool) {
                for q in l {
                    let enMezcla = q.t >= -0.05 && q.t <= plan.largo + 0.05
                    let junto = frente.contains { $0.fuerte == q.fuerte && abs($0.t - q.t) < 0.07 }
                    let h: CGFloat = q.fuerte ? 11 : 6
                    let color: Color = !enMezcla ? .white.opacity(0.2) : junto ? .mint : .orange
                    let y = enLoAlto ? size.height / 2 - 1.5 - h : size.height / 2 + 1.5
                    let caja = CGRect(x: v.x(q.t) - 0.75, y: y, width: 1.5, height: h)
                    c.fill(Path(roundedRect: caja, cornerRadius: 0.75), with: .color(color))
                }
            }
            pintar(arriba, frente: abajo, enLoAlto: true)
            pintar(abajo, frente: arriba, enLoAlto: false)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func lineaTiempo(_ v: Ventana) -> some View {
        TimelineView(.animation(paused: !sonando)) { _ in
            // Se lee aquí (no dentro del dibujo): así cada cuadro cambia el valor y el Canvas se vuelve a pintar
            let ahora = sonando ? posicion() : nil
            Canvas { ctx, size in
                guard let s = ahora else { return }
                let x = v.x(s)
                guard x >= v.x0 - 1, x <= v.x0 + v.zona + 1 else { return }
                ctx.fill(Path(roundedRect: CGRect(x: x - 1.25, y: 0, width: 2.5, height: size.height), cornerRadius: 1.25), with: .color(.white))
                ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: 0, width: 8, height: 8)), with: .color(.white))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Mueven la canción elegida un tiempo exacto (para afinar sin arrastrar).
    private var flechas: some View {
        HStack {
            flecha("chevron.left", -1)
            Spacer()
            flecha("chevron.right", 1)
        }
        .padding(.horizontal, 6)
        .frame(height: Self.alto)
        .offset(y: elegida == .a ? 0 : Self.alto + Self.altoFranja)
        .animation(.snappy, value: elegida)
    }

    private func flecha(_ icono: String, _ n: Int) -> some View {
        Button { empujar(elegida, n) } label: {
            Image(systemName: icono).font(.footnote.weight(.bold)).foregroundStyle(Tema.texto)
                .frame(width: 30, height: 34)
                .fondoCristal(RoundedRectangle(cornerRadius: 10, style: .continuous), relleno: Color(white: 0.16), interactivo: true)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((elegida == .a ? "La que sale" : "La que entra") + (n < 0 ? ": un tiempo a la izquierda" : ": un tiempo a la derecha"))
    }

    /// Con la vista acercada, se arrastra la franja de tiempos para recorrer la mezcla.
    private func panear(_ v: Ventana) -> some View {
        Rectangle().fill(Color.clear)
            .frame(width: v.zona, height: Self.altoFranja)
            .offset(x: v.x0, y: Self.alto)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 6)
                .onChanged { g in
                    guard editable else { return }
                    if centroArrastre == nil { centroArrastre = centro }
                    let base = centroArrastre ?? centro
                    let delta = -Double(g.translation.width) / Double(v.zona) * v.span / max(0.1, plan.largo)
                    centro = min(1, max(0, base + delta))
                }
                .onEnded { _ in centroArrastre = nil })
            .accessibilityHidden(true)
    }

    // MARK: Movimiento

    /// Hacia la derecha la onda se ve correr a la derecha: la canción sale (o entra) desde un punto anterior.
    private func empujar(_ p: Pista, _ n: Int) {
        let an = p == .a ? A : B
        let s = p == .a ? plan.salida : plan.entrada
        mover(p, AutomixPlan.alTiempo(an, acotar(p, s - Double(n) * (an.periodo ?? 0.5))))
    }

    private func acotar(_ p: Pista, _ s: Double) -> Double {
        let d = (p == .a ? A : B).duracion ?? 0
        if p == .b { return min(max(s, 0), d * 0.49) }
        return min(max(s, min(15, d * 0.2)), max(15, d - (A.periodo ?? 0.5) * 4 - 1))
    }

    private func limitar(_ p: Pista, _ x: CGFloat, _ v: Ventana) -> CGFloat {
        let s = p == .a ? plan.salida : plan.entrada
        let r = p == .a ? plan.ritmo : 1
        let pxPorSegundo = Double(v.zona) / v.span
        let segundos = Double(x) / pxPorSegundo
        return CGFloat((s - acotar(p, s - segundos * r)) / r * pxPorSegundo)
    }

    // MARK: Onda

    private static func valores(_ an: AnalisisMezcla, _ onda: OndaDetalle?, _ desde: Double, _ hasta: Double) -> (Double, Double, Double) {
        if let onda {
            guard let v = onda.pico(desde, hasta) else { return (0, 0, 0) }
            return (v.graves, v.medios, v.agudos)
        }
        // Mientras llega la detallada: la onda general de la canción
        guard let o = an.onda, let d = an.duracion, d > 0, !o.isEmpty, desde >= 0, desde < d else { return (0, 0, 0) }
        let v = o[min(o.count - 1, Int(desde / d * Double(o.count)))]
        return (v * 0.6, v * 0.35, 0)
    }

    private struct Contorno {
        var puntos: [CGPoint] = []
        mutating func agregar(_ x: CGFloat, _ h: CGFloat) { puntos.append(CGPoint(x: x, y: h)) }
        func camino(_ medio: CGFloat) -> Path {
            Path { p in
                guard let i = puntos.first, let f = puntos.last else { return }
                p.move(to: CGPoint(x: i.x, y: medio))
                for q in puntos { p.addLine(to: CGPoint(x: q.x, y: medio - q.y)) }
                p.addLine(to: CGPoint(x: f.x, y: medio))
                for q in puntos.reversed() { p.addLine(to: CGPoint(x: q.x, y: medio + q.y)) }
                p.closeSubpath()
            }
        }
    }
}
