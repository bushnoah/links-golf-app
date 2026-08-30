import Foundation

/// Each hole is a "skin." Outright lowest net score on a hole wins that
/// skin; a tie carries the skin (and any carried-over skins) to the next
/// hole. Whoever's ahead in skins won at the end takes it all — actual payout
/// math ($/skin) is left to the UI since that's a side-bet the group agrees
/// on, not something the app should assume.
struct SkinsScorer: GameScorer {
    let format: GameFormat = .skins

    func score(_ input: ScoringInput) -> GameResult {
        let holesByNumber = Dictionary(uniqueKeysWithValues: input.holes.map { ($0.number, $0) })
        let playedHoles = input.holes.map(\.number)
            .filter { holeNumber in input.players.allSatisfy { $0.strokes[holeNumber] != nil } }
            .sorted()

        var skinsWon: [UUID: Int] = [:]
        input.players.forEach { skinsWon[$0.profileId] = 0 }
        var carryOver = 0

        for holeNumber in playedHoles {
            guard let hole = holesByNumber[holeNumber] else { continue }
            let netScores = input.players.map { player -> (UUID, Int) in
                let strokes = player.strokes[holeNumber] ?? 0
                let received = GameEngine.strokesReceived(courseHandicap: player.courseHandicap, strokeIndex: hole.strokeIndex)
                return (player.profileId, strokes - received)
            }
            let lowest = netScores.map(\.1).min() ?? 0
            let winners = netScores.filter { $0.1 == lowest }

            carryOver += 1
            if winners.count == 1, let winner = winners.first {
                skinsWon[winner.0, default: 0] += carryOver
                carryOver = 0
            }
            // else: tied hole, skin(s) carry to next hole
        }

        let maxSkins = skinsWon.values.max() ?? 0
        let ranks = playedHoles.isEmpty ? [:] : GameEngine.ranks(skinsWon, ascending: false)
        let standings = input.players.map { player in
            let count = skinsWon[player.profileId] ?? 0
            return PlayerGameStanding(
                profileId: player.profileId,
                displayName: player.displayName,
                scoreLabel: count == 1 ? "1 skin" : "\(count) skins",
                isLeader: maxSkins > 0 && count == maxSkins,
                rank: ranks[player.profileId]
            )
        }

        return GameResult(format: format, standings: standings)
    }
}
