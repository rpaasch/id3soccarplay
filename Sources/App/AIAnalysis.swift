//
//  AIAnalysis.swift
//  ID3Maps host app.
//
//  AI analysis of the charts with Apple's on-device language model (Foundation Models, iOS 26+
//  with Apple Intelligence on). The data never leaves the phone: the model runs locally and only
//  gets the per-trip aggregates (date, km, consumption, Maps' figure, temperature, speed).
//

import SwiftUI
#if canImport(FoundationModels)
import FoundationModels
#endif

#if canImport(FoundationModels)
/// The structured answer the on-device model fills in (guided generation), so the app can lay
/// it out properly instead of showing raw text with stray "**".
@available(iOS 26.0, *)
@Generable
struct AIAnalysisResult {
    @Guide(description: "Én kort, letforståelig sætning på dansk med det vigtigste fund, uden fagord.")
    var headline: String
    @Guide(description: "2 til 4 fund fra data, vigtigste først. Kun fund, der står i data.", .count(2...4))
    var points: [AIAnalysisPoint]
    @Guide(description: "Én eller to sætninger på dansk: hvad betyder det for ejeren i praksis.")
    var conclusion: String
}

@available(iOS 26.0, *)
@Generable
struct AIAnalysisPoint {
    @Guide(description: "Hvad fundet handler om.")
    var topic: AIAnalysisTopic
    @Guide(description: "Overskrift på dansk, højst 6 ord.")
    var title: String
    @Guide(description: "Forklaring på almindeligt dansk, 1-2 korte sætninger, med højst to tal.")
    var detail: String
}

@available(iOS 26.0, *)
@Generable
enum AIAnalysisTopic {
    case temperatur, fart, maps, turlaengde, tid, andet
}
#endif

/// What the panel shows: plain values, so the view needs no FoundationModels types.
struct AnalysisView: Sendable {
    struct Point: Sendable, Identifiable { let id = UUID(); let symbol: String; let tint: String; let title: String; let detail: String }
    var headline: String
    var points: [Point]
    var conclusion: String
}

@MainActor
@Observable
final class ChartAnalyst {
    var text = ""
    var result: AnalysisView?
    var running = false
    var problem: String?

    static let instructions = """
    Du forklarer ejeren af en elbil (VW ID.3), hvordan bilen bruger strøm, og hvor godt Apple Maps \
    gætter batteriet ved ankomst. Skriv på almindeligt, letforståeligt dansk til en bilist, ikke en \
    ingeniør. Brug KUN fundene i data, og tilføj ingen tal eller ture, der ikke står der. Undgå \
    fagord som "afvigelse", "kalibrering" og "datasæt": skriv fx "brugte 4 % mere strøm, end Maps \
    regnede med". Sig hvad det betyder i praksis, fx hvor mange procent batteri det er ved ankomsten. \
    Når et fund viser, at noget er godt, så sig det. Brug ikke markdown.
    """

    /// Whether the on-device model can be used right now, with a reason when not.
    static var availability: (ok: Bool, reason: String) {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return (true, "")
            case .unavailable(.appleIntelligenceNotEnabled):
                return (false, "Slå Apple Intelligence til under Indstillinger for at bruge AI-analysen.")
            case .unavailable(.modelNotReady):
                return (false, "Apple Intelligence er ved at blive hentet. Prøv igen om lidt.")
            case .unavailable(.deviceNotEligible):
                return (false, "Denne iPhone understøtter ikke Apple Intelligence.")
            case .unavailable:
                return (false, "Apple Intelligence er ikke tilgængelig lige nu.")
            }
        }
        #endif
        return (false, "AI-analysen kræver iOS 26 eller nyere med Apple Intelligence.")
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    private static func look(_ t: AIAnalysisTopic) -> (String, String) {
        switch t {
        case .temperatur: return ("thermometer.snowflake", "cyan")
        case .fart: return ("speedometer", "indigo")
        case .maps: return ("map", "teal")
        case .turlaengde: return ("road.lanes", "orange")
        case .tid: return ("calendar", "purple")
        case .andet: return ("lightbulb", "yellow")
        }
    }
    #endif

    func analyze(question: String, data: String) async {
        guard !running else { return }
        problem = nil
        text = ""
        result = nil
        let a = Self.availability
        guard a.ok else { problem = a.reason; return }
        running = true
        defer { running = false }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let prompt = "Spørgsmål: \(question)\n\nFund (allerede regnet ud):\n\(data)"
            do {
                let session = LanguageModelSession(instructions: Self.instructions)
                let r = try await session.respond(to: prompt, generating: AIAnalysisResult.self).content
                result = AnalysisView(headline: r.headline, points: r.points.map { p in
                    let (sym, tint) = Self.look(p.topic)
                    return AnalysisView.Point(symbol: sym, tint: tint, title: p.title, detail: p.detail)
                }, conclusion: r.conclusion)
                text = r.headline
            } catch {
                problem = "Analysen mislykkedes: \(error.localizedDescription)"
                SharedLog.shared.log("AI analysis failed: \(error)", category: "app")
            }
        }
        #endif
    }
}

/// "Analysér" button and the result, under a chart (full screen) or as its own card.
struct AnalysisPanel: View {
    let question: String
    let data: String
    var allowsOwnQuestion = false
    @State private var analyst = ChartAnalyst()
    @State private var ownQuestion = ""

    private static let privacy = "Analysen laves af Apple Intelligence direkte på telefonen. Dine data forlader ikke telefonen. AI kan tage fejl, så tjek tallene i grafen."

    var body: some View {
        Card(title: "AI-analyse", symbol: "sparkles", info: Self.privacy) {
            if allowsOwnQuestion { askField } else { analyzeButton }
            if let p = analyst.problem {
                Label(p, systemImage: "exclamationmark.triangle").font(.fig(.footnote)).foregroundStyle(.orange)
            }
            if analyst.running && analyst.result == nil {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Analyserer dine ture…").font(.fig(.footnote)).foregroundStyle(.secondary)
                }
            }
            if let r = analyst.result {
                AnalysisResultView(result: r).padding(.top, 4)
            }
        }
    }

    /// One rounded field like a message box: type a question, or just tap ✦ for an overview.
    private var askField: some View {
        let empty = ownQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(alignment: .bottom, spacing: 8) {
            TextField("Spørg om dine ture …", text: $ownQuestion, axis: .vertical)
                .font(.fig(.body))
                .lineLimit(1...4)
                .submitLabel(.send)
                .onSubmit { run() }
                .padding(.vertical, 9)
                .padding(.leading, 16)
            Button { run() } label: {
                Image(systemName: empty ? "sparkles" : "arrow.up")
                    .font(.fig(.body, .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.teal, in: Circle())
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .disabled(analyst.running)
            .opacity(analyst.running ? 0.4 : 1)
            .padding(4)
            .accessibilityLabel(empty ? "Analysér mine ture" : "Send spørgsmål")
        }
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 21, style: .continuous))
    }

    private var analyzeButton: some View {
        Button { run() } label: {
            Label(analyst.result == nil ? "Analysér grafen" : "Analysér igen", systemImage: "sparkles")
                .font(.fig(.subheadline, .semibold))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(.teal)
        .disabled(analyst.running)
    }

    private func run() {
        let q = ownQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { await analyst.analyze(question: q.isEmpty ? question : q, data: data) }
    }
}

/// The analysis laid out: headline, one row per finding with an icon, and the conclusion in a box.
struct AnalysisResultView: View {
    let result: AnalysisView

    private func color(_ name: String) -> Color {
        switch name {
        case "cyan": return .cyan
        case "indigo": return .indigo
        case "teal": return .teal
        case "orange": return .orange
        case "purple": return .purple
        default: return .yellow
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(result.headline)
                .font(.fig(.headline))
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(result.points) { p in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: p.symbol)
                            .font(.fig(.subheadline, .semibold))
                            .foregroundStyle(color(p.tint))
                            .frame(width: 32, height: 32)
                            .background(color(p.tint).opacity(0.15), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.title).font(.fig(.subheadline, .semibold))
                            Text(p.detail).font(.fig(.subheadline)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.teal)
                Text(result.conclusion).font(.fig(.subheadline))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.teal.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .textSelection(.enabled)
    }
}
