import Foundation
import Supabase

/// Single shared Supabase client for the whole app. Every service (auth, rounds,
/// leagues, games, courses, friends) goes through this rather than creating its
/// own client, so we get one consistent session/auth state everywhere.
enum SupabaseClientProvider {
    static let shared: SupabaseClient = SupabaseClient(
        supabaseURL: SupabaseConfig.url,
        supabaseKey: SupabaseConfig.anonKey
    )
}
