import SwiftUI

/// v1 stats: rolling scoring average, fairways/greens hit, and putts per
/// round, computed client-side from completed rounds. Trend charts, strokes-
/// gained, and course-by-course breakdowns are natural next additions once
/// there's real round history to look at.
struct StatsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var summary: StatsSummary?
    @State private var handicapMode: HandicapMode = .auto
    @State private var handicapIndex: Double?
    @State private var handicapCalculation: HandicapCalculation?
    @State private var handicapLoaded = false
    @State private var isLoading = true
    @State private var showingHandicapEditor = false

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView()
                } else if let summary, summary.roundsPlayed > 0 {
                    List {
                        Section {
                            HandicapIndexCard(
                                handicapIndex: handicapIndex,
                                handicapMode: handicapMode,
                                calculation: handicapCalculation,
                                isReady: handicapLoaded
                            ) {
                                showingHandicapEditor = true
                            }
                        }
                        Section("Last \(summary.roundsPlayed) rounds") {
                            StatRow(label: "Scoring average", value: String(format: "%.1f", summary.scoringAverage))
                            StatRow(label: "Fairways hit", value: summary.fairwayHitPercent.map { "\(Int($0 * 100))%" } ?? "—")
                            StatRow(label: "Greens in regulation", value: summary.girPercent.map { "\(Int($0 * 100))%" } ?? "—")
                            StatRow(label: "Putts per round", value: summary.puttsPerRound.map { String(format: "%.1f", $0) } ?? "—")
                        }
                    }
                } else {
                    ContentUnavailableView(
                        "No completed rounds yet",
                        systemImage: "chart.bar",
                        description: Text("Finish a round to start building your stats.")
                    )
                }
            }
            .navigationTitle("Stats")
            .task(id: appState.currentProfile?.id) { await load() }
            .refreshable { await load() }
            .sheet(isPresented: $showingHandicapEditor) {
                HandicapEditorView(initialMode: handicapMode, initialIndex: handicapIndex) {
                    showingHandicapEditor = false
                    Task { await load() }
                }
            }
        }
    }

    private func load() async {
        guard let profileId = appState.currentProfile?.id else { return }
        isLoading = true
        handicapLoaded = false
        defer { isLoading = false }
        async let summaryTask: StatsSummary? = try? await StatsService.shared.summary(for: profileId)
        async let profileTask: Profile? = try? await ProfileService.shared.fetchProfile(id: profileId)
        // No-ops in manual mode (see HandicapService's own guard) so this is
        // always safe to call regardless of which mode the profile is in.
        async let calcTask: HandicapCalculation?? = try? await HandicapService.shared.refreshAndSaveHandicapIndex(for: profileId)
        summary = await summaryTask
        let profile = await profileTask
        let calculation: HandicapCalculation? = (await calcTask).flatMap { $0 }
        handicapMode = profile?.handicapMode ?? .auto
        handicapCalculation = handicapMode == .auto ? calculation : nil
        handicapIndex = handicapMode == .auto ? calculation?.handicapIndex : profile?.handicapIndex
        if let profile {
            appState.currentProfile = profile
        }
        handicapLoaded = true
    }
}

/// Prominent card at the top of Stats showing the player's current WHS-style
/// Handicap Index (see HandicapService) in `.auto` mode, or their own
/// entered number in `.manual` mode -- plus a nudge toward the 3-round
/// minimum before an auto index can be calculated. `onEdit` opens
/// HandicapEditorView to switch modes or change the manual value.
private struct HandicapIndexCard: View {
    let handicapIndex: Double?
    let handicapMode: HandicapMode
    let calculation: HandicapCalculation?
    let isReady: Bool
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Handicap Index").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("Edit", action: onEdit).font(.caption)
            }
            if !isReady {
                ProgressView()
            } else if let handicapIndex {
                Text(formatted(handicapIndex))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .monospacedDigit()
                if handicapMode == .manual {
                    Text("Entered manually")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let calculation {
                    Text("Best \(calculation.differentialsUsed) of your last \(calculation.differentialsAvailable) rated rounds")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("—")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                Text("Finish 3 full rounds at a rated course to establish your index, or enter one manually.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    /// Handicap Index display convention: a "plus" (better than scratch)
    /// index shows as e.g. "+2.4" rather than "-2.4".
    private func formatted(_ index: Double) -> String {
        index < 0 ? "+" + String(format: "%.1f", -index) : String(format: "%.1f", index)
    }
}

/// Lets a player switch between `.auto` and `.manual` Handicap Index modes,
/// or change their manual number, any time after sign-up (which only offers
/// this choice once). Opened from HandicapIndexCard's "Edit" button.
private struct HandicapEditorView: View {
    let initialMode: HandicapMode
    let initialIndex: Double?
    let onFinish: () -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var mode: HandicapMode
    @State private var manualText: String
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(initialMode: HandicapMode, initialIndex: Double?, onFinish: @escaping () -> Void) {
        self.initialMode = initialMode
        self.initialIndex = initialIndex
        self.onFinish = onFinish
        _mode = State(initialValue: initialMode)
        _manualText = State(initialValue: initialIndex.map { String(format: "%.1f", $0) } ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Handicap Index", selection: $mode) {
                        Text("Auto-calculate").tag(HandicapMode.auto)
                        Text("Enter manually").tag(HandicapMode.manual)
                    }
                    .pickerStyle(.segmented)
                    if mode == .manual {
                        TextField("Your Handicap Index", text: $manualText)
                            .keyboardType(.decimalPad)
                    }
                } footer: {
                    Text(
                        mode == .auto
                            ? "Recalculated from your completed rounds — stays at 0 (scratch) until you've finished 3 full 18-hole rounds at a rated course."
                            : "Stays exactly what you enter until you change it or switch back to auto-calculate."
                    )
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Handicap Index")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await save() } }
                            .disabled(mode == .manual && Double(manualText) == nil)
                    }
                }
            }
        }
    }

    private func save() async {
        guard let profileId = appState.currentProfile?.id else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            switch mode {
            case .auto:
                try await ProfileService.shared.switchToAutoHandicap(profileId: profileId)
            case .manual:
                guard let value = Double(manualText) else { return }
                try await ProfileService.shared.setManualHandicapIndex(profileId: profileId, index: value)
            }
            onFinish()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct StatRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Text(value).font(.headline.monospacedDigit())
        }
    }
}
