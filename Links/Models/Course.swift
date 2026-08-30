import Foundation
import CoreLocation

struct Course: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var city: String?
    var state: String?
    var country: String?
    /// `nil` for courses imported from providers (like GolfCourseAPI.com's
    /// free tier) that don't return coordinates at all — see migration
    /// 0008_course_provider_import.sql. `nearby_courses` (0002_courses.sql)
    /// simply excludes such courses from results rather than guessing a
    /// location; the rangefinder needs real coordinates so it isn't usable
    /// for these courses until someone backfills them by hand.
    var latitude: Double?
    var longitude: Double?
    /// Where this course's hole/GPS data came from. "seed" = the handful of demo
    /// courses shipped with the app; "manual" = entered by a user; "provider:<x>"
    /// = imported from a licensed course-data API. See CourseService for the
    /// integration point.
    var dataSource: String
    /// WHS Course Rating for this course's primary tee set. `nil` means the
    /// course hasn't been rated yet; HandicapService excludes rounds here
    /// from handicap calculations rather than guess. See migration
    /// 0007_handicap_ratings.sql for why this is one rating per course
    /// rather than per tee set.
    var courseRating: Double?
    /// WHS Slope Rating (55-155, 113 = standard). Defaults to 113 server-side.
    var slopeRating: Int
    /// Total 18-hole par for the primary tee set. Defaults to 72 server-side.
    var par: Int
    /// Which provider this was imported from (e.g. "golfcourseapi"), or `nil`
    /// for hand-seeded/manual rows. See migration 0008_course_provider_import.sql.
    var externalSource: String?
    /// That provider's own id for this course, paired with `externalSource`.
    var externalId: String?

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, city, state, country, latitude, longitude, par
        case dataSource = "data_source"
        case courseRating = "course_rating"
        case slopeRating = "slope_rating"
        case externalSource = "external_source"
        case externalId = "external_id"
    }
}

struct CourseHole: Codable, Identifiable, Hashable {
    let id: UUID
    let courseId: UUID
    var number: Int
    var par: Int
    var handicapRank: Int?
    var yardageBack: Int?
    var yardageMiddle: Int?
    var yardageForward: Int?
    var teeLatitude: Double?
    var teeLongitude: Double?
    var greenFrontLatitude: Double?
    var greenFrontLongitude: Double?
    var greenCenterLatitude: Double?
    var greenCenterLongitude: Double?
    var greenBackLatitude: Double?
    var greenBackLongitude: Double?

    enum CodingKeys: String, CodingKey {
        case id
        case courseId = "course_id"
        case number, par
        case handicapRank = "handicap_rank"
        case yardageBack = "yardage_back"
        case yardageMiddle = "yardage_middle"
        case yardageForward = "yardage_forward"
        case teeLatitude = "tee_latitude"
        case teeLongitude = "tee_longitude"
        case greenFrontLatitude = "green_front_latitude"
        case greenFrontLongitude = "green_front_longitude"
        case greenCenterLatitude = "green_center_latitude"
        case greenCenterLongitude = "green_center_longitude"
        case greenBackLatitude = "green_back_latitude"
        case greenBackLongitude = "green_back_longitude"
    }

    var teeCoordinate: CLLocationCoordinate2D? {
        guard let teeLatitude, let teeLongitude else { return nil }
        return CLLocationCoordinate2D(latitude: teeLatitude, longitude: teeLongitude)
    }

    var greenCenterCoordinate: CLLocationCoordinate2D? {
        guard let greenCenterLatitude, let greenCenterLongitude else { return nil }
        return CLLocationCoordinate2D(latitude: greenCenterLatitude, longitude: greenCenterLongitude)
    }

    var greenFrontCoordinate: CLLocationCoordinate2D? {
        guard let greenFrontLatitude, let greenFrontLongitude else { return nil }
        return CLLocationCoordinate2D(latitude: greenFrontLatitude, longitude: greenFrontLongitude)
    }

    var greenBackCoordinate: CLLocationCoordinate2D? {
        guard let greenBackLatitude, let greenBackLongitude else { return nil }
        return CLLocationCoordinate2D(latitude: greenBackLatitude, longitude: greenBackLongitude)
    }
}
