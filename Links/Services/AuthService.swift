import Foundation
import Supabase

final class AuthService {
    static let shared = AuthService()
    private let client = SupabaseClientProvider.shared

    private init() {}

    /// Bridges Supabase's auth event stream into our own `AuthState` enum so
    /// the rest of the app doesn't need to know about Supabase's session types.
    func authStateStream() -> AsyncStream<AuthState> {
        AsyncStream { continuation in
            let task = Task {
                for await (event, session) in client.auth.authStateChanges {
                    switch event {
                    case .initialSession, .signedIn, .tokenRefreshed, .userUpdated:
                        if let userId = session?.user.id {
                            continuation.yield(.signedIn(userId: userId))
                        } else {
                            continuation.yield(.signedOut)
                        }
                    case .signedOut, .userDeleted:
                        continuation.yield(.signedOut)
                    default:
                        break
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func signUp(email: String, password: String, username: String, displayName: String) async throws {
        // Pass username/display name as auth metadata rather than inserting
        // the profile row ourselves. A Postgres trigger on auth.users (see
        // supabase/migrations/0005_profile_trigger.sql) creates the matching
        // profiles row server-side, with elevated privileges — this avoids a
        // race with row-level security when email confirmation is pending
        // and there's no client session yet to satisfy the RLS check.
        try await withTransientRetry {
            try await self.client.auth.signUp(
                email: email,
                password: password,
                data: [
                    "username": .string(username),
                    "display_name": .string(displayName)
                ]
            )
        }
    }

    func signIn(email: String, password: String) async throws {
        try await withTransientRetry {
            try await self.client.auth.signIn(email: email, password: password)
        }
    }

    func signOut() async throws {
        try await client.auth.signOut()
    }

    /// The current session's user id, read live from the Supabase client
    /// rather than a cached/observed value. Use this (not a cached
    /// AppState.currentProfile.id) anywhere the id needs to exactly match
    /// what auth.uid() will resolve to server-side for an RLS check — e.g.
    /// right before an insert like creating a round.
    var currentUserId: UUID? {
        get async {
            try? await client.auth.session.user.id
        }
    }

    func resetPassword(email: String) async throws {
        try await client.auth.resetPasswordForEmail(email)
    }

    /// URLSession on the iOS Simulator intermittently fails in-flight HTTPS
    /// requests with a transport-level error (`.networkConnectionLost`,
    /// `.cannotParseResponse`, etc.) even though the server responded fine —
    /// confirmed by hitting the same endpoint directly with URLSession from
    /// outside the simulator sandbox, which never reproduces it. Left alone,
    /// this surfaces to users as "The network connection was lost" on a
    /// perfectly ordinary wrong-password attempt. supabase-swift already
    /// retries a couple of these URLError codes once, but not all of them
    /// (`.cannotParseResponse` notably isn't in its list), and empirically
    /// that single retry isn't always enough on-device here. A few quick
    /// retries clear it almost every time; a real outage still fails after
    /// them.
    private func withTransientRetry<T: Sendable>(
        attempts: Int = 3,
        perAttemptTimeout: Duration = .seconds(8),
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        var lastError: Error = CancellationError()
        for attempt in 1...attempts {
            do {
                // Bound each attempt: the underlying Simulator networking
                // quirk this exists for can otherwise hang well past a
                // minute before finally surfacing its own URLError, which
                // would leave the user staring at a spinner far too long.
                return try await withThrowingTaskGroup(of: T.self) { group in
                    group.addTask { try await operation() }
                    group.addTask {
                        try await Task.sleep(for: perAttemptTimeout)
                        throw URLError(.timedOut)
                    }
                    defer { group.cancelAll() }
                    return try await group.next()!
                }
            } catch let urlError as URLError where Self.transientNetworkErrorCodes.contains(urlError.code) {
                lastError = urlError
                if attempt < attempts {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }
        }
        throw lastError
    }

    private static let transientNetworkErrorCodes: Set<URLError.Code> = [
        .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost,
        .cannotFindHost, .timedOut, .cannotParseResponse, .dnsLookupFailed,
        .badServerResponse,
    ]
}

extension AuthService {
    /// Turns an error thrown from sign-in/sign-up into a message that's safe
    /// to show directly to the user. Supabase's REST errors decode into
    /// `AuthError.api`, which carries a stable `errorCode` — map the ones a
    /// user can plausibly hit into plain language. Anything else (mostly
    /// leftover transport failures after ``withTransientRetry`` gives up)
    /// falls back to a generic, actionable message instead of leaking a raw
    /// `NSURLError` string like "The network connection was lost."
    static func userFacingMessage(for error: Error) -> String {
        if let authError = error as? AuthError {
            switch authError.errorCode {
            case .invalidCredentials:
                return "Incorrect email or password."
            case .emailNotConfirmed:
                return "Please confirm your email before signing in."
            case .userNotFound:
                return "No account found with that email."
            case .userBanned:
                return "This account has been suspended."
            case .emailExists, .phoneExists, .userAlreadyExists:
                return "An account with that email already exists."
            case .overRequestRateLimit, .overEmailSendRateLimit, .overSMSSendRateLimit:
                return "Too many attempts. Please wait a moment and try again."
            default:
                return authError.message
            }
        }

        if let urlError = error as? URLError, transientNetworkErrorCodes.contains(urlError.code) {
            return "Couldn't reach the server. Check your connection and try again."
        }

        return error.localizedDescription
    }
}
