import Foundation

enum LeaguePointsFormat: String, Codable, CaseIterable {
    /// Best (lowest) net score in each round wins the most points; every
    /// competitor across the season accumulates points, high total wins.
    case strokePlayPoints = "stroke_play_points"
    /// Head-to-head match play bracket/ladder, win = 1 point, tie = 0.5.
    case matchPlay = "match_play"
    /// Simple: total strokes across every round in the season, lowest wins.
    case aggregateStrokes = "aggregate_strokes"

    var label: String {
        switch self {
        case .strokePlayPoints: return "Stroke Play Points"
        case .matchPlay: return "Match Play Ladder"
        case .aggregateStrokes: return "Season Aggregate"
        }
    }
}

struct League: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var ownerId: UUID
    var pointsFormat: LeaguePointsFormat
    var isPrivate: Bool
    var inviteCode: String
    var seasonStart: Date
    var seasonEnd: Date?
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, name
        case ownerId = "owner_id"
        case pointsFormat = "points_format"
        case isPrivate = "is_private"
        case inviteCode = "invite_code"
        case seasonStart = "season_start"
        case seasonEnd = "season_end"
        case createdAt = "created_at"
    }
}

struct LeagueMember: Codable, Identifiable, Hashable {
    let id: UUID
    let leagueId: UUID
    let profileId: UUID
    var joinedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case leagueId = "league_id"
        case profileId = "profile_id"
        case joinedAt = "joined_at"
    }
}

/// Materialized standings row — in practice this is produced by a Postgres
/// view/function (see supabase/migrations/0004_leagues.sql) rather than
/// computed client-side, so standings stay correct even as many people submit
/// scores concurrently.
struct LeagueStanding: Codable, Identifiable, Hashable {
    let profileId: UUID
    let displayName: String
    let roundsPlayed: Int
    let totalPoints: Double
    let rank: Int

    var id: UUID { profileId }

    enum CodingKeys: String, CodingKey {
        case profileId = "profile_id"
        case displayName = "display_name"
        case roundsPlayed = "rounds_played"
        case totalPoints = "total_points"
        case rank
    }
}
