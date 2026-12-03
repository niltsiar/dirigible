import DirigibleAudio
import DirigibleCore
import Foundation

/// The job of a long edit tool call on the files, under the package lock. It does not ripple, it
/// touches clips, and it does not write an unchanged session. A failure gives the text of its body
/// (`EditBodyText`), a cancel included: a cancelled call gets no answer (decision 0049), so no
/// client reads that text.
func runFileEdit<Body: EditBodyText, Value>(
    _ package: URL, path: String, log: () -> DiagnosticLog,
    _ body: (inout Session, PackageLock) throws(Body) -> Value
) throws(ToolError) -> Value {
    do throws(EditFailure<Body>) {
        return try editPackageCore(
            package, ripple: false, touchesClips: true, writeUnchanged: false, log: log, body)
    } catch {
        throw ToolError(error.message(package: path))
    }
}
