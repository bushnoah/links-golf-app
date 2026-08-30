import Foundation
import Supabase

struct StatsSummary {
    let roundsPlayed: Int
    let scoringAverage: Double
    let fairwayHitPercent: Double?
    let girPercent: Double?
    let puttsPerRound: Double?
}

final class StatsService {
    static let shared = StatsService()
    private let client = SupabaseClientProvider.shared

    private init() {}

    /// Pulls every hole_score row for a player's completed rounds and rolls
    /// it up client-side. Fine at personal-history scale; if this ever needs
    /// to power leaderboards across many players, move it into a Postgres
    /// view like league_standings instead.
    func summary(for profileId: UUID, limitRounds: Int = 20) async throws -> StatsSummary {
        struct ScoreRow: Decodable {
            let round_id: UUID
            let strokes: Int?
            let putts: Int?
            let fairway_hit: Bool?
            let green_in_regulation: Bool?
        }

        let rows: [ScoreRow] = try await client
            .from("hole_scores")
            .select("round_id, strokes, putts, fairway_hit, green_in_regulation, rounds!inner(status)")
            .eq("profile_id", value: profileId)
            .eq("rounds.status", value: RoundStatus.completed.rawValue)
            .execute()
            .value

        let roundIds = Set(rows.map(\.round_id))
        guard !roundIds.isEmpty else {
            return StatsSummary(roundsPlayed: 0, scoringAverage: 0, fairwayHitPercent: nil, girPercent: nil, puttsPerRound: nil)
        }

        let strokes = rows.compactMap(\.strokes)
        let totalStrokes = strokes.reduce(0, +)
        let scoringAverage = roundIds.isEmpty ? 0 : Double(totalStrokes) / Double(roundIds.count)

        let fairwayEligible = rows.compactMap(\.fairway_hit)
        let fairwayPct = fairwayEligible.isEmpty ? nil : Double(fairwayEligible.filter { $0 }.count) / Double(fairwayEligible.count)

        let girEligible = rows.compactMap(\.green_in_regulation)
        let girPct = girEligible.isEmpty ? nil : Double(girEligible.filter { $0 }.count) / Double(girEligible.count)

        let putts = rows.compactMap(\.putts)
        let puttsPerRound = putts.isEmpty ? nil : Double(putts.reduce(0, +)) / Double(roundIds.count)

        return StatsSummary(
            roundsPlayed: roundIds.count,
            scoringAverage: scoringAverage,
            fairwayHitPercent: fairwayPct,
            girPercent: girPct,
            puttsPerRound: puttsPerRound
        )
    }
}
