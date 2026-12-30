import DirigibleCore

/// A chain of turns on the main actor: each caller takes the next ticket and runs when `serving`
/// reaches it, so the turns run one at a time in ticket order.
@MainActor final class TurnQueue {
    private var tickets = 0
    private var serving = 0
    private var waiting: [Int: CheckedContinuation<Void, Never>] = [:]

    /// Tests only: the callers that wait for their turn.
    var waiters: Int { waiting.count }

    /// True while a turn runs or waits.
    var isBusy: Bool { serving < tickets }

    /// Takes the next ticket now. The caller waits for it later and ends its turn.
    func ticket() -> Int {
        defer { tickets += 1 }
        return tickets
    }

    func wait(for ticket: Int) async {
        guard ticket != serving else { return }
        await withCheckedContinuation { waiting[ticket] = $0 }
    }

    func end() {
        serving += 1
        waiting.removeValue(forKey: serving)?.resume()
    }

    /// Runs `body` after every turn that took its ticket before this call, or before the caller
    /// took `ticket`. `body` runs in the task of the caller, so no actor hop comes between its end
    /// and the caller.
    func run<T>(ticket: Int? = nil, _ body: () async -> T) async -> T {
        let ticket = ticket ?? self.ticket()
        await wait(for: ticket)
        defer { end() }
        return await body()
    }
}
