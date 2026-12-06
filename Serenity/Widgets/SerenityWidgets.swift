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

enum WidgetPalette {
  static let accent = Color(red: 0.216, green: 0.404, blue: 0.878)
  static let routine = Color(red: 0.106, green: 0.612, blue: 0.455)
  static let attention = Color(red: 0.941, green: 0.722, blue: 0.4)
  static let background = Color(red: 0.055, green: 0.067, blue: 0.09)
  static let panel = Color(red: 0.106, green: 0.125, blue: 0.169)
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
    var dates = [now]
    dates += snapshot.nextUp.map(\.start).filter { $0 > now }
    if let end = snapshot.focus?.endsAt, end > now { dates.append(end) }
    let entries = dates.sorted().prefix(6).map { date in
      SnapshotEntry(date: date, snapshot: snapshot.droppingPast(at: date))
    }
    completion(Timeline(entries: Array(entries), policy: .after(now.addingTimeInterval(30 * 60))))
  }
}

extension PhoneWidgetSnapshot {
  static let preview = PhoneWidgetSnapshot(
    generatedAt: Date(), dayKey: "",
    nextUp: [
      PlanRow(id: "1", title: "Team stand-up", start: Date().addingTimeInterval(600), isFocus: false),
      PlanRow(id: "2", title: "Sync fixes", start: Date().addingTimeInterval(2400), isFocus: true),
      PlanRow(id: "3", title: "Design sync", start: Date().addingTimeInterval(14_400), isFocus: false),
    ],
    laterCount: 3, inboxCount: 4, attentionLine: "4 captures to sort",
    routines: [
      Routine(id: "a", title: "Vitamins", done: true),
      Routine(id: "b", title: "Morning pages", done: true),
      Routine(id: "c", title: "Evening walk", done: false),
    ],
    goals: [Goal(id: "g", title: "Run 60 km in November", current: 38, target: 60, unit: "km", status: "6 km ahead", isBehind: false, expectedFraction: 0.53, quickAmount: 5, quickLabel: "+5 km")],
    focus: nil
  )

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
    .description("What's next, and what needs you.")
    .supportedFamilies([.systemMedium, .systemLarge, .accessoryRectangular])
  }
}

private struct TodayWidgetView: View {
  @Environment(\.widgetFamily) private var family
  let entry: SnapshotEntry

  var body: some View {
    let snapshot = entry.snapshot
    switch family {
    case .accessoryRectangular:
      VStack(alignment: .leading, spacing: 1) {
        if let next = snapshot.nextUp.first {
          Text("Next up · \(next.start.formatted(date: .omitted, time: .shortened))")
            .font(.caption2.weight(.semibold))
          Text(next.title)
            .font(.headline)
            .lineLimit(1)
          if snapshot.nextUp.count + snapshot.laterCount > 1 {
            Text("then \(snapshot.nextUp.count - 1 + snapshot.laterCount) more")
              .font(.caption2)
              .foregroundStyle(.secondary)
          }
        } else {
          Text("Nothing else timed today")
            .font(.headline)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .containerBackground(for: .widget) { Color.clear }
    default:
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text("Next up · \(entry.date.formatted(.dateTime.weekday(.abbreviated).day()))")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
          Spacer()
          Link(destination: WidgetLinks.captureVoice) {
            Label("Capture", systemImage: "mic.fill")
              .font(.caption.weight(.semibold))
              .padding(.horizontal, 10)
              .padding(.vertical, 5)
              .background(WidgetPalette.accent, in: Capsule())
              .foregroundStyle(.white)
          }
          .accessibilityLabel("Capture by voice")
        }
        if snapshot.nextUp.isEmpty {
          Text("Nothing else has a time today.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        ForEach(snapshot.nextUp.prefix(family == .systemLarge ? 6 : 3)) { row in
          HStack(spacing: 8) {
            Text(row.start.formatted(.dateTime.hour().minute()))
              .font(.caption.monospacedDigit())
              .foregroundStyle(.secondary)
              .frame(width: 44, alignment: .leading)
            RoundedRectangle(cornerRadius: 2)
              .fill(row.isFocus ? WidgetPalette.accent : Color.secondary.opacity(0.5))
              .frame(width: 8, height: 8)
            Text(row.isFocus ? "Focus · \(row.title)" : row.title)
              .font(.subheadline.weight(.medium))
              .lineLimit(1)
          }
        }
        Spacer(minLength: 0)
        if let line = snapshot.attentionLine {
          Text(line)
            .font(.caption)
            .foregroundStyle(WidgetPalette.attention)
            .lineLimit(1)
        }
      }
      .containerBackground(for: .widget) { WidgetPalette.background }
      .environment(\.colorScheme, .dark)
    }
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
    let snapshot = entry.snapshot
    let count = "\(snapshot.routinesDone) of \(snapshot.routines.count)"
    switch family {
    case .accessoryInline:
      Text("Routines \(count)")
    case .accessoryCircular:
      Gauge(value: Double(snapshot.routinesDone), in: 0...Double(max(snapshot.routines.count, 1))) {
        Image(systemName: "repeat")
      } currentValueLabel: {
        Text("\(snapshot.routinesDone)/\(snapshot.routines.count)")
      }
      .gaugeStyle(.accessoryCircularCapacity)
      .containerBackground(for: .widget) { Color.clear }
    default:
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text("Routines")
            .font(.caption.weight(.semibold))
          Spacer()
          Text(count)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        if snapshot.routines.isEmpty {
          Text("No routines today")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        ForEach(snapshot.routines.prefix(family == .systemSmall ? 3 : 4)) { routine in
          Button(intent: SetRoutineIntent(routineID: routine.id, dayKey: snapshot.dayKey, done: !routine.done)) {
            HStack(spacing: 8) {
              Image(systemName: routine.done ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(routine.done ? WidgetPalette.routine : .secondary)
              Text(routine.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
              Spacer(minLength: 0)
            }
          }
          .buttonStyle(.plain)
          .accessibilityLabel(routine.done ? "Mark \(routine.title) not done" : "Mark \(routine.title) done")
        }
        Spacer(minLength: 0)
      }
      .containerBackground(for: .widget) { WidgetPalette.background }
      .environment(\.colorScheme, .dark)
    }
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
      content(goal)
        .widgetURL(WidgetLinks.goal(goal.id))
    } else {
      Text("Set a goal in Serenity")
        .font(.caption)
        .foregroundStyle(.secondary)
        .containerBackground(for: .widget) { family == .systemSmall ? WidgetPalette.background : Color.clear }
    }
  }

  private func amount(_ goal: PhoneWidgetSnapshot.Goal) -> String {
    let value = { (number: Double) in number.rounded() == number ? String(Int(number)) : String(format: "%.1f", number) }
    return goal.unit.isEmpty ? "\(value(goal.current)) of \(value(goal.target))" : "\(value(goal.current)) of \(value(goal.target)) \(goal.unit)"
  }

  @ViewBuilder
  private func content(_ goal: PhoneWidgetSnapshot.Goal) -> some View {
    switch family {
    case .accessoryCircular:
      Gauge(value: goal.fraction) {
        Image(systemName: "target")
      } currentValueLabel: {
        Text(goal.current.rounded() == goal.current ? String(Int(goal.current)) : String(format: "%.1f", goal.current))
      }
      .gaugeStyle(.accessoryCircular)
      .accessibilityLabel("\(goal.title): \(amount(goal))")
      .containerBackground(for: .widget) { Color.clear }
    case .accessoryRectangular:
      VStack(alignment: .leading, spacing: 2) {
        Text(goal.title)
          .font(.headline)
          .lineLimit(1)
        Text(amount(goal))
          .font(.caption)
        Gauge(value: goal.fraction) { EmptyView() }
          .gaugeStyle(.accessoryLinearCapacity)
      }
      .containerBackground(for: .widget) { Color.clear }
    default:
      VStack(alignment: .leading, spacing: 6) {
        Text(goal.title)
          .font(.caption.weight(.semibold))
          .lineLimit(2)
        Text(amount(goal))
          .font(.title3.weight(.semibold))
          .minimumScaleFactor(0.7)
        GeometryReader { proxy in
          ZStack(alignment: .leading) {
            Capsule().fill(Color.white.opacity(0.12))
            Capsule().fill(goal.isBehind ? WidgetPalette.attention : WidgetPalette.accent)
              .frame(width: proxy.size.width * goal.fraction)
            if let expected = goal.expectedFraction {
              Rectangle().fill(Color.white).frame(width: 2, height: 14)
                .offset(x: proxy.size.width * expected - 1)
            }
          }
        }
        .frame(height: 8)
        Text(goal.status)
          .font(.caption)
          .foregroundStyle(goal.isBehind ? WidgetPalette.attention : .secondary)
        Spacer(minLength: 0)
        if let quick = goal.quickAmount, let label = goal.quickLabel {
          Button(intent: LogGoalIntent(goalID: goal.id, amount: quick)) {
            Text(label)
              .font(.subheadline.weight(.semibold))
              .frame(maxWidth: .infinity)
              .padding(.vertical, 6)
              .background(Color.white.opacity(0.12), in: Capsule())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Log \(label.dropFirst()) for \(goal.title)")
        }
      }
      .containerBackground(for: .widget) { WidgetPalette.background }
      .environment(\.colorScheme, .dark)
    }
  }
}

// MARK: - Capture

struct SerenityCaptureWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "SerenityCapture", provider: SnapshotProvider()) { _ in
      CaptureWidgetView()
        .widgetURL(WidgetLinks.captureVoice)
    }
    .configurationDisplayName("Capture")
    .description("Opens Serenity listening.")
    .supportedFamilies([.systemSmall, .accessoryCircular])
  }
}

private struct CaptureWidgetView: View {
  @Environment(\.widgetFamily) private var family

  var body: some View {
    switch family {
    case .accessoryCircular:
      ZStack {
        AccessoryWidgetBackground()
        Image(systemName: "mic.fill")
          .font(.title2)
      }
      .accessibilityLabel("Capture by voice")
      .containerBackground(for: .widget) { Color.clear }
    default:
      VStack(alignment: .leading) {
        Image(systemName: "mic.fill")
          .font(.title)
          .foregroundStyle(.white)
          .frame(width: 52, height: 52)
          .background(WidgetPalette.accent, in: Circle())
        Spacer()
        Text("Capture")
          .font(.headline)
        Text("Opens listening")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
      .accessibilityLabel("Capture by voice")
      .containerBackground(for: .widget) { WidgetPalette.background }
      .environment(\.colorScheme, .dark)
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
    Group {
      if let focus = entry.snapshot.focus {
        VStack(alignment: .leading, spacing: 6) {
          Text(focus.isPaused ? "Paused" : "Focus session")
            .font(.caption.weight(.semibold))
            .foregroundStyle(focus.isPaused ? WidgetPalette.attention : WidgetPalette.accent)
          FocusClockText(focus: focus)
            .font(.title.weight(.semibold).monospacedDigit())
            .minimumScaleFactor(0.6)
          Text(focus.endsAt.map { "\(focus.title) · ends \($0.formatted(date: .omitted, time: .shortened))" } ?? focus.title)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(2)
          Spacer(minLength: 0)
          HStack(spacing: 8) {
            Button(intent: FocusControlIntent(blockID: focus.id, command: focus.isPaused ? .resume : .pause)) {
              Image(systemName: focus.isPaused ? "play.fill" : "pause.fill")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.14), in: Capsule())
            }
            .accessibilityLabel(focus.isPaused ? "Resume focus" : "Pause focus")
            if !focus.isOpenEnded {
              Button(intent: FocusControlIntent(blockID: focus.id, command: .extend)) {
                Text("+5 min")
                  .font(.caption.weight(.semibold))
                  .frame(maxWidth: .infinity)
                  .padding(.vertical, 6)
                  .background(Color.white.opacity(0.14), in: Capsule())
              }
              .accessibilityLabel("Five minutes longer")
            }
          }
          .buttonStyle(.plain)
        }
      } else {
        VStack(alignment: .leading, spacing: 6) {
          Image(systemName: "timer")
            .font(.title2)
            .foregroundStyle(WidgetPalette.accent)
          Spacer()
          Text("No focus running")
            .font(.headline)
          Text("Start one from Today")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .containerBackground(for: .widget) { WidgetPalette.background }
    .environment(\.colorScheme, .dark)
  }
}
