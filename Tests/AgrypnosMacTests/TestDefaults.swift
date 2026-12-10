import Foundation

/// A throwaway preferences suite stored under the temporary directory: an absolute suite name keeps
/// the plist out of ~/Library/Preferences, where every test run used to leave one file per runtime.
final class TestDefaults {
    let name: String
    let defaults: UserDefaults

    init(_ prefix: String) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("agrypnos-tests")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        name = directory.appendingPathComponent(prefix + UUID().uuidString).path
        defaults = UserDefaults(suiteName: name)!
    }

    deinit {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(atPath: name + ".plist")
    }
}
