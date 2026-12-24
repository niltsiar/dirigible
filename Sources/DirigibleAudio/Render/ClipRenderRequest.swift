import DirigibleCore
import Foundation

/// One effect of a render request, in the form that the user asks for (decision 0057). The
/// measure phase of a render turns it into the stored `Effect`.
public enum EffectRequest: Hashable, Sendable {
    /// An effect that needs no measure: the stored form as it is.
    case effect(Effect)
    /// A debleed against the track `reference`, or with nil the one app track of the session, at a
    /// Strength of `decibels` in `Debleed.strengths` (decision 0087 D3). `renderRequest` resolves
    /// it under the package lock into `.effect(.debleed(_:))`, and needs one or more clips for it.
    case debleed(reference: TrackID?, decibels: Int)

    public var kind: Effect.Kind {
        switch self {
        case .effect(let effect): effect.kind
        case .debleed: .debleed
        }
    }
}

/// What a render request asks for: one or more effects, each kind once, in chain order. A stored
/// level enters a render plan as `ClipRenderRequest(stored)`, so the merge, the removal, and the
/// compare of the levels are operations of this type only (decision 0057).
public struct ClipRenderRequest: Hashable, Sendable {
    public let effects: [EffectRequest]
    /// The kinds that the render takes out of the stored levels of each clip. It holds no kind of
    /// `effects`.
    public let removed: Set<Effect.Kind>

    /// The effects of `treatment`, and each kind of `removing` that `treatment` does not hold as a
    /// removal.
    public init(_ treatment: Treatment, removing: Set<Effect.Kind> = []) {
        effects = treatment.effects.map(EffectRequest.effect)
        removed = removing.subtracting(treatment.effects.map(\.kind))
    }

    /// The request of `effects` in chain order, or nil for no effect, two effects of one kind, a
    /// debleed with another kind (decision 0087 D2), or a Strength outside `Debleed.strengths`.
    public init?(_ effects: [EffectRequest]) {
        let kinds = Set(effects.map(\.kind))
        let strengths = effects.allSatisfy { request in
            guard case .debleed(_, let decibels) = request else { return true }
            return Debleed.strengths.contains(decibels)
        }
        guard !effects.isEmpty, kinds.count == effects.count, !kinds.contains(.debleed) || kinds.count == 1, strengths
        else { return nil }
        self.init(sorted: effects.sorted { $0.kind.rawValue < $1.kind.rawValue }, removed: [])
    }

    /// No check: each caller gives effects of distinct kinds in chain order.
    private init(sorted effects: [EffectRequest], removed: Set<Effect.Kind> = []) {
        (self.effects, self.removed) = (effects, removed)
    }

    /// The kinds of the effects.
    var kinds: Set<Effect.Kind> { Set(effects.map(\.kind)) }

    /// The kinds that a render of this request sets or removes.
    var touched: Set<Effect.Kind> { kinds.union(removed) }

    /// The stored level of the effects `stored` in a render of this request that puts the effects of
    /// `kinds` there: each stored effect of a kind that this request does not set or remove, and each
    /// effect of `kinds`. Nil when no effect is left: the level goes.
    func level(_ stored: [Effect], taking kinds: Set<Effect.Kind>) -> ClipRenderRequest? {
        let kept = stored.filter { !touched.contains($0.kind) }.map(EffectRequest.effect)
        let all = (kept + effects.filter { kinds.contains($0.kind) }).sorted { $0.kind.rawValue < $1.kind.rawValue }
        return all.isEmpty ? nil : ClipRenderRequest(sorted: all)
    }

    /// This request with no effect of `kinds`, or nil when no effect is left: the level goes.
    func removing(_ kinds: Set<Effect.Kind>) -> ClipRenderRequest? {
        let kept = effects.filter { !kinds.contains($0.kind) }
        return kept.isEmpty ? nil : ClipRenderRequest(sorted: kept)
    }

    /// This request for a clip whose root file is `root`: its resolved debleed names no recording of the
    /// microphone of `root` (`DebleedReference.sameRecording`). Nil when the debleed has no file left.
    func leavingOut(_ root: FileID) -> ClipRenderRequest? {
        var left: [EffectRequest] = []
        for request in effects {
            guard case .effect(.debleed(let debleed)) = request else {
                left.append(request)
                continue
            }
            let files = debleed.files.filter { !DebleedReference.sameRecording($0, root) }
            guard let kept = Debleed(reference: debleed.reference, decibels: debleed.decibels, files: files) else {
                return nil
            }
            left.append(.effect(.debleed(kept)))
        }
        return ClipRenderRequest(sorted: left, removed: removed)
    }

    /// This request with its debleed resolved on `session` (decision 0087 D3): the reference track
    /// and the reference take files that `DebleedReference.resolve` gives for `clips`, with the take
    /// map from the anchors of `package`. Call it under the package lock, so the session, the
    /// anchors, and the render read one state.
    func resolved(_ clips: [ClipID], in session: Session, package: URL) throws(ClipRenderError) -> ClipRenderRequest {
        var resolved: [EffectRequest] = []
        for request in effects {
            guard case .debleed(let named, let decibels) = request else {
                resolved.append(request)
                continue
            }
            let map = TakeMap.of(session, anchors: TakeAnchors.result(package)).map
            let reference = try DebleedReference.resolve(session, map: map, clips: clips, track: named)
            guard
                let debleed = Debleed(reference: reference.track, decibels: decibels, files: reference.files.map(\.id))
            else { preconditionFailure("a debleed request needs clips and a Strength in Debleed.strengths") }
            resolved.append(.effect(.debleed(debleed)))
        }
        return ClipRenderRequest(sorted: resolved, removed: removed)
    }

    /// The stored form, as the measure phase gives it. Only a resolved request has one.
    var treatment: Treatment {
        Treatment(
            effects.map { request in
                switch request {
                case .effect(let effect): effect
                case .debleed: preconditionFailure("an unresolved debleed request has no stored form")
                }
            })!
    }
}

/// The results of `ClipRenderRequest.leavingOut` for the clips of one plan or render: one run for each
/// request and take file. Each run parses the file names, and thousands of clips can share one take file.
struct OwnRequests {
    private struct Key: Hashable {
        let request: ClipRenderRequest
        let root: FileID
    }

    private var made: [Key: ClipRenderRequest?] = [:]

    mutating func request(_ request: ClipRenderRequest, of root: FileID) -> ClipRenderRequest? {
        let key = Key(request: request, root: root)
        if let known = made[key] { return known }
        let own = request.leavingOut(root)
        made.updateValue(own, forKey: key)
        return own
    }
}
