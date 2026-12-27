import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct SerenityFocusLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: FocusActivityAttributes.self) { context in
      FocusLockScreenView(blockID: context.attributes.blockID, state: context.state, isStale: context.isStale)
        .activityBackgroundTint(Color(red: 0.05, green: 0.045, blue: 0.05))
        .activitySystemActionForegroundColor(.white)
        .widgetURL(WidgetLinks.focus)
    } dynamicIsland: { context in
      let focus = context.state.focus(id: context.attributes.blockID)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          VStack(alignment: .leading, spacing: 1) {
            Text(focus.title).look(WidgetText.name).lineLimit(1)
            Text(FocusWords.line(focus, isStale: context.isStale)).look(WidgetText.note).opacity(0.62).lineLimit(1)
          }
          .padding(.leading, 4)
        }
        DynamicIslandExpandedRegion(.trailing) {
          FocusClockText(focus: focus).look(SerenityLook.TextStyle(size: 30, weight: .light, tracking: -0.04, scalesWith: .title, growth: 1.1)).monospacedDigit()
            .opacity(focus.isPaused ? 0.55 : 1)
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 116, alignment: .trailing)
        }
        DynamicIslandExpandedRegion(.bottom) {
          FocusControls(blockID: context.attributes.blockID, focus: focus).padding(.top, 4)
        }
      } compactLeading: {
        SerenityIconView(.focus, size: 20, line: 2).foregroundStyle(FocusWords.sun).opacity(focus.isPaused ? 0.55 : 1)
      } compactTrailing: {
        FocusClockText(focus: focus).look(WidgetText.button).monospacedDigit().opacity(focus.isPaused ? 0.55 : 1).multilineTextAlignment(.trailing).frame(maxWidth: 52)
      } minimal: {
        SerenityIconView(.focus, size: 20, line: 2).foregroundStyle(FocusWords.sun)
      }
      .widgetURL(WidgetLinks.focus)
      .keylineTint(FocusWords.sun)
    }
  }
}

private enum FocusWords {
  /// The activity is always night, whatever the theme.
  static let sun = Color(red: 0.941, green: 0.541, blue: 0.322)

  static func line(_ focus: PhoneWidgetSnapshot.Focus, isStale: Bool) -> String {
    if isStale { return "The time is up" }
    if focus.isPaused { return "Paused" }
    return focus.endsAt.map { "until \($0.formatted(date: .omitted, time: .shortened))" } ?? "no set end"
  }
}

private struct FocusLockScreenView: View {
  let blockID: String
  let state: FocusActivityAttributes.ContentState
  /// Past the planned end while the app was asleep; it comes down when the app next runs.
  let isStale: Bool

  var body: some View {
    let focus = state.focus(id: blockID)
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(focus.title).look(SerenityLook.TextStyle(size: 17, weight: .medium, tracking: -0.012, growth: 1.25)).lineLimit(2)
          Text(FocusWords.line(focus, isStale: isStale)).look(WidgetText.note).opacity(0.62)
          if !focus.caption.isEmpty { Text(focus.caption).look(WidgetText.note).opacity(0.62).lineLimit(1) }
        }
        Spacer(minLength: 0)
        FocusClockText(focus: focus).look(SerenityLook.TextStyle(size: 42, weight: .light, tracking: -0.045, scalesWith: .largeTitle, growth: 1.1)).monospacedDigit()
          .lineLimit(1)
          .minimumScaleFactor(0.7)
          .opacity(focus.isPaused ? 0.55 : 1)
          .multilineTextAlignment(.trailing)
          .frame(maxWidth: 150, alignment: .trailing)
          .padding(.top, -6)
      }
      progress(focus)
      FocusControls(blockID: blockID, focus: focus)
    }
    .foregroundStyle(.white)
    .padding(16)
    .environment(\.colorScheme, .dark)
  }

  @ViewBuilder
  private func progress(_ focus: PhoneWidgetSnapshot.Focus) -> some View {
    if !focus.isOpenEnded {
      if focus.isPaused, let frozen = focus.frozenSeconds, focus.plannedSeconds > 0 {
        ProgressView(value: min(max((focus.plannedSeconds - frozen) / focus.plannedSeconds, 0), 1)).tint(.white.opacity(0.55))
      } else if let end = focus.endsAt, end > focus.effectiveStart {
        ProgressView(timerInterval: focus.effectiveStart...end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }.tint(FocusWords.sun)
      }
    }
  }
}

private struct FocusControls: View {
  let blockID: String
  let focus: PhoneWidgetSnapshot.Focus

  var body: some View {
    HStack(spacing: 8) {
      Button(intent: FocusControlIntent(blockID: blockID, command: focus.isPaused ? .resume : .pause)) { Text(focus.isPaused ? "Resume" : "Pause").modifier(WidgetPill(isMain: true)) }
      if !focus.isOpenEnded {
        Button(intent: FocusControlIntent(blockID: blockID, command: .extend)) { Text("+5 min").modifier(WidgetPill(isNight: true)) }.accessibilityLabel("Five minutes longer")
      }
      Button(intent: FocusControlIntent(blockID: blockID, command: .finish)) { Text("Finish").modifier(WidgetPill(isNight: true)) }
    }
    .buttonStyle(.plain)
  }
}
