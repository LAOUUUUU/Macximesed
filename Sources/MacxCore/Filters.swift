import Foundation

/// The ⌘F filters on the Apps and Startup items pages: case-insensitive, and an empty query keeps everything.
extension AppScanner {
    public static func matching(_ apps: [AppInfo], query: String) -> [AppInfo] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return apps }
        return apps.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.bundleID.localizedCaseInsensitiveContains(q) }
    }
}

extension PersistenceItem {
    /// Its label, where it lives, or the program it runs.
    public func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return [label, path, program].compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(q) }
    }
}
