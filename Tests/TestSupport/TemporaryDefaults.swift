import Foundation

/// A new, empty preference domain, removed with its file at deinit. Its name is a path, so the plist is in the
/// folder of the test process: a late write leaves no file in the Preferences folder of the user.
public final class TemporaryDefaults {
    /// The name of the domain, for `persistentDomain(forName:)`.
    public let domain: String
    public let defaults: UserDefaults
    public var file: URL { URL(filePath: domain + ".plist") }

    public init() {
        domain = TestTemp.root.appending(path: "defaults-\(UUID().uuidString)").path
        defaults = UserDefaults(suiteName: domain)!
    }

    deinit {
        defaults.removePersistentDomain(forName: domain)
        // The removal writes an empty plist: `synchronize` ends that write before the file goes.
        defaults.synchronize()
        try? FileManager.default.removeItem(at: file)
    }
}
