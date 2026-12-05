//
//  DriveObd.swift
//  ID3Maps host app.
//
//  Per-drive aggregates from the car for the consumption model in the Worker (/obd): heating /
//  auxiliary energy (76:0364, integrated over time), the battery's own energy reading at the first
//  and last read (710:2AB8), and the car's outside and cabin temperature. Aggregates only: no
//  positions, no time series.
//

import Foundation

struct DriveObd: Codable {
    var start: Date
    var end: Date
    /// Auxiliary (heating, climate, 12 V) energy and the time it covers; "warm" = the first
    /// 15 min of the drive (cold-start heating).
    var auxKwh = 0.0, auxSec = 0.0, warmKwh = 0.0, warmSec = 0.0
    var lastAuxKw: Double?
    var lastAuxAt: Date?
    var energyFirst: Double?, energyFirstAt: Date?
    var energyLast: Double?, energyLastAt: Date?
    var outsideSum = 0.0, outsideN = 0, cabinSum = 0.0, cabinN = 0
    /// The car's odometer (76:295A, whole km) at the first and last read of the drive.
    var odoFirst: Double?, odoLast: Double?

    static let warmSec = 15.0 * 60
    /// Two reads further apart than this are not joined (standing still, dropped link).
    static let maxGap = 180.0

    init(start: Date) { self.start = start; self.end = start }

    mutating func aux(kw: Double, at: Date) {
        guard kw > -2, kw < 15 else { return }
        if let k = lastAuxKw, let t = lastAuxAt {
            let dt = at.timeIntervalSince(t)
            if dt > 0, dt <= Self.maxGap {
                let kwh = (k + kw) / 2 * dt / 3600
                auxKwh += kwh; auxSec += dt
                if t.timeIntervalSince(start) < Self.warmSec { warmKwh += kwh; warmSec += dt }
            }
        }
        lastAuxKw = kw; lastAuxAt = at; end = max(end, at)
    }

    mutating func energy(kwh: Double, at: Date) {
        guard kwh > 1, kwh < 100 else { return }
        if energyFirst == nil { energyFirst = kwh; energyFirstAt = at }
        energyLast = kwh; energyLastAt = at; end = max(end, at)
    }

    mutating func odometer(_ km: Double) {
        guard km > 0, km < 2_000_000, km >= (odoLast ?? 0) else { return }
        if odoFirst == nil { odoFirst = km }
        odoLast = km
    }

    mutating func outside(_ c: Double) { guard c > -40, c < 50 else { return }; outsideSum += c; outsideN += 1 }
    mutating func cabin(_ c: Double) { guard c > -40, c < 60 else { return }; cabinSum += c; cabinN += 1 }

    var hasData: Bool { auxSec >= 120 || (energyFirstAt != nil && energyLastAt != energyFirstAt) }

    var payload: [String: Any] {
        var p: [String: Any] = [
            "start": start.timeIntervalSince1970 * 1000, "end": end.timeIntervalSince1970 * 1000,
            "auxKwh": auxKwh, "auxH": auxSec / 3600, "warmKwh": warmKwh, "warmH": warmSec / 3600,
        ]
        if let a = energyFirst, let b = energyLast, let ta = energyFirstAt, let tb = energyLastAt, tb > ta {
            p["energyKwh"] = max(0, a - b); p["energyH"] = tb.timeIntervalSince(ta) / 3600
        }
        if outsideN > 0 { p["outsideC"] = outsideSum / Double(outsideN) }
        if cabinN > 0 { p["cabinC"] = cabinSum / Double(cabinN) }
        if let a = odoFirst, let b = odoLast, b > a { p["odoFrom"] = a; p["odoTo"] = b }
        return p
    }

    var summary: String {
        var s = String(format: "OBD drive: heating %.2f kWh over %.0f min", auxKwh, auxSec / 60)
        if auxSec > 0 { s += String(format: " (%.1f kW)", auxKwh / auxSec * 3600) }
        if let e = payload["energyKwh"] as? Double { s += String(format: ", battery %.2f kWh used", e) }
        if let a = odoFirst, let b = odoLast { s += String(format: ", odometer %.0f → %.0f km", a, b) }
        return s
    }

    // MARK: Storage and upload

    private static let currentKey = "obdDriveCurrent"
    private static let queueKey = "obdDriveQueue"

    static func loadCurrent() -> DriveObd? {
        guard let d = UserDefaults.standard.data(forKey: currentKey) else { return nil }
        return try? JSONDecoder().decode(DriveObd.self, from: d)
    }

    static func saveCurrent(_ d: DriveObd?) {
        if let d { UserDefaults.standard.set(try? JSONEncoder().encode(d), forKey: currentKey) }
        else { UserDefaults.standard.removeObject(forKey: currentKey) }
    }

    static func enqueue(_ d: DriveObd) {
        var q = loadQueue()
        q.append(d)
        saveQueue(Array(q.suffix(20)))
    }

    private static func loadQueue() -> [DriveObd] {
        guard let d = UserDefaults.standard.data(forKey: queueKey) else { return [] }
        return (try? JSONDecoder().decode([DriveObd].self, from: d)) ?? []
    }

    private static func saveQueue(_ q: [DriveObd]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(q), forKey: queueKey)
    }

    static func flush() async {
        let queue = loadQueue()
        guard !queue.isEmpty, let token = SharedStore.string(.statusToken), !token.isEmpty,
              let body = try? JSONSerialization.data(withJSONObject: ["drives": queue.map(\.payload)]) else { return }
        var request = URLRequest(url: URL(string: "https://id3.78fvr47qyz.workers.dev/obd")!, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        do {
            let (_, response) = try await Net.data(for: request)
            if (response as? HTTPURLResponse)?.statusCode == 200 {
                saveQueue([])
                SharedLog.shared.log("OBD: uploaded \(queue.count) drive aggregate(s)", category: "obd")
            }
        } catch {
            SharedLog.shared.log("OBD upload failed (kept for later): \(error)", category: "obd")
        }
    }
}
