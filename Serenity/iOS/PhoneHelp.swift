#if os(iOS)
import SwiftUI

/// What Help says on the iPhone, in the order the app is used.
struct PhoneHelpTopic: Identifiable {
  let title: String
  let text: String
  /// Words people may look for that the text does not use.
  var also = ""
  var opens: AppSection?
  var id: String { title }

  func matches(_ typed: String) -> Bool {
    let text = "\(title) \(text) \(also)".lowercased()
    return typed.lowercased().split(separator: " ").allSatisfy { text.contains($0) }
  }

  static let all: [PhoneHelpTopic] = [
    .init(title: "Adding things", text: "Touch the round button and say everything at once: “Call the dentist at 4pm, and I ran 5 km.” You see where each part goes before it is added. Hold the button to talk while you hold it, or choose Type instead.", also: "capture new task voice dictation microphone speak"),
    .init(title: "From a photo", text: "Type instead, then From a photo. A picture of a list or a whiteboard becomes tasks. It needs an AI key in Settings.", also: "camera image picture whiteboard"),
    .init(title: "Today", text: "The hill is your day: high where it is full. Drag along it to see what is on at an hour. The figure is the time you have before the next thing. Touch a row to open it in its place.", also: "home landscape sun free time", opens: .home),
    .init(title: "Doing and putting off", text: "Touch the ring when something is done. An open row has Focus, Tomorrow and Edit; hold a row for hiding it until later or keeping it for someday. Undo stays at the foot for a few seconds.", also: "tick complete snooze delete overdue late undo", opens: .home),
    .init(title: "Plan", text: "The next seven days, everything further off, what has no day yet, and your projects. Give them a day, one at a time, goes through the last kind quickly.", also: "week tasks inbox sort someday project calendar", opens: .plan),
    .init(title: "Focus", text: "Start a clock on a task, or on anything from the menu. The time counts toward goals measured in hours. A finished session can be corrected: touch it under Done in Plan, or in Today, hour by hour.", also: "timer session pomodoro block live activity"),
    .init(title: "Routines and workouts", text: "What you do again and again, with a bar for each day you kept it. Gym is a routine: it holds your sessions, the weights you plan and what you lifted.", also: "habit exercise streak gym", opens: .routines),
    .init(title: "Goals", text: "The small mark on each bar is where an even pace would be today. Open a goal to log, to see where this rate ends, or to pause it for a week.", also: "target progress pace", opens: .goals),
    .init(title: "Journal", text: "Only you write in it. The hill shows how much you wrote on each day; drag along it to go back. With the round button you can speak your entry.", also: "diary mood tags entries", opens: .journal),
    .init(title: "Stand-up", text: "What you did, what is next and what is in your way, ready to say or to copy.", also: "daily update standup", opens: .standup),
    .init(title: "Review", text: "From Monday on: last week beside your usual one, what stands out and why, and up to three changes for this week. Nothing changes until you finish it.", also: "weekly recap findings", opens: .review),
    .init(title: "Widgets", text: "Hold an empty place on your Home Screen, touch Edit and search for Serenity. There is one each for today, routines, a goal, focus and adding by voice; some also fit on the Lock Screen.", also: "home screen lock screen"),
    .init(title: "Connections, AI keys and the lock", text: "Settings holds your calendar, GitHub, Slack and Health, the AI keys, reminders and the app lock.", also: "google integrations security password face id touch id notifications theme", opens: .settings),
    .init(title: "When something is missing", text: "If you changed something on another device a moment ago, load everything again below. A connection that is behind can be asked again too.", also: "sync icloud refresh search stale"),
  ]
}

struct PhoneHelpPage: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var pages: PhonePages
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var typed = ""
  @State private var open: String?
  @State private var busy: String?

  var body: some View {
    let found = PhoneHelpTopic.all.filter { $0.matches(typed) }
    PhonePageBody(title: "Help") {
      PhoneRingField(prompt: "What are you looking for?", text: $typed, height: 46).padding(.bottom, 12)
      if found.isEmpty { PhoneNothing("Nothing here says “\(typed)”.") }
      ForEach(found) { topic in
        // One answer needs no second touch.
        let isOpen = open == topic.id || found.count == 1
        PhoneOlderRow(title: topic.title, preview: topic.text, isOpen: isOpen, isFirst: topic.id == found.first?.id) {
          withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { open = isOpen ? nil : topic.id }
        } content: {
          VStack(alignment: .leading, spacing: 4) {
            Text(topic.text).look(PhoneText.body).foregroundStyle(PhoneLook.ink.opacity(0.76)).fixedSize(horizontal: false, vertical: true)
            if let section = topic.opens {
              Button(section == .home ? "Go to Today" : "Go there") { go(section) }.buttonStyle(PhoneGoStyle(quiet: true)).padding(.leading, -10)
            }
          }
        }
      }
      if typed.isEmpty || found.isEmpty {
        PhonePageHeading("When something looks out of date").padding(.top, 8)
        again("Load everything again", "Tasks, goals, routines and the journal") {
          await appState.refreshCoreWorkflowData()
          await appState.refreshAIWorkflows()
          appState.showToast("Everything is loaded again")
        }
        again("Ask the connections again", "Google, GitHub and Slack") {
          await appState.refreshIntegrationDiagnostics()
          appState.showToast("The connections were asked again")
        }
        again("Check the data on this iPhone", "Looks for damage. It changes nothing", isLast: true) { await appState.runDatabaseIntegrityCheck() }
      }
    }
  }

  private func go(_ section: AppSection) {
    pages.closeAll()
    appState.setSection(section)
  }

  private func again(_ title: String, _ note: String, isLast: Bool = false, _ run: @escaping () async -> Void) -> some View {
    Button {
      busy = title
      Task {
        await run()
        busy = nil
      }
    } label: {
      VStack(alignment: .leading, spacing: 1) {
        Text(title).look(PhoneText.body).foregroundStyle(PhoneLook.ink)
        Text(busy == title ? "One moment" : note).look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
      }
      .multilineTextAlignment(.leading)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
      .overlay(alignment: .bottom) { if !isLast { PhoneLook.hairline.frame(height: 1) } }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(busy != nil)
  }
}
#endif
