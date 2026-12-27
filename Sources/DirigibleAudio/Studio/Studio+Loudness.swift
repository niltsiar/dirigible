import DirigibleCore
import Foundation

extension Studio {
    /// The loudness of each clip of `clips` in the session of now, for an agent `loudness`
    /// (decision 0049). It is a read of `readMix`, with its thread, its `progress`, and its throws:
    /// `.busy`, `.readYielded` after a take start, `.readClosed` after `settle()`, and `.archived`
    /// (decision 0072). A cancel of the caller stops it at the next block: then it throws
    /// `.loudnessRead(ECANCELED)`.
    public func measureLoudness(
        _ clips: [Clip], progress: @escaping @MainActor @Sendable (Double) -> Void = { _ in }
    ) async throws(StudioError) -> [(loudness: Loudness, fault: MediaFault?)] {
        let result: Result<[(loudness: Loudness, fault: MediaFault?)], POSIXError>
        do throws(StudioError) {
            result = try await readMix(progress: progress) { session, package, progress, isCancelled in
                Result { () throws(POSIXError) in
                    try clipsLoudness(
                        clips, in: session, package: package, progress: progress, isCancelled: isCancelled)
                }
            }
        } catch {
            // A package that left its volume reads as a missing folder.
            if case .file = error { throw .loudnessRead(ENOENT) }
            throw error
        }
        do throws(POSIXError) { return try result.get() } catch { throw .loudnessRead(error.code.rawValue) }
    }
}
