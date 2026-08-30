import SwiftUI
import CoreLocation
import MapKit

/// The "how far to the pin" screen. Shows live distances from wherever you're
/// standing to the front/center/back of the green, computed from CoreLocation
/// + the course's mapped hole coordinates — this is the same idea 18 Birdies'
/// rangefinder is built on. Accuracy is only as good as the underlying course
/// data (see CourseService.swift's note on that) — which is why this screen
/// also doubles as the way that data gets filled in: real courses imported
/// via GolfCourseAPI ship with zero coordinates (the provider just doesn't
/// have them), so course selection isn't gated solely behind GPS-proximity
/// search anymore (search by name works too), and "Mark This Green" lets
/// anyone standing on a hole crowdsource its pin locations on the spot.
struct RangefinderView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var locationManager = LocationManager()
    @State private var nearbyCourses: [Course] = []
    @State private var courseSearchQuery = ""
    @State private var searchResults: [Course] = []
    @State private var isSearching = false
    @State private var selectedCourse: Course?
    @State private var holes: [CourseHole] = []
    @State private var selectedHoleNumber = 1
    @State private var isLoading = false
    /// Drives the satellite flyover map — kept as its own bit of state
    /// (rather than computed fresh each render) so panning/zooming the map
    /// by hand isn't fought by SwiftUI resetting it every redraw; only
    /// updateCamera() explicitly moves it back to frame the hole.
    @State private var cameraPosition: MapCameraPosition = .automatic
    /// A tap-to-place pin used for scouting a hole ahead of a round (see
    /// scoutingSection below) — lets you check "what's the yardage from the
    /// tee to that bunker, and what's left to the pin from there" without
    /// needing to be standing on the course. Cleared whenever the hole
    /// changes so it doesn't carry over to the next hole.
    @State private var scoutTarget: CLLocationCoordinate2D?
    /// Whether the map is currently expanded to a full-screen cover. The
    /// inline card is only 220pt tall, which isn't enough room to pinch-zoom
    /// comfortably — this gives scouting a real full-size map to work with.
    @State private var isMapFullScreen = false

    var body: some View {
        NavigationStack {
            VStack {
                if locationManager.authorizationStatus == .notDetermined {
                    permissionPrompt
                } else if selectedCourse == nil {
                    coursePicker
                } else {
                    distanceDisplay
                }
            }
            .navigationTitle("Rangefinder")
            .task {
                locationManager.requestPermission()
            }
            // Re-checked every time this tab becomes visible (not just once
            // on first launch) so switching to Rangefinder mid-round always
            // lands you on whatever hole you're actually scoring right now
            // in Scorecard, instead of wherever you last left this tab.
            .onAppear {
                Task { await syncToActiveRound() }
            }
            .onChange(of: locationManager.currentLocation?.timestamp) { _, _ in
                guard let newLocation = locationManager.currentLocation else { return }
                if selectedCourse == nil {
                    Task { await findNearbyCourses(near: newLocation) }
                }
                // Deliberately NOT re-centering the camera here on every GPS
                // tick. The "You" pin in mapAnnotations() already reads
                // locationManager.currentLocation directly, so it moves live
                // regardless of camera position — but calling updateCamera()
                // on every location update (every 1-3s while walking) was
                // fighting any pinch-zoom/pan the user did by hand, snapping
                // the map back to the auto-framed region mid-gesture. Camera
                // recentering now only happens on hole arrival/switch and via
                // the explicit "Recenter" button, both of which are one-shot
                // user- or state-driven moments rather than a continuous fight.
            }
            .onChange(of: selectedHoleNumber) { _, _ in
                scoutTarget = nil
                if let hole = currentHole { updateCamera(for: hole) }
            }
        }
    }

    private var permissionPrompt: some View {
        ContentUnavailableView {
            Label("Location Access Needed", systemImage: "location.slash")
        } description: {
            Text("Links needs your location to show live distances on the course.")
        } actions: {
            Button("Enable Location") { locationManager.requestPermission() }
        }
    }

    private var isSearchQueryEmpty: Bool {
        courseSearchQuery.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var coursePicker: some View {
        VStack(spacing: 0) {
            TextField("Search for a course", text: $courseSearchQuery)
                .textFieldStyle(.roundedBorder)
                .padding()
                .onChange(of: courseSearchQuery) { _, newValue in
                    Task { await searchCourses(newValue) }
                }

            if !isSearchQueryEmpty {
                if isSearching {
                    ProgressView()
                    Spacer()
                } else if searchResults.isEmpty {
                    ContentUnavailableView.search(text: courseSearchQuery)
                } else {
                    courseList(searchResults)
                }
            } else if isLoading {
                ProgressView("Finding courses near you…")
                Spacer()
            } else if nearbyCourses.isEmpty {
                ContentUnavailableView(
                    "No mapped courses nearby",
                    systemImage: "mappin.slash",
                    description: Text("Search for your course above, or select it and mark the green yourself from this screen — that's what actually maps it for next time.")
                )
            } else {
                courseList(nearbyCourses)
            }
        }
    }

    private func courseList(_ courses: [Course]) -> some View {
        List(courses) { course in
            Button {
                select(course)
            } label: {
                VStack(alignment: .leading) {
                    Text(course.name).font(.headline)
                    if let city = course.city {
                        Text(city).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .foregroundStyle(.primary)
        }
    }

    private var currentHole: CourseHole? {
        holes.first { $0.number == selectedHoleNumber }
    }

    private var distanceDisplay: some View {
        ScrollView {
            VStack(spacing: 24) {
                Picker("Hole", selection: $selectedHoleNumber) {
                    ForEach(holes) { hole in
                        Text("Hole \(hole.number) · Par \(hole.par)").tag(hole.number)
                    }
                }
                .pickerStyle(.menu)

                if let hole = currentHole {
                    if hasAnyCoordinate(hole) {
                        holeMapView(hole: hole)
                        scoutingSection(hole: hole)
                    }

                    if let userLocation = locationManager.currentLocation {
                        // Only show "distance from you" once you're actually
                        // near this hole — otherwise (e.g. scouting from
                        // home the night before, with Location Services on)
                        // this would show a useless "14,032 yd to the pin"
                        // card. Scouting itself (above) works regardless.
                        if isOnHole(hole, from: userLocation) {
                            VStack(spacing: 16) {
                                DistanceCard(label: "Front", coordinate: hole.greenFrontCoordinate, from: userLocation)
                                DistanceCard(label: "Center", coordinate: hole.greenCenterCoordinate, from: userLocation, emphasized: true)
                                DistanceCard(label: "Back", coordinate: hole.greenBackCoordinate, from: userLocation)
                            }
                            .padding(.horizontal)
                        }

                        markGreenSection(hole: hole)
                    } else if !hasAnyCoordinate(hole) {
                        ContentUnavailableView(
                            "Waiting for GPS…",
                            systemImage: "location",
                            description: Text("Hang tight while Links gets a location fix.")
                        )
                    }
                } else {
                    ContentUnavailableView(
                        "No holes found",
                        systemImage: "questionmark.circle",
                        description: Text("This course doesn't have hole data yet.")
                    )
                }

                Button("Change Course") {
                    selectedCourse = nil
                    holes = []
                    courseSearchQuery = ""
                    searchResults = []
                    scoutTarget = nil
                }
                .font(.footnote)
            }
            .padding(.top)
        }
    }

    private func hasAnyCoordinate(_ hole: CourseHole) -> Bool {
        hole.teeCoordinate != nil || hole.greenFrontCoordinate != nil
            || hole.greenCenterCoordinate != nil || hole.greenBackCoordinate != nil
    }

    /// Whether `location` is actually out on this hole, as opposed to
    /// somewhere else entirely (home, the clubhouse, another course). Golf
    /// holes run up to ~600 yards tee-to-green, so 800m of either anchor
    /// comfortably covers "standing anywhere on this hole" while still
    /// excluding "scouting it from the couch with Location Services on."
    private func isOnHole(_ hole: CourseHole, from location: CLLocation) -> Bool {
        let anchors = [hole.teeCoordinate, hole.greenCenterCoordinate].compactMap { $0 }
        guard !anchors.isEmpty else { return false }
        return anchors.contains { anchor in
            location.distance(from: CLLocation(latitude: anchor.latitude, longitude: anchor.longitude)) < 800
        }
    }

    /// The pins for the satellite "flyover" every other rangefinder app has —
    /// imagery + point pins, not a hand-surveyed green outline (Links only
    /// has whatever tee/green coordinates got crowdsourced; see
    /// markGreenSection). Factored out so the inline card map and the
    /// full-screen map (below) stay in sync automatically rather than
    /// needing to be kept identical by hand.
    @MapContentBuilder
    private func mapAnnotations(hole: CourseHole) -> some MapContent {
        if let tee = hole.teeCoordinate {
            Marker("Tee", systemImage: "flag.checkered", coordinate: tee)
                .tint(.blue)
        }
        if let front = hole.greenFrontCoordinate {
            Marker("Front", systemImage: "flag", coordinate: front)
                .tint(LinksTheme.fairway)
        }
        if let center = hole.greenCenterCoordinate {
            Marker("Pin", systemImage: "flag.fill", coordinate: center)
                .tint(LinksTheme.accent)
        }
        if let back = hole.greenBackCoordinate {
            Marker("Back", systemImage: "flag", coordinate: back)
                .tint(LinksTheme.fairway)
        }
        if let target = scoutTarget {
            Marker("Scout", systemImage: "mappin.circle.fill", coordinate: target)
                .tint(.yellow)
        }
        if let userLocation = locationManager.currentLocation, isOnHole(hole, from: userLocation) {
            Marker("You", systemImage: "figure.golf", coordinate: userLocation.coordinate)
                .tint(.red)
        }
    }

    /// Registers the tap-to-scout gesture without fighting MapKit's own
    /// pinch-zoom/pan/double-tap-zoom gestures. `.onTapGesture` (what this
    /// used originally) installs a gesture recognizer that competes with
    /// the map's built-in ones for priority, which is what was making pinch
    /// and double-tap zoom feel broken — `.simultaneousGesture` with
    /// `SpatialTapGesture` lets both run side by side instead.
    private func scoutTapGesture(proxy: MapProxy) -> some Gesture {
        SpatialTapGesture().onEnded { value in
            if let coordinate = proxy.convert(value.location, from: .local) {
                scoutTarget = coordinate
            }
        }
    }

    private func holeMapView(hole: CourseHole) -> some View {
        MapReader { proxy in
            Map(position: $cameraPosition) {
                mapAnnotations(hole: hole)
            }
            .mapStyle(.hybrid(elevation: .realistic))
            .frame(height: 220)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
            .onAppear { updateCamera(for: hole) }
            .simultaneousGesture(scoutTapGesture(proxy: proxy))
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 8) {
                    mapButton(systemImage: "scope", label: "Recenter") {
                        updateCamera(for: hole)
                    }
                    mapButton(systemImage: "arrow.up.left.and.arrow.down.right", label: "Expand") {
                        isMapFullScreen = true
                    }
                }
                .padding(14)
            }
        }
        .fullScreenCover(isPresented: $isMapFullScreen) {
            fullScreenMap(hole: hole)
        }
    }

    /// Solid background + text label (not just an icon) so these are
    /// actually noticeable sitting on top of satellite imagery, which can
    /// wash out a subtle `.thinMaterial` icon-only button of the kind this
    /// started with.
    private func mapButton(systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: systemImage)
                .font(.caption.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.6), in: Capsule())
        }
    }

    /// A full-size version of the same map for when the 220pt inline card
    /// is too cramped to pinch-zoom in comfortably — same pins, same tap-to-
    /// scout gesture, same camera state, just more room to work with.
    private func fullScreenMap(hole: CourseHole) -> some View {
        NavigationStack {
            MapReader { proxy in
                Map(position: $cameraPosition) {
                    mapAnnotations(hole: hole)
                }
                .mapStyle(.hybrid(elevation: .realistic))
                .ignoresSafeArea(edges: .bottom)
                .simultaneousGesture(scoutTapGesture(proxy: proxy))
                .overlay(alignment: .bottomTrailing) {
                    mapButton(systemImage: "scope", label: "Recenter") {
                        updateCamera(for: hole)
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Hole \(hole.number)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { isMapFullScreen = false }
                }
            }
        }
    }

    /// Frames the map around whatever this hole actually has data for —
    /// tee, green points, and the golfer's own position — with generous
    /// padding so pins never sit flush against the edge. Falls back to a
    /// tight 200m circle around a single point (e.g. only a center pin has
    /// been marked so far) rather than a degenerate zero-size region.
    private func updateCamera(for hole: CourseHole) {
        var coordinates = [hole.teeCoordinate, hole.greenFrontCoordinate, hole.greenCenterCoordinate, hole.greenBackCoordinate]
            .compactMap { $0 }
        // Only pull the framing toward the golfer's live position if they're
        // actually on this hole — otherwise selecting a hole to scout it
        // (from home, or from any other hole) should always frame tee-to-green,
        // which is what "goes to that hole's tee box" means in practice: the
        // whole hole, anchored at the tee end, not skewed toward wherever the
        // phone happens to be.
        if let userLocation = locationManager.currentLocation, isOnHole(hole, from: userLocation) {
            coordinates.append(userLocation.coordinate)
        }
        guard !coordinates.isEmpty else { return }

        if coordinates.count == 1 {
            cameraPosition = .region(
                MKCoordinateRegion(center: coordinates[0], latitudinalMeters: 200, longitudinalMeters: 200)
            )
            return
        }

        let latitudes = coordinates.map(\.latitude)
        let longitudes = coordinates.map(\.longitude)
        let center = CLLocationCoordinate2D(
            latitude: (latitudes.min()! + latitudes.max()!) / 2,
            longitude: (longitudes.min()! + longitudes.max()!) / 2
        )
        let span = MKCoordinateSpan(
            latitudeDelta: max((latitudes.max()! - latitudes.min()!) * 1.8, 0.0015),
            longitudeDelta: max((longitudes.max()! - longitudes.min()!) * 1.8, 0.0015)
        )
        cameraPosition = .region(MKCoordinateRegion(center: center, span: span))
    }

    /// The pre-round scouting panel: hole-length yardages from the tee out
    /// of the box, plus — once you've tapped the map — yardages from that
    /// tapped point too. This is the part of the screen that works whether
    /// or not you have a GPS fix, and whether or not you're anywhere near
    /// the course, so you can plan a hole out the night before just as well
    /// as check a number while standing on the fairway.
    private func scoutingSection(hole: CourseHole) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Scope This Hole")
                .font(.subheadline.bold())
            Text("Tap anywhere on the map to check the yardage from the tee to that spot, and what's left to the pin from there.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(spacing: 6) {
                ScoutDistanceRow(label: "Tee → Front", from: hole.teeCoordinate, to: hole.greenFrontCoordinate)
                ScoutDistanceRow(label: "Tee → Center", from: hole.teeCoordinate, to: hole.greenCenterCoordinate, emphasized: true)
                ScoutDistanceRow(label: "Tee → Back", from: hole.teeCoordinate, to: hole.greenBackCoordinate)
            }

            if let target = scoutTarget {
                Divider().padding(.vertical, 2)
                VStack(spacing: 6) {
                    ScoutDistanceRow(label: "Tee → Target", from: hole.teeCoordinate, to: target)
                    ScoutDistanceRow(label: "Target → Front", from: target, to: hole.greenFrontCoordinate)
                    ScoutDistanceRow(label: "Target → Center", from: target, to: hole.greenCenterCoordinate, emphasized: true)
                    ScoutDistanceRow(label: "Target → Back", from: target, to: hole.greenBackCoordinate)
                }
                Button("Clear Target", role: .destructive) { scoutTarget = nil }
                    .font(.caption)
                    .padding(.top, 2)
            }
        }
        .padding()
        .background(Color.gray.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
    }

    /// Lets whoever's standing on the hole fill in whatever green GPS this
    /// course is missing — the actual fix for real (GolfCourseAPI-imported)
    /// courses never shipping with any coordinates at all. See
    /// CourseService.setGreenCoordinate and 0019_course_hole_gps_crowdsource.sql.
    private func markGreenSection(hole: CourseHole) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Mark This Green")
                .font(.subheadline.bold())
            Text("Missing a distance above? Stand at that spot on the green and tap it below — this saves it for everyone who plays this course after you.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                markButton(label: "Front", isSet: hole.greenFrontCoordinate != nil) {
                    Task { await markGreen(.front, hole: hole) }
                }
                markButton(label: "Center", isSet: hole.greenCenterCoordinate != nil) {
                    Task { await markGreen(.center, hole: hole) }
                }
                markButton(label: "Back", isSet: hole.greenBackCoordinate != nil) {
                    Task { await markGreen(.back, hole: hole) }
                }
            }
        }
        .padding()
        .background(Color.gray.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
    }

    private func markButton(label: String, isSet: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: isSet ? "checkmark.circle.fill" : "location.circle")
                Text(label).font(.caption)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(isSet ? LinksTheme.fairway : LinksTheme.accent)
    }

    private func findNearbyCourses(near location: CLLocation) async {
        isLoading = true
        defer { isLoading = false }
        nearbyCourses = (try? await CourseService.shared.nearbyCourses(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude
        )) ?? []
    }

    private func searchCourses(_ query: String) async {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            searchResults = []
            return
        }
        isSearching = true
        defer { isSearching = false }
        let results = (try? await CourseService.shared.searchCourses(matching: query)) ?? []
        // Only courses we already have locally have an id/holes to select
        // against — a not-yet-imported remote candidate belongs in
        // CreateRoundView's flow, not here.
        searchResults = results.compactMap { result in
            if case .local(let course) = result { return course }
            return nil
        }
    }

    private func select(_ course: Course) {
        selectedCourse = course
        scoutTarget = nil
        Task {
            holes = (try? await CourseService.shared.fetchHoles(courseId: course.id)) ?? []
            selectedHoleNumber = holes.first?.number ?? 1
        }
    }

    /// Keeps the rangefinder pointed at whatever hole is actually being
    /// scored right now, so opening this tab mid-round doesn't require
    /// re-navigating to the hole you just came from in Scorecard. Only
    /// takes over when there's nothing selected yet or you're already
    /// looking at the active round's course — if you've deliberately
    /// switched to scout a different course mid-round (e.g. tomorrow's),
    /// this leaves that alone rather than yanking you back.
    ///
    /// There's no persisted "current hole" on Round (see RoundService) —
    /// this derives it the same way ScorecardView does: one past the
    /// highest hole with a submitted score, clamped to the course's hole
    /// count.
    private func syncToActiveRound() async {
        guard let profileId = appState.currentProfile?.id else { return }
        guard let rounds = try? await RoundService.shared.upcomingRounds(for: profileId),
              let active = rounds.first(where: { $0.status == .inProgress }) else { return }

        guard selectedCourse == nil || selectedCourse?.id == active.courseId else { return }

        if selectedCourse?.id != active.courseId {
            guard let fetchedCourse = try? await CourseService.shared.fetchCourse(id: active.courseId) else { return }
            selectedCourse = fetchedCourse
            holes = (try? await CourseService.shared.fetchHoles(courseId: active.courseId)) ?? []
        }
        guard !holes.isEmpty else { return }

        let scores = (try? await RoundService.shared.fetchScores(roundId: active.id)) ?? []
        let maxScoredHole = scores.compactMap { $0.strokes != nil ? $0.holeNumber : nil }.max() ?? 0
        selectedHoleNumber = min(maxScoredHole + 1, holes.count)
    }

    private func markGreen(_ part: GreenPart, hole: CourseHole) async {
        guard let location = locationManager.currentLocation else { return }
        let coordinate = location.coordinate
        do {
            try await CourseService.shared.setGreenCoordinate(holeId: hole.id, part: part, coordinate: coordinate)
            // Optimistic local update so the card reflects the new pin right
            // away instead of waiting on a refetch.
            if let index = holes.firstIndex(where: { $0.id == hole.id }) {
                switch part {
                case .front:
                    holes[index].greenFrontLatitude = coordinate.latitude
                    holes[index].greenFrontLongitude = coordinate.longitude
                case .center:
                    holes[index].greenCenterLatitude = coordinate.latitude
                    holes[index].greenCenterLongitude = coordinate.longitude
                case .back:
                    holes[index].greenBackLatitude = coordinate.latitude
                    holes[index].greenBackLongitude = coordinate.longitude
                }
            }
            if let course = selectedCourse, course.coordinate == nil {
                await CourseService.shared.backfillCourseLocation(courseId: course.id, coordinate: coordinate)
            }
        } catch {
            // Best-effort, matching this screen's existing fire-and-forget
            // style (findNearbyCourses etc.) — no error UI for this yet.
        }
    }
}

private struct DistanceCard: View {
    let label: String
    let coordinate: CLLocationCoordinate2D?
    let from: CLLocation
    var emphasized: Bool = false

    var body: some View {
        HStack {
            Text(label)
                .font(emphasized ? .headline : .subheadline)
            Spacer()
            if let coordinate {
                Text("\(yards(to: coordinate)) yd")
                    .font(emphasized ? .largeTitle.monospacedDigit().bold() : .title2.monospacedDigit())
            } else {
                Text("—").foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(emphasized ? LinksTheme.accent.opacity(0.15) : Color.gray.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func yards(to coordinate: CLLocationCoordinate2D) -> Int {
        let target = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let meters = from.distance(from: target)
        return Int((meters * 1.09361).rounded())
    }
}

/// A compact "point A → point B" yardage row for the scouting panel —
/// unlike DistanceCard, both ends are plain coordinates (no live CLLocation
/// with a GPS fix required), since the whole point of scouting is that it
/// works without one.
private struct ScoutDistanceRow: View {
    let label: String
    let from: CLLocationCoordinate2D?
    let to: CLLocationCoordinate2D?
    var emphasized: Bool = false

    var body: some View {
        HStack {
            Text(label)
                .font(emphasized ? .subheadline.bold() : .subheadline)
                .foregroundStyle(emphasized ? .primary : .secondary)
            Spacer()
            if let yards {
                Text("\(yards) yd")
                    .font(emphasized ? .title3.monospacedDigit().bold() : .body.monospacedDigit())
            } else {
                Text("—").foregroundStyle(.secondary)
            }
        }
    }

    private var yards: Int? {
        guard let from, let to else { return nil }
        let a = CLLocation(latitude: from.latitude, longitude: from.longitude)
        let b = CLLocation(latitude: to.latitude, longitude: to.longitude)
        return Int((a.distance(from: b) * 1.09361).rounded())
    }
}
