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
    /// Unit: two hex digits = 29-bit address 17FC00xx (answer 17FE00xx); three = a short id
    /// (answer at id + 0x6A, e.g. 746 -> 7B0). OBDb reads those as 11-bit CAN ids, evDash as the
    /// 29-bit 00000746; KnownValues tries 11-bit first and falls back.
    let unit: String
    let did: String
    let label: String
    /// How often it is read relative to the others (heating/climate power more often).
    let weight: Int
    let decode: @Sendable ([UInt8]) -> String?

    var shortId: Bool { unit.count == 3 }
    var tx: String { shortId ? unit : "17FC00" + unit }
    var rx: String { shortId ? String(format: "%03X", (Int(unit, radix: 16) ?? 0) + 0x6A) : "17FE00" + unit }
    /// The short id as a 29-bit address (evDash): 00000746 / 000007B0.
    var tx29: String { "00000" + tx }
    var rx29: String { "00000" + rx }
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
    /// Per unit: requests sent, and the addressing that got an answer (false = 11-bit / own).
    private var unitAsked: [String: Int] = [:]
    private var unitMode: [String: Bool] = [:]
    private enum CodingKeys: String, CodingKey { case hex, at }

    private static func u(_ b: [UInt8], _ i: Int, _ n: Int) -> Double? {
        guard b.count >= i + n else { return nil }
        return Double(b[i..<(i + n)].reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
    }
    private static func f(_ v: Double?, _ fmt: String) -> String? { v.map { String(format: fmt, $0) } }
    private static func raw(_ b: [UInt8]) -> String? { b.isEmpty ? nil : b.prefix(8).map { String(format: "%02X", $0) }.joined() }

    /// A field as OBDb describes it: bit offset, bit length, scale, offset and sign.
    private static func num(_ b: [UInt8], bix: Int = 0, len: Int, mul: Double = 1, div: Double = 1,
                            add: Double = 0, signed: Bool = false) -> Double? {
        guard bix % 8 == 0, len % 8 == 0, let raw = u(b, bix / 8, len / 8) else { return nil }
        var v = raw
        if signed, raw >= pow(2, Double(len - 1)) { v -= pow(2, Double(len)) }
        return v * mul / div + add
    }
    /// A 4-byte big-endian IEEE-754 float (the rear motor electronics, 7C).
    private static func fl(_ fmt: String) -> @Sendable ([UInt8]) -> String? {
        { b in
            guard b.count >= 4 else { return nil }
            let v = Float(bitPattern: b[0..<4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
            return v.isFinite ? String(format: fmt, Double(v)) : nil
        }
    }

    private static func n(_ fmt: String, bix: Int = 0, len: Int, mul: Double = 1, div: Double = 1,
                          add: Double = 0, signed: Bool = false) -> @Sendable ([UInt8]) -> String? {
        { b in f(num(b, bix: bix, len: len, mul: mul, div: div, add: add, signed: signed), fmt) }
    }

    /// Sources: OBDb/Volkswagen-ID3 signal set (formulas), spot2000's MEB list and evDash.
    static let list: [KnownValue] = [
        // Motor/drive unit (76): auxiliary consumers = heating, climate, 12 V.
        KnownValue(unit: "76", did: "0364", label: "Hjælpeforbrug (varme, klima, 12 V)", weight: 4, decode: n("%.1f kW", len: 16, div: 10, signed: true)),
        KnownValue(unit: "76", did: "0360", label: "Hjælpeforbrug, strøm", weight: 2, decode: n("%.2f A", len: 16, div: 100, signed: true)),
        KnownValue(unit: "76", did: "035E", label: "Batteristrøm (motorstyring)", weight: 3, decode: n("%.1f A", len: 16, div: 10, signed: true)),
        KnownValue(unit: "76", did: "4675", label: "Batterispænding (motorstyring)", weight: 2, decode: n("%.1f V", len: 16, div: 10, signed: true)),
        KnownValue(unit: "76", did: "3DEF", label: "Batteriprocent (motorstyring)", weight: 1, decode: n("%.2f %%", len: 16, div: 100, signed: true)),
        KnownValue(unit: "76", did: "4539", label: "Acceleration", weight: 1, decode: n("%.2f m/s²", len: 16, div: 1000, signed: true)),
        KnownValue(unit: "76", did: "276D", label: "Kølevæskepumpe", weight: 1) { raw($0) },
        KnownValue(unit: "76", did: "295A", label: "Kilometertæller", weight: 1, decode: n("%.0f km", len: 24)),
        KnownValue(unit: "76", did: "210E", label: "Gear", weight: 1) { b in
            guard b.count >= 2 else { return nil }
            return [0x08: "P", 0x05: "D", 0x0C: "B", 0x07: "R", 0x06: "N"][Int(b[1])] ?? String(format: "%02X", b[1])
        },
        // Drive: motor (76 = drive control, 7C = rear motor electronics; 7C answers IEEE-754
        // 32-bit floats, seen on the drive of 29 Nov: 414839DA = 12.5 °C motor, 43A9D01A = 339.6 V).
        KnownValue(unit: "76", did: "033B", label: "Motormoment (bag)", weight: 3, decode: n("%.0f Nm", len: 16, signed: true)),
        KnownValue(unit: "76", did: "29D4", label: "Ønsket motormoment", weight: 1, decode: n("%.1f Nm", len: 16, div: 10)),
        KnownValue(unit: "76", did: "3DF8", label: "Motoromdrejninger", weight: 2, decode: n("%.0f o/min", len: 16, div: 2, signed: true)),
        KnownValue(unit: "76", did: "2055", label: "Køleblæser", weight: 1, decode: n("%.0f %%", len: 16, div: 100)),
        KnownValue(unit: "76", did: "43B8", label: "Kølevæske ved DC-DC", weight: 1, decode: n("%.1f °C", len: 16, div: 10, signed: true)),
        KnownValue(unit: "7B", did: "F40C", label: "Motoromdrejninger (BMS)", weight: 1, decode: n("%.0f o/min", len: 16, div: 4)),
        KnownValue(unit: "7C", did: "4672", label: "Motortemperatur", weight: 2, decode: fl("%.1f °C")),
        KnownValue(unit: "7C", did: "2CCC", label: "Rotortemperatur (model)", weight: 1, decode: fl("%.1f °C")),
        KnownValue(unit: "7C", did: "4FAE", label: "Kølevæske ind til motor", weight: 1, decode: fl("%.1f °C")),
        KnownValue(unit: "7C", did: "0805", label: "Motorelektronik, temperatur 1", weight: 1, decode: fl("%.1f °C")),
        KnownValue(unit: "7C", did: "0806", label: "Motorelektronik, temperatur 2", weight: 1, decode: fl("%.1f °C")),
        KnownValue(unit: "7C", did: "1040", label: "Invertertab fase U", weight: 2, decode: fl("%.0f W")),
        KnownValue(unit: "7C", did: "1041", label: "Invertertab fase V", weight: 2, decode: fl("%.0f W")),
        KnownValue(unit: "7C", did: "1042", label: "Invertertab fase W", weight: 2, decode: fl("%.0f W")),
        KnownValue(unit: "7C", did: "3EE9", label: "Mekanisk moment (beregnet)", weight: 2, decode: fl("%.1f Nm")),
        KnownValue(unit: "7C", did: "0308", label: "Moment fra målte strømme", weight: 1, decode: fl("%.1f Nm")),
        KnownValue(unit: "7C", did: "3E93", label: "Mellemkredsspænding", weight: 1, decode: fl("%.1f V")),
        KnownValue(unit: "7C", did: "3E98", label: "Mellemkredsstrøm", weight: 2, decode: fl("%.1f A")),
        KnownValue(unit: "7C", did: "40C8", label: "Motorhastighed", weight: 1, decode: fl("%.1f rad/s")),
        // Battery controller (7B)
        KnownValue(unit: "7B", did: "1620", label: "Batteriets varmelegeme", weight: 3, decode: n("%.2f A", len: 8, div: 4)),
        KnownValue(unit: "7B", did: "189D", label: "Batteri-kølevæske ind/ud", weight: 2) { b in
            guard let o = u(b, 0, 2), let i = u(b, 2, 2) else { return nil }
            return String(format: "%.1f / %.1f °C", i / 64, o / 64)
        },
        KnownValue(unit: "7B", did: "743B", label: "Batteriets kølepumpe", weight: 1, decode: n("%.0f %%", len: 8)),
        KnownValue(unit: "7B", did: "7448", label: "Driftstilstand", weight: 1) { b in
            guard let m = b.first else { return nil }
            return [0: "standby", 1: "kører", 4: "AC-ladning", 6: "DC-ladning"][Int(m)] ?? "\(m)"
        },
        KnownValue(unit: "7B", did: "1E32", label: "Batteriet i alt: ladet / brugt", weight: 1) { b in
            guard let c = u(b, 8, 4), let d = u(b, 12, 4) else { return nil }
            let used = abs(Double(Int32(bitPattern: UInt32(d))))
            return String(format: "%.0f / %.0f kWh", c / 8583.07123641215, used / 8583.07123641215)
        },
        KnownValue(unit: "7B", did: "1E0F", label: "Laveste celletemperatur", weight: 1, decode: n("%.1f °C", len: 16, div: 64)),
        KnownValue(unit: "7B", did: "1E1B", label: "Grænse for opladning", weight: 1, decode: n("%.0f A", len: 16, div: 5)),
        KnownValue(unit: "7B", did: "1E1C", label: "Grænse for afladning", weight: 1, decode: n("%.0f A", len: 16, div: 5)),
        KnownValue(unit: "7B", did: "1622", label: "Batteristyringens temperatur", weight: 1) { raw($0) },
        // DC-DC converter (B9)
        KnownValue(unit: "B9", did: "465B", label: "DC-DC strøm (HV→12 V)", weight: 2, decode: n("%.1f A", len: 16, div: 16)),
        KnownValue(unit: "B9", did: "465D", label: "DC-DC spænding", weight: 1, decode: n("%.2f V", len: 16, div: 512)),
        // Climate control (746)
        KnownValue(unit: "746", did: "2609", label: "Udetemperatur (klima)", weight: 2, decode: n("%.1f °C", len: 8, div: 2, add: -50)),
        KnownValue(unit: "746", did: "2613", label: "Kabinetemperatur", weight: 2, decode: n("%.1f °C", len: 16, div: 5, add: -40)),
        KnownValue(unit: "746", did: "2603", label: "Klimakompressor, omdrejninger", weight: 3, decode: n("%.0f o/min", len: 8, mul: 100)),
        KnownValue(unit: "746", did: "2604", label: "Klimakompressor, belastning", weight: 2, decode: n("%.1f Nm", len: 8, div: 10)),
        KnownValue(unit: "746", did: "2605", label: "Kølemiddeltryk", weight: 1, decode: n("%.1f bar", len: 8, div: 5)),
        KnownValue(unit: "746", did: "2612", label: "Fordamper, temperatur", weight: 1, decode: n("%.1f °C", len: 16, div: 10, signed: true)),
        KnownValue(unit: "746", did: "0800", label: "Klimakompressor, effekt", weight: 3, decode: n("%.0f W", len: 16)),
        KnownValue(unit: "746", did: "0801", label: "Kabinens varmelegeme (PTC)", weight: 3) { raw($0) },
        KnownValue(unit: "746", did: "F449", label: "Speederpedal", weight: 1, decode: n("%.0f %%", len: 8, div: 2.55)),
        KnownValue(unit: "746", did: "42DB", label: "CO₂ i kabinen", weight: 1, decode: n("%.0f ppm", bix: 8, len: 8, mul: 100)),
        KnownValue(unit: "746", did: "263B", label: "Recirkulation", weight: 1) { b in
            guard let m = b.first else { return nil }
            return m == 0 ? "frisk luft" : "recirkulation (\(m))"
        },
        KnownValue(unit: "746", did: "27C3", label: "Luftfugtighed ude", weight: 1, decode: n("%.0f %%", bix: 56, len: 8, div: 2)),
        KnownValue(unit: "746", did: "3ADF", label: "Sædevarme venstre", weight: 1) { raw($0) },
        KnownValue(unit: "746", did: "3AE0", label: "Sædevarme højre", weight: 1) { raw($0) },
        // Gateway (710): the car's own energy, range and consumption figures.
        KnownValue(unit: "710", did: "2AB8", label: "Energi i batteriet", weight: 2, decode: n("%.2f kWh", bix: 16, len: 16, mul: 25, div: 1000)),
        KnownValue(unit: "710", did: "1512", label: "Batteriets energi (gateway)", weight: 1, decode: n("%.1f kWh", len: 16, div: 40)),
        KnownValue(unit: "710", did: "2AB2", label: "Batteriets største energiindhold", weight: 1, decode: n("%.1f kWh", len: 32, div: 1310.77)),
        KnownValue(unit: "710", did: "2AB6", label: "Bilens viste rækkevidde", weight: 2, decode: n("%.0f", len: 16)),
        KnownValue(unit: "710", did: "2AB5", label: "Bilens rækkevidde-estimat", weight: 1, decode: n("%.0f km", bix: 32, len: 16)),
        KnownValue(unit: "710", did: "2AB4", label: "Bilens reserve-estimat", weight: 1, decode: n("%.0f km", bix: 16, len: 16)),
        KnownValue(unit: "710", did: "2AB7", label: "Bilens snitforbrug (kategori 0–3)", weight: 1) { b in
            let v = (0..<4).compactMap { num(b, bix: $0 * 16, len: 16, div: 10) }
            return v.isEmpty ? nil : v.map { String(format: "%.1f", $0) }.joined(separator: " · ")
        },
        KnownValue(unit: "710", did: "2A15", label: "Energibalance, sidste kørsel", weight: 1, decode: n("%.2f Ah", len: 16, div: 100, signed: true)),
        KnownValue(unit: "710", did: "2AF7", label: "12 V-batteri", weight: 1) { b in
            guard let v = num(b, len: 16, div: 1000, add: 4) else { return nil }
            var t = String(format: "%.2f V", v)
            if let a = num(b, bix: 16, len: 32, div: 1000, signed: true) { t += String(format: " · %.1f A", a) }
            if let soc = num(b, bix: 56, len: 8) { t += String(format: " · %.0f %%", soc) }
            return t
        },
        KnownValue(unit: "710", did: "2A53", label: "DC-DC (gateway)", weight: 1) { b in
            guard let v = num(b, len: 8, div: 10), let a = num(b, bix: 8, len: 16, add: -511) else { return nil }
            return String(format: "%.1f V · %.0f A", v, a)
        },
    ]

    /// Read order: each value as often as its weight.
    private static let order: [Int] = {
        var out: [Int] = []
        let maxW = list.map(\.weight).max() ?? 1
        for round in 0..<maxW { for (i, k) in list.enumerated() where k.weight > round { out.append(i) } }
        return out
    }()

    /// Dropped: asked three times without one answer.
    /// Dropped: a unit that never answered (6 tries, and 6 more 29-bit for a short id), or a
    /// value its answering unit refused three times.
    private func dead(_ k: KnownValue) -> Bool {
        if unitMode[k.unit] == nil { return (unitAsked[k.unit] ?? 0) >= (k.shortId ? 12 : 6) }
        return (asked[k.key] ?? 0) >= 3 && !answered.contains(k.key)
    }

    /// What the model uses (DriveObd), read in a slot of its own: heating power every minute,
    /// the battery's energy and the temperatures every 3 minutes.
    static let modelKeys = ["76:0364", "710:2AB8", "76:0364", "746:2613", "76:0364", "746:2609"]
    private var modelTurn = 0

    /// The next read and whether to address a short id as 29-bit (evDash) instead of 11-bit.
    mutating func next(forModel: Bool = false) -> (value: KnownValue, use29: Bool)? {
        let pool: [Int] = forModel
            ? Self.modelKeys.compactMap { key in Self.list.firstIndex { $0.key == key } }
            : Self.order
        for _ in 0..<pool.count {
            let k: KnownValue
            if forModel {
                modelTurn = (modelTurn + 1) % pool.count
                k = Self.list[pool[modelTurn]]
            } else {
                turn = (turn + 1) % pool.count
                k = Self.list[pool[turn]]
            }
            guard !dead(k) else { continue }
            let n = unitAsked[k.unit, default: 0]
            unitAsked[k.unit] = n + 1
            if unitMode[k.unit] != nil { asked[k.key, default: 0] += 1 }
            return (k, k.shortId && (unitMode[k.unit] ?? (n >= 6)))
        }
        return nil
    }

    /// Records an answer; returns the decoded text on success.
    @discardableResult
    mutating func record(_ k: KnownValue, use29: Bool, reply: String) -> String? {
        guard let bytes = BusSurvey.message(reply: reply, header: use29 ? k.rx29 : k.rx), bytes.count >= 1 else { return nil }
        // Any answer, also a refusal (7F 22 xx), shows the unit and its addressing work.
        if unitMode[k.unit] == nil { unitMode[k.unit] = use29 }
        guard bytes.count >= 3, bytes[0] == 0x62, String(format: "%02X%02X", bytes[1], bytes[2]) == k.did else { return nil }
        let data = Array(bytes.dropFirst(3))
        answered.insert(k.key)
        hex[k.key] = data.prefix(16).map { String(format: "%02X", $0) }.joined()
        at[k.key] = Date()
        return k.decode(data) ?? hex[k.key]
    }

    /// The numbers DriveObd needs, from the last answer.
    func number(_ key: String) -> Double? {
        guard let h = hex[key] else { return nil }
        let b = Self.bytes(h)
        switch key {
        case "76:0364": return Self.num(b, len: 16, div: 10, signed: true)
        case "710:2AB8": return Self.num(b, bix: 16, len: 16, mul: 25, div: 1000)
        case "746:2609": return Self.num(b, len: 8, div: 2, add: -50)
        case "746:2613": return Self.num(b, len: 16, div: 5, add: -40)
        default: return nil
        }
    }

    private static func bytes(_ h: String) -> [UInt8] {
        stride(from: 0, to: h.count - 1, by: 2).compactMap { i -> UInt8? in
            let s = h.index(h.startIndex, offsetBy: i)
            return UInt8(h[s...h.index(after: s)], radix: 16)
        }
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
