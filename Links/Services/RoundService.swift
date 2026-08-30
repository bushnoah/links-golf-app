import Foundation
import Supabase

final class RoundService {
    static let shared = RoundService()
    private let client = SupabaseClientProvider.shared

    private init() {}

    /// `profilesById` should include the creator and every invitee whose
    /// Profile is already on hand client-side (CreateRoundView has them from
    /// its friends list + appState) -- used only to snapshot each player's
    /// course_handicap at creation time (see addParticipants below). Anyone
    /// missing from the map, or without an established handicapIndex yet,
    /// gets course_handicap = nil, which ScorecardView's scoring treats as
    /// scratch (0) -- same fallback as before this existed, just now a real
    /// number gets stored when one's actually available.
    func createRound(
        course: Course,
        leagueId: UUID?,
        tripId: UUID? = nil,
        createdBy: UUID,
        teeTime: Date,
        gameFormats: [GameFormat],
        inviteeIds: [UUID],
        guestNames: [String] = [],
        isSingleScorekeeper: Bool = false,
        profilesById: [UUID: Profile] = [:],
        applyHandicaps: Bool = true,
        trackPutts: Bool = true,
        /// When true, invitees are added straight to `.confirmed` instead of
        /// `.invited`, skipping the accept/decline step entirely. Off by
        /// default (unchanged behavior for CreateRoundView's friend invites,
        /// which should still require an explicit accept) — on for trip
        /// rounds, where everyone already opted into the group by joining
        /// the trip and re-confirming for every single day would just be
        /// friction. See CreateTripRoundView.
        autoConfirmInvitees: Bool = false
    ) async throws -> Round {
        struct NewRound: Encodable {
            let course_id: UUID
            let league_id: UUID?
            let trip_id: UUID?
            let created_by: UUID
            let tee_time: Date
            let status: String
            let game_formats: [String]
            let scorekeeper_id: UUID?
            let apply_handicaps: Bool
            let track_putts: Bool
        }

        let round: Round = try await client
            .from("rounds")
            .insert(
                NewRound(
                    course_id: course.id,
                    league_id: leagueId,
                    trip_id: tripId,
                    created_by: createdBy,
                    tee_time: teeTime,
                    status: RoundStatus.scheduled.rawValue,
                    game_formats: gameFormats.map(\.rawValue),
                    scorekeeper_id: isSingleScorekeeper ? createdBy : nil,
                    apply_handicaps: applyHandicaps,
                    track_putts: trackPutts
                )
            )
            .select()
            .single()
            .execute()
            .value

        // Creator is auto-confirmed; everyone else starts as invited.
        try await addParticipants(roundId: round.id, profileIds: [createdBy], status: .confirmed, course: course, profilesById: profilesById)
        if !inviteeIds.isEmpty {
            try await addParticipants(roundId: round.id, profileIds: inviteeIds, status: autoConfirmInvitees ? .confirmed : .invited, course: course, profilesById: profilesById)
        }
        // Guests have no invite to accept, so they go straight to confirmed —
        // only reachable when isSingleScorekeeper is set (see 0010_round_guests.sql's
        // "scorekeeper only" insert policy on round_guests).
        if !guestNames.isEmpty {
            for name in guestNames {
                try await addGuest(roundId: round.id, displayName: name, addedBy: createdBy)
            }
        }

        return round
    }

    private func addParticipants(roundId: UUID, profileIds: [UUID], status: ParticipantStatus, course: Course, profilesById: [UUID: Profile]) async throws {
        struct NewParticipant: Encodable {
            let round_id: UUID
            let profile_id: UUID
            let status: String
            let course_handicap: Int?
        }
        let rows = profileIds.map { profileId in
            NewParticipant(
                round_id: roundId,
                profile_id: profileId,
                status: status.rawValue,
                course_handicap: courseHandicap(for: profileId, course: course, profilesById: profilesById)
            )
        }
        try await client.from("round_participants").insert(rows).execute()
    }

    /// Nil when the player has no established Handicap Index yet (still
    /// nil/scratch under `.auto` mode, or simply not in `profilesById`) or
    /// the course itself isn't rated (course_rating is null) -- either way,
    /// ScorecardView's `participant.courseHandicap ?? 0` fallback treats
    /// that as scratch, the same behavior this app has always had, just now
    /// computed for real once a player actually has an index.
    private func courseHandicap(for profileId: UUID, course: Course, profilesById: [UUID: Profile]) -> Int? {
        guard let index = profilesById[profileId]?.handicapIndex, let rating = course.courseRating else { return nil }
        return HandicapService.courseHandicap(handicapIndex: index, slopeRating: course.slopeRating, courseRating: rating, par: course.par)
    }

    /// Adds a named guest to a round and immediately confirms them as a
    /// participant — guests have no account to send an invite to, so there's
    /// no "invited" state for them to pass through. Only the round's
    /// scorekeeper can call this successfully; see 0010_round_guests.sql.
    @discardableResult
    func addGuest(roundId: UUID, displayName: String, addedBy: UUID) async throws -> RoundGuest {
        struct NewGuest: Encodable {
            let round_id: UUID
            let display_name: String
            let added_by: UUID
        }
        let guest: RoundGuest = try await client
            .from("round_guests")
            .insert(NewGuest(round_id: roundId, display_name: displayName, added_by: addedBy))
            .select()
            .single()
            .execute()
            .value

        struct NewGuestParticipant: Encodable {
            let round_id: UUID
            let guest_id: UUID
            let status: String
        }
        try await client
            .from("round_participants")
            .insert(NewGuestParticipant(round_id: roundId, guest_id: guest.id, status: ParticipantStatus.confirmed.rawValue))
            .execute()

        return guest
    }

    /// Deletes a round entirely. Only the round's creator may do this — see
    /// 0012_round_delete_policy.sql. Cascades to round_participants,
    /// hole_scores, and round_guests via their `on delete cascade` FKs, so
    /// this one call cleans up everything tied to the round.
    func deleteRound(roundId: UUID) async throws {
        try await client
            .from("rounds")
            .delete()
            .eq("id", value: roundId)
            .execute()
    }

    /// Updates a round's status — e.g. marking it completed after the last
    /// hole, or canceling it before it starts. Only the round's creator may
    /// do this, per "The creator can update round details" in
    /// 0003_rounds_scores.sql.
    func updateStatus(roundId: UUID, status: RoundStatus) async throws {
        try await client
            .from("rounds")
            .update(["status": status.rawValue])
            .eq("id", value: roundId)
            .execute()
    }

    /// Ordered by `tee_order` first (explicit, set via setTeeOrder below),
    /// falling back to `id` for anyone/any round without one set — not
    /// chronological, but *stable*: the same rows sort the same way on every
    /// call. Wolf's rotation (WolfScorer) treats fetch order as the group's
    /// tee order, so an unordered `select()` (Postgres makes no row-order
    /// guarantee without ORDER BY) could silently reshuffle who's "the Wolf"
    /// on a given hole between one fetch and the next -- exactly the kind of
    /// thing that looks like "selections disappeared" after the app gets
    /// backgrounded and ScorecardView reloads. The id-only fallback is also
    /// why tee order could look different across sessions before an explicit
    /// order was ever set: it's stable, but not meaningful — it was never
    /// "the order you agreed on," just whatever the UUIDs happened to sort to.
    func fetchParticipants(roundId: UUID) async throws -> [RoundParticipant] {
        try await client
            .from("round_participants")
            .select()
            .eq("round_id", value: roundId)
            .order("tee_order", ascending: true, nullsFirst: false)
            .order("id", ascending: true)
            .execute()
            .value
    }

    /// Persists an explicit Wolf tee order for a round — see
    /// 0015_round_participants_tee_order.sql. `orderedParticipantIds` is the
    /// round_participants.id (not playerId) list in the desired order;
    /// each row's tee_order becomes its index. Only the round's creator can
    /// do this (see that migration's update policy), matching the other
    /// creator-gated actions in ScorecardView's menu.
    func setTeeOrder(orderedParticipantIds: [UUID]) async throws {
        for (index, participantId) in orderedParticipantIds.enumerated() {
            try await client
                .from("round_participants")
                .update(["tee_order": index])
                .eq("id", value: participantId)
                .execute()
        }
    }

    /// Toggles the putts stepper on/off mid-round — see
    /// 0018_rounds_track_putts.sql. Only the round's creator can do this
    /// ("The creator can update round details", 0003), matching the other
    /// creator-gated actions in ScorecardView's menu.
    func setTrackPutts(roundId: UUID, enabled: Bool) async throws {
        try await client
            .from("rounds")
            .update(["track_putts": enabled])
            .eq("id", value: roundId)
            .execute()
    }

    func fetchGuests(roundId: UUID) async throws -> [RoundGuest] {
        try await client
            .from("round_guests")
            .select()
            .eq("round_id", value: roundId)
            .execute()
            .value
    }

    func respondToInvite(roundId: UUID, profileId: UUID, accept: Bool) async throws {
        try await client
            .from("round_participants")
            .update(["status": accept ? ParticipantStatus.confirmed.rawValue : ParticipantStatus.declined.rawValue])
            .eq("round_id", value: roundId)
            .eq("profile_id", value: profileId)
            .execute()
    }

    /// Upserts a single hole score. Called on every score-entry tap in
    /// ScorecardView; Supabase Realtime (subscribed in ScorecardView) fans the
    /// change out to every other player's device live.
    ///
    /// The conflict target has to match whichever of the two unique
    /// constraints from 0010_round_guests.sql actually applies to this row —
    /// a guest row's profile_id is always null, so onConflict:
    /// "round_id,profile_id,hole_number" would never match it (Postgres
    /// upsert conflict detection doesn't treat NULL as a wildcard) and every
    /// "edit" would insert a fresh duplicate row instead of updating.
    func submitScore(_ score: HoleScore) async throws {
        let conflictTarget = score.guestId != nil
            ? "round_id,guest_id,hole_number"
            : "round_id,profile_id,hole_number"
        try await client
            .from("hole_scores")
            .upsert(score, onConflict: conflictTarget)
            .execute()
    }

    func fetchScores(roundId: UUID) async throws -> [HoleScore] {
        try await client
            .from("hole_scores")
            .select()
            .eq("round_id", value: roundId)
            .execute()
            .value
    }

    /// Upserts a single hole's Wolf decision — see 0013_wolf_decisions.sql.
    /// Same live-sync story as submitScore: written here, fanned out to every
    /// other player's device via the wolf_decisions half of scoreUpdates().
    func submitWolfDecision(_ record: WolfDecisionRecord) async throws {
        try await client
            .from("wolf_decisions")
            .upsert(record, onConflict: "round_id,hole_number")
            .execute()
    }

    func fetchWolfDecisions(roundId: UUID) async throws -> [WolfDecisionRecord] {
        try await client
            .from("wolf_decisions")
            .select()
            .eq("round_id", value: roundId)
            .execute()
            .value
    }

    /// Most recently completed rounds for a profile, newest first — powers
    /// HomeView's "Recent" section. Completed rounds otherwise have no way
    /// back into the app: upcomingRounds() only returns scheduled/in_progress,
    /// so finishing a round used to make it (and its summary) unreachable.
    func recentRounds(for profileId: UUID, limit: Int = 10) async throws -> [Round] {
        try await client
            .from("rounds")
            .select("*, round_participants!inner(profile_id)")
            .eq("round_participants.profile_id", value: profileId)
            .eq("status", value: RoundStatus.completed.rawValue)
            .order("tee_time", ascending: false)
            .limit(limit)
            .execute()
            .value
    }

    /// Every round tagged to a trip, regardless of status — TripService's
    /// leaderboard filters down to `.completed` itself (mirroring
    /// league_standings' own "completed" gate), but the trip's itinerary/
    /// schedule views want to see scheduled and in-progress rounds too.
    func fetchRounds(tripId: UUID) async throws -> [Round] {
        try await client
            .from("rounds")
            .select()
            .eq("trip_id", value: tripId)
            .order("tee_time")
            .execute()
            .value
    }

    func upcomingRounds(for profileId: UUID) async throws -> [Round] {
        try await client
            .from("rounds")
            .select("*, round_participants!inner(profile_id)")
            .eq("round_participants.profile_id", value: profileId)
            .in("status", values: [RoundStatus.scheduled.rawValue, RoundStatus.inProgress.rawValue])
            .order("tee_time")
            .execute()
            .value
    }

    /// Subscribes to live score *and* Wolf-decision updates for a round.
    /// Yields on any change to either table rather than trying to patch
    /// individual rows client-side, which keeps ScorecardView simple at the
    /// cost of a bit of extra network chatter — fine at small-group scale.
    /// One shared channel, two postgres_changes listeners feeding the same
    /// tick — a Wolf pick on one device shows up on everyone else's the same
    /// way a stroke entry does.
    func scoreUpdates(roundId: UUID) -> AsyncStream<Void> {
        AsyncStream { continuation in
            let channel = client.channel("round:\(roundId.uuidString)")
            let scoreChanges = channel.postgresChange(
                AnyAction.self,
                schema: "public",
                table: "hole_scores",
                filter: "round_id=eq.\(roundId.uuidString)"
            )
            let wolfChanges = channel.postgresChange(
                AnyAction.self,
                schema: "public",
                table: "wolf_decisions",
                filter: "round_id=eq.\(roundId.uuidString)"
            )
            let task = Task {
                await channel.subscribe()
                await withTaskGroup(of: Void.self) { group in
                    group.addTask {
                        for await _ in scoreChanges { continuation.yield(()) }
                    }
                    group.addTask {
                        for await _ in wolfChanges { continuation.yield(()) }
                    }
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
                Task { await channel.unsubscribe() }
            }
        }
    }
}
