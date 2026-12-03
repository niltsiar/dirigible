import DirigibleAudio
import DirigibleCore
import Foundation

/// The job of a long edit tool call on the files, under the package lock: Level, Duck, Ride,
/// Match, Transcribe, and ClipRender. It does not ripple and it touches clips. A failure gives the
/// text of its body (`EditBodyText`), a cancel included: a cancelled call gets no answer
/// (decision 0049), so no client reads that text. `SyncWork` keeps its own copy.
func runFileEdit<Body: EditBodyText, Value>(
    _ package: URL, path: String, control: CallControl,
    _ body: (inout Session, PackageLock) throws(Body) -> Value
) throws(ToolError) -> Value {
    do throws(EditFailure<Body>) {
        return try editPackageCore(
            package, ripple: false, touchesClips: true, writeUnchanged: false, log: control.log, body)
    } catch {
        throw ToolError(error.message(package: path))
    }
}
