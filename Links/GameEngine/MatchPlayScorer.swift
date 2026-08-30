import Foundation

/// Head-to-head match play between exactly two players (or two pre-formed
/// teams — team play just means you feed in each side's best-ball strokes as
/// a single "player" before calling this). Net scoring, using each player's
/// course handicap.
struct MatchPlayScorer: GameScorer {
    let format: GameFormat = .matchPlay

    func score(_ input: ScoringInput) -> GameResult {
        guard input.players.count == 2 else {
            // Match play needs exactly two sides; surface that clearly rather
            // than silently producing a meaningless result.
            let standings = input.players.map {
                PlayerGameStanding(profileId: $0.profileId, displayName: $0.displayName, scoreLabel: "Match play needs 2 players", isLeader: false)
            }
            return GameResult(format: format, standings: standings)
        }

        let holesByNumber = Dictionary(uniqueKeysWithValues: input.holes.map { ($0.number, $0) })
        let a = input.players[0]
        let b = input.players[1]
        let playedHoles = Set(a.strokes.keys).intersection(b.strokes.keys).sorted()

        var aWins = 0
        var bWins = 0
        var lastHolePlayed = 0

        for holeNumber in playedHoles {
            guard let hole = holesByNumber[holeNumber],
                  let aStrokes = a.strokes[holeNumber],
                  let bStrokes = b.strokes[holeNumber] else { continue }
            let aNet = aStrokes - GameEngine.strokesReceived(courseHandicap: a.courseHandicap, strokeIndex: hole.strokeIndex)
            let bNet = bStrokes - GameEngine.strokesReceived(courseHandicap: b.courseHandicap, strokeIndex: hole.strokeIndex)
            if aNet < bNet { aWins += 1 } else if bNet < aNet { bWins += 1 }
            lastHolePlayed = holeNumber
        }

        let holesRemaining = max(0, input.holes.count - lastHolePlayed)
        let diff = aWins - bWins

        // Standard match play notation: "3&2" = 3 up with 2 to play, match is
        // already decided if the leader's margin exceeds the holes remaining.
        let label: String
        if diff == 0 {
            label = "All square thru \(lastHolePlayed)"
        } else if abs(diff) > holesRemaining && holesRemaining > 0 {
            label = "\(abs(diff)) UP, \(abs(diff) - holesRemaining)&\(holesRemaining) — match over"
        } else {
            label = "\(abs(diff)) UP thru \(lastHolePlayed)"
        }

        // Two players only: leader ranks 1, the other ranks 2 — tied (all
        // square) both rank 1, same tie convention every other scorer uses.
        let rankA = diff >= 0 ? 1 : 2
        let rankB = diff <= 0 ? 1 : 2
        let standings = [
            PlayerGameStanding(profileId: a.profileId, displayName: a.displayName, scoreLabel: diff >= 0 ? label : "\(abs(diff)) DOWN thru \(lastHolePlayed)", isLeader: diff > 0, rank: lastHolePlayed > 0 ? rankA : nil),
            PlayerGameStanding(profileId: b.profileId, displayName: b.displayName, scoreLabel: diff <= 0 ? label : "\(abs(diff)) DOWN thru \(lastHolePlayed)", isLeader: diff < 0, rank: lastHolePlayed > 0 ? rankB : nil),
        ]
        return GameResult(format: format, standings: standings)
    }
}
