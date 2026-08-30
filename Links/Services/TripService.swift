import Foundation
import Supabase

/// Trips (planning, membership, itinerary) plus the one genuinely new piece
/// of logic they need: a leaderboard that combines points across however
/// many rounds got played, each possibly scored under a different
/// GameFormat. See computeLeaderboard's doc comment for the actual math.
final class TripService {
    static let shared = TripService()
    private let client = SupabaseClientProvider.shared

    private init() {}

    // MARK: - Trip + membership

    func createTrip(name: String, ownerId: UUID, startDate: Date, endDate: Date) async throws -> Trip {
        struct NewTrip: Encodable {
            let name: String
            let owner_id: UUID
            let invite_code: String
            let start_date: Date
            let end_date: Date
        }
        let trip: Trip = try await client
            .from("trips")
            .insert(
                NewTrip(
                    name: name,
                    owner_id: ownerId,
                    invite_code: Self.generateInviteCode(),
                    start_date: startDate,
                    end_date: endDate
                )
            )
            .select()
            .single()
            .execute()
            .value

        try await join(tripId: trip.id, profileId: ownerId)
        return trip
    }

    func join(tripId: UUID, profileId: UUID) async throws {
        struct NewMember: Encodable {
            let trip_id: UUID
            let profile_id: UUID
        }
        try await client
            .from("trip_members")
            .insert(NewMember(trip_id: tripId, profile_id: profileId))
            .execute()
    }

    func joinByInviteCode(_ code: String, profileId: UUID) async throws -> Trip {
        let trip: Trip = try await client
            .from("trips")
            .select()
            .eq("invite_code", value: code)
            .single()
            .execute()
            .value
        try await join(tripId: trip.id, profileId: profileId)
        return trip
    }

    func fetchTrips(for profileId: UUID) async throws -> [Trip] {
        try await client
            .from("trips")
            .select("*, trip_members!inner(profile_id)")
            .eq("trip_members.profile_id", value: profileId)
            .order("start_date", ascending: false)
            .execute()
            .value
    }

    func fetchMembers(tripId: UUID) async throws -> [TripMember] {
        try await client
            .from("trip_members")
            .select()
            .eq("trip_id", value: tripId)
            .execute()
            .value
    }

    // MARK: - Guests

    @discardableResult
    func addGuest(tripId: UUID, displayName: String, addedBy: UUID) async throws -> TripGuest {
        struct NewGuest: Encodable {
            let trip_id: UUID
            let display_name: String
            let added_by: UUID
        }
        return try await client
            .from("trip_guests")
            .insert(NewGuest(trip_id: tripId, display_name: displayName, added_by: addedBy))
            .select()
            .single()
            .execute()
            .value
    }

    func fetchGuests(tripId: UUID) async throws -> [TripGuest] {
        try await client
            .from("trip_guests")
            .select()
            .eq("trip_id", value: tripId)
            .execute()
            .value
    }

    // MARK: - Itinerary

    @discardableResult
    func addCourse(tripId: UUID, courseId: UUID, playDate: Date, holesToPlay: Int, orderIndex: Int) async throws -> TripCourse {
        struct NewTripCourse: Encodable {
            let trip_id: UUID
            let course_id: UUID
            let play_date: Date
            let holes_to_play: Int
            let order_index: Int
        }
        return try await client
            .from("trip_courses")
            .insert(
                NewTripCourse(
                    trip_id: tripId,
                    course_id: courseId,
                    play_date: playDate,
                    holes_to_play: holesToPlay,
                    order_index: orderIndex
                )
            )
            .select()
            .single()
            .execute()
            .value
    }

    func fetchItinerary(tripId: UUID) async throws -> [TripCourse] {
        try await client
            .from("trip_courses")
            .select()
            .eq("trip_id", value: tripId)
            .order("order_index")
            .execute()
            .value
    }

    func removeCourse(tripCourseId: UUID) async throws {
        try await client
            .from("trip_courses")
            .delete()
            .eq("id", value: tripCourseId)
            .execute()
    }

    // MARK: - Leaderboard

    /// A stable key for accumulating one player's points across every round
    /// of the trip. Real profiles use their actual id — correct and stable
    /// by construction. Guests are the compromise: RoundGuest (round-scoped)
    /// gets a fresh id every time a name is added to a new round, so the
    /// *same* guest playing Saturday and Sunday would otherwise show up as
    /// two unrelated leaderboard entries. Matching on trimmed, lowercased
    /// display name instead unifies them, at the cost of two differently-
    /// named guests never being treated as the same person (fine) and two
    /// *same-named* guests always being merged (a real but acceptable edge
    /// case for a small group trip — see 0020_golf_trips.sql's trip_guests
    /// comment for the fuller reasoning).
    private static func guestKey(name: String) -> String {
        "guest:" + name.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// Points per player, summed across every GameFormat played in every
    /// `.completed` round tagged to this trip.
    ///
    /// Each (round, format) pair is scored independently via the same
    /// GameEngine every round already uses (ScorecardView/RoundSummaryView),
    /// then converted to points by finishing position within that one game:
    /// `max(1, fieldSize - rank + 1)` — identical formula to
    /// league_standings' stroke_play_points case (0004_leagues.sql), just
    /// applied per-game instead of only to gross stroke-play totals. A round
    /// with two formats (say stroke play + skins) contributes two separate
    /// scoring events, matching "points awarded for top finishers in each
    /// game" rather than one event per round.
    ///
    /// This has to run client-side rather than as a Postgres view like
    /// league_standings: which format "wins" a hole (Wolf's partner/lone
    /// logic, skins carryovers, Nassau's three segments, ...) is business
    /// logic that only exists in Swift today (GameEngine), and duplicating
    /// six formats' worth of it into SQL would be a second place for that
    /// logic to drift out of sync with the first.
    func computeLeaderboard(trip: Trip) async throws -> [TripStanding] {
        let allRounds = (try? await RoundService.shared.fetchRounds(tripId: trip.id)) ?? []
        let completedRounds = allRounds.filter { $0.status == .completed }
        guard !completedRounds.isEmpty else { return [] }

        var pointsByKey: [String: Int] = [:]
        var gamesPlayedByKey: [String: Int] = [:]
        var displayNameByKey: [String: String] = [:]
        var profileIdByKey: [String: UUID] = [:]

        for round in completedRounds {
            async let holesTask = CourseService.shared.fetchHoles(courseId: round.courseId)
            async let participantsTask = RoundService.shared.fetchParticipants(roundId: round.id)
            async let scoresTask = RoundService.shared.fetchScores(roundId: round.id)
            async let guestsTask = RoundService.shared.fetchGuests(roundId: round.id)
            async let wolfTask = RoundService.shared.fetchWolfDecisions(roundId: round.id)

            let holes = (try? await holesTask) ?? []
            let participants = ((try? await participantsTask) ?? []).filter { $0.status == .confirmed }
            let scores = (try? await scoresTask) ?? []
            let guests = (try? await guestsTask) ?? []
            let wolfDecisions = Dictionary(
                uniqueKeysWithValues: ((try? await wolfTask) ?? []).map { ($0.holeNumber, $0.decision) }
            )
            guard !holes.isEmpty, !participants.isEmpty else { continue }

            let guestNamesById = Dictionary(uniqueKeysWithValues: guests.map { ($0.id, $0.displayName) })
            let profileIds = participants.compactMap(\.profileId)
            let realNamesById = (try? await ProfileService.shared.fetchDisplayNames(ids: profileIds)) ?? [:]

            // playerId (as GameEngine sees it -- profile id or guest id) ->
            // this trip-wide accumulation key + display name, built once per
            // round so the scoring pass below is a simple dictionary lookup.
            var keyByPlayerId: [UUID: String] = [:]
            var nameByPlayerId: [UUID: String] = [:]
            for participant in participants {
                let playerId = participant.playerId
                if let profileId = participant.profileId {
                    let key = "profile:\(profileId.uuidString)"
                    keyByPlayerId[playerId] = key
                    let name = realNamesById[profileId] ?? "Player"
                    nameByPlayerId[playerId] = name
                    displayNameByKey[key] = name
                    profileIdByKey[key] = profileId
                } else {
                    let name = guestNamesById[participant.guestId ?? UUID()] ?? "Guest"
                    let key = Self.guestKey(name: name)
                    keyByPlayerId[playerId] = key
                    nameByPlayerId[playerId] = name
                    displayNameByKey[key] = name
                }
            }

            let holeInfos = holes.map {
                ScoringInput.HoleInfo(number: $0.number, par: $0.par, strokeIndex: $0.handicapRank ?? $0.number)
            }
            let players = participants.map { participant -> ScoringInput.PlayerInput in
                let playerId = participant.playerId
                var strokesByHole: [Int: Int] = [:]
                for score in scores where score.playerId == playerId {
                    if let strokes = score.strokes { strokesByHole[score.holeNumber] = strokes }
                }
                return ScoringInput.PlayerInput(
                    profileId: playerId,
                    displayName: nameByPlayerId[playerId] ?? "Player",
                    courseHandicap: round.applyHandicaps ? (participant.courseHandicap ?? 0) : 0,
                    strokes: strokesByHole
                )
            }
            let input = ScoringInput(
                holes: holeInfos,
                players: players,
                wolfDecisions: wolfDecisions,
                applyHandicaps: round.applyHandicaps
            )

            let formats = round.gameFormats.compactMap(GameFormat.init(rawValue:))
            for result in GameEngine.score(input: input, formats: formats) {
                let ranked = result.standings.filter { $0.rank != nil }
                guard !ranked.isEmpty else { continue }
                let fieldSize = ranked.count
                for standing in ranked {
                    guard let rank = standing.rank, let key = keyByPlayerId[standing.profileId] else { continue }
                    let points = max(1, fieldSize - rank + 1)
                    pointsByKey[key, default: 0] += points
                    gamesPlayedByKey[key, default: 0] += 1
                }
            }
        }

        guard !pointsByKey.isEmpty else { return [] }

        let sortedKeys = pointsByKey.keys.sorted {
            (pointsByKey[$0] ?? 0) > (pointsByKey[$1] ?? 0)
        }
        var standings: [TripStanding] = []
        var previousPoints: Int?
        var previousRank = 0
        for (index, key) in sortedKeys.enumerated() {
            let points = pointsByKey[key] ?? 0
            if points != previousPoints {
                previousRank = index + 1
                previousPoints = points
            }
            standings.append(
                TripStanding(
                    id: key,
                    profileId: profileIdByKey[key],
                    displayName: displayNameByKey[key] ?? "Player",
                    gamesPlayed: gamesPlayedByKey[key] ?? 0,
                    totalPoints: points,
                    rank: previousRank
                )
            )
        }
        return standings
    }

    private static func generateInviteCode(length: Int = 6) -> String {
        let characters = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789" // no 0/O/1/I
        return String((0..<length).map { _ in characters.randomElement()! })
    }
}
