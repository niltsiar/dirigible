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
    private let path: String
    private let descriptor: Int32
    private(set) var frames = 0
    /// The errno of the first read that failed. That read gives 0s, so the owner checks it after a pass.
    private(set) var readFault: Int32?

    /// A new empty file with a unique name in `folder`.
    init(in folder: URL) throws(BleedScratchFault) {
        path = folder.appending(path: "bleed-\(UUID().uuidString).f32").path
        descriptor = open(path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw .openFailed(errno: errno) }
    }

    deinit {
        close(descriptor)
        unlink(path)
    }

    func append(_ samples: UnsafeBufferPointer<Float>) throws(BleedScratchFault) {
        let bytes = UnsafeRawBufferPointer(samples)
        var done = 0
        while done < bytes.count {
            let count = pwrite(descriptor, bytes.baseAddress! + done, bytes.count - done, off_t(4 * frames + done))
            guard count > 0 else { throw .writeFailed(errno: errno) }
            done += count
        }
        frames += samples.count
    }

    func read(_ range: Range<Int>, into buffer: UnsafeMutableBufferPointer<Float>) {
        let bytes = UnsafeMutableRawBufferPointer(UnsafeMutableBufferPointer(rebasing: buffer[0..<range.count]))
        var done = 0
        while done < bytes.count {
            let count = pread(
                descriptor, bytes.baseAddress! + done, bytes.count - done, off_t(4 * range.lowerBound + done))
            guard count > 0 else {
                readFault = readFault ?? (count == 0 ? EIO : errno)
                UnsafeMutableRawBufferPointer(rebasing: bytes[done...]).initializeMemory(as: UInt8.self, repeating: 0)
                return
            }
            done += count
        }
    }
}
