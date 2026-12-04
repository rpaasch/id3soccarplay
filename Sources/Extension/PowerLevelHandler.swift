//
//  PowerLevelHandler.swift
//  ID3Maps Intents extension.
//
//  Answers INGetCarPowerLevelStatusIntent — the battery/charging status Maps
//  uses for EV routing. The state comes from the Worker (Smartcar); if the
//  Worker is unreachable the last cached real measurement is used. If there is
//  no real data at all we answer `.failure` rather than invent a number.
//
//  While Maps is subscribed (navigation), ONE background loop re-reads the state
//  every 20-60 s (in practice iOS suspends it between Maps' own polls, about every
//  2 min, so the SoC sent is projected 1 min ahead; see StateProvider) and pushes an
//  update only when it matters: SoC moved by at least one percentage point, charging toggled, the dynamic numbers moved ~5 %, or a
//  newer measurement arrived. Maps recalculates the route on every push, so we
//  keep pushes rare.
//
//  Maps creates a NEW handler object for every intent, so a stop request often
//  arrives on a different instance than the start. The loop therefore lives in a
//  process-wide coordinator, not in the handler (an earlier per-instance version
//  leaked loops and pushed every update twice).
//

import Intents

/// Lets a non-Sendable ObjC object cross into a Task. Used once, for the observer.
private struct UnsafeBox<T>: @unchecked Sendable { let value: T }

final class PowerLevelHandler: NSObject, INGetCarPowerLevelStatusIntentHandling, @unchecked Sendable {

    // MARK: One-shot query

    func handle(intent: INGetCarPowerLevelStatusIntent) async -> INGetCarPowerLevelStatusIntentResponse {
        let t0 = Date()
        guard let profile = try? VehicleProfile.load() else {
            SharedLog.shared.log("power status failed: id3.json missing", category: "power")
            return INGetCarPowerLevelStatusIntentResponse(code: .failure, userActivity: nil)
        }
        guard let current = await StateProvider.current() else {
            SharedLog.shared.log("INGetCarPowerLevelStatus[handle] -> FAILURE (no live or cached data) after \(Int(Date().timeIntervalSince(t0) * 1000)) ms, net: \(NetworkLog.shared.summary)", category: "power")
            return INGetCarPowerLevelStatusIntentResponse(code: .failure, userActivity: nil)
        }
        let s = current.state
        let adjusted = profile.adjusted(with: s.model)
        let what = "SoC \(String(format: "%.1f", s.stateOfCharge * 100))% "
            + "(\(current.origin.rawValue), measured \(Int(Date().timeIntervalSince(s.measuredAt) / 60)) min ago, "
            + "charging \(s.isCharging)\(s.socEstimated == true ? ", estimated" : "")\(s.obdLive == true ? ", obd" : ""))"
        // Maps often asks several times within seconds: log one line per answer that differs.
        if LogMemo.shared.isNew(handle: what) {
            SharedLog.shared.log("INGetCarPowerLevelStatus[handle] -> \(what) in \(Int(Date().timeIntervalSince(t0) * 1000)) ms"
                                 + LogMemo.shared.modelSuffix(adjusted.note), category: "power")
        }
        return MapsPowerResponse.make(state: s, profile: adjusted.profile)
    }

    // MARK: Live updates during navigation

    func startSendingUpdates(
        for intent: INGetCarPowerLevelStatusIntent,
        to observer: INGetCarPowerLevelStatusIntentResponseObserver
    ) {
        SharedLog.shared.log("startSendingUpdates (Maps subscribed)", category: "power")
        UpdateCoordinator.shared.start(observer)
    }

    func stopSendingUpdates(for intent: INGetCarPowerLevelStatusIntent) {
        SharedLog.shared.log("stopSendingUpdates", category: "power")
        UpdateCoordinator.shared.stop()
    }

    // MARK: Push rule

    /// Push the first state, then only on >= 1 percentage point, a charging
    /// change, a ~5 % move in the dynamic numbers, or a newer real measurement.
    fileprivate static func shouldPush(new: VehicleState, last: VehicleState?) -> Bool {
        guard let last else { return true }
        if abs(new.stateOfCharge - last.stateOfCharge) >= 0.01 { return true }
        if new.isCharging != last.isCharging { return true }
        if modelChanged(new.model, last.model) { return true }
        return new.measuredAt > last.measuredAt
    }

    /// True when the dynamic numbers moved enough to matter (>= ~5 %), so Maps
    /// is not made to re-route over noise.
    private static func modelChanged(_ a: ModelHints?, _ b: ModelHints?) -> Bool {
        func differs(_ x: Double?, _ y: Double?) -> Bool {
            guard let x, let y else { return (x == nil) != (y == nil) }
            return abs(x - y) / max(abs(y), 0.0001) >= 0.05
        }
        return differs(a?.consumptionKwhPer100, b?.consumptionKwhPer100)
            || differs(a?.chargePowerScale, b?.chargePowerScale)
            || differs(a?.capacityKwhNet, b?.capacityKwhNet)
    }
}

/// Keeps the log short: the model description (~300 characters) is written only when it changed,
/// and identical answers to Maps within 10 s are written once.
private final class LogMemo: @unchecked Sendable {
    static let shared = LogMemo()
    private let lock = NSLock()
    private var lastNote: (text: String, at: Date)?
    private var lastHandle: (text: String, at: Date)?

    /// Also repeated every 30 min, so the model stays in the log after older lines rotate out.
    func modelSuffix(_ note: String) -> String {
        lock.lock(); defer { lock.unlock() }
        if let l = lastNote, l.text == note, Date().timeIntervalSince(l.at) < 30 * 60 { return "" }
        lastNote = (note, Date())
        return "; model: \(note)"
    }

    func isNew(handle text: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let l = lastHandle, l.text == text, Date().timeIntervalSince(l.at) < 10 { return false }
        lastHandle = (text, Date())
        return true
    }
}

/// The single live-update loop of this extension process.
///
/// `start` replaces any previous subscription (a new Maps subscription supersedes the
/// old one); `stop` ends it. A generation counter makes a superseded loop exit on its
/// own, so there can never be two loops pushing at once.
private final class UpdateCoordinator: @unchecked Sendable {
    static let shared = UpdateCoordinator()

    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var observer: UnsafeBox<INGetCarPowerLevelStatusIntentResponseObserver>?
    private var generation = 0

    func start(_ observer: INGetCarPowerLevelStatusIntentResponseObserver) {
        lock.lock()
        defer { lock.unlock() }
        generation += 1
        let mine = generation
        self.observer = UnsafeBox(value: observer)
        task?.cancel()
        task = Task { await self.run(generation: mine) }
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        generation += 1
        task?.cancel()
        task = nil
        observer = nil
    }

    private func currentObserver(for generation: Int) -> UnsafeBox<INGetCarPowerLevelStatusIntentResponseObserver>? {
        lock.lock()
        defer { lock.unlock() }
        return generation == self.generation ? observer : nil
    }

    private func run(generation: Int) async {
        var lastPushed: VehicleState?
        var lastPushAt = Date.distantPast
        while !Task.isCancelled {
            guard currentObserver(for: generation) != nil else { return } // superseded or stopped
            let current = await StateProvider.current(timeout: 6, background: true)
            if current == nil {
                SharedLog.shared.log("update loop: no live or cached data (net: \(NetworkLog.shared.summary))", category: "power")
            }
            if let profile = try? VehicleProfile.load(), let current {
                let s = current.state
                // Also a heartbeat every 2 min, so Maps keeps seeing a live connection.
                if PowerLevelHandler.shouldPush(new: s, last: lastPushed) || Date().timeIntervalSince(lastPushAt) >= 120,
                   let target = currentObserver(for: generation) {
                    let adjusted = profile.adjusted(with: s.model)
                    target.value.didUpdate(getCarPowerLevelStatus: MapsPowerResponse.make(state: s, profile: adjusted.profile))
                    lastPushed = s
                    lastPushAt = Date()
                    SharedLog.shared.log(
                        "push -> SoC \(String(format: "%.1f", s.stateOfCharge * 100))% (\(Freshness.of(s).level), \(s.obdLive == true ? "obd" : current.origin.rawValue)\(s.socEstimated == true ? ", estimated" : "")\(s.rangeKm.map { ", range \(Int($0)) km" } ?? ""))"
                            + LogMemo.shared.modelSuffix(adjusted.note),
                        category: "power"
                    )
                }
            }
            // With the dongle live the SoC is seconds old: follow the car more closely.
            let obdLive: Bool = (SharedStore.codable(.obdReading) as OBDReading?)?.isFreshAndValid ?? false
            try? await Task.sleep(for: .seconds(obdLive ? 20 : 60))
        }
    }
}
