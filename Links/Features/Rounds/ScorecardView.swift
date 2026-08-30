import SwiftUI

struct ScorecardView: View {
    let round: Round
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    /// Mirrors round.trackPutts locally so the creator can flip it mid-round
    /// from the "..." menu without needing to re-fetch/re-present the whole
    /// view — seeded from round.trackPutts at init, then kept in sync with
    /// the server by setTrackPutts()'s call site below.
    @State private var trackPutts: Bool

    init(round: Round) {
        self.round = round
        _trackPutts = State(initialValue: round.trackPutts)
    }

    @State private var holes: [CourseHole] = []
    @State private var course: Course?
    @State private var participants: [RoundParticipant] = []
    @State private var profilesById: [UUID: Profile] = [:]
    @State private var guestsById: [UUID: RoundGuest] = [:]
    @State private var scores: [HoleScore] = []
    @State private var selectedHole = 1
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var showingDeleteConfirm = false
    @State private var isUpdatingStatus = false
    @State private var showingSummary = false
    @State private var showingWolfOrder = false
    /// Per-hole Wolf partner/lone decisions, keyed by hole number. Persisted
    /// server-side (0013_wolf_decisions.sql) and synced the same way scores
    /// are — see submitWolfDecision()/listenForUpdates(). Previously this was
    /// local-only @State, which is why decisions could vanish mid-round: the
    /// app backgrounding and SwiftUI tearing the view down wiped it, and no
    /// other device ever saw it in the first place.
    @State private var wolfDecisions: [Int: WolfDecision] = [:]

    var body: some View {
        VStack(spacing: 0) {
            if isLoading {
                ProgressView().frame(maxHeight: .infinity)
            } else {
                holePicker
                Divider()
                ScrollView {
                    // .id(selectedHole) gives this whole block a fresh
                    // identity every time the hole changes, which is what
                    // makes the .transition below actually fire (SwiftUI
                    // only animates a transition on insertion/removal, not
                    // on a plain content update) — combined with the
                    // withAnimation wrapping every selectedHole assignment
                    // (Previous/Next/holePicker taps), this is what makes it
                    // obvious you've moved to a new hole instead of the
                    // scores just silently swapping in place.
                    VStack(spacing: 16) {
                        holeHeader
                        scoreEntrySection
                        if let missing = missingScoreNames, !missing.isEmpty {
                            Label("Waiting on: \(missing.joined(separator: ", "))", systemImage: "clock")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if round.gameFormats.contains(GameFormat.wolf.rawValue) {
                            Divider()
                            wolfSection
                        }
                        Divider()
                        gameResultsSection
                    }
                    .padding()
                    .id(selectedHole)
                    // Direction-agnostic on purpose: holePicker taps can jump
                    // to any hole, not just the adjacent one Previous/Next
                    // would move to, so a directional slide would point the
                    // wrong way half the time. Fade + a slight scale pop
                    // reads as "new content arrived" regardless of which
                    // control triggered it.
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
                .clipped()
                Divider()
                nextHoleBar
            }
        }
        .navigationTitle("Hole \(selectedHole)")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingSummary) {
            RoundSummaryView(
                round: round,
                course: course,
                players: scoringPlayers(),
                results: buildGameResults(),
                holesPlayed: holesPlayedCount
            )
        }
        .sheet(isPresented: $showingWolfOrder) {
            WolfOrderView(
                roundId: round.id,
                participants: wolfPlayerOrder,
                profilesById: profilesById,
                guestsById: guestsById
            ) {
                participants = (try? await RoundService.shared.fetchParticipants(roundId: round.id)) ?? participants
            }
        }
        .toolbar {
            // Available to any participant, any time, regardless of round
            // status — previously the only way to reach RoundSummaryView was
            // the "Finish Round" button, which only appears on the last hole,
            // so a round completed early (via this menu's "Mark Round
            // Complete", or from HomeView's swipe action) or reopened later
            // from "Recent" had no way back into its summary at all.
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingSummary = true
                } label: {
                    Image(systemName: "doc.text")
                }
            }
            // Only the creator can end/delete a round — mirrors the server
            // policies (0003's "creator can update", 0012's "creator can
            // delete"), so this menu simply doesn't offer what RLS would
            // reject anyway.
            if round.createdBy == appState.currentProfile?.id {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        if round.gameFormats.contains(GameFormat.wolf.rawValue) {
                            Button {
                                showingWolfOrder = true
                            } label: {
                                Label("Set Wolf Order", systemImage: "arrow.up.arrow.down")
                            }
                        }
                        Toggle(isOn: Binding(
                            get: { trackPutts },
                            set: { newValue in
                                trackPutts = newValue
                                Task { try? await RoundService.shared.setTrackPutts(roundId: round.id, enabled: newValue) }
                            }
                        )) {
                            Label("Track # of Putts", systemImage: "circle.dotted")
                        }
                        Button {
                            Task { await markComplete() }
                        } label: {
                            Label("Mark Round Complete", systemImage: "checkmark.circle")
                        }
                        .disabled(round.status == .completed || isUpdatingStatus)
                        Button(role: .destructive) {
                            showingDeleteConfirm = true
                        } label: {
                            Label("Delete Round", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .confirmationDialog(
            "Delete this round?",
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete Round", role: .destructive) {
                Task { await deleteRound() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes it for everyone in the round, including all scores entered so far. This can't be undone.")
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .task {
            await loadAll()
            await listenForUpdates()
        }
    }

    private func markComplete() async {
        isUpdatingStatus = true
        defer { isUpdatingStatus = false }
        do {
            try await RoundService.shared.updateStatus(roundId: round.id, status: .completed)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteRound() async {
        do {
            try await RoundService.shared.deleteRound(roundId: round.id)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private var currentHole: CourseHole? {
        holes.first { $0.number == selectedHole }
    }

    private var isLastHole: Bool {
        guard let maxHole = holes.map(\.number).max() else { return true }
        return selectedHole >= maxHole
    }

    /// Names of confirmed participants who don't have a stroke entered for
    /// the currently-selected hole yet. Surfaced directly under the score
    /// entry list so it's obvious *why* Wolf (and any other format) hasn't
    /// registered a result for this hole — WolfScorer in particular only
    /// scores a hole once every player has a stroke logged for it, which
    /// otherwise just looks like nothing happened.
    private var missingScoreNames: [String]? {
        let missing = participants
            .filter { $0.status == .confirmed }
            .filter { participant in
                !scores.contains { $0.playerId == participant.playerId && $0.holeNumber == selectedHole && $0.strokes != nil }
            }
        guard !missing.isEmpty else { return nil }
        return missing.map { name(for: $0.playerId) }
    }

    /// Highest hole number with at least one score entered anywhere in the
    /// round, capped to the course's hole count — used as "thru N" in the
    /// summary and to gate whether "Next Hole" vs. "Finish Round" shows.
    private var holesPlayedCount: Int {
        let maxScoredHole = scores.compactMap { $0.strokes != nil ? $0.holeNumber : nil }.max() ?? 0
        return max(maxScoredHole, min(selectedHole, holes.count))
    }

    /// Prominent "Hole N • Par X" banner at the top of the animated content
    /// block — the nav bar title also says "Hole N" but that can't carry the
    /// slide/fade transition, so this is what actually makes a hole change
    /// visually obvious.
    private var holeHeader: some View {
        HStack {
            Text("Hole \(selectedHole)")
                .font(.title2.bold())
            if let par = currentHole?.par {
                Text("Par \(par)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var nextHoleBar: some View {
        HStack {
            Button {
                if let currentIndex = holes.firstIndex(where: { $0.number == selectedHole }), currentIndex > 0 {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        selectedHole = holes[currentIndex - 1].number
                    }
                }
            } label: {
                Label("Previous", systemImage: "chevron.left")
            }
            .disabled(selectedHole == holes.first?.number)

            Spacer()

            if isLastHole {
                Button {
                    showingSummary = true
                    if round.createdBy == appState.currentProfile?.id {
                        Task { await markComplete() }
                    }
                } label: {
                    Label("Finish Round", systemImage: "flag.checkered")
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button {
                    if let currentIndex = holes.firstIndex(where: { $0.number == selectedHole }) {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            selectedHole = holes[currentIndex + 1].number
                        }
                    }
                } label: {
                    Label("Next Hole", systemImage: "chevron.right")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
    }

    private var holePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(holes) { hole in
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            selectedHole = hole.number
                        }
                    } label: {
                        VStack(spacing: 2) {
                            Text("\(hole.number)").font(.headline)
                            Text("Par \(hole.par)").font(.caption2)
                        }
                        .frame(width: 52, height: 52)
                        .background(hole.number == selectedHole ? LinksTheme.accent.opacity(0.18) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .animation(.easeInOut(duration: 0.25), value: selectedHole)
                    }
                    .foregroundStyle(.primary)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    /// Whether the current signed-in user is allowed to enter/edit this
    /// participant's score: either it's their own row, or they're the round's
    /// designated scorekeeper entering on the group's behalf. Checked here
    /// (not just left to RLS) so a non-scorekeeper's stepper is visibly
    /// disabled rather than silently failing against the DB — see
    /// 0009_scorekeeper.sql for the server-side counterpart.
    ///
    /// Guest rows (participant.profileId is nil) can never match `auth.uid()
    /// == currentUserId`, so they fall through to the scorekeeper check —
    /// which is exactly right: a guest has no account of their own to enter
    /// scores under, so only the scorekeeper can ever edit their row. See
    /// 0010_round_guests.sql.
    private func canEditScore(for participant: RoundParticipant) -> Bool {
        guard let currentUserId = appState.currentProfile?.id else { return false }
        return participant.profileId == currentUserId || round.scorekeeperId == currentUserId
    }

    private var scoreEntrySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Scores").font(.headline)
            if let scorekeeperId = round.scorekeeperId {
                Text("\(name(for: scorekeeperId)) is scoring for the group")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(participants.filter { $0.status == .confirmed }) { participant in
                ScoreStepperRow(
                    name: name(for: participant.playerId),
                    strokes: bindingForScore(participant: participant),
                    putts: bindingForPutts(participant: participant),
                    par: currentHole?.par ?? 4,
                    isEditable: canEditScore(for: participant),
                    showPutts: trackPutts
                )
            }
        }
    }

    /// Confirmed participants in the order the round loaded them — treated as
    /// the group's stable tee order for Wolf's rotation. (Simplification: an
    /// explicit tee-order field would be more correct than reusing fetch
    /// order, but there's no such field on RoundParticipant today.)
    private var wolfPlayerOrder: [RoundParticipant] {
        participants.filter { $0.status == .confirmed }
    }

    private var currentWolfIndex: Int? {
        let count = wolfPlayerOrder.count
        guard GameFormat.wolf.validPlayerCounts.contains(count) else { return nil }
        return (selectedHole - 1) % count
    }

    @ViewBuilder
    private var wolfSection: some View {
        let order = wolfPlayerOrder
        VStack(alignment: .leading, spacing: 12) {
            Text("Wolf — Hole \(selectedHole)").font(.headline)
            if let wolfIndex = currentWolfIndex {
                let wolf = order[wolfIndex]
                let others = order.enumerated().filter { $0.offset != wolfIndex }.map(\.element)
                Text("\(name(for: wolf.playerId)) is the Wolf this hole")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                wolfChoiceButton(label: "Lone Wolf", isSelected: wolfDecisions[selectedHole] == .lone) {
                    Task { await setWolfDecision(.lone) }
                }
                ForEach(others, id: \.playerId) { partner in
                    wolfChoiceButton(
                        label: "Partner: \(name(for: partner.playerId))",
                        isSelected: wolfDecisions[selectedHole] == .partner(partner.playerId)
                    ) {
                        Task { await setWolfDecision(.partner(partner.playerId), partnerIsGuest: partner.guestId != nil) }
                    }
                }
            } else {
                Text("Wolf needs 3 or 4 confirmed players — currently \(order.count).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func wolfChoiceButton(label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(LinksTheme.accent)
                }
            }
        }
        .buttonStyle(.bordered)
        .tint(isSelected ? LinksTheme.accent : .secondary)
    }

    private func setWolfDecision(_ decision: WolfDecision, partnerIsGuest: Bool = false) async {
        // Optimistic local update, same pattern as updateScore(): the UI
        // reflects the tap instantly, and the realtime listener reconciles
        // shortly after with the server's copy (which is what every other
        // device sees too, now that this is persisted).
        wolfDecisions[selectedHole] = decision
        let record = WolfDecisionRecord(roundId: round.id, holeNumber: selectedHole, decision: decision, partnerIsGuest: partnerIsGuest)
        do {
            try await RoundService.shared.submitWolfDecision(record)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func name(for playerId: UUID) -> String {
        profilesById[playerId]?.displayName ?? guestsById[playerId]?.displayName ?? "Player"
    }

    private var gameResultsSection: some View {
        let results = buildGameResults()
        return VStack(alignment: .leading, spacing: 16) {
            ForEach(results) { result in
                VStack(alignment: .leading, spacing: 6) {
                    Text(result.format.label).font(.headline)
                    ForEach(result.standings) { standing in
                        HStack {
                            if standing.isLeader {
                                Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption)
                            }
                            Text(standing.displayName)
                            if let secondaryLabel = standing.secondaryLabel {
                                Text(secondaryLabel).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(standing.scoreLabel).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func bindingForScore(participant: RoundParticipant) -> Binding<Int?> {
        let playerId = participant.playerId
        return Binding(
            get: {
                scores.first { $0.playerId == playerId && $0.holeNumber == selectedHole }?.strokes
            },
            set: { newValue in
                Task { await updateScore(participant: participant, strokes: newValue) }
            }
        )
    }

    private func updateScore(participant: RoundParticipant, strokes: Int?) async {
        guard let strokes else { return }
        let playerId = participant.playerId
        let existing = scores.first { $0.playerId == playerId && $0.holeNumber == selectedHole }
        let score = HoleScore(
            id: existing?.id ?? UUID(),
            roundId: round.id,
            profileId: participant.profileId,
            guestId: participant.guestId,
            holeNumber: selectedHole,
            strokes: strokes,
            putts: existing?.putts,
            fairwayHit: existing?.fairwayHit,
            greenInRegulation: existing?.greenInRegulation,
            penalties: existing?.penalties ?? 0,
            updatedAt: Date()
        )
        // Optimistic local update so the UI feels instant; the realtime
        // listener will reconcile with the server's copy shortly after.
        if let index = scores.firstIndex(where: { $0.playerId == playerId && $0.holeNumber == selectedHole }) {
            scores[index] = score
        } else {
            scores.append(score)
        }
        do {
            try await RoundService.shared.submitScore(score)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Same pattern as bindingForScore/updateScore, mirrored for putts —
    /// display defaults to 2 (per the "start out at 2" request) but nothing
    /// is written until the stepper is actually touched, same as strokes
    /// defaulting to par without persisting until interacted with.
    private func bindingForPutts(participant: RoundParticipant) -> Binding<Int?> {
        let playerId = participant.playerId
        return Binding(
            get: {
                scores.first { $0.playerId == playerId && $0.holeNumber == selectedHole }?.putts
            },
            set: { newValue in
                Task { await updatePutts(participant: participant, putts: newValue) }
            }
        )
    }

    private func updatePutts(participant: RoundParticipant, putts: Int?) async {
        guard let putts else { return }
        let playerId = participant.playerId
        let existing = scores.first { $0.playerId == playerId && $0.holeNumber == selectedHole }
        let score = HoleScore(
            id: existing?.id ?? UUID(),
            roundId: round.id,
            profileId: participant.profileId,
            guestId: participant.guestId,
            holeNumber: selectedHole,
            strokes: existing?.strokes,
            putts: putts,
            fairwayHit: existing?.fairwayHit,
            greenInRegulation: existing?.greenInRegulation,
            penalties: existing?.penalties ?? 0,
            updatedAt: Date()
        )
        if let index = scores.firstIndex(where: { $0.playerId == playerId && $0.holeNumber == selectedHole }) {
            scores[index] = score
        } else {
            scores.append(score)
        }
        do {
            try await RoundService.shared.submitScore(score)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Every confirmed participant's strokes-so-far, in the shape GameEngine
    /// scorers and RoundSummaryView both consume. Factored out of
    /// buildGameResults() so the summary sheet can show the same gross
    /// totals it was scored from, rather than recomputing them separately.
    private func scoringPlayers() -> [ScoringInput.PlayerInput] {
        participants
            .filter { $0.status == .confirmed }
            .map { participant in
                let playerId = participant.playerId
                var strokesByHole: [Int: Int] = [:]
                for score in scores where score.playerId == playerId {
                    if let strokes = score.strokes { strokesByHole[score.holeNumber] = strokes }
                }
                return ScoringInput.PlayerInput(
                    profileId: playerId,
                    displayName: name(for: playerId),
                    // Forced to 0 for a gross-only round (round.applyHandicaps
                    // false) rather than trusting each scorer to check the
                    // round-level flag itself -- one choke point that makes
                    // every format (Stroke Play, Stableford, Nassau, Match
                    // Play, Skins, Wolf) gross-only at once. See
                    // ScoringInput.applyHandicaps' doc comment for the one
                    // place (StrokePlayScorer's label format) that still
                    // needs the flag itself rather than inferring it from
                    // this being 0.
                    courseHandicap: round.applyHandicaps ? (participant.courseHandicap ?? 0) : 0,
                    strokes: strokesByHole
                )
            }
    }

    private func buildGameResults() -> [GameResult] {
        let holeInfos = holes.map {
            ScoringInput.HoleInfo(number: $0.number, par: $0.par, strokeIndex: $0.handicapRank ?? $0.number)
        }
        let input = ScoringInput(
            holes: holeInfos,
            players: scoringPlayers(),
            wolfDecisions: wolfDecisions,
            applyHandicaps: round.applyHandicaps
        )
        let formats = round.gameFormats.compactMap(GameFormat.init(rawValue:))
        return GameEngine.score(input: input, formats: formats)
    }

    private func loadAll() async {
        isLoading = true
        defer { isLoading = false }
        async let holesTask = CourseService.shared.fetchHoles(courseId: round.courseId)
        async let courseTask = CourseService.shared.fetchCourse(id: round.courseId)
        async let participantsTask = RoundService.shared.fetchParticipants(roundId: round.id)
        async let scoresTask = RoundService.shared.fetchScores(roundId: round.id)
        async let wolfTask = RoundService.shared.fetchWolfDecisions(roundId: round.id)

        holes = (try? await holesTask) ?? []
        course = try? await courseTask
        participants = (try? await participantsTask) ?? []
        scores = (try? await scoresTask) ?? []
        selectedHole = holes.first?.number ?? 1
        wolfDecisions = Dictionary(
            uniqueKeysWithValues: ((try? await wolfTask) ?? []).map { ($0.holeNumber, $0.decision) }
        )

        // Guests scoped to this round in one fetch, keyed by guest id so
        // name(for:) can resolve either kind of participant uniformly.
        let guests = (try? await RoundService.shared.fetchGuests(roundId: round.id)) ?? []
        guestsById = Dictionary(uniqueKeysWithValues: guests.map { ($0.id, $0) })

        for participant in participants {
            guard let profileId = participant.profileId else { continue }
            if profilesById[profileId] == nil {
                profilesById[profileId] = try? await ProfileService.shared.fetchProfile(id: profileId)
            }
        }
    }

    private func listenForUpdates() async {
        for await _ in RoundService.shared.scoreUpdates(roundId: round.id) {
            scores = (try? await RoundService.shared.fetchScores(roundId: round.id)) ?? scores
            if let records = try? await RoundService.shared.fetchWolfDecisions(roundId: round.id) {
                wolfDecisions = Dictionary(uniqueKeysWithValues: records.map { ($0.holeNumber, $0.decision) })
            }
        }
    }
}

private struct ScoreStepperRow: View {
    let name: String
    @Binding var strokes: Int?
    /// Putts on this hole — display defaults to 2 until the stepper is
    /// touched (nothing is persisted until then, same as strokes defaulting
    /// to par). Groundwork for a future "More Details" round summary page;
    /// not surfaced anywhere yet beyond this entry row.
    @Binding var putts: Int?
    let par: Int
    var isEditable: Bool = true
    /// Round-level "Track # of Putts" setting (CreateRoundView / the
    /// creator's "..." menu mid-round) — hides the putts stepper entirely
    /// rather than just disabling it when off.
    var showPutts: Bool = true

    var body: some View {
        HStack {
            Text(name)
                .lineLimit(1)
            Spacer(minLength: 8)
            Stepper(
                value: Binding(
                    get: { strokes ?? par },
                    set: { strokes = $0 }
                ),
                in: 1...15
            ) {
                Text("\(strokes ?? par)")
                    .font(.title3.monospacedDigit())
                    .frame(minWidth: 26)
            }
            .disabled(!isEditable)
            .opacity(isEditable ? 1 : 0.4)
            .fixedSize()

            if showPutts {
                Stepper(
                    value: Binding(
                        get: { putts ?? 2 },
                        set: { putts = $0 }
                    ),
                    in: 0...10
                ) {
                    VStack(spacing: 0) {
                        Text("Putts")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        Text("\(putts ?? 2)")
                            .font(.subheadline.monospacedDigit())
                    }
                    .frame(minWidth: 34)
                }
                .disabled(!isEditable)
                .opacity(isEditable ? 1 : 0.4)
                .fixedSize()
            }
        }
    }
}
