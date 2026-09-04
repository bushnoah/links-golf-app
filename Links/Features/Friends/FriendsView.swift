import SwiftUI

struct FriendsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var friends: [FriendListItem] = []
    @State private var pendingRequests: [Friendship] = []
    @State private var requesterProfiles: [UUID: Profile] = [:]
    @State private var searchQuery = ""
    @State private var searchResults: [Profile] = []
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            List {
                if !pendingRequests.isEmpty {
                    Section("Requests") {
                        ForEach(pendingRequests) { request in
                            HStack {
                                Text(requesterProfiles[request.requesterId]?.displayName ?? "Someone")
                                Spacer()
                                Button("Accept") { Task { await respond(request, accept: true) } }
                                    .buttonStyle(.borderedProminent)
                                Button("Decline") { Task { await respond(request, accept: false) } }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                }

                Section("Friends") {
                    if isLoading {
                        ProgressView()
                    } else if friends.isEmpty {
                        Text("No friends yet — search below to add some.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(friends) { item in
                            Text(item.profile.displayName)
                        }
                    }
                }

                Section("Add friends") {
                    TextField("Search by username", text: $searchQuery)
                        .autocapitalization(.none)
                        .onChange(of: searchQuery) { _, newValue in
                            Task { await search(newValue) }
                        }
                    ForEach(searchResults) { profile in
                        HStack {
                            Text(profile.displayName)
                            Spacer()
                            Button("Add") { Task { await sendRequest(to: profile.id) } }
                        }
                    }
                }
            }
            .navigationTitle("Friends")
            .task(id: appState.currentProfile?.id) { await loadAll() }
            .refreshable { await loadAll() }
        }
    }

    private func loadAll() async {
        guard let profileId = appState.currentProfile?.id else { return }
        isLoading = true
        defer { isLoading = false }
        friends = (try? await FriendService.shared.fetchFriends(for: profileId)) ?? []
        pendingRequests = (try? await FriendService.shared.fetchPendingRequests(for: profileId)) ?? []
        for request in pendingRequests where requesterProfiles[request.requesterId] == nil {
            requesterProfiles[request.requesterId] = try? await ProfileService.shared.fetchProfile(id: request.requesterId)
        }
    }

    private func search(_ query: String) async {
        guard query.count >= 2 else { searchResults = []; return }
        searchResults = (try? await ProfileService.shared.searchProfiles(matching: query)) ?? []
    }

    private func sendRequest(to profileId: UUID) async {
        // Read live from the session, not the cached appState.currentProfile
        // — must exactly match auth.uid() or the RLS check on `requester_id`
        // fails. (See CreateRoundView.)
        guard let myId = await AuthService.shared.currentUserId else { return }
        try? await FriendService.shared.sendRequest(from: myId, to: profileId)
        searchResults.removeAll { $0.id == profileId }
    }

    private func respond(_ request: Friendship, accept: Bool) async {
        try? await FriendService.shared.respond(to: request.id, accept: accept)
        await loadAll()
    }
}
