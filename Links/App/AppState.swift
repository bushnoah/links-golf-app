import Foundation
import Combine

enum AuthState: Equatable {
    case loading
    case signedOut
    case signedIn(userId: UUID)
}

/// App-wide observable state: current session, current user's profile, and
/// convenience accessors that feature views read from instead of each owning
/// their own auth-listening logic.
@MainActor
final class AppState: ObservableObject {
    @Published var authState: AuthState = .loading
    @Published var currentProfile: Profile?

    private let auth = AuthService.shared

    func bootstrap() async {
        // Restore any existing Supabase session, then keep listening for changes
        // (sign in, sign out, token refresh) for the lifetime of the app.
        for await state in auth.authStateStream() {
            self.authState = state
            if case .signedIn(let userId) = state {
                self.currentProfile = try? await ProfileService.shared.fetchProfile(id: userId)
            } else {
                self.currentProfile = nil
            }
        }
    }

    func signOut() async {
        try? await auth.signOut()
    }
}
