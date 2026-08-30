import Foundation
import Supabase

/// A single completed round reduced to what the WHS calculation needs: its
/// Score Differential, plus a bit of display context.
struct RoundDifferential: Identifiable, Hashable {
    let id: UUID // round id
    let date: Date
    let courseName: String
    let adjustedGrossScore: Int
    let differential: Double
}

/// The result of running the calculation: the index itself, plus enough
/// detail to explain it in the UI ("based on your best 4 of 9 rounds").
struct HandicapCalculation: Hashable {
    let handicapIndex: Double
    let differentialsUsed: Int
    let differentialsAvailable: Int
    let roundsConsidered: [RoundDifferential]
}

/// Computes a player's Handicap Index from their completed-round history,
/// following the *current* (2024 edition) USGA/R&A World Handicap System
/// methodology closely enough to be recognizable -- best-N-of-most-recent-20
/// score differentials, net double bogey capping, the official low-sample-size
/// table -- but simplified for a casual app. Differences from the official
/// system, all deliberate:
///
///  - **One rating per course, not per tee set.** A real course publishes a
///    different Course Rating/Slope/par for each tee. We store a single
///    rating on `courses` (see migration 0007_handicap_ratings.sql) and use
///    it for every round at that course, regardless of which tees were
///    actually played.
///  - **No Playing Conditions Calculation** (Rule 5.6, weather-based daily
///    adjustment), **no soft/hard cap** (Rule 5.8, limits how fast an index
///    can rise), **no exceptional-score reduction** (Rule 5.9). These all
///    require infrastructure (daily PCC values, longer history) beyond what
///    a casual app needs.
///  - **Net double bogey capping uses the player's *current* Handicap
///    Index** to derive a Course Handicap for every past round, rather than
///    their actual historical index at the time of that round (which would
///    require storing a snapshot per round). Before a player has any
///    established index, Rule 3.1a's flat "par + 5" cap is used instead,
///    exactly as WHS specifies for a player's first rounds.
///  - **Score Differential = (113 / Slope Rating) × (Adjusted Gross Score −
///    Course Rating)** per Rule 5.1a, rounded to the nearest tenth. Note:
///    the old "× 0.96 bonus for excellence" factor from earlier handicap
///    systems was removed in the 2024 Rules of Handicapping and is
///    correctly *not* applied here.
///  - **Handicap Index** = average of the lowest N of the most recent 20
///    differentials, using the Rule 5.1/5.2 low-differential-count table
///    below, rounded to the nearest tenth, capped at 54.0. Requires a
///    minimum of 3 differentials (54 holes), matching Rule 5.2a.
final class HandicapService {
    static let shared = HandicapService()
    private let client = SupabaseClientProvider.shared
    private var holesCache: [UUID: [CourseHole]] = [:]

    private init() {}

    /// Rule 5.1/5.2a: for fewer than 20 Score Differentials in the scoring
    /// record, how many of the lowest to average and what flat adjustment
    /// (in strokes) to subtract. WHS requires at least 3 (54 holes) before
    /// an index can be issued at all, so the table starts there.
    private static let lowSampleTable: [Int: (use: Int, adjustment: Double)] = [
        3: (1, -2.0), 4: (1, -1.0), 5: (1, 0.0),
        6: (2, -1.0), 7: (2, 0.0), 8: (2, 0.0),
        9: (3, 0.0), 10: (3, 0.0), 11: (3, 0.0),
        12: (4, 0.0), 13: (4, 0.0), 14: (4, 0.0),
        15: (5, 0.0), 16: (5, 0.0),
        17: (6, 0.0), 18: (6, 0.0),
        19: (7, 0.0),
    ]

    private static let maxHandicapIndex = 54.0
    private static let minimumDifferentials = 3
    private static let maxDifferentialsConsidered = 20

    // MARK: - Public API

    /// Computes a player's current Handicap Index from their completed
    /// rounds at rated courses. Returns `nil` if they don't have the
    /// minimum 3 qualifying rounds (54 holes) yet.
    func calculateHandicapIndex(for profileId: UUID) async throws -> HandicapCalculation? {
        let profile = try? await ProfileService.shared.fetchProfile(id: profileId)
        let differentials = try await recentScoreDifferentials(for: profileId, existingIndex: profile?.handicapIndex)
        return Self.handicapIndex(from: differentials)
    }

    /// Convenience for the common "compute it and persist it to the
    /// player's profile" flow (what the Stats screen does on load). No-ops
    /// entirely for a `.manual`-mode profile (see
    /// 0016_profiles_handicap_mode.sql) -- this is the single choke point
    /// that guarantees a player-entered index is never silently overwritten
    /// by a recalculation, regardless of which caller triggers this.
    @discardableResult
    func refreshAndSaveHandicapIndex(for profileId: UUID) async throws -> HandicapCalculation? {
        let profile = try? await ProfileService.shared.fetchProfile(id: profileId)
        guard profile?.handicapMode != .manual else { return nil }
        let calculation = try await calculateHandicapIndex(for: profileId)
        try await ProfileService.shared.updateHandicapIndex(
            profileId: profileId,
            handicapIndex: calculation?.handicapIndex
        )
        return calculation
    }

    /// Rule 6.1a: Course Handicap = Handicap Index × (Slope Rating ÷ 113) +
    /// (Course Rating − par), rounded to the nearest whole number.
    static func courseHandicap(handicapIndex: Double, slopeRating: Int, courseRating: Double, par: Int) -> Int {
        let raw = handicapIndex * (Double(slopeRating) / 113.0) + (courseRating - Double(par))
        return Int(raw.rounded())
    }

    // MARK: - Handicap Index from differentials

    static func handicapIndex(from roundDifferentials: [RoundDifferential]) -> HandicapCalculation? {
        guard roundDifferentials.count >= minimumDifferentials else { return nil }

        // Most recent 20 only, per Rule 5.2b. Sorted here (rather than
        // trusting the caller) so this function is correct regardless of
        // what order it's handed.
        let mostRecentFirst = roundDifferentials.sorted { $0.date > $1.date }
        let considered = Array(mostRecentFirst.prefix(maxDifferentialsConsidered))
        let sortedValues = considered.map(\.differential).sorted()

        let use: Int
        let adjustment: Double
        if considered.count >= maxDifferentialsConsidered {
            use = 8
            adjustment = 0
        } else {
            (use, adjustment) = lowSampleTable[considered.count] ?? (1, 0)
        }

        let lowest = Array(sortedValues.prefix(use))
        let average = lowest.reduce(0, +) / Double(lowest.count)
        // Table 5.1 lists the adjustment as e.g. "-2.0" meaning "subtract
        // 2.0" -- so it's added here, not subtracted. Verified against the
        // Rules of Handicapping's own worked example (5.2a/1): lowest
        // differential 15.2, adjustment -2.0 -> Handicap Index 13.2.
        let index = min(roundToTenth(average + adjustment), maxHandicapIndex)

        return HandicapCalculation(
            handicapIndex: index,
            differentialsUsed: use,
            differentialsAvailable: considered.count,
            roundsConsidered: considered
        )
    }

    // MARK: - Fetching + per-round differential calculation

    /// Pulls every hole score for a player's completed rounds at *rated*
    /// courses (course_rating not null), reduces each round to a Score
    /// Differential, and returns the most recent 20, newest first.
    private func recentScoreDifferentials(for profileId: UUID, existingIndex: Double?) async throws -> [RoundDifferential] {
        struct CourseInfo: Decodable {
            let name: String
            let course_rating: Double?
            let slope_rating: Int
            let par: Int
        }
        struct RoundInfo: Decodable {
            let tee_time: Date
            let course_id: UUID
            let courses: CourseInfo
        }
        struct Row: Decodable {
            let round_id: UUID
            let hole_number: Int
            let strokes: Int?
            let rounds: RoundInfo
        }

        let rows: [Row] = try await client
            .from("hole_scores")
            .select("round_id, hole_number, strokes, rounds!inner(tee_time, course_id, status, courses!inner(name, course_rating, slope_rating, par))")
            .eq("profile_id", value: profileId)
            .eq("rounds.status", value: RoundStatus.completed.rawValue)
            .execute()
            .value

        // Group hole-by-hole rows back into per-round scorecards. Rounds at
        // an unrated course (course_rating is null) can't produce a
        // differential, so they're dropped here rather than faked.
        struct RoundAccumulator {
            let date: Date
            let courseId: UUID
            let courseName: String
            let courseRating: Double
            let slopeRating: Int
            let par: Int
            var strokesByHole: [Int: Int] = [:]
        }

        var byRound: [UUID: RoundAccumulator] = [:]
        for row in rows {
            guard let strokes = row.strokes, let rating = row.rounds.courses.course_rating else { continue }
            var accumulator = byRound[row.round_id] ?? RoundAccumulator(
                date: row.rounds.tee_time,
                courseId: row.rounds.course_id,
                courseName: row.rounds.courses.name,
                courseRating: rating,
                slopeRating: row.rounds.courses.slope_rating,
                par: row.rounds.courses.par
            )
            accumulator.strokesByHole[row.hole_number] = strokes
            byRound[row.round_id] = accumulator
        }

        // Only fully-played 18-hole rounds are usable -- matches the
        // "having count(hole_scores) = 18" gate the league_standings view
        // already uses for the same reason.
        let completeRounds = byRound.filter { $0.value.strokesByHole.count == 18 }
        guard !completeRounds.isEmpty else { return [] }

        var differentials: [RoundDifferential] = []
        for (roundId, round) in completeRounds {
            let holes = try await holes(for: round.courseId)
            guard holes.count == 18 else { continue } // course's hole data incomplete -- can't determine net double bogey caps

            let courseHandicap = existingIndex.map {
                Self.courseHandicap(
                    handicapIndex: $0,
                    slopeRating: round.slopeRating,
                    courseRating: round.courseRating,
                    par: round.par
                )
            }
            guard let ags = adjustedGrossScore(strokesByHole: round.strokesByHole, holes: holes, courseHandicap: courseHandicap) else {
                continue
            }

            let raw = (113.0 / Double(round.slopeRating)) * (Double(ags) - round.courseRating)
            differentials.append(RoundDifferential(
                id: roundId,
                date: round.date,
                courseName: round.courseName,
                adjustedGrossScore: ags,
                differential: Self.roundToTenth(raw)
            ))
        }

        return differentials.sorted { $0.date > $1.date }
    }

    /// Rule 3.1a/3.1b: cap each hole score at net double bogey (par + 2 +
    /// handicap strokes received) once the player has an established
    /// index, or a flat par + 5 before they do. Reuses
    /// GameEngine.strokesReceived so the stroke allocation logic -- and its
    /// stroke-index-per-hole fallback -- stays in exactly one place.
    /// Internal rather than private so it (and roundToTenth below) can be
    /// exercised directly from LinksTests without a network round trip.
    func adjustedGrossScore(strokesByHole: [Int: Int], holes: [CourseHole], courseHandicap: Int?) -> Int? {
        var total = 0
        for hole in holes {
            guard let strokes = strokesByHole[hole.number] else { return nil }
            let cap: Int
            if let courseHandicap {
                let strokeIndex = hole.handicapRank ?? hole.number
                let received = GameEngine.strokesReceived(courseHandicap: max(courseHandicap, 0), strokeIndex: strokeIndex)
                cap = hole.par + 2 + received
            } else {
                cap = hole.par + 5 // Rule 3.1a: no index established yet
            }
            total += min(strokes, cap)
        }
        return total
    }

    private func holes(for courseId: UUID) async throws -> [CourseHole] {
        if let cached = holesCache[courseId] { return cached }
        let holes = try await CourseService.shared.fetchHoles(courseId: courseId)
        holesCache[courseId] = holes
        return holes
    }

    static func roundToTenth(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }
}
