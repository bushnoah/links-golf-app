import SwiftUI
import UIKit

/// Read-only wrap-up shown when a round is finished — gross/net scores plus
/// final standings for every format the round was tracked under, styled as
/// a shareable graphic (dark gradient card, per-format icons, winner
/// showcased) rather than a plain list. The exact same view hierarchy that's
/// on screen gets rasterized via ImageRenderer for the actual ShareLink
/// payload, so what you see is exactly what gets shared — no separate text
/// version to keep in sync.
struct RoundSummaryView: View {
    let round: Round
    let course: Course?
    let players: [ScoringInput.PlayerInput]
    let results: [GameResult]
    let holesPlayed: Int

    @Environment(\.dismiss) private var dismiss
    @State private var renderedImage: UIImage?

    private static let cardWidth: CGFloat = 380

    private var sortedPlayers: [ScoringInput.PlayerInput] {
        players.sorted { grossTotal(for: $0) < grossTotal(for: $1) }
    }

    private func grossTotal(for player: ScoringInput.PlayerInput) -> Int {
        player.strokes.values.reduce(0, +)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                card
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity)
            }
            .background(cardBackground.ignoresSafeArea())
            .navigationTitle("Round Summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if let renderedImage {
                        ShareLink(
                            item: Image(uiImage: renderedImage),
                            preview: SharePreview(shareTitle, image: Image(uiImage: renderedImage))
                        ) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    } else {
                        ProgressView()
                    }
                }
            }
            // Rendered once on appear rather than recomputed on every body
            // pass — this view's content is static for the life of the
            // sheet (read-only summary), so there's nothing to invalidate.
            .task { renderImage() }
        }
    }

    private var shareTitle: String {
        if let name = course?.name, !name.isEmpty { return name }
        return "Round Summary"
    }

    /// Rasterizes `card` at a fixed width, independent of whatever width the
    /// on-screen ScrollView happens to be laying it out at, so the shared
    /// image is consistent across phone sizes.
    private func renderImage() {
        // `card` already fixes its own width (Self.cardWidth); height is
        // left to size to content, which is what we want for a variable
        // number of players/formats.
        let renderer = ImageRenderer(content: card)
        renderer.scale = UIScreen.main.scale
        renderedImage = renderer.uiImage
    }

    // MARK: - Card

    private var cardBackground: some View {
        LinearGradient(
            colors: [Color(red: 0.03, green: 0.22, blue: 0.13), Color(red: 0.01, green: 0.06, blue: 0.04)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            scoresCard
            ForEach(results) { result in
                resultCard(result)
            }
            Text("⛳️ LINKS")
                .font(.caption2.bold())
                .tracking(2)
                .foregroundStyle(.white.opacity(0.35))
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(20)
        .frame(width: Self.cardWidth)
        .background(cardBackground)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(course?.name ?? "Round")
                .font(.title2.bold())
                .foregroundStyle(.white)
            Text("\(round.teeTime.formatted(date: .abbreviated, time: .shortened)) · Thru \(holesPlayed) hole\(holesPlayed == 1 ? "" : "s")")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.6))
        }
    }

    private var scoresCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Scores").font(.headline).foregroundStyle(.white)
            ForEach(Array(sortedPlayers.enumerated()), id: \.element.profileId) { index, player in
                HStack {
                    Text(medal(for: index))
                        .frame(width: 20)
                    Text(player.displayName)
                        .foregroundStyle(.white.opacity(0.9))
                    Spacer()
                    Text("\(grossTotal(for: player))")
                        .foregroundStyle(.white.opacity(0.7))
                        .monospacedDigit()
                }
            }
        }
        .padding(16)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.12), lineWidth: 1))
    }

    private func medal(for rank: Int) -> String {
        switch rank {
        case 0: return "🥇"
        case 1: return "🥈"
        case 2: return "🥉"
        default: return "\(rank + 1)."
        }
    }

    private func resultCard(_ result: GameResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                formatIcon(result.format)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.1), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(result.format.label).font(.headline).foregroundStyle(.white)
                    if let winner = result.standings.first(where: { $0.isLeader }) {
                        Text("🏆 \(winner.displayName)")
                            .font(.subheadline.bold())
                            .foregroundStyle(.yellow)
                    }
                }
            }
            ForEach(result.standings) { standing in
                HStack(spacing: 6) {
                    Text(standing.displayName)
                        .foregroundStyle(.white.opacity(0.9))
                    if let secondaryLabel = standing.secondaryLabel {
                        Text(secondaryLabel)
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    Spacer()
                    Text(standing.scoreLabel)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .font(.subheadline)
            }
        }
        .padding(16)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.12), lineWidth: 1))
    }

    /// Wolf and Stroke Play get bespoke line-art icons (no SF Symbol for
    /// "wolf" exists, and "figure.golf" reads as a golfer rather than a
    /// club) — every other format uses a close-enough SF Symbol rather than
    /// commissioning six custom icons for a summary screen.
    @ViewBuilder
    private func formatIcon(_ format: GameFormat) -> some View {
        switch format {
        case .wolf:
            WolfIcon()
                .stroke(Color.yellow, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                .frame(width: 20, height: 20)
        case .strokePlay:
            CrossedClubsIcon()
                .stroke(Color.yellow, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                .frame(width: 20, height: 20)
        case .matchPlay:
            Image(systemName: "flag.fill").font(.system(size: 16)).foregroundStyle(.yellow)
        case .skins:
            Image(systemName: "dollarsign.circle.fill").font(.system(size: 18)).foregroundStyle(.yellow)
        case .nassau:
            Image(systemName: "square.split.2x1.fill").font(.system(size: 16)).foregroundStyle(.yellow)
        case .stableford:
            Image(systemName: "chart.bar.fill").font(.system(size: 16)).foregroundStyle(.yellow)
        }
    }
}

/// Minimal geometric wolf-head outline (low-poly style: two angular ears, a
/// pointed snout) — drawn by hand since SF Symbols has no wolf glyph.
private struct WolfIcon: Shape {
    func path(in rect: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: pt(0.05, 0.0))     // left ear tip
        path.addLine(to: pt(0.28, 0.30)) // left ear inner base
        path.addLine(to: pt(0.5, 0.16))  // dip between ears
        path.addLine(to: pt(0.72, 0.30)) // right ear inner base
        path.addLine(to: pt(0.95, 0.0))  // right ear tip
        path.addLine(to: pt(1.0, 0.38))  // right ear outer base
        path.addLine(to: pt(0.86, 0.58)) // right cheek
        path.addLine(to: pt(0.64, 0.88)) // right jaw
        path.addLine(to: pt(0.5, 1.0))   // snout tip
        path.addLine(to: pt(0.36, 0.88)) // left jaw
        path.addLine(to: pt(0.14, 0.58)) // left cheek
        path.addLine(to: pt(0.0, 0.38))  // left ear outer base
        path.closeSubpath()
        return path
    }
}

/// Two golf clubs crossed in an X — grips at top-left/top-right, shafts
/// crossing through the center, heads splayed at the bottom corners with
/// each toe pointing further outward (right club's head points right,
/// left club's head points left). Club B's coordinates are an exact
/// x' = 1-x mirror of club A's, authored explicitly rather than built by
/// rotating one shape twice: rotating an asymmetric shape by equal-and-
/// opposite angles does NOT produce a true mirror image (rotation and
/// reflection don't commute), which is what made the previous two-rotated-
/// instances approach face the wrong way. Mirroring coordinates directly
/// makes "both heads face outward" correct by construction.
private struct CrossedClubsIcon: Shape {
    func path(in rect: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        let headRadius = rect.width * 0.1
        var path = Path()

        // Club A: grip top-left, shaft down to bottom-right, head's toe
        // splayed further right (outward).
        let hoselA = pt(0.62, 0.58)
        path.move(to: pt(0.08, 0.06))
        path.addLine(to: hoselA)
        let headA = [hoselA, pt(1.0, 0.66), pt(0.92, 1.0), pt(0.62, 0.86)]
        path.addPath(Self.roundedPolygon(headA, radius: headRadius))

        // Club B: exact x' = 1-x mirror of club A -- grip top-right, shaft
        // down to bottom-left, head's toe splayed further left (outward).
        let hoselB = pt(1 - 0.62, 0.58)
        path.move(to: pt(1 - 0.08, 0.06))
        path.addLine(to: hoselB)
        let headB = [hoselB, pt(1 - 1.0, 0.66), pt(1 - 0.92, 1.0), pt(1 - 0.62, 0.86)]
        path.addPath(Self.roundedPolygon(headB, radius: headRadius))

        return path
    }

    /// Cuts each corner of a closed polygon and rounds it off with a quad
    /// curve toward the original vertex -- gives each club head soft
    /// corners instead of sharp triangle points, without needing a
    /// general-purpose rounded-rect (the head isn't a rectangle).
    static func roundedPolygon(_ points: [CGPoint], radius: CGFloat) -> Path {
        var path = Path()
        let count = points.count
        guard count >= 3 else { return path }
        for i in 0..<count {
            let prev = points[(i - 1 + count) % count]
            let curr = points[i]
            let next = points[(i + 1) % count]

            let toPrev = CGVector(dx: prev.x - curr.x, dy: prev.y - curr.y)
            let toNext = CGVector(dx: next.x - curr.x, dy: next.y - curr.y)
            let lenPrev = max(hypot(toPrev.dx, toPrev.dy), 0.001)
            let lenNext = max(hypot(toNext.dx, toNext.dy), 0.001)
            let r = min(radius, lenPrev / 2, lenNext / 2)

            let start = CGPoint(x: curr.x + toPrev.dx / lenPrev * r, y: curr.y + toPrev.dy / lenPrev * r)
            let end = CGPoint(x: curr.x + toNext.dx / lenNext * r, y: curr.y + toNext.dy / lenNext * r)

            if i == 0 {
                path.move(to: start)
            } else {
                path.addLine(to: start)
            }
            path.addQuadCurve(to: end, control: curr)
        }
        path.closeSubpath()
        return path
    }
}
