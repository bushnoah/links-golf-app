import Foundation

/// Shared input every scorer works from: one round's holes/pars and every
/// player's strokes-per-hole so far (partial rounds are fine — scorers should
/// only score what's actually been entered).
struct ScoringInput {
    struct HoleInfo {
        let number: Int
        let par: Int
        let strokeIndex: Int // 1-18, hole difficulty ranking, used for handicap strokes
    }
    struct PlayerInput {
        let profileId: UUID
        let displayName: String
        let courseHandicap: Int
        /// hole number -> gross strokes taken
        let strokes: [Int: Int]
    }

    let holes: [HoleInfo]
    let players: [PlayerInput]
    /// Per-hole Wolf decisions (hole number -> who the Wolf picked, or Lone
    /// Wolf). Empty/unused by every format except Wolf. `players` order is
    /// taken as the group's tee order for Wolf's rotation — see WolfScorer.
    var wolfDecisions: [Int: WolfDecision] = [:]
    /// Round-level "factor in handicaps" choice (0017_rounds_apply_handicaps.sql).
    /// ScorecardView.scoringPlayers() already zeroes every player's
    /// courseHandicap before building this when false, which is what
    /// actually makes GameEngine.strokesReceived a no-op everywhere -- this
    /// flag exists on top of that purely so StrokePlayScorer can pick the
    /// right label format (Net/Gross split vs. gross-only), since a
    /// player's courseHandicap being 0 is ambiguous between "handicaps are
    /// on and they're scratch" and "handicaps are off for this round".
    var applyHandicaps: Bool = true
}

/// A Wolf's choice on a given hole: partner up with one of the other three
/// players, or go it alone against all three ("Lone Wolf"/"Blind Wolf").
enum WolfDecision: Codable, Hashable {
    case partner(UUID)
    case lone
}

protocol GameScorer {
    var format: GameFormat { get }
    func score(_ input: ScoringInput) -> GameResult
}

/// Dispatches to the right scorer for each format a round is being tracked
/// under, so a view can just say `GameEngine.score(round: ..., formats: ...)`.
enum GameEngine {
    static func score(input: ScoringInput, formats: [GameFormat]) -> [GameResult] {
        formats.map { scorer(for: $0).score(input) }
    }

    private static func scorer(for format: GameFormat) -> GameScorer {
        switch format {
        case .strokePlay: return StrokePlayScorer()
        case .matchPlay: return MatchPlayScorer()
        case .skins: return SkinsScorer()
        case .nassau: return NassauScorer()
        case .stableford: return StablefordScorer()
        case .wolf: return WolfScorer()
        }
    }

    /// Strokes a player receives on a given hole from their course handicap,
    /// using standard stroke-index allocation (handicap 18 = a stroke on
    /// every hole, handicap 9 = a stroke on the 9 hardest holes, etc.).
    static func strokesReceived(courseHandicap: Int, strokeIndex: Int) -> Int {
        guard courseHandicap > 0 else { return 0 }
        let base = courseHandicap / 18
        let extra = courseHandicap % 18
        return base + (strokeIndex <= extra ? 1 : 0)
    }

    /// Standard competition ("1224") ranking over each scorer's own internal
    /// per-player number — lowest gross strokes, most Wolf points, most
    /// skins, whatever that format's "better" direction is. Ties share the
    /// best rank for their value; the next distinct value skips ahead by
    /// however many tied (two tied for 1st -> both rank 1, next player ranks
    /// 3). `ascending: true` means a lower value is better (stroke totals);
    /// `false` means higher is better (points/skins/wins). Each scorer feeds
    /// this its own totals and threads the result into PlayerGameStanding.rank.
    static func ranks(_ values: [UUID: Int], ascending: Bool) -> [UUID: Int] {
        let sorted = values.sorted { ascending ? $0.value < $1.value : $0.value > $1.value }
        var result: [UUID: Int] = [:]
        var previousValue: Int?
        var previousRank = 0
        for (index, entry) in sorted.enumerated() {
            if entry.value != previousValue {
                previousRank = index + 1
                previousValue = entry.value
            }
            result[entry.key] = previousRank
        }
        return result
    }
}
