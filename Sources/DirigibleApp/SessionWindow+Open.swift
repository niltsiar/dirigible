import DirigibleAudio

/// The open of a session window.
extension SessionWindow {
    /// Opens the package off the main actor (`Studio.open` runs the recovery). A window that closed before its open
    /// started opens nothing.
    func open(recovering: Bool) {
        if case .closed = phase { return }
        self.recovering = recovering
        phase = .opening
        opening = Task {
            do throws(StudioError) {
                let studio = try await openStudio()
                if case .closing(_, let reopens) = phase {
                    phase = .closing(studio, reopens: reopens)
                    return
                }
                adopt(studio)
            } catch {
                if case .closing = phase { return }
                phase = .failed(error)
            }
        }
    }

    /// A read of a closed window or a `dirigible` command can hold the package lock for a moment, so a
    /// locked package gets 100 tries, for about 5 s. A close of this window or a Quit ends them.
    private func openStudio() async throws(StudioError) -> Studio {
        var tries = 1
        while true {
            do throws(StudioError) {
                return try await Studio.open(
                    url, recordings: recordings, peakCache: app?.peakCache, log: app?.log ?? .disabled)
            } catch {
                guard error == .locked, tries < 100 else { throw error }
            }
            tries += 1
            await lockWait()
            guard case .opening = phase, app?.terminating != true else { throw .locked }
        }
    }
}
