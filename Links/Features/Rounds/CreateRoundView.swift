import SwiftUI

struct CreateRoundView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState

    @State private var courseQuery = ""
    @State private var courseResults: [CourseSearchResult] = []
    @State private var selectedCourse: Course?
    @State private var isImportingCourse = false
    @State private var teeTime = Date().addingTimeInterval(3600)
    @State private var selectedFormats: Set<GameFormat> = [.strokePlay]
    @State private var applyHandicaps = true
    @State private var trackPutts = true
    @State private var isSingleScorekeeper = false
    @State private var friends: [FriendListItem] = []
    @State private var selectedFriendIds: Set<UUID> = []
    /// Guest players to add once the round exists — no accounts, so there's
    /// nothing to select, just names collected up front. Only meaningful
    /// (and only shown) when isSingleScorekeeper is on: a guest has no
    /// account to enter their own scores under, so someone has to be
    /// scoring for the group for a guest to make sense at all. See
    /// 0010_round_guests.sql.
    @State private var guestNames: [String] = []
    @State private var newGuestName = ""
    @State private var attachToLeague: League?
    @State private var myLeagues: [League] = []
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Course") {
                    TextField("Search courses", text: $courseQuery)
                        .onChange(of: courseQuery) { _, newValue in
                            Task { await searchCourses(newValue) }
                        }
                    if let selectedCourse {
                        Label(selectedCourse.name, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else if isImportingCourse {
                        HStack {
                            ProgressView()
                            Text("Fetching course details…")
                        }
                    }
                    ForEach(courseResults) { result in
                        Button {
                            Task { await select(result) }
                        } label: {
                            VStack(alignment: .leading) {
                                HStack {
                                    Text(result.name)
                                    if case .remote = result {
                                        Spacer()
                                        Image(systemName: "icloud.and.arrow.down")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                if let subtitle = result.subtitle {
                                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(isImportingCourse)
                    }
                }

                Section("When") {
                    DatePicker("Tee time", selection: $teeTime)
                        .datePickerStyle(.compact)
                }

                gameFormatSection

                Section {
                    Toggle("Factor in handicaps", isOn: $applyHandicaps)
                    Text(
                        applyHandicaps
                            ? "Net scores apply for everyone with a handicap index. Off by default for anyone without one — they'll simply play scratch."
                            : "Gross scores only — no handicap strokes applied for anyone, even players with an established index."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Section {
                    Toggle("Track # of Putts", isOn: $trackPutts)
                    Text("Adds a putts stepper next to strokes on each hole. Can be turned on or off later from the round menu.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Toggle("I'll keep score for the group", isOn: $isSingleScorekeeper)
                    Text("Only you will enter scores — other participants' steppers will be view-only. Off by default: everyone enters their own scores.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if isSingleScorekeeper {
                    guestPlayersSection
                }

                if !myLeagues.isEmpty {
                    Section("Attach to a league (optional)") {
                        Picker("League", selection: $attachToLeague) {
                            Text("None").tag(League?.none)
                            ForEach(myLeagues) { league in
                                Text(league.name).tag(League?.some(league))
                            }
                        }
                    }
                }

                Section("Invite friends") {
                    if friends.isEmpty {
                        Text("No friends yet — add some from the Friends tab.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(friends) { friend in
                        Button {
                            toggle(friend.profile.id)
                        } label: {
                            HStack {
                                Text(friend.profile.displayName)
                                Spacer()
                                if selectedFriendIds.contains(friend.profile.id) {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                }

                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("New Round")
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Create") { Task { await createRound() } }
                            .disabled(selectedCourse == nil || selectedFormats.isEmpty)
                    }
                }
            }
            .task(id: appState.currentProfile?.id) { await loadInitialData() }
        }
    }

    // Only reachable while isSingleScorekeeper is on — see guestNames' doc
    // comment for why guests don't make sense otherwise.
    private var guestPlayersSection: some View {
        Section("Guest players") {
            Text("Named players without a Links account — you'll enter scores on their behalf.")
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(guestNames, id: \.self) { name in
                HStack {
                    Text(name)
                    Spacer()
                    Button(role: .destructive) {
                        guestNames.removeAll { $0 == name }
                    } label: {
                        Image(systemName: "minus.circle.fill")
                    }
                    .buttonStyle(.borderless)
                }
            }
            HStack {
                TextField("Guest name", text: $newGuestName)
                Button("Add") { addGuest() }
                    .disabled(newGuestName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func addGuest() {
        let trimmed = newGuestName.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        guestNames.append(trimmed)
        newGuestName = ""
    }

    // Pulled out of `body` as its own Section: folding the Wolf player-count
    // hint (and its color ternary) directly into the main Form was enough
    // extra branching to blow past SwiftUI's body type-checker budget
    // ("unable to type-check this expression in reasonable time").
    @ViewBuilder
    private var gameFormatSection: some View {
        Section("Game format(s)") {
            ForEach(GameFormat.allCases) { format in
                formatToggleRow(format)
            }
            if selectedFormats.contains(.wolf) {
                wolfPlayerCountHint
            }
        }
    }

    private func formatToggleRow(_ format: GameFormat) -> some View {
        Toggle(isOn: Binding(
            get: { selectedFormats.contains(format) },
            set: { isOn in
                if isOn { selectedFormats.insert(format) } else { selectedFormats.remove(format) }
            }
        )) {
            VStack(alignment: .leading) {
                Text(format.label)
                Text(format.summary).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var wolfPlayerCountHint: some View {
        // Guests only ever exist under single-scorekeeper rounds (see
        // guestNames' doc comment), so only count them toward the total
        // while that toggle is actually on — otherwise guestNames could be
        // stale state left over from a toggle the user has since turned off.
        let guestCount = isSingleScorekeeper ? guestNames.count : 0
        let total = selectedFriendIds.count + guestCount + 1
        let color: Color = GameFormat.wolf.validPlayerCounts.contains(total) ? .secondary : .orange
        let invitedDescription = guestCount == 0
            ? "\(selectedFriendIds.count) invitee(s)"
            : "\(selectedFriendIds.count) invitee(s) + \(guestCount) guest(s)"
        return Text("Wolf needs 3 or 4 players in the round (you + 2 or 3 others). Currently \(invitedDescription) — you'll need \(total) total to confirm.")
            .font(.caption)
            .foregroundStyle(color)
    }

    private func toggle(_ id: UUID) {
        if selectedFriendIds.contains(id) { selectedFriendIds.remove(id) } else { selectedFriendIds.insert(id) }
    }

    private func loadInitialData() async {
        guard let profileId = appState.currentProfile?.id else { return }
        friends = (try? await FriendService.shared.fetchFriends(for: profileId)) ?? []
        myLeagues = (try? await LeagueService.shared.fetchLeagues(for: profileId)) ?? []
    }

    private func searchCourses(_ query: String) async {
        guard query.count >= 2 else { courseResults = []; return }
        courseResults = (try? await CourseService.shared.searchCourses(matching: query)) ?? []
    }

    private func select(_ result: CourseSearchResult) async {
        switch result {
        case .local(let course):
            selectedCourse = course
            courseResults = []
            courseQuery = course.name
        case .remote(let candidate):
            courseResults = []
            courseQuery = candidate.name
            isImportingCourse = true
            errorMessage = nil
            defer { isImportingCourse = false }
            do {
                selectedCourse = try await CourseService.shared.importCourse(externalId: candidate.externalId)
            } catch {
                errorMessage = "Couldn't fetch that course's details — try again."
            }
        }
    }

    private func createRound() async {
        guard let course = selectedCourse else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            // Read the user id live from the current session rather than the
            // cached appState.currentProfile — this must exactly match what
            // auth.uid() resolves to server-side, or the insert's row-level
            // security check on `created_by` fails.
            guard let profileId = await AuthService.shared.currentUserId else {
                errorMessage = "Your session isn't ready yet — wait a moment and try again."
                return
            }
            // Snapshot every invitee's (plus the creator's own) current
            // Profile so createRound can compute each one's course_handicap
            // up front -- friends already came with full Profile objects
            // from loadInitialData(), no extra fetch needed.
            var profilesById = Dictionary(uniqueKeysWithValues: friends.map { ($0.profile.id, $0.profile) })
            if let me = appState.currentProfile {
                profilesById[me.id] = me
            }
            _ = try await RoundService.shared.createRound(
                course: course,
                leagueId: attachToLeague?.id,
                createdBy: profileId,
                teeTime: teeTime,
                gameFormats: Array(selectedFormats),
                inviteeIds: Array(selectedFriendIds),
                guestNames: isSingleScorekeeper ? guestNames : [],
                isSingleScorekeeper: isSingleScorekeeper,
                profilesById: profilesById,
                applyHandicaps: applyHandicaps,
                trackPutts: trackPutts
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
