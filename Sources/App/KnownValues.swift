//
//  KnownValues.swift
//  ID3Maps host app.
//
//  Values other MEB owners have already mapped (Car Scanner / evDash / the community list at
//  github.com/spot2000/Volkswagen-MEB-EV-CAN-parameters), read directly instead of waiting for the
//  blind survey to stumble on them: heating and climate power, cabin and outside temperature,
//  battery coolant, DC-DC converter, odometer, gear …
//
//  Same gate as everything else in OBDManager: only "AT…" dongle settings (header / protocol
//  switch) and UDS ReadDataByIdentifier ("22" + 4 hex), only during a CarPlay drive, car on and
//  moving. A value that never answers is dropped for the rest of the app run.
//

import Foundation

struct KnownValue: Sendable {
    /// Unit: two hex digits = 29-bit address 17FC00xx (answer 17FE00xx); three = the short id
    /// as a 29-bit address 00000xxx (answer at id + 0x6A, e.g. 00000746 -> 000007B0). Both stay
    /// on protocol 7, as evDash and the community list do.
    let unit: String
    let did: String
    let label: String
    /// How often it is read relative to the others (heating/climate power more often).
    let weight: Int
    let decode: @Sendable ([UInt8]) -> String?

    var shortId: Bool { unit.count == 3 }
    var tx: String { shortId ? "00000" + unit : "17FC00" + unit }
    var rx: String { shortId ? String(format: "%08X", (Int(unit, radix: 16) ?? 0) + 0x6A) : "17FE00" + unit }
    var key: String { unit + ":" + did }
}

struct KnownValues: Codable {
    /// Last answer per value: key -> data bytes (hex).
    var hex: [String: String] = [:]
    var at: [String: Date] = [:]

    // Not stored: per app run.
    private var turn = 0
    private var asked: [String: Int] = [:]
    private var answered: Set<String> = []
    private enum CodingKeys: String, CodingKey { case hex, at }

    private static func u(_ b: [UInt8], _ i: Int, _ n: Int) -> Double? {
        guard b.count >= i + n else { return nil }
        return Double(b[i..<(i + n)].reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
    }
    private static func f(_ v: Double?, _ fmt: String) -> String? { v.map { String(format: fmt, $0) } }
    private static func raw(_ b: [UInt8]) -> String? { b.isEmpty ? nil : b.prefix(8).map { String(format: "%02X", $0) }.joined() }

    static let list: [KnownValue] = [
        // Motor/drive unit (76)
        KnownValue(unit: "76", did: "0364", label: "Hjælpeforbrug (varme, klima, 12 V)", weight: 4) { f(u($0, 0, 2).map { $0 / 10 }, "%.1f kW") },
        KnownValue(unit: "76", did: "295A", label: "Kilometertæller", weight: 1) { f(u($0, 0, 3), "%.0f km") },
        KnownValue(unit: "76", did: "210E", label: "Gear", weight: 1) { b in
            guard b.count >= 2 else { return nil }
            return [0x08: "P", 0x05: "D", 0x0C: "B", 0x07: "R", 0x06: "N"][Int(b[1])] ?? String(format: "%02X", b[1])
        },
        // Battery controller (7B)
        KnownValue(unit: "7B", did: "1620", label: "Batteriets varmelegeme", weight: 3) { f(u($0, 0, 1).map { $0 / 4 }, "%.2f A") },
        KnownValue(unit: "7B", did: "189D", label: "Batteri-kølevæske ind/ud", weight: 2) { b in
            guard let o = u(b, 0, 2), let i = u(b, 2, 2) else { return nil }
            return String(format: "%.1f / %.1f °C", i / 64, o / 64)
        },
        KnownValue(unit: "7B", did: "743B", label: "Batteriets kølepumpe", weight: 1) { f(u($0, 0, 1), "%.0f %%") },
        KnownValue(unit: "7B", did: "7448", label: "Driftstilstand", weight: 1) { b in
            guard let m = b.first else { return nil }
            return [0: "standby", 1: "kører", 4: "AC-ladning", 6: "DC-ladning"][Int(m)] ?? "\(m)"
        },
        KnownValue(unit: "7B", did: "1E32", label: "Batteriet i alt: ladet / brugt", weight: 1) { b in
            guard let c = u(b, 8, 4), let d = u(b, 12, 4) else { return nil }
            let used = abs(Double(Int32(bitPattern: UInt32(d))))
            return String(format: "%.0f / %.0f kWh", c / 8583.07123641215, used / 8583.07123641215)
        },
        KnownValue(unit: "7B", did: "1E0F", label: "Laveste celletemperatur", weight: 1) { f(u($0, 0, 2).map { $0 / 64 }, "%.1f °C") },
        KnownValue(unit: "7B", did: "1E1B", label: "Grænse for opladning", weight: 1) { f(u($0, 0, 2).map { $0 / 5 }, "%.0f A") },
        KnownValue(unit: "7B", did: "1E1C", label: "Grænse for afladning", weight: 1) { f(u($0, 0, 2).map { $0 / 5 }, "%.0f A") },
        // DC-DC converter (B9)
        KnownValue(unit: "B9", did: "465B", label: "DC-DC strøm (HV→12 V)", weight: 2) { f(u($0, 0, 2).map { $0 / 16 }, "%.1f A") },
        KnownValue(unit: "B9", did: "465D", label: "DC-DC spænding", weight: 1) { f(u($0, 0, 2).map { $0 / 512 }, "%.2f V") },
        // Climate control (11-bit 746)
        KnownValue(unit: "746", did: "2609", label: "Udetemperatur (klima)", weight: 2) { f(u($0, 0, 1).map { $0 / 2 - 50 }, "%.1f °C") },
        KnownValue(unit: "746", did: "2613", label: "Kabinetemperatur", weight: 2) { f(u($0, 0, 2).map { $0 / 5 - 40 }, "%.1f °C") },
        KnownValue(unit: "746", did: "0800", label: "Klimakompressor", weight: 3) { raw($0) },
        KnownValue(unit: "746", did: "0801", label: "Kabinens varmelegeme (PTC)", weight: 3) { raw($0) },
        KnownValue(unit: "746", did: "F449", label: "Speederpedal", weight: 1) { f(u($0, 0, 1).map { $0 / 2.55 }, "%.0f %%") },
        KnownValue(unit: "746", did: "42DB", label: "CO₂ i kabinen", weight: 1) { f(u($0, 1, 1).map { $0 * 100 }, "%.0f ppm") },
        KnownValue(unit: "746", did: "263B", label: "Recirkulation", weight: 1) { b in
            guard let m = b.first else { return nil }
            return m == 0 ? "frisk luft" : "recirkulation (\(m))"
        },
        KnownValue(unit: "746", did: "27C4", label: "Luftfugtighed i kabinen", weight: 1) { raw($0) },
        KnownValue(unit: "746", did: "3ADF", label: "Sædevarme venstre", weight: 1) { raw($0) },
        KnownValue(unit: "746", did: "3AE0", label: "Sædevarme højre", weight: 1) { raw($0) },
        // Gateway (11-bit 710)
        KnownValue(unit: "710", did: "2AB8", label: "Energi i batteriet", weight: 1) { raw($0) },
        KnownValue(unit: "710", did: "2AB2", label: "Batteriets største energiindhold", weight: 1) { f(u($0, 0, 4).map { $0 / 1310.77 }, "%.1f kWh") },
        KnownValue(unit: "710", did: "2AF7", label: "12 V-batteri", weight: 1) { f(u($0, 0, 2).map { $0 / 1024 + 4.26 }, "%.2f V") },
    ]

    /// Read order: each value as often as its weight.
    private static let order: [Int] = {
        var out: [Int] = []
        let maxW = list.map(\.weight).max() ?? 1
        for round in 0..<maxW { for (i, k) in list.enumerated() where k.weight > round { out.append(i) } }
        return out
    }()

    /// Dropped: asked three times without one answer.
    private func dead(_ k: KnownValue) -> Bool { (asked[k.key] ?? 0) >= 3 && !answered.contains(k.key) }

    mutating func next() -> KnownValue? {
        for _ in 0..<Self.order.count {
            turn = (turn + 1) % Self.order.count
            let k = Self.list[Self.order[turn]]
            if !dead(k) { asked[k.key, default: 0] += 1; return k }
        }
        return nil
    }

    /// Records an answer; returns the decoded text on success.
    @discardableResult
    mutating func record(_ k: KnownValue, reply: String) -> String? {
        guard let bytes = BusSurvey.message(reply: reply, header: k.rx), bytes.count >= 3, bytes[0] == 0x62,
              String(format: "%02X%02X", bytes[1], bytes[2]) == k.did else { return nil }
        let data = Array(bytes.dropFirst(3))
        answered.insert(k.key)
        hex[k.key] = data.prefix(16).map { String(format: "%02X", $0) }.joined()
        at[k.key] = Date()
        return k.decode(data) ?? hex[k.key]
    }

    /// Values for the app, decoded, in list order.
    var shown: [(String, String)] {
        Self.list.compactMap { k in
            guard let h = hex[k.key] else { return nil }
            let bytes = stride(from: 0, to: h.count - 1, by: 2).compactMap { i -> UInt8? in
                let s = h.index(h.startIndex, offsetBy: i)
                return UInt8(h[s...h.index(after: s)], radix: 16)
            }
            return (k.label, k.decode(bytes) ?? h)
        }
    }

    func report() -> [String] {
        let found = Self.list.filter { hex[$0.key] != nil }.count
        var lines = ["OBD known values: \(found)/\(Self.list.count) answered"]
        let dict = Dictionary(uniqueKeysWithValues: Self.list.map { ($0.key, $0) })
        for (key, h) in hex.sorted(by: { $0.key < $1.key }) {
            let text = dict[key].flatMap { k in shown.first { $0.0 == k.label }?.1 } ?? ""
            lines.append("OBD known \(key) \(dict[key]?.label ?? ""): \(text) [\(h)]")
        }
        return lines
    }

    // MARK: Storage

    private static var fileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("known_values.json")
    }

    static func load() -> KnownValues {
        guard let u = fileURL, let d = try? Data(contentsOf: u),
              let s = try? JSONDecoder().decode(KnownValues.self, from: d) else { return KnownValues() }
        return s
    }

    func save() {
        guard let u = Self.fileURL, let d = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: u, options: .atomic)
    }
}
