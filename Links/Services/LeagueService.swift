import Foundation
import Supabase

final class LeagueService {
    static let shared = LeagueService()
    private let client = SupabaseClientProvider.shared

    private init() {}

    func createLeague(
        name: String,
        ownerId: UUID,
        pointsFormat: LeaguePointsFormat,
        isPrivate: Bool,
        seasonStart: Date,
        seasonEnd: Date?
    ) async throws -> League {
        struct NewLeague: Encodable {
            let name: String
            let owner_id: UUID
            let points_format: String
            let is_private: Bool
            let invite_code: String
            let season_start: Date
            let season_end: Date?
        }
        let league: League = try await client
            .from("leagues")
            .insert(
                NewLeague(
                    name: name,
                    owner_id: ownerId,
                    points_format: pointsFormat.rawValue,
                    is_private: isPrivate,
                    invite_code: Self.generateInviteCode(),
                    season_start: seasonStart,
                    season_end: seasonEnd
                )
            )
            .select()
            .single()
            .execute()
            .value

        try await join(leagueId: league.id, profileId: ownerId)
        return league
    }

    func join(leagueId: UUID, profileId: UUID) async throws {
        struct NewMember: Encodable {
            let league_id: UUID
            let profile_id: UUID
        }
        try await client
            .from("league_members")
            .insert(NewMember(league_id: leagueId, profile_id: profileId))
            .execute()
    }

    func joinByInviteCode(_ code: String, profileId: UUID) async throws -> League {
        let league: League = try await client
            .from("leagues")
            .select()
            .eq("invite_code", value: code)
            .single()
            .execute()
            .value
        try await join(leagueId: league.id, profileId: profileId)
        return league
    }

    func fetchLeagues(for profileId: UUID) async throws -> [League] {
        try await client
            .from("leagues")
            .select("*, league_members!inner(profile_id)")
            .eq("league_members.profile_id", value: profileId)
            .execute()
            .value
    }

    /// Standings come from a Postgres view (`league_standings`) defined in
    /// supabase/migrations/0004_leagues.sql, computed server-side per the
    /// league's points_format so scoring rules live in one place.
    func fetchStandings(leagueId: UUID) async throws -> [LeagueStanding] {
        try await client
            .from("league_standings")
            .select()
            .eq("league_id", value: leagueId)
            .order("rank")
            .execute()
            .value
    }

    private static func generateInviteCode(length: Int = 6) -> String {
        let characters = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789" // no 0/O/1/I
        return String((0..<length).map { _ in characters.randomElement()! })
    }
}
