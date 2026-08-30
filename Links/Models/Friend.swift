import Foundation

enum FriendshipStatus: String, Codable {
    case pending
    case accepted
    case declined
    case blocked
}

struct Friendship: Codable, Identifiable, Hashable {
    let id: UUID
    let requesterId: UUID
    let addresseeId: UUID
    var status: FriendshipStatus
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case requesterId = "requester_id"
        case addresseeId = "addressee_id"
        case status
        case createdAt = "created_at"
    }
}

/// Convenience view-model combining a friendship row with the *other* person's
/// profile, so views don't have to do that join themselves.
struct FriendListItem: Identifiable, Hashable {
    let friendship: Friendship
    let profile: Profile

    var id: UUID { friendship.id }
}
