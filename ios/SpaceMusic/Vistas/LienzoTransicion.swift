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
/// Se arrastra cada onda para elegir dónde sale o entra (al soltar cae en el tiempo más cercano).
struct LienzoTransicion: View {
    enum Pista { case a, b }

    let A: AnalisisMezcla, B: AnalisisMezcla
    let ondaA: OndaDetalle?, ondaB: OndaDetalle?
    let plan: AutomixPlan.Plan
    var sonando = false
    var editable = true
    @Binding var elegida: Pista
    /// Segundos desde el inicio de la mezcla de lo que suena ahora.
    let posicion: () -> Double?
    /// Nuevo segundo de salida (A) o de entrada (B).
    let mover: (Pista, Double) -> Void

    @State private var arrastrada: Pista?
    @State private var dx: CGFloat = 0

    private static let alto: CGFloat = 112
    private static let centro: CGFloat = 30
    static let altoTotal: CGFloat = 254
    private static let azul = Color(red: 0.27, green: 0.42, blue: 1.0)
    private static let violeta = Color(red: 0.74, green: 0.56, blue: 1.0)

    var body: some View {
        GeometryReader { g in
            let x0 = g.size.width * 0.145
            let zona = g.size.width * 0.71
            let porSegundo = zona / CGFloat(max(0.1, plan.largo))
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.07))
                    .frame(width: zona, height: Self.altoTotal).offset(x: x0)
                rejilla(x0: x0, zona: zona)
                VStack(spacing: 0) {
                    pista(.a, x0: x0, porSegundo: porSegundo)
                    tiempos(x0: x0, porSegundo: porSegundo).frame(height: Self.centro)
                    pista(.b, x0: x0, porSegundo: porSegundo)
                }
                lineaTiempo(x0: x0, porSegundo: porSegundo, ancho: g.size.width)
                if editable { flechas }
            }
        }
        .frame(height: Self.altoTotal)
        .sensoryFeedback(.selection, trigger: Int(dx / 12))
    }

    // MARK: Piezas del dibujo

    private func rejilla(x0: CGFloat, zona: CGFloat) -> some View {
        Canvas { ctx, size in
            let n = plan.compases <= 8 ? plan.compases * 4 : plan.compases
            guard n > 1 else { return }
            for k in 1..<n {
                let fuerte = plan.compases > 8 || k % 4 == 0
                ctx.fill(Path(CGRect(x: x0 + zona * CGFloat(k) / CGFloat(n), y: 8, width: 1, height: size.height - 16)),
                         with: .color(.white.opacity(fuerte ? 0.1 : 0.035)))
            }
        }
        .allowsHitTesting(false)
    }

    private func pista(_ p: Pista, x0: CGFloat, porSegundo: CGFloat) -> some View {
        let esA = p == .a
        let an = esA ? A : B
        let onda = esA ? ondaA : ondaB
        let ritmo: Double = esA ? plan.ritmo : 1
        let corrida: Double = arrastrada == p ? Double(dx / porSegundo) * ritmo : 0
        let desde: Double = (esA ? plan.salida : plan.entrada) - corrida
        let bucle: Double = esA && plan.piezas.bucle > 0 ? plan.barra / 4 * Double(plan.piezas.bucle) : 0
        return Canvas { ctx, size in
            dibujarOnda(&ctx, size, esA: esA, an: an, onda: onda, desde: desde, ritmo: ritmo, bucle: bucle, x0: x0, porSegundo: porSegundo)
            if bucle > 0 { dibujarBucles(&ctx, size, bucle: bucle, x0: x0, porSegundo: porSegundo) }
            dibujarCurvas(&ctx, esA: esA, x0: x0, porSegundo: porSegundo, alto: size.height)
            let hora = Text(Formato.duracion(Int(desde.rounded()))).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
            ctx.draw(hora, at: CGPoint(x: x0 - 6, y: esA ? 8 : size.height - 8), anchor: .trailing)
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
                if arrastrada == p { dx = limitar(p, g.translation.width, porSegundo) }
            }
            .onEnded { _ in
                guard arrastrada == p else { return }
                let s = (esA ? plan.salida : plan.entrada) - Double(dx / porSegundo) * ritmo
                arrastrada = nil
                dx = 0
                mover(p, AutomixPlan.alTiempo(an, s))
            })
        .accessibilityElement()
        .accessibilityLabel(esA ? "La que sale: desde \(Formato.duracion(Int(plan.salida)))" : "La que entra: desde \(Formato.duracion(Int(plan.entrada)))")
        .accessibilityAdjustableAction { d in
            guard editable else { return }
            empujar(p, d == .increment ? 1 : -1)
        }
    }

    private func dibujarOnda(_ ctx: inout GraphicsContext, _ size: CGSize, esA: Bool, an: AnalisisMezcla, onda: OndaDetalle?, desde: Double,
                             ritmo: Double, bucle: Double, x0: CGFloat, porSegundo: CGFloat) {
        let L = plan.largo
        let medio = size.height / 2
        let alto = size.height / 2 - 14
        let paso: CGFloat = 1.5
        let ancho = Double(paso / porSegundo)
        // Contornos de las tres bandas: lo que suena y lo que no (antes de entrar o después de salir)
        var dentro = [Contorno(), Contorno(), Contorno()]
        var fuera = [Contorno(), Contorno(), Contorno()]
        var x: CGFloat = 0
        while x <= size.width {
            let t = Double((x - x0) / porSegundo)
            let visible = esA ? t <= L : t >= 0
            let repite = bucle > 0 && t >= 0 && t <= L
            let s = desde + (repite ? t.truncatingRemainder(dividingBy: bucle) : t) * ritmo
            let v = Self.valores(an, onda, s, s + ancho * ritmo)
            let alturas: [Double] = [v.0 * 0.95, v.1 * 0.85, min(1, v.2 * 1.25)]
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
    private func dibujarBucles(_ ctx: inout GraphicsContext, _ size: CGSize, bucle: Double, x0: CGFloat, porSegundo: CGFloat) {
        let w = CGFloat(bucle) * porSegundo
        let c = PiezaDJ.bucle.color
        var k = 0
        while Double(k) * bucle < plan.largo - 0.01, k < 200 {
            let queda = CGFloat(plan.largo - Double(k) * bucle) * porSegundo
            let r = CGRect(x: x0 + CGFloat(k) * w + 0.5, y: 8, width: max(1, min(w, queda) - 1), height: size.height - 16)
            let forma = Path(roundedRect: r, cornerRadius: min(5, r.width / 4))
            ctx.fill(forma, with: .color(c.opacity(k == 0 ? 0.34 : 0.13)))
            if k == 0 { ctx.stroke(forma, with: .color(c), lineWidth: 1.5) }
            k += 1
        }
    }

    /// Líneas de volumen, ecualizador y filtro sobre cada onda (1 = completo, arriba).
    private func dibujarCurvas(_ ctx: inout GraphicsContext, esA: Bool, x0: CGFloat, porSegundo: CGFloat, alto: CGFloat) {
        let L = plan.largo
        let n = 90
        var volumen = Path(), ecualizador = Path(), filtro = Path()
        func y(_ v: Double) -> CGFloat { 5 + CGFloat(1 - min(1, max(0, v))) * (alto - 10) }
        var a = ValoresDJ(), b = ValoresDJ()
        for i in 0...n {
            let s = L * Double(i) / Double(n)
            TransicionDJ.curvas(plan.piezas, s: s, largo: L, beat: plan.barra / 4, A: &a, B: &b)
            let v = esA ? a : b
            let x = x0 + CGFloat(s) * porSegundo
            let eq = 1 + Double(min(v.graves, v.medios, v.agudos)) / 26
            let altos = 1 - log(Double(v.pasaAltos) / 20) / log(80.0)
            let bajos = 1 + log(Double(v.pasaBajos) / 20_000) / log(20_000.0 / 300)
            let p1 = CGPoint(x: x, y: y(Double(v.ganancia)))
            let p2 = CGPoint(x: x, y: y(eq))
            let p3 = CGPoint(x: x, y: y(min(altos, bajos)))
            if i == 0 {
                // Como en una mesa: la que entra sube desde el silencio
                if esA { volumen.move(to: p1) } else { volumen.move(to: CGPoint(x: x, y: y(0))); volumen.addLine(to: p1) }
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
    private func tiempos(x0: CGFloat, porSegundo: CGFloat) -> some View {
        let ca: Double = arrastrada == .a ? Double(dx / porSegundo) : 0
        let cb: Double = arrastrada == .b ? Double(dx / porSegundo) : 0
        return Canvas { ctx, size in
            guard porSegundo >= 5 else { return }   // mezclas muy largas: serían una mancha
            let antes = Double(x0 / porSegundo)
            let despues = Double((size.width - x0) / porSegundo)
            let r = plan.ritmo
            let arriba: [Golpe] = AutomixPlan.tiempos(A, plan.salida - (antes + ca) * r, plan.salida + (despues - ca) * r)
                .map { Golpe(t: ($0.t - plan.salida) / r + ca, fuerte: $0.fuerte) }
            let abajo: [Golpe] = AutomixPlan.tiempos(B, plan.entrada - antes - cb, plan.entrada + despues - cb)
                .map { Golpe(t: $0.t - plan.entrada + cb, fuerte: $0.fuerte) }
            func pintar(_ l: [Golpe], frente: [Golpe], enLoAlto: Bool) {
                for q in l {
                    let enMezcla = q.t >= -0.05 && q.t <= plan.largo + 0.05
                    let junto = frente.contains { $0.fuerte == q.fuerte && abs($0.t - q.t) < 0.07 }
                    let h: CGFloat = q.fuerte ? 11 : 6
                    let c: Color = !enMezcla ? .white.opacity(0.2) : junto ? .mint : .orange
                    let y = enLoAlto ? size.height / 2 - 1.5 - h : size.height / 2 + 1.5
                    let caja = CGRect(x: x0 + CGFloat(q.t) * porSegundo - 0.75, y: y, width: 1.5, height: h)
                    ctx.fill(Path(roundedRect: caja, cornerRadius: 0.75), with: .color(c))
                }
            }
            pintar(arriba, frente: abajo, enLoAlto: true)
            pintar(abajo, frente: arriba, enLoAlto: false)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func lineaTiempo(x0: CGFloat, porSegundo: CGFloat, ancho: CGFloat) -> some View {
        TimelineView(.animation(paused: !sonando)) { _ in
            // Se lee aquí (no dentro del dibujo): así cada cuadro cambia el valor y el Canvas se vuelve a pintar
            let ahora = sonando ? posicion() : nil
            Canvas { ctx, size in
                guard let s = ahora else { return }
                let x = min(ancho - 2, max(2, x0 + CGFloat(s) * porSegundo))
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
        .offset(y: elegida == .a ? 0 : Self.alto + Self.centro)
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

    private func limitar(_ p: Pista, _ x: CGFloat, _ porSegundo: CGFloat) -> CGFloat {
        let s = p == .a ? plan.salida : plan.entrada
        let r = p == .a ? plan.ritmo : 1
        return CGFloat((s - acotar(p, s - Double(x / porSegundo) * r)) / r) * porSegundo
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
