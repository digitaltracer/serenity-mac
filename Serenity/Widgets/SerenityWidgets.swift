import AppIntents
import SwiftUI
import WidgetKit

@main
struct SerenityWidgetBundle: WidgetBundle {
  var body: some Widget {
    SerenityTodayWidget()
    SerenityRoutinesWidget()
    SerenityGoalWidget()
    SerenityCaptureWidget()
    SerenityFocusWidget()
    SerenityFocusLiveActivity()
  }
}

enum WidgetLinks {
  static let captureVoice = URL(string: "serenity://capture?voice=1")!
  static let captureText = URL(string: "serenity://capture")!
  static let today = URL(string: "serenity://today")!
  static let routines = URL(string: "serenity://routines")!
  static let focus = URL(string: "serenity://focus")!

  static func goal(_ id: String) -> URL {
    URL(string: "serenity://goals?id=\(id)") ?? today
  }
}

struct SnapshotEntry: TimelineEntry {
  let date: Date
  let snapshot: PhoneWidgetSnapshot
}

/// Reads the App Group snapshot, with extra entries when the next row starts or a session ends.
struct SnapshotProvider: TimelineProvider {
  func placeholder(in context: Context) -> SnapshotEntry {
    SnapshotEntry(date: Date(), snapshot: .preview)
  }

  func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
    let snapshot = PhoneWidgetStore().readSnapshot() ?? (context.isPreview ? .preview : .empty)
    completion(SnapshotEntry(date: Date(), snapshot: snapshot))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
    let now = Date()
    let snapshot = PhoneWidgetStore().readSnapshot() ?? .empty
    // The time left counts down in the figure, so there is a picture for every ten minutes until the next look.
    var dates = (0..<7).map { now.addingTimeInterval(Double($0) * 600) }
    dates += snapshot.nextUp.map(\.start).filter { $0 > now }
    if let end = snapshot.focus?.endsAt, end > now { dates.append(end) }
    let entries = dates.sorted().prefix(12).map { date in
      SnapshotEntry(date: date, snapshot: snapshot.droppingPast(at: date))
    }
    completion(Timeline(entries: Array(entries), policy: .after(now.addingTimeInterval(30 * 60))))
  }
}

extension PhoneWidgetSnapshot {
  static var preview: PhoneWidgetSnapshot {
    let now = Date(), today = Calendar.current.startOfDay(for: now)
    let hill: [Double] = [0.16, 0.18, 0.22, 0.3, 0.42, 0.6, 0.82, 1.04, 1.21, 1.29, 1.27, 1.19, 1.11, 1.08, 1.15, 1.3, 1.47, 1.61, 1.66, 1.59, 1.4, 1.15, 0.87, 0.63, 0.44, 0.31, 0.23, 0.19, 0.17, 0.16, 0.15, 0.15]
    return PhoneWidgetSnapshot(
      generatedAt: now, dayKey: "",
      nextUp: [
        PlanRow(id: "1", title: "Design sync", start: now.addingTimeInterval(6000), isFocus: false),
        PlanRow(id: "2", title: "Draft the Q1 plan", start: now.addingTimeInterval(9000), isFocus: true),
        PlanRow(id: "3", title: "Call Mum", start: now.addingTimeInterval(14_400), isFocus: false),
      ],
      laterCount: 3, inboxCount: 4, attentionLine: "4 tasks need a day",
      routines: [
        Routine(id: "a", title: "Morning walk", done: true),
        Routine(id: "b", title: "Read for 20 minutes", done: false),
        Routine(id: "c", title: "Gym", done: false),
      ],
      goals: [Goal(id: "g", title: "Run 40 km this month", current: 31, target: 40, unit: "km", status: "3 km behind", isBehind: true, expectedFraction: 0.86, quickAmount: 4, quickLabel: "+4 km")],
      focus: nil,
      day: Day(hill: hill, opens: today.addingTimeInterval(7 * 3600), closes: today.addingTimeInterval(22.5 * 3600), slots: [Day.Slot(title: "Design sync", start: now.addingTimeInterval(6000), end: now.addingTimeInterval(7800))])
    )
  }

  /// Rows that started before `date` leave Next up as the timeline moves on.
  func droppingPast(at date: Date) -> PhoneWidgetSnapshot {
    var copy = self
    copy.nextUp = nextUp.filter { $0.start.addingTimeInterval(15 * 60) > date }
    return copy
  }
}

// MARK: - Today

struct SerenityTodayWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "SerenityToday", provider: SnapshotProvider()) { entry in
      TodayWidgetView(entry: entry)
        .widgetURL(WidgetLinks.today)
    }
    .configurationDisplayName("Today")
    .description("The time you have, and what comes next.")
    .supportedFamilies([.systemMedium, .systemLarge, .accessoryRectangular])
  }
}

private struct TodayWidgetView: View {
  @Environment(\.widgetFamily) private var family
  let entry: SnapshotEntry

  var body: some View {
    let snapshot = entry.snapshot
    switch family {
    case .accessoryRectangular: lockScreen(snapshot)
    case .systemLarge: large(snapshot).modifier(WidgetGround(theme: snapshot.theme))
    default: medium(snapshot).modifier(WidgetGround(theme: snapshot.theme))
    }
  }

  private func medium(_ snapshot: PhoneWidgetSnapshot) -> some View {
    HStack(alignment: .top, spacing: 16) {
      VStack(alignment: .leading, spacing: 1) {
        figure(snapshot)
        Spacer(minLength: 4)
        microphone(40)
      }
      .frame(maxWidth: 122, maxHeight: .infinity, alignment: .topLeading)
      VStack(alignment: .leading, spacing: 0) {
        rows(snapshot, count: 3)
        Spacer(minLength: 0)
        attention(snapshot, first: true)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .padding(.top, 4)
    }
  }

  private func large(_ snapshot: PhoneWidgetSnapshot) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top) {
        figure(snapshot)
        Spacer(minLength: 8)
        microphone(44)
      }
      if let day = snapshot.day {
        // Out to the edges of the widget, as the landscape is in the app.
        WidgetHill(day: day, now: entry.date, showsDot: true).frame(height: 84).padding(.horizontal, -16).padding(.bottom, 12)
      }
      rows(snapshot, count: snapshot.attentionLine == nil ? 5 : 4)
      Spacer(minLength: 0)
      attention(snapshot)
    }
  }

  @ViewBuilder
  private func figure(_ snapshot: PhoneWidgetSnapshot) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      if let free = snapshot.day?.free(at: entry.date) {
        if free.minutes > 0 { WidgetFigure(minutes: free.minutes) }
        Text(free.line).look(WidgetText.note).foregroundStyle(WidgetColours.dim).lineLimit(2)
      } else {
        Text(entry.date.formatted(.dateTime.weekday(.wide))).look(WidgetText.name)
        Text(entry.date.formatted(.dateTime.day().month(.wide))).look(WidgetText.note).foregroundStyle(WidgetColours.dim)
      }
    }
    .accessibilityElement(children: .combine)
  }

  private func microphone(_ size: CGFloat) -> some View {
    Link(destination: WidgetLinks.captureVoice) { WidgetMicrophone(size: size) }.accessibilityLabel("Say anything")
  }

  @ViewBuilder
  private func rows(_ snapshot: PhoneWidgetSnapshot, count: Int) -> some View {
    if snapshot.nextUp.isEmpty {
      Text("Nothing else has a time today.").look(WidgetText.row).foregroundStyle(WidgetColours.dim)
    }
    ForEach(snapshot.nextUp.prefix(count)) { row in
      HStack(spacing: 8) {
        Text(WidgetClock.text(row.start)).look(WidgetText.time).foregroundStyle(WidgetColours.dim).frame(width: 36, alignment: .leading)
        if row.isFocus { SerenityIconView(.focus, size: 15).foregroundStyle(WidgetColours.dim).padding(.trailing, -3) }
        Text(row.title).look(WidgetText.row).lineLimit(1)
      }
      .frame(minHeight: 28)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("\(row.start.formatted(date: .omitted, time: .shortened)), \(row.isFocus ? "focus, " : "")\(row.title)")
    }
  }

  @ViewBuilder
  private func attention(_ snapshot: PhoneWidgetSnapshot, first: Bool = false) -> some View {
    if let line = first ? snapshot.attentionLine?.components(separatedBy: ". ").first : snapshot.attentionLine { Text(line).look(WidgetText.note).foregroundStyle(WidgetColours.dim).lineLimit(1) }
  }

  private func lockScreen(_ snapshot: PhoneWidgetSnapshot) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      if let next = snapshot.nextUp.first {
        Text(next.start <= entry.date ? "Now" : next.start.formatted(date: .omitted, time: .shortened)).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
        Text(next.title).font(.headline).lineLimit(1).widgetAccentable()
        let more = snapshot.nextUp.count - 1 + snapshot.laterCount
        if more > 0 { Text("then \(more) more").font(.caption2).foregroundStyle(.secondary) }
      } else {
        Text("Nothing else has a time today").font(.headline)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .containerBackground(for: .widget) { Color.clear }
  }
}

enum WidgetClock {
  /// "3:00", as the rows in the app say it.
  static func text(_ date: Date) -> String {
    let text = date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
    return text.hasPrefix("0") ? String(text.dropFirst()) : text
  }
}

// MARK: - Routines

struct SerenityRoutinesWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "SerenityRoutines", provider: SnapshotProvider()) { entry in
      RoutinesWidgetView(entry: entry)
        .widgetURL(WidgetLinks.routines)
    }
    .configurationDisplayName("Routines")
    .description("Tick today's routines without opening Serenity.")
    .supportedFamilies([.systemSmall, .systemMedium, .accessoryInline, .accessoryCircular])
  }
}

private struct RoutinesWidgetView: View {
  @Environment(\.widgetFamily) private var family
  let entry: SnapshotEntry

  var body: some View {
    let snapshot = entry.snapshot, all = snapshot.routines.count
    let count = "\(snapshot.routinesDone) of \(all)"
    switch family {
    case .accessoryInline:
      Text("Routines \(count)")
    case .accessoryCircular:
      Gauge(value: Double(snapshot.routinesDone), in: 0...Double(max(all, 1))) {
        SerenityIconView(.routines, size: 15)
      } currentValueLabel: {
        Text("\(snapshot.routinesDone)/\(all)")
      }
      .gaugeStyle(.accessoryCircularCapacity)
      .accessibilityLabel("Routines, \(count)")
      .containerBackground(for: .widget) { Color.clear }
    default:
      // What is still open first, so that it is never the one cut off.
      let list = snapshot.routines.filter { !$0.done } + snapshot.routines.filter(\.done)
      let columns = family == .systemSmall ? 1 : 2
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .firstTextBaseline) {
          Text("Routines").look(WidgetText.note).foregroundStyle(WidgetColours.dim)
          Spacer(minLength: 4)
          if all > 0 { Text(count).look(WidgetText.note).foregroundStyle(WidgetColours.dim).monospacedDigit() }
        }
        .padding(.bottom, 5)
        if list.isEmpty { Text("None today").look(WidgetText.row) }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: columns), alignment: .leading, spacing: 0) {
          ForEach(list.prefix(3 * columns)) { row($0, day: snapshot.dayKey) }
        }
        Spacer(minLength: 0)
      }
      .modifier(WidgetGround(theme: snapshot.theme))
    }
  }

  private func row(_ routine: PhoneWidgetSnapshot.Routine, day: String) -> some View {
    Button(intent: SetRoutineIntent(routineID: routine.id, dayKey: day, done: !routine.done)) {
      HStack(spacing: 9) {
        WidgetRing(isDone: routine.done)
        Text(routine.title).look(WidgetText.row).foregroundStyle(routine.done ? WidgetColours.dim : WidgetColours.ink).lineLimit(1)
        Spacer(minLength: 0)
      }
      .frame(minHeight: 34)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(routine.done ? "Mark \(routine.title) not done" : "Mark \(routine.title) done")
  }
}

// MARK: - Goal

struct SerenityGoalWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "SerenityGoal", provider: SnapshotProvider()) { entry in
      GoalWidgetView(entry: entry)
    }
    .configurationDisplayName("Goal")
    .description("The goal that needs you most, with a one-tap log.")
    .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
  }
}

private struct GoalWidgetView: View {
  @Environment(\.widgetFamily) private var family
  let entry: SnapshotEntry

  var body: some View {
    if let goal = entry.snapshot.goals.first {
      content(goal).widgetURL(WidgetLinks.goal(goal.id))
    } else if family == .systemSmall {
      VStack(alignment: .leading, spacing: 4) {
        SerenityIconView(.goals, size: 24).foregroundStyle(WidgetColours.dim)
        Spacer(minLength: 0)
        Text("No goal yet").look(WidgetText.name)
        Text("Set one in Serenity").look(WidgetText.note).foregroundStyle(WidgetColours.dim)
      }
      .modifier(WidgetGround(theme: entry.snapshot.theme))
    } else {
      Text("No goal yet").font(.caption).containerBackground(for: .widget) { Color.clear }
    }
  }

  private func value(_ number: Double) -> String { number.rounded() == number ? number.formatted(.number.grouping(.never)) : String(format: "%.1f", number) }

  private func rest(_ goal: PhoneWidgetSnapshot.Goal) -> String { "of \(value(goal.target))\(goal.unit.isEmpty ? "" : " \(goal.unit)")" }

  @ViewBuilder
  private func content(_ goal: PhoneWidgetSnapshot.Goal) -> some View {
    switch family {
    case .accessoryCircular:
      Gauge(value: goal.fraction) {
        SerenityIconView(.goals, size: 14)
      } currentValueLabel: {
        Text(value(goal.current))
      }
      .gaugeStyle(.accessoryCircular)
      .accessibilityLabel("\(goal.title): \(value(goal.current)) \(rest(goal))")
      .containerBackground(for: .widget) { Color.clear }
    case .accessoryRectangular:
      VStack(alignment: .leading, spacing: 2) {
        Text(goal.title).font(.headline).lineLimit(1).widgetAccentable()
        Text("\(value(goal.current)) \(rest(goal))").font(.caption)
        Gauge(value: goal.fraction) { EmptyView() }.gaugeStyle(.accessoryLinearCapacity)
      }
      .containerBackground(for: .widget) { Color.clear }
    default:
      VStack(alignment: .leading, spacing: 0) {
        Text(goal.title).look(WidgetText.note).foregroundStyle(WidgetColours.dim).lineLimit(1).minimumScaleFactor(0.85)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
          Text(value(goal.current)).look(SerenityLook.TextStyle(size: 31, weight: .light, tracking: -0.04, scalesWith: .title, growth: 1.1)).monospacedDigit()
          Text(rest(goal)).look(WidgetText.unit).foregroundStyle(WidgetColours.dim)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        GeometryReader { box in
          ZStack(alignment: .leading) {
            Capsule().fill(WidgetColours.ink.opacity(0.14))
            Capsule().fill(WidgetColours.ink).frame(width: max(box.size.width * goal.fraction, 5)).widgetAccentable()
            // Where an even pace would be today.
            if let expected = goal.expectedFraction {
              Capsule().fill(WidgetColours.sun).frame(width: 2.5, height: 13).offset(x: min(box.size.width * expected, box.size.width - 2.5))
            }
          }
          .frame(maxHeight: .infinity)
        }
        .frame(height: 5)
        .padding(.top, 5)
        .padding(.bottom, 8)
        .accessibilityHidden(true)
        Text(goal.status).look(WidgetText.note).foregroundStyle(goal.isBehind ? WidgetColours.late : WidgetColours.dim).lineLimit(1)
        Spacer(minLength: 4)
        if let quick = goal.quickAmount, let label = goal.quickLabel {
          Button(intent: LogGoalIntent(goalID: goal.id, amount: quick)) { Text(label).modifier(WidgetPill(height: 30)) }
            .buttonStyle(.plain)
            .accessibilityLabel("Log \(label.dropFirst()) for \(goal.title)")
        }
      }
      .modifier(WidgetGround(theme: entry.snapshot.theme))
    }
  }
}

// MARK: - Saying anything

struct SerenityCaptureWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "SerenityCapture", provider: SnapshotProvider()) { entry in
      CaptureWidgetView(theme: entry.snapshot.theme)
        .widgetURL(WidgetLinks.captureVoice)
    }
    .configurationDisplayName("Say anything")
    .description("Opens Serenity listening.")
    .supportedFamilies([.systemSmall, .accessoryCircular])
  }
}

private struct CaptureWidgetView: View {
  @Environment(\.widgetFamily) private var family
  let theme: String?

  var body: some View {
    switch family {
    case .accessoryCircular:
      ZStack {
        AccessoryWidgetBackground()
        SerenityIconView(.microphone, size: 28).widgetAccentable()
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Say anything")
      .containerBackground(for: .widget) { Color.clear }
    default:
      VStack(alignment: .leading, spacing: 1) {
        WidgetMicrophone(size: 58)
        Spacer(minLength: 0)
        Text("Say anything").look(WidgetText.name)
        Text("It is sorted for you").look(WidgetText.note).foregroundStyle(WidgetColours.dim)
      }
      .accessibilityElement(children: .combine)
      .modifier(WidgetGround(theme: theme))
    }
  }
}

// MARK: - Focus

struct SerenityFocusWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "SerenityFocus", provider: SnapshotProvider()) { entry in
      FocusWidgetView(entry: entry)
        .widgetURL(WidgetLinks.focus)
    }
    .configurationDisplayName("Focus")
    .description("The running session, with pause and five more minutes.")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}

/// The clock for a session: counts down, counts up when open-ended, frozen while paused.
struct FocusClockText: View {
  let focus: PhoneWidgetSnapshot.Focus

  var body: some View {
    if focus.isPaused, let frozen = focus.frozenSeconds {
      Text(Self.format(frozen))
    } else if focus.isOpenEnded {
      Text(focus.effectiveStart, style: .timer)
    } else if let end = focus.endsAt, end > Date() {
      Text(timerInterval: Date()...end, countsDown: true)
    } else {
      Text("0:00")
    }
  }

  static func format(_ seconds: Double) -> String {
    let total = Int(max(seconds, 0))
    if total >= 3600 {
      return String(format: "%d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60)
    }
    return String(format: "%d:%02d", total / 60, total % 60)
  }
}

private struct FocusWidgetView: View {
  let entry: SnapshotEntry

  var body: some View {
    if let focus = entry.snapshot.focus {
      VStack(alignment: .leading, spacing: 1) {
        FocusClockText(focus: focus).look(SerenityLook.TextStyle(size: 40, weight: .light, tracking: -0.04, scalesWith: .title, growth: 1.1)).monospacedDigit()
          .lineLimit(1).minimumScaleFactor(0.6).opacity(focus.isPaused ? 0.55 : 1)
        Text(focus.title).look(WidgetText.name).lineLimit(1)
        Text(focus.isPaused ? "Paused" : focus.endsAt.map { "until \($0.formatted(date: .omitted, time: .shortened))" } ?? "no set end").look(WidgetText.note).opacity(0.62).lineLimit(1)
        Spacer(minLength: 4)
        HStack(spacing: 6) {
          Button(intent: FocusControlIntent(blockID: focus.id, command: focus.isPaused ? .resume : .pause)) { Text(focus.isPaused ? "Resume" : "Pause").modifier(WidgetPill(isMain: true)) }
            .accessibilityLabel(focus.isPaused ? "Resume focus" : "Pause focus")
          if !focus.isOpenEnded {
            Button(intent: FocusControlIntent(blockID: focus.id, command: .extend)) { Text("+5").modifier(WidgetPill(isNight: true)) }
              .frame(maxWidth: 48)
              .accessibilityLabel("Five minutes longer")
          }
        }
        .buttonStyle(.plain)
      }
      .modifier(WidgetNight())
    } else {
      VStack(alignment: .leading, spacing: 1) {
        SerenityIconView(.focus, size: 26).foregroundStyle(WidgetColours.dim)
        Spacer(minLength: 0)
        Text("No focus now").look(WidgetText.name)
        Text("Start one from Today").look(WidgetText.note).foregroundStyle(WidgetColours.dim)
      }
      .accessibilityElement(children: .combine)
      .modifier(WidgetGround(theme: entry.snapshot.theme))
    }
  }
}
