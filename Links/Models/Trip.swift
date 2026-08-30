import Foundation

/// A short, planned golf getaway with a fixed group and a lineup of courses
/// — structurally a sibling of League (own invite code, own membership) but
/// scoped to a specific date range with an upfront itinerary, and scored
/// differently: see TripStanding/TripService for why this can't reuse
/// league_standings' SQL view.
struct Trip: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var ownerId: UUID
    var inviteCode: String
    var startDate: Date
    var endDate: Date
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, name
        case ownerId = "owner_id"
        case inviteCode = "invite_code"
        case startDate = "start_date"
        case endDate = "end_date"
        case createdAt = "created_at"
    }
}

struct TripMember: Codable, Identifiable, Hashable {
    let id: UUID
    let tripId: UUID
    let profileId: UUID
    var joinedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case tripId = "trip_id"
        case profileId = "profile_id"
        case joinedAt = "joined_at"
    }
}

/// A named player on the trip with no Links account. Trip-scoped (not
/// round-scoped like RoundGuest) so the same person keeps one stable
/// identity across every round of the weekend — see 0020_golf_trips.sql's
/// comment on trip_guests for why that matters for the leaderboard.
struct TripGuest: Codable, Identifiable, Hashable {
    let id: UUID
    let tripId: UUID
    var displayName: String
    let addedBy: UUID
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case tripId = "trip_id"
        case displayName = "display_name"
        case addedBy = "added_by"
        case createdAt = "created_at"
    }
}

/// One planned day of the trip: which course, which date, how many holes.
/// Planning intent only — see the migration's comment on trip_courses for
/// why this doesn't constrain the Round created from it.
struct TripCourse: Codable, Identifiable, Hashable {
    let id: UUID
    let tripId: UUID
    var courseId: UUID
    var playDate: Date
    var holesToPlay: Int
    var orderIndex: Int
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case tripId = "trip_id"
        case courseId = "course_id"
        case playDate = "play_date"
        case holesToPlay = "holes_to_play"
        case orderIndex = "order_index"
        case createdAt = "created_at"
    }
}

/// One player's combined standing across every round played so far on the
/// trip — computed client-side by TripService.computeLeaderboard (see that
/// method's doc comment for the full points scheme), not a server-side view
/// like LeagueStanding. `profileId` is nil for a guest (see the identity
/// note on `id`).
struct TripStanding: Identifiable, Hashable {
    /// A real profile's id, or — for a guest — a stable synthetic id derived
    /// from their name (see TripService.guestKey). Not a database id; only
    /// meaningful for SwiftUI's ForEach identity and for matching a row back
    /// to `profileId`/`isGuest` when rendering.
    let id: String
    let profileId: UUID?
    let displayName: String
    let gamesPlayed: Int
    let totalPoints: Int
    let rank: Int

    var isGuest: Bool { profileId == nil }
}
