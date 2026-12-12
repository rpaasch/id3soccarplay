//
//  DriveStatsView.swift
//  ID3Maps host app.
//
//  Kørebog → Statistik: the drives of a week, month, year or all time on a map, in charts and
//  as fun facts. Everything is computed on the phone from the Kørebog (positions never leave
//  it); the energy figures come from the Worker's trip log.
//

import SwiftUI
import Charts
import MapKit

struct DriveStatsView: View {
    @State private var log = DriveLog.shared
    @State private var period: Period = .month
    @State private var lines: [RouteLine] = []
    @State private var trips: [Trip] = []
    /// A drive picked on the back of a fact tile, shown on a map.
    @State private var routeEntry: DriveLogEntry?

    enum Period: String, CaseIterable, Identifiable {
        case week = "Uge", month = "Måned", year = "År", all = "Alt"
        var id: Self { self }
    }

    struct RouteLine: Identifiable {
        let id: UUID
        let coords: [CLLocationCoordinate2D]
        let business: Bool
        /// Worked out by Apple's routing for a drive recorded before routes were kept.
        let estimated: Bool
    }
    /// Bumped when the routes are complete, so the map fits them once instead of jumping.
    @State private var fit = 0

    private var cal: Calendar { Calendar.current }

    private var interval: DateInterval? {
        switch period {
        case .week: cal.dateInterval(of: .weekOfYear, for: .now)
        case .month: cal.dateInterval(of: .month, for: .now)
        case .year: cal.dateInterval(of: .year, for: .now)
        case .all: nil
        }
    }

    private var items: [DriveLogEntry] {
        log.entries.filter { e in e.otherCar != true && (interval.map { $0.contains(e.start) } ?? true) }.sorted { $0.start < $1.start }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Picker("Periode", selection: $period) {
                    ForEach(Period.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                let es = items
                if es.isEmpty {
                    Card { Text("Ingen ture i perioden.").foregroundStyle(.secondary) }
                } else {
                    headline(es)
                    mapCard
                    kmChart(es)
                    whenChart(es)
                    lengthChart(es)
                    speedChart(es)
                    energyCard
                    placesCard(es)
                    factsCard(es)
                }
            }
            .frame(maxWidth: 760)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .sheet(item: $routeEntry) { e in
            NavigationStack {
                DriveRouteMap(entry: e)
                    .padding()
                    .navigationTitle("\(e.start.formatted(.dateTime.day().month(.abbreviated).locale(DK.locale))) · \(DK.num(e.km, 1)) km")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { routeEntry = nil } } }
                Spacer()
            }
            .presentationDetents([.medium, .large])
        }
        .task(id: period) {
            let es = items
            lines = loadLines(es)
            fit += 1
            // Older drives without a stored route: ask Apple's routing once each, then keep it.
            var added = false
            for e in es where !lines.contains(where: { $0.id == e.id }) {
                if Task.isCancelled { return }
                guard let pts = await RouteEstimator.route(for: e) else { continue }
                lines.append(RouteLine(id: e.id, coords: pts.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) },
                                       business: e.business, estimated: true))
                added = true
                try? await Task.sleep(for: .milliseconds(400)) // Apple limits route requests per minute
            }
            if added { fit += 1 }
        }
        .task { trips = (try? await TripsClient.fetch().trips) ?? [] }
    }

    // MARK: Cards

    private func headline(_ es: [DriveLogEntry]) -> some View {
        let km = es.map(\.km).reduce(0, +)
        let sec = es.map { $0.end.timeIntervalSince($0.start) }.reduce(0, +)
        return Card {
            HStack(spacing: 0) {
                tile(DK.num(km, 0), "km")
                tile("\(es.count)", es.count == 1 ? "tur" : "ture")
                tile(duration(sec), "bag rattet")
                tile(sec > 0 ? DK.num(km / (sec / 3600), 0) : "–", "km/t i snit")
            }
        }
    }

    private var mapCard: some View {
        Card(title: "Kort", symbol: "map",
             info: "Alle ture i perioden. Blå = privat, turkis = tjenstlig. Ældre ture, hvor kun start og mål er gemt, vises ad den vej Apple Kort ville køre, valgt så længden passer med turen. Ruterne gemmes kun på telefonen.") {
            Map(initialPosition: .automatic) {
                ForEach(lines) { l in
                    MapPolyline(coordinates: l.coords)
                        .stroke((l.business ? Color.teal : Color.blue).opacity(l.estimated ? 0.7 : 1), lineWidth: 3)
                }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            .frame(height: 320)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .id(fit) // fit the new set of routes
        }
    }

    private func kmChart(_ es: [DriveLogEntry]) -> some View {
        let byDay = period == .week || period == .month
        let unit: Calendar.Component = byDay ? .day : .month
        var buckets: [Date: Double] = [:]
        for e in es {
            let d = cal.dateInterval(of: unit, for: e.start)?.start ?? e.start
            buckets[d, default: 0] += e.km
        }
        let rows = buckets.sorted { $0.key < $1.key }
        // The whole period on the axis, one label per day / month. Left to itself, Charts put a
        // tick at midnight and noon, so every date showed twice ("28. nov., 00" / "…, 12").
        let first = rows.first?.key ?? .now
        let lastStart = rows.last?.key ?? .now
        let span = interval ?? DateInterval(start: first, end: cal.date(byAdding: unit, value: 1, to: lastStart) ?? lastStart)
        let months = cal.dateComponents([.month], from: span.start, to: span.end).month ?? 1
        let step: Int
        let fmt: Date.FormatStyle
        switch period {
        case .week: step = 1; fmt = .dateTime.weekday(.abbreviated)
        case .month: step = 5; fmt = .dateTime.day()
        case .year: step = 1; fmt = .dateTime.month(.narrow)
        case .all: step = max(1, months / 6); fmt = .dateTime.month(.abbreviated).year(.twoDigits)
        }
        return Card(title: byDay ? "Km pr. dag" : "Km pr. måned", symbol: "chart.bar.fill") {
            Chart(rows, id: \.key) { row in
                BarMark(x: .value("Dato", row.key, unit: unit), y: .value("km", row.value))
                    .foregroundStyle(.teal.gradient)
                    .cornerRadius(3)
            }
            .chartXScale(domain: span.start...span.end)
            .chartXAxis {
                AxisMarks(values: .stride(by: unit, count: step)) { v in
                    AxisGridLine()
                    AxisValueLabel(centered: true) {
                        if let d = v.as(Date.self) { Text(d.formatted(fmt.locale(DK.locale))) }
                    }
                }
            }
            .chartYAxisLabel("km")
            .frame(height: 160)
        }
    }

    private static let days = ["man", "tir", "ons", "tor", "fre", "lør", "søn"]

    private func whenChart(_ es: [DriveLogEntry]) -> some View {
        struct Cell: Identifiable { let day: Int; let hour: Int; let n: Int; var id: Int { day * 24 + hour } }
        var counts: [Int: Int] = [:]
        for e in es {
            let wd = (cal.component(.weekday, from: e.start) + 5) % 7 // Monday = 0
            counts[wd * 24 + cal.component(.hour, from: e.start), default: 0] += 1
        }
        let cells = counts.map { Cell(day: $0.key / 24, hour: $0.key % 24, n: $0.value) }
        let top = Double(cells.map(\.n).max() ?? 1)
        return Card(title: "Hvornår du kører", symbol: "clock.fill",
                    info: "Hvert felt er en time på en ugedag. Jo mørkere, jo flere ture er startet der.") {
            Chart(cells) { c in
                RectangleMark(xStart: .value("Time", c.hour), xEnd: .value("Time", c.hour + 1),
                              y: .value("Dag", Self.days[c.day]), height: .ratio(0.85))
                    .foregroundStyle(Color.teal.opacity(0.25 + 0.75 * Double(c.n) / top))
                    .cornerRadius(2)
            }
            .chartXScale(domain: 0...24)
            .chartXAxis { AxisMarks(values: [0, 6, 12, 18, 24]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)") } } }
            .chartYScale(domain: Self.days)
            .frame(height: 180)
        }
    }

    private func lengthChart(_ es: [DriveLogEntry]) -> some View {
        let labels = ["< 5", "5–10", "10–20", "20–50", "50+"]
        func bucket(_ km: Double) -> Int { km < 5 ? 0 : km < 10 ? 1 : km < 20 ? 2 : km < 50 ? 3 : 4 }
        var n = [Int](repeating: 0, count: labels.count)
        for e in es { n[bucket(e.km)] += 1 }
        return Card(title: "Turenes længde", symbol: "ruler.fill") {
            Chart(labels.indices, id: \.self) { i in
                BarMark(x: .value("km", labels[i]), y: .value("Ture", n[i]))
                    .foregroundStyle(.blue.gradient)
                    .cornerRadius(3)
                    .annotation(position: .top) {
                        if n[i] > 0 { Text("\(n[i])").font(.fig(.caption2)).foregroundStyle(.secondary) }
                    }
            }
            .chartXScale(domain: labels)
            .chartXAxisLabel("km")
            .frame(height: 150)
        }
    }

    @ViewBuilder private func speedChart(_ es: [DriveLogEntry]) -> some View {
        let withBins = es.compactMap(\.binSec).filter { $0.count == 10 }
        let sec = (0..<10).map { i in withBins.map { $0[i] }.reduce(0, +) }
        let total = sec.reduce(0, +)
        if total >= 300 {
            let rows = (0..<10).filter { sec[$0] > 0 }
            Card(title: "Tid ved hver fart", symbol: "speedometer",
                 info: "Hvor stor en del af køretiden bilen har kørt i hvert fartinterval, målt med telefonens GPS. Holdt stille tæller med i 0–20.") {
                Chart(rows, id: \.self) { i in
                    BarMark(x: .value("km/t", "\(i * 20)–\(i * 20 + 20)"), y: .value("%", sec[i] / total * 100))
                        .foregroundStyle(.orange.gradient)
                        .cornerRadius(3)
                }
                .chartYAxisLabel("% af tiden")
                .frame(height: 150)
            }
        }
    }

    @ViewBuilder private var energyCard: some View {
        let ts = trips.filter { t in interval.map { $0.contains(t.startDate) } ?? true }
        let kwh = ts.map(\.kwh).reduce(0, +)
        let km = ts.map(\.km).reduce(0, +)
        if km >= 5, kwh > 0 {
            Card(title: "Strøm", symbol: "bolt.fill",
                 info: "Fra bilens batteri på de ture, Workeren har målt (ture over 5 km).") {
                HStack(spacing: 0) {
                    tile(DK.num(kwh, 0), "kWh brugt")
                    tile(DK.num(kwh / km * 100, 1), "kWh/100 km")
                    tile(DK.num(kwh / 77, 1), "fulde batterier")
                }
            }
        }
    }

    /// The five most frequent destinations with their visit count. Drives are grouped by where
    /// the car stopped (within 150 m), not by the address text: the geocoder gives the same spot
    /// as "Avderødvej 32" one day and "32A" the next.
    private func topPlaces(_ es: [DriveLogEntry]) -> [(key: String, value: Int)] {
        struct Spot { var at: LogPlace?; var names: [String: Int]; var n: Int }
        var spots: [Spot] = []
        for e in es where !e.toText.isEmpty {
            let i = spots.firstIndex { s in
                if let p = e.to, let c = s.at { return c.distance(to: p) < 150 }
                return s.names[e.toText] != nil
            }
            if let i {
                spots[i].n += 1
                spots[i].names[e.toText, default: 0] += 1
                if spots[i].at == nil { spots[i].at = e.to }
            } else {
                spots.append(Spot(at: e.to, names: [e.toText: 1], n: 1))
            }
        }
        // The name used most often there; on a tie the shortest ("Hjem" before an address).
        let named = spots.map { s -> (key: String, value: Int) in
            let name = s.names.max { $0.value != $1.value ? $0.value < $1.value : $0.key.count > $1.key.count }?.key ?? ""
            return (name, s.n)
        }
        return Array(named.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(5))
    }

    @ViewBuilder private func placesCard(_ es: [DriveLogEntry]) -> some View {
        let top = topPlaces(es)
        if !top.isEmpty {
            Card(title: "Oftest kørt til", symbol: "mappin.and.ellipse") {
                VStack(spacing: 8) {
                    ForEach(Array(top.enumerated()), id: \.offset) { i, p in
                        HStack(spacing: 10) {
                            Text("\(i + 1)").font(.fig(.callout, .bold)).foregroundStyle(.secondary).frame(width: 18)
                            Text(p.key).font(.fig(.callout)).lineLimit(1)
                            Spacer(minLength: 8)
                            Text("\(p.value)×").font(.fig(.callout, .semibold)).monospacedDigit()
                        }
                    }
                }
            }
        }
    }

    private func factsCard(_ es: [DriveLogEntry]) -> some View {
        Card(title: "Sjove fakta", symbol: "sparkles",
             info: "Tryk på et kort for at vende det og se historien bag tallet. Kort med en bestemt tur kan vise ruten.") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10, alignment: .top)], alignment: .leading, spacing: 10) {
                ForEach(facts(es)) { f in
                    FactTile(fact: f) { id in routeEntry = log.entries.first { $0.id == id } }
                }
            }
        }
    }

    // MARK: Facts

    /// One fact: a big number and what it is; the back tells the story behind it.
    struct Fact: Identifiable {
        let symbol: String
        let value: String
        let caption: String
        var detail: String = ""
        /// A drive whose route the back can show.
        var entryID: UUID? = nil
        var id: String { symbol + caption }
    }

    /// A comparable petrol car (Golf class) in Danish winter driving; 5.5 was the brochure figure
    /// and looked absurdly low next to real driving (12 Dec).
    static let petrolPer100 = 6.5

    private func facts(_ es: [DriveLogEntry]) -> [Fact] {
        var out: [Fact] = []
        let km = es.map(\.km).reduce(0, +)
        let sec = es.map { $0.end.timeIntervalSince($0.start) }.reduce(0, +)
        func date(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated).locale(DK.locale)) }
        func place(_ t: String) -> String { t.components(separatedBy: ",").first ?? t }
        func route(_ e: DriveLogEntry) -> String {
            let a = e.fromText.isEmpty ? "ukendt start" : place(e.fromText), b = e.toText.isEmpty ? "ukendt mål" : place(e.toText)
            return "\(a) → \(b)"
        }
        let days = Set(es.map { cal.startOfDay(for: $0.start) })
        let spanDays = max(1, (es.last?.end.timeIntervalSince(es.first?.start ?? .now) ?? 0) / 86_400)

        if km >= 40_075 / 10 {
            let years = 40_075 / (km / spanDays) / 365
            out.append(Fact(symbol: "globe.europe.africa.fill", value: "\(DK.num(km / 40_075 * 100, 0)) %", caption: "af vejen rundt om Jorden",
                            detail: "Jordens omkreds er 40.075 km. I dit tempo er du hele vejen rundt om \(DK.num(years, 1)) år."))
        }
        if km >= 10 {
            let ms = km / 299_792.458 * 1000
            out.append(Fact(symbol: "light.beacon.max.fill", value: "\(DK.num(ms, 1)) ms", caption: "tog dine km med lysets hastighed",
                            detail: "\(DK.num(km, 0)) km ved 299.792 km i sekundet. Du brugte \(DK.num(sec / 3600, 0)) timer."))
            let snailYears = km / 0.05 / 24 / 365   // garden snail ~0.05 km/h
            out.append(Fact(symbol: "tortoise.fill", value: "\(DK.num(snailYears, snailYears < 10 ? 1 : 0)) år", caption: "for en havesnegl at kravle dine km",
                            detail: "\(DK.num(km, 0)) km ved ca. 0,05 km/t – døgnet rundt, uden at sove."))
        }
        // A full battery (77 kWh) as potential energy: h = E / (m g), car ~1,850 kg.
        out.append(Fact(symbol: "arrow.up.to.line", value: "\(DK.num(77 * 3.6e6 / (1850 * 9.81) / 1000, 0)) km", caption: "op i luften kunne et fuldt batteri løfte bilen",
                        detail: "77 kWh = 277 millioner joule. Det løfter 1.850 kg ca. 15 km lodret – næsten dobbelt så højt som Mount Everest."))
        if let l = es.max(by: { $0.km < $1.km }) {
            let min = Int((l.end.timeIntervalSince(l.start) / 60).rounded())
            out.append(Fact(symbol: "arrow.up.right", value: "\(DK.num(l.km, 1)) km", caption: "længste tur, \(date(l.start))",
                            detail: "\(route(l)) · \(min) min · \(DK.num(l.km / max(1, Double(min)) * 60, 0)) km/t i snit", entryID: l.id))
        }
        if es.count >= 2 {
            let sorted = es.map(\.km).sorted()
            let median = sorted[sorted.count / 2]
            out.append(Fact(symbol: "equal.circle", value: "\(DK.num(km / Double(es.count), 1)) km",
                            caption: "en tur i snit (\(Int((sec / Double(es.count) / 60).rounded())) min)",
                            detail: "Halvdelen af dine \(es.count) ture er under \(DK.num(median, 1)) km."))
        }
        var perDay: [Date: Double] = [:]
        for e in es { perDay[cal.startOfDay(for: e.start), default: 0] += e.km }
        if days.count >= 3, let d = perDay.max(by: { $0.value < $1.value }) {
            let n = es.filter { cal.isDate($0.start, inSameDayAs: d.key) }.count
            out.append(Fact(symbol: "calendar", value: "\(DK.num(d.value, 0)) km", caption: "mest på én dag, \(date(d.key))",
                            detail: "\(n) ture den dag – \(DK.num(d.value / (km / Double(days.count)), 1)) gange en almindelig køredag."))
        }
        var byWeekday = [Double](repeating: 0, count: 7)
        for e in es { byWeekday[(cal.component(.weekday, from: e.start) + 5) % 7] += e.km }
        let names = ["Mandag", "Tirsdag", "Onsdag", "Torsdag", "Fredag", "Lørdag", "Søndag"]
        if days.count >= 4, let i = byWeekday.indices.max(by: { byWeekday[$0] < byWeekday[$1] }),
           let j = byWeekday.indices.min(by: { byWeekday[$0] < byWeekday[$1] }) {
            out.append(Fact(symbol: "calendar.day.timeline.left", value: names[i], caption: "den dag, du kører mest",
                            detail: "\(DK.num(byWeekday[i], 0)) km om \(names[i].lowercased())en. Stilleste dag: \(names[j].lowercased()) med \(DK.num(byWeekday[j], 0)) km."))
        }
        func minuteOfDay(_ d: Date) -> Int { cal.component(.hour, from: d) * 60 + cal.component(.minute, from: d) }
        if days.count >= 3 {
            if let e = es.min(by: { minuteOfDay($0.start) < minuteOfDay($1.start) }) {
                out.append(Fact(symbol: "sunrise.fill", value: "kl. \(DK.time(e.start))", caption: "tidligste afgang, \(date(e.start))",
                                detail: "\(route(e)) · \(DK.num(e.km, 1)) km", entryID: e.id))
            }
            if let e = es.max(by: { minuteOfDay($0.end) < minuteOfDay($1.end) }) {
                out.append(Fact(symbol: "moon.stars.fill", value: "kl. \(DK.time(e.end))", caption: "seneste ankomst, \(date(e.end))",
                                detail: "\(route(e)) · \(DK.num(e.km, 1)) km", entryID: e.id))
            }
        }
        if let e = es.filter({ $0.maxKmh != nil }).max(by: { ($0.maxKmh ?? 0) < ($1.maxKmh ?? 0) }), let top = e.maxKmh {
            out.append(Fact(symbol: "gauge.with.needle.fill", value: "\(DK.num(top, 0)) km/t", caption: "højeste fart (GPS)",
                            detail: "\(date(e.start)) på turen \(route(e)).", entryID: e.id))
        }
        if sec >= 3600 {
            let h = sec / 3600
            out.append(Fact(symbol: "tv.fill", value: "\(DK.num(h, 0)) t", caption: "bag rattet – \(Int(sec / 2700)) serieafsnit",
                            detail: "Regnet med 45 min pr. afsnit. Det er \(DK.num(sec / Double(max(1, days.count)) / 60, 0)) min pr. køredag."))
        }
        // Longest run of consecutive days with at least one drive.
        let sortedDays = days.sorted()
        var best = sortedDays.isEmpty ? 0 : 1, run = 1
        for (a, b) in zip(sortedDays, sortedDays.dropFirst()) {
            run = cal.dateComponents([.day], from: a, to: b).day == 1 ? run + 1 : 1
            best = max(best, run)
        }
        if best >= 3 {
            out.append(Fact(symbol: "flame.fill", value: "\(best) dage", caption: "i træk med kørsel",
                            detail: "Du har kørt på \(days.count) af \(Int(spanDays.rounded(.up))) dage i perioden."))
        }
        let climb = es.compactMap(\.climbM).reduce(0, +)
        if climb >= 147 {
            out.append(Fact(symbol: "mountain.2.fill", value: "\(DK.num(climb / 147, 0)) ×", caption: "Himmelbjerget op ad bakke",
                            detail: "\(DK.num(climb, 0)) m op i alt. Himmelbjerget er 147 m. Noget af strømmen kommer tilbage på vej ned."))
        } else if climb >= 35 {
            out.append(Fact(symbol: "mountain.2.fill", value: "\(DK.num(climb / 34.8, 0)) ×", caption: "Rundetårn op ad bakke",
                            detail: "\(DK.num(climb, 0)) m op i alt. Rundetårn er 34,8 m."))
        }
        let shortTrips = es.filter { $0.km < 3 }
        if shortTrips.count >= 3 {
            let skm = shortTrips.map(\.km).reduce(0, +)
            out.append(Fact(symbol: "figure.walk", value: "\(shortTrips.count)", caption: "ture under 3 km",
                            detail: "Tilsammen \(DK.num(skm, 1)) km – en gåtur på \(DK.num(skm / 5, 1)) timer i 5 km/t."))
        }
        // Energy from the Worker's trips in the period.
        let ts = trips.filter { t in interval.map { $0.contains(t.startDate) } ?? true }
        let kwh = ts.map(\.kwh).reduce(0, +), tkm = ts.map(\.km).reduce(0, +)
        if kwh >= 5 {
            let liters = tkm * Self.petrolPer100 / 100
            let saved = liters * 13.5 - kwh * 2.5
            if saved > 0 {
                out.append(Fact(symbol: "banknote.fill", value: "\(DK.num(saved, 0)) kr.", caption: "sparet mod en benzinbil",
                                detail: "Strøm \(DK.num(kwh * 2.5, 0)) kr. (\(DK.num(kwh, 0)) kWh à 2,50) mod benzin \(DK.num(liters * 13.5, 0)) kr. (\(DK.num(liters, 0)) l à 13,50) på \(DK.num(tkm, 0)) km."))
            }
            // Petrol holds ~8.9 kWh per litre; most of it becomes heat in an engine.
            let petrolKwh = liters * 8.9
            if petrolKwh > kwh * 1.5 {
                out.append(Fact(symbol: "flame.circle.fill", value: "\(DK.num(petrolKwh / kwh, 1)) ×", caption: "så meget energi ville en benzinbil bruge",
                                detail: "\(DK.num(liters, 0)) l benzin rummer \(DK.num(petrolKwh, 0)) kWh (8,9 kWh pr. liter). ID.3'en brugte \(DK.num(kwh, 0)) kWh. Resten bliver til varme i motoren."))
            }
            let bikeHours = kwh / 0.1   // a fit person pedals ~100 W for hours
            out.append(Fact(symbol: "figure.indoor.cycle", value: bikeHours >= 48 ? "\(DK.num(bikeHours / 24, 0)) døgn" : "\(DK.num(bikeHours, 0)) t",
                            caption: "i træk på motionscykel for at lave strømmen",
                            detail: "\(DK.num(kwh, 0)) kWh ved 100 W, som en motionist kan holde i timevis – uden søvn og pauser."))
            out.append(Fact(symbol: "takeoutbag.and.cup.and.straw.fill", value: DK.num(kwh * 860 / 550, 0), caption: "burgere i ren energi",
                            detail: "1 kWh er 860 kcal; en burger ca. 550 kcal. Så meget energi har bilen brugt på \(DK.num(tkm, 0)) km."))
        }
        if km >= 20 {
            let liters = km * Self.petrolPer100 / 100
            out.append(Fact(symbol: "leaf.fill", value: "\(DK.num(liters * 2.3, 0)) kg", caption: "CO₂ en benzinbil ville udlede",
                            detail: "\(DK.num(km, 0)) km i en benzinbil: \(DK.num(liters, 0)) l (6,5 l/100 km) à 2,3 kg CO₂. Strømmens egen CO₂ er ikke trukket fra."))
        }
        let work = es.filter(\.business).map(\.km).reduce(0, +)
        if work > 0, km > 0 {
            out.append(Fact(symbol: "briefcase.fill", value: "\(DK.num(work * log.rate, 0)) kr.", caption: "kørselsgodtgørelse",
                            detail: "\(DK.num(work, 0)) km tjenstligt (\(DK.num(work / km * 100, 0)) % af kørslen) à \(DK.num(log.rate, 2)) kr."))
        }
        return out
    }

    // MARK: Helpers

    /// Stored routes: the recorded one, else an estimate made earlier.
    private func loadLines(_ es: [DriveLogEntry]) -> [RouteLine] {
        es.compactMap { e in
            var pts = RouteStore.load(e.id)
            let estimated = pts.count < 2
            if estimated { pts = RouteStore.load(e.id, estimate: true) }
            guard pts.count >= 2 else { return nil }
            return RouteLine(id: e.id, coords: pts.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) },
                             business: e.business, estimated: estimated)
        }
    }

    private func duration(_ sec: Double) -> String {
        let m = Int((sec / 60).rounded())
        return m >= 60 ? "\(m / 60) t \(m % 60)" : "\(m) min"
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.fig(.title2, .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .animation(.snappy, value: value)
            Text(label).font(.fig(.caption)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One drive's route on a map (the Kørebog editor).
struct DriveRouteMap: View {
    let entry: DriveLogEntry
    @State private var coords: [CLLocationCoordinate2D] = []

    var body: some View {
        Map(initialPosition: .automatic) {
            if coords.count >= 2 {
                MapPolyline(coordinates: coords).stroke(entry.business ? Color.teal : Color.blue, lineWidth: 4)
            }
            if let a = entry.from {
                Marker(entry.fromText.isEmpty ? "Start" : entry.fromText, systemImage: "flag.fill",
                       coordinate: CLLocationCoordinate2D(latitude: a.lat, longitude: a.lon)).tint(.green)
            }
            if let b = entry.to {
                Marker(entry.toText.isEmpty ? "Mål" : entry.toText, systemImage: "flag.checkered",
                       coordinate: CLLocationCoordinate2D(latitude: b.lat, longitude: b.lon)).tint(.red)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .frame(height: 240)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .id(coords.count)
        .task(id: entry.id) {
            var pts = RouteStore.load(entry.id)
            if pts.count < 2 { pts = RouteStore.load(entry.id, estimate: true) }
            if pts.count < 2 { pts = await RouteEstimator.route(for: entry) ?? [] }
            coords = pts.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        }
    }
}

/// A road route for a drive recorded before routes were kept: Apple's driving directions from
/// start to destination, choosing among the alternatives the one whose length is closest to the
/// km the drive measured. Saved, so each drive is asked once.
@MainActor
enum RouteEstimator {
    static func route(for e: DriveLogEntry) async -> [LogPlace]? {
        let cached = RouteStore.load(e.id, estimate: true)
        if cached.count >= 2 { return cached }
        guard let a = e.from, let b = e.to, a.distance(to: b) > 150 else { return nil }
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: a.lat, longitude: a.lon)))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: b.lat, longitude: b.lon)))
        req.transportType = .automobile
        req.requestsAlternateRoutes = true
        guard let resp = try? await MKDirections(request: req).calculate() else { return nil }
        let target = e.km * 1000
        guard let best = resp.routes.min(by: { abs($0.distance - target) < abs($1.distance - target) }) else { return nil }
        let n = best.polyline.pointCount
        var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: n)
        best.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: n))
        let pts = RouteStore.thin(coords.map { LogPlace(lat: $0.latitude, lon: $0.longitude) })
        guard pts.count >= 2 else { return nil }
        RouteStore.save(e.id, pts, estimate: true)
        return pts
    }
}

/// A fact that turns over when tapped: the number on the front, the story (and a route) on the back.
private struct FactTile: View {
    let fact: DriveStatsView.Fact
    let showRoute: (UUID) -> Void
    @State private var flipped = false
    @State private var frontH: CGFloat = 92
    @State private var backH: CGFloat = 92

    var body: some View {
        // One continuous turn: both sides are always there, and which one shows is decided by
        // the animated angle itself (front up to 90°, back after), so nothing is swapped and
        // nothing blinks. The height follows the same spring from one side's height to the
        // other's. (Builds 309-313 swapped the content mid-turn: it blinked.)
        let angle = flipped ? 180.0 : 0.0
        ZStack(alignment: .topLeading) {
            front
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { frontH = $0 }
                .modifier(FlipFace(angle: angle, isBack: false))
            back
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { backH = $0 }
                .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                .modifier(FlipFace(angle: angle, isBack: true))
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: max(92, flipped ? backH : frontH), alignment: .top)
        .padding(10)
        .background(flipped ? Color.teal.opacity(0.14) : Color(.tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.spring(duration: 0.6, bounce: 0.2)) { flipped.toggle() } }
        .sensoryFeedback(.selection, trigger: flipped)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(flipped ? "Vend tilbage" : "Vis historien bag tallet")
    }

    private var front: some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: fact.symbol).font(.fig(.callout)).foregroundStyle(.teal)
                .symbolEffect(.bounce, value: flipped)
            Text(fact.value).font(.fig(.title3, .bold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .animation(.snappy, value: fact.value)   // counts when the period changes
            Text(fact.caption).font(.fig(.caption)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var back: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(fact.detail.isEmpty ? fact.caption : fact.detail)
                .font(.fig(.caption))
                .fixedSize(horizontal: false, vertical: true)
            if let id = fact.entryID {
                Button { showRoute(id) } label: {
                    Label("Vis ruten", systemImage: "map").font(.fig(.caption, .semibold))
                }
                .buttonStyle(.bordered).tint(.teal).controlSize(.small)
            }
        }
    }
}

/// Shows a side of a turning tile only while it faces the viewer: the front up to 90°, the back
/// after. Animatable, so it switches at exactly the edge-on moment of the animated turn.
private struct FlipFace: ViewModifier, Animatable {
    var angle: Double
    let isBack: Bool

    nonisolated var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity((angle > 90) == isBack ? 1 : 0)
    }
}
