import Foundation

/// Reads Supabase connection details out of Info.plist, which in turn pulls them
/// from Config/Debug.xcconfig or Config/Release.xcconfig depending on build
/// configuration. See the README's "Configuration" section to set these.
enum SupabaseConfig {
    static var url: URL {
        guard
            let raw = Bundle.main.object(forInfoDictionaryKey: "SUPABASE_URL") as? String,
            let url = URL(string: raw),
            !raw.contains("YOUR-PROJECT-REF")
        else {
            fatalError(
                """
                Missing or placeholder SUPABASE_URL. Set it in Config/Debug.xcconfig \
                (and Config/Release.xcconfig for release builds) to your Supabase \
                project's API URL, then re-run `xcodegen generate`.
                """
            )
        }
        return url
    }

    static var anonKey: String {
        guard
            let key = Bundle.main.object(forInfoDictionaryKey: "SUPABASE_ANON_KEY") as? String,
            key != "your-anon-key-here",
            !key.isEmpty
        else {
            fatalError(
                """
                Missing or placeholder SUPABASE_ANON_KEY. Set it in \
                Config/Debug.xcconfig (and Config/Release.xcconfig for release \
                builds) to your Supabase project's anon/public API key.
                """
            )
        }
        return key
    }
}
