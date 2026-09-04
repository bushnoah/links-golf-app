import SwiftUI

struct CreateLeagueView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    let onCreated: (League) -> Void

    @State private var name = ""
    @State private var pointsFormat: LeaguePointsFormat = .strokePlayPoints
    @State private var isPrivate = true
    @State private var seasonStart = Date()
    @State private var hasEndDate = false
    @State private var seasonEnd = Date().addingTimeInterval(60 * 60 * 24 * 90)
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("e.g. Saturday Skins Crew", text: $name)
                }
                Section("Scoring") {
                    Picker("Format", selection: $pointsFormat) {
                        ForEach(LeaguePointsFormat.allCases, id: \.self) { format in
                            Text(format.label).tag(format)
                        }
                    }
                    Text(scoringExplanation).font(.caption).foregroundStyle(.secondary)
                }
                Section("Season") {
                    DatePicker("Starts", selection: $seasonStart, displayedComponents: .date)
                    Toggle("Set an end date", isOn: $hasEndDate)
                    if hasEndDate {
                        DatePicker("Ends", selection: $seasonEnd, displayedComponents: .date)
                    }
                }
                Section {
                    Toggle("Private (invite-only)", isOn: $isPrivate)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("New League")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Create") { Task { await create() } }
                            .disabled(name.isEmpty)
                    }
                }
            }
        }
    }

    private var scoringExplanation: String {
        switch pointsFormat {
        case .strokePlayPoints:
            return "Every completed round awards points based on where each player finished that round; season total decides the standings."
        case .matchPlay:
            return "Head-to-head results across the season; best for a smaller group that plays each other directly."
        case .aggregateStrokes:
            return "Simplest option — lowest total strokes across every round in the season wins."
        }
    }

    private func create() async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            // Read the user id live from the current session rather than the
            // cached appState.currentProfile — this must exactly match what
            // auth.uid() resolves to server-side, or the insert's row-level
            // security check on `owner_id` fails. (See CreateRoundView.)
            guard let profileId = await AuthService.shared.currentUserId else {
                errorMessage = "Your session isn't ready yet — wait a moment and try again."
                return
            }
            let league = try await LeagueService.shared.createLeague(
                name: name,
                ownerId: profileId,
                pointsFormat: pointsFormat,
                isPrivate: isPrivate,
                seasonStart: seasonStart,
                seasonEnd: hasEndDate ? seasonEnd : nil
            )
            onCreated(league)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
