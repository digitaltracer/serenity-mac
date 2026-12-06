import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct SerenityFocusLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: FocusActivityAttributes.self) { context in
      FocusLockScreenView(blockID: context.attributes.blockID, state: context.state, isStale: context.isStale)
        .activityBackgroundTint(WidgetPalette.background)
        .activitySystemActionForegroundColor(.white)
        .widgetURL(WidgetLinks.focus)
    } dynamicIsland: { context in
      let focus = context.state.focus(id: context.attributes.blockID)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          VStack(alignment: .leading, spacing: 2) {
            Text(focus.isPaused ? "Paused" : "Focus session")
              .font(.caption2.weight(.semibold))
              .foregroundStyle(focus.isPaused ? WidgetPalette.attention : WidgetPalette.accent)
            Text(focus.title)
              .font(.subheadline.weight(.semibold))
              .lineLimit(1)
          }
        }
        DynamicIslandExpandedRegion(.trailing) {
          FocusClockText(focus: focus)
            .font(.title2.weight(.semibold).monospacedDigit())
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 110, alignment: .trailing)
        }
        DynamicIslandExpandedRegion(.bottom) {
          FocusControls(blockID: context.attributes.blockID, focus: focus)
        }
      } compactLeading: {
        Image(systemName: focus.isPaused ? "pause.circle.fill" : "timer")
          .foregroundStyle(focus.isPaused ? WidgetPalette.attention : WidgetPalette.accent)
      } compactTrailing: {
        FocusClockText(focus: focus)
          .font(.caption.monospacedDigit())
          .frame(maxWidth: 52)
      } minimal: {
        Image(systemName: "timer")
          .foregroundStyle(WidgetPalette.accent)
      }
      .widgetURL(WidgetLinks.focus)
      .keylineTint(WidgetPalette.accent)
    }
  }
}

private struct FocusLockScreenView: View {
  let blockID: String
  let state: FocusActivityAttributes.ContentState
  /// Past the planned end while the app was asleep; it comes down when the app next runs.
  let isStale: Bool

  var body: some View {
    let focus = state.focus(id: blockID)
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(isStale ? "Time's up" : (focus.isPaused ? "Paused" : "Focus session"))
          .font(.caption.weight(.semibold))
          .foregroundStyle(isStale || focus.isPaused ? WidgetPalette.attention : WidgetPalette.accent)
        Spacer()
        if let end = focus.endsAt {
          Text("ends \(end.formatted(date: .omitted, time: .shortened))")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 2) {
          Text(focus.title)
            .font(.headline)
            .lineLimit(1)
          if !focus.caption.isEmpty {
            Text(focus.caption)
              .font(.caption)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        }
        Spacer()
        FocusClockText(focus: focus)
          .font(.title.weight(.semibold).monospacedDigit())
          .multilineTextAlignment(.trailing)
          .frame(maxWidth: 140, alignment: .trailing)
      }
      progress(focus)
      FocusControls(blockID: blockID, focus: focus)
    }
    .padding(16)
    .environment(\.colorScheme, .dark)
  }

  @ViewBuilder
  private func progress(_ focus: PhoneWidgetSnapshot.Focus) -> some View {
    if !focus.isOpenEnded {
      if focus.isPaused, let frozen = focus.frozenSeconds, focus.plannedSeconds > 0 {
        ProgressView(value: min(max((focus.plannedSeconds - frozen) / focus.plannedSeconds, 0), 1))
          .tint(WidgetPalette.attention)
      } else if let end = focus.endsAt, end > focus.effectiveStart {
        ProgressView(timerInterval: focus.effectiveStart...end, countsDown: false) {
          EmptyView()
        } currentValueLabel: {
          EmptyView()
        }
        .tint(WidgetPalette.accent)
      }
    }
  }
}

private struct FocusControls: View {
  let blockID: String
  let focus: PhoneWidgetSnapshot.Focus

  var body: some View {
    HStack(spacing: 8) {
      Button(intent: FocusControlIntent(blockID: blockID, command: focus.isPaused ? .resume : .pause)) {
        Label(focus.isPaused ? "Resume" : "Pause", systemImage: focus.isPaused ? "play.fill" : "pause.fill")
          .frame(maxWidth: .infinity)
      }
      if !focus.isOpenEnded {
        Button(intent: FocusControlIntent(blockID: blockID, command: .extend)) {
          Text("+5 min")
            .frame(maxWidth: .infinity)
        }
        .accessibilityLabel("Five minutes longer")
      }
      Button(intent: FocusControlIntent(blockID: blockID, command: .finish)) {
        Text("Finish")
          .frame(maxWidth: .infinity)
      }
    }
    .font(.subheadline.weight(.semibold))
    .buttonStyle(.bordered)
    .tint(.white)
  }
}
