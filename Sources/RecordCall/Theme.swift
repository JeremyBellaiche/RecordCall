import AppKit
import RecordCallCore
import SwiftUI

/// The app's style: a concrete studio, a recording lamp standing on the floor, and around
/// it a gray, discreet interface. Red is only used to say "recording".
///
/// The app follows the Mac's appearance: nothing pins a window to dark or light, and every
/// color below resolves against the appearance of the view that draws it. Switching the
/// system appearance while the app runs therefore repaints it at once.
enum Theme {
    /// A color with one value per appearance.
    static func adaptive(dark: NSColor, light: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light }
    }

    private static func adaptive(dark: NSColor, light: NSColor) -> Color {
        Color(nsColor: adaptive(dark: dark, light: light))
    }

    /// Text and marks: white in the dark studio, near-black in daylight. Tints of it
    /// (`ink.opacity`) make the hover and selection backgrounds.
    static let ink: Color = adaptive(dark: .white, light: NSColor(white: 0.09, alpha: 1))
    /// What is written on a surface filled with ink.
    static let paper: Color = adaptive(dark: NSColor(white: 0.1, alpha: 1), light: .white)
    /// Hairline for outlines.
    static let edge: Color = adaptive(dark: NSColor(white: 1, alpha: 0.09), light: NSColor(white: 0, alpha: 0.12))
    /// Background of controls placed on the backdrop.
    static let glass: Color = adaptive(dark: NSColor(white: 1, alpha: 0.08), light: NSColor(white: 0, alpha: 0.06))
    /// Background of content panels.
    static let panel: Color = adaptive(dark: NSColor(white: 0.1, alpha: 0.9), light: NSColor(white: 0.97, alpha: 0.9))
    /// Background of the dock.
    static let dock: Color = adaptive(dark: NSColor(white: 0.12, alpha: 0.86), light: NSColor(white: 0.98, alpha: 0.86))
    /// Opaque background of the small panels: menu bar popover, call prompt.
    static let surface: Color = adaptive(dark: NSColor(white: 0.13, alpha: 1), light: NSColor(white: 0.96, alpha: 1))
    /// The window behind the room, and the room while its image loads.
    static let backdropColor: NSColor = adaptive(dark: NSColor(white: 0.12, alpha: 1), light: NSColor(white: 0.86, alpha: 1))
    /// Veil drawn over the room behind content screens, to keep the text readable.
    static let veil: Color = adaptive(dark: NSColor(white: 0, alpha: 0.55), light: NSColor(white: 1, alpha: 0.5))
    /// Inset of a text field placed on the backdrop.
    static let well: Color = adaptive(dark: NSColor(white: 0, alpha: 0.22), light: NSColor(white: 1, alpha: 0.55))
    /// Background of the main action button.
    static let solid: Color = adaptive(dark: NSColor(white: 0.93, alpha: 1), light: NSColor(white: 0.13, alpha: 1))
    static let record = Color(red: 0.91, green: 0.25, blue: 0.2)
    /// Text of a destructive action.
    static let danger: Color = adaptive(dark: NSColor(red: 1, green: 0.5, blue: 0.45, alpha: 1), light: NSColor(red: 0.76, green: 0.15, blue: 0.11, alpha: 1))
    /// Text and symbols that ask for attention; the system orange is too pale on a light background.
    static let warning: Color = adaptive(dark: .systemOrange, light: NSColor(red: 0.74, green: 0.38, blue: 0, alpha: 1))
    /// Text and symbols that confirm.
    static let positive: Color = adaptive(dark: .systemGreen, light: NSColor(red: 0.1, green: 0.5, blue: 0.22, alpha: 1))
    static let secondary: Color = adaptive(dark: NSColor(white: 1, alpha: 0.62), light: NSColor(white: 0, alpha: 0.64))
    static let muted: Color = adaptive(dark: NSColor(white: 1, alpha: 0.4), light: NSColor(white: 0, alpha: 0.48))
    static let orbSize: CGFloat = 128
    /// Room left for the dock at the bottom of the window.
    static let dockClearance: CGFloat = 88

    /// Height of the line where the wall meets the floor; the home screen stands its lamp there.
    static func floorY(_ height: CGFloat) -> CGFloat {
        max(min(height - 356, height * 0.56), 180)
    }
}

/// The backdrop: a board-formed concrete room, computed once by `scripts/render-room.py` and
/// framed so that the floor line falls where the home screen stands its lamp. Dim in dark
/// appearance, in daylight in light appearance.
struct ConcreteRoom: View {
    /// Veiled behind content screens, to keep the text readable.
    var dimmed = false
    /// The lamp is on: it tints the floor and the bottom of the wall.
    var lit = false

    /// Height of the floor line in the image, as a fraction; given by the render script.
    private static let floorLine: CGFloat = 0.4815
    private static let photo: NSImage? = Artwork.room.flatMap { NSImage(contentsOf: $0) }
    private static let lightPhoto: NSImage? = Artwork.roomLight.flatMap { NSImage(contentsOf: $0) }
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        Canvas { context, size in
            Self.draw(&context, size, lit: lit, dark: dark)
        }
        .overlay(Theme.veil.opacity(dimmed ? 1 : 0))
        .ignoresSafeArea()
    }

    private static func draw(_ context: inout GraphicsContext, _ size: CGSize, lit: Bool, dark: Bool) {
        let w = size.width, h = size.height
        guard w > 40, h > 40 else { return }
        let all = CGRect(x: 0, y: 0, width: w, height: h)
        let floor = Theme.floorY(h)
        context.fill(Path(all), with: .color(Color(white: dark ? 0.12 : 0.86)))
        if let photo = dark ? photo : lightPhoto ?? photo, photo.size.width > 0, photo.size.height > 0 {
            // Large enough to cover the window above and below the floor line.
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
        // The lit lamp reddens the floor around it and the bottom of the wall.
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
        // The bottom of the window fades under the text and the dock: to black in the dark, to white in daylight.
        let fade = dark ? Color.black : Color.white
        context.fill(Path(CGRect(x: 0, y: floor, width: w, height: h - floor)), with: .linearGradient(
            Gradient(colors: [fade.opacity(0), fade.opacity(dark ? 0.5 : 0.45)]),
            startPoint: CGPoint(x: 0, y: floor + 24), endPoint: CGPoint(x: 0, y: h)
        ))
    }
}

/// The mood of the central button.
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

    /// Color of the status badge.
    var dot: Color {
        switch self {
        case .idle: Theme.muted
        case .transcribing: Theme.ink
        case .callDetected: Theme.warning
        case .recording: Theme.record
        }
    }

    var isRecording: Bool {
        if case .recording = self { return true }
        return false
    }
}

/// The line under the status title: app that is talking, timer, waiting.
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

/// The recording lamp: a frosted glass globe on its stand. Off at rest, it
/// flickers on when a call is detected, stays red during recording and
/// breathes in white during transcription.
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
            // The floor reflects a little light under the globe.
            Circle().fill(LinearGradient(colors: [.white.opacity(0), .white.opacity(0.1)], startPoint: .center, endPoint: .bottom))
            Circle().strokeBorder(Color.black.opacity(0.2), lineWidth: 0.5)
        }
        .frame(width: size, height: size)
        // The halo of the lit lamp, behind the globe and without weighing on the layout.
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

/// The lamp standing on the floor: its stand, its contact shadow and its reflection in the polished concrete.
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

/// Hand-drawn capsule: the outline of `Capsule` leaves a straight stroke at its ends.
struct Pill: Shape {
    func path(in rect: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: min(rect.width, rect.height) / 2, style: .circular)
    }
}

/// Capsule button: glass by default, filled for the main action, red for recording.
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

    /// Capsule for the home screen actions, corners of 8 for the panel controls.
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: compact ? 8 : 18, style: .continuous)
    }

    private var foreground: Color {
        switch kind {
        case .glass: Theme.ink.opacity(0.92)
        case .solid: Theme.paper
        case .record: .white
        case .danger: Theme.danger
        }
    }

    private var fill: Color {
        switch kind {
        case .glass, .danger: Theme.glass
        case .solid: Theme.solid
        case .record: Theme.record
        }
    }
}

extension View {
    /// Glass panel placed on the backdrop.
    func glassPanel(radius: CGFloat = 16) -> some View {
        self
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.panel))
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.edge))
    }
}

/// Capsule search field.
struct GlassSearchField: View {
    let text: Binding<String>
    var height: CGFloat = 44
    var onSubmit: () -> Void = {}
    /// Send arrow on the right, as on the home screen.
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
                        .background(Circle().fill(Theme.ink.opacity(0.16)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, height * 0.36)
        .padding(.trailing, showsSubmit ? 7 : height * 0.36)
        .frame(height: height)
        .background(Pill().fill(Theme.well))
        .background(Pill().fill(Theme.glass))
        .overlay(Pill().stroke(Theme.edge, lineWidth: 1).padding(0.5))
    }
}
