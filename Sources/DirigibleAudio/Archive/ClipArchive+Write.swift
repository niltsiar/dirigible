import AVFoundation
import AudioToolbox
import DirigibleCore
import Foundation

/// Releases the blocks that the codec allocated past the end of a new file, then flushes the file
/// to the disk. On APFS a truncate to the same size keeps those blocks, and a truncate one byte up
/// and back releases them (probe 2026-11-25: up to 16 MB after a file over 64 MB). Returns the byte
/// size of the file.
func flushNew(_ url: URL, name: String) throws(ClipArchiveFault) -> off_t {
    let descriptor = open(url.path, O_WRONLY | O_NOFOLLOW | O_CLOEXEC)
    var info = stat()
    let code: Int32? =
        if descriptor < 0 {
            errno
        } else if fstat(descriptor, &info) != 0 || ftruncate(descriptor, info.st_size + 1) != 0
            || ftruncate(descriptor, info.st_size) != 0
        {
            errno
        } else {
            fullFlush(descriptor)
        }
    if descriptor >= 0 { close(descriptor) }
    if let code {
        unlink(url.path)
        throw .write(file: name, errno: code)
    }
    return info.st_size
}

/// Moves the checked temporary file to its name, never over an item. `remove` flushes the folder.
func rename(_ temporary: URL, to target: URL, name: String) throws(ClipArchiveFault) {
    do throws(ExportError) {
        try moveNew(temporary, to: target)
    } catch {
        unlink(temporary.path)
        if case .moveFailed(let code) = error { throw .write(file: name, errno: code) }
        throw .nameTaken(path: name)
    }
}

/// Checks that the target on disk opens with `frames` and has `size` bytes, flushes the folder,
/// unlinks the source, and flushes the folder again. The first flush puts the name of the target on
/// the disk, also for a target of an earlier job. A cut FLAC opens with its STREAMINFO length, so
/// only the size shows the cut.
func remove(
    _ source: URL, name: String, keeping target: URL, frames: Int, size: off_t,
    after: (ClipArchiveStep, URL) -> Bool, flush: (String) -> Int32?
) throws(ClipArchiveFault) -> Bool {
    guard (try? AVAudioFile(forReading: target).length) == AVAudioFramePosition(frames),
        (try? byteSize(of: target, name: name)) == size
    else { throw .mismatch(path: name) }
    let folder = source.deletingLastPathComponent().path
    if let code = flush(folder) { throw .write(file: name, errno: code) }
    guard unlink(source.path) == 0 else { throw .write(file: name, errno: errno) }
    if let code = flush(folder) { throw .write(file: name, errno: code) }
    return after(.removed, target)
}

/// The fault of a clip writer with `code` of `clipWriteFault`: an errno is a fault of the disk at
/// the write of `file`, and stops the job. A status of the codec is `.mismatch` of `source`.
func writerFault(_ code: Int32, file: String, source: String) -> ClipArchiveFault {
    (1...ELAST).contains(code) ? .write(file: file, errno: code) : .mismatch(path: source)
}

/// A new FLAC file through `ExtAudioFile` with the Apple encoder, 24-bit source data, and the packed
/// 24-bit client format. Each fault is a `writerFault`.
final class FLACWriter {
    private var file: ExtAudioFileRef?
    private let name: String

    init(url: URL, name: String, rate: Int, channels: Int) throws(ClipArchiveFault) {
        self.name = name
        // The claim never follows a link and never takes an item that is there.
        let claim = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard claim >= 0 else { throw .write(file: name, errno: errno) }
        Darwin.close(claim)
        var format = AudioStreamBasicDescription()
        format.mSampleRate = Double(rate)
        format.mFormatID = kAudioFormatFLAC
        format.mFormatFlags = UInt32(kAppleLosslessFormatFlag_24BitSourceData)
        format.mChannelsPerFrame = UInt32(channels)
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let refusal = clipWriteFault { AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, 0, nil, &size, &format) }
        if let refusal { throw writerFault(refusal, file: name, source: name) }
        let fault = clipWriteFault {
            ExtAudioFileCreateWithURL(
                url as CFURL, kAudioFileFLACType, &format, nil, AudioFileFlags.eraseFile.rawValue, &file)
        }
        if let fault { throw writerFault(fault, file: name, source: name) }
        guard let file else { throw .mismatch(path: name) }
        var client = packed24(rate: rate, channels: channels)
        let clientFault = clipWriteFault {
            ExtAudioFileSetProperty(
                file, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout.size(ofValue: client)), &client)
        }
        if let clientFault { throw writerFault(clientFault, file: name, source: name) }
    }

    deinit {
        if let file { ExtAudioFileDispose(file) }
    }

    func write(_ list: inout AudioBufferList, frames: UInt32) throws(ClipArchiveFault) {
        guard let file else { return }
        if let fault = clipWriteFault({ ExtAudioFileWrite(file, frames, &list) }) {
            throw writerFault(fault, file: name, source: name)
        }
    }

    /// Writes STREAMINFO and closes the file.
    func close() throws(ClipArchiveFault) {
        guard let file else { return }
        self.file = nil
        if let fault = clipWriteFault({ ExtAudioFileDispose(file) }) {
            throw writerFault(fault, file: name, source: name)
        }
    }
}
