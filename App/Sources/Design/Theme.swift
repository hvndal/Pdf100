import SwiftUI
import UIKit

/// Design tokens from the Figma file, section 8. Every screen uses these; no screen defines its own colors or sizes.
enum Theme {
    static let crimson = dynamic(0xC2183C, 0xE5486A)
    static let tint = dynamic(0xFCEDF0, 0x3A1A22)
    static let paper = dynamic(0xFBFAF8, 0x111012)
    static let card = dynamic(0xFFFFFF, 0x1C1B1E)
    static let soft = dynamic(0xF4F2EE, 0x262428)
    /// The chosen part of a switch. Lighter than `soft` in both looks.
    static let raised = dynamic(0xFFFFFF, 0x4A474E)
    static let line = dynamic(0xECEAE6, 0x2F2D31)
    static let ink = dynamic(0x1B1A1C, 0xF5F3F1)
    static let inkSoft = dynamic(0x6F6C72, 0xA5A1A8)
    static let green = dynamic(0x1F8A5B, 0x4CC38A)
    static let amber = dynamic(0x8A5A12, 0xF0B455)
    static let amberSoft = dynamic(0xFDF3E1, 0x33270F)
    static let onCrimson = Color.white
    /// The filled button color. The same in both modes so white text stays readable.
    static let crimsonFill = Color(red: 0xC2 / 255, green: 0x18 / 255, blue: 0x3C / 255)

    static let gutter: CGFloat = 20
    static let cardRadius: CGFloat = 18
    static let buttonRadius: CGFloat = 16
    static let buttonHeight: CGFloat = 54

    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        func c(_ v: UInt32) -> UIColor { UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? c(dark) : c(light) })
    }
}

/// Type scale. Built on Dynamic Type styles, so text grows with the person's setting.
extension Font {
    static let screenTitle = Font.system(.largeTitle, weight: .bold)
    static let sectionTitle = Font.system(.title3, weight: .semibold)
    static let rowTitle = Font.system(.body, weight: .semibold)
    static let bodyText = Font.system(.body)
    static let caption100 = Font.system(.subheadline)
    static let small = Font.system(.footnote)
    static let button100 = Font.system(.body, weight: .semibold)
}

/// Motion tokens. Every animation in the app is one of these.
///
/// The feel is a crisp utility with one warm character: quick, small moves with almost no bounce.
/// The app's own movement is the orbit from the logo, a tool traveling around the page. It appears while a tool works.
enum Motion {
    /// Presses, toggles and selection.
    static let quick = Animation.snappy(duration: 0.14)
    /// Things that move or resize.
    static let settle = Animation.spring(response: 0.3, dampingFraction: 0.86)
    /// Screens and sheets.
    static let glide = Animation.smooth(duration: 0.32)
    /// Leaving takes about two thirds as long as arriving.
    static let leave = Animation.easeOut(duration: 0.2)
    /// Celebration only: the check mark and the mascot.
    static let bounce = Animation.spring(response: 0.42, dampingFraction: 0.64)
    /// Seconds for a tool to travel once around the page.
    static let orbit: Double = 3.2
    /// Delay for item `n` of a list that appears for the first time. Everything has started within a fifth of a second.
    static func stagger(_ n: Int) -> Double { Double(min(n, 5)) * 0.04 }
}

@MainActor enum Haptics {
    static func tick() { UISelectionFeedbackGenerator().selectionChanged() }
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func thud() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}
