import Foundation

enum RoundStatus: String, Codable {
    case scheduled
    case inProgress = "in_progress"
    case completed
    case canceled
}

struct Round: Codable, Identifiable, Hashable {
    let id: UUID
    var courseId: UUID
    var leagueId: UUID?
    /// Set when this round is one day of a golf trip (see Trip/TripService)
    /// — parallel to leagueId in every respect (plain optional FK, doesn't
    /// change how the round itself works at all).
    var tripId: UUID?
    var createdBy: UUID
    var teeTime: Date
    var status: RoundStatus
    /// Which game format(s) this round is being scored under. A round can be
    /// tracked for straightforward stroke play *and* a side-game like skins
    /// simultaneously — see GameEngine.
    var gameFormats: [String]
    /// When set, this participant enters scores for the whole group instead
    /// of everyone self-entering. Null (the default) preserves today's
    /// behavior — every participant enters their own scores.
    var scorekeeperId: UUID?
    /// Whether GameEngine scorers apply course handicaps for this round at
    /// all — set once at creation (CreateRoundView), true by default. See
    /// 0017_rounds_apply_handicaps.sql.
    var applyHandicaps: Bool
    /// Whether the putts stepper is shown during score entry for this round
    /// — set at creation (CreateRoundView), true by default, toggleable
    /// mid-round by the creator (ScorecardView's "..." menu). See
    /// 0018_rounds_track_putts.sql.
    var trackPutts: Bool
    var createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case courseId = "course_id"
        case leagueId = "league_id"
        case tripId = "trip_id"
        case createdBy = "created_by"
        case teeTime = "tee_time"
        case status
        case gameFormats = "game_formats"
        case scorekeeperId = "scorekeeper_id"
        case applyHandicaps = "apply_handicaps"
        case trackPutts = "track_putts"
        case createdAt = "created_at"
    }
}

enum ParticipantStatus: String, Codable {
    case invited
    case confirmed
    case declined
}

struct RoundParticipant: Codable, Identifiable, Hashable {
    let id: UUID
    let roundId: UUID
    /// Exactly one of profileId/guestId is set — a real registered player or
    /// a named guest with no Links account (see round_guests /
    /// 0010_round_guests.sql). Use `playerId` for anything that just needs a
    /// stable per-player identifier regardless of which kind this is.
    let profileId: UUID?
    let guestId: UUID?
    var status: ParticipantStatus
    /// Strokes given/received relative to the group for this round, derived
    /// from handicap index + course/slope rating at invite time.
    var courseHandicap: Int?
    var teamId: String?
    /// Explicit Wolf tee order, set (or randomized) by the round's creator
    /// via WolfOrderView — see 0015_round_participants_tee_order.sql. Null
    /// for rounds where nobody's set an order yet; fetchParticipants() falls
    /// back to id order in that case, same as before this existed.
    var teeOrder: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case roundId = "round_id"
        case profileId = "profile_id"
        case guestId = "guest_id"
        case status
        case courseHandicap = "course_handicap"
        case teamId = "team_id"
        case teeOrder = "tee_order"
    }

    /// The stable UUID identifying this participant regardless of whether
    /// they're a real profile or a guest — this is what GameEngine/ScoringInput
    /// keys players by, since it doesn't care which kind it's scoring.
    var playerId: UUID {
        // The profile_id/guest_id-exactly-one-set DB constraint guarantees
        // one of these is non-nil; the UUID() fallback only matters if that
        // invariant is ever violated, in which case this participant simply
        // won't match anything rather than crashing.
        profileId ?? guestId ?? UUID()
    }
}

/// A named player in a round who has no Links account — added by a round's
/// scorekeeper to fill out the group (e.g. to reach Wolf's 4-player
/// requirement) when there aren't enough real registered players to invite.
/// See 0010_round_guests.sql.
struct RoundGuest: Codable, Identifiable, Hashable {
    let id: UUID
    let roundId: UUID
    var displayName: String
    let addedBy: UUID
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case roundId = "round_id"
        case displayName = "display_name"
        case addedBy = "added_by"
        case createdAt = "created_at"
    }
}
