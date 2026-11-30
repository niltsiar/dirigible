import CoreAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The test `DeviceHAL`: a device set that a test can change, the inputs of each attach, and
/// the inputs that a clean detach ended, into which no producer sends. Object IDs start at 1 in
/// the order of `devices`.
final class TestHAL: @unchecked Sendable {
    private let lock = NSLock()
    private var devices: [String: InputDevice] = [:]
    private var present: [String: (id: AudioObjectID, device: InputDevice)] = [:]
    private var tries: [String: [DeviceInput]] = [:]
    private var attached: [String: [DeviceInput]] = [:]
    private var capacities: [String: [Int]] = [:]
    /// The inputs into which no producer sends: each clean detach, and also a detach that then
    /// failed because a producer did not stop in 1 s.
    private var detached: Set<ObjectIdentifier> = []
    private var producers: [String: [SyntheticInput]] = [:]
    private var detachResult = true
    private var failure: @Sendable (_ uid: String, _ try: Int) -> HALError? = { _, _ in nil }
    private var live: Set<String> = []
    private var lookUpGate: AsyncGate?
    private var attachGate: DispatchSemaphore?
    private var detachGate: Gate?
    private var log: [String: [Event]] = [:]
    // App sources (decision 0030): the found app of each bundle ID, its name, the tap layout,
    // the aggregate of each tap, and the HAL calls in order.
    private var apps: [String: AppFound] = [:]
    private var names: [String: String] = [:]
    private var tapLayouts: [String: [Int]] = [:]
    private var aggregates: [AudioObjectID: String] = [:]
    private var nextAggregate = AudioObjectID(1000)
    private var failingTeardown: String?
    private var attachDelays: [String: Duration] = [:]
    /// The attach hold of each UID, and the attach calls that waited in it.
    private var deviceGates: [String: DispatchSemaphore] = [:]
    private var heldAttaches: [String: Int] = [:]
    private var callLog: [String] = []
    private var tapAccessStatus: [String: OSStatus] = [:]
    private var tapGate: DispatchSemaphore?
    /// The output devices that left the device list (`deviceExists` is false for them).
    private var goneDevices: Set<String> = []
    // Listen appearances (decision 0044): the inputs of each attach call, the error of each call,
    // the detach result, and the detach calls.
    private var listenTries: [String: [ListenInput]] = [:]
    private var listenFailure: @Sendable (_ uid: String, _ try: Int) -> HALError? = { _, _ in nil }
    /// The hold of each listen attach after the first of its UID.
    private var listenRetryGate: DispatchSemaphore?
    private var listenDetachResult = true
    /// The nominal rate that a listen attach reads after its listener adds, by UID.
    private var listenRates: [String: Double] = [:]
    private var virtualDevices: Set<String> = []
    /// The aggregate inputs: the active subdevices of each, and which of them are virtual.
    private var aggregateInputs: [String: (subdevices: [AudioObjectID], virtual: Set<AudioObjectID>)] = [:]
    /// The aggregate that the next listen attach of a UID makes current: a change before its adds.
    private var attachAggregates: [String: (subdevices: [AudioObjectID], virtual: Set<AudioObjectID>)] = [:]
    private var listenDetaches: [String: Int] = [:]
    let watchers = DeviceListWatchers()

    init(_ devices: [InputDevice]) {
        for (index, device) in devices.enumerated() {
            self.devices[device.uid] = device
            present[device.uid] = (AudioObjectID(index + 1), device)
        }
    }

    var hal: DeviceHAL {
        DeviceHAL(
            lookUp: { [self] uid in lookUp(uid) },
            attach: { [self] input throws(HALError) in try attach(input) },
            watchDevices: { [watchers] writer in watchers.watch(writer) },
            attachListen: { [self] input throws(HALError) in try attachListen(input) },
            lookUpApp: { [self] bundleID, _ in
                lock.withLock {
                    callLog.append("lookUpApp \(bundleID)")
                    return apps[bundleID]
                }
            },
            makeTap: { [self] found, _ in makeTap(found) },
            tapAccess: { [self] processes, _ in
                lock.withLock {
                    let app = apps.first { $0.value.key.processes == processes }
                    callLog.append("tapAccess \(app?.value.device.uid ?? "\(processes)")")
                    return app.flatMap { tapAccessStatus[$0.key] } ?? noErr
                }
            },
            appName: { [self] bundleID in lock.withLock { names[bundleID] ?? bundleID } },
            deviceExists: { [self] uid in lock.withLock { !goneDevices.contains(uid) } },
            loopback: { [self] id in
                lock.withLock {
                    guard let uid = present.first(where: { $0.value.id == id })?.key else { return .devices([]) }
                    if virtualDevices.contains(uid) { return .devices([id]) }
                    guard let (subdevices, virtual) = aggregateInputs[uid] else { return .devices([]) }
                    return loopbackDevices(
                        id,
                        transport: {
                            $0 == id
                                ? kAudioDeviceTransportTypeAggregate
                                : virtual.contains($0) ? kAudioDeviceTransportTypeVirtual : kAudioDeviceTransportTypeUSB
                        }, subdevices: { $0 == id ? subdevices : nil })
                }
            })
    }

    /// A tap aggregate with the facts of `found`, or of its tap layout, and a teardown that logs
    /// its two steps. With `failTeardown("aggregate")` they return an error; every step runs.
    private func makeTap(_ found: AppFound) -> (id: AudioObjectID, device: InputDevice, teardown: Detach) {
        // A held tap waits as an attach waits while the System Audio Recording prompt shows.
        // No limit: the writer queue has no test, so an issue there names no test (waits-and-limits.md).
        lock.withLock { tapGate }?.wait()
        let uid = found.device.uid
        let (id, layout) = lock.withLock {
            nextAggregate += 1
            aggregates[nextAggregate] = uid
            callLog.append("makeTap \(uid)")
            return (nextAggregate, tapLayouts[uid] ?? found.device.channelsPerBuffer)
        }
        let device = InputDevice(
            uid: "com.delineas.dirigible.tap.\(id)", name: "Tap", nominalRate: found.device.nominalRate,
            availableRates: found.device.availableRates, channelsPerBuffer: layout, latency: found.device.latency)!
        watchers.aggregateChanged()
        let teardown: Detach = { [self] in
            defer { watchers.aggregateChanged() }
            return lock.withLock {
                callLog.append("destroyAggregate \(uid)")
                callLog.append("destroyTap \(uid)")
                return failingTeardown != "aggregate" && failingTeardown != "tap"
            }
        }
        return (id, device, teardown)
    }

    private func lookUp(_ uid: String) -> (id: AudioObjectID, device: InputDevice)? {
        lock.withLock { present[uid] }
    }

    /// The step before the lookup of a take start (`CaptureEnvironment.beforeLookUp`): after
    /// `holdLookUps`, the first start waits here in an `AsyncGate` until `releaseLookUps`.
    func beforeLookUp() async { await lock.withLock { lookUpGate }?.wait() }

    private func attach(_ input: DeviceInput) throws(HALError) -> Detach {
        lock.withLock { attachGate }?.wait()
        let deviceGate = lock.withLock { () -> DispatchSemaphore? in
            let uid = present.first { $0.value.id == input.id }?.key ?? aggregates[input.id] ?? ""
            guard let gate = deviceGates[uid] else { return nil }
            heldAttaches[uid, default: 0] += 1
            return gate
        }
        deviceGate?.wait()
        let delay = lock.withLock {
            attachDelays[present.first { $0.value.id == input.id }?.key ?? aggregates[input.id] ?? ""] ?? .zero
        }
        if delay > .zero { usleep(UInt32(delay / .microseconds(1))) }
        let (uid, error, live) = lock.withLock {
            let uid = present.first { $0.value.id == input.id }?.key ?? aggregates[input.id] ?? "id \(input.id)"
            tries[uid, default: []].append(input)
            return (uid, failure(uid, tries[uid]!.count), self.live.contains(uid))
        }
        if live { return try DeviceHAL.live.attach(input) }
        if let error { throw error }
        lock.withLock {
            callLog.append("attach \(uid)")
            attached[uid, default: []].append(input)
            capacities[uid, default: []].append(input.ring.capacity)
            log[uid, default: []].append(.attach(input))
        }
        return { [self] in
            lock.withLock { detachGate }?.waitOnce()
            // The mark and the producer list are one step: a producer that is not in the list
            // sees the mark before it sends.
            let (running, clean) = lock.withLock {
                callLog.append("detach \(uid)")
                let clean = detachResult && failingTeardown != "detach"
                if clean { detached.insert(ObjectIdentifier(input)) }
                return (self.producers[uid] ?? [], clean)
            }
            // Every producer stops, also after a stop that timed out.
            guard clean, running.map({ $0.stop(input) }).allSatisfy({ $0 }) else { return false }
            lock.withLock { log[uid, default: []].append(.detach(input)) }
            return true
        }
    }

    /// A listen attach of 512-frame blocks at the rate of `listenRate`, else the nominal rate.
    /// Its detach returns the result of `listenDetach`.
    private func attachListen(_ input: ListenInput) throws(HALError) -> (inputBlock: Int, rate: Double, detach: Detach)
    {
        let retryGate = lock.withLock { () -> DispatchSemaphore? in
            let uid = present.first { $0.value.id == input.id }?.key ?? "id \(input.id)"
            return listenTries[uid] == nil ? nil : listenRetryGate
        }
        retryGate?.wait()
        let (uid, rate, error) = lock.withLock {
            let entry = present.first { $0.value.id == input.id }
            let uid = entry?.key ?? "id \(input.id)"
            listenTries[uid, default: []].append(input)
            if let aggregate = attachAggregates.removeValue(forKey: uid) { aggregateInputs[uid] = aggregate }
            let rate = listenRates[uid] ?? entry?.value.device.nominalRate ?? 48_000
            return (uid, rate, listenFailure(uid, listenTries[uid]!.count))
        }
        if let error { throw error }
        lock.withLock { callLog.append("listen \(uid)") }
        return (
            512, rate,
            { [self] in
                lock.withLock {
                    callLog.append("unlisten \(uid)")
                    listenDetaches[uid, default: 0] += 1
                    return listenDetachResult
                }
            }
        )
    }

    /// The inputs of each listen attach call of `uid`, also the calls that threw.
    func listenTries(_ uid: String) -> [ListenInput] { lock.withLock { listenTries[uid] ?? [] } }

    /// The listen detach calls of `uid`.
    func listenDetaches(_ uid: String) -> Int { lock.withLock { listenDetaches[uid] ?? 0 } }

    /// The error of each listen attach call, from the UID and the 1-based count of its calls.
    func failListen(_ rule: @escaping @Sendable (_ uid: String, _ try: Int) -> HALError?) {
        lock.withLock { listenFailure = rule }
    }

    /// The listen attaches of a UID after its first wait until `releaseListenRetries`, with no
    /// limit: each Listener makes one retry however long the test waits, so its keep limit cannot
    /// end the retries. The test releases them in a `defer`.
    func holdListenRetries() { lock.withLock { listenRetryGate = DispatchSemaphore(value: 0) } }

    /// Lets the held listen attaches go on, and stops holding new ones.
    func releaseListenRetries() {
        let gate = lock.withLock {
            defer { listenRetryGate = nil }
            return listenRetryGate
        }
        for _ in 0..<8 { gate?.signal() }
    }

    /// The result of the listen detaches from now on.
    func listenDetach(returns result: Bool) { lock.withLock { listenDetachResult = result } }
    /// The rate that the next listen attaches of `uid` read: a change after the lookup.
    func listenRate(_ uid: String, _ rate: Double) { lock.withLock { listenRates[uid] = rate } }
    /// The transport type of `uid` is virtual (a loopback device).
    func setVirtual(_ uid: String) { lock.withLock { _ = virtualDevices.insert(uid) } }
    /// `uid` is an aggregate of `subdevices`; the ones in `virtual` have a virtual transport.
    func setAggregate(_ uid: String, subdevices: [AudioObjectID], virtual: Set<AudioObjectID>) {
        lock.withLock { aggregateInputs[uid] = (subdevices, virtual) }
    }
    /// The next listen attach of `uid` makes it this aggregate before its listener adds: a change
    /// after the loopback read of the Listener, with no listener call.
    func setAggregateAtAttach(_ uid: String, subdevices: [AudioObjectID], virtual: Set<AudioObjectID>) {
        lock.withLock { attachAggregates[uid] = (subdevices, virtual) }
    }

    /// The app that `lookUpApp` finds for `bundleID` (nil: no output device), and its name.
    func setApp(_ bundleID: String, _ found: AppFound?, name: String? = nil) {
        lock.withLock {
            apps[bundleID] = found
            if let name { names[bundleID] = name }
        }
    }

    /// The status that the grant check of `bundleID` returns from now on; noErr when not set.
    func setTapAccess(_ bundleID: String, _ status: OSStatus) { lock.withLock { tapAccessStatus[bundleID] = status } }

    /// The input layout of the next tap aggregates of `uid` (`app:<bundle ID>`), for example a
    /// headset microphone before the tap stream (probe P13).
    func setTapLayout(_ uid: String, _ layout: [Int]) { lock.withLock { tapLayouts[uid] = layout } }

    /// The teardown step that fails from now on: "detach" (the IOProc and the listeners) or
    /// "aggregate" or "tap" (the destroy of the tap aggregate or of the tap). Nil: every step returns noErr.
    func failTeardown(_ step: String?) { lock.withLock { failingTeardown = step } }

    /// Takes the output device `uid` out of the device list.
    func removeOutput(_ uid: String) { lock.withLock { _ = goneDevices.insert(uid) } }

    /// The next taps wait until `releaseTaps`, with no limit: the prompt of a first take. The test
    /// releases them in a `defer`.
    func holdTaps() { lock.withLock { tapGate = DispatchSemaphore(value: 0) } }

    /// Lets the held taps go on, and stops holding new ones.
    func releaseTaps() {
        let gate = lock.withLock {
            defer { tapGate = nil }
            return tapGate
        }
        for _ in 0..<8 { gate?.signal() }
    }

    /// Each attach of `uid` waits `delay` first: a device that is slow to start.
    func delayAttach(_ uid: String, by delay: Duration) { lock.withLock { attachDelays[uid] = delay } }

    /// The next attaches of `uid` wait until `releaseAttach(uid)`, with no limit: a HAL call that
    /// blocks the writer queue. The test releases them in a `defer`.
    func holdAttach(_ uid: String) { lock.withLock { deviceGates[uid] = DispatchSemaphore(value: 0) } }

    /// Lets the held attaches of `uid` go on, and stops holding new ones.
    func releaseAttach(_ uid: String) {
        let gate = lock.withLock { deviceGates.removeValue(forKey: uid) }
        for _ in 0..<8 { gate?.signal() }
    }

    /// The attach calls of `uid` that waited in its hold.
    func heldAttachCount(_ uid: String) -> Int { lock.withLock { heldAttaches[uid] ?? 0 } }

    /// The app lookups, the taps, the successful attaches, the detaches, the teardown steps, and
    /// the listen attaches and detaches, in order.
    var calls: [String] { lock.withLock { callLog } }

    /// Puts `device` in the set with object `id`, or takes the UID out with nil.
    func set(_ uid: String, id: AudioObjectID?, device: InputDevice? = nil) {
        lock.withLock {
            guard let id else {
                present[uid] = nil
                return
            }
            if let device { devices[uid] = device }
            present[uid] = (id, devices[uid]!)
        }
    }

    /// The next take start waits before its lookup until `releaseLookUps`. Later starts do not wait.
    func holdLookUps() { lock.withLock { lookUpGate = AsyncGate() } }

    /// Lets the held start go on.
    func releaseLookUps() { lock.withLock { lookUpGate }?.open() }

    /// Returns when the held take start waits before its lookup. Other suites hold the main actor
    /// and the threads of the start for a long time.
    func lookUpHeld() async { await lock.withLock { lookUpGate }?.entered() }

    /// The next attaches wait until `releaseAttaches`, with no limit. The test releases them in a
    /// `defer`.
    func holdAttaches() { lock.withLock { attachGate = DispatchSemaphore(value: 0) } }

    /// Lets the held attaches go on, and stops holding new ones.
    func releaseAttaches() {
        let gate = lock.withLock {
            defer { attachGate = nil }
            return attachGate
        }
        // More signals than waiters do no harm: the gate is not used again.
        for _ in 0..<8 { gate?.signal() }
    }

    /// The next detach waits in `gate` (`Gate.waitOnce`) before it runs.
    func holdNextDetach(in gate: Gate) { lock.withLock { detachGate = gate } }

    /// Each successful attach and each clean detach of `uid`, in order.
    func events(_ uid: String) -> [Event] { lock.withLock { log[uid] ?? [] } }

    /// The detach result of the attaches after this call.
    func detach(returns result: Bool) { lock.withLock { detachResult = result } }

    /// The error of each attach call, from the UID and the 1-based count of its calls.
    func failAttach(_ rule: @escaping @Sendable (_ uid: String, _ try: Int) -> HALError?) {
        lock.withLock { failure = rule }
    }

    /// Attach calls for `uid` go to `DeviceHAL.live`.
    func attachLive(_ uid: String) { lock.withLock { _ = live.insert(uid) } }

    /// The inputs of each attach call of `uid`, also the calls that threw.
    func tries(_ uid: String) -> [DeviceInput] { lock.withLock { tries[uid] ?? [] } }

    /// The inputs of each successful attach of `uid`, in order.
    func inputs(_ uid: String) -> [DeviceInput] { lock.withLock { attached[uid] ?? [] } }

    /// The ring capacity of each successful attach of `uid`, read at the attach: a clean detach
    /// frees the ring.
    func capacities(_ uid: String) -> [Int] { lock.withLock { capacities[uid] ?? [] } }

    /// True when a clean detach ended `input`: no producer sends into it.
    func isDetached(_ input: DeviceInput) -> Bool { lock.withLock { detached.contains(ObjectIdentifier(input)) } }

    /// The last successful attach of `uid` that a clean detach did not end.
    func current(_ uid: String) -> DeviceInput? {
        lock.withLock { attached[uid]?.last.flatMap { detached.contains(ObjectIdentifier($0)) ? nil : $0 } }
    }

    func register(_ producer: SyntheticInput, for uid: String) {
        lock.withLock { producers[uid, default: []].append(producer) }
    }
}
