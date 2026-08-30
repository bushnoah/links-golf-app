import Foundation

/// Plain gross-stroke-play, and net (handicap-adjusted) shown alongside it.
struct StrokePlayScorer: GameScorer {
    let format: GameFormat = .strokePlay

    func score(_ input: ScoringInput) -> GameResult {
        let holesByNumber = Dictionary(uniqueKeysWithValues: input.holes.map { ($0.number, $0) })

        let standings = input.players.map { player -> (PlayerGameStanding, Int) in
            var gross = 0
            var net = 0
            var parPlayed = 0
            for (holeNumber, strokes) in player.strokes {
                guard let hole = holesByNumber[holeNumber] else { continue }
                gross += strokes
                parPlayed += hole.par
                // input.applyHandicaps is belt-and-suspenders here:
                // ScorecardView already zeroes player.courseHandicap round-
                // wide when handicaps are off, so this branch is redundant
                // for the *number* but is what the label-format decision
                // below actually keys off of (see ScoringInput.applyHandicaps'
                // doc comment for why courseHandicap == 0 alone is ambiguous).
                let strokesReceived = input.applyHandicaps
                    ? GameEngine.strokesReceived(courseHandicap: player.courseHandicap, strokeIndex: hole.strokeIndex)
                    : 0
                net += strokes - strokesReceived
            }
            let holesPlayed = player.strokes.count
            let toParGross = Self.formatToPar(gross - parPlayed)
            let toParNet = Self.formatToPar(net - parPlayed)

            // Both gross and net are raw stroke totals over just the holes
            // actually scored (player.strokes only has entries for holes
            // with a recorded score — see ScorecardView.scoringPlayers()).
            // scoreLabel is the fuller detail shown on the trailing side of
            // the row; secondaryLabel is the compact to-par shown right next
            // to the player's name — net's when handicaps apply (the number
            // that actually determines standings), gross's otherwise (the
            // only number there is in a gross-only round).
            let scoreLabel: String
            let secondaryLabel: String?
            if holesPlayed == 0 {
                scoreLabel = "—"
                secondaryLabel = nil
            } else if input.applyHandicaps {
                scoreLabel = "Net \(net) | Gross \(gross) (\(toParGross))"
                secondaryLabel = "(\(toParNet))"
            } else {
                scoreLabel = "\(gross) thru \(holesPlayed)"
                secondaryLabel = "(\(toParGross))"
            }

            return (PlayerGameStanding(
                profileId: player.profileId,
                displayName: player.displayName,
                scoreLabel: scoreLabel,
                isLeader: false,
                secondaryLabel: secondaryLabel
            ), gross)
        }

        let lowestGross = standings.filter { $0.1 > 0 }.map(\.1).min()
        // Only players who've actually posted a score (gross > 0) get ranked
        // — someone who hasn't teed off yet isn't "last place," they're just
        // not part of this result yet.
        let ranks = GameEngine.ranks(
            Dictionary(uniqueKeysWithValues: standings.filter { $0.1 > 0 }.map { ($0.0.profileId, $0.1) }),
            ascending: true
        )
        let finalStandings = standings.map { standing, gross in
            PlayerGameStanding(
                profileId: standing.profileId,
                displayName: standing.displayName,
                scoreLabel: standing.scoreLabel,
                isLeader: lowestGross != nil && gross == lowestGross,
                secondaryLabel: standing.secondaryLabel,
                rank: ranks[standing.profileId]
            )
        }

        return GameResult(format: format, standings: finalStandings)
    }

    static func formatToPar(_ value: Int) -> String {
        if value == 0 { return "E" }
        return value > 0 ? "+\(value)" : "\(value)"
    }
}
