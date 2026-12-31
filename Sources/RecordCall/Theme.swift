import AppKit
import RecordCallCore
import SwiftUI

/// Le style de l'app : un studio en béton, une lampe d'enregistrement posée au sol, et autour
/// d'elle une interface grise et discrète. Le rouge ne sert qu'à dire « on enregistre ».
enum Theme {
    /// Filet des contours.
    static let edge = Color.white.opacity(0.09)
    /// Fond des commandes posées sur le décor.
    static let glass = Color.white.opacity(0.08)
    /// Fond des panneaux de contenu.
    static let panel = Color(white: 0.1, opacity: 0.9)
    static let record = Color(red: 0.91, green: 0.25, blue: 0.2)
    static let secondary = Color.white.opacity(0.62)
    static let muted = Color.white.opacity(0.4)
    static let orbSize: CGFloat = 128
    /// Place laissée au dock en bas de la fenêtre.
    static let dockClearance: CGFloat = 88

    /// Hauteur de la ligne où le mur rencontre le sol ; l'accueil y pose sa lampe.
    static func floorY(_ height: CGFloat) -> CGFloat {
        max(min(height - 356, height * 0.56), 180)
    }
}

/// Hasard reproductible : le béton ne change pas d'un dessin à l'autre.
private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Le décor : mur du fond en béton banché, murs latéraux, sol ciré qui reflète le mur.
struct ConcreteRoom: View {
    /// Assombri derrière les écrans de contenu, pour laisser le texte lisible.
    var dimmed = false
    /// La lampe est allumée : elle teinte le sol et le bas du mur.
    var lit = false

    var body: some View {
        Canvas { context, size in
            Self.draw(&context, size, lit: lit)
        }
        .overlay(Color.black.opacity(dimmed ? 0.5 : 0))
        .ignoresSafeArea()
    }

    /// Le grain du béton : un bruit fin, tuilé sur toute la pièce.
    private static let grain: Image? = {
        let side = 256
        var random = SeededRandom(state: 11)
        var pixels = [UInt8](repeating: 0, count: side * side)
        for index in pixels.indices { pixels[index] = UInt8.random(in: 70...185, using: &random) }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(
                  width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ) else { return nil }
        return Image(decorative: image, scale: 2)
    }()

    private static func gray(_ white: Double, _ opacity: Double = 1) -> Color {
        Color(white: white, opacity: opacity)
    }

    private static func draw(_ context: inout GraphicsContext, _ size: CGSize, lit: Bool) {
        let w = size.width, h = size.height
        guard w > 40, h > 40 else { return }
        let all = CGRect(x: 0, y: 0, width: w, height: h)
        let floor = Theme.floorY(h)
        let side = min(w * 0.085, 110)
        // Point de fuite : les arêtes des murs latéraux y convergent.
        let vanishY = floor * 0.6
        let spread = (w / 2) / (w / 2 - side)
        func edgeY(_ y: CGFloat) -> CGFloat { vanishY + (y - vanishY) * spread }
        let wall = CGRect(x: side, y: 0, width: w - 2 * side, height: floor)
        let columns = max(3, Int((wall.width / 250).rounded()))
        let panelWidth = wall.width / CGFloat(columns)
        let panelHeight = panelWidth * 0.5

        // Sol : sombre, plus clair au pied du mur qu'il reflète.
        context.fill(Path(all), with: .linearGradient(
            Gradient(stops: [
                .init(color: gray(0.25), location: 0),
                .init(color: gray(0.15), location: 0.3),
                .init(color: gray(0.085), location: 1),
            ]),
            startPoint: CGPoint(x: 0, y: floor), endPoint: CGPoint(x: 0, y: h)
        ))
        var pool = context
        pool.translateBy(x: w / 2, y: floor + 10)
        pool.scaleBy(x: 1, y: 0.22)
        let poolRadius = w * 0.4
        pool.fill(
            Path(ellipseIn: CGRect(x: -poolRadius, y: -poolRadius, width: 2 * poolRadius, height: 2 * poolRadius)),
            with: .radialGradient(Gradient(colors: [gray(1, 0.1), gray(1, 0)]), center: .zero, startRadius: 0, endRadius: poolRadius)
        )
        // Les joints verticaux se prolongent dans le reflet, puis s'éteignent.
        var mirrored = Path()
        for column in 1..<columns {
            let x = wall.minX + CGFloat(column) * panelWidth
            mirrored.move(to: CGPoint(x: x, y: floor))
            mirrored.addLine(to: CGPoint(x: x, y: floor + 72))
        }
        context.stroke(mirrored, with: .linearGradient(
            Gradient(colors: [gray(0, 0.2), gray(0, 0)]),
            startPoint: CGPoint(x: 0, y: floor), endPoint: CGPoint(x: 0, y: floor + 72)
        ), lineWidth: 1)

        // Mur du fond, éclairé d'en haut.
        context.fill(Path(wall), with: .linearGradient(
            Gradient(stops: [
                .init(color: gray(0.3), location: 0),
                .init(color: gray(0.41), location: 0.45),
                .init(color: gray(0.35), location: 1),
            ]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: floor)
        ))
        var onWall = context
        onWall.clip(to: Path(wall))
        // Chaque panneau a sa teinte, comme autant de coulées.
        var random = SeededRandom(state: 3)
        var rowBottom = floor
        var seams = Path()
        var holes = Path()
        var holeLights = Path()
        while rowBottom > 0 {
            if rowBottom < floor {
                seams.move(to: CGPoint(x: wall.minX, y: rowBottom))
                seams.addLine(to: CGPoint(x: wall.maxX, y: rowBottom))
            }
            for column in 0..<columns {
                let panel = CGRect(x: wall.minX + CGFloat(column) * panelWidth, y: rowBottom - panelHeight, width: panelWidth, height: panelHeight)
                let tone = Double.random(in: -1...1, using: &random)
                onWall.fill(Path(panel), with: .color(tone > 0 ? gray(1, 0.028 * tone) : gray(0, -0.05 * tone)))
                for fx in [1.0 / 6, 0.5, 5.0 / 6] {
                    for fy in [0.25, 0.75] {
                        let center = CGPoint(x: panel.minX + fx * panelWidth, y: rowBottom - fy * panelHeight)
                        holes.addEllipse(in: CGRect(x: center.x - 1.5, y: center.y - 1.5, width: 3, height: 3))
                        holeLights.addEllipse(in: CGRect(x: center.x - 1.5, y: center.y - 0.7, width: 3, height: 3))
                    }
                }
            }
            rowBottom -= panelHeight
        }
        for column in 1..<columns {
            let x = wall.minX + CGFloat(column) * panelWidth
            seams.move(to: CGPoint(x: x, y: 0))
            seams.addLine(to: CGPoint(x: x, y: floor))
        }
        // Coulures et nuages du béton.
        onWall.drawLayer { layer in
            layer.addFilter(.blur(radius: 26))
            for _ in 0..<70 {
                let bw = CGFloat.random(in: 0.05...0.16, using: &random) * wall.width
                let bh = bw * CGFloat.random(in: 0.3...0.8, using: &random)
                let x = wall.minX + CGFloat.random(in: 0...1, using: &random) * wall.width - bw / 2
                let y = CGFloat.random(in: 0...1, using: &random) * wall.height - bh / 2
                let light = Bool.random(using: &random)
                layer.fill(Path(ellipseIn: CGRect(x: x, y: y, width: bw, height: bh)), with: .color(light ? gray(1, 0.03) : gray(0, 0.07)))
            }
        }
        // La lumière tombe au centre du mur.
        let glowRadius = wall.width * 0.5
        let glowCenter = CGPoint(x: w / 2, y: floor * 0.42)
        onWall.fill(
            Path(ellipseIn: CGRect(x: glowCenter.x - glowRadius, y: glowCenter.y - glowRadius, width: 2 * glowRadius, height: 2 * glowRadius)),
            with: .radialGradient(Gradient(colors: [gray(1, 0.1), gray(1, 0)]), center: glowCenter, startRadius: 0, endRadius: glowRadius)
        )
        onWall.stroke(seams.offsetBy(dx: 0.75, dy: 0.75), with: .color(gray(1, 0.05)), lineWidth: 0.5)
        onWall.stroke(seams, with: .color(gray(0, 0.3)), lineWidth: 1)
        onWall.fill(holeLights, with: .color(gray(1, 0.07)))
        onWall.fill(holes, with: .color(gray(0, 0.45)))
        // L'ombre se creuse au pied du mur et dans ses angles.
        onWall.fill(Path(CGRect(x: wall.minX, y: floor - 56, width: wall.width, height: 56)), with: .linearGradient(
            Gradient(colors: [gray(0, 0), gray(0, 0.26)]),
            startPoint: CGPoint(x: 0, y: floor - 56), endPoint: CGPoint(x: 0, y: floor)
        ))
        for x in [wall.minX, wall.maxX] {
            let inward: CGFloat = x == wall.minX ? 48 : -48
            onWall.fill(Path(CGRect(x: min(x, x + inward), y: 0, width: 48, height: floor)), with: .linearGradient(
                Gradient(colors: [gray(0, 0.24), gray(0, 0)]),
                startPoint: CGPoint(x: x, y: 0), endPoint: CGPoint(x: x + inward, y: 0)
            ))
        }

        // Murs latéraux, dans l'ombre.
        for left in [true, false] {
            let outer: CGFloat = left ? 0 : w
            let inner: CGFloat = left ? side : w - side
            var face = Path()
            face.move(to: CGPoint(x: outer, y: edgeY(0)))
            face.addLine(to: CGPoint(x: inner, y: 0))
            face.addLine(to: CGPoint(x: inner, y: floor))
            face.addLine(to: CGPoint(x: outer, y: edgeY(floor)))
            face.closeSubpath()
            context.fill(face, with: .linearGradient(
                Gradient(colors: [gray(0.1), gray(0.22)]),
                startPoint: CGPoint(x: outer, y: 0), endPoint: CGPoint(x: inner, y: 0)
            ))
            var sideSeams = Path()
            var y = floor - panelHeight
            while y > -panelHeight {
                sideSeams.move(to: CGPoint(x: inner, y: y))
                sideSeams.addLine(to: CGPoint(x: outer, y: edgeY(y)))
                y -= panelHeight
            }
            var onSide = context
            onSide.clip(to: face)
            onSide.stroke(sideSeams, with: .color(gray(0, 0.28)), lineWidth: 1)
            var corner = Path()
            corner.move(to: CGPoint(x: inner, y: 0))
            corner.addLine(to: CGPoint(x: inner, y: floor))
            corner.addLine(to: CGPoint(x: outer, y: edgeY(floor)))
            context.stroke(corner, with: .color(gray(0, 0.5)), lineWidth: 1)
        }
        var floorLine = Path()
        floorLine.move(to: CGPoint(x: side, y: floor))
        floorLine.addLine(to: CGPoint(x: w - side, y: floor))
        context.stroke(floorLine, with: .color(gray(0, 0.55)), lineWidth: 1)

        // La lampe allumée rougit le sol autour d'elle et le bas du mur.
        if lit {
            var spill = context
            spill.translateBy(x: w / 2, y: floor + 24)
            spill.scaleBy(x: 1, y: 0.3)
            let radius = min(w * 0.3, 360)
            spill.fill(
                Path(ellipseIn: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius)),
                with: .radialGradient(Gradient(colors: [Theme.record.opacity(0.3), Theme.record.opacity(0)]), center: .zero, startRadius: 0, endRadius: radius)
            )
            let wallRadius = min(w * 0.22, 260)
            let wallCenter = CGPoint(x: w / 2, y: floor - 40)
            onWall.fill(
                Path(ellipseIn: CGRect(x: wallCenter.x - wallRadius, y: wallCenter.y - wallRadius, width: 2 * wallRadius, height: 2 * wallRadius)),
                with: .radialGradient(Gradient(colors: [Theme.record.opacity(0.16), Theme.record.opacity(0)]), center: wallCenter, startRadius: 0, endRadius: wallRadius)
            )
        }

        // Grain.
        if let grain {
            var grained = context
            grained.blendMode = .overlay
            grained.opacity = 0.2
            grained.fill(Path(all), with: .tiledImage(grain))
        }
        // Les bords tombent dans l'ombre.
        context.fill(Path(all), with: .radialGradient(
            Gradient(colors: [gray(0, 0), gray(0, 0.55)]),
            center: CGPoint(x: w / 2, y: h * 0.42), startRadius: min(w, h) * 0.32, endRadius: max(w, h) * 0.76
        ))
    }
}

/// L'humeur du bouton central.
enum OrbMood {
    case idle, alert, recording, working
}

extension MenuState {
    var mood: OrbMood {
        switch self {
        case .idle: .idle
        case .callDetected: .alert
        case .recording: .recording
        case .transcribing: .working
        }
    }

    var title: String {
        switch self {
        case .idle: tr("state.ready")
        case .callDetected: tr("state.callDetected")
        case .recording: tr("state.recording")
        case .transcribing: tr("state.transcribing")
        }
    }

    /// Couleur de la pastille d'état.
    var dot: Color {
        switch self {
        case .idle: Theme.muted
        case .transcribing: .white
        case .callDetected: .orange
        case .recording: Theme.record
        }
    }

    var isRecording: Bool {
        if case .recording = self { return true }
        return false
    }
}

/// La ligne sous le titre d'état : app qui parle, chrono, attente.
struct StateSubtitle: View {
    let state: MenuState

    var body: some View {
        switch state {
        case .idle: Text(tr("state.idle.subtitle"))
        case let .callDetected(app): Text(tr("state.usingMic", app.name))
        case let .recording(since): Text(since, style: .timer).monospacedDigit()
        case .transcribing: Text(tr("state.transcribing.subtitle"))
        }
    }
}

/// La lampe d'enregistrement : un globe de verre dépoli sur son pied. Éteinte au repos, elle
/// s'allume par à-coups quand un appel est détecté, reste rouge pendant l'enregistrement et
/// respire en blanc pendant la transcription.
struct RecordOrb: View {
    let mood: OrbMood
    var size: CGFloat = Theme.orbSize

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: mood == .idle)) { timeline in
            globe(timeline.date.timeIntervalSinceReferenceDate)
        }
        .frame(width: size, height: size)
    }

    private func globe(_ time: Double) -> some View {
        let breath = 0.5 + 0.5 * sin(time * (mood == .alert ? 4.2 : 1.6))
        let red: Double = switch mood {
        case .idle, .working: 0
        case .alert: 0.15 + 0.6 * breath
        case .recording: 0.9 + 0.1 * breath
        }
        let white = mood == .working ? 0.25 + 0.75 * breath : 0
        return ZStack {
            Circle().fill(RadialGradient(
                colors: [Color(white: 0.93), Color(white: 0.76), Color(white: 0.4)],
                center: UnitPoint(x: 0.4, y: 0.26), startRadius: 0, endRadius: size * 0.82
            ))
            Circle()
                .fill(RadialGradient(
                    colors: [Color(red: 1, green: 0.78, blue: 0.7), Theme.record, Color(red: 0.46, green: 0.08, blue: 0.06)],
                    center: UnitPoint(x: 0.46, y: 0.42), startRadius: 0, endRadius: size * 0.6
                ))
                .opacity(red)
            Circle().fill(Color.white.opacity(0.4 * white))
            // Le sol renvoie un peu de lumière sous le globe.
            Circle().fill(LinearGradient(colors: [.white.opacity(0), .white.opacity(0.1)], startPoint: .center, endPoint: .bottom))
            Circle().strokeBorder(Color.black.opacity(0.2), lineWidth: 0.5)
        }
        .frame(width: size, height: size)
        // Le halo de la lampe allumée, derrière le globe et sans peser sur la mise en page.
        .background {
            Circle()
                .fill(RadialGradient(
                    colors: [Theme.record.opacity(0.32 * red), Theme.record.opacity(0)],
                    center: .center, startRadius: size * 0.45, endRadius: size * 1.0
                ))
                .frame(width: size * 2, height: size * 2)
        }
    }
}

/// La lampe posée au sol : son pied, son ombre de contact et son reflet dans le béton ciré.
struct GroundedOrb: View {
    let mood: OrbMood
    var size: CGFloat = Theme.orbSize
    static let reflectionHeight: CGFloat = 32

    var body: some View {
        VStack(spacing: 0) {
            lamp
                .background(alignment: .bottom) {
                    Circle()
                        .fill(RadialGradient(colors: [.black.opacity(0.7), .black.opacity(0)], center: .center, startRadius: 0, endRadius: size * 0.5))
                        .frame(width: size, height: size)
                        .scaleEffect(x: 1, y: 0.12)
                        .offset(y: size * 0.5)
                }
            lamp
                .scaleEffect(x: 1, y: -1)
                .opacity(0.2)
                .frame(height: Self.reflectionHeight, alignment: .top)
                .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                .allowsHitTesting(false)
        }
    }

    private var lamp: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 2)
                .fill(LinearGradient(colors: [Color(white: 0.26), Color(white: 0.1)], startPoint: .top, endPoint: .bottom))
                .frame(width: size * 0.34, height: size * 0.1)
            RecordOrb(mood: mood, size: size)
                .padding(.bottom, size * 0.05)
        }
    }
}

/// Capsule tracée à la main : le contour de `Capsule` laisse un trait droit à ses extrémités.
struct Pill: Shape {
    func path(in rect: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: min(rect.width, rect.height) / 2, style: .circular)
    }
}

/// Bouton en capsule : verre par défaut, plein pour l'action principale, rouge pour enregistrer.
struct GlassButtonStyle: ButtonStyle {
    enum Kind { case glass, solid, record, danger }
    var kind: Kind = .glass
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        GlassButtonBody(configuration: configuration, kind: kind, compact: compact)
    }
}

private struct GlassButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: GlassButtonStyle.Kind
    let compact: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, compact ? 10 : 16)
            .frame(height: compact ? 28 : 36)
            .background(shape.fill(fill))
            .overlay(shape.stroke(Theme.edge, lineWidth: 1).padding(0.5))
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }

    /// Capsule pour les actions de l'accueil, coins de 8 pour les commandes des panneaux.
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: compact ? 8 : 18, style: .continuous)
    }

    private var foreground: Color {
        switch kind {
        case .glass: .white.opacity(0.92)
        case .solid: .black.opacity(0.85)
        case .record: .white
        case .danger: Color(red: 1, green: 0.5, blue: 0.45)
        }
    }

    private var fill: Color {
        switch kind {
        case .glass, .danger: Color.white.opacity(0.09)
        case .solid: Color(white: 0.93)
        case .record: Theme.record
        }
    }
}

extension View {
    /// Panneau de verre sombre posé sur le décor.
    func glassPanel(radius: CGFloat = 16) -> some View {
        self
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.panel))
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.edge))
    }
}

/// Champ de recherche en capsule.
struct GlassSearchField: View {
    let text: Binding<String>
    var height: CGFloat = 44
    var onSubmit: () -> Void = {}
    /// Flèche d'envoi à droite, comme sur l'accueil.
    var showsSubmit = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("", text: text, prompt: Text(tr("search.prompt")))
                .textFieldStyle(.plain)
                .onSubmit(onSubmit)
            if showsSubmit {
                Button(action: onSubmit) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: height - 14, height: height - 14)
                        .background(Circle().fill(Color.white.opacity(0.16)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, height * 0.36)
        .padding(.trailing, showsSubmit ? 7 : height * 0.36)
        .frame(height: height)
        .background(Pill().fill(Color.black.opacity(0.22)))
        .background(Pill().fill(Theme.glass))
        .overlay(Pill().stroke(Theme.edge, lineWidth: 1).padding(0.5))
    }
}
