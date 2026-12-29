import DirigibleAudio
import DirigibleCore

extension AppDelegate {
    /// The open studio of the package with `identity` (decision 0042), for the source path of a
    /// paste. Nil for a nil identity: a package with no identity never matches another one. An identity
    /// of now wins over one of an earlier mount, whose device number another disk can have.
    func studio(of identity: PackageID?) -> Studio? {
        let studios = windows.values.compactMap(\.studio)
        return studios.first { PackageID.same($0.identity, identity) } ?? studios.first { $0.isOrigin(identity) }
    }
}
