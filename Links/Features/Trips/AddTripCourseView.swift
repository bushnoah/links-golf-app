import SwiftUI

/// Adds one planned day to a trip's itinerary — search/import a course
/// (same picker CreateRoundView uses), pick the date, pick 9 or 18 holes.
struct AddTripCourseView: View {
    @Environment(\.dismiss) private var dismiss
    let trip: Trip
    let nextOrderIndex: Int
    let onAdded: (TripCourse) -> Void

    @State private var courseQuery = ""
    @State private var courseResults: [CourseSearchResult] = []
    @State private var selectedCourse: Course?
    @State private var isImportingCourse = false
    @State private var playDate = Date()
    @State private var holesToPlay = 18
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Course") {
                    TextField("Search courses", text: $courseQuery)
                        .onChange(of: courseQuery) { _, newValue in
                            Task { await searchCourses(newValue) }
                        }
                    if let selectedCourse {
                        Label(selectedCourse.name, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else if isImportingCourse {
                        HStack {
                            ProgressView()
                            Text("Fetching course details…")
                        }
                    }
                    ForEach(courseResults) { result in
                        Button {
                            Task { await select(result) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(result.name)
                                if let subtitle = result.subtitle {
                                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(isImportingCourse)
                    }
                }

                Section("When") {
                    DatePicker("Date", selection: $playDate, displayedComponents: .date)
                }

                Section("How many holes") {
                    Picker("Holes", selection: $holesToPlay) {
                        Text("9").tag(9)
                        Text("18").tag(18)
                    }
                    .pickerStyle(.segmented)
                }

                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Add a Day")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Add") { Task { await add() } }
                            .disabled(selectedCourse == nil)
                    }
                }
            }
        }
    }

    private func searchCourses(_ query: String) async {
        guard query.count >= 2 else { courseResults = []; return }
        courseResults = (try? await CourseService.shared.searchCourses(matching: query)) ?? []
    }

    private func select(_ result: CourseSearchResult) async {
        switch result {
        case .local(let course):
            selectedCourse = course
            courseResults = []
            courseQuery = course.name
        case .remote(let candidate):
            courseResults = []
            courseQuery = candidate.name
            isImportingCourse = true
            errorMessage = nil
            defer { isImportingCourse = false }
            do {
                selectedCourse = try await CourseService.shared.importCourse(externalId: candidate.externalId)
            } catch {
                errorMessage = "Couldn't fetch that course's details — try again."
            }
        }
    }

    private func add() async {
        guard let course = selectedCourse else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let tripCourse = try await TripService.shared.addCourse(
                tripId: trip.id,
                courseId: course.id,
                playDate: playDate,
                holesToPlay: holesToPlay,
                orderIndex: nextOrderIndex
            )
            onAdded(tripCourse)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
