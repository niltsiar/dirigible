import DirigibleCore
import Foundation

extension Studio {
    /// Checks each pool file off the main actor (decision 0016). The window calls it at focus;
    /// `open`, a finalize, and a play from stopped check too. A package that left its volume
    /// keeps the last state: the check cannot read it. It does not start during a package job,
    /// which renames the clip files (decision 0072).
    public func checkMedia() async {
        guard archiveRun == nil else { return }
        guard let faults = await mediaFaults(session, lock: lock, before: environment.beforeMediaCheck) else { return }
        missingMedia = faults
    }
}

/// The media check of `Studio.checkMedia` and `Studio.exportFaults`, off the main actor, in the
/// package that the lock holds now. Nil when the package left its volume or the process has no
/// free descriptor.
@concurrent nonisolated func mediaFaults(
    _ session: Session, lock: PackageLock, source: ExportSource? = nil, before: @Sendable () async -> Void = {}
) async -> [FileID: MediaFault]? {
    await before()
    guard let package = try? lock.package() else { return nil }
    return try? checkMedia(session, package: package, source: source)
}
