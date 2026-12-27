import Foundation

/// What Help says, in the order the app is used.
struct HelpTopic: Identifiable {
  let title: String
  let text: String
  /// Words people may look for that the text does not use.
  var also = ""
  var section: AppSection?
  var id: String { title }

  func matches(_ typed: String) -> Bool {
    let words = typed.lowercased().split(separator: " ")
    let text = "\(title) \(text) \(also)".lowercased()
    return words.allSatisfy { text.contains($0) }
  }

  static let topics: [HelpTopic] = [
    HelpTopic(title: "Adding things", text: "Type in the box at the top. “Call the bank tomorrow at 4pm for 20 min #home” is understood as you type, and commas make several tasks. Begin with journal: to write in your journal, or with /slack or /github to look there.", also: "capture new task quick add", section: .home),
    HelpTopic(title: "Speaking, and photos", text: "Press the microphone, or ⌥Space in any app, and say everything at once. You see what will be added before it is. With an AI key in Settings, a photo of a list or a whiteboard works too.", also: "voice dictation camera image", section: .home),
    HelpTopic(title: "Today", text: "The strip is your day in blocks, and the figure says when you will be finished. Drag tasks into the order you want to do them. The tiles show what is left of your routines, goals and journal.", also: "home order finished by", section: .home),
    HelpTopic(title: "Tasks", text: "Everything there is to do, by day, with what is late first. Hold ⌘ and click to choose several and change them together. A click opens a task in its place.", also: "actionhub overdue late bulk subtasks steps", section: .actionHub),
    HelpTopic(title: "Projects", text: "Each has its own page, with its tasks, its goals and the next two weeks. The + beside Projects makes one; the dots beside its name rename, archive or delete it.", also: "archive colour", section: .actionHub),
    HelpTopic(title: "Plan", text: "Drag a task from the tray to an hour, or back. “Fit them in” finds room for what has none, Monday to Friday, inside the hours of your day in Settings.", also: "week calendar schedule", section: .plan),
    HelpTopic(title: "Focus", text: "Choose a task and press ⌘↩ to start the clock on it. The time counts toward goals that are measured in hours. Past sessions stand on their day in Plan, and can be corrected there.", also: "timer pomodoro session block", section: .plan),
    HelpTopic(title: "Routines and workouts", text: "What you do again and again, with a square for each day you kept it. Gym is a routine: it holds your sessions, the weights you plan and what you lifted.", also: "habit gym exercise streak", section: .routines),
    HelpTopic(title: "Goals", text: "The small mark on each bar is where an even pace would be today. Open a goal to log, to see where this rate ends, or to pause it for a week. An area has no number; it tells you when it goes quiet.", also: "target progress pace", section: .goals),
    HelpTopic(title: "Journal", text: "Only you write in it. A bar shows how much you wrote on each day; click one to read that day. Pinned entries stay at the top.", also: "mood tags entries diary", section: .journal),
    HelpTopic(title: "Stand-up", text: "What you did, what is next and what is in your way, ready to say or to paste. Move or leave out a line before you use it.", also: "daily update standup", section: .standup),
    HelpTopic(title: "Review", text: "From Monday on: last week beside your usual one, what stands out and why, and up to three changes for this week. Nothing is changed until you finish it.", also: "weekly recap findings", section: .review),
    HelpTopic(title: "Connections, costs and the lock", text: "Settings holds your calendar, GitHub and Slack, the AI keys and what they cost, where your data is kept, and the lock.", also: "google integrations security password touch id backup database", section: .settings),
    HelpTopic(title: "When Find does not find it", text: "It looks through tasks, projects, routines, goals and the journal, finished things included. If you changed something on another device a moment ago, load everything again below.", also: "search missing sync"),
    HelpTopic(title: "When a connection looks out of date", text: "Ask the connections again below, then look at them in Settings. Each says when it was last in touch, and what went wrong.", also: "stale sync google slack github", section: .settings),
  ]

  /// Name and keys, for the Mac.
  static let keys: [(name: String, keys: String)] = [
    ("Find anything", "⌘K"), ("Add, or write in the journal", "⌘J"), ("Add from any app", "⌥Space"), ("Find in Tasks", "⌘F"),
    ("Go through a list", "↑ ↓"), ("Open and close", "↩ esc"), ("Tick", "Space"), ("Delete", "⌫"),
    ("Focus on the chosen task", "⌘↩"), ("Take it back", "⌘Z"), ("Go to a page", "⌘1 to ⌘8"), ("Settings", "⌘,"),
  ]
}
