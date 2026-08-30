import SwiftUI

struct CreateTripView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    let onCreated: (Trip) -> Void

    @State private var name = ""
    @State private var startDate = Date()
    @State private var endDate = Date().addingTimeInterval(60 * 60 * 24 * 2)
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("e.g. Myrtle Beach 2027", text: $name)
                }
                Section("Dates") {
                    DatePicker("Starts", selection: $startDate, displayedComponents: .date)
                    DatePicker("Ends", selection: $endDate, in: startDate..., displayedComponents: .date)
                }
                Section {
                    Text("Add your group and plan out each day's course once the trip is created — everyone who joins with the invite code sees the same itinerary and one combined leaderboard for the whole weekend.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("New Trip")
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

    private func create() async {
        guard let profileId = appState.currentProfile?.id else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let trip = try await TripService.shared.createTrip(
                name: name,
                ownerId: profileId,
                startDate: startDate,
                endDate: endDate
            )
            onCreated(trip)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
