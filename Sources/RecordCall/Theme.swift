import AppKit
import RecordCallCore
import SwiftUI

/// Le style de l'app : une pièce en béton, du verre sombre, un seul objet au centre.
enum Theme {
    static let edge = Color.white.opacity(0.14)
    static let glass = Color.white.opacity(0.10)
    static let panel = Color.black.opacity(0.62)
    static let record = Color(red: 0.93, green: 0.27, blue: 0.22)
    static let ready = Color(red: 0.36, green: 0.62, blue: 1.0)
    static let orbSize: CGFloat = 132
    /// Place laissée au dock en bas de la fenêtre.
    static let dockClearance: CGFloat = 90

    /// Hauteur de la ligne où le mur rencontre le sol ; l'accueil y pose son bouton.
    static func floorY(_ height: CGFloat) -> CGFloat {
        max(min(height - 316, height * 0.56), 180)
    }
}

/// Hasard reproductible : les taches du béton ne bougent pas d'un dessin à l'autre.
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

/// Le décor : mur du fond en panneaux de béton banché, murs latéraux, sol sombre.
struct ConcreteRoom: View {
    /// Assombri derrière les écrans de contenu, pour laisser le texte lisible.
    var dimmed = false

    var body: some View {
        Canvas { context, size in
            Self.draw(&context, size)
        }
        .overlay(Color.black.opacity(dimmed ? 0.3 : 0))
        .ignoresSafeArea()
    }

    private static func gray(_ white: Double, _ opacity: Double = 1) -> Color {
        Color(white: white, opacity: opacity)
    }

    private static func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        let w = size.width, h = size.height
        guard w > 40, h > 40 else { return }
        let floor = Theme.floorY(h)
        let side = min(w * 0.085, 110)
        // Point de fuite : les arêtes des murs latéraux y convergent.
        let vanishY = floor * 0.6
        let spread = (w / 2) / (w / 2 - side)
        func edgeY(_ y: CGFloat) -> CGFloat { vanishY + (y - vanishY) * spread }

        // Sol.
        context.fill(
            Path(CGRect(x: 0, y: 0, width: w, height: h)),
            with: .linearGradient(
                Gradient(colors: [gray(0.27), gray(0.14), gray(0.09)]),
                startPoint: CGPoint(x: 0, y: floor), endPoint: CGPoint(x: 0, y: h)
            )
        )
        var pool = context
        pool.translateBy(x: w / 2, y: floor + 8)
        pool.scaleBy(x: 1, y: 0.24)
        let poolRadius = w * 0.42
        pool.fill(
            Path(ellipseIn: CGRect(x: -poolRadius, y: -poolRadius, width: 2 * poolRadius, height: 2 * poolRadius)),
            with: .radialGradient(Gradient(colors: [gray(1, 0.14), gray(1, 0)]), center: .zero, startRadius: 0, endRadius: poolRadius)
        )

        // Mur du fond.
        let wall = CGRect(x: side, y: 0, width: w - 2 * side, height: floor)
        context.fill(
            Path(wall),
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: gray(0.22), location: 0),
                    .init(color: gray(0.40), location: 0.72),
                    .init(color: gray(0.36), location: 1),
                ]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: floor)
            )
        )
        var onWall = context
        onWall.clip(to: Path(wall))
        let glowRadius = wall.width * 0.45
        let glowCenter = CGPoint(x: w / 2, y: floor * 0.62)
        onWall.fill(
            Path(ellipseIn: CGRect(x: glowCenter.x - glowRadius, y: glowCenter.y - glowRadius, width: 2 * glowRadius, height: 2 * glowRadius)),
            with: .radialGradient(Gradient(colors: [gray(1, 0.10), gray(1, 0)]), center: glowCenter, startRadius: 0, endRadius: glowRadius)
        )
        // Taches du béton.
        var random = SeededRandom(state: 7)
        onWall.drawLayer { layer in
            layer.addFilter(.blur(radius: 24))
            for _ in 0..<60 {
                let bw = CGFloat.random(in: 0.08...0.26, using: &random) * wall.width
                let bh = bw * CGFloat.random(in: 0.3...0.7, using: &random)
                let x = wall.minX + CGFloat.random(in: 0...1, using: &random) * wall.width - bw / 2
                let y = CGFloat.random(in: 0...1, using: &random) * wall.height - bh / 2
                let light = Bool.random(using: &random)
                layer.fill(Path(ellipseIn: CGRect(x: x, y: y, width: bw, height: bh)), with: .color(light ? gray(1, 0.04) : gray(0, 0.07)))
            }
        }
        // Joints des panneaux et trous de banche.
        let columns = max(3, Int((wall.width / 240).rounded()))
        let panelWidth = wall.width / CGFloat(columns)
        let panelHeight = panelWidth * 0.5
        var seams = Path()
        var holes = Path()
        for column in 1..<columns {
            let x = wall.minX + CGFloat(column) * panelWidth
            seams.move(to: CGPoint(x: x, y: 0))
            seams.addLine(to: CGPoint(x: x, y: floor))
        }
        var rowBottom = floor
        while rowBottom > 0 {
            if rowBottom < floor {
                seams.move(to: CGPoint(x: wall.minX, y: rowBottom))
                seams.addLine(to: CGPoint(x: wall.maxX, y: rowBottom))
            }
            for column in 0..<columns {
                for fx in [1.0 / 6, 0.5, 5.0 / 6] {
                    for fy in [0.25, 0.75] {
                        let center = CGPoint(x: wall.minX + (CGFloat(column) + fx) * panelWidth, y: rowBottom - fy * panelHeight)
                        holes.addEllipse(in: CGRect(x: center.x - 1.8, y: center.y - 1.8, width: 3.6, height: 3.6))
                    }
                }
            }
            rowBottom -= panelHeight
        }
        onWall.stroke(seams.offsetBy(dx: 1, dy: 1), with: .color(gray(1, 0.045)), lineWidth: 1)
        onWall.stroke(seams, with: .color(gray(0, 0.28)), lineWidth: 1)
        onWall.fill(holes, with: .color(gray(0, 0.4)))

        // Murs latéraux.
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
                Gradient(colors: [gray(0.12), gray(0.25)]),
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
            onSide.stroke(sideSeams, with: .color(gray(0, 0.26)), lineWidth: 1)
            var corner = Path()
            corner.move(to: CGPoint(x: inner, y: 0))
            corner.addLine(to: CGPoint(x: inner, y: floor))
            corner.addLine(to: CGPoint(x: outer, y: edgeY(floor)))
            context.stroke(corner, with: .color(gray(0, 0.45)), lineWidth: 1.5)
        }
        var floorLine = Path()
        floorLine.move(to: CGPoint(x: side, y: floor))
        floorLine.addLine(to: CGPoint(x: w - side, y: floor))
        context.stroke(floorLine, with: .color(gray(0, 0.5)), lineWidth: 1.5)

        // Les bords tombent dans l'ombre.
        context.fill(
            Path(CGRect(x: 0, y: 0, width: w, height: h)),
            with: .radialGradient(
                Gradient(colors: [gray(0, 0), gray(0, 0.5)]),
                center: CGPoint(x: w / 2, y: h * 0.45), startRadius: min(w, h) * 0.35, endRadius: max(w, h) * 0.78
            )
        )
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
        case .idle, .transcribing: Theme.ready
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

/// Le bouton d'enregistrement, en volume : une coque claire, un puits sombre, un cœur rouge.
/// Il bat quand un appel est détecté, luit pendant l'enregistrement, ondule pendant la transcription.
struct RecordOrb: View {
    let mood: OrbMood
    var size: CGFloat = Theme.orbSize

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: mood == .idle)) { timeline in
            face(timeline.date.timeIntervalSinceReferenceDate)
        }
        .frame(width: size, height: size)
    }

    private var coreColor: Color {
        mood == .idle ? Color(red: 0.66, green: 0.22, blue: 0.19) : Theme.record
    }

    private func face(_ time: Double) -> some View {
        let pulse = 0.5 + 0.5 * sin(time * (mood == .alert ? 5 : 2.2))
        let ring = (time / 1.8).truncatingRemainder(dividingBy: 1)
        return ZStack {
            if mood == .alert || mood == .recording {
                Circle()
                    .strokeBorder(Theme.record.opacity(0.6 * (1 - ring)), lineWidth: max(1, size * 0.018))
                    .scaleEffect(1 + 0.32 * ring)
            }
            Circle().fill(RadialGradient(
                colors: [Color(white: 0.97), Color(white: 0.83), Color(white: 0.5)],
                center: UnitPoint(x: 0.36, y: 0.26), startRadius: 0, endRadius: size * 0.78
            ))
            Circle()
                .fill(LinearGradient(colors: [Color(white: 0.04), Color(white: 0.2)], startPoint: .top, endPoint: .bottom))
                .frame(width: size * 0.74, height: size * 0.74)
            Circle()
                .strokeBorder(
                    LinearGradient(colors: [Color(white: 0.3, opacity: 0.6), Color(white: 1, opacity: 0.7)], startPoint: .top, endPoint: .bottom),
                    lineWidth: max(0.5, size * 0.012)
                )
                .frame(width: size * 0.74, height: size * 0.74)
            if mood == .working {
                HStack(spacing: size * 0.045) {
                    ForEach(0..<5, id: \.self) { index in
                        Pill()
                            .fill(Color.white.opacity(0.92))
                            .frame(width: size * 0.055, height: size * (0.12 + 0.26 * (0.5 + 0.5 * sin(time * 6 + Double(index) * 1.1))))
                    }
                }
            } else {
                Circle()
                    .fill(RadialGradient(
                        colors: [coreColor.opacity(1), coreColor.opacity(0.78)],
                        center: UnitPoint(x: 0.4, y: 0.32), startRadius: 0, endRadius: size * 0.32
                    ))
                    .frame(width: size * 0.5, height: size * 0.5)
                    .scaleEffect(mood == .recording ? 0.92 + 0.08 * pulse : 1)
                    .shadow(
                        color: Theme.record.opacity(mood == .recording ? 0.45 + 0.4 * pulse : mood == .alert ? 0.7 * pulse : 0),
                        radius: size * 0.12
                    )
            }
        }
    }
}

/// Le bouton posé au sol : son ombre de contact et son reflet dans le béton ciré.
struct GroundedOrb: View {
    let mood: OrbMood
    var size: CGFloat = Theme.orbSize
    static let reflectionHeight: CGFloat = 34

    var body: some View {
        VStack(spacing: 0) {
            RecordOrb(mood: mood, size: size)
                .background(alignment: .bottom) {
                    Circle()
                        .fill(RadialGradient(colors: [.black.opacity(0.65), .black.opacity(0)], center: .center, startRadius: 0, endRadius: size * 0.55))
                        .frame(width: size * 1.1, height: size * 1.1)
                        .scaleEffect(x: 1, y: 0.14)
                        .offset(y: size * 0.55)
                }
            RecordOrb(mood: mood, size: size)
                .scaleEffect(x: 1, y: -1)
                .opacity(0.22)
                .frame(height: Self.reflectionHeight, alignment: .top)
                .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                .allowsHitTesting(false)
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
            .padding(.horizontal, compact ? 11 : 15)
            .padding(.vertical, compact ? 5 : 8)
            .background(Pill().fill(fill))
            .overlay(Pill().stroke(Theme.edge, lineWidth: 1).padding(0.5))
            .contentShape(Pill())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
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
        case .glass, .danger: Color.white.opacity(0.11)
        case .solid: Color.white.opacity(0.92)
        case .record: Theme.record
        }
    }
}

extension View {
    /// Panneau de verre sombre posé sur le décor.
    func glassPanel(radius: CGFloat = 20) -> some View {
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
