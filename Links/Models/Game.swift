import Foundation

/// The catalog of "play a quick game with whoever you're out with today"
/// formats — independent of leagues. A round can carry one or more of these.
enum GameFormat: String, Codable, CaseIterable, Identifiable {
    case strokePlay = "stroke_play"
    case matchPlay = "match_play"
    case skins = "skins"
    case nassau = "nassau"
    case stableford = "stableford"
    case wolf = "wolf"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .strokePlay: return "Stroke Play"
        case .matchPlay: return "Match Play"
        case .skins: return "Skins"
        case .nassau: return "Nassau"
        case .stableford: return "Stableford"
        case .wolf: return "Wolf"
        }
    }

    var summary: String {
        switch self {
        case .strokePlay:
            return "Total strokes over 18. Lowest score wins. The default."
        case .matchPlay:
            return "Hole-by-hole: win, lose, or halve each hole. Most holes won takes the match."
        case .skins:
            return "Each hole is worth a \"skin.\" Tie a hole and the skin carries over to the next."
        case .nassau:
            return "Three side bets in one: front 9, back 9, and full 18, each scored separately."
        case .stableford:
            return "Points per hole based on score vs. par — rewards aggressive play, one bad hole can't ruin your round."
        case .wolf:
            return "3 or 4 players. Tee order rotates who's the Wolf each hole — pick a partner, or go Lone Wolf against everyone else for bigger points."
        }
    }

    /// Player counts a format needs to make sense (fixed team shape, not
    /// just "works better with N"). Empty means no restriction.
    var validPlayerCounts: [Int] {
        switch self {
        case .wolf: return [3, 4]
        default: return []
        }
    }
}

/// Result of running a GameEngine scorer over a round's hole scores. Kept
/// generic so ScorecardView/RoundSummaryView can render any format the same way.
struct GameResult: Identifiable, Hashable {
    let id = UUID()
    let format: GameFormat
    /// Free-form per-player summary line, e.g. "+2 thru 14" or "3 skins ($15)".
    let standings: [PlayerGameStanding]
}

struct PlayerGameStanding: Identifiable, Hashable {
    let profileId: UUID
    let displayName: String
    let scoreLabel: String
    let isLeader: Bool
    /// Compact to-par shown right next to the player's name (e.g. "(+13)"),
    /// separate from the fuller detail in scoreLabel — currently only
    /// StrokePlayScorer populates this; every other format leaves it nil
    /// and keeps everything in scoreLabel, same as before this existed.
    let secondaryLabel: String?
    /// This player's finish position within this one game (1 = best),
    /// standard competition ranking — ties share a rank, and the next
    /// distinct value skips ahead by however many tied (1, 1, 3, 4, ...).
    /// `nil` when there isn't enough data yet to rank anyone (no holes
    /// scored) or the format's player-count precondition isn't met (e.g.
    /// Wolf without 3-4 players). Added for TripService's cross-round,
    /// cross-format leaderboard — it needs *some* numeric finishing order
    /// out of every format, not just `isLeader`'s winner-or-not, to convert
    /// "won the skins game Saturday" and "shot the lowest gross Sunday"
    /// into the same currency (points). Every existing UI (ScorecardView,
    /// RoundSummaryView) can keep using isLeader/scoreLabel unchanged.
    let rank: Int?

    init(profileId: UUID, displayName: String, scoreLabel: String, isLeader: Bool, secondaryLabel: String? = nil, rank: Int? = nil) {
        self.profileId = profileId
        self.displayName = displayName
        self.scoreLabel = scoreLabel
        self.isLeader = isLeader
        self.secondaryLabel = secondaryLabel
        self.rank = rank
    }

    var id: UUID { profileId }
}
