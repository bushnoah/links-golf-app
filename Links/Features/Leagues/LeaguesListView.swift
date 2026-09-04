import SwiftUI

/// Which of two kinds of group scoring is showing: an ongoing League, or a
/// short Trip. Trips are their own model/service (see TripService's doc
/// comment on why the leaderboard math can't be shared with
/// league_standings) but share this screen's real estate rather than
/// getting a whole extra tab, since day-to-day both are just "a group I'm
/// tracking scores with."
private enum GroupsSegment: Hashable {
    case leagues, trips
}

struct LeaguesListView: View {
    @EnvironmentObject private var appState: AppState
    @State private var segment: GroupsSegment = .leagues
    @State private var leagues: [League] = []
    @State private var isLoading = true
    @State private var showingCreate = false
    @State private var showingJoin = false

    var body: some View {
        NavigationStack {
            Group {
                switch segment {
                case .leagues: leaguesList
                case .trips: TripsListView()
                }
            }
            .navigationTitle(segment == .leagues ? "Leagues" : "Trips")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("View", selection: $segment) {
                        Text("Leagues").tag(GroupsSegment.leagues)
                        Text("Trips").tag(GroupsSegment.trips)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }
            }
        }
    }

    private var leaguesList: some View {
        List {
            if isLoading {
                ProgressView()
            } else if leagues.isEmpty {
                ContentUnavailableView(
                    "No leagues yet",
                    systemImage: "trophy",
                    description: Text("Start a league with your regular group, or join one with an invite code.")
                )
            } else {
                ForEach(leagues) { league in
                    NavigationLink(value: league) {
                        VStack(alignment: .leading) {
                            Text(league.name).font(.headline)
                            Text(league.pointsFormat.label).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationDestination(for: League.self) { league in
            LeagueDetailView(league: league)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Create League", systemImage: "plus") { showingCreate = true }
                    Button("Join with Code", systemImage: "person.badge.plus") { showingJoin = true }
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
                .accessibilityIdentifier("leaguesMenuButton")
            }
        }
        .sheet(isPresented: $showingCreate) {
            CreateLeagueView(onCreated: { league in leagues.append(league) })
        }
        .sheet(isPresented: $showingJoin) {
            JoinLeagueView(onJoined: { league in leagues.append(league) })
        }
        .task(id: appState.currentProfile?.id) { await loadLeagues() }
        .refreshable { await loadLeagues() }
    }

    private func loadLeagues() async {
        guard let profileId = appState.currentProfile?.id else { return }
        isLoading = true
        defer { isLoading = false }
        leagues = (try? await LeagueService.shared.fetchLeagues(for: profileId)) ?? []
    }
}

private struct JoinLeagueView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    let onJoined: (League) -> Void

    @State private var code = ""
    @State private var errorMessage: String?
    @State private var isJoining = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Invite code", text: $code)
                    .autocapitalization(.allCharacters)
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
            .navigationTitle("Join League")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Join") { Task { await join() } }
                        .disabled(code.isEmpty || isJoining)
                }
            }
        }
    }

    private func join() async {
        // Read live from the session, not the cached appState.currentProfile
        // — must exactly match auth.uid() or the RLS check on `profile_id`
        // fails when inserting the league_members row. (See CreateRoundView.)
        guard let profileId = await AuthService.shared.currentUserId else { return }
        isJoining = true
        defer { isJoining = false }
        do {
            let league = try await LeagueService.shared.joinByInviteCode(code, profileId: profileId)
            onJoined(league)
            dismiss()
        } catch {
            errorMessage = "Couldn't find a league with that code."
        }
    }
}
