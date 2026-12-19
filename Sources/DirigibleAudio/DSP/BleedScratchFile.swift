import Foundation

/// A scratch file fault of a bleed run, with the errno of the call.
enum BleedScratchFault: Error, Hashable, Sendable {
    case openFailed(errno: Int32)
    case writeFailed(errno: Int32)
    case readFailed(errno: Int32)
}

/// A scratch file of 32-bit float frames for a bleed run (decision 0087 D11): appended in order, then
/// read in blocks. The memory of a run does not grow with its length. The file goes with the value.
final class BleedScratchFile: BleedBlockSource {
    let path: String
    private let descriptor: Int32
    /// The value removes its file. Else the owner of the folder does.
    private let owned: Bool
    private(set) var frames = 0
    /// The errno of the first read that failed. That read gives 0s, so the owner checks it after a pass.
    private(set) var readFault: Int32?

    /// A new empty file with a unique name in `folder`.
    init(in folder: URL) throws(BleedScratchFault) {
        path = folder.appending(path: "bleed-\(UUID().uuidString).f32").path
        owned = true
        descriptor = open(path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw .openFailed(errno: errno) }
    }

    /// The file at `path`, new and empty when `creating`, else as it is. The value does not remove
    /// it, so another value can open it again on another thread.
    init(path: String, creating: Bool) throws(BleedScratchFault) {
        (self.path, owned) = (path, false)
        descriptor = open(path, creating ? O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC : O_RDONLY | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw .openFailed(errno: errno) }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else {
            let code = errno
            close(descriptor)
            if creating { unlink(path) }
            throw .openFailed(errno: code)
        }
        frames = Int(status.st_size) / 4
    }

    deinit {
        close(descriptor)
        if owned { unlink(path) }
    }

    func append(_ samples: UnsafeBufferPointer<Float>) throws(BleedScratchFault) {
        try write(samples, at: frames)
    }

    /// Writes `samples` at `frame`. Frames past the end that no write covers read as 0.
    func write(_ samples: UnsafeBufferPointer<Float>, at frame: Int) throws(BleedScratchFault) {
        let bytes = UnsafeRawBufferPointer(samples)
        var done = 0
        while done < bytes.count {
            let count = pwrite(descriptor, bytes.baseAddress! + done, bytes.count - done, off_t(4 * frame + done))
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw .writeFailed(errno: errno) }
            done += count
        }
        frames = max(frames, frame + samples.count)
    }

    func read(_ range: Range<Int>, into buffer: UnsafeMutableBufferPointer<Float>) {
        let bytes = UnsafeMutableRawBufferPointer(UnsafeMutableBufferPointer(rebasing: buffer[0..<range.count]))
        var done = 0
        while done < bytes.count {
            let count = pread(
                descriptor, bytes.baseAddress! + done, bytes.count - done, off_t(4 * range.lowerBound + done))
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else {
                readFault = readFault ?? (count == 0 ? EIO : errno)
                UnsafeMutableRawBufferPointer(rebasing: bytes[done...]).initializeMemory(as: UInt8.self, repeating: 0)
                return
            }
            done += count
        }
    }
}

/// The scratch of one direction in two scratch files (decision 0087 D11): the output and the estimate.
struct BleedFileScratch: BleedScratch {
    let error: BleedScratchFile
    let estimate: BleedScratchFile
    /// The first write that failed. The owner checks it after the canceller.
    private(set) var writeFault: BleedScratchFault?

    init(in folder: URL) throws(BleedScratchFault) {
        (error, estimate) = (try BleedScratchFile(in: folder), try BleedScratchFile(in: folder))
    }

    init(error: BleedScratchFile, estimate: BleedScratchFile) { (self.error, self.estimate) = (error, estimate) }

    var frames: Int { error.frames }
    /// The errno of the first read that failed, of either file.
    var readFault: Int32? { error.readFault ?? estimate.readFault }

    func read(_ range: Range<Int>, into buffer: UnsafeMutableBufferPointer<Float>) { error.read(range, into: buffer) }

    func readEstimate(_ range: Range<Int>, into buffer: UnsafeMutableBufferPointer<Float>) {
        estimate.read(range, into: buffer)
    }

    mutating func write(error: UnsafeBufferPointer<Float>, estimate: UnsafeBufferPointer<Float>, at frame: Int) {
        do throws(BleedScratchFault) {
            try self.error.write(error, at: frame)
            try self.estimate.write(estimate, at: frame)
        } catch {
            writeFault = writeFault ?? error
        }
    }
}
