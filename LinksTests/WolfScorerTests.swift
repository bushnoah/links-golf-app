import XCTest
@testable import Links

/// Unit tests for WolfScorer's pure scoring logic: partner win/tie/loss,
/// Lone Wolf win/tie/loss (and its point multiplier), the per-hole Wolf
/// rotation, player-count validation, and skipping holes with no decision
/// yet entered. Net scoring throughout (course handicap 0 here so net ==
/// gross, keeping the fixtures simple) -- see MatchPlayScorer/SkinsScorer
/// for the same net-scoring convention this format follows.
final class WolfScorerTests: XCTestCase {
    private let scorer = WolfScorer()

    private let p0 = UUID()
    private let p1 = UUID()
    private let p2 = UUID()
    private let p3 = UUID()

    private func hole(_ number: Int, par: Int = 4, strokeIndex: Int = 10) -> ScoringInput.HoleInfo {
        ScoringInput.HoleInfo(number: number, par: par, strokeIndex: strokeIndex)
    }

    private func player(_ id: UUID, strokes: [Int: Int]) -> ScoringInput.PlayerInput {
        ScoringInput.PlayerInput(profileId: id, displayName: id.uuidString, courseHandicap: 0, strokes: strokes)
    }

    private func labels(_ result: GameResult) -> [UUID: String] {
        Dictionary(uniqueKeysWithValues: result.standings.map { ($0.profileId, $0.scoreLabel) })
    }

    // MARK: - Player count

    func testScore_requiresThreeOrFourPlayers() {
        let input = ScoringInput(
            holes: [hole(1)],
            players: [player(p0, strokes: [1: 4]), player(p1, strokes: [1: 5])]
        )
        let result = scorer.score(input)
        XCTAssertEqual(result.standings.count, 2)
        XCTAssertTrue(result.standings.allSatisfy { $0.scoreLabel == "Wolf needs 3 or 4 players" })
    }

    // MARK: - Three-player partner hole

    func testScore_threePlayers_partnerHole_wolfTeamWins() {
        // Wolf(4) + Partner(5) -> team best 4. Sole opponent(6).
        let input = ScoringInput(
            holes: [hole(1)],
            players: [
                player(p0, strokes: [1: 4]), player(p1, strokes: [1: 5]),
                player(p2, strokes: [1: 6]),
            ],
            wolfDecisions: [1: .partner(p1)]
        )
        let points = labels(scorer.score(input))
        XCTAssertEqual(points[p0], "1 pts thru 1")
        XCTAssertEqual(points[p1], "1 pts thru 1")
        XCTAssertEqual(points[p2], "0 pts thru 1")
    }

    func testScore_threePlayers_loneWolf_winGetsMultiplierPoints() {
        // Wolf shoots 3 alone; best of the other two is 4 -> Wolf wins.
        let input = ScoringInput(
            holes: [hole(1)],
            players: [
                player(p0, strokes: [1: 3]), player(p1, strokes: [1: 4]),
                player(p2, strokes: [1: 5]),
            ],
            wolfDecisions: [1: .lone]
        )
        let points = labels(scorer.score(input))
        XCTAssertEqual(points[p0], "3 pts thru 1")
        XCTAssertEqual(points[p1], "0 pts thru 1")
        XCTAssertEqual(points[p2], "0 pts thru 1")
    }

    func testScore_threePlayers_wolfRotatesThroughGroupByHoleNumber() {
        let order = [p0, p1, p2]
        var players: [UUID: [Int: Int]] = Dictionary(uniqueKeysWithValues: order.map { ($0, [:]) })
        for holeNumber in 1...4 {
            let wolfForHole = order[(holeNumber - 1) % 3]
            for id in order {
                players[id, default: [:]][holeNumber] = (id == wolfForHole) ? 2 : 5
            }
        }
        let input = ScoringInput(
            holes: (1...4).map { hole($0) },
            players: order.map { player($0, strokes: players[$0] ?? [:]) },
            wolfDecisions: Dictionary(uniqueKeysWithValues: (1...4).map { ($0, WolfDecision.lone) })
        )
        let points = labels(scorer.score(input))
        // p0 was Wolf on both hole 1 and hole 4 (rotation wraps every 3 holes).
        XCTAssertEqual(points[p0], "6 pts thru 4")
        XCTAssertEqual(points[p1], "3 pts thru 4")
        XCTAssertEqual(points[p2], "3 pts thru 4")
    }

    // MARK: - Partner hole

    func testScore_partnerHole_wolfTeamWins() {
        // Wolf(4) + Partner(5) -> team best 4. Opp1(5) + Opp2(6) -> team best 5.
        let input = ScoringInput(
            holes: [hole(1)],
            players: [
                player(p0, strokes: [1: 4]), player(p1, strokes: [1: 5]),
                player(p2, strokes: [1: 5]), player(p3, strokes: [1: 6]),
            ],
            wolfDecisions: [1: .partner(p1)]
        )
        let result = scorer.score(input)
        let points = labels(result)
        XCTAssertEqual(points[p0], "1 pts thru 1")
        XCTAssertEqual(points[p1], "1 pts thru 1")
        XCTAssertEqual(points[p2], "0 pts thru 1")
        XCTAssertEqual(points[p3], "0 pts thru 1")
        XCTAssertTrue(result.standings.first { $0.profileId == p0 }!.isLeader)
        XCTAssertTrue(result.standings.first { $0.profileId == p1 }!.isLeader)
    }

    func testScore_partnerHole_opponentsWin() {
        // Wolf(5) + Partner(6) -> team best 5. Opp1(4) + Opp2(5) -> team best 4.
        let input = ScoringInput(
            holes: [hole(1)],
            players: [
                player(p0, strokes: [1: 5]), player(p1, strokes: [1: 6]),
                player(p2, strokes: [1: 4]), player(p3, strokes: [1: 5]),
            ],
            wolfDecisions: [1: .partner(p1)]
        )
        let points = labels(scorer.score(input))
        XCTAssertEqual(points[p0], "0 pts thru 1")
        XCTAssertEqual(points[p1], "0 pts thru 1")
        XCTAssertEqual(points[p2], "1 pts thru 1")
        XCTAssertEqual(points[p3], "1 pts thru 1")
    }

    func testScore_partnerHole_tieIsAPushWithNoPoints() {
        // Wolf(4) + Partner(5) -> team best 4. Opp1(4) + Opp2(6) -> team best 4.
        let input = ScoringInput(
            holes: [hole(1)],
            players: [
                player(p0, strokes: [1: 4]), player(p1, strokes: [1: 5]),
                player(p2, strokes: [1: 4]), player(p3, strokes: [1: 6]),
            ],
            wolfDecisions: [1: .partner(p1)]
        )
        let result = scorer.score(input)
        XCTAssertTrue(result.standings.allSatisfy { $0.scoreLabel == "0 pts thru 1" })
        XCTAssertTrue(result.standings.allSatisfy { !$0.isLeader })
    }

    // MARK: - Lone Wolf hole

    func testScore_loneWolf_winGetsMultiplierPoints() {
        // Wolf shoots 3 alone; best of the other three is 4 -> Wolf wins.
        let input = ScoringInput(
            holes: [hole(1)],
            players: [
                player(p0, strokes: [1: 3]), player(p1, strokes: [1: 4]),
                player(p2, strokes: [1: 5]), player(p3, strokes: [1: 6]),
            ],
            wolfDecisions: [1: .lone]
        )
        let points = labels(scorer.score(input))
        XCTAssertEqual(WolfScorer.loneWolfWinMultiplier, 3)
        XCTAssertEqual(points[p0], "3 pts thru 1")
        XCTAssertEqual(points[p1], "0 pts thru 1")
        XCTAssertEqual(points[p2], "0 pts thru 1")
        XCTAssertEqual(points[p3], "0 pts thru 1")
    }

    func testScore_loneWolf_lossSplitsOnePointEachToOtherThree() {
        // Wolf shoots 5 alone; best of the other three is 4 -> Wolf loses.
        let input = ScoringInput(
            holes: [hole(1)],
            players: [
                player(p0, strokes: [1: 5]), player(p1, strokes: [1: 4]),
                player(p2, strokes: [1: 5]), player(p3, strokes: [1: 6]),
            ],
            wolfDecisions: [1: .lone]
        )
        let points = labels(scorer.score(input))
        XCTAssertEqual(points[p0], "0 pts thru 1")
        XCTAssertEqual(points[p1], "1 pts thru 1")
        XCTAssertEqual(points[p2], "1 pts thru 1")
        XCTAssertEqual(points[p3], "1 pts thru 1")
    }

    func testScore_loneWolf_tieIsAPushWithNoPoints() {
        let input = ScoringInput(
            holes: [hole(1)],
            players: [
                player(p0, strokes: [1: 4]), player(p1, strokes: [1: 4]),
                player(p2, strokes: [1: 5]), player(p3, strokes: [1: 6]),
            ],
            wolfDecisions: [1: .lone]
        )
        let result = scorer.score(input)
        XCTAssertTrue(result.standings.allSatisfy { $0.scoreLabel == "0 pts thru 1" })
    }

    // MARK: - Rotation and hole gating

    func testScore_wolfRotatesThroughGroupByHoleNumber() {
        // Whoever is Wolf that hole shoots a guaranteed-lowest 2; everyone
        // else shoots 5, so the Lone Wolf always wins -- letting us confirm
        // *who* was awarded the win matches the (holeNumber - 1) % 4 rotation,
        // including the wrap back to p0 on hole 5.
        let order = [p0, p1, p2, p3]
        var players: [UUID: [Int: Int]] = Dictionary(uniqueKeysWithValues: order.map { ($0, [:]) })
        for holeNumber in 1...5 {
            let wolfForHole = order[(holeNumber - 1) % 4]
            for id in order {
                players[id, default: [:]][holeNumber] = (id == wolfForHole) ? 2 : 5
            }
        }
        let input = ScoringInput(
            holes: (1...5).map { hole($0) },
            players: order.map { player($0, strokes: players[$0] ?? [:]) },
            wolfDecisions: Dictionary(uniqueKeysWithValues: (1...5).map { ($0, WolfDecision.lone) })
        )
        let points = labels(scorer.score(input))
        // p0 was Wolf on both hole 1 and hole 5 (rotation wraps every 4 holes).
        XCTAssertEqual(points[p0], "6 pts thru 5")
        XCTAssertEqual(points[p1], "3 pts thru 5")
        XCTAssertEqual(points[p2], "3 pts thru 5")
        XCTAssertEqual(points[p3], "3 pts thru 5")
    }

    func testScore_holeWithNoWolfDecisionYetIsNotScored() {
        let input = ScoringInput(
            holes: [hole(1)],
            players: [
                player(p0, strokes: [1: 4]), player(p1, strokes: [1: 5]),
                player(p2, strokes: [1: 5]), player(p3, strokes: [1: 6]),
            ]
            // no wolfDecisions entry for hole 1
        )
        let result = scorer.score(input)
        XCTAssertTrue(result.standings.allSatisfy { $0.scoreLabel == "—" })
    }

    func testScore_holeWithIncompleteStrokesIsNotScoredEvenWithDecision() {
        let input = ScoringInput(
            holes: [hole(1)],
            players: [
                player(p0, strokes: [1: 4]), player(p1, strokes: [1: 5]),
                player(p2, strokes: [1: 5]), player(p3, strokes: [:]), // p3 hasn't entered hole 1 yet
            ],
            wolfDecisions: [1: .lone]
        )
        let result = scorer.score(input)
        XCTAssertTrue(result.standings.allSatisfy { $0.scoreLabel == "—" })
    }
}
