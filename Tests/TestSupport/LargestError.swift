/// The larger of two errors, infinity when one is NaN: `max` drops a NaN that comes second.
public func largerError<T: FloatingPoint>(_ a: T, _ b: T) -> T { a.isNaN || b.isNaN ? .infinity : max(a, b) }

extension Sequence where Element: FloatingPoint {
    /// The largest error, infinity when one is NaN, and nil for an empty sequence.
    public func largestError() -> Element? { reduce(nil) { largest, error in largerError(largest ?? error, error) } }
}
