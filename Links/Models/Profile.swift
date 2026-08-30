import Foundation

/// Where a profile's `handicapIndex` comes from — see
/// 0016_profiles_handicap_mode.sql. `.auto`: HandicapService computes and
/// overwrites it after every completed round (nil/scratch until 3 full
/// rounds at a rated course). `.manual`: the player typed a number in
/// themselves; HandicapService must never touch it until they switch back.
enum HandicapMode: String, Codable {
    case auto
    case manual
}

struct Profile: Codable, Identifiable, Hashable {
    let id: UUID
    var username: String
    var displayName: String
    var avatarURL: String?
    var handicapIndex: Double?
    var handicapMode: HandicapMode
    var homeCourseId: UUID?
    var createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case username
        case displayName = "display_name"
        case avatarURL = "avatar_url"
        case handicapIndex = "handicap_index"
        case handicapMode = "handicap_mode"
        case homeCourseId = "home_course_id"
        case createdAt = "created_at"
    }
}
