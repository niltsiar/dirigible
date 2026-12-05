/// The only calls that change the files of the tracks (decision 0082). Each one sends to the
/// second copy first, so a session write error or hang never holds back a call that the copy has.
extension DeviceWriter {
    func writeRecord(_ record: InputRecord) -> Bool {
        copy?.send(.write(record))
        return tracks.write(record)
    }

    func endSegments() {
        copy?.send(.endSegment)
        tracks.endSegment()
    }

    func useChannels(_ channels: [Int]) -> Bool {
        copy?.send(.useChannels(channels))
        return tracks.use(channels: channels)
    }

    func useDevice(_ device: InputDevice) {
        copy?.send(.use(device))
        tracks.use(device)
    }
}
