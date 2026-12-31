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

/// Le décor : une pièce en béton banché, calculée une fois par `scripts/render-room.py` et
/// cadrée pour que la ligne du sol tombe là où l'accueil pose sa lampe.
struct ConcreteRoom: View {
    /// Assombri derrière les écrans de contenu, pour laisser le texte lisible.
    var dimmed = false
    /// La lampe est allumée : elle teinte le sol et le bas du mur.
    var lit = false

    /// Hauteur de la ligne du sol dans l'image, en fraction ; donnée par le script de rendu.
    private static let floorLine: CGFloat = 0.4815
    private static let photo: NSImage? = Artwork.room.flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        Canvas { context, size in
            Self.draw(&context, size, lit: lit)
        }
        .overlay(Color.black.opacity(dimmed ? 0.55 : 0))
        .ignoresSafeArea()
    }

    private static func draw(_ context: inout GraphicsContext, _ size: CGSize, lit: Bool) {
        let w = size.width, h = size.height
        guard w > 40, h > 40 else { return }
        let all = CGRect(x: 0, y: 0, width: w, height: h)
        let floor = Theme.floorY(h)
        context.fill(Path(all), with: .color(Color(white: 0.12)))
        if let photo, photo.size.width > 0, photo.size.height > 0 {
            // Assez grande pour couvrir la fenêtre au-dessus et au-dessous de la ligne du sol.
            let scale = max(
                w / photo.size.width,
                floor / (floorLine * photo.size.height),
                (h - floor) / ((1 - floorLine) * photo.size.height)
            )
            let drawn = CGSize(width: photo.size.width * scale, height: photo.size.height * scale)
            context.draw(
                Image(nsImage: photo),
                in: CGRect(x: (w - drawn.width) / 2, y: floor - floorLine * drawn.height, width: drawn.width, height: drawn.height)
            )
        }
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
            var onWall = context
            onWall.clip(to: Path(CGRect(x: 0, y: 0, width: w, height: floor)))
            let wallRadius = min(w * 0.22, 260)
            let wallCenter = CGPoint(x: w / 2, y: floor - 40)
            onWall.fill(
                Path(ellipseIn: CGRect(x: wallCenter.x - wallRadius, y: wallCenter.y - wallRadius, width: 2 * wallRadius, height: 2 * wallRadius)),
                with: .radialGradient(Gradient(colors: [Theme.record.opacity(0.16), Theme.record.opacity(0)]), center: wallCenter, startRadius: 0, endRadius: wallRadius)
            )
        }
        // Le bas de la fenêtre s'assombrit sous le texte et le dock.
        context.fill(Path(CGRect(x: 0, y: floor, width: w, height: h - floor)), with: .linearGradient(
            Gradient(colors: [Color.black.opacity(0), Color.black.opacity(0.5)]),
            startPoint: CGPoint(x: 0, y: floor + 24), endPoint: CGPoint(x: 0, y: h)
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
                    colors: [Theme.record.opacity(size >= 64 ? 0.32 * red : 0), Theme.record.opacity(0)],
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
