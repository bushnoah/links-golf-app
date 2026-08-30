import Foundation
import Supabase

final class FriendService {
    static let shared = FriendService()
    private let client = SupabaseClientProvider.shared

    private init() {}

    func sendRequest(from requesterId: UUID, to addresseeId: UUID) async throws {
        struct NewFriendship: Encodable {
            let requester_id: UUID
            let addressee_id: UUID
            let status: String
        }
        try await client
            .from("friendships")
            .insert(NewFriendship(requester_id: requesterId, addressee_id: addresseeId, status: FriendshipStatus.pending.rawValue))
            .execute()
    }

    func respond(to friendshipId: UUID, accept: Bool) async throws {
        try await client
            .from("friendships")
            .update(["status": accept ? FriendshipStatus.accepted.rawValue : FriendshipStatus.declined.rawValue])
            .eq("id", value: friendshipId)
            .execute()
    }

    /// Fetches accepted friendships for a user and joins in the *other*
    /// person's profile so the view has a display-ready list.
    func fetchFriends(for profileId: UUID) async throws -> [FriendListItem] {
        struct Row: Decodable {
            let id: UUID
            let requesterId: UUID
            let addresseeId: UUID
            let status: FriendshipStatus
            let createdAt: Date
            let requester: Profile?
            let addressee: Profile?

            enum CodingKeys: String, CodingKey {
                case id, status, requester, addressee
                case requesterId = "requester_id"
                case addresseeId = "addressee_id"
                case createdAt = "created_at"
            }
        }

        // Supabase foreign-key joins: profiles!friendships_requester_id_fkey etc.
        // See supabase/migrations/0001_init.sql for the actual constraint names
        // this relies on.
        let rows: [Row] = try await client
            .from("friendships")
            .select("*, requester:profiles!friendships_requester_id_fkey(*), addressee:profiles!friendships_addressee_id_fkey(*)")
            .or("requester_id.eq.\(profileId),addressee_id.eq.\(profileId)")
            .eq("status", value: FriendshipStatus.accepted.rawValue)
            .execute()
            .value

        return rows.compactMap { row in
            let otherProfile = row.requesterId == profileId ? row.addressee : row.requester
            guard let otherProfile else { return nil }
            let friendship = Friendship(
                id: row.id,
                requesterId: row.requesterId,
                addresseeId: row.addresseeId,
                status: row.status,
                createdAt: row.createdAt
            )
            return FriendListItem(friendship: friendship, profile: otherProfile)
        }
    }

    func fetchPendingRequests(for profileId: UUID) async throws -> [Friendship] {
        try await client
            .from("friendships")
            .select()
            .eq("addressee_id", value: profileId)
            .eq("status", value: FriendshipStatus.pending.rawValue)
            .execute()
            .value
    }
}
