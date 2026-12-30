import SwiftUI

/// The logo settles in, then the camera pushes into its white page until that page is the app. 0.9 seconds in all.
/// With Reduce Motion on it is a plain cross-fade.
struct LaunchView: View {
    let onDone: () -> Void
    @State private var start: Date?
    @State private var fading = false
    @Environment(\.accessibilityReduceMotion) private var still
    /// The system's launch screen shows the logo this wide on the paper color. Starting there hides the seam.
    private static let systemWidth: Double = 220 * Double(MascotArt.box.width) / 936
    private static let reds = [Color(red: 0xC9 / 255, green: 0x1D / 255, blue: 0x42 / 255), Color(red: 0xB4 / 255, green: 0x16 / 255, blue: 0x3A / 255)]
    private static let settle: Double = 0.4, zoom: Double = 0.5

    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(paused: still)) { clock in
                let t: Double = still ? 0 : (start.map { clock.date.timeIntervalSince($0) } ?? 0)
                frame(at: t, in: g.size)
            }
        }
        .ignoresSafeArea()
        .opacity(fading ? 0 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("PDF 100")
        .task { await play() }
    }

    private func frame(at t: Double, in size: CGSize) -> some View {
        let full = min(Double(size.width) * 0.8, 420) * Double(MascotArt.box.width) / 936
        let enter = still ? 1 : Self.spring(t / Self.settle)
        let push = Self.ease((t - Self.settle) / Self.zoom)
        let width = Self.systemWidth + (full - Self.systemWidth) * enter
        // Far enough in that the white page covers the whole screen.
        let cover = max(1, Double(max(size.width, size.height)) / (width * 0.32))
        let zoom = pow(cover, push)
        let red = still ? 1 : min(1, t / 0.12)
        let page = max(0, min(1, (push - 0.55) / 0.4))
        return ZStack {
            Theme.paper
            LinearGradient(colors: Self.reds, startPoint: .top, endPoint: .bottom).opacity(red)
            MascotArt(pose: pose(at: t, push: push), camera: (width: width, zoom: zoom))
            // The page takes on the app's background, which matters in dark mode.
            Theme.paper.opacity(page)
        }
    }

    private func pose(at t: Double, push: Double) -> MascotPose {
        var p = MascotPose()
        guard !still else { return p }
        // The tools hop one after another along the path, 60 ms apart.
        for i in 0..<4 {
            let k = (t - Double(i) * 0.06) / 0.22
            p.toolScale[i] = k > 0 && k < 1 ? 1 + 0.18 * sin(k * .pi) : 1
        }
        p.faceOpacity = max(0, 1 - push / 0.6)
        return p
    }
    /// Rises past 1 a little and settles.
    private static func spring(_ k: Double) -> Double { k <= 0 ? 0 : k >= 1 ? 1 : 1 - pow(1 - k, 3) * cos(k * 3.4) }
    private static func ease(_ k: Double) -> Double { let c = min(1, max(0, k)); return c * c * (3 - 2 * c) }

    private func play() async {
        start = Date()
        if still {
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(.easeInOut(duration: 0.3)) { fading = true }
            try? await Task.sleep(for: .milliseconds(300))
        } else {
            try? await Task.sleep(for: .milliseconds(850))
            withAnimation(.easeOut(duration: 0.16)) { fading = true }
            try? await Task.sleep(for: .milliseconds(170))
        }
        onDone()
    }
}
