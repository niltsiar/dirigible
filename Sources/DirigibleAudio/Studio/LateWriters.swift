import os

/// The device writers of the app that missed the stop limit and still hold audio, also after their
/// window closed (decision 0030). Quit asks while there is one.
public final class LateWriters: Sendable {
    private let writers = OSAllocatedUnfairLock<[DeviceWriter]>(initialState: [])

    public init() {}

    /// The device or app names, sorted, each one time.
    public var names: [String] { Set(writers.withLock { $0.map(\.name) }).sorted() }

    func join(_ writer: DeviceWriter) { writers.withLock { $0.append(writer) } }

    func leave(_ writer: DeviceWriter) { writers.withLock { $0.removeAll { $0 === writer } } }
}

extension Studio {
    /// The names of the writers of the last stop that still hold audio.
    public var lateWriterNames: [String] {
        unfinishedWriters.map(\.writer).filter { $0.finishRecord == nil }.map(\.name).sorted()
    }
}
