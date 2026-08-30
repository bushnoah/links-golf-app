import SwiftUI

/// Turns one planned day of a trip's itinerary into an actual, scoreable
/// Round. Deliberately not a reuse of CreateRoundView: the invite list here
/// is the trip's own roster (auto-confirmed, no per-day accept needed — see
/// RoundService.createRound's autoConfirmInvitees), not a fresh friend pick
/// every time, and guests come from the trip's own reusable roster
/// (TripGuest) rather than being typed fresh per round.
struct CreateTripRoundView: View {
    @Environment(\.dismiss) private var dismiss
    let trip: Trip
    let tripCourse: TripCourse
    let course: Course
    let onCreated: (Round) -> Void

    @State private var teeTime: Date
    @State private var selectedFormats: Set<GameFormat> = [.strokePlay]
    @State private var applyHandicaps = true
    @State private var trackPutts = true
    @State private var members: [Profile] = []
    @State private var excludedMemberIds: Set<UUID> = []
    @State private var tripGuests: [TripGuest] = []
    @State private var includedGuestIds: Set<UUID> = []
    @State private var newGuestName = ""
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(trip: Trip, tripCourse: TripCourse, course: Course, onCreated: @escaping (Round) -> Void) {
        self.trip = trip
        self.tripCourse = tripCourse
        self.course = course
        self.onCreated = onCreated
        _teeTime = State(initialValue: Self.defaultTeeTime(for: tripCourse.playDate))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Course") {
                    Text(course.name)
                    Text("\(tripCourse.holesToPlay) holes planned")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("When") {
                    DatePicker("Tee time", selection: $teeTime)
                        .datePickerStyle(.compact)
                }

                gameFormatSection

                Section {
                    Toggle("Factor in handicaps", isOn: $applyHandicaps)
                    Toggle("Track # of Putts", isOn: $trackPutts)
                }

                if isLoading {
                    Section { ProgressView() }
                } else {
                    Section("Playing today") {
                        if members.isEmpty {
                            Text("Just you so far — add the group from the trip roster first.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(members) { member in
                            Button {
                                toggleMember(member.id)
                            } label: {
                                HStack {
                                    Text(member.displayName)
                                    Spacer()
                                    if !excludedMemberIds.contains(member.id) {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    }

                    Section("Guests") {
                        if !tripGuests.isEmpty {
                            ForEach(tripGuests) { guest in
                                Button {
                                    toggleGuest(guest.id)
                                } label: {
                                    HStack {
                                        Text(guest.displayName)
                                        Spacer()
                                        if includedGuestIds.contains(guest.id) {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                                .foregroundStyle(.primary)
                            }
                        }
                        HStack {
                            TextField("Add a new guest", text: $newGuestName)
                            Button("Add") { Task { await addNewGuest() } }
                                .disabled(newGuestName.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        if !includedGuestIds.isEmpty {
                            Text("You'll enter scores for guests — they don't have accounts to enter their own.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Start This Round")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Create") { Task { await create() } }
                            .disabled(selectedFormats.isEmpty)
                    }
                }
            }
            .task { await loadRoster() }
        }
    }

    @ViewBuilder
    private var gameFormatSection: some View {
        Section("Game format(s)") {
            ForEach(GameFormat.allCases) { format in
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
        }
    }

    private func toggleMember(_ id: UUID) {
        if excludedMemberIds.contains(id) { excludedMemberIds.remove(id) } else { excludedMemberIds.insert(id) }
    }

    private func toggleGuest(_ id: UUID) {
        if includedGuestIds.contains(id) { includedGuestIds.remove(id) } else { includedGuestIds.insert(id) }
    }

    private func loadRoster() async {
        isLoading = true
        defer { isLoading = false }
        let memberRows = (try? await TripService.shared.fetchMembers(tripId: trip.id)) ?? []
        let profilesById = (try? await ProfileService.shared.fetchProfiles(ids: memberRows.map(\.profileId))) ?? [:]
        members = memberRows.compactMap { profilesById[$0.profileId] }
        tripGuests = (try? await TripService.shared.fetchGuests(tripId: trip.id)) ?? []
    }

    private func addNewGuest() async {
        let trimmed = newGuestName.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let profileId = await AuthService.shared.currentUserId else { return }
        newGuestName = ""
        if let guest = try? await TripService.shared.addGuest(tripId: trip.id, displayName: trimmed, addedBy: profileId) {
            tripGuests.append(guest)
            includedGuestIds.insert(guest.id)
        }
    }

    private func create() async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            guard let profileId = await AuthService.shared.currentUserId else {
                errorMessage = "Your session isn't ready yet — wait a moment and try again."
                return
            }
            let inviteeIds = members.map(\.id).filter { $0 != profileId && !excludedMemberIds.contains($0) }
            let guestNames = tripGuests.filter { includedGuestIds.contains($0.id) }.map(\.displayName)
            // Snapshots every trip member's current handicapIndex into this
            // round's course_handicap, same as CreateRoundView does from its
            // friends list — `members` already includes the creator since
            // loadRoster() pulls every trip_members row, no separate merge
            // needed.
            let profilesById = Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0) })

            let round = try await RoundService.shared.createRound(
                course: course,
                leagueId: nil,
                tripId: trip.id,
                createdBy: profileId,
                teeTime: teeTime,
                gameFormats: Array(selectedFormats),
                inviteeIds: inviteeIds,
                guestNames: guestNames,
                isSingleScorekeeper: !guestNames.isEmpty,
                profilesById: profilesById,
                applyHandicaps: applyHandicaps,
                trackPutts: trackPutts,
                autoConfirmInvitees: true
            )
            onCreated(round)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static func defaultTeeTime(for playDate: Date) -> Date {
        var components = Calendar.current.dateComponents([.year, .month, .day], from: playDate)
        components.hour = 8
        return Calendar.current.date(from: components) ?? playDate
    }
}
