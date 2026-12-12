//
//  ContentView.swift
//  ID3Maps host app.
//
//  Shows the car's real state (fetched from the Worker), lets you save the
//  Worker status token once, and shows/exports the shared log (the log is how we
//  see what Apple Maps asked the extension).
//

import SwiftUI
import WidgetKit
import Charts
import UIKit
import Intents

struct ContentView: View {
    @State private var profile: VehicleProfile?
    @State private var loadError: String?
    @State private var live: VehicleState?
    @State private var liveNote = "Henter…"
    @State private var hasToken = SharedStore.string(.statusToken)?.isEmpty == false
    @State private var tokenInput = ""
    @State private var entries: [LogEntry] = []
    /// Set → the share sheet opens with exactly this file (sheet(item:) avoids the empty first sheet).
    @State private var exportFile: ExportFile?
    @State private var mapTrip: Trip?
    @State private var logSentAt: Date?
    @State private var siriStatus = "unknown"
    @State private var trips: [Trip] = []
    @State private var tripsNote = ""
    @State private var bands: [TempBand] = []
    @State private var gpsOn = GPSRecorder.shared.enabled
    @State private var gpsNote = ""
    /// Regular on wide screens: the foldable iPhone's inner display, landscape on big phones, iPad.
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The window's real width in points. The foldable's inner display may still report a
    /// compact size class, so the layout decides on width (>= 700 pt = wide).
    @State private var windowWidth: CGFloat = 0
    private var wide: Bool { sizeClass == .regular || windowWidth >= 700 }

    var body: some View {
        TabView {
            NavigationStack { carTab.navigationTitle("ID.3") }
                .tabItem { Label("Bil", systemImage: "car.fill") }
            NavigationStack { tripsTab.navigationTitle("Ture") }
                .tabItem { Label("Ture", systemImage: "road.lanes") }
            NavigationStack { chargingTab.navigationTitle("Ladning") }
                .tabItem { Label("Ladning", systemImage: "bolt.car.fill") }
            NavigationStack { DriveLogView().navigationTitle("Kørebog") }
                .tabItem { Label("Kørebog", systemImage: "book.closed.fill") }
            NavigationStack { moreTab.navigationTitle("Mere") }
                .tabItem { Label("Mere", systemImage: "gearshape") }
        }
        .tint(.teal)
        .background(GeometryReader { g in
            Color.clear
                .onAppear { noteWindow(g.size) }
                .onChange(of: g.size) { _, new in noteWindow(new) }
        })
        .onAppear { reload(); Task { await refreshLive() } }
        .task { await liveLoop() }
        .sheet(item: $exportFile) { file in ShareSheet(items: [file.url]) }
        .sheet(item: $mapTrip) { t in TripMapSheet(trip: t) }
    }

    private func noteWindow(_ size: CGSize) {
        guard abs(size.width - windowWidth) >= 1 else { return }
        let layoutChanged = windowWidth == 0 || (size.width >= 700) != (windowWidth >= 700)
        windowWidth = size.width
        // Logged only when the layout can change (first time, or across the wide-screen width),
        // not at every rotation or app switch (21 lines on 5 Dec).
        guard layoutChanged else { return }
        let cls = sizeClass == .regular ? "regular" : sizeClass == .compact ? "compact" : "?"
        let screen = UIScreen.main.bounds.size
        SharedLog.shared.log(String(format: "window %.0f x %.0f pt (screen %.0f x %.0f, scale %.1f), width class %@ -> %@",
                                    size.width, size.height, screen.width, screen.height, UIScreen.main.scale,
                                    cls, wide ? "columns" : "one column"), category: "app")
    }

    // MARK: Tabs

    /// One column on a phone. On a wide screen (foldable inner display, landscape) the cards flow
    /// into columns of at least 380 pt; pages that read top to bottom (`grid: false`, e.g. trips
    /// grouped by day) keep one column but at a readable width instead of stretching edge to edge.
    @ViewBuilder private func pageLayout<C: View>(grid: Bool, @ViewBuilder _ content: () -> C) -> some View {
        if wide && grid {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: 14, alignment: .top)],
                      alignment: .leading, spacing: 14) { content() }
                .padding(.horizontal, 20).padding(.vertical, 12)
        } else if wide {
            VStack(spacing: 14) { content() }
                .frame(maxWidth: 760)
                .padding(.horizontal, 20).padding(.vertical, 12)
                .frame(maxWidth: .infinity)
        } else {
            VStack(spacing: 14) { content() }
                .padding(.horizontal, 16).padding(.vertical, 8)
        }
    }

    private func scrollPage<C: View>(grid: Bool = true, @ViewBuilder _ content: () -> C) -> some View {
        ScrollView {
            pageLayout(grid: grid, content)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { reload(); await Task { await refreshLive() }.value } // own task: SwiftUI cancels the refresh task when the view redraws
    }

    private var carTab: some View {
        ScrollView {
            if wide, let s = live {
                // Maps' card goes right when nothing else would fill that column.
                let right = s.isCharging || obd.power.count >= 2
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 14) {
                        heroCard(s)
                        if right, let m = s.model { mapsCard(m) }
                        problemLine
                    }
                    VStack(spacing: 14) {
                        if s.isCharging { chargingNowCard(s) }
                        powerCard
                        if !right, let m = s.model { mapsCard(m) }
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
            } else {
                pageLayout(grid: false) {
                    if let s = live {
                        heroCard(s)
                        if s.isCharging { chargingNowCard(s) }
                        powerCard
                        if let m = s.model { mapsCard(m) }
                    } else {
                        Card { Text(liveNote).foregroundStyle(.secondary) }
                    }
                    problemLine
                }
            }
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { reload(); await Task { await refreshLive() }.value }
    }

    /// Only a problem is worth a line on the front page.
    @ViewBuilder private var problemLine: some View {
        if live != nil, !liveNote.isEmpty {
            Text(liveNote).font(.fig(.footnote)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var powerCard: some View {
        if obd.power.count >= 2 {
            Card(title: "Batteriets effekt", symbol: "bolt.horizontal", info: PowerChart.info) {
                PowerChart(points: obd.power)
            }
        }
    }

    /// Battery ring, range and the chips; the data age only when it is getting old.
    private func heroCard(_ s: VehicleState) -> some View {
                Card {
                    HStack(alignment: .center, spacing: 20) {
                        BatteryRing(soc: s.stateOfCharge, charging: s.isCharging)
                        VStack(alignment: .leading, spacing: 4) {
                            if let r = s.rangeKm {
                                Text("\(Int(r.rounded())) km").font(.fig(.title, .bold)).monospacedDigit()
                                Text("rækkevidde ifølge bilen").font(.fig(.caption)).foregroundStyle(.secondary)
                            }
                            let f = Freshness.of(s)
                            if f.level != .fresh { Label {
                                Text(f.text).foregroundStyle(f.level == .fresh ? Color.secondary : freshColor(f.level))
                            } icon: {
                                Image(systemName: f.level == .fresh ? "clock" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(freshColor(f.level))
                            }
                            .font(.fig(.caption)).padding(.top, 6)
                            .fixedSize(horizontal: false, vertical: true) }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.bottom, 8)
                    chips(for: s)
                }
    }

    @ViewBuilder private func chips(for s: VehicleState) -> some View {
        let warm = s.model?.batteryWarm == true
        // A flow layout: ViewThatFits inside the wide grid measured the row but drew the column,
        // so the chips spilled out of the card on the foldable's inner display.
        FlowLayout(spacing: 8) { chipList(s, warm: warm) }
    }

    @ViewBuilder private func chipList(_ s: VehicleState, warm: Bool) -> some View {
        if gpsOn, GPSRecorder.shared.isRecording { StatusChip(text: "GPS måler", symbol: "location.fill", tint: .blue) }
        StatusChip(text: warm ? "Varmt batteri" : "Koldt batteri", symbol: warm ? "thermometer.sun.fill" : "snowflake", tint: warm ? .orange : .cyan)
    }

    /// Live charging: power now, time to full, and this session's power per SoC over Maps' curve.
    private func chargingNowCard(_ s: VehicleState) -> some View {
        let ac = s.chargeKind == "ac"
        return Card(title: "Ladning nu", symbol: "bolt.fill",
                    info: ac ? "Grøn = denne ladning (målt). På AC lader bilen med en fast effekt, som laderen giver."
                             : "Grøn = denne ladning (målt). Stiplet grå = den kurve, Maps regner ladetid ud fra.") {
            HStack(spacing: 12) {
                stat("Effekt", s.chargePowerW.map { String(format: "%.0f kW", $0 / 1000) } ?? "–")
                stat("Til fuld", s.minutesToFull.map { "\($0) min" } ?? "–")
                stat("Type", (s.chargeKind ?? "?").uppercased())
            }
            let samples = (s.chargeSamples ?? []).sorted { $0.soc < $1.soc }
            let expected = ac ? [] : (profile.map { curvePoints(profile: $0, hints: s.model) } ?? [])
            let topKw = max(samples.map(\.kw).max() ?? 0, (s.chargePowerW ?? 0) / 1000)
            if samples.count >= 2 || !expected.isEmpty || (ac && s.chargePowerW != nil) {
                Chart {
                    ForEach(expected) { pt in
                        LineMark(x: .value("Batteri", pt.soc), y: .value("kW", pt.kw), series: .value("Kurve", "Maps"))
                            .foregroundStyle(.gray.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 4]))
                    }
                    ForEach(Array(smoothed(samples).enumerated()), id: \.offset) { _, p in
                        LineMark(x: .value("Batteri", p.0), y: .value("kW", p.1), series: .value("Kurve", "Nu"))
                            .foregroundStyle(.green)
                            .lineStyle(StrokeStyle(lineWidth: 3))
                    }
                    ForEach(samples, id: \.self) { x in
                        PointMark(x: .value("Batteri", x.soc * 100), y: .value("kW", x.kw))
                            .foregroundStyle(.green.opacity(0.35))
                            .symbolSize(18)
                    }
                    if let now = s.chargePowerW {
                        PointMark(x: .value("Batteri", s.stateOfCharge * 100), y: .value("kW", now / 1000))
                            .foregroundStyle(.yellow)
                            .symbolSize(120)
                            .annotation(position: .top) { Text("nu").font(.fig(.caption2, .bold)) }
                    }
                }
                .chartXScale(domain: 0...100)
                .chartYScale(domain: 0...(ac ? max(12, topKw * 1.25) : max(50, topKw * 1.1)))
                .chartXAxisLabel("Batteri (%)")
                .chartYAxisLabel("kW")
                .frame(height: ac ? 140 : 200)
            }
        }
    }

    /// 3-point moving average (the SoC-derived samples are noisy at 1 % resolution).
    private func smoothed(_ xs: [ChargeSample]) -> [(Double, Double)] {
        guard xs.count >= 3 else { return xs.map { ($0.soc * 100, $0.kw) } }
        return xs.indices.map { i in
            let lo = max(0, i - 1), hi = min(xs.count - 1, i + 1)
            let w = xs[lo...hi]
            return (xs[i].soc * 100, w.map(\.kw).reduce(0, +) / Double(w.count))
        }
    }

    /// What Maps is told about consumption, in one card: per speed, then why.
    private func mapsCard(_ m: ModelHints) -> some View {
        Card(title: "Det regner Maps med" + (m.temperatureC.map { " · \(DK.num($0, 0)) °C" } ?? ""), symbol: "map",
             info: "Strømforbrug pr. 100 km med varme medregnet, som Apple Maps bruger til rækkevidde og ankomstprocent. " + mapsFootnote(m)) {
            let aux = m.auxPowerW ?? 500
            if let bins = m.consumptionBinsKwhPer100, bins.count == 10 {
                HStack(spacing: 0) {
                    tile(DK.num(SpeedBinsChart.value(bins: bins, auxW: aux, index: 2), 0) + " kWh", "by, 50 km/t")
                    tile(DK.num(SpeedBinsChart.value(bins: bins, auxW: aux, index: 4), 0) + " kWh", "landevej, 90")
                    tile(DK.num(SpeedBinsChart.value(bins: bins, auxW: aux, index: 6), 0) + " kWh", "motorvej, 130")
                }
                SpeedBinsChart(bins: bins, auxW: aux, coldW: min(aux, max(0, m.coldStartBoostW ?? 0)))
            } else if let k = m.consumptionKwhPer100 {
                tile(DK.num(k) + " kWh", "pr. 100 km i snit")
            }
        }
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.fig(.title2, .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.fig(.caption)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func mapsFootnote(_ m: ModelHints) -> String {
        var parts: [String] = []
        if let c = m.tripCalibration {
            let pct = Int(((c.factor - 1) * 100).rounded())
            if pct > 0 {
                parts.append("Tallene er \(pct) % højere end den rene beregning, fordi dine sidste \(c.n) ture (\(DK.num(c.km, 0)) km) viste, at bilen bruger så meget mere i virkeligheden.")
            } else if pct < 0 {
                parts.append("Tallene er \(-pct) % lavere end den rene beregning, fordi dine sidste \(c.n) ture (\(DK.num(c.km, 0)) km) viste, at bilen bruger mindre i virkeligheden.")
            }
        } else if m.consumptionSource != "trips" {
            parts.append("Bygger på bilens eget estimat plus en sikkerhedsmargen, indtil du har kørt et par længere ture.")
        }
        return parts.joined(separator: " ")
    }

    private var tripsTab: some View {
        scrollPage(grid: false) {
            if trips.isEmpty {
                Card { Text(tripsNote.isEmpty ? "Ingen ture endnu. En tur logges, når bilen har kørt mindst 5 km." : tripsNote).foregroundStyle(.secondary) }
            } else {
                if let c = live?.model?.tripCalibration {
                    let pct = Int(((c.factor - 1) * 100).rounded())
                    Card(title: "Kalibrering", symbol: "dial.medium",
                         info: "Bilen bruger \(abs(pct)) % \(pct >= 0 ? "mere" : "mindre") strøm end ren fysik siger. Maps får forbruget ganget med dette tal. Det bygger på \(c.sourceText).") {
                        HStack(alignment: .center) {
                            Text("×" + DK.num(c.factor, 2))
                                .font(.fig(size: 34, weight: .bold)).monospacedDigit()
                            Spacer()
                            Text("\(c.n) \(c.n == 1 ? "tur" : "ture") · \(DK.num(c.km, 0)) km")
                                .font(.fig(.caption, .semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                        }
                    }
                }
                if !bands.isEmpty { bandsCard }
                TripCharts(trips: trips)
                AnalysisPanel(question: "Giv et overblik over mine ture: forbrug, hvor godt Maps rammer, og hvad der påvirker forbruget mest.",
                              data: tripsDigest(trips.sorted { $0.start < $1.start }), allowsOwnQuestion: true)
                let shown = Array(trips.prefix(20))
                // Short trips' noisy values (up to ~40) would squeeze every other card's bars.
                let scale = (shown.filter { $0.km >= 20 }.flatMap { [$0.kwhPer100, $0.mapsValue] }.max() ?? 30) * 1.05
                let days = groupedByDay(shown)
                ForEach(days) { group in
                    HStack {
                        Text(group.day).font(.fig(.title3, .bold))
                        Spacer()
                        if group.id == days.first?.id {
                            InfoButton(text: "Brugte = kWh pr. 100 km ud fra batteriets fald. Maps = det forbrug, Maps fik for samme fart og temperatur, med den kalibrering der gjaldt da. Ture under 20 km sammenlignes ikke med Maps og tæller ikke med, fordi batteriet kun melder hele procent: på få km bliver forskellen tilfældig.")
                        }
                    }
                    .padding(.top, 6)
                    ForEach(group.trips) { t in
                        TripCard(trip: t, scale: scale)
                            .contentShape(Rectangle())
                            .onTapGesture { mapTrip = t }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityHint("Vis ruten på kort")
                    }
                }
            }
        }
    }

    /// Every 5 °C band the car has been driven or charged in: its own factor and charge-curve status.
    private var bandsCard: some View {
        Card(title: "Temperaturbånd", symbol: "thermometer.snowflake",
             info: "Bilen bruger forskelligt efter temperaturen. Hvert bånd på 5 °C husker sine egne seneste 15 ture, så vinteren stadig er kendt til foråret. Maps bruger båndet for dagens temperatur.") {
            VStack(spacing: 2) {
                ForEach(bands) { b in bandRow(b) }
            }
            HStack(spacing: 14) {
                Text("Ladekurve lært:").foregroundStyle(.secondary)
                Label("varmt batteri", systemImage: "bolt.fill").foregroundStyle(.orange)
                Label("koldt", systemImage: "bolt.fill").foregroundStyle(.cyan)
            }
            .font(.fig(.caption2))
        }
    }

    private func bandRow(_ b: TempBand) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(b.band) til \(b.band + 5) °C")
                    .font(.fig(.callout, b.current ? .semibold : .regular)).monospacedDigit()
                if b.current { Text("i dag").font(.fig(.caption2, .bold)).foregroundStyle(.teal) }
            }
            .fixedSize()
            Spacer(minLength: 8)
            if let f = b.factor {
                Text("×" + DK.num(f, 2)).font(.fig(.callout, .bold)).monospacedDigit().fixedSize()
                Text("\(DK.num(b.km, 0)) km").font(.fig(.caption)).foregroundStyle(.secondary).monospacedDigit().fixedSize()
            } else {
                Text(b.km > 0 ? "\(DK.num(b.km, 0)) km – for lidt" : "ingen ture").font(.fig(.caption)).foregroundStyle(.tertiary).fixedSize()
            }
            HStack(spacing: 2) {
                Image(systemName: "bolt.fill").foregroundStyle(b.chargeWarm > 0 ? Color.orange : Color.clear)
                Image(systemName: "bolt.fill").foregroundStyle(b.chargeCold > 0 ? Color.cyan : Color.clear)
            }
            .font(.fig(.caption))
        }
        .padding(.vertical, 8).padding(.horizontal, 10)
        .background(b.current ? Color.teal.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private struct DayGroup: Identifiable { let day: String; var trips: [Trip]; var id: String { day } }

    private func groupedByDay(_ trips: [Trip]) -> [DayGroup] {
        var out: [DayGroup] = []
        for t in trips {
            let d = DK.day(t.startDate)
            if out.last?.day == d { out[out.count - 1].trips.append(t) } else { out.append(DayGroup(day: d, trips: [t])) }
        }
        return out
    }

    private var chargingTab: some View {
        scrollPage {
            if let p = profile {
                let m = live?.model
                let points = curvePoints(profile: p, hints: m)
                Card(title: "Ladekurven Maps bruger", symbol: "chart.xyaxis.line",
                     info: "Kurven viser, hvor mange kW bilen tager imod ved hver batteriprocent på en hurtiglader. Maps bruger den til at regne ladetid og ladestop ud. " + chargeConditions(m)) {
                    if points.isEmpty {
                        Text("Ingen kurve.").foregroundStyle(.secondary)
                    } else {
                        Chart(points) { pt in
                            AreaMark(x: .value("Batteri", pt.soc), y: .value("kW", pt.kw))
                                .foregroundStyle(.teal.opacity(0.15).gradient)
                            LineMark(x: .value("Batteri", pt.soc), y: .value("kW", pt.kw))
                                .foregroundStyle(.teal)
                            PointMark(x: .value("Batteri", pt.soc), y: .value("kW", pt.kw))
                                .foregroundStyle(pt.learned ? Color.green : Color.gray)
                                .symbolSize(pt.learned ? 60 : 25)
                        }
                        .chartXScale(domain: 0...100)
                        .chartXAxis {
                            AxisMarks(values: [0.0, 20, 40, 60, 80, 100]) { v in
                                AxisGridLine()
                                AxisValueLabel { if let x = v.as(Double.self) { Text("\(Int(x)) %") } }
                            }
                        }
                        .chartYAxisLabel("kW")
                        .frame(height: 200)
                        HStack(spacing: 16) {
                            legend(.green, "målt ved dine ladninger")
                            legend(.gray, "standardkurve")
                        }
                        .font(.fig(.caption))

                        let capacityKwh = p.adjusted(with: m).profile.battery.usableCapacityWh / 1000
                        HStack(spacing: 12) {
                            if let mins = chargeMinutes(from: 10, to: 80, points: points, capacityKwh: capacityKwh) {
                                stat("fra 10 til 80 %", "\(Int(mins.rounded())) min")
                            }
                            if let peak = points.map(\.kw).max() { stat("højeste effekt", "\(Int(peak.rounded())) kW") }
                        }
                        .padding(.top, 4)
                    }
                }
                if let m {
                    Card(title: "Det har appen lært", symbol: "brain",
                         info: "Appen lærer automatisk, hver gang bilen hurtiglader. Varmt batteri (lige efter kørsel) og koldt batteri læres hver for sig, fordi et koldt batteri lader langsommere. Hvert temperaturbånd har sin egen kurve; Maps får den, der passer til vejret og batteriet lige nu (den fede linje). Mangler den, låner appen fra den nærmeste temperatur.") {
                        let curve = m.chargeCurveKw ?? []
                        let learned = curve.compactMap { $0 }.count
                        if learned > 0 {
                            Text("\(learned) af \(max(curve.count, 11)) punkter målt · \(m.chargeSessions ?? 0) \((m.chargeSessions ?? 0) == 1 ? "ladning" : "ladninger") · \(m.chargeCurveWarm == true ? "varmt" : "koldt") batteri")
                                .font(.fig(.callout))
                            if let gaps = missingRanges(curve) {
                                Text("Mangler: \(gaps)").font(.fig(.caption)).foregroundStyle(.secondary)
                            }
                        } else {
                            Text("Ingen målinger ved den temperatur endnu – Maps bruger standardkurven.")
                                .font(.fig(.callout))
                        }
                        if let all = m.chargeCurves, !all.isEmpty {
                            LearnedCurvesView(curves: all, active: m.chargeCurveActive)
                                .padding(.vertical, 4)
                        }
                        if let c = m.capacityKwhNet {
                            KeyValue(key: "Brugbart batteri", value: "\(Int(c)) kWh")
                        }
                    }
                }
            }
        }
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).foregroundStyle(.secondary)
        }
    }

    /// The conditions the curve applies to, in plain words.
    private func chargeConditions(_ m: ModelHints?) -> String {
        var parts: [String] = []
        if let m {
            parts.append(m.chargeCurveWarm == true ? "Gælder et varmt batteri" : "Gælder et koldt batteri")
            if let t = m.temperatureC { parts[0] += " ved \(DK.num(t, 0)) °C ude" }
            parts[0] += "."
            if let x = m.chargePowerScale, x < 0.99 {
                parts.append("Kulden trækker effekten ned med \(Int(((1 - x) * 100).rounded())) %.")
            }
        }
        parts.append("Tiden forudsætter, at laderen kan levere fuld effekt. Deler du laderen med en anden bil, går det langsommere.")
        return parts.joined(separator: " ")
    }

    /// Battery ranges whose curve points are not learned yet, e.g. "0–10 % og 80–100 %".
    private func missingRanges(_ curve: [Double?]) -> String? {
        guard curve.count >= 2 else { return nil }
        let step = 100 / (curve.count - 1)
        var ranges: [(Int, Int)] = []
        for (i, v) in curve.enumerated() where v == nil {
            let pct = i * step
            if let last = ranges.last, last.1 == pct - step { ranges[ranges.count - 1].1 = pct } else { ranges.append((pct, pct)) }
        }
        guard !ranges.isEmpty else { return nil }
        let texts = ranges.map { $0.0 == $0.1 ? "\($0.0) %" : "\($0.0)–\($0.1) %" }
        return texts.count == 1 ? texts[0] : texts.dropLast().joined(separator: ", ") + " og " + texts.last!
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.fig(.title2, .bold)).monospacedDigit()
            Text(label).font(.fig(.caption)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// "0.1.0 (build 84)" — the build number is the GitHub Actions run that made the IPA.
    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "?"
        let b = info?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (build \(b))"
    }

    private var moreTab: some View {
        List {
            if !hasToken { connectionSection }
            Section {
                gpsRow
                obdRow
            }
            logSection
            Section {
                NavigationLink {
                    advancedPage.navigationTitle("Avanceret")
                } label: {
                    Label("Avanceret", systemImage: "wrench.and.screwdriver")
                }
            }
            Section {
                row("Version", appVersion)
            }
        }
        .refreshable { reload(); await Task { await refreshLive() }.value } // own task: SwiftUI cancels the refresh task when the view redraws
    }

    @State private var obdOn = OBDManager.shared.enabled
    @State private var obd = OBDManager.shared.status()

    private var gpsRow: some View {
        HStack {
            Toggle(isOn: $gpsOn) {
                Label("GPS", systemImage: "location")
            }
            .onChange(of: gpsOn) { _, on in
                GPSRecorder.shared.enabled = on
                refreshGPSNote()
            }
            InfoButton(text: "Måler fart, højde og ruten til kørebogen. Vælg \"Altid\" som tilladelse, så turen måles uden at appen er åben. Ruterne bliver på telefonen; i loggen, der sendes til Workeren, er positionerne krypteret.\n\nTilladelse: \(GPSRecorder.shared.authorizationText)\nOptager nu: \(GPSRecorder.shared.isRecording ? "ja" : "nej")" + (gpsNote.isEmpty ? "" : "\n\(gpsNote)"))
        }
    }

    private var obdRow: some View {
        Group {
            HStack {
                Toggle(isOn: $obdOn) {
                    Label("OBD-dongle", systemImage: "cable.connector")
                }
                .onChange(of: obdOn) { _, on in
                    OBDManager.shared.enabled = on
                    obd = OBDManager.shared.status()
                }
                InfoButton(text: "Kun læsning, kun mens bilen kører med CarPlay og er tændt (over 13 V). Stopper straks, når CarPlay afbryder.")
            }
            if obdOn {
                NavigationLink {
                    obdPage.navigationTitle("OBD-dongle")
                } label: {
                    HStack {
                        Text("Dongle")
                        Spacer()
                        Text(obd.lastSocPct.map { DK.num($0) + " %" } ?? obd.state)
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
    }

    private var obdPage: some View {
        List {
            Section {
                row("Status", obd.state)
                if let d = obd.device { row("Dongle", d) }
                if let p = obd.lastSocPct { row("Batteri (live)", DK.num(p) + " %") }
                row("Kontrolleret mod VW", obd.validated ? "ja" : "ikke endnu")
                if let v = obd.volt12 { row("12 V-batteri", v) }
                if let t = obd.lastAnswer { row("Sidste svar", t.formatted(date: .omitted, time: .standard)) }
            }
            if obd.power.count >= 2 {
                Section { PowerChart(points: obd.power).padding(.vertical, 4) }
            }
            if !obd.decoded.isEmpty {
                Section { ForEach(obd.decoded) { d in row(d.label, d.value) } }
            }
            Section {
                if !obd.surveyValues.isEmpty {
                    NavigationLink {
                        List(obd.surveyValues) { d in row(d.label, d.value) }
                            .navigationTitle("Bilens værdier")
                    } label: {
                        Label("Fundne værdier (\(obd.surveyValues.count))", systemImage: "list.bullet.rectangle")
                    }
                }
                if let c = obd.calibration { row("Kalibrering", c) }
            }
        }
        .refreshable { obd = OBDManager.shared.status() }
        .onAppear { obd = OBDManager.shared.status() }
    }

    private var logSection: some View {
        Section("Log") {
            NavigationLink { LogView(entries: entries) } label: {
                Label("Vis log", systemImage: "doc.text.magnifyingglass")
            }
            .badge(entries.count)
            Button {
                Task { await LogUploader.upload(force: true); logSentAt = LogUploader.lastSent; reload() }
            } label: {
                HStack {
                    Label("Send til Workeren", systemImage: "arrow.up.circle")
                    Spacer()
                    if let t = logSentAt {
                        Label(Calendar.current.isDateInToday(t) ? t.formatted(date: .omitted, time: .shortened)
                                                                 : t.formatted(.dateTime.day().month().hour().minute()),
                              systemImage: "checkmark.circle.fill")
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .onAppear { logSentAt = LogUploader.lastSent }
            Button { exportLog() } label: { Label("Eksportér…", systemImage: "square.and.arrow.up") }
        }
    }

    private var advancedPage: some View {
        List {
            connectionSection
            Section("Maps og Siri") {
                if let p = profile { row("Bil i Maps", "\(p.vehicle.mapsMake) \(p.vehicle.mapsModel)") }
                row("Siri-tilladelse", siriStatus)
                Button("Anmod om Siri-tilladelse") { requestSiri() }
                Button("Send testinteraktion til Maps") { donateTestInteraction() }
                Button("Hent status nu") { Task { await refreshLive() } }
            }
            Section {
                Button("Ryd log", role: .destructive) { SharedLog.shared.clear(); reload() }
            }
        }
    }

    private func refreshGPSNote() {
        gpsNote = GPSRecorder.shared.lastUploadNote
    }

    private var connectionSection: some View {
        Section("Status-token") {
            if hasToken {
                row("Token", "gemt ✓")
            }
            SecureField(hasToken ? "Nyt token (valgfrit)" : "Indsæt status-token", text: $tokenInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Gem og hent status") {
                let t = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { return }
                SharedStore.setString(t, for: .statusToken)
                SharedLog.shared.log("status token saved", category: "app")
                tokenInput = ""
                hasToken = true
                Task { await refreshLive() }
            }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k); Spacer(); Text(v).foregroundStyle(.secondary) }
    }

    /// While the app is open: refetch every 60 s (every 30 s while charging).
    private func liveLoop() async {
        while !Task.isCancelled {
            // While the dongle is drawing the power chart, refresh it every 15 s.
            let fast = live?.isCharging == true || !obd.power.isEmpty
            try? await Task.sleep(for: .seconds(fast ? 15 : 60))
            if Task.isCancelled { return }
            // In the background (iOS keeps the app alive for GPS) a request is frozen mid-way and
            // always ends in a timeout: every "app refresh failed -1001" in the log of 29 Nov.
            // The extension and the widget keep Maps and the home screen up to date meanwhile.
            guard UIApplication.shared.applicationState == .active else { continue }
            obd = OBDManager.shared.status()
            await Task { await refreshLive() }.value
        }
    }

    /// "målt kl. 05.13", "målt i går kl. 21.40" or "målt 21/11 kl. 21.40": short enough for one line.
    private func measuredText(_ d: Date) -> String {
        let time = d.formatted(.dateTime.hour().minute().locale(DK.locale))
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "målt kl. \(time)" }
        if cal.isDateInYesterday(d) { return "målt i går kl. \(time)" }
        return "målt \(d.formatted(.dateTime.day().month(.defaultDigits).locale(DK.locale))) kl. \(time)"
    }

    private func freshColor(_ l: Freshness.Level) -> Color {
        switch l { case .fresh: .green; case .aging: .yellow; case .stale: .red }
    }

    private func ageText(_ d: Date) -> String {
        let minutes = Int(Date().timeIntervalSince(d) / 60)
        if minutes < 1 { return "lige nu" }
        if minutes < 90 { return "for \(minutes) min siden" }
        return "for \(minutes / 60) t \(minutes % 60) min siden"
    }

    // MARK: Actions

    private func reload() {
        do { profile = try VehicleProfile.load(); loadError = nil }
        catch { loadError = "\(error)" }
        entries = SharedLog.shared.entries()
        siriStatus = siriStatusText(INPreferences.siriAuthorizationStatus())
    }

    private func refreshLive() async {
        guard SharedStore.string(.statusToken)?.isEmpty == false else {
            liveNote = "Indsæt status-tokenet nedenfor for at hente bilens tal."
            return
        }
        do {
            let s = try await StatusClient.fetch(timeout: 8, retryOnTimeout: true)
            SharedStore.setCodable(s, for: .lastState)
            let changed = live.map { Int($0.stateOfCharge * 100) != Int(s.stateOfCharge * 100) || $0.isCharging != s.isCharging } ?? true
            live = s
            if changed { WidgetCenter.shared.reloadAllTimelines() }
            await DriveEvents.flush()
            liveNote = ""
            if let r = try? await TripsClient.fetch() { trips = r.trips; bands = r.bands ?? []; tripsNote = "" } else { tripsNote = "Kunne ikke hente turene." }
            await GPSRecorder.shared.flushQueue()
            await LogUploader.upload()
            refreshGPSNote()
        } catch {
            // A cancelled request is not a failure; keep what is shown.
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            SharedLog.shared.log("app refresh failed: \(error)", category: "app")
            let why: String = switch (error as? URLError)?.code {
            case .notConnectedToInternet?, .networkConnectionLost?: "ingen forbindelse"
            case .timedOut?: "serveren svarede for langsomt"
            default: "fejl – se loggen"
            }
            if let cached: VehicleState = SharedStore.codable(.lastState) {
                live = cached
                liveNote = "Ikke opdateret (\(why))"
            } else {
                liveNote = "Ingen data endnu (\(why))."
            }
        }
        entries = SharedLog.shared.entries()
    }

    private func requestSiri() {
        INPreferences.requestSiriAuthorization { status in
            let text = siriStatusText(status)
            SharedLog.shared.log("Siri auth -> \(text)", category: "app")
            Task { @MainActor in self.siriStatus = text }
        }
    }

    private func donateTestInteraction() {
        guard let p = profile else { return }
        let intent = INListCarsIntent()
        let response = INListCarsIntentResponse(code: .success, userActivity: nil)
        response.cars = [MapsCar.make(profile: p)]
        let interaction = INInteraction(intent: intent, response: response)
        interaction.donate { error in
            let msg = error.map { "donate error: \($0)" } ?? "donated INListCarsIntent"
            SharedLog.shared.log(msg, category: "app")
            Task { @MainActor in self.reload() }
        }
    }

    private func exportLog() {
        let text = SharedLog.shared.exportText()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("id3maps-log-\(Int(Date().timeIntervalSince1970)).txt")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            exportFile = ExportFile(url: url)
        } catch {
            SharedLog.shared.log("export failed: \(error)", category: "app")
        }
    }
}

/// Free (nonisolated) helper so it can be called from background completion
/// handlers under strict concurrency.
private func siriStatusText(_ s: INSiriAuthorizationStatus) -> String {
    switch s {
    case .authorized: return "authorized"
    case .denied: return "denied"
    case .restricted: return "restricted"
    case .notDetermined: return "notDetermined"
    @unknown default: return "unknown"
    }
}

/// UIKit share sheet bridge.
struct ExportFile: Identifiable {
    let url: URL
    var id: URL { url }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}


// MARK: - Charging curve helpers

private struct CurvePoint: Identifiable {
    let id: Int
    let soc: Double      // percent
    let kw: Double
    let learned: Bool
}

/// Every learned DC curve in one chart, with the one Maps gets right now drawn bold.
/// Each temperature band (5 °C) and battery state (warm/cold) is learned separately.
private struct LearnedCurvesView: View {
    let curves: [ChargeCurveInfo]
    let active: ChargeCurveKey?

    private static let palette: [Color] = [.blue, .orange, .teal, .red, .purple, .green, .pink, .brown]
    private func color(_ i: Int) -> Color { Self.palette[i % Self.palette.count] }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Alle dine hurtigladninger")
                .font(.fig(.subheadline, .semibold))
            Chart {
                ForEach(Array(curves.enumerated()), id: \.element) { i, c in
                    let isActive = c.key == active
                    ForEach(points(c), id: \.0) { p in
                        LineMark(x: .value("Batteri", p.0), y: .value("kW", p.1), series: .value("Kurve", c.label))
                            .foregroundStyle(color(i).opacity(isActive ? 1 : 0.55))
                            .lineStyle(StrokeStyle(lineWidth: isActive ? 3 : 1.5))
                        PointMark(x: .value("Batteri", p.0), y: .value("kW", p.1))
                            .foregroundStyle(color(i).opacity(isActive ? 1 : 0.55))
                            .symbolSize(isActive ? 40 : 20)
                    }
                }
            }
            .chartXScale(domain: 0...100)
            .chartXAxis {
                AxisMarks(values: [0, 20, 40, 60, 80, 100]) { v in
                    AxisGridLine()
                    AxisValueLabel { if let x = v.as(Int.self) { Text("\(x) %") } }
                }
            }
            .chartYAxisLabel("kW")
            .frame(height: 180)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Ladekurver for \(curves.count) temperaturer. Detaljer står i listen under grafen.")

            ForEach(Array(curves.enumerated()), id: \.element) { i, c in
                let isActive = c.key == active
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Circle().fill(color(i)).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(c.label + (isActive ? " · bruges nu" : ""))
                            .font(.fig(.callout, isActive ? .semibold : .regular))
                        Text(detail(c))
                            .font(.fig(.caption)).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if active == nil {
                Text("Ingen kurve passer til vejret lige nu – Maps bruger standardkurven.")
                    .font(.fig(.caption)).foregroundStyle(.secondary)
            }
        }
    }

    private func points(_ c: ChargeCurveInfo) -> [(Int, Double)] {
        c.curveKw.enumerated().compactMap { i, kw in kw.map { (i * 10, $0) } }
    }

    private func detail(_ c: ChargeCurveInfo) -> String {
        let pts = points(c)
        let n = c.sessions ?? 0
        var s = "\(n) \(n == 1 ? "ladning" : "ladninger")"
        if let lo = pts.first?.0, let hi = pts.last?.0 { s += ", målt \(lo)–\(min(hi + 10, 100)) %" }
        if let mx = pts.map(\.1).max() { s += ", op til \(Int(mx.rounded())) kW" }
        if let u = c.updated {
            s += ", senest " + Date(timeIntervalSince1970: u / 1000).formatted(.dateTime.day().month(.abbreviated))
        }
        return s
    }
}

/// The curve exactly as Maps receives it (baseline adapted with the live hints).
private func curvePoints(profile: VehicleProfile, hints: ModelHints?) -> [CurvePoint] {
    let params = profile.adjusted(with: hints).profile.chargingContract.vehicleParameters
    guard let energy = params.numbers("vehicle_energy_axis_wh"),
          let watts = params.numbers("vehicle_charge_axis_w"),
          energy.count == watts.count, let capacity = energy.last, capacity > 0
    else { return [] }
    let learned = hints?.chargeCurveKw ?? []
    return energy.indices.map { i in
        CurvePoint(id: i, soc: energy[i] / capacity * 100, kw: watts[i] / 1000,
                   learned: i < learned.count && learned[i] != nil)
    }
}

/// Minutes to charge from `a` % to `b` % along the curve (linear interpolation).
private func chargeMinutes(from a: Double, to b: Double, points: [CurvePoint], capacityKwh: Double) -> Double? {
    guard points.count > 1, b > a else { return nil }
    func power(at soc: Double) -> Double {
        for i in 1..<points.count where soc <= points[i].soc {
            let p0 = points[i - 1], p1 = points[i]
            let f = p1.soc == p0.soc ? 0 : (soc - p0.soc) / (p1.soc - p0.soc)
            return p0.kw + (p1.kw - p0.kw) * f
        }
        return points.last?.kw ?? 1
    }
    let steps = 70
    var minutes = 0.0
    for s in 0..<steps {
        let s0 = a + (b - a) * Double(s) / Double(steps)
        let s1 = a + (b - a) * Double(s + 1) / Double(steps)
        minutes += (s1 - s0) / 100 * capacityKwh / max(power(at: (s0 + s1) / 2), 1) * 60
    }
    return minutes
}
