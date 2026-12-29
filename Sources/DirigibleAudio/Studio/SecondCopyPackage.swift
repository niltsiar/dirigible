import DirigibleCore
import Foundation
import os

/// The copy package `<session name> take <n>.dirigible` of one take (decision 0082). The first
/// segment open of any copy writer makes it; it holds the `PackageLock` of the copy until the last
/// of its copy writers calls `writerEnded()`.
final class SecondCopyPackage: Sendable {
    /// The make steps, in order. A failed step runs again at the next open; the steps before it
    /// do not.
    private enum Step: Int, CaseIterable {
        case folder, lock, session, capture, flush

        var name: String {
            switch self {
            case .folder: "folder"
            case .lock: "lock"
            case .session: "session.xml"
            case .capture: "Capture"
            case .flush: "flush"
            }
        }
    }

    private struct State {
        var url: URL?
        var done = 0
        var lock: PackageLock?
        var writers: Int
    }

    private let folder: URL
    private let name: String
    private let session: Session
    private let fault: (@Sendable (String) -> Int32?)?
    private let state: OSAllocatedUnfairLock<State>
    private let makeQueue: DispatchQueue

    /// `session` is the session of the take with `<recording>`; `writers` is the count of copy
    /// writers of the take. `fault` gives an errno for a step name (tests only).
    init(
        folder: URL, sessionName: String, take: Int, session: Session, writers: Int,
        fault: (@Sendable (String) -> Int32?)?
    ) {
        self.folder = folder
        name = "\(sessionName) take \(take)"
        self.session = session
        self.fault = fault
        state = OSAllocatedUnfairLock(initialState: State(writers: writers))
        makeQueue = DispatchQueue(label: "Dirigible.SecondCopyPackage")
    }

    /// The package path, nil until its folder exists.
    var url: URL? { state.withLock { $0.url } }

    /// The `TakeFiles` folder of each copy writer: the `Capture/` folder of the package, after the
    /// make steps that did not complete. A step error throws `.writeFailed(step:errno:)`.
    func captureFolder() throws(SessionFileError) -> URL {
        let result: Result<URL, SessionFileError> = makeQueue.sync {
            do throws(SessionFileError) { return .success(try make()) } catch { return .failure(error) }
        }
        return try result.get()
    }

    /// Copy queue: the last copy writer reads the package path once more, so that a rename after
    /// the last flush is in the outcome, then drops the lock, outside the state lock.
    func writerEnded() {
        let last = state.withLock { state -> PackageLock? in
            state.writers -= 1
            guard state.writers == 0 else { return nil }
            defer { state.lock = nil }
            return state.lock
        }
        // The lock is released when `last` goes, after this read.
        if let last { _ = try? follow(last) }
    }

    /// Make queue only.
    private func make() throws(SessionFileError) -> URL {
        let (done, held) = state.withLock { ($0.done, $0.lock) }
        var lock = held
        for step in Step.allCases.dropFirst(done) {
            if let code = fault?(step.name) { throw .writeFailed(step: step.name, errno: code) }
            switch step {
            case .folder:
                let url = try makeFolder()
                state.withLock { $0.url = url }
            case .lock:
                do throws(SessionFileError) {
                    let made = try PackageLock(try path())
                    lock = made
                    state.withLock { $0.lock = made }
                } catch { throw .writeFailed(step: step.name, errno: error.captureStatus) }
            case .session:
                guard let lock else { throw .writeFailed(step: step.name, errno: ENOENT) }
                let copy: Session
                do throws(SessionError) {
                    copy = try secondCopySession(of: session)
                } catch { throw .writeFailed(step: step.name, errno: EINVAL) }
                do throws(SessionFileError) {
                    try copy.write(under: lock, backups: .none)
                } catch { throw .writeFailed(step: step.name, errno: error.captureStatus) }
            case .capture:
                guard mkdir(try path().appending(path: captureFolderName).path, 0o755) == 0 else {
                    throw .writeFailed(step: step.name, errno: errno)
                }
            case .flush:
                for flushed in [try path(), folder] {
                    if let code = fullFlush(path: flushed.path) { throw .writeFailed(step: step.name, errno: code) }
                }
            }
            state.withLock { $0.done = step.rawValue + 1 }
        }
        return try path().appending(path: captureFolderName)
    }

    /// The package path: where its lock is now, else the last stored path. A package that left the
    /// volume of its lock, as at a disk detach, or that is in a Trash folder, gets a new lock when
    /// a package is at the stored path with its `session.xml`. The lock itself takes a returned package
    /// only with the same bytes (`PackageLock.renew`). When it refuses, this rule takes the package.
    private func path() throws(SessionFileError) -> URL {
        let (url, lock) = state.withLock { ($0.url, $0.lock) }
        guard let lock else {
            guard let url else { throw .writeFailed(step: Step.folder.name, errno: ENOENT) }
            return url
        }
        do throws(SessionFileError) {
            return try follow(lock)
        } catch {
            guard error == .packageMoved, let url,
                FileManager.default.fileExists(atPath: url.appending(path: "session.xml").path)
            else { throw error }
            let back = try PackageLock(url)
            // The old lock is released when the returned value goes, after the state lock.
            _ = state.withLock { state -> PackageLock? in
                defer { state.lock = back }
                return state.lock
            }
            return url
        }
    }

    /// The path where `lock` is now. A path in a Trash folder throws `.packageMoved`. A renamed
    /// package goes into `state.url`, for the outcome and for a new lock after a detach.
    private func follow(_ lock: PackageLock) throws(SessionFileError) -> URL {
        let followed = try lock.package()
        if inTrashFolder(followed) { throw .packageMoved }
        // `F_GETPATH` gives `/private/var` for `/var`: only another identity is a rename.
        if url.map(packageIdentity) != packageIdentity(followed) { state.withLock { $0.url = followed } }
        return followed
    }

    /// `mkdir` of the first free name: the name, then ` 2` to ` 99`. It never makes the copy folder.
    private func makeFolder() throws(SessionFileError) -> URL {
        for number in [nil] + (2...99).map(Optional.some) {
            let url = folder.appending(path: "\(name)\(number.map { " \($0)" } ?? "").dirigible")
            if mkdir(url.path, 0o755) == 0 { return url }
            guard errno == EEXIST else { throw .writeFailed(step: Step.folder.name, errno: errno) }
        }
        throw .writeFailed(step: Step.folder.name, errno: EEXIST)
    }
}

/// True when a folder of `url` is a Trash folder: `.Trash` of a home folder or `.Trashes` of a
/// volume, where Move to Trash puts an item.
func inTrashFolder(_ url: URL) -> Bool { url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" } }

/// The session of a copy package: the session rate, the armed tracks of `<recording>` with their
/// names, layouts, and routes, and the `<recording>` element.
func secondCopySession(of session: Session) throws(SessionError) -> Session {
    var copy = Session(sampleRate: session.sampleRate)
    for id in session.recording?.armedTracks ?? [] {
        guard let track = session.track(id) else { throw .unknownTrack(id) }
        try copy.addTrack(id, name: track.name, layout: track.layout)
        try copy.setRoute(track.route, track: id)
    }
    try copy.setRecording(session.recording)
    return copy
}
