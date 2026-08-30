import XCTest

/// Ad-hoc QA walkthrough driver. Not a real regression test — it drives the
/// app screen-by-screen, screenshots every stop, and logs what it found so a
/// human (or an agent) can review it afterward. Uses XCUITest purely as an
/// automation transport since interactive Simulator UI automation wasn't
/// available in the session that authored this.
final class LinksQAUITests: XCTestCase {

    // Host-filesystem path — Simulator processes share the host's file
    // system directly, so this works even though it "looks" like an iOS app
    // writing outside its sandbox.
    let outDir = "/private/tmp/claude-501/-Users-noahbush-Desktop-Golf-App-Links/2f053771-a728-4ae3-a33b-69d98a1a0c89/scratchpad/screens/uitest"
    var shotIndex = 0
    var logLines: [String] = []
    let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        let logPath = "\(outDir)/qa_log.txt"
        try? logLines.joined(separator: "\n").write(toFile: logPath, atomically: true, encoding: .utf8)
    }

    func log(_ s: String) {
        logLines.append(s)
        print("QALOG: \(s)")
    }

    func snap(_ name: String) {
        let screenshot = app.screenshot()
        let path = "\(outDir)/\(String(format: "%02d", shotIndex))_\(name).png"
        shotIndex += 1
        FileManager.default.createFile(atPath: path, contents: screenshot.pngRepresentation)
        log("screenshot -> \(path)")
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.lifetime = .keepAlways
        attachment.name = name
        add(attachment)
    }

    func dumpVisibleText(_ prefix: String = "") {
        let texts = app.staticTexts.allElementsBoundByIndex.prefix(40).map { $0.label }.filter { !$0.isEmpty }
        log("\(prefix)visible text: \(texts)")
    }

    /// SwiftUI keeps a dismissed/backgrounded sheet's presenter in the
    /// accessibility tree, so label-based queries (e.g. "Email") can match
    /// more than one element at once — the hidden one behind the sheet and
    /// the visible one in front. Filter down to whichever is actually
    /// hittable right now.
    func hittableField(_ label: String, secure: Bool = false, timeout: TimeInterval = 8) -> XCUIElement? {
        let query = secure ? app.secureTextFields.matching(identifier: label) : app.textFields.matching(identifier: label)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            for el in query.allElementsBoundByIndex where el.exists && el.isHittable {
                return el
            }
            usleep(200_000)
        }
        return nil
    }

    @discardableResult
    func tapIfExists(_ element: XCUIElement, timeout: TimeInterval = 8, desc: String) -> Bool {
        if element.waitForExistence(timeout: timeout) {
            element.tap()
            log("tapped: \(desc)")
            return true
        } else {
            log("MISSING: \(desc) did not appear within \(timeout)s")
            return false
        }
    }

    func test_fullAppWalkthrough() throws {
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        log("=== App launched ===")
        snap("app_launch")

        // ---------- Auth: Login screen ----------
        let emailField = app.textFields["Email"]
        guard emailField.waitForExistence(timeout: 10) else {
            log("BLOCKER: Login screen (Email field) never appeared.")
            dumpVisibleText()
            snap("login_missing")
            return
        }
        snap("login_screen")

        let createAccountButton = app.buttons["Create an account"]
        tapIfExists(createAccountButton, desc: "Create an account")

        // ---------- Sign Up sheet ----------
        let signUpSheetPresent = app.navigationBars["Create Account"].waitForExistence(timeout: 8)
        if signUpSheetPresent, let signUpEmailField = hittableField("Email") {
            snap("signup_sheet_empty")

            let ts = Int(Date().timeIntervalSince1970)
            let qaEmail = "qatestlinks\(ts)@gmail.com"
            let qaPassword = "QaTest1234!"
            let qaDisplayName = "QA Tester \(ts % 10000)"
            let qaUsername = "qatester\(ts)"
            log("Using fresh QA account: \(qaEmail) / username \(qaUsername)")

            signUpEmailField.tap()
            signUpEmailField.typeText(qaEmail)

            if let signUpPasswordField = hittableField("Password", secure: true) {
                signUpPasswordField.tap()
                signUpPasswordField.typeText(qaPassword)
                log("tapped: Sign up password field")
            } else {
                log("MISSING: Sign up password field")
            }

            if let displayNameField = hittableField("Display name") {
                displayNameField.tap()
                displayNameField.typeText(qaDisplayName)
                log("tapped: Display name field")
            } else {
                log("MISSING: Display name field")
            }

            if let usernameField = hittableField("Username") {
                usernameField.tap()
                usernameField.typeText(qaUsername)
                log("tapped: Username field")
            } else {
                log("MISSING: Username field")
            }

            // Dismiss keyboard so the toolbar Sign Up button isn't covered.
            if app.keyboards.buttons["Return"].exists {
                app.keyboards.buttons["Return"].tap()
            }
            snap("signup_sheet_filled")

            let signUpButton = app.buttons["Sign Up"]
            tapIfExists(signUpButton, desc: "Sign Up submit")

            // Give the network round trip (Supabase auth + profile insert) time.
            sleep(3)
            snap("after_signup_submit")
            dumpVisibleText("post-signup ")
        } else {
            log("BLOCKER: Sign Up sheet never appeared after tapping 'Create an account'.")
            snap("signup_sheet_missing")
        }

        // ---------- Did we land signed-in on the tab bar? ----------
        let tabBar = app.tabBars.firstMatch
        let signedIn = tabBar.waitForExistence(timeout: 15)
        if !signedIn {
            log("BLOCKER: Never reached the signed-in tab bar. Dumping final state.")
            dumpVisibleText("final ")
            snap("not_signed_in_final_state")
            return
        }
        log("Signed in successfully — tab bar present.")
        snap("home_tab")
        dumpVisibleText("home ")

        // ---------- Home tab: New Round flow ----------
        let newRoundButton = app.buttons["newRoundButton"]
        if tapIfExists(newRoundButton, desc: "New Round (+) button") {
            let courseSearchField = app.textFields["Search courses"]
            if courseSearchField.waitForExistence(timeout: 8) {
                snap("create_round_empty")

                courseSearchField.tap()
                courseSearchField.typeText("Pres")
                sleep(2)
                snap("create_round_course_search")
                dumpVisibleText("course search ")

                // Toggle a couple of game formats to see them render.
                let toggles = app.switches.allElementsBoundByIndex
                log("game format toggle count: \(toggles.count)")
                if toggles.count > 1 {
                    toggles[1].tap()
                    log("toggled a second game format")
                }
                snap("create_round_formats_toggled")

                let cancelButton = app.navigationBars["New Round"].buttons["Cancel"]
                tapIfExists(cancelButton, desc: "Cancel New Round")
            } else {
                log("BLOCKER: New Round sheet did not present course search field.")
                dumpVisibleText()
                snap("create_round_missing")
            }
        }
        snap("back_on_home")

        // ---------- Leagues tab ----------
        let leaguesTab = app.tabBars.buttons["Leagues"]
        if tapIfExists(leaguesTab, desc: "Leagues tab") {
            sleep(2)
            snap("leagues_tab")
            dumpVisibleText("leagues ")

            let leaguesMenuButton = app.buttons["leaguesMenuButton"]
            if tapIfExists(leaguesMenuButton, desc: "Leagues (+) menu") {
                snap("leagues_menu_open")
                let createLeagueMenuItem = app.buttons["Create League"]
                if tapIfExists(createLeagueMenuItem, desc: "Create League menu item") {
                    let nameField = app.textFields["e.g. Saturday Skins Crew"]
                    if nameField.waitForExistence(timeout: 6) {
                        snap("create_league_empty")
                        nameField.tap()
                        nameField.typeText("QA Test League")
                        if app.keyboards.buttons["Return"].exists { app.keyboards.buttons["Return"].tap() }
                        snap("create_league_filled")

                        let createButton = app.navigationBars["New League"].buttons["Create"]
                        tapIfExists(createButton, desc: "Create league submit")
                        sleep(3)
                        snap("after_create_league")
                        dumpVisibleText("after create league ")
                    } else {
                        log("BLOCKER: Create League form did not appear.")
                        snap("create_league_missing")
                    }
                }
            }

            // Re-open the menu (in case we're still inside a dismissed sheet state) and try Join with Code.
            if app.buttons["leaguesMenuButton"].waitForExistence(timeout: 5) {
                app.buttons["leaguesMenuButton"].tap()
                snap("leagues_menu_open_2")
                let joinItem = app.buttons["Join with Code"]
                if tapIfExists(joinItem, desc: "Join with Code menu item") {
                    let codeField = app.textFields["Invite code"]
                    if codeField.waitForExistence(timeout: 6) {
                        snap("join_league_empty")
                        codeField.tap()
                        codeField.typeText("BOGUSCODE")
                        if app.keyboards.buttons["Return"].exists { app.keyboards.buttons["Return"].tap() }
                        let joinButton = app.navigationBars["Join League"].buttons["Join"]
                        tapIfExists(joinButton, desc: "Join submit (expect failure — bogus code)")
                        sleep(2)
                        snap("join_league_result")
                        dumpVisibleText("join league result ")
                        let cancelJoin = app.navigationBars["Join League"].buttons["Cancel"]
                        tapIfExists(cancelJoin, desc: "Cancel Join League")
                    } else {
                        log("BLOCKER: Join League form did not appear.")
                        snap("join_league_missing")
                    }
                }
            }

            // If a league now exists in the list, open it to see the detail/standings screen.
            let firstLeagueCell = app.cells.firstMatch
            if firstLeagueCell.exists {
                firstLeagueCell.tap()
                sleep(2)
                snap("league_detail")
                dumpVisibleText("league detail ")
                let backButton = app.navigationBars.buttons.element(boundBy: 0)
                if backButton.exists { backButton.tap() }
            }
        }

        // ---------- Rangefinder tab (location permission prompt + crash risk) ----------
        let rangefinderTab = app.tabBars.buttons["Rangefinder"]
        if tapIfExists(rangefinderTab, desc: "Rangefinder tab") {
            sleep(2)
            if app.state == .runningForeground {
                snap("rangefinder_tab")
                dumpVisibleText("rangefinder ")
            } else {
                log("CRASH SUSPECTED: app state after opening Rangefinder tab = \(app.state.rawValue) (not runningForeground)")
            }

            // The OS location-permission system alert lives outside the app's
            // element tree (springboard), so also poll for it explicitly.
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            if springboard.alerts.firstMatch.waitForExistence(timeout: 3) {
                log("System location-permission alert appeared.")
                snap("rangefinder_permission_alert")
                let allowButton = springboard.alerts.firstMatch.buttons["Allow While Using App"]
                if allowButton.exists {
                    allowButton.tap()
                    log("tapped Allow While Using App")
                    sleep(2)
                    snap("rangefinder_after_allow")
                }
            } else {
                log("No system location-permission alert appeared within 3s.")
            }

            if app.state != .runningForeground {
                log("CRASH CONFIRMED: app is no longer in foreground after Rangefinder interaction (state=\(app.state.rawValue)). Relaunching to continue walkthrough.")
                app.activate()
                sleep(2)
                snap("after_relaunch_post_rangefinder_crash")
            }
        }

        // ---------- Stats tab ----------
        let statsTab = app.tabBars.buttons["Stats"]
        if tapIfExists(statsTab, desc: "Stats tab") {
            sleep(2)
            snap("stats_tab")
            dumpVisibleText("stats ")
        }

        // ---------- Friends tab ----------
        let friendsTab = app.tabBars.buttons["Friends"]
        if tapIfExists(friendsTab, desc: "Friends tab") {
            sleep(2)
            snap("friends_tab")
            dumpVisibleText("friends ")

            let friendSearchField = app.textFields["Search by username"]
            if tapIfExists(friendSearchField, desc: "Friend search field") {
                friendSearchField.typeText("qa")
                sleep(2)
                snap("friends_search_results")
                dumpVisibleText("friends search ")
                if app.keyboards.buttons["Return"].exists { app.keyboards.buttons["Return"].tap() }
            }
        }

        // ---------- Back to Home: sign out ----------
        let homeTab = app.tabBars.buttons["Home"]
        if tapIfExists(homeTab, desc: "Home tab (for sign out)") {
            sleep(1)
            let profileMenuButtons = app.navigationBars.buttons.allElementsBoundByIndex
            log("Home nav bar buttons: \(profileMenuButtons.map { $0.label })")
            // The profile menu's accessible label is the display name.
            let profileMenu = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "QA Tester")).firstMatch
            if tapIfExists(profileMenu, desc: "Profile menu (sign out)") {
                snap("profile_menu_open")
                let signOutButton = app.buttons["Sign Out"]
                if tapIfExists(signOutButton, desc: "Sign Out") {
                    sleep(2)
                    snap("after_sign_out")
                    dumpVisibleText("after sign out ")
                }
            } else {
                log("Could not find profile menu button to sign out.")
            }
        }

        log("=== Walkthrough complete ===")
    }

    /// Doesn't touch Supabase's email-sending quota (sign-in never sends
    /// mail), so this still works even while signup is rate-limited.
    func test_signInWithBadCredentials() throws {
        app.launch()
        let emailField = app.textFields["Email"]
        guard emailField.waitForExistence(timeout: 10) else {
            log("BLOCKER: Login screen never appeared for bad-credentials test.")
            return
        }
        emailField.tap()
        emailField.typeText("nobody-\(Int(Date().timeIntervalSince1970))@example.com")

        let passwordField = app.secureTextFields.firstMatch
        passwordField.tap()
        passwordField.typeText("WrongPassword123!")
        if app.keyboards.buttons["Return"].exists { app.keyboards.buttons["Return"].tap() }

        snap("login_bad_creds_filled")
        let signInButton = app.buttons["Sign In"]
        tapIfExists(signInButton, desc: "Sign In (expect failure)")

        // AuthService retries a few times on transient transport errors
        // before giving up, so this can take longer than a plain network
        // round trip. The button's label switches to a ProgressView (no
        // "Sign In" match) while loading, so waiting for it to reappear
        // signals the attempt finished either way.
        _ = signInButton.waitForExistence(timeout: 25)
        snap("login_bad_creds_result")
        dumpVisibleText("bad login result ")
    }

    /// End-to-end version of the above: sign up a brand-new account, sign
    /// back out, then deliberately get the password wrong for that exact
    /// account (rather than a nonexistent one) to confirm the error mapping
    /// holds for the literal QA repro steps too.
    func test_freshAccountThenWrongPassword() throws {
        app.launch()
        guard app.textFields["Email"].waitForExistence(timeout: 10) else {
            log("BLOCKER: Login screen never appeared.")
            return
        }

        tapIfExists(app.buttons["Create an account"], desc: "Create an account")
        guard app.navigationBars["Create Account"].waitForExistence(timeout: 8),
              let signUpEmailField = hittableField("Email") else {
            log("BLOCKER: Sign Up sheet never appeared.")
            return
        }

        let ts = Int(Date().timeIntervalSince1970)
        let qaEmail = "qatest+\(ts)@example.com"
        let qaPassword = "QaTest1234!"
        log("Using fresh QA account: \(qaEmail)")

        signUpEmailField.tap()
        signUpEmailField.typeText(qaEmail)
        if let pw = hittableField("Password", secure: true) {
            pw.tap(); pw.typeText(qaPassword)
        }
        if let displayName = hittableField("Display name") {
            displayName.tap(); displayName.typeText("QA Tester \(ts % 10000)")
        }
        if let username = hittableField("Username") {
            username.tap(); username.typeText("qatester\(ts)")
        }
        if app.keyboards.buttons["Return"].exists { app.keyboards.buttons["Return"].tap() }
        snap("fresh_signup_filled")
        tapIfExists(app.buttons["Sign Up"], desc: "Sign Up submit")

        let tabBar = app.tabBars.firstMatch
        guard tabBar.waitForExistence(timeout: 20) else {
            log("BLOCKER: Sign-up didn't land on the signed-in tab bar.")
            dumpVisibleText("post-signup ")
            snap("fresh_signup_failed")
            return
        }
        log("Signed up and auto-signed-in: \(qaEmail)")
        snap("fresh_signup_success")

        // Sign back out via the profile menu on Home.
        if tapIfExists(app.tabBars.buttons["Home"], desc: "Home tab") {
            sleep(1)
            let profileMenu = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "QA Tester")).firstMatch
            if tapIfExists(profileMenu, desc: "Profile menu") {
                tapIfExists(app.buttons["Sign Out"], desc: "Sign Out")
            }
        }

        guard app.textFields["Email"].waitForExistence(timeout: 10) else {
            log("BLOCKER: Didn't land back on the login screen after sign out.")
            snap("signout_failed")
            return
        }
        snap("back_on_login")

        // Now sign in to that exact account with the WRONG password.
        app.textFields["Email"].tap()
        app.textFields["Email"].typeText(qaEmail)
        app.secureTextFields.firstMatch.tap()
        app.secureTextFields.firstMatch.typeText("DefinitelyWrongPassword9!")
        if app.keyboards.buttons["Return"].exists { app.keyboards.buttons["Return"].tap() }
        snap("wrong_password_filled")

        let signInButton = app.buttons["Sign In"]
        tapIfExists(signInButton, desc: "Sign In with wrong password (expect failure)")
        _ = signInButton.waitForExistence(timeout: 25)
        snap("wrong_password_result")
        dumpVisibleText("wrong password result ")
    }

    /// Crash-investigation repro: sign up fresh (staying signed in this
    /// time), then go straight to the Rangefinder tab and grant location
    /// permission, watching app.state closely at every step for the SIGILL
    /// crash reported on 2026-08-18/20. The simulator's location must
    /// already be set (e.g. `xcrun simctl location <udid> set lat,lon`)
    /// before this runs, since CoreLocation needs a fix for the screen's
    /// location-dependent code paths to actually execute.
    func test_rangefinderCrashRepro() throws {
        app.launch()
        guard app.textFields["Email"].waitForExistence(timeout: 10) else {
            log("BLOCKER: Login screen never appeared.")
            return
        }

        // Reuse the known-good account created earlier this session by
        // test_freshAccountThenWrongPassword (signed up, then signed back
        // out) instead of signing up fresh — fresh sign-ups are currently
        // hitting the simulator networking flakiness AuthService's
        // withTransientRetry comment describes, unrelated to this repro.
        let qaEmail = "qatest+1787755453@example.com"
        let qaPassword = "QaTest1234!"
        log("Signing in with known-good account: \(qaEmail)")
        app.textFields["Email"].tap()
        app.textFields["Email"].typeText(qaEmail)
        app.secureTextFields.firstMatch.tap()
        app.secureTextFields.firstMatch.typeText(qaPassword)
        if app.keyboards.buttons["Return"].exists { app.keyboards.buttons["Return"].tap() }
        tapIfExists(app.buttons["Sign In"], desc: "Sign In with known-good account")

        let tabBar = app.tabBars.firstMatch
        guard tabBar.waitForExistence(timeout: 25) else {
            log("BLOCKER: Sign-in didn't land on the signed-in tab bar; cannot reach Rangefinder.")
            dumpVisibleText("post-signin ")
            snap("rangefinder_repro_signin_failed")
            return
        }
        log("Signed in as \(qaEmail). app.state=\(app.state.rawValue)")

        let rangefinderTab = app.tabBars.buttons["Rangefinder"]
        guard tapIfExists(rangefinderTab, desc: "Rangefinder tab") else {
            log("BLOCKER: Rangefinder tab not found.")
            return
        }
        log("Immediately after Rangefinder tap: app.state=\(app.state.rawValue)")
        sleep(1)
        log("+1s: app.state=\(app.state.rawValue)")
        if app.state == .runningForeground { snap("rangefinder_repro_t1") }

        // Handle the system location permission alert if it appears.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if springboard.alerts.firstMatch.waitForExistence(timeout: 3) {
            log("Location permission alert appeared: \(springboard.alerts.firstMatch.staticTexts.allElementsBoundByIndex.map { $0.label })")
            snap("rangefinder_repro_permission_alert")
            let allowButton = springboard.alerts.firstMatch.buttons["Allow While Using App"]
            if allowButton.exists {
                allowButton.tap()
                log("tapped Allow While Using App. app.state=\(app.state.rawValue)")
            }
        } else {
            log("No permission alert within 3s. app.state=\(app.state.rawValue)")
        }

        for i in 1...6 {
            sleep(1)
            log("+\(i)s after permission handling: app.state=\(app.state.rawValue)")
            if app.state != .runningForeground {
                log("CRASH DETECTED at +\(i)s after Rangefinder/permission interaction.")
                break
            }
        }

        if app.state == .runningForeground {
            snap("rangefinder_repro_stable")
            dumpVisibleText("rangefinder repro stable ")
            log("No crash observed — app remained in foreground through the Rangefinder flow.")
        } else {
            log("FINAL STATE: app.state=\(app.state.rawValue) (not runningForeground) — crash reproduced.")
        }
    }
}
