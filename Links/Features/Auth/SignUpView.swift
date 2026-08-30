import SwiftUI

struct SignUpView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var email = ""
    @State private var password = ""
    @State private var username = ""
    @State private var displayName = ""
    @State private var handicapMode: HandicapMode = .auto
    @State private var manualHandicapText = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Account") {
                    TextField("Email", text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .autocapitalization(.none)
                    SecureField("Password", text: $password)
                        .textContentType(.newPassword)
                }
                Section("Profile") {
                    TextField("Display name", text: $displayName)
                    TextField("Username", text: $username)
                        .autocapitalization(.none)
                }
                Section {
                    Picker("Handicap Index", selection: $handicapMode) {
                        Text("Auto-calculate").tag(HandicapMode.auto)
                        Text("Enter manually").tag(HandicapMode.manual)
                    }
                    .pickerStyle(.segmented)
                    if handicapMode == .manual {
                        TextField("Your Handicap Index", text: $manualHandicapText)
                            .keyboardType(.decimalPad)
                    }
                } footer: {
                    Text(
                        handicapMode == .auto
                            ? "Starts at 0 (scratch) and updates automatically once you've completed 3 full 18-hole rounds at a rated course. You can switch to manual or enter one anytime from Stats."
                            : "Stays exactly what you enter here until you change it or switch back to auto-calculate from Stats."
                    )
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Create Account")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isLoading {
                        ProgressView()
                    } else {
                        Button("Sign Up") { Task { await signUp() } }
                            .disabled(!formIsValid)
                    }
                }
            }
        }
    }

    private var formIsValid: Bool {
        !email.isEmpty && password.count >= 8 && !username.isEmpty && !displayName.isEmpty
            && (handicapMode == .auto || Double(manualHandicapText) != nil)
    }

    private func signUp() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            try await AuthService.shared.signUp(email: email, password: password, username: username, displayName: displayName)
            // The profiles row itself is created by a DB trigger on sign-up
            // (0005_profile_trigger.sql) with handicap_mode defaulting to
            // 'auto' -- nothing more to do for that choice. Manual only
            // needs one follow-up write, now that a session (and therefore
            // a profile row to update) exists.
            if handicapMode == .manual, let index = Double(manualHandicapText),
               let profileId = await AuthService.shared.currentUserId {
                try? await ProfileService.shared.setManualHandicapIndex(profileId: profileId, index: index)
            }
            dismiss()
        } catch {
            errorMessage = AuthService.userFacingMessage(for: error)
        }
    }
}

#Preview {
    SignUpView()
}
