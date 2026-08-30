import Foundation

/// Three- or four-player, hole-by-hole team game. Tee order rotates who's
/// "the Wolf" each hole: hole 1 the first player in `ScoringInput.players`
/// is the Wolf, hole 2 the second, ... wrapping via
/// `(holeNumber - 1) % players.count` for hole 5 onward. `players` order is
/// taken as the group's stable tee order for this rotation — callers must
/// pass the same 3 or 4 players in the same order every hole.
///
/// After the others tee off (in order), the Wolf either partners with one of
/// them (2 vs 2 with 4 players, 2 vs 1 with 3) or goes "Lone Wolf" alone
/// against everyone else (1 vs 3, or 1 vs 2 with 3 players). A Wolf can
/// declare Lone Wolf at any point up to the end of tee shots, including
/// "Blind Wolf" (declared before anyone hits) — this scorer only sees the
/// final decision for the hole, not when it was made.
///
/// Net scoring (course-handicap strokes applied per hole), matching the
/// convention used by MatchPlayScorer/SkinsScorer/NassauScorer.
///
/// Point scheme — Wolf payout conventions vary a lot by house rules, so this
/// is the specific convention this app uses; change here if your group plays
/// differently:
///   - Partner hole, Wolf's team wins: 1 point each to the Wolf and partner.
///   - Partner hole, opponents win: 1 point each to the two opponents.
///   - Partner hole, tie: push — no points to anyone.
///   - Lone Wolf hole, Wolf wins: Wolf alone gets `loneWolfWinMultiplier`
///     (3) points, since beating the rest of the group at once is worth more
///     than a normal 1-point hole.
///   - Lone Wolf hole, Wolf loses: 1 point each to the other players (same
///     per-player point as a normal partner win).
///   - Lone Wolf hole, tie: push — no points to anyone.
struct WolfScorer: GameScorer {
    let format: GameFormat = .wolf

    /// Points the Wolf alone earns for winning a Lone Wolf hole outright.
    static let loneWolfWinMultiplier = 3

    func score(_ input: ScoringInput) -> GameResult {
        guard (3...4).contains(input.players.count) else {
            let standings = input.players.map {
                PlayerGameStanding(profileId: $0.profileId, displayName: $0.displayName, scoreLabel: "Wolf needs 3 or 4 players", isLeader: false)
            }
            return GameResult(format: format, standings: standings)
        }

        let players = input.players
        var points: [UUID: Int] = [:]
        players.forEach { points[$0.profileId] = 0 }
        var holesScored = 0

        for hole in input.holes.sorted(by: { $0.number < $1.number }) {
            // Only score a hole once every player has a stroke entry for it
            // and the Wolf has actually made a decision for it.
            guard let decision = input.wolfDecisions[hole.number],
                  players.allSatisfy({ $0.strokes[hole.number] != nil }) else { continue }

            let wolfIndex = (hole.number - 1) % players.count
            let wolf = players[wolfIndex]
            let others = players.enumerated().filter { $0.offset != wolfIndex }.map(\.element)

            func net(_ player: ScoringInput.PlayerInput) -> Int {
                let strokes = player.strokes[hole.number] ?? 0
                let received = GameEngine.strokesReceived(courseHandicap: player.courseHandicap, strokeIndex: hole.strokeIndex)
                return strokes - received
            }

            switch decision {
            case .lone:
                let wolfNet = net(wolf)
                let bestOthersNet = others.map(net).min() ?? 0
                if wolfNet < bestOthersNet {
                    points[wolf.profileId, default: 0] += Self.loneWolfWinMultiplier
                } else if wolfNet > bestOthersNet {
                    others.forEach { points[$0.profileId, default: 0] += 1 }
                }
                // else: tie — push, no points.
                holesScored += 1

            case .partner(let partnerId):
                // A partner pick that doesn't resolve to one of this hole's
                // other players is malformed input — skip the hole rather
                // than guess. Opponent count is whatever's left of `others`
                // once the partner is pulled out (2 with 4 players, 1 with
                // 3) — best net ball still decides the team side either way.
                guard let partner = others.first(where: { $0.profileId == partnerId }) else { continue }
                let opponents = others.filter { $0.profileId != partnerId }
                guard !opponents.isEmpty else { continue }

                let wolfTeamNet = min(net(wolf), net(partner))
                let opponentTeamNet = opponents.map(net).min() ?? Int.max
                if wolfTeamNet < opponentTeamNet {
                    points[wolf.profileId, default: 0] += 1
                    points[partner.profileId, default: 0] += 1
                } else if opponentTeamNet < wolfTeamNet {
                    opponents.forEach { points[$0.profileId, default: 0] += 1 }
                }
                // else: tie — push, no points.
                holesScored += 1
            }
        }

        let maxPoints = points.values.max() ?? 0
        let ranks = holesScored > 0 ? GameEngine.ranks(points, ascending: false) : [:]
        let standings = players.map { player in
            let total = points[player.profileId] ?? 0
            let label = holesScored == 0 ? "—" : "\(total) pts thru \(holesScored)"
            return PlayerGameStanding(
                profileId: player.profileId,
                displayName: player.displayName,
                scoreLabel: label,
                isLeader: maxPoints > 0 && total == maxPoints,
                rank: ranks[player.profileId]
            )
        }

        return GameResult(format: format, standings: standings)
    }
}
