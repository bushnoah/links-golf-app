import SwiftUI

/// Shared color palette for the app's everyday chrome (buttons, tags, status
/// dots) — a sand-trap tan accent against the fairway greens, rather than
/// system blue, a muted gold (too close to a certain notes app), or the
/// coral this replaced (read as too red/alert-colored). RoundSummaryView's
/// shareable card keeps its own dark-green gradient unchanged; this palette
/// is what ties the rest of the app to it without re-theming every screen's
/// background wholesale — that would mean auditing every row's text
/// contrast by hand with no way to preview it before the user sees it
/// on-device, a much bigger and riskier undertaking than a consistent
/// accent.
enum LinksTheme {
    /// Top of RoundSummaryView's card gradient.
    static let deepGreen = Color(red: 0.03, green: 0.22, blue: 0.13)
    /// Bottom of RoundSummaryView's card gradient.
    static let darkestGreen = Color(red: 0.01, green: 0.06, blue: 0.04)
    /// A brighter, more everyday green than the card's near-black gradient —
    /// used where a screen wants a "fairway" pop of color instead of a
    /// full-strength dark background (status dots, secondary badges).
    static let fairway = Color(red: 0.16, green: 0.55, blue: 0.35)
    /// Sand-trap tan, the app's main tint -- used for buttons, links, the
    /// selected tab, and primary badges. Deliberately more brown/muted than
    /// gold rather than bright/saturated, so white button text still reads
    /// clearly on top of it.
    static let accent = Color(red: 0.69, green: 0.55, blue: 0.34)

    static let cardBackground = LinearGradient(
        colors: [deepGreen, darkestGreen],
        startPoint: .top,
        endPoint: .bottom
    )
}
