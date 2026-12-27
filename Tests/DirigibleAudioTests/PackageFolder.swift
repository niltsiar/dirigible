import Foundation
import Testing

/// Gives each test case a folder for its fixture packages, and removes the folder when the case ends.
/// A debleed package holds 100 s of audio or more, so packages that stay to the process exit fill the disk.
struct PackageFolder: SuiteTrait, TestTrait, TestScoping {
    @TaskLocal static var url: URL?
    let isRecursive = true

    func provideScope(
        for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void
    ) async throws {
        let folder = try TemporaryFolder()
        try await Self.$url.withValue(folder.url) { try await function() }
        withExtendedLifetime(folder) {}
    }
}

extension Trait where Self == PackageFolder {
    static var packageFolder: Self { Self() }
}
