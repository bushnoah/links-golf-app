import XCTest
@testable import Links

/// Unit tests for the pure, network-free parts of HandicapService: the
/// Score Differential math, the Rule 5.1/5.2 low-sample-size table, net
/// double bogey capping, and the Rule 6.1a Course Handicap formula.
///
/// The worked examples in `testHandicapIndex_matchesOfficialWorkedExample*`
/// are taken directly from the USGA/R&A Rules of Handicapping (2024
/// edition), Rule 5.2a Clarifications 5.2a/1 and 5.2a/2 -- catching this
/// class of bug (a sign error in the adjustment) is exactly why these are
/// worth having rather than just trusting the derivation.
final class HandicapServiceTests: XCTestCase {

    private func differential(_ value: Double, daysAgo: Int = 0) -> RoundDifferential {
        RoundDifferential(
            id: UUID(),
            date: Date(timeIntervalSinceNow: -Double(daysAgo) * 86_400),
            courseName: "Test Course",
            adjustedGrossScore: 90,
            differential: value
        )
    }

    // MARK: - Score Differential formula (Rule 5.1a)

    func testAdjustedGrossScore_capsAtNetDoubleBogeyWithEstablishedIndex() {
        // Par-4, stroke index 1, course handicap 18 -> 1 stroke received.
        // Net double bogey cap = 4 + 2 + 1 = 7. A blow-up 9 should be capped to 7.
        let hole = CourseHole(
            id: UUID(), courseId: UUID(), number: 1, par: 4, handicapRank: 1,
            yardageBack: nil, yardageMiddle: nil, yardageForward: nil,
            teeLatitude: nil, teeLongitude: nil,
            greenFrontLatitude: nil, greenFrontLongitude: nil,
            greenCenterLatitude: nil, greenCenterLongitude: nil,
            greenBackLatitude: nil, greenBackLongitude: nil
        )
        let ags = HandicapService.shared.adjustedGrossScore(
            strokesByHole: [1: 9],
            holes: [hole],
            courseHandicap: 18
        )
        XCTAssertEqual(ags, 7)
    }

    func testAdjustedGrossScore_capsAtParPlusFiveBeforeIndexEstablished() {
        // Rule 3.1a: before an index exists, the flat cap is par + 5,
        // regardless of stroke index -- courseHandicap: nil signals this.
        let hole = CourseHole(
            id: UUID(), courseId: UUID(), number: 5, par: 3, handicapRank: 18,
            yardageBack: nil, yardageMiddle: nil, yardageForward: nil,
            teeLatitude: nil, teeLongitude: nil,
            greenFrontLatitude: nil, greenFrontLongitude: nil,
            greenCenterLatitude: nil, greenCenterLongitude: nil,
            greenBackLatitude: nil, greenBackLongitude: nil
        )
        let ags = HandicapService.shared.adjustedGrossScore(
            strokesByHole: [5: 12],
            holes: [hole],
            courseHandicap: nil
        )
        XCTAssertEqual(ags, 8) // par(3) + 5, since 12 > 8
    }

    func testAdjustedGrossScore_requiresEveryHoleScored() {
        let hole = CourseHole(
            id: UUID(), courseId: UUID(), number: 1, par: 4, handicapRank: 1,
            yardageBack: nil, yardageMiddle: nil, yardageForward: nil,
            teeLatitude: nil, teeLongitude: nil,
            greenFrontLatitude: nil, greenFrontLongitude: nil,
            greenCenterLatitude: nil, greenCenterLongitude: nil,
            greenBackLatitude: nil, greenBackLongitude: nil
        )
        let ags = HandicapService.shared.adjustedGrossScore(strokesByHole: [:], holes: [hole], courseHandicap: 10)
        XCTAssertNil(ags)
    }

    func testScoreDifferentialFormula_standardSlopeDegeneratesToGrossMinusRating() {
        // At slope 113 ("standard"), 113/slope == 1, so the formula reduces
        // to just AGS - Course Rating.
        let differential = HandicapService.roundToTenth((113.0 / 113.0) * (90.0 - 72.0))
        XCTAssertEqual(differential, 18.0, accuracy: 0.001)
    }

    func testScoreDifferentialFormula_matchesPresidioMiddleTeeExample() {
        // AGS 90 at Presidio's middle tees (CR 70.8, Slope 132), from the
        // real ratings loaded by migration 0007_handicap_ratings.sql.
        let differential = HandicapService.roundToTenth((113.0 / 132.0) * (90.0 - 70.8))
        XCTAssertEqual(differential, 16.4, accuracy: 0.001)
    }

    // MARK: - Rule 6.1a Course Handicap

    func testCourseHandicap_matchesFormula() {
        // Handicap Index 16.4 at Presidio (Slope 132, CR 70.8, par 72):
        // 16.4 * (132/113) + (70.8 - 72) = 19.14... - 1.2 = 17.94... -> 18
        let handicap = HandicapService.courseHandicap(handicapIndex: 16.4, slopeRating: 132, courseRating: 70.8, par: 72)
        XCTAssertEqual(handicap, 18)
    }

    func testCourseHandicap_standardSlopeAndParEqualsIndexPlusRatingDelta() {
        let handicap = HandicapService.courseHandicap(handicapIndex: 10.0, slopeRating: 113, courseRating: 72.0, par: 72)
        XCTAssertEqual(handicap, 10)
    }

    // MARK: - Handicap Index from differentials (Rule 5.1/5.2)

    func testHandicapIndex_fewerThanThreeRoundsReturnsNil() {
        XCTAssertNil(HandicapService.handicapIndex(from: [differential(20.0), differential(21.0)]))
    }

    /// Rules of Handicapping, Rule 5.2a Clarification 5.2a/1: three scores
    /// with differentials 15.3, 15.2, 16.6 -> initial Handicap Index 13.2
    /// (lowest differential 15.2, minus the n=3 adjustment of 2.0).
    func testHandicapIndex_matchesOfficialWorkedExample_threeScores() throws {
        let result = try XCTUnwrap(HandicapService.handicapIndex(from: [
            differential(15.3, daysAgo: 2), differential(15.2, daysAgo: 1), differential(16.6, daysAgo: 0),
        ]))
        XCTAssertEqual(result.handicapIndex, 13.2, accuracy: 0.001)
        XCTAssertEqual(result.differentialsUsed, 1)
    }

    /// Same clarification, continued: three more scores (40.7, 42.4, 36.1)
    /// on their own -> initial Handicap Index 34.1 (lowest 36.1 - 2.0).
    func testHandicapIndex_matchesOfficialWorkedExample_threeScoresVariant() throws {
        let result = try XCTUnwrap(HandicapService.handicapIndex(from: [
            differential(40.7, daysAgo: 2), differential(42.4, daysAgo: 1), differential(36.1, daysAgo: 0),
        ]))
        XCTAssertEqual(result.handicapIndex, 34.1, accuracy: 0.001)
    }

    /// Rule 5.2a Clarification 5.2a/2: after 6 scores (the same 3 above plus
    /// 45.9, 43.6, 45.0), average of the lowest two (36.1, 40.7 = 38.4)
    /// minus the n=6 adjustment of 1.0 -> Handicap Index 37.4.
    func testHandicapIndex_matchesOfficialWorkedExample_sixScores() throws {
        let result = try XCTUnwrap(HandicapService.handicapIndex(from: [
            differential(40.7, daysAgo: 5), differential(42.4, daysAgo: 4), differential(36.1, daysAgo: 3),
            differential(45.9, daysAgo: 2), differential(43.6, daysAgo: 1), differential(45.0, daysAgo: 0),
        ]))
        XCTAssertEqual(result.handicapIndex, 37.4, accuracy: 0.001)
        XCTAssertEqual(result.differentialsUsed, 2)
    }

    func testHandicapIndex_twentyScoresUsesAverageOfLowestEightNoAdjustment() throws {
        // 12 high differentials that shouldn't be selected, plus the 8
        // lowest values 10.0...17.0, averaging to 13.5.
        var differentials = (0..<12).map { differential(30.0 + Double($0), daysAgo: $0 + 8) }
        let lowestEight: [Double] = [10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0, 17.0]
        differentials += lowestEight.enumerated().map { differential($0.element, daysAgo: $0.offset) }
        XCTAssertEqual(differentials.count, 20)

        let result = try XCTUnwrap(HandicapService.handicapIndex(from: differentials))
        XCTAssertEqual(result.handicapIndex, 13.5, accuracy: 0.001)
        XCTAssertEqual(result.differentialsUsed, 8)
        XCTAssertEqual(result.differentialsAvailable, 20)
    }

    func testHandicapIndex_onlyConsidersMostRecentTwenty() throws {
        // 25 rounds: the oldest 5 are very low differentials that must be
        // excluded once there are more than 20 in the scoring record.
        // handicapIndex(from:) sorts internally, so array order here
        // doesn't matter, but it's built most-recent-first anyway to match
        // how recentScoreDifferentials hands it off in production.
        var differentials = (0..<20).map { differential(30.0, daysAgo: $0) }
        differentials += (0..<5).map { differential(1.0 + Double($0), daysAgo: 100 + $0) }
        let result = try XCTUnwrap(HandicapService.handicapIndex(from: differentials))
        // All 20 most-recent differentials are 30.0, so the index should be
        // exactly 30.0 with no contribution from the excluded low scores.
        XCTAssertEqual(result.handicapIndex, 30.0, accuracy: 0.001)
        XCTAssertEqual(result.differentialsAvailable, 20)
    }

    func testHandicapIndex_capsAtFiftyFour() throws {
        let differentials = (0..<3).map { differential(60.0, daysAgo: $0) }
        let result = try XCTUnwrap(HandicapService.handicapIndex(from: differentials))
        XCTAssertEqual(result.handicapIndex, 54.0)
    }
}
