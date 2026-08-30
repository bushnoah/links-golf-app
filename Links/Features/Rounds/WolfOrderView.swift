import SwiftUI

/// Lets the round's creator set (or randomize) the explicit Wolf tee order —
/// see 0015_round_participants_tee_order.sql. Opened from ScorecardView's
/// "..." menu, creator-only same as Delete/Mark Complete. Drag to reorder
/// manually, or tap Randomize to shuffle, then Save persists it and the
/// caller's onSave refreshes ScorecardView's participants.
struct WolfOrderView: View {
    let roundId: UUID
    let profilesById: [UUID: Profile]
    let guestsById: [UUID: RoundGuest]
    let onSave: () async -> Void

    @State private var ordered: [RoundParticipant]
    @State private var isSaving = false
    @State private var errorMessage: String?
    @Environment(\.dismiss) private var dismiss

    init(
        roundId: UUID,
        participants: [RoundParticipant],
        profilesById: [UUID: Profile],
        guestsById: [UUID: RoundGuest],
        onSave: @escaping () async -> Void
    ) {
        self.roundId = roundId
        self.profilesById = profilesById
        self.guestsById = guestsById
        self.onSave = onSave
        _ordered = State(initialValue: participants)
    }

    private func name(for participant: RoundParticipant) -> String {
        profilesById[participant.playerId]?.displayName
            ?? guestsById[participant.playerId]?.displayName
            ?? "Player"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { index, participant in
                        HStack {
                            Text("\(index + 1)")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 24, alignment: .leading)
                            Text(name(for: participant))
                        }
                    }
                    .onMove { indices, newOffset in
                        ordered.move(fromOffsets: indices, toOffset: newOffset)
                    }
                } footer: {
                    Text("This sets who's the Wolf on which hole — hole 1 starts with the first player here, then rotates down the list.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Wolf Order")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Save") {
                        Task { await save() }
                    }
                    .disabled(isSaving)
                }
                ToolbarItem(placement: .bottomBar) {
                    Button {
                        ordered.shuffle()
                    } label: {
                        Label("Randomize", systemImage: "shuffle")
                    }
                }
            }
            .alert("Something went wrong", isPresented: .constant(errorMessage != nil)) {
                Button("OK") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await RoundService.shared.setTeeOrder(orderedParticipantIds: ordered.map(\.id))
            await onSave()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
