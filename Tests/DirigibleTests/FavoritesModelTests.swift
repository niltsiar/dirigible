import DirigibleAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp

/// The Favorites store in the app (F23, decision 0081): no store in a test app, the read of a missing
/// or damaged store, the reload after a write, and the window texts.
@Suite(.serialized) @MainActor struct FavoritesModelTests {
    let folder: TemporaryFolder
    /// A store with one empty bin "Favorites".
    let store: URL

    init() throws {
        folder = try TemporaryFolder()
        store = folder.url.appending(path: "Favorites.dirigible")
        try Self.writeStore(at: store)
    }

    /// Writes a store with one empty bin "Favorites" at `store`.
    static func writeStore(at store: URL) throws {
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        var session = Session(sampleRate: 48_000)
        _ = try session.addBin(named: "Favorites")
        try session.write(to: store)
    }

    var empty: FavoritesModel.State { .loaded(Session(sampleRate: 48_000)) }

    /// C38: a `session.xml` that does not parse gives the fault state and no list; a later reload
    /// of a good store gives the list again.
    @Test func damagedStoreShowsItsFault() async throws {
        let model = FavoritesModel(store: store)
        try Data("not a session".utf8).write(to: store.appending(path: "session.xml"))

        await model.reload()

        #expect(model.state == .fault(.favoritesDamaged(.malformedXML)) && model.bins.isEmpty)
        try Self.writeStore(at: store)
        await model.reload()
        #expect(model.bins.map(\.name) == ["Favorites"], "a later reload shows the list again")
    }
}
