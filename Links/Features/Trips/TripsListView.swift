import SwiftUI

struct TripsListView: View {
    @EnvironmentObject private var appState: AppState
    @State private var trips: [Trip] = []
    @State private var isLoading = true
    @State private var showingCreate = false
    @State private var showingJoin = false

    var body: some View {
        List {
            if isLoading {
                ProgressView()
            } else if trips.isEmpty {
                ContentUnavailableView(
                    "No trips yet",
                    systemImage: "airplane",
                    description: Text("Plan a golf trip with your group, or join one with an invite code.")
                )
            } else {
                ForEach(trips) { trip in
                    NavigationLink(value: trip) {
                        VStack(alignment: .leading) {
                            Text(trip.name).font(.headline)
                            Text("\(trip.startDate.formatted(date: .abbreviated, time: .omitted)) – \(trip.endDate.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationDestination(for: Trip.self) { trip in
            TripDetailView(trip: trip)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Plan a Trip", systemImage: "plus") { showingCreate = true }
                    Button("Join with Code", systemImage: "person.badge.plus") { showingJoin = true }
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
                .accessibilityIdentifier("tripsMenuButton")
            }
        }
        .sheet(isPresented: $showingCreate) {
            CreateTripView(onCreated: { trip in trips.append(trip) })
        }
        .sheet(isPresented: $showingJoin) {
            JoinTripView(onJoined: { trip in trips.append(trip) })
        }
        .task(id: appState.currentProfile?.id) { await loadTrips() }
        .refreshable { await loadTrips() }
    }

    private func loadTrips() async {
        guard let profileId = appState.currentProfile?.id else { return }
        isLoading = true
        defer { isLoading = false }
        trips = (try? await TripService.shared.fetchTrips(for: profileId)) ?? []
    }
}

private struct JoinTripView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    let onJoined: (Trip) -> Void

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
            .navigationTitle("Join Trip")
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
        guard let profileId = appState.currentProfile?.id else { return }
        isJoining = true
        defer { isJoining = false }
        do {
            let trip = try await TripService.shared.joinByInviteCode(code, profileId: profileId)
            onJoined(trip)
            dismiss()
        } catch {
            errorMessage = "Couldn't find a trip with that code."
        }
    }
}
