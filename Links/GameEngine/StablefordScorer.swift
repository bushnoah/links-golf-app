import Foundation

/// Points-based scoring using standard net-Stableford points:
/// double bogey or worse = 0, bogey = 1, par = 2, birdie = 3, eagle = 4,
/// albatross = 5. Highest total points wins (rewards aggressive play — one
/// blow-up hole costs you a max of 2 points, not your whole round).
struct StablefordScorer: GameScorer {
    let format: GameFormat = .stableford

    func score(_ input: ScoringInput) -> GameResult {
        let holesByNumber = Dictionary(uniqueKeysWithValues: input.holes.map { ($0.number, $0) })

        let totals = input.players.map { player -> (PlayerGameStanding, Int) in
            var points = 0
            for (holeNumber, strokes) in player.strokes {
                guard let hole = holesByNumber[holeNumber] else { continue }
                let received = GameEngine.strokesReceived(courseHandicap: player.courseHandicap, strokeIndex: hole.strokeIndex)
                let netStrokes = strokes - received
                points += Self.points(netStrokes: netStrokes, par: hole.par)
            }
            let holesPlayed = player.strokes.count
            let label = holesPlayed == 0 ? "—" : "\(points) pts thru \(holesPlayed)"
            return (PlayerGameStanding(profileId: player.profileId, displayName: player.displayName, scoreLabel: label, isLeader: false), points)
        }

        let maxPoints = totals.filter { !$0.0.scoreLabel.isEmpty && $0.0.scoreLabel != "—" }.map(\.1).max()
        let ranks = GameEngine.ranks(
            Dictionary(uniqueKeysWithValues: totals.filter { $0.0.scoreLabel != "—" }.map { ($0.0.profileId, $0.1) }),
            ascending: false
        )
        let standings = totals.map { standing, points in
            PlayerGameStanding(
                profileId: standing.profileId,
                displayName: standing.displayName,
                scoreLabel: standing.scoreLabel,
                isLeader: maxPoints != nil && points == maxPoints && points > 0,
                rank: ranks[standing.profileId]
            )
        }

        return GameResult(format: format, standings: standings)
    }

    static func points(netStrokes: Int, par: Int) -> Int {
        let diff = netStrokes - par
        switch diff {
        case ...(-3): return 5 // albatross or better
        case -2: return 4      // eagle
        case -1: return 3      // birdie
        case 0: return 2       // par
        case 1: return 1       // bogey
        default: return 0      // double bogey or worse
        }
    }
}
