import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The reads of a model file of the user in `ModelFileCheck` (decision 0065, D8): only a regular
/// file opens, a stop ends a hash at the next chunk, the helper reads the file that `run` opened,
/// a record of another check version runs the helper, and a helper ends when its parent exits.
struct ModelFileReadTests {
    typealias Check = ModelFileCheckTests

    let folder: TemporaryFolder
    let model: URL

    init() throws {
        folder = try TemporaryFolder()
        model = folder.url.appending(path: "model.bin")
        try Data("abc".utf8).write(to: model)
    }

    /// The helper gets `-` as its path and the file that `run` opened as its standard input, so a
    /// rename over the path after the open cannot give the helper other bytes.
    @Test func theHelperReadsTheOpenFileOnItsStandardInput() async throws {
        let (arguments, input) = (folder.url.appending(path: "arguments"), folder.url.appending(path: "input"))
        let helper = try stub(
            "echo \"$@\" > '\(arguments.path)'; if [ \"$3\" = - ]; then cat > '\(input.path)'; fi; "
                + "echo '\(Check.passLine)'")

        let result = await Check.run(model, helper: helper)

        #expect(result.map(\.source) == .success(.file(PassedModelFile(sha256: Check.abc, facts: Check.facts))))
        #expect(try String(contentsOf: arguments, encoding: .utf8) == "model check -\n")
        #expect(try Data(contentsOf: input) == Data("abc".utf8))
    }

    #if DEBUG
        /// The job reads the file in the app a counted number of times (decision 0065 D8): a check reads
        /// it once, with a helper and with a kept record, and the helper reads its own copy of the
        /// open file on its standard input.
        @Test(arguments: [false, true]) func aCheckReadsTheFileOnceInTheApp(kept: Bool) async throws {
            let helper = try stub("cat > /dev/null; echo '\(Check.passLine)'")
            let record = PassedModelFile(sha256: Check.abc, facts: Check.facts)

            let result = await Check.run(model, helper: helper, passed: kept ? record : nil)

            #expect(try result.get().file?.bytesRead == 3)
        }
    #endif

    private func stub(_ body: String) throws -> URL { try Check.stub(body, in: folder.url) }
}
