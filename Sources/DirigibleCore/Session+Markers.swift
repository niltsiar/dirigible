/// The markers, and the take that runs or waits for finalize.
extension Session {
    /// The markers by position, then by ID: the order of the session file, the overview, and the chapters.
    public var sortedMarkers: [Marker] { markers.values.sorted { ($0.position, $0.id) < ($1.position, $1.id) } }

    /// Adds the marker, or replaces the marker with its ID. It refuses a URL over
    /// `Marker.maximumURLBytes` UTF-8 bytes.
    public mutating func setMarker(_ marker: Marker) throws(SessionError) {
        try Self.checkText(marker.id.rawValue, marker.name)
        guard marker.position.isInRange else { throw .frameOutOfRange }
        guard (marker.url?.text.utf8.count ?? 0) <= Marker.maximumURLBytes else { throw .markerURLTooLong }
        markers[marker.id] = marker
    }

    public mutating func removeMarker(_ id: MarkerID) throws(SessionError) {
        guard markers.removeValue(forKey: id) != nil else { throw .unknownMarker(id) }
    }

    /// Nil removes the recording.
    public mutating func setRecording(_ recording: Recording?) throws(SessionError) {
        if let recording, !Recording.takes.contains(recording.take) { throw .takeOutOfRange(recording.take) }
        if let recording, !recording.playheadFrame.isInRange { throw .frameOutOfRange }
        if let recording, let end = recording.range?.end, !end.isInRange || end <= recording.playheadFrame {
            throw .frameOutOfRange
        }
        if let missing = recording?.armedTracks.first(where: { track($0) == nil }) {
            throw .unknownTrack(missing)
        }
        self.recording = recording
    }
}
