import SwiftUI

/// Day, time, length, project, priority and repeat: the same small buttons for a new task and for one that exists.
struct DeskTaskChips: View {
  enum Change {
    case day(AppState.DeskDay), hour(Double?), minutes(Int), project(String?), priority(TaskPriority), repeats(TaskRecurringPattern?), remindsDaily(Bool)
  }

  struct Values {
    var day: Date?
    var isUndated = false
    var isSomeday = false
    var hour: Double?
    var minutes: Int
    var isLengthChosen: Bool
    var projectID: String?
    var priority: TaskPriority
    var repeats: TaskRecurringPattern?
    var remindsDaily: Bool?

    init(draft: DeskThing.Draft, isLengthChosen: Bool) {
      day = draft.day
      isUndated = draft.isUndated
      isSomeday = draft.tags.contains(AppState.somedayTag)
      hour = draft.hour
      minutes = draft.minutes ?? Int(TaskLength.usualMinutes)
      self.isLengthChosen = isLengthChosen
      projectID = draft.projectID
      priority = draft.priority
      repeats = draft.repeats
      remindsDaily = draft.remindsDaily
    }

    init(task: TaskEntity) {
      day = task.dueDate
      isUndated = task.dueDate == nil
      isSomeday = task.tags.contains(AppState.somedayTag)
      hour = task.dueDate.flatMap { DeskClock.isTimed($0) ? DeskClock.hour(of: $0) : nil }
      minutes = Int(TaskLength.minutes(of: task))
      isLengthChosen = TaskLength.chosenMinutes(in: task.tags) != nil
      projectID = task.projectId
      priority = task.priority
      repeats = task.recurring
      remindsDaily = DailyReminder.isOn(task) ? true : nil
    }
  }

  let prefix: String
  let values: Values
  /// Set things on its day, to offer the gaps between them.
  let fixed: [DayShape.Entry]
  /// Projects a "#" being typed could mean.
  var suggested: [ProjectEntity] = []
  var isFilled = false
  let change: (Change) -> Void

  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel

  var body: some View {
    let today = Calendar.current.startOfDay(for: Date())
    let day = values.day.map { max(Calendar.current.startOfDay(for: $0), today) }
    DeskChip(id: "\(prefix)-day", text: values.isSomeday ? "Someday" : values.isUndated ? "No day yet" : day.map { DeskClock.day($0) } ?? "Today", isQuiet: !values.isUndated && (day ?? today) == today, isFilled: isFilled) {
      DeskDayMenu(chosen: values.isSomeday ? .someday : values.isUndated ? .none : .on(day ?? today)) { pick(.day($0)) }
    }
    if !values.isUndated {
      DeskChip(id: "\(prefix)-hour", text: values.hour.map(DeskClock.full) ?? "Any time", isQuiet: values.hour == nil, width: 232, isFilled: isFilled) {
        DeskHourMenu(hour: values.hour, offers: DayFlow.openings(minutes: Double(values.minutes), fixed: fixed, from: (day ?? today) == today ? DeskClock.hour(of: Date()) : nil)) { pick(.hour($0)) }
      }
    }
    if let isDaily = values.remindsDaily, !values.isUndated, let daily = DailyReminder.words(until: values.day) {
      DeskChip(id: "\(prefix)-reminder", text: isDaily ? daily : "Reminds once, on the day", isQuiet: !isDaily, width: 232, isFilled: isFilled) {
        VStack(spacing: 0) {
          DeskMenuRow(title: daily, isChosen: isDaily) { pick(.remindsDaily(true)) }
          DeskMenuRow(title: "Once, on the day", isChosen: !isDaily) { pick(.remindsDaily(false)) }
        }
      }
    }
    DeskChip(id: "\(prefix)-length", text: DeskClock.length(Double(values.minutes)), isQuiet: !values.isLengthChosen, isFilled: isFilled) {
      DeskLengthMenu(minutes: values.minutes) { pick(.minutes($0)) }
    }
    DeskChip(id: "\(prefix)-project", text: appState.projects.first { $0.id == values.projectID }?.name ?? "No project", isQuiet: values.projectID == nil, isFilled: isFilled) {
      DeskProjectMenu(projects: appState.projects.filter { !$0.archived }, chosen: values.projectID) { pick(.project($0)) }
    }
    DeskChip(id: "\(prefix)-priority", text: DeskWords.priority(values.priority), isQuiet: values.priority == .medium, isFilled: isFilled) {
      VStack(spacing: 0) {
        ForEach([(TaskPriority.medium, "Normal"), (.high, "High"), (.low, "Low")], id: \.1) { priority, name in
          DeskMenuRow(title: name, isChosen: values.priority == priority) { pick(.priority(priority)) }
        }
      }
    }
    DeskChip(id: "\(prefix)-repeat", text: values.repeats.map(DeskWords.repeats) ?? "Repeat", isQuiet: values.repeats == nil, width: 232, isFilled: isFilled) {
      DeskRepeatMenu(pattern: values.repeats) { pick(.repeats($0)) }
    }
    // The projects a "#" could mean, offered where they are being typed.
    ForEach(suggested.prefix(4)) { project in
      Button("#\(project.name)") { pick(.project(project.id)) }
        .buttonStyle(DeskQuietStyle(look: .filled, height: 28, padding: 10, text: DeskText.detail))
    }
  }

  private func pick(_ value: Change) {
    desk.menu = nil
    change(value)
  }
}

struct DeskDayMenu: View {
  let chosen: AppState.DeskDay
  let pick: (AppState.DeskDay) -> Void
  @State private var picksDate = false
  @State private var date = Date()

  var body: some View {
    let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
    let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    let monday = WeeklyReview.nextMonday(after: calendar.date(byAdding: .day, value: 6, to: today) ?? today)
    VStack(spacing: 0) {
      if picksDate {
        DatePicker("Day", selection: $date, in: today..., displayedComponents: .date)
          .datePickerStyle(.graphical).labelsHidden().tint(DeskLook.accent).padding(6)
        DeskMenuRow(title: "Use \(DeskClock.long(date))") { pick(.on(date)) }
      } else {
        ForEach(Array(days.enumerated()), id: \.offset) { i, day in
          DeskMenuRow(title: DeskClock.day(day), note: i > 1 ? day.formatted(.dateTime.day()) : "", isChosen: chosen == .on(day)) { pick(.on(day)) }
        }
        DeskMenuRow(title: "Next Monday", note: monday.formatted(.dateTime.day()), isChosen: chosen == .on(monday)) { pick(.on(monday)) }
        DeskMenuRow(title: "Another day") { picksDate = true }
        DeskMenuRow(title: "No day yet", isChosen: chosen == .none) { pick(.none) }
        DeskMenuRow(title: "Someday", isChosen: chosen == .someday) { pick(.someday) }
      }
    }
  }
}

struct DeskHourMenu: View {
  let hour: Double?
  let offers: [(name: String, hour: Double)]
  var canBeAnyTime = true
  let pick: (Double?) -> Void
  @State private var typed = Date()

  var body: some View {
    VStack(spacing: 0) {
      if canBeAnyTime { DeskMenuRow(title: "Any time", isChosen: hour == nil) { pick(nil) } }
      ForEach(Array(offers.enumerated()), id: \.offset) { _, offer in
        DeskMenuRow(title: offer.name, note: DeskClock.short(offer.hour), isChosen: hour == offer.hour) { pick(offer.hour) }
      }
      HStack(spacing: 10) {
        Text("At").look(DeskText.nav).foregroundStyle(DeskLook.dim)
        DatePicker("Time", selection: $typed, displayedComponents: .hourAndMinute).labelsHidden()
#if os(macOS)
          .datePickerStyle(.stepperField)
#endif
        Spacer(minLength: 0)
        Button("Set") { pick(DeskClock.hour(of: typed)) }.buttonStyle(DeskQuietStyle(look: .filled, height: 26, padding: 10, text: DeskText.detail))
      }
      .padding(EdgeInsets(top: 7, leading: 9, bottom: 4, trailing: 5))
      .overlay(alignment: .top) { Rectangle().fill(DeskLook.hairline).frame(height: 1).padding(.top, 3) }
    }
    .onAppear { typed = DeskClock.date(on: Date(), hour: hour ?? (DeskClock.hour(of: Date()) + 1).rounded(.down)) }
  }
}

struct DeskLengthMenu: View {
  let minutes: Int
  let pick: (Int) -> Void

  var body: some View {
    VStack(spacing: 0) {
      ForEach(Array(Set([5, 10, 15, 20, 30, 45, 60, 90, 120, minutes])).sorted(), id: \.self) { length in
        DeskMenuRow(title: DeskClock.length(Double(length)), isChosen: length == minutes) { pick(length) }
      }
    }
  }
}

struct DeskProjectMenu: View {
  let projects: [ProjectEntity]
  let chosen: String?
  let pick: (String?) -> Void

  var body: some View {
    let list = VStack(spacing: 0) {
      DeskMenuRow(title: "No project", isChosen: chosen == nil) { pick(nil) }
      ForEach(projects) { project in DeskMenuRow(title: project.name, isChosen: chosen == project.id) { pick(project.id) } }
    }
    if projects.count > 9 { ScrollView { list }.frame(height: 300) } else { list }
  }
}

struct DeskRepeatMenu: View {
  let pattern: TaskRecurringPattern?
  let pick: (TaskRecurringPattern?) -> Void
  @State private var days = 10
  @State private var picksEnd = false
  @State private var end = Date()

  var body: some View {
    VStack(spacing: 0) {
      if picksEnd, let pattern {
        DatePicker("Until", selection: $end, in: Date()..., displayedComponents: .date)
          .datePickerStyle(.graphical).labelsHidden().tint(DeskLook.accent).padding(6)
        DeskMenuRow(title: "Until \(DeskClock.long(end))") { pick(TaskRecurringPattern(type: pattern.type, interval: pattern.interval, endDate: end, weekdaysOnly: pattern.weekdaysOnly)) }
      } else {
        DeskMenuRow(title: "Never", isChosen: pattern == nil) { pick(nil) }
        let options = [(RecurringType.daily, nil), (.daily, true), (.weekly, nil), (.monthly, nil)].map { TaskRecurringPattern(type: $0, interval: 1, endDate: pattern?.endDate, weekdaysOnly: $1) }
        ForEach(options.indices, id: \.self) { i in
          let option = options[i]
          DeskMenuRow(title: DeskWords.repeats(option), isChosen: pattern.map(DeskWords.repeats) == DeskWords.repeats(option)) { pick(option) }
        }
        HStack(spacing: 2) {
          DeskMenuRow(title: "Every \(days) days", isChosen: pattern.map { DeskWords.repeats($0) == "Every \(days) days" } ?? false) { pick(TaskRecurringPattern(type: .custom, interval: days, endDate: pattern?.endDate)) }
          Button("−") { days = max(days - 1, 2) }.buttonStyle(DeskQuietStyle(height: 26, padding: 8)).accessibilityLabel("Fewer days")
          Button("+") { days = min(days + 1, 90) }.buttonStyle(DeskQuietStyle(height: 26, padding: 8)).accessibilityLabel("More days")
        }
        if let pattern {
          DeskMenuRow(title: pattern.endDate.map { "Until \(DeskClock.long($0))" } ?? "Until a day") { picksEnd = true }
            .padding(.top, 5)
            .overlay(alignment: .top) { Rectangle().fill(DeskLook.hairline).frame(height: 1).padding(.top, 2) }
          if pattern.endDate != nil { DeskMenuRow(title: "Without an end") { pick(TaskRecurringPattern(type: pattern.type, interval: pattern.interval, endDate: nil, weekdaysOnly: pattern.weekdaysOnly)) } }
        }
      }
    }
    .onAppear {
      if let pattern, pattern.interval > 1 { days = pattern.interval }
      end = pattern?.endDate ?? Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date()
    }
  }
}

struct DeskMoodMenu: View {
  let mood: JournalMood?
  let pick: (JournalMood?) -> Void

  var body: some View {
    VStack(spacing: 0) {
      DeskMenuRow(title: "None", isChosen: mood == nil) { pick(nil) }
      ForEach(DeskWords.moods, id: \.self) { option in DeskMenuRow(title: DeskWords.mood(option), isChosen: mood == option) { pick(option) } }
    }
  }
}
