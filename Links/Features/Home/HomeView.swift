import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var appState: AppState
    /// Holds every non-completed round (scheduled + in_progress) as fetched
    /// — activeRounds/scheduledRounds below just split it by status for
    /// display. Kept as one fetch so loadRounds() doesn't need a third
    /// network call.
    @State private var upcomingRounds: [Round] = []
    @State private var recentRounds: [Round] = []
    @State private var courseNamesById: [UUID: String] = [:]
    @State private var isLoading = true
    @State private var showingCreateRound = false
    @State private var roundPendingDeletion: Round?
    @State private var errorMessage: String?

    /// Rounds someone's actively out playing right now — shown first since
    /// they're the most actionable thing on this screen.
    private var activeRounds: [Round] {
        upcomingRounds.filter { $0.status == .inProgress }
    }

    private var scheduledRounds: [Round] {
        upcomingRounds.filter { $0.status == .scheduled }
    }

    /// Custom hero banner replacing the plain system nav title -- logo badge,
    /// rounded-design wordmark, tagline, and a short accent rule underneath.
    /// Sits as a borderless "row" at the top of the List (see the
    /// .listRow* modifiers) so it reads as a banner rather than a list item.
    private var homeHeader: some View {
        VStack(spacing: 6) {
            Image(systemName: "flag.fill")
                .font(.system(size: 26))
                .foregroundStyle(LinksTheme.accent)
                .frame(width: 56, height: 56)
                .background(LinksTheme.accent.opacity(0.12), in: Circle())

            Text("Links")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))

            Text("Your rounds, all in one place.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Capsule()
                .fill(LinksTheme.accent)
                .frame(width: 40, height: 3)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    var body: some View {
        NavigationStack {
            List {
                homeHeader
                if isLoading {
                    ProgressView()
                } else if upcomingRounds.isEmpty && recentRounds.isEmpty {
                    ContentUnavailableView(
                        "No rounds yet",
                        systemImage: "figure.golf",
                        description: Text("Set up a round and invite your friends to get started.")
                    )
                } else {
                    if !activeRounds.isEmpty {
                        Section("Active") {
                            roundRows(activeRounds)
                        }
                    }
                    if !scheduledRounds.isEmpty {
                        Section("Upcoming") {
                            roundRows(scheduledRounds)
                        }
                    }
                    if !recentRounds.isEmpty {
                        // Completed rounds otherwise vanish from the app the
                        // moment they're marked complete (upcomingRounds()
                        // deliberately excludes them) — this is the only way
                        // back in to see a past round's scorecard or its
                        // shareable summary (via ScorecardView's toolbar).
                        Section("Completed") {
                            roundRows(recentRounds, allowSwipeActions: false)
                        }
                    }
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Round.self) { round in
                ScorecardView(round: round)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingCreateRound = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                    .accessibilityIdentifier("newRoundButton")
                }
                ToolbarItem(placement: .topBarLeading) {
                    if let name = appState.currentProfile?.displayName {
                        Menu {
                            Button("Sign Out", role: .destructive) {
                                Task { await appState.signOut() }
                            }
                        } label: {
                            Label(name, systemImage: "person.circle")
                        }
                    }
                }
            }
            .sheet(isPresented: $showingCreateRound) {
                CreateRoundView()
            }
            .task(id: appState.currentProfile?.id) { await loadRounds() }
            .refreshable { await loadRounds() }
            .confirmationDialog(
                "Delete this round?",
                isPresented: Binding(
                    get: { roundPendingDeletion != nil },
                    set: { if !$0 { roundPendingDeletion = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Delete Round", role: .destructive) {
                    if let round = roundPendingDeletion {
                        Task { await delete(round) }
                    }
                }
                Button("Cancel", role: .cancel) { roundPendingDeletion = nil }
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
        }
    }

    /// Shared row-building for the Active/Upcoming/Completed sections —
    /// swipe actions (delete/complete) only make sense for a round that
    /// isn't already finished, so Completed opts out via allowSwipeActions.
    @ViewBuilder
    private func roundRows(_ rounds: [Round], allowSwipeActions: Bool = true) -> some View {
        ForEach(rounds) { round in
            NavigationLink(value: round) {
                RoundRow(round: round, courseName: courseNamesById[round.courseId])
            }
            // Only the creator can complete/delete a round — matches "The
            // creator can update round details" (0003) and "The creator can
            // delete their round" (0012) on the server, so this is just
            // keeping the swipe actions from offering something RLS would
            // reject anyway.
            .swipeActions(edge: .trailing) {
                if allowSwipeActions && round.createdBy == appState.currentProfile?.id {
                    Button(role: .destructive) {
                        roundPendingDeletion = round
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    Button {
                        Task { await markComplete(round) }
                    } label: {
                        Label("Complete", systemImage: "checkmark.circle")
                    }
                    .tint(.green)
                }
            }
        }
    }

    private func loadRounds() async {
        guard let profileId = appState.currentProfile?.id else { return }
        isLoading = true
        defer { isLoading = false }
        async let upcomingTask = RoundService.shared.upcomingRounds(for: profileId)
        async let recentTask = RoundService.shared.recentRounds(for: profileId)
        upcomingRounds = (try? await upcomingTask) ?? []
        recentRounds = (try? await recentTask) ?? []

        let courseIds = Set((upcomingRounds + recentRounds).map(\.courseId))
        courseNamesById = (try? await CourseService.shared.fetchCourseNames(ids: Array(courseIds))) ?? [:]
    }

    private func delete(_ round: Round) async {
        do {
            try await RoundService.shared.deleteRound(roundId: round.id)
            upcomingRounds.removeAll { $0.id == round.id }
        } catch {
            errorMessage = error.localizedDescription
        }
        roundPendingDeletion = nil
    }

    private func markComplete(_ round: Round) async {
        do {
            try await RoundService.shared.updateStatus(roundId: round.id, status: .completed)
            // Completed rounds drop out of "Active"/"Upcoming" (upcomingRounds()
            // only fetches scheduled/in_progress) — remove locally instead of
            // a full refetch so the row disappears immediately, and add it to
            // "Completed" so it's still reachable.
            upcomingRounds.removeAll { $0.id == round.id }
            recentRounds.insert(round, at: 0)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct RoundRow: View {
    let round: Round
    /// Looked up from HomeView's courseNamesById — nil only for the brief
    /// window before that batched fetch resolves, or if the course was
    /// somehow deleted out from under the round.
    let courseName: String?

    /// Small status glyph so a glance at the list (not just which section
    /// it's under) tells you what kind of round this is.
    private var statusGlyph: (symbol: String, color: Color) {
        switch round.status {
        case .inProgress: return ("flag.circle.fill", LinksTheme.accent)
        case .scheduled: return ("calendar.circle.fill", LinksTheme.fairway)
        case .completed: return ("checkmark.circle.fill", .secondary)
        case .canceled: return ("xmark.circle.fill", .secondary)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: statusGlyph.symbol)
                    .foregroundStyle(statusGlyph.color)
                    .font(.subheadline)
                Text(courseName ?? "Round")
                    .font(.headline)
            }
            Text(round.teeTime.formatted(date: .abbreviated, time: .shortened))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(round.gameFormats, id: \.self) { format in
                    if let f = GameFormat(rawValue: format) {
                        Text(f.label)
                            .font(.caption)
                            .foregroundStyle(LinksTheme.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(LinksTheme.accent.opacity(0.15), in: Capsule())
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}
