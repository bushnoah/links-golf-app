import SwiftUI

struct LeagueDetailView: View {
    let league: League
    @State private var standings: [LeagueStanding] = []
    @State private var isLoading = true

    var body: some View {
        List {
            Section {
                HStack {
                    Label("Invite code", systemImage: "qrcode")
                    Spacer()
                    Text(league.inviteCode)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                }
                Text(league.pointsFormat.label)
                    .foregroundStyle(.secondary)
            }

            Section("Standings") {
                if isLoading {
                    ProgressView()
                } else if standings.isEmpty {
                    Text("No completed rounds yet this season.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(standings) { standing in
                        HStack {
                            Text("\(standing.rank)")
                                .font(.headline)
                                .frame(width: 28)
                                .foregroundStyle(standing.rank == 1 ? .yellow : .secondary)
                            VStack(alignment: .leading) {
                                Text(standing.displayName)
                                Text("\(standing.roundsPlayed) round\(standing.roundsPlayed == 1 ? "" : "s")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(standing.totalPoints.formatted())
                                .font(.headline.monospacedDigit())
                        }
                    }
                }
            }
        }
        .navigationTitle(league.name)
        .task { await loadStandings() }
        .refreshable { await loadStandings() }
    }

    private func loadStandings() async {
        isLoading = true
        defer { isLoading = false }
        standings = (try? await LeagueService.shared.fetchStandings(leagueId: league.id)) ?? []
    }
}
