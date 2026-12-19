import SwiftUI

/// Settings › Nudges: what may reach out, when, and when to stay quiet.
struct NudgeSettingsView: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.serenityCompactLayout) private var compactLayout
  #if os(macOS)
  @ObservedObject private var loginItem = LoginItem.shared
  @State private var offeringLoginItem = false
  #endif

  #if os(macOS)
  private static let thisDevice = "this Mac"
  #else
  private static let thisDevice = "this iPhone"
  #endif

  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      header

      group("This device", note: nil) {
        row(
          "Show nudges on \(Self.thisDevice)",
          detail: "Turn this off on one device so a nudge doesn't arrive on both.",
          isOn: Binding(get: { appState.showNudgesOnThisDevice }, set: { appState.setShowNudgesOnThisDevice($0) })
        )
        #if os(macOS)
        divider
        loginRow
        #endif
      }

      if appState.notificationsDenied && appState.showNudgesOnThisDevice {
        HStack(alignment: .top, spacing: 9) {
          Image(systemName: "bell.slash")
            .foregroundStyle(SerenityPalette.attention)
            .accessibilityHidden(true)
          Text("Notifications are turned off for Serenity. Allow them in System Settings › Notifications to get nudges here.")
            .font(SerenityType.scaledSystem(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
        }
        .padding(12)
        .background(SerenityPalette.attention.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      }

      group("Your day", note: "On by default") {
        row(
          "Morning brief",
          detail: "The shape of today: meetings, what's due, a free window for focus.",
          isOn: binding(\.morningBrief.enabled),
          time: binding(\.morningBrief.time)
        )
        divider
        row(
          "Routines at risk",
          detail: "Only when a routine would miss its target this week. At the routine's time of day.",
          isOn: binding(\.routinesAtRisk)
        )
        divider
        row(
          "Evening shutdown",
          detail: "What's left today, with one tap to move it to tomorrow.",
          isOn: binding(\.eveningShutdown.enabled),
          time: binding(\.eveningShutdown.time)
        )
        divider
        row(
          "Journal reminder",
          detail: "If you haven't written today. Opens an empty entry.",
          isOn: binding(\.journal.enabled),
          time: binding(\.journal.time)
        )
      }

      group("Work", note: "Off until you turn them on") {
        row(
          "Plan my day",
          detail: "Proposes focus blocks in the gaps between meetings, and taps you when a booked one starts. You book them.",
          isOn: binding(\.planDay.enabled),
          time: binding(\.planDay.time)
        )
        divider
        row(
          "Meeting follow-ups",
          detail: "After a meeting with other people ends, asks what came out of it.",
          isOn: binding(\.meetingFollowUps)
        )
        divider
        row(
          "Stand-up ready",
          detail: "15 minutes before your first meeting, with the stand-up drafted.",
          isOn: Binding(
            get: { appState.nudgePreferences.standupReady },
            set: { on in
              binding(\.standupReady).wrappedValue = on
              offerLoginItemIfNeeded(on)
            }
          )
        )
        divider
        row(
          "Suggested tasks",
          detail: "Asks from Slack and review requests from GitHub, for you to add or dismiss.",
          isOn: Binding(
            get: { appState.nudgePreferences.suggestedTasks },
            set: { on in
              binding(\.suggestedTasks).wrappedValue = on
              offerLoginItemIfNeeded(on)
            }
          )
        )
        divider
        row(
          "Slipping",
          detail: "A task moved three times, or a goal falling behind pace.",
          isOn: binding(\.slipping)
        )
      }

      group("When to stay quiet", note: nil) {
        settingRow("Quiet hours", detail: "Nothing between these times; what's due waits until morning.", stacksWhenCompact: true) {
          HStack(spacing: 6) {
            timePicker("Quiet hours start", binding(\.quietStart))
            Text("–").foregroundStyle(SerenityPalette.textSecondary)
            timePicker("Quiet hours end", binding(\.quietEnd))
          }
        }
        divider
        settingRow("Weekends", detail: "Routines and journal only; no work nudges.", stacksWhenCompact: true) {
          Picker("Weekends", selection: binding(\.quieterWeekends)) {
            Text("Quieter").tag(true)
            Text("Same as weekdays").tag(false)
          }
          .labelsHidden()
          .pickerStyle(.segmented)
          .fixedSize()
        }
        divider
        row(
          "Merge nudges that land together",
          detail: "One notification instead of several within 10 minutes.",
          isOn: binding(\.mergeNearby)
        )
      }
    }
    .frame(maxWidth: 760, alignment: .leading)
    .task { await appState.requestNudgePermissionIfNeeded() }
    #if os(macOS)
    .onAppear { loginItem.refresh() }
    .alert("Keep Serenity running at login?", isPresented: $offeringLoginItem) {
      Button("Turn on") { loginItem.set(true) }
      Button("Not now", role: .cancel) {}
    } message: {
      Text("This Mac prepares it. With Serenity running at login, it's ready even when no window is open.")
    }
    #endif
  }

  private func offerLoginItemIfNeeded(_ turnedOn: Bool) {
    #if os(macOS)
    if turnedOn && !loginItem.isOn { offeringLoginItem = true }
    #endif
  }

  #if os(macOS)
  private var loginRow: some View {
    VStack(alignment: .leading, spacing: 0) {
      row(
        "Keep running at login",
        detail: "Starts with your Mac and stays in the menu bar with no window, so Work nudges are prepared. With this on, closing the window leaves it in the menu bar only.",
        isOn: Binding(get: { loginItem.isOn }, set: { loginItem.set($0) })
      )
      if loginItem.state == .needsApproval || loginItem.lastError != nil {
        HStack(spacing: 10) {
          Text(loginItem.lastError ?? "Allow Serenity in System Settings › General › Login Items to finish turning this on.")
            .font(SerenityType.scaledSystem(size: 12))
            .foregroundStyle(SerenityPalette.attention)
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 8)
          if loginItem.state == .needsApproval {
            Button("Open Login Items") { loginItem.openSystemSettings() }
              .buttonStyle(SerenitySecondaryButtonStyle())
          }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
      }
    }
  }
  #endif

  private var header: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("Nudges")
        .font(SerenityType.sectionTitle)
      Text("Serenity taps you when something is at stake and has the next step ready. These choices follow you to your other devices; the switch for this device stays here.")
        .font(SerenityType.scaledSystem(size: 13))
        .foregroundStyle(SerenityPalette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func binding<Value>(_ keyPath: WritableKeyPath<NudgePreferences, Value>) -> Binding<Value> {
    Binding(
      get: { appState.nudgePreferences[keyPath: keyPath] },
      set: { value in
        var preferences = appState.nudgePreferences
        preferences[keyPath: keyPath] = value
        appState.setNudgePreferences(preferences)
      }
    )
  }

  private func group<Content: View>(_ title: String, note: String?, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline) {
        Text(title)
          .font(SerenityType.scaledSystem(size: 13, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
        Spacer(minLength: 8)
        if let note {
          Text(note)
            .font(SerenityType.scaledSystem(size: 12))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
      .padding(.horizontal, 2)
      VStack(spacing: 0) { content() }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(SerenityPalette.thinBorder, lineWidth: 1))
    }
  }

  private func row(_ title: String, detail: String, isOn: Binding<Bool>, time: Binding<ClockTime>? = nil) -> some View {
    settingRow(title, detail: detail) {
      HStack(spacing: 12) {
        if let time {
          timePicker("\(title) time", time)
            .disabled(!isOn.wrappedValue)
            .opacity(isOn.wrappedValue ? 1 : 0.5)
        }
        Toggle(title, isOn: isOn)
          .labelsHidden()
          .serenitySwitch()
      }
    }
  }

  private func settingRow<Trailing: View>(
    _ title: String,
    detail: String,
    stacksWhenCompact: Bool = false,
    @ViewBuilder trailing: () -> Trailing
  ) -> some View {
    let labels = VStack(alignment: .leading, spacing: 3) {
      Text(title)
        .font(SerenityType.body.weight(.medium))
      Text(detail)
        .font(SerenityType.scaledSystem(size: 13))
        .foregroundStyle(SerenityPalette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    return Group {
      if stacksWhenCompact && compactLayout {
        VStack(alignment: .leading, spacing: 10) {
          labels
          trailing()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        HStack(spacing: 16) {
          labels
          Spacer(minLength: 12)
          trailing()
        }
      }
    }
    .padding(.horizontal, compactLayout ? 14 : 18)
    .padding(.vertical, compactLayout ? 13 : 15)
  }

  private var divider: some View {
    Divider().overlay(SerenityPalette.thinBorder)
  }

  private func timePicker(_ label: String, _ time: Binding<ClockTime>) -> some View {
    ClockTimePicker(label: label, time: time)
  }
}

/// Settings' time of day picker, shared by Nudges and Your day.
struct ClockTimePicker: View {
  let label: String
  @Binding var time: ClockTime

  var body: some View {
    DatePicker(
      label,
      selection: Binding(
        get: { time.on(Date()) ?? Date() },
        set: { time = ClockTime($0) }
      ),
      displayedComponents: .hourAndMinute
    )
    .labelsHidden()
    #if os(macOS)
    .datePickerStyle(.stepperField)
    #endif
    .fixedSize()
  }
}
