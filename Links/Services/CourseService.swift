import Foundation
import CoreLocation
import Supabase

/// One entry in a course search: either a course we already have in our own
/// `courses` table, or a candidate from a course-data provider (GolfCourseAPI)
/// that hasn't been imported yet. CreateRoundView shows both in one list;
/// selecting a `.remote` one triggers `CourseService.importCourse` to pull it
/// in before it can be used to create a round (which needs a real `courses.id`).
enum CourseSearchResult: Identifiable, Hashable {
    case local(Course)
    case remote(RemoteCourseCandidate)

    var id: String {
        switch self {
        case .local(let course): return "local:\(course.id.uuidString)"
        case .remote(let candidate): return "remote:\(candidate.externalId)"
        }
    }

    var name: String {
        switch self {
        case .local(let course): return course.name
        case .remote(let candidate): return candidate.name
        }
    }

    var subtitle: String? {
        switch self {
        case .local(let course):
            return [course.city, course.state].compactMap { $0 }.joined(separator: ", ").nilIfEmpty
        case .remote(let candidate):
            return [candidate.city, candidate.state].compactMap { $0 }.joined(separator: ", ").nilIfEmpty
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// A not-yet-imported course as returned by the `course-search` Edge Function
/// (a thin proxy over GolfCourseAPI.com's `/search` endpoint — see that
/// function for the real, confirmed response shape it's mapped from).
struct RemoteCourseCandidate: Codable, Hashable {
    let externalId: String
    let externalSource: String
    let clubName: String
    let courseName: String
    let city: String?
    let state: String?
    let country: String?

    /// GolfCourseAPI often has `club_name` and `course_name` identical; only
    /// show both when they actually differ (e.g. a club with multiple courses).
    var name: String {
        clubName == courseName || courseName.isEmpty ? clubName : "\(clubName) — \(courseName)"
    }

    enum CodingKeys: String, CodingKey {
        case externalId = "external_id"
        case externalSource = "external_source"
        case clubName = "club_name"
        case courseName = "course_name"
        case city, state, country
    }
}

/// Everything to do with courses and their hole/GPS data.
///
/// Real, worldwide course coverage comes from GolfCourseAPI.com: `searchCourses`
/// below merges our own Supabase `courses` table with a live search against
/// their catalog (via the `course-search` Edge Function, so the API key never
/// ships in the app), and `importCourse` pulls a selected course's full
/// tee/par/rating/hole-handicap detail into `courses`/`course_holes` on demand
/// (via `course-import`) — see those two functions under
/// `supabase/functions/` for the mapping and its documented simplifications
/// (notably: this provider doesn't return coordinates, so imported courses
/// won't appear in `nearbyCourses` until someone backfills lat/long by hand).
/// `supabase/seed/seed_courses.sql` seeds a couple of real public courses by
/// hand too, so the rangefinder has real GPS data to test against immediately.
final class CourseService {
    static let shared = CourseService()
    private let client = SupabaseClientProvider.shared

    private init() {}

    /// Local DB matches plus live GolfCourseAPI results, deduped so a course
    /// that's already been imported doesn't show up twice.
    func searchCourses(matching query: String) async throws -> [CourseSearchResult] {
        async let localTask: [Course] = client
            .from("courses")
            .select()
            .ilike("name", pattern: "%\(query)%")
            .limit(25)
            .execute()
            .value
        async let remoteTask: [RemoteCourseCandidate] = searchRemote(query: query)

        let local = (try? await localTask) ?? []
        // Remote search hitting the provider's free-tier rate limit (or the
        // network) shouldn't break local results — degrade to local-only.
        let remote = (try? await remoteTask) ?? []

        let alreadyImported = Set(local.map { $0.name.lowercased() })
        let newRemote = remote.filter { !alreadyImported.contains($0.name.lowercased()) }

        return local.map { CourseSearchResult.local($0) } + newRemote.map { CourseSearchResult.remote($0) }
    }

    private func searchRemote(query: String) async throws -> [RemoteCourseCandidate] {
        struct Body: Encodable { let q: String }
        struct Response: Decodable { let results: [RemoteCourseCandidate] }
        let response: Response = try await client.functions.invoke(
            "course-search",
            options: FunctionInvokeOptions(body: Body(q: query))
        )
        return response.results
    }

    /// Pulls a GolfCourseAPI course's full detail into our own tables (or
    /// returns the existing row if it's already been imported before) and
    /// returns the resulting `courses` row, ready to use immediately (e.g.
    /// to create a round against it).
    func importCourse(externalId: String) async throws -> Course {
        struct Body: Encodable { let external_id: String }
        struct Response: Decodable { let course: Course }
        let response: Response = try await client.functions.invoke(
            "course-import",
            options: FunctionInvokeOptions(body: Body(external_id: externalId))
        )
        return response.course
    }

    func nearbyCourses(latitude: Double, longitude: Double, radiusMeters: Double = 40_000) async throws -> [Course] {
        // Uses a Postgres RPC (see migration 0002) that does a simple
        // bounding-box + haversine filter server-side rather than pulling
        // every course down to filter on-device.
        struct Params: Encodable {
            let lat: Double
            let long: Double
            let radius_meters: Double
        }
        return try await client
            .rpc("nearby_courses", params: Params(lat: latitude, long: longitude, radius_meters: radiusMeters))
            .execute()
            .value
    }

    func fetchHoles(courseId: UUID) async throws -> [CourseHole] {
        try await client
            .from("course_holes")
            .select()
            .eq("course_id", value: courseId)
            .order("number")
            .execute()
            .value
    }

    func fetchCourse(id: UUID) async throws -> Course {
        try await client
            .from("courses")
            .select()
            .eq("id", value: id)
            .single()
            .execute()
            .value
    }

    /// Batched id -> name lookup for labeling a list of rounds (HomeView)
    /// without fetching each course's full record (holes, rating, provider
    /// metadata) just to show a title.
    func fetchCourseNames(ids: [UUID]) async throws -> [UUID: String] {
        guard !ids.isEmpty else { return [:] }
        struct CourseName: Decodable { let id: UUID; let name: String }
        let rows: [CourseName] = try await client
            .from("courses")
            .select("id, name")
            .in("id", values: ids)
            .execute()
            .value
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.name) })
    }

    /// Lets a golfer standing on/near a green crowdsource its GPS data —
    /// same idea RangefinderView's header comment already points to
    /// (18Birdies-style). GolfCourseAPI (course-import's provider) doesn't
    /// return coordinates for anything, tee or green, so this is what
    /// actually makes an imported course usable in the rangefinder rather
    /// than waiting on a paid full-GPS data source. See
    /// 0019_course_hole_gps_crowdsource.sql for the update policy this
    /// relies on.
    func setGreenCoordinate(holeId: UUID, part: GreenPart, coordinate: CLLocationCoordinate2D) async throws {
        try await client
            .from("course_holes")
            .update([part.latitudeColumn: coordinate.latitude, part.longitudeColumn: coordinate.longitude])
            .eq("id", value: holeId)
            .execute()
    }

    /// Backfills a course's own lat/long from the first green pin someone
    /// marks, so it starts showing up in nearbyCourses for other players
    /// too. Best-effort and silent -- the DB policy backing this only
    /// allows the update while the course's location is still unset, so a
    /// course that already has coordinates is simply left alone.
    func backfillCourseLocation(courseId: UUID, coordinate: CLLocationCoordinate2D) async {
        try? await client
            .from("courses")
            .update(["latitude": coordinate.latitude, "longitude": coordinate.longitude])
            .eq("id", value: courseId)
            .execute()
    }
}

enum GreenPart {
    case front, center, back

    var latitudeColumn: String {
        switch self {
        case .front: return "green_front_latitude"
        case .center: return "green_center_latitude"
        case .back: return "green_back_latitude"
        }
    }

    var longitudeColumn: String {
        switch self {
        case .front: return "green_front_longitude"
        case .center: return "green_center_longitude"
        case .back: return "green_back_longitude"
        }
    }
}
