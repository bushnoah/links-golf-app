import Foundation

/// Three bets in one: front 9, back 9, and full 18 — each is its own
/// lowest-net-score-wins mini-competition. Assumes a standard 18-hole round
/// split 1-9 / 10-18; if the course/round is fewer than 18 holes the back-9
/// and 18 segments just won't have anything to show yet.
struct NassauScorer: GameScorer {
    let format: GameFormat = .nassau

    func score(_ input: ScoringInput) -> GameResult {
        let holesByNumber = Dictionary(uniqueKeysWithValues: input.holes.map { ($0.number, $0) })

        func netTotal(for player: ScoringInput.PlayerInput, holeNumbers: [Int]) -> Int? {
            let relevant = holeNumbers.compactMap { number -> Int? in
                guard let strokes = player.strokes[number], let hole = holesByNumber[number] else { return nil }
                let received = GameEngine.strokesReceived(courseHandicap: player.courseHandicap, strokeIndex: hole.strokeIndex)
                return strokes - received
            }
            // Only score a segment once every hole in it has been entered.
            return relevant.count == holeNumbers.count ? relevant.reduce(0, +) : nil
        }

        let frontNine = input.holes.map(\.number).filter { $0 <= 9 }
        let backNine = input.holes.map(\.number).filter { $0 > 9 }
        let full = input.holes.map(\.number)

        func segmentLabel(_ name: String, holeNumbers: [Int]) -> [UUID: String] {
            guard !holeNumbers.isEmpty else { return [:] }
            let totals = input.players.map { ($0.profileId, netTotal(for: $0, holeNumbers: holeNumbers)) }
            let completed = totals.compactMap { id, total in total.map { (id, $0) } }
            guard completed.count == input.players.count, let lowest = completed.map(\.1).min() else {
                return Dictionary(uniqueKeysWithValues: input.players.map { ($0.profileId, "\(name): in progress") })
            }
            let winners = completed.filter { $0.1 == lowest }.map(\.0)
            return Dictionary(uniqueKeysWithValues: input.players.map { player in
                let won = winners.contains(player.profileId)
                let tie = winners.count > 1 && won
                return (player.profileId, tie ? "\(name): push" : (won ? "\(name): won" : "\(name): lost"))
            })
        }

        let frontLabels = segmentLabel("Front", holeNumbers: frontNine)
        let backLabels = segmentLabel("Back", holeNumbers: backNine)
        let fullLabels = segmentLabel("18", holeNumbers: full)

        var betsWon: [UUID: Int] = [:]
        for player in input.players {
            let wins = [frontLabels[player.profileId], backLabels[player.profileId], fullLabels[player.profileId]]
                .compactMap { $0 }
                .filter { $0.hasSuffix("won") }
                .count
            betsWon[player.profileId] = wins
        }
        let maxWins = betsWon.values.max() ?? 0
        let ranks = maxWins > 0 ? GameEngine.ranks(betsWon, ascending: false) : [:]

        let standings = input.players.map { player in
            let parts = [frontLabels[player.profileId], backLabels[player.profileId], fullLabels[player.profileId]].compactMap { $0 }
            return PlayerGameStanding(
                profileId: player.profileId,
                displayName: player.displayName,
                scoreLabel: parts.joined(separator: " · "),
                isLeader: maxWins > 0 && (betsWon[player.profileId] ?? 0) == maxWins,
                rank: ranks[player.profileId]
            )
        }

        return GameResult(format: format, standings: standings)
    }
}
