import DirigibleCore
import Foundation

extension Studio {
    /// The clipboard of a Copy or a Cut in this studio: the excerpt, the package path, and the
    /// identity of the package (decision 0042). It holds no studio and no lock.
    public func clipboard(of excerpt: Excerpt) -> Clipboard {
        Clipboard(excerpt, package: url, origin: lock.identity)
    }

    /// The identity of the package of this studio (decision 0042). It changes when the disk of the
    /// package went away and the lock takes the package again (decision 0014).
    public var identity: PackageID? { lock.identity }

    /// True for the origin of a clipboard of this package, also of a copy from before such a change.
    public func isOrigin(_ origin: PackageID?) -> Bool { lock.isOrigin(origin) }

    /// The path of the package now, in the form of `url`. `url` follows a rename only at the next
    /// write; the lock follows it at once, and takes a disk that came back (decision 0014). A package
    /// that is gone, or whose disk is away, throws. It reads the file system on a job thread.
    package func packagePath() async -> Result<URL, SessionFileError> {
        await onJobThread(qos: .userInitiated) { [lock] in
            do throws(SessionFileError) {
                return .success(packageIdentity(try lock.package()))
            } catch {
                return .failure(error)
            }
        }
    }

    /// The paste of a clipboard of this package (decision 0042): one `edit` on the main actor, as a
    /// paste of today, with no file I/O. Nil, and no change, for a clipboard of another package:
    /// then the caller runs `pasteAcross`. It owns the origin compare of the app, `isOrigin`, on stored
    /// values.
    public func pasteInPlace(_ clipboard: Clipboard, mode: PasteMode, on target: PasteTarget)
        throws(StudioError) -> (clips: [ClipID], tracks: [TrackID])?
    {
        guard isOrigin(clipboard.origin) else { return nil }
        var failure: PasteError?
        let pasted = try edit(ripple: mode.ripples, name: mode.undoName) { session throws(SessionError) in
            do throws(PasteError) {
                let pasted = try pasteClipboard(
                    clipboard, from: clipboard.package, into: session, in: clipboard.package,
                    identity: clipboard.origin, mode: mode, on: target, freeBytes: { 0 })
                session = pasted.session
                return (pasted.clips, pasted.tracks)
            } catch {
                // The same package copies no file, so the session refuses; another fault changes
                // nothing and goes to the alert.
                guard case .session(let refusal) = error else {
                    failure = error
                    return ([], [])
                }
                throw refusal
            }
        }
        if let failure { throw .paste(failure, source: clipboard.package.deletingPathExtension().lastPathComponent) }
        return pasted
    }

    /// The paste of a clipboard that `pasteInPlace` refused (another package): a blocking run, as an
    /// import (`blockingRun`). The source path is `lock.package()` of `source`, the open studio of
    /// the source package, read here so the run holds no source lock; else the path at the copy.
    /// Then `pasteClipboard` copies or converts the files off the main actor, and the run saves and
    /// records one undo entry. A `mode` that ripples refuses under a pending or split take
    /// (decision 0037). Returns the pasted IDs and the target tracks. A throw changes nothing in
    /// memory; a renamed WAV stays as an unused file (0040).
    public func pasteAcross(
        _ clipboard: Clipboard, from source: Studio?, mode: PasteMode, on target: PasteTarget,
        progress: @escaping @MainActor @Sendable (Double) -> Void
    ) async throws(StudioError) -> (clips: [ClipID], tracks: [TrackID]) {
        let name = clipboard.package.deletingPathExtension().lastPathComponent
        let path: URL
        do throws(SessionFileError) {
            path = try source?.lock.package() ?? clipboard.package
        } catch {
            throw .paste(.sourceMissing(file: clipboard.package.lastPathComponent), source: name)
        }
        // The copy checks that the package at `path` has the origin, which a renewal changes.
        let clipboard =
            source.map { Clipboard(clipboard.excerpt, package: clipboard.package, origin: $0.identity) } ?? clipboard
        let environment = environment
        return try await blockingRun(
            name: name, kind: .paste, cancelled: .paste(.cancelled, source: name), yielded: .pasteYielded(source: name),
            ripple: mode.ripples, undoName: mode.undoName
        ) { session, lock, flags in
            await pasteOffMain(
                clipboard, from: path, into: session, lock: lock, mode: mode, on: target,
                environment: environment, flags: flags, name: name,
                progress: { fraction in Task { @MainActor in progress(fraction) } }
            ).map { ($0.0, $0.1, made: []) }
        }
    }
}

extension PasteMode {
    /// The command of the mode, for the undo entry.
    fileprivate var undoName: History.Name {
        switch self {
        case .over: .paste
        case .insert: .insert
        case .replace: .replace
        case .fill: .fill
        }
    }
}

/// `pasteClipboard` on a utility GCD thread, in the package that `lock` holds now, as
/// `convertImport` runs an import.
@concurrent nonisolated private func pasteOffMain(
    _ clipboard: Clipboard, from source: URL, into session: Session, lock: PackageLock, mode: PasteMode,
    on target: PasteTarget, environment: CaptureEnvironment, flags: ImportFlags, name: String,
    progress: @escaping @Sendable (Double) -> Void
) async -> Result<(Session, (clips: [ClipID], tracks: [TrackID])), StudioError> {
    @Sendable func run() -> Result<(Session, (clips: [ClipID], tracks: [TrackID])), StudioError> {
        dispatchPrecondition(condition: .notOnQueue(.main))
        let package: URL
        do throws(SessionFileError) { package = try lock.package() } catch { return .failure(.file(error)) }
        do throws(PasteError) {
            let pasted = try pasteClipboard(
                clipboard, from: source, into: session, in: package, identity: lock.identity, mode: mode, on: target,
                freeBytes: { environment.freeSpace(lock) }, progress: progress,
                isCancelled: {
                    environment.importStep()
                    return flags.isCancelled
                })
            return .success((pasted.session, (pasted.clips, pasted.tracks)))
        } catch {
            if case .session(let refusal) = error { return .failure(.session(refusal)) }
            return .failure(.paste(error, source: name))
        }
    }
    return await onJobThread(qos: .utility, run)
}
