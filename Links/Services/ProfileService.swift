import Foundation
import Supabase

final class ProfileService {
    static let shared = ProfileService()
    private let client = SupabaseClientProvider.shared

    private init() {}

    func createProfile(id: UUID, username: String, displayName: String) async throws {
        struct NewProfile: Encodable {
            let id: UUID
            let username: String
            let display_name: String
        }
        try await client
            .from("profiles")
            .insert(NewProfile(id: id, username: username, display_name: displayName))
            .execute()
    }

    func fetchProfile(id: UUID) async throws -> Profile {
        try await client
            .from("profiles")
            .select()
            .eq("id", value: id)
            .single()
            .execute()
            .value
    }

    func updateProfile(_ profile: Profile) async throws {
        try await client
            .from("profiles")
            .update(profile)
            .eq("id", value: profile.id)
            .execute()
    }

    /// Partial update used by HandicapService after it recomputes a
    /// player's Handicap Index, rather than round-tripping the whole
    /// Profile through updateProfile(_:). Only meaningful for `.auto`-mode
    /// profiles — HandicapService itself guards against calling this for a
    /// `.manual` one, so this doesn't re-check the mode.
    func updateHandicapIndex(profileId: UUID, handicapIndex: Double?) async throws {
        try await client
            .from("profiles")
            .update(["handicap_index": handicapIndex])
            .eq("id", value: profileId)
            .execute()
    }

    /// Sets a player-entered Handicap Index and switches them to `.manual`
    /// mode in one update, so HandicapService stops overwriting it. See
    /// 0016_profiles_handicap_mode.sql.
    func setManualHandicapIndex(profileId: UUID, index: Double) async throws {
        struct Update: Encodable {
            let handicap_mode: String
            let handicap_index: Double
        }
        try await client
            .from("profiles")
            .update(Update(handicap_mode: HandicapMode.manual.rawValue, handicap_index: index))
            .eq("id", value: profileId)
            .execute()
    }

    /// Switches a player back to `.auto` mode and clears their (previously
    /// manual) index — the next `HandicapService.refreshAndSaveHandicapIndex`
    /// call (e.g. Stats loading) fills it back in from their round history,
    /// or leaves it nil/scratch if they don't have 3 qualifying rounds yet.
    func switchToAutoHandicap(profileId: UUID) async throws {
        struct Update: Encodable {
            let handicap_mode: String
            let handicap_index: Double?
        }
        try await client
            .from("profiles")
            .update(Update(handicap_mode: HandicapMode.auto.rawValue, handicap_index: nil))
            .eq("id", value: profileId)
            .execute()
    }

    /// Batched id -> display name lookup, same shape as
    /// CourseService.fetchCourseNames — used by TripService to label a
    /// trip's leaderboard/roster without fetching each participant's full
    /// Profile just to show a name.
    func fetchDisplayNames(ids: [UUID]) async throws -> [UUID: String] {
        guard !ids.isEmpty else { return [:] }
        struct ProfileName: Decodable { let id: UUID; let display_name: String }
        let rows: [ProfileName] = try await client
            .from("profiles")
            .select("id, display_name")
            .in("id", values: ids)
            .execute()
            .value
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.display_name) })
    }

    /// Batched full-Profile lookup, keyed by id — used when a caller needs
    /// more than just a name (e.g. CreateTripRoundView snapshotting each
    /// trip member's handicapIndex into that round's course_handicap, the
    /// same way CreateRoundView does from its friends list).
    func fetchProfiles(ids: [UUID]) async throws -> [UUID: Profile] {
        guard !ids.isEmpty else { return [:] }
        let profiles: [Profile] = try await client
            .from("profiles")
            .select()
            .in("id", values: ids)
            .execute()
            .value
        return Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
    }

    func searchProfiles(matching query: String) async throws -> [Profile] {
        try await client
            .from("profiles")
            .select()
            .ilike("username", pattern: "%\(query)%")
            .limit(20)
            .execute()
            .value
    }
}
