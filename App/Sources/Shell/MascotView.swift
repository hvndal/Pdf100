import SwiftUI

/// The mascot: the logo's laughing page with its four tools travelling around it. Drawn as shapes, so it is sharp at any size.
/// Decorative, so VoiceOver skips it. Holds still when Reduce Motion is on.
struct MascotView: View {
    enum Mood: Hashable { case idle, wave, working, happy, sad }
    let mood: Mood
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var still

    init(mood: Mood) { self.mood = mood }

    var body: some View {
        ZStack {
            TimelineView(.animation(minimumInterval: 1.0 / 40, paused: still)) { clock in
                MascotArt(pose: .at(still ? 0 : clock.date.timeIntervalSince(start), mood: mood, still: still))
            }
            .id(mood)
            .transition(.opacity)
        }
        .aspectRatio(MascotArt.box.width / MascotArt.box.height, contentMode: .fit)
        .animation(Motion.settle, value: mood)
        .onChange(of: mood) { start = Date() }
        .accessibilityHidden(true)
    }
}

/// Everything about the drawing that can move.
struct MascotPose {
    enum Eye { case open, arc }
    enum Mouth { case laugh, small, frown }
    var leftEye = Eye.arc
    var rightEye = Eye.open
    /// 1 is wide open, 0 is shut.
    var openness = 1.0
    /// How far the pupils' highlight looks to the side, -1 to 1.
    var gaze = 0.0
    var mouth = Mouth.laugh
    var tilt = Angle.zero
    var lift = 0.0
    var squash = 0.0
    /// How far the tools have travelled, in laps.
    var travel = 0.0
    var toolScale: [Double] = [1, 1, 1, 1]
    var faceOpacity = 1.0

    static func at(_ t: Double, mood: MascotView.Mood, still: Bool) -> MascotPose {
        var p = MascotPose()
        switch mood {
        case .idle:
            break
        case .wave:
            // Three quick rocks to say hello, then a rest, over and over.
            let c = t.truncatingRemainder(dividingBy: 3.6)
            if c < 1.5 { p.tilt = .degrees(7 * sin(c / 1.5 * 3 * 2 * .pi) * (1 - c / 1.5)) }
        case .working:
            p.leftEye = .open; p.mouth = .small
            p.gaze = still ? 0 : sin(t * 1.7)
        case .happy:
            p.leftEye = .arc; p.rightEye = .arc
            // One jump that settles, then a small hop now and then.
            let c = t.truncatingRemainder(dividingBy: 2.8)
            if !still, c < 0.9 { let k = abs(sin(c / 0.45 * .pi)) * (1 - c / 0.9); p.lift = 46 * k; p.squash = 0.04 * (1 - k) * (1 - c / 0.9) }
        case .sad:
            p.leftEye = .open; p.mouth = .frown; p.tilt = .degrees(-4); p.lift = -10
        }
        guard !still else { return p }
        // A gentle float, and a blink about every three and a half seconds.
        p.lift += (mood == .sad ? 3 : 7) * sin(t * 1.6)
        let b = t.truncatingRemainder(dividingBy: 3.4)
        if b > 3.2 { p.openness = max(0.06, abs((b - 3.3) / 0.1)) }
        let speed: Double = switch mood { case .working: 0.16; case .sad: 0.01; case .happy: 0.06; case .idle, .wave: 0.03 }
        p.travel = t * speed
        for i in 0..<4 { p.toolScale[i] = 1 + 0.03 * sin(t * 2.1 + Double(i) * 1.7) }
        return p
    }
}

/// One frame of the drawing. Numbers are the logo's own coordinates.
struct MascotArt: View {
    let pose: MascotPose
    /// When set, the drawing sits in the middle of a larger canvas at this width, magnified around the white page. Used by the launch.
    var camera: (width: Double, zoom: Double)?
    static let box = CGRect(x: 24, y: 140, width: 976, height: 750)
    /// The middle of the white page, for the launch zoom.
    static let pageCenter = CGPoint(x: 512, y: 632)

    var body: some View {
        Canvas { g, size in
            if let camera {
                let k = CGFloat(camera.width) / Self.box.width, zoom = k * CGFloat(camera.zoom)
                g.translateBy(x: size.width / 2 + (Self.pageCenter.x - Self.box.midX) * k, y: size.height / 2 + (Self.pageCenter.y - Self.box.midY) * k)
                g.scaleBy(x: zoom, y: zoom)
                g.translateBy(x: -Self.pageCenter.x, y: -Self.pageCenter.y)
            } else {
                let k = min(size.width / Self.box.width, size.height / Self.box.height)
                g.translateBy(x: size.width / 2, y: size.height / 2)
                g.scaleBy(x: k, y: k)
                g.translateBy(x: -Self.box.midX, y: -Self.box.midY)
            }
            Self.drawOrbit(g, pose)
            Self.drawPage(g, pose)
        }
    }

    // MARK: Colors. Fixed on purpose: the mascot looks the same in light and dark.
    private static let ink = GraphicsContext.Shading.color(Color(red: 0x22 / 255, green: 0x14 / 255, blue: 0x1A / 255))
    private static let blush = GraphicsContext.Shading.color(Color(red: 0xFA / 255, green: 0xD9 / 255, blue: 0xE0 / 255))
    private static let fold = GraphicsContext.Shading.color(Color(red: 0xF0 / 255, green: 0xA8 / 255, blue: 0xB8 / 255))
    private static let tongue = GraphicsContext.Shading.color(Color(red: 0xE5 / 255, green: 0x50 / 255, blue: 0x6B / 255))
    private static let word = GraphicsContext.Shading.color(Theme.crimsonFill)
    private static let white = GraphicsContext.Shading.color(.white)
    private static func pen(_ width: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }

    // MARK: Orbit
    /// Degrees above the horizon where the dotted path starts on the left. It ends the same way on the right.
    private static let firstAngle = 187.0, sweep = 194.0, radius = 366.0
    /// Where each tool rests along the path in the logo, 0 to 1.
    private static let rest = [0.108, 0.361, 0.639, 0.892]

    private static func drawOrbit(_ g: GraphicsContext, _ pose: MascotPose) {
        var dots = Path()
        dots.addArc(center: pageCenter, radius: radius, startAngle: .degrees(-firstAngle), endAngle: .degrees(-firstAngle + sweep), clockwise: false)
        var faint = g
        faint.opacity = 0.75
        faint.stroke(dots, with: fold, style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round, dash: [1, 30]))
        for i in 0..<4 {
            let along = (rest[i] + pose.travel).truncatingRemainder(dividingBy: 1)
            let angle = (firstAngle - along * sweep) * .pi / 180
            // Tools shrink away at the right end and grow back at the left.
            let edge = min(1, min(along, 1 - along) / 0.07)
            let scale = max(0.001, pose.toolScale[i] * edge)
            var t = g
            t.translateBy(x: pageCenter.x + radius * cos(angle), y: pageCenter.y - radius * sin(angle))
            t.scaleBy(x: scale, y: scale)
            switch i { case 0: drawPen(t); case 1: drawPointer(t); case 2: drawPin(t); default: drawLock(t) }
        }
    }
    private static func drawPen(_ base: GraphicsContext) {
        var g = base
        g.rotate(by: .degrees(135)); g.scaleBy(x: 1.2, y: 1.2); g.translateBy(x: 0, y: 85)
        g.fill(Shapes.pen, with: blush); g.stroke(Shapes.pen, with: ink, style: pen(11))
        g.fill(Shapes.nib, with: white); g.stroke(Shapes.nib, with: ink, style: pen(11))
        g.fill(Shapes.nibTip, with: ink); g.stroke(Shapes.nibTip, with: ink, style: pen(5))
        g.stroke(Shapes.penBand, with: ink, style: pen(11))
    }
    private static func drawPointer(_ base: GraphicsContext) {
        var g = base
        g.rotate(by: .degrees(-6)); g.scaleBy(x: 1.2, y: 1.2); g.translateBy(x: -24, y: 107)
        g.fill(Shapes.pointer, with: white); g.stroke(Shapes.pointer, with: ink, style: pen(11))
    }
    private static func drawPin(_ base: GraphicsContext) {
        var g = base
        g.rotate(by: .degrees(-45)); g.scaleBy(x: 1.25, y: 1.25); g.translateBy(x: 0, y: 80)
        let handle = Path(CGRect(x: -12, y: -92, width: 24, height: 112))
        g.fill(handle, with: white); g.stroke(handle, with: ink, style: pen(11))
        for (r, color) in [(46.0, white), (25.0, blush)] {
            let ring = Path(ellipseIn: CGRect(x: -r, y: -134 - r, width: r * 2, height: r * 2))
            g.fill(ring, with: color); g.stroke(ring, with: ink, style: pen(11))
        }
    }
    private static func drawLock(_ base: GraphicsContext) {
        var g = base
        g.rotate(by: .degrees(10)); g.scaleBy(x: 1.3, y: 1.3); g.translateBy(x: 0, y: 100)
        g.stroke(Shapes.shackle, with: ink, style: pen(32)); g.stroke(Shapes.shackle, with: white, style: pen(10))
        let box = Path(roundedRect: CGRect(x: -48, y: -104, width: 96, height: 84), cornerRadius: 16)
        g.fill(box, with: white); g.stroke(box, with: ink, style: pen(11))
        g.fill(Path(ellipseIn: CGRect(x: -9, y: -79, width: 18, height: 18)), with: ink)
        g.fill(Path(roundedRect: CGRect(x: -4, y: -70, width: 8, height: 24), cornerRadius: 4), with: ink)
    }

    // MARK: Page and face
    private static func drawPage(_ base: GraphicsContext, _ pose: MascotPose) {
        var g = base
        g.translateBy(x: 512, y: 632 - pose.lift)
        g.rotate(by: pose.tilt)
        // The page is squashed from its bottom edge, so it stays on the ground.
        g.translateBy(x: 0, y: 200); g.scaleBy(x: 1 + pose.squash, y: 1 - pose.squash); g.translateBy(x: 0, y: -200)
        g.scaleBy(x: 0.8, y: 0.8); g.translateBy(x: -512, y: -681.647)
        g.fill(Shapes.page, with: white); g.stroke(Shapes.page, with: ink, style: pen(22))
        g.fill(Shapes.corner, with: fold); g.stroke(Shapes.corner, with: ink, style: pen(20))
        g.opacity = pose.faceOpacity
        g.fill(Shapes.word, with: word)
        g.translateBy(x: 512, y: 584)
        drawEye(g, pose.leftEye, left: true, pose); drawEye(g, pose.rightEye, left: false, pose)
        drawMouth(g, pose.mouth)
    }
    private static func drawEye(_ g: GraphicsContext, _ eye: MascotPose.Eye, left: Bool, _ pose: MascotPose) {
        switch eye {
        case .arc: g.stroke(left ? Shapes.leftArc : Shapes.rightArc, with: ink, style: pen(30))
        case .open:
            let x: CGFloat = left ? -102 : 102, h: CGFloat = 46 * CGFloat(pose.openness)
            g.fill(Path(ellipseIn: CGRect(x: x - 32, y: -26 - h, width: 64, height: h * 2)), with: ink)
            guard pose.openness > 0.6 else { return }
            let look: Double = pose.gaze == 0 ? 1 : pose.gaze
            let shine: CGFloat = x + CGFloat(12 * look)
            g.fill(Path(ellipseIn: CGRect(x: shine - 13, y: -59, width: 26, height: 26)), with: white)
        }
    }
    private static func drawMouth(_ g: GraphicsContext, _ mouth: MascotPose.Mouth) {
        switch mouth {
        case .laugh:
            g.fill(Shapes.laugh, with: ink); g.stroke(Shapes.laugh, with: ink, style: pen(22))
            g.fill(Shapes.teeth, with: white); g.fill(Shapes.tongue, with: tongue)
        case .small: g.stroke(Shapes.smile, with: ink, style: pen(26))
        case .frown: g.stroke(Shapes.frown, with: ink, style: pen(26))
        }
    }

    /// Paths copied from brand/pdf100-logo.svg, plus the extra faces drawn to match.
    private enum Shapes {
        static let pen = Path(svg: "M-20,20 V-118 L0,-190 L20,-118 V20Z")
        static let nib = Path(svg: "M-20,-118 L0,-190 L20,-118Z")
        static let nibTip = Path(svg: "M-7,-166 L0,-190 L7,-166Z")
        static let penBand = Path(svg: "M-20,-70 H20")
        static let pointer = Path(svg: "M-30,-195 V-45 L6,-79 L32,-19 L58,-31 L32,-89 H78Z")
        static let shackle = Path(svg: "M-24,-96 V-130 Q-24,-164 0,-164 Q24,-164 24,-130 V-96")
        static let page = Path(svg: "M234,486 Q234,430 290,430 H690 L790,530 V877.294 Q790,933.294 734,933.294 H290 Q234,933.294 234,877.294Z")
        static let corner = Path(svg: "M690,430 V494 Q690,530 726,530 H790Z")
        static let leftArc = Path(svg: "M-142,-4 Q-102,-70 -62,-4")
        static let rightArc = Path(svg: "M62,-4 Q102,-70 142,-4")
        static let laugh = Path(svg: "M-104,42 Q0,68 104,42 Q96,158 0,158 Q-96,158 -104,42Z")
        static let teeth = Path(svg: "M-88,54 Q0,76 88,54 L82,82 Q0,102 -82,82Z")
        static let tongue = Path(svg: "M-52,138 Q0,96 52,138 Q32,154 0,154 Q-32,154 -52,138Z")
        static let smile = Path(svg: "M-46,86 Q0,122 46,86")
        static let frown = Path(svg: "M-56,126 Q0,70 56,126")
        static let word = Path(svg: """
    M328.43 867.29L308 867.29L308 790L340.02 790Q348.74 790 355.48 793.42Q362.22 796.85 366.03 802.92Q369.83 808.99 369.83 816.94 \
    Q369.83 824.89 366.03 831.02Q362.22 837.15 355.48 840.63Q348.74 844.11 340.02 844.11L328.43 844.11L328.43 867.29ZM328.43 808.66L328.43 825.33 \
    L339.47 825.33Q343.67 825.33 346.26 823.02Q348.86 820.70 348.86 816.94Q348.86 813.30 346.26 810.98Q343.67 808.66 339.47 808.66ZM401.19 867.29 \
    L375.36 867.29L375.36 790L401.19 790Q413.89 790 423.66 794.97Q433.44 799.94 438.96 808.61Q444.48 817.27 444.48 828.65Q444.48 839.91 438.96 848.63 \
    Q433.44 857.36 423.66 862.32Q413.89 867.29 401.19 867.29ZM395.78 809.32L395.78 847.97L401.19 847.97Q406.05 847.97 410.14 846.53 \
    Q414.22 845.10 417.20 842.56Q420.19 840.02 421.84 836.49Q423.50 832.95 423.50 828.65Q423.50 824.34 421.84 820.81Q420.19 817.27 417.20 814.73 \
    Q414.22 812.19 410.14 810.76Q406.05 809.32 401.19 809.32ZM472.64 867.29L452.21 867.29L452.21 790L505.10 790L505.10 808.77L472.64 808.77L472.64 820.03 \
    L498.03 820.03L498.03 838.81L472.64 838.81ZM568.59 867.29L549.27 867.29L549.27 815.18Q545.73 817.16 541.87 818.10Q538 819.04 533.81 818.60 \
    L533.81 800.05Q537.01 800.38 540.16 798.83Q543.30 797.29 546.29 794.80Q549.27 792.32 551.59 790L568.59 790ZM611.87 868.62Q602.16 868.62 594.59 863.48 \
    Q587.03 858.35 582.78 849.35Q578.53 840.35 578.53 828.65Q578.53 816.94 582.78 807.94Q587.03 798.94 594.48 793.81Q601.94 788.67 611.65 788.67 \
    Q621.59 788.67 629.16 793.81Q636.72 798.94 641.03 807.94Q645.33 816.94 645.33 828.65Q645.33 840.35 641.03 849.35Q636.72 858.35 629.21 863.48 \
    Q621.70 868.62 611.87 868.62ZM611.87 850.07Q615.85 850.07 618.89 847.31Q621.92 844.55 623.69 839.74Q625.46 834.94 625.46 828.65 \
    Q625.46 822.24 623.69 817.38Q621.92 812.53 618.83 809.77Q615.74 807 611.65 807Q607.79 807 604.81 809.77Q601.83 812.53 600.11 817.38 \
    Q598.40 822.24 598.40 828.65Q598.40 834.94 600.11 839.74Q601.83 844.55 604.92 847.31Q608.01 850.07 611.87 850.07ZM682.54 868.62 \
    Q672.83 868.62 665.26 863.48Q657.70 858.35 653.45 849.35Q649.20 840.35 649.20 828.65Q649.20 816.94 653.45 807.94Q657.70 798.94 665.15 793.81 \
    Q672.61 788.67 682.32 788.67Q692.26 788.67 699.82 793.81Q707.39 798.94 711.69 807.94Q716 816.94 716 828.65Q716 840.35 711.69 849.35 \
    Q707.39 858.35 699.88 863.48Q692.37 868.62 682.54 868.62ZM682.54 850.07Q686.52 850.07 689.55 847.31Q692.59 844.55 694.36 839.74 \
    Q696.12 834.94 696.12 828.65Q696.12 822.24 694.36 817.38Q692.59 812.53 689.50 809.77Q686.41 807 682.32 807Q678.46 807 675.48 809.77 \
    Q672.49 812.53 670.78 817.38Q669.07 822.24 669.07 828.65Q669.07 834.94 670.78 839.74Q672.49 844.55 675.59 847.31Q678.68 850.07 682.54 850.07Z
    """)
    }
}

extension Path {
    /// Builds a path from the simple SVG path text the logo uses.
    init(svg: String) {
        self.init()
        for step in VectorPath.parse(svg) {
            switch step {
            case let .move(x, y): move(to: CGPoint(x: x, y: y))
            case let .line(x, y): addLine(to: CGPoint(x: x, y: y))
            case let .quad(cx, cy, x, y): addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
            case .close: closeSubpath()
            }
        }
    }
}
