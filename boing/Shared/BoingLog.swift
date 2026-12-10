import os

/// Diagnostics for the local-network link. Visible in Console.app and in
/// `xcrun simctl spawn booted log stream --predicate 'subsystem == "com.noahsapps.Boing"'`.
enum BoingLog {
    static let transport = Logger(subsystem: "com.noahsapps.Boing", category: "transport")
    static let app = Logger(subsystem: "com.noahsapps.Boing", category: "app")
}
