import SwiftUI

/// Pairs a planned itinerary day with the resolved Course object needed to
/// start a round from it — CreateTripRoundView wants the full Course
/// (par/rating/slope), not just the id stored on TripCourse.
private struct RoundCreationContext: Identifiable {
    let tripCourse: TripCourse
    let course: Course
    var id: UUID { tripCourse.id }
}

struct TripDetailView: View {
    let trip: Trip
    @State private var itinerary: [TripCourse] = []
    @State private var courseNames: [UUID: String] = [:]
    @State private var rounds: [Round] = []
    @State private var standings: [TripStanding] = []
    @State private var isLoadingStandings = true
    @State private var showingAddCourse = false
    @State private var roundCreationContext: RoundCreationContext?

    var body: some View {
        List {
            Section {
                HStack {
                    Label("Invite code", systemImage: "qrcode")
                    Spacer()
                    Text(trip.inviteCode)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                }
                Text("\(trip.startDate.formatted(date: .abbreviated, time: .omitted)) – \(trip.endDate.formatted(date: .abbreviated, time: .omitted))")
                    .foregroundStyle(.secondary)
            }

            Section("Itinerary") {
                if itinerary.isEmpty {
                    Text("No courses planned yet — add each day you'll play.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(itinerary) { day in
                        itineraryRow(day)
                    }
                    .onDelete(perform: removeDays)
                }
                Button {
                    showingAddCourse = true
                } label: {
                    Label("Add a Day", systemImage: "plus")
                }
            }

            Section("Rounds") {
                if rounds.isEmpty {
                    Text("No rounds started yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(rounds) { round in
                        NavigationLink(value: round) {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(courseNames[round.courseId] ?? "Round")
                                    Text(round.teeTime.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                statusBadge(round.status)
                            }
                        }
                    }
                }
            }

            Section("Leaderboard") {
                if isLoadingStandings {
                    ProgressView()
                } else if standings.isEmpty {
                    Text("No completed rounds yet — the leaderboard fills in as each round wraps up.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(standings) { standing in
                        standingRow(standing)
                    }
                }
            }
        }
        .navigationTitle(trip.name)
        .navigationDestination(for: Round.self) { round in
            ScorecardView(round: round)
        }
        .sheet(isPresented: $showingAddCourse) {
            AddTripCourseView(trip: trip, nextOrderIndex: itinerary.count) { day in
                itinerary.append(day)
                Task { await loadCourseName(for: day.courseId) }
            }
        }
        .sheet(item: $roundCreationContext) { context in
            CreateTripRoundView(trip: trip, tripCourse: context.tripCourse, course: context.course) { round in
                rounds.append(round)
                Task { await loadStandings() }
            }
        }
        .task { await loadAll() }
        .refreshable { await loadAll() }
    }

    private func itineraryRow(_ day: TripCourse) -> some View {
        Button {
            Task { await startRound(for: day) }
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(courseNames[day.courseId] ?? "Loading…")
                    Text("\(day.playDate.formatted(date: .abbreviated, time: .omitted)) · \(day.holesToPlay) holes")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .foregroundStyle(.primary)
    }

    private func standingRow(_ standing: TripStanding) -> some View {
        HStack {
            Text("\(standing.rank)")
                .font(.headline)
                .frame(width: 28)
                .foregroundStyle(standing.rank == 1 ? .yellow : .secondary)
            VStack(alignment: .leading) {
                HStack(spacing: 4) {
                    Text(standing.displayName)
                    if standing.isGuest {
                        Text("Guest").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Text("\(standing.gamesPlayed) game\(standing.gamesPlayed == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(standing.totalPoints)")
                .font(.headline.monospacedDigit())
        }
    }

    private func statusBadge(_ status: RoundStatus) -> some View {
        let (label, color): (String, Color) = {
            switch status {
            case .scheduled: return ("Scheduled", .secondary)
            case .inProgress: return ("In Progress", LinksTheme.accent)
            case .completed: return ("Completed", LinksTheme.fairway)
            case .canceled: return ("Canceled", .secondary)
            }
        }()
        return Text(label)
            .font(.caption.bold())
            .foregroundStyle(color)
    }

    private func startRound(for day: TripCourse) async {
        guard let course = try? await CourseService.shared.fetchCourse(id: day.courseId) else { return }
        roundCreationContext = RoundCreationContext(tripCourse: day, course: course)
    }

    private func removeDays(at offsets: IndexSet) {
        let toRemove = offsets.map { itinerary[$0] }
        itinerary.remove(atOffsets: offsets)
        for day in toRemove {
            Task { try? await TripService.shared.removeCourse(tripCourseId: day.id) }
        }
    }

    private func loadAll() async {
        async let itineraryTask = TripService.shared.fetchItinerary(tripId: trip.id)
        async let roundsTask = RoundService.shared.fetchRounds(tripId: trip.id)

        itinerary = (try? await itineraryTask) ?? []
        rounds = (try? await roundsTask) ?? []

        let courseIds = Set(itinerary.map(\.courseId)).union(rounds.map(\.courseId))
        courseNames = (try? await CourseService.shared.fetchCourseNames(ids: Array(courseIds))) ?? [:]

        await loadStandings()
    }

    private func loadCourseName(for courseId: UUID) async {
        guard courseNames[courseId] == nil else { return }
        let names = (try? await CourseService.shared.fetchCourseNames(ids: [courseId])) ?? [:]
        if let name = names[courseId] { courseNames[courseId] = name }
    }

    private func loadStandings() async {
        isLoadingStandings = true
        defer { isLoadingStandings = false }
        standings = (try? await TripService.shared.computeLeaderboard(trip: trip)) ?? []
    }
}
