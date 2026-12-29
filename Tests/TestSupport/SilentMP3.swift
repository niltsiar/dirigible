import Foundation

/// The bytes of an MP3 with no tag: two silent frames of 417 bytes, MPEG-1 Layer III at 128 kbit/s and
/// 44.1 kHz.
public let silentMP3: Data = {
    let frame = Data([0xFF, 0xFB, 0x90, 0x00]) + Data(count: 413)
    return frame + frame
}()
