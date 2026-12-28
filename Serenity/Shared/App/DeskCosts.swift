import SwiftUI

/// What the AI cost, as plain numbers.
struct CostBook {
  enum Span: String, CaseIterable {
    case week = "7 days", fortnight = "14 days", month = "30 days", all = "All time"

    var days: Int? {
      switch self {
      case .week: 7
      case .fortnight: 14
      case .month: 30
      case .all: nil
      }
    }
  }

  struct Share: Identifiable, Equatable {
    let id: String
    let calls: Int
    let tokens: Int
    /// Nil when no price is known for any of it.
    let cost: Double?
  }

  struct Bar: Identifiable, Equatable {
    let id: Date
    let name: String
    var cost: Double
    let isNow: Bool
  }

  let entries: [AIUsageEntity]
  let bars: [Bar]
  let total: Double
  let first: Date?

  init(_ all: [AIUsageEntity], span: Span, now: Date = Date(), calendar: Calendar = .serenity) {
    let today = calendar.startOfDay(for: now)
    let from = span.days.flatMap { calendar.date(byAdding: .day, value: 1 - $0, to: today) }
    entries = all.filter { entry in from.map { entry.timestamp >= $0 } ?? true }.sorted { $0.timestamp > $1.timestamp }
    total = entries.reduce(0) { $0 + ($1.totalCostUSD ?? 0) }
    first = entries.last?.timestamp
    let start = from ?? calendar.startOfDay(for: first ?? now), length = (calendar.dateComponents([.day], from: start, to: today).day ?? 0) + 1
    // A bar for each day, week or month, so that there are never more than fit.
    let step: Calendar.Component = length <= 31 ? .day : length <= 200 ? .weekOfYear : .month
    var bars: [Bar] = [], at = calendar.dateInterval(of: step, for: start)?.start ?? start
    while at <= now, let next = calendar.date(byAdding: step, value: 1, to: at) {
      let name = step == .month ? at.formatted(.dateTime.month(.wide).year()) : (step == .weekOfYear ? "Week of " : "") + DeskClock.long(at)
      bars.append(Bar(id: at, name: name, cost: 0, isNow: now < next))
      at = next
    }
    for entry in entries {
      if let start = calendar.dateInterval(of: step, for: entry.timestamp)?.start, let i = bars.firstIndex(where: { $0.id == start }) { bars[i].cost += entry.totalCostUSD ?? 0 }
    }
    self.bars = bars
  }

  func shares(_ name: (AIUsageEntity) -> String) -> [Share] {
    Dictionary(grouping: entries, by: name).map { name, all in
      Share(id: name, calls: all.count, tokens: all.reduce(0) { $0 + $1.totalTokens }, cost: all.contains { $0.totalCostUSD != nil } ? all.reduce(0) { $0 + ($1.totalCostUSD ?? 0) } : nil)
    }
    .sorted { ($1.cost ?? 0, $1.tokens, $0.id) < ($0.cost ?? 0, $0.tokens, $1.id) }
  }

  /// Models used without a known price; what they cost is not in the total.
  var unpriced: [String] { Array(Set(entries.filter { $0.totalTokens > 0 && $0.totalCostUSD == nil }.map { Self.model($0.model) })).sorted() }

  static func model(_ name: String?) -> String { name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Unknown model" }

  static func purpose(_ operation: AIUsageOperation) -> String {
    switch operation {
    case .retiredInsights: "Insights, no longer there"
    case .recap: "Weekly review"
    case .quickadd: "Sorting what you say"
    case .summary: "Stand-ups"
    case .slack: "Suggested tasks"
    case .transcription: "Writing down speech"
    }
  }

  static func provider(_ provider: AIUsageProvider) -> String { AICredentialProvider(rawValue: provider.rawValue).map(SettingsWords.name) ?? provider.rawValue }

  /// Small amounts keep the digits that say something.
  static func money(_ value: Double) -> String { value.formatted(.currency(code: "USD").precision(.fractionLength(value > 0 && value < 0.01 ? 4 : 2))) }

  static func tokens(_ count: Int) -> String { "\(count.formatted(.number.notation(.compactName))) tokens" }
}

struct DeskCostSettings: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var span = CostBook.Span.month
  @State private var isFetching = false
  @State private var showsPrices = false

  var body: some View {
    let book = CostBook(appState.aiUsageEntries, span: span)
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      Text(verbatim: CostBook.money(book.total)).look(DeskText.style(46, .light, tracking: -0.05, figure: true)).monospacedDigit().foregroundStyle(DeskLook.ink).contentTransition(.numericText())
      Text(verbatim: span == .all ? book.first.map { "since \($0.formatted(.dateTime.month(.wide).year()))" } ?? "so far" : "in the last \(span.rawValue)").look(DeskText.body).foregroundStyle(DeskLook.mid)
      Spacer(minLength: 0)
      DeskSegments(choices: CostBook.Span.allCases.map { ($0.rawValue, $0) }, selected: span) { next in withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.42), reduceMotion)) { span = next } }
    }
    .lineLimit(1)
    if book.entries.isEmpty {
      Text(appState.aiUsageEntries.isEmpty ? "Nothing yet. What the AI does for you, and what it cost, shows here." : "Nothing in this time.").look(DeskText.body).foregroundStyle(DeskLook.mid).padding(.vertical, 24)
    } else {
      chart(book)
      if !book.unpriced.isEmpty {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
          DeskSettingNote("No price is known for \(StandupWords.list(book.unpriced)), so that part is not counted.")
          Button(isFetching ? "Looking…" : "Look it up", action: fetch).buttonStyle(DeskEdgeStyle()).disabled(isFetching)
        }
        .padding(.top, 14)
      }
      DeskHeading("What it was for", top: 24)
      shares(book.shares { CostBook.purpose($0.operation) })
      let providers = book.shares { CostBook.provider($0.provider) }
      if providers.count > 1 {
        DeskHeading("By provider", top: 24)
        shares(providers)
      }
      DeskHeading("By model", top: 24)
      ForEach(Array(book.shares { CostBook.model($0.model) }.prefix(12).enumerated()), id: \.element.id) { i, share in
        DeskSettingRow(title: share.id, note: "\(share.calls.formatted()) request\(share.calls == 1 ? "" : "s"), \(CostBook.tokens(share.tokens))", isFirst: i == 0) {
          Text(verbatim: share.cost.map(CostBook.money) ?? "No price").look(DeskText.nav).monospacedDigit().foregroundStyle(DeskLook.dim)
        }
      }
    }
    VStack(alignment: .leading, spacing: 0) {
      if !book.entries.isEmpty { DeskMore(title: "The last requests") { log(book) } }
      DeskMore(title: "Prices", note: "\(appState.aiModelRates.count) models, in dollars for a million tokens") { DeskPrices(isFetching: isFetching, fetch: fetch) }
    }
    .padding(.top, 14)
  }

  private func fetch() {
    isFetching = true
    Task {
      await appState.refreshMissingAIModelRatesFromLiteLLM()
      isFetching = false
    }
  }

  private func chart(_ book: CostBook) -> some View {
    let most = max(book.bars.map(\.cost).max() ?? 0, 0.0001)
    return HStack(alignment: .bottom, spacing: 3) {
      ForEach(book.bars) { bar in
        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(bar.isNow ? DeskLook.accent : DeskLook.ink.opacity(0.3))
          .frame(height: max(bar.cost > 0 ? 3 : 1, 92 * bar.cost / most))
          .frame(maxWidth: .infinity, maxHeight: 92, alignment: .bottom)
          .contentShape(Rectangle())
          .help("\(bar.name), \(CostBook.money(bar.cost))")
      }
    }
    .frame(height: 92)
    .padding(.top, 20)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Cost over time, most \(CostBook.money(most))")
  }

  private func shares(_ all: [CostBook.Share]) -> some View {
    let most = max(all.compactMap(\.cost).max() ?? 0, 0.0001)
    return ForEach(all) { share in
      HStack(spacing: 14) {
        Text(verbatim: share.id).foregroundStyle(DeskLook.mid).lineLimit(1).frame(width: 170, alignment: .leading)
        GeometryReader { space in
          Capsule().fill(DeskLook.pressed)
          Capsule().fill(DeskLook.ink).frame(width: space.size.width * (share.cost ?? 0) / most)
        }
        .frame(height: 4)
        Text(verbatim: share.cost.map(CostBook.money) ?? "No price").monospacedDigit().foregroundStyle(share.cost == nil ? DeskLook.dim : DeskLook.ink).frame(width: 62, alignment: .trailing)
      }
      .look(DeskText.body)
      .frame(height: 30)
      .accessibilityElement(children: .combine)
    }
  }

  private func log(_ book: CostBook) -> some View {
    ForEach(book.entries.prefix(24)) { entry in
      HStack(spacing: 14) {
        Text(verbatim: "\(entry.timestamp.formatted(.dateTime.day().month(.abbreviated))), \(entry.timestamp.formatted(date: .omitted, time: .shortened))").foregroundStyle(DeskLook.dim).frame(width: 128, alignment: .leading)
        Text(verbatim: CostBook.purpose(entry.operation)).foregroundStyle(DeskLook.mid).frame(maxWidth: .infinity, alignment: .leading)
        Text(verbatim: CostBook.model(entry.model)).foregroundStyle(DeskLook.dim).truncationMode(.middle).frame(maxWidth: 150, alignment: .trailing)
        Text(verbatim: CostBook.tokens(entry.totalTokens)).foregroundStyle(DeskLook.dim).frame(width: 84, alignment: .trailing)
        Text(verbatim: entry.totalCostUSD.map(CostBook.money) ?? "No price").monospacedDigit().foregroundStyle(DeskLook.mid).frame(width: 62, alignment: .trailing)
      }
      .look(DeskText.detail).lineLimit(1)
      .frame(height: 28)
      .accessibilityElement(children: .combine)
    }
  }
}

/// The price list, and a price of one's own.
private struct DeskPrices: View {
  let isFetching: Bool
  let fetch: () -> Void
  @EnvironmentObject private var appState: AppState
  @State private var provider = AIUsageProvider.openai
  @State private var model = ""
  @State private var input = ""
  @State private var output = ""

  private var name: String { model.trimmingCharacters(in: .whitespacesAndNewlines) }

  private static func number(_ text: String) -> Double? { Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) }

  var body: some View {
    HStack(spacing: 6) {
      DeskPick(name: "Provider of the price", choices: AIUsageProvider.allCases.map { (CostBook.provider($0), $0) }, selected: provider, width: 160) { provider = $0 }
      DeskRingField(id: .own("price-model"), placeholder: "Model", text: $model)
      DeskRingField(id: .own("price-in"), placeholder: "Read", text: $input).frame(width: 74)
      DeskRingField(id: .own("price-out"), placeholder: "Written", text: $output).frame(width: 82)
      Button("Set") {
        guard let read = Self.number(input), let written = Self.number(output) else { return }
        let (provider, name) = (provider, name)
        Task {
          await appState.saveAIModelRate(provider: provider, model: name, inputUSDPerMillion: read, outputUSDPerMillion: written)
          (model, input, output) = ("", "", "")
        }
      }
      .buttonStyle(DeskQuietStyle(look: .filled)).disabled(name.isEmpty || Self.number(input) == nil || Self.number(output) == nil)
    }
    .padding(.bottom, 8)
    ForEach(appState.aiModelRates.sorted { ($0.provider.rawValue, $0.model.lowercased()) < ($1.provider.rawValue, $1.model.lowercased()) }) { rate in
      HStack(spacing: 14) {
        Text(verbatim: rate.model).foregroundStyle(DeskLook.mid).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
        Text(verbatim: CostBook.provider(rate.provider)).foregroundStyle(DeskLook.dim).frame(width: 90, alignment: .leading)
        Text(verbatim: "\(CostBook.money(rate.inputUSDPerMillion)) read").foregroundStyle(DeskLook.dim).frame(width: 88, alignment: .trailing)
        Text(verbatim: "\(CostBook.money(rate.outputUSDPerMillion)) written").foregroundStyle(DeskLook.dim).frame(width: 104, alignment: .trailing)
        Group {
          // Those that came with the app can be changed, not removed.
          if rate.source != .seeded { DeskIconButton(icon: .bin, label: "Remove the price of \(rate.model)", size: 26, iconSize: 14, hint: "Remove") { Task { await appState.deleteAIModelRate(provider: rate.provider, model: rate.model) } } } else { Color.clear.frame(width: 26, height: 1) }
        }
      }
      .look(DeskText.detail).monospacedDigit().lineLimit(1)
      .frame(height: 30)
    }
    HStack(spacing: 8) {
      Button(isFetching ? "Looking…" : "Look up missing prices", action: fetch).disabled(isFetching)
      Button("Back to the list that came with Serenity") { Task { await appState.resetAIModelRatesToDefaults() } }
    }
    .buttonStyle(DeskEdgeStyle())
    .padding(.vertical, 10)
  }
}
