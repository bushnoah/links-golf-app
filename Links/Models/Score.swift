import Foundation

/// One player's result on one hole of one round. This is the row that gets
/// written live as a group plays and synced in real time via Supabase
/// Realtime so everyone's scorecard updates as scores are entered.
struct HoleScore: Codable, Identifiable, Hashable {
    let id: UUID
    let roundId: UUID
    /// Exactly one of profileId/guestId is set — see RoundParticipant.
    let profileId: UUID?
    let guestId: UUID?
    var holeNumber: Int
    var strokes: Int?
    var putts: Int?
    var fairwayHit: Bool?
    var greenInRegulation: Bool?
    var penalties: Int
    var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case roundId = "round_id"
        case profileId = "profile_id"
        case guestId = "guest_id"
        case holeNumber = "hole_number"
        case strokes, putts
        case fairwayHit = "fairway_hit"
        case greenInRegulation = "green_in_regulation"
        case penalties
        case updatedAt = "updated_at"
    }

    /// The stable UUID identifying who this score belongs to, regardless of
    /// whether they're a real profile or a guest. See RoundParticipant.playerId.
    var playerId: UUID {
        profileId ?? guestId ?? UUID()
    }
}

/// One hole's Wolf decision, persisted server-side (0013_wolf_decisions.sql)
/// so it survives the app being backgrounded mid-round and syncs to every
/// player's device the same way hole_scores does — previously this lived
/// only in ScorecardView's local @State, which is why selections could
/// vanish partway through a round.
struct WolfDecisionRecord: Codable, Hashable {
    let roundId: UUID
    var holeNumber: Int
    var isLone: Bool
    /// Exactly one of partnerProfileId/partnerGuestId is set when isLone is
    /// false — same profile/guest split as HoleScore, added in
    /// 0014_wolf_decisions_guest_partner.sql after a guest partner (playerId
    /// pointing at round_guests, not profiles) tripped the original
    /// profiles-only FK constraint on partner_profile_id.
    var partnerProfileId: UUID?
    var partnerGuestId: UUID?
    var updatedAt: Date?

    enum CodingKeys: String, CodingKey {
        case roundId = "round_id"
        case holeNumber = "hole_number"
        case isLone = "is_lone"
        case partnerProfileId = "partner_profile_id"
        case partnerGuestId = "partner_guest_id"
        case updatedAt = "updated_at"
    }

    /// The stable playerId of the partner, regardless of profile/guest —
    /// mirrors RoundParticipant.playerId/HoleScore.playerId.
    private var partnerPlayerId: UUID? {
        partnerProfileId ?? partnerGuestId
    }

    /// Bridges to/from the `WolfDecision` enum GameEngine actually scores
    /// against — the DB shape (is_lone + nullable partner) can't be a Swift
    /// enum directly since Postgres has no sum-type equivalent to encode to.
    var decision: WolfDecision {
        isLone ? .lone : .partner(partnerPlayerId ?? UUID())
    }

    init(roundId: UUID, holeNumber: Int, decision: WolfDecision, partnerIsGuest: Bool = false, updatedAt: Date? = nil) {
        self.roundId = roundId
        self.holeNumber = holeNumber
        self.updatedAt = updatedAt
        switch decision {
        case .lone:
            self.isLone = true
            self.partnerProfileId = nil
            self.partnerGuestId = nil
        case .partner(let id):
            self.isLone = false
            if partnerIsGuest {
                self.partnerGuestId = id
                self.partnerProfileId = nil
            } else {
                self.partnerProfileId = id
                self.partnerGuestId = nil
            }
        }
    }
}

/// Aggregated view used by the scorecard/leaderboard UI: one row per player
/// with their running total, built client-side from `[HoleScore]`.
struct PlayerRoundTotal: Identifiable, Hashable {
    let profileId: UUID
    let displayName: String
    let strokesByHole: [Int: Int]
    let holesPlayed: Int
    let grossTotal: Int
    let toPar: Int

    var id: UUID { profileId }
}
