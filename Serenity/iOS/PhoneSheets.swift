#if os(iOS)
import SwiftUI

/// The one sheet that comes up from the bottom, for adding and changing.
@MainActor
final class PhoneSheets: ObservableObject {
  enum Sheet: Equatable {
    case task(TaskDraft)
    /// A task's or meeting's id and the notes as they were.
    case notes(String, String)
    case triage
    case project
    case routine(RoutineDraft)
    case write(JournalDraft)
    case goal(GoalForm)
    case standupFormat(String)
    case topThree([String])
    case closeDay(PhoneClosing)
    case slack
    case focus(PhoneFocusForm)
    /// A workout routine's id.
    case watch(String)

    /// Closing the day is one sheet, whatever is chosen in it so far.
    func isSame(as other: Sheet) -> Bool {
      switch (self, other) {
      case (.closeDay, .closeDay), (.triage, .triage): true
      default: self == other
      }
    }
  }

  @Published private(set) var sheet: Sheet?
  /// A workout just made, to be opened.
  @Published var madeWorkout: String?
  /// A workout being made on its own screen, with the name typed so far.
  @Published var newWorkout: NewWorkout?

  struct NewWorkout: Identifiable {
    let id = UUID()
    let name: String
  }
  /// Set by a sheet that holds something not saved yet, so that closing it by accident loses nothing.
  var unsaved: (() -> Sheet?)?

  func open(_ sheet: Sheet) {
    unsaved = nil
    self.sheet = sheet
  }

  /// Asked for by a notification, a link or a key: what is open already stays, and changes in another sheet can be had back.
  func ask(for next: Sheet, _ appState: AppState) {
    if let sheet, sheet.isSame(as: next) { return }
    if sheet != nil { leave(appState) }
    open(next)
  }

  func close() {
    unsaved = nil
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    sheet = nil
  }

  /// Closed without saving: what was typed can be had back.
  func leave(_ appState: AppState) {
    let kept = unsaved?()
    close()
    guard let kept else { return }
    appState.offerUndo("Changes not saved") { [weak self] in self?.open(kept) }
  }
}

struct PhoneSheetHost: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject var sheets: PhoneSheets
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    ZStack(alignment: .bottom) {
      if let sheet = sheets.sheet {
        Color(red: 0.043, green: 0.039, blue: 0.031).opacity(0.6)
          .ignoresSafeArea()
          .onTapGesture { sheets.leave(appState) }
          .accessibilityHidden(true)
          .transition(.opacity)
        Group {
          switch sheet {
          case .task(let draft): PhoneTaskSheet(draft: draft)
          case .notes(let id, let was): PhoneNotesSheet(taskID: id, was: was)
          case .triage: PhoneTriageSheet()
          case .project: PhoneProjectSheet()
          case .routine(let draft): PhoneRoutineSheet(draft: draft)
          case .write(let draft): PhoneWriteSheet(draft: draft)
          case .goal(let form): PhoneGoalSheet(form: form)
          case .standupFormat(let text): PhoneStandupFormatSheet(text: text)
          case .topThree(let picks): PhoneTopThreeSheet(picks: picks)
          case .closeDay(let closing): PhoneCloseDaySheet(closing)
          case .slack: PhoneSlackSheet()
          case .focus(let form): PhoneFocusSheet(form: form)
          case .watch(let id): PhoneWatchSheet(routineId: id)
          }
        }
        .environmentObject(sheets)
        .transition(.move(edge: .bottom))
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { sheets.leave(appState) }
      }
    }
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.capture, reduceMotion), value: sheets.sheet)
  }
}

/// A sheet as tall as what is in it, up to near the top of the screen, with its buttons always in reach.
struct PhoneSheetFrame<Content: View, Foot: View>: View {
  @ViewBuilder let content: Content
  @ViewBuilder let foot: Foot

  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @State private var tall: CGFloat = 0
  @State private var footTall: CGFloat = 76
  @State private var pull: CGFloat = 0
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    GeometryReader { box in
      let room = box.size.height - 64
      ScrollView {
        content
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 22)
          .padding(.top, 24)
          .padding(.bottom, 18)
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 }
      }
      .scrollIndicators(.hidden)
      .scrollBounceBehavior(.basedOnSize)
      .scrollDismissesKeyboard(.interactively)
      .safeAreaInset(edge: .bottom, spacing: 0) {
        // Very large text has no room for two buttons beside each other; the main one then stands on top.
        let lines = typeSize.isAccessibilitySize ? AnyLayout(PhoneFootStack()) : AnyLayout(HStackLayout(spacing: 8))
        lines { foot }
          .padding(EdgeInsets(top: 20, leading: 22, bottom: box.safeAreaInsets.bottom > 0 ? 4 : 14, trailing: 22))
          .background {
VStack(spacing: 0) {
              LinearGradient(colors: [PhoneLook.card.opacity(0), PhoneLook.card], startPoint: .top, endPoint: .bottom).frame(height: 18)
              PhoneLook.card
            }
            .ignoresSafeArea()
          }
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footTall = $0 }
      }
      .frame(height: min(max(tall + footTall, 120), room))
      .background {
        UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .circular).fill(PhoneLook.card).ignoresSafeArea(edges: .bottom)
      }
      .clipShape(SheetShape())
      .overlay(alignment: .top) { grip }
      .offset(y: max(pull, 0))
      .frame(maxHeight: .infinity, alignment: .bottom)
    }
  }

  /// The top edge can be pulled down to close.
  private var grip: some View {
    Color.clear
      .frame(height: 24)
      .contentShape(Rectangle())
      .gesture(DragGesture(coordinateSpace: .global)
        .onChanged { pull = $0.translation.height }
        .onEnded { drag in
          if drag.predictedEndTranslation.height > 180 { sheets.leave(appState) }
          withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { pull = 0 }
        })
      .accessibilityHidden(true)
  }

  /// Rounded above, and open below so the colour reaches the glass.
  private struct SheetShape: Shape {
    func path(in rect: CGRect) -> Path {
      UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .circular).path(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + 120))
    }
  }
}

/// The buttons of a sheet's foot from the last to the first, each as wide as the sheet.
private struct PhoneFootStack: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = proposal.width ?? 320
    return CGSize(width: width, height: subviews.map { height($0, width) }.reduce(0, +))
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var y = bounds.minY
    for view in subviews.reversed() {
      let tall = height(view, bounds.width)
      view.place(at: CGPoint(x: bounds.midX, y: y), anchor: .top, proposal: ProposedViewSize(width: bounds.width, height: tall))
      y += tall
    }
  }

  /// A spacer between them takes no room.
  private func height(_ view: LayoutSubview, _ width: CGFloat) -> CGFloat {
    let ideal = view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
    return view.sizeThatFits(ProposedViewSize(width: width, height: 0)).height < 1 ? 0 : ideal
  }
}

// MARK: - Pieces of a form

struct PhoneFormTitle: View {
  let text: String
  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text).look(PhoneText.detail).foregroundStyle(PhoneLook.dim).padding(.top, 18).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
  }
}

/// One choice out of a row of them. The row runs to the edges of its sheet, and the chosen one is in sight.
struct PhoneChoices<Value: Hashable>: View {
  let choices: [(title: String, value: Value)]
  let selected: Value?
  /// How far the row reaches past the text beside it.
  var edge: CGFloat = 22
  /// Something stands to the right of the row, so it ends before it.
  var isBeside = false
  let choose: (Value) -> Void

  var body: some View {
    ScrollViewReader { scroll in
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ForEach(choices, id: \.value) { choice in
            Button(choice.title) {
              PhoneHaptics.selection()
              choose(choice.value)
            }
            .buttonStyle(PhoneChoiceStyle(isOn: choice.value == selected))
            .accessibilityAddTraits(choice.value == selected ? .isSelected : [])
            .id(choice.value)
          }
        }
        .padding(.leading, edge)
        .padding(.trailing, isBeside ? 0 : edge)
      }
      .padding(.leading, -edge)
      .padding(.trailing, isBeside ? 0 : -edge)
      .onAppear { if let selected, choices.first?.value != selected { scroll.scrollTo(selected, anchor: .center) } }
    }
  }
}

struct PhoneChoiceStyle: ButtonStyle {
  let isOn: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .look(SerenityLook.TextStyle(size: 15, scalesWith: .subheadline))
      .lineLimit(1)
      .foregroundStyle(isOn ? PhoneLook.background : PhoneLook.ink.opacity(0.76))
      .padding(.horizontal, 15)
      .frame(minHeight: 40)
      .background(isOn ? PhoneLook.ink : PhoneLook.ink.opacity(0.07), in: Capsule())
      .opacity(configuration.isPressed ? 0.7 : 1)
      .padding(.vertical, 2)
      .contentShape(Rectangle())
      .animation(.easeOut(duration: 0.25), value: isOn)
  }
}

struct PhoneField: View {
  let prompt: String
  @Binding var text: String
  var style = SerenityLook.TextStyle(size: 16, scalesWith: .callout)
  var ink = PhoneLook.ink
  var lines: ClosedRange<Int> = 1...1

  var body: some View {
    TextField("", text: $text, prompt: Text(prompt).foregroundStyle(PhoneLook.dim), axis: lines.upperBound > 1 ? .vertical : .horizontal)
      .look(style)
      .foregroundStyle(ink)
      .lineLimit(lines)
      .tint(PhoneLook.sun)
      .accessibilityLabel(prompt)
  }
}

extension SerenityLook.PhoneText {
  static let sheetTitle = SerenityLook.TextStyle(size: 23, weight: .medium, tracking: -0.02, scalesWith: .title2, growth: 2)
  static let sheetName = SerenityLook.TextStyle(size: 22, weight: .medium, tracking: -0.02, scalesWith: .title2, growth: 2)
}

/// Shakes when it is asked to, to say something is missing right there.
struct PhoneShake: GeometryEffect {
  var times: CGFloat
  var animatableData: CGFloat { get { times } set { times = newValue } }
  func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: 7 * sin(times * .pi * 6) * (1 - times.truncatingRemainder(dividingBy: 1)), y: 0)) }
}

/// The main button at a sheet's foot, in the light colour.
struct PhoneSaveStyle: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .look(PhoneText.row)
      .lineLimit(1)
      .minimumScaleFactor(0.6)
      .padding(.horizontal, 14)
      .foregroundStyle(PhoneLook.background)
      .frame(maxWidth: .infinity, minHeight: 52)
      .background(PhoneLook.ink, in: Capsule())
      .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
      .contentShape(Capsule())
  }
}

// MARK: - One task, all of it

struct PhoneTaskSheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var draft: TaskDraft
  @State private var newStep = ""
  @State private var picksDay = false
  @State private var misses: CGFloat = 0
  @State private var comment = ""
  @State private var showsHistory = false
  @FocusState private var addsStep: Bool

  init(draft: TaskDraft) { _draft = State(initialValue: draft) }

  private var task: TaskEntity? { appState.tasks.first { $0.id == draft.id } }
  private var isMeeting: Bool { task.map(WeeklyRecap.isCalendarEvent) ?? false }

  var body: some View {
    PhoneSheetFrame {
      VStack(alignment: .leading, spacing: 0) {
        PhoneField(prompt: misses > 0 && !draft.isNamed ? "It needs a name" : "Name", text: $draft.title, style: PhoneText.sheetTitle, lines: 1...6)
          .modifier(PhoneShake(times: misses))
        PhoneField(prompt: "Notes", text: $draft.notes, style: PhoneText.body, ink: PhoneLook.ink.opacity(0.74), lines: 1...10)
          .padding(.top, 10)
          .padding(.bottom, 10)
        steps
        if isMeeting {
          Text("Google Calendar decides when it is.").look(PhoneText.note).foregroundStyle(PhoneLook.dim).padding(.top, 12)
        } else {
          when
        }
        PhoneFormTitle("Project")
        PhoneChoices(choices: [("None", nil)] + appState.projects.filter { !$0.archived || $0.id == draft.projectID }.map { ($0.name, Optional($0.id)) }, selected: .some(draft.projectID)) { draft.projectID = $0 }
        PhoneFormTitle("Priority")
        PhoneChoices(choices: [("Low", TaskPriority.low), ("Normal", .medium), ("High", .high)], selected: draft.priority) { draft.priority = $0 }
        if !isMeeting { repeats }
        PhoneField(prompt: "Tags", text: $draft.tags).textInputAutocapitalization(.never).frame(minHeight: 46).padding(.top, 12)
        story
      }
    } foot: {
      Button("Cancel") { sheets.leave(appState) }.buttonStyle(PhoneGoStyle(quiet: true, wide: true))
      Button("Save", action: save).buttonStyle(PhoneSaveStyle())
    }
    .onAppear { remember() }
    .onChange(of: draft) { remember() }
  }

  private func remember() {
    let draft = draft
    sheets.unsaved = { [weak appState] in
      guard let task = appState?.tasks.first(where: { $0.id == draft.id }), TaskDraft(task: task) != draft else { return nil }
      return .task(draft)
    }
  }

  // MARK: Steps

  private var steps: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach($draft.steps) { $step in
        HStack(spacing: 10) {
          Button {
            PhoneHaptics.tick()
            step.completed.toggle()
          } label: {
            Circle()
              .fill(step.completed ? PhoneLook.ink : .clear)
              .overlay(Circle().stroke(step.completed ? PhoneLook.ink : PhoneLook.ink.opacity(0.45), lineWidth: 1.4))
              .frame(width: 16, height: 16)
              .frame(width: 30, height: 44, alignment: .leading)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .padding(.trailing, -14)
          .accessibilityLabel(step.completed ? "Done: \(step.title)" : "Not done: \(step.title)")
          PhoneField(prompt: "Step", text: $step.title, ink: step.completed ? PhoneLook.dim : PhoneLook.ink, lines: 1...4)
            .strikethrough(step.completed)
          Button { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { draft.steps.removeAll { $0.id == step.id } } } label: {
            SerenityIconView(.close, size: 17).foregroundStyle(PhoneLook.dim).frame(width: 40, height: 44).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .padding(.trailing, -11)
          .accessibilityLabel("Remove \(step.title)")
        }
        .frame(minHeight: 40)
      }
      PhoneField(prompt: "Add a step", text: $newStep)
        .focused($addsStep)
        .submitLabel(.next)
        .onSubmit {
          guard !newStep.trimmingCharacters(in: .whitespaces).isEmpty else { return addsStep = false }
          draft.addStep(newStep)
          newStep = ""
          addsStep = true
        }
        .frame(minHeight: 46)
    }
  }

  // MARK: When

  private enum Day: Hashable {
    case on(Date), none, someday, other
  }

  private var days: [(title: String, value: Day)] {
    let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
    var dates = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) } + [PhoneTaskList.nextWeek()]
    if let day = draft.day, !dates.contains(day) { dates.append(day) }
    var seen = Set<Date>()
    return dates.filter { seen.insert($0).inserted }.sorted().map { (PhoneClock.day($0), Day.on($0)) } + [("Another day", .other), ("No day", .none), ("Someday", .someday)]
  }

  @ViewBuilder
  private var when: some View {
    PhoneFormTitle("Day")
    PhoneChoices(choices: days, selected: draft.day.map(Day.on) ?? (draft.isSomeday ? .someday : Day.none)) { day in
      withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) {
        picksDay = day == .other && !picksDay
        switch day {
        case .on(let date): draft.move(to: date)
        case .none: draft.move(to: nil)
        case .someday:
          draft.move(to: nil)
          draft.isSomeday = true
        case .other: break
        }
      }
    }
    if picksDay {
      DatePicker("Another day", selection: Binding(get: { draft.day ?? Date() }, set: { draft.move(to: $0) }), displayedComponents: .date)
        .datePickerStyle(.graphical)
        .tint(PhoneLook.sun)
        .transition(.opacity)
    }
    if let isDaily = draft.remindsDaily, let daily = DailyReminder.words(until: draft.day) {
      PhoneFormTitle("Reminder")
      PhoneChoices(choices: [(daily, true), ("Once, on the day", false)], selected: isDaily) { draft.remindsDaily = $0 }
    }
    PhoneFormTitle("Time")
    HStack(spacing: 8) {
      PhoneChoices(choices: [("Any time", nil), (PhoneClock.text(hour: 9), 540), (PhoneClock.text(hour: 13), 780)], selected: .some(draft.time), isBeside: true) { draft.set(time: $0) }
      if let time = draft.time {
        DatePicker("Time", selection: Binding(
          get: { Calendar.current.date(bySettingHour: time / 60, minute: time % 60, second: 0, of: Date()) ?? Date() },
          set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            draft.set(time: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
          }
        ), displayedComponents: .hourAndMinute)
        .labelsHidden()
        .tint(PhoneLook.sun)
        .fixedSize()
      } else {
        Button("Set a time") { draft.set(time: min((Calendar.current.component(.hour, from: Date()) + 1) * 60, 1380)) }.buttonStyle(PhoneChoiceStyle(isOn: false)).fixedSize()
      }
    }
    PhoneFormTitle(draft.minutes == nil ? "Length, counted as \(Int(TaskLength.usualMinutes)) min" : "Length")
    PhoneChoices(choices: Array(Set([5, 10, 15, 30, 45, 60, 90, 120] + [draft.minutes].compactMap { $0 })).sorted().map { (PhoneClock.length(Double($0)), $0) }, selected: draft.minutes) {
      draft.minutes = draft.minutes == $0 ? nil : $0
    }
  }

  @ViewBuilder
  private var repeats: some View {
    PhoneFormTitle("Repeat")
    PhoneChoices(choices: TaskDraft.Repeat.allCases.map { ($0 == .days && draft.repeats == .days ? "Every \(draft.everyDays) days" : $0.title, $0) }, selected: draft.repeats) { choice in
      withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { draft.repeats = choice }
    }
    if draft.repeats != .never {
      VStack(spacing: 0) {
        if draft.repeats == .days {
          Stepper(value: $draft.everyDays, in: 1...365) { Text(draft.everyDays == 1 ? "Every day" : "Every \(draft.everyDays) days").look(SerenityLook.TextStyle(size: 16, scalesWith: .callout)).foregroundStyle(PhoneLook.ink) }
            .frame(minHeight: 50)
        }
        HStack {
          Text("Until").look(SerenityLook.TextStyle(size: 16, scalesWith: .callout)).foregroundStyle(PhoneLook.ink)
          Spacer()
          if let until = draft.until {
            DatePicker("Until", selection: Binding(get: { until }, set: { draft.until = $0 }), in: (draft.day ?? Date())..., displayedComponents: .date).labelsHidden().tint(PhoneLook.sun)
            Button { draft.until = nil } label: { SerenityIconView(.close, size: 17).foregroundStyle(PhoneLook.dim).frame(width: 36, height: 44).contentShape(Rectangle()) }
              .buttonStyle(.plain)
              .accessibilityLabel("No end")
          } else {
            Button("No end") { draft.until = Calendar.current.date(byAdding: .month, value: 1, to: draft.day ?? Calendar.current.startOfDay(for: Date())) }.buttonStyle(PhoneChoiceStyle(isOn: false)).accessibilityHint("Sets a last day")
          }
        }
        .frame(minHeight: 50)
      }
      .padding(.top, 6)
      .transition(.opacity)
    }
  }

  // MARK: What was said about it, and what happened to it

  @ViewBuilder
  private var story: some View {
    let activity = task?.activity ?? [], comments = activity.filter { $0.kind == .comment }, events = activity.filter { $0.kind == .event }
    PhoneFormTitle("Comments")
    ForEach(comments) { entry in
      VStack(alignment: .leading, spacing: 2) {
        Text(entry.text).look(SerenityLook.TextStyle(size: 16, scalesWith: .callout)).foregroundStyle(PhoneLook.ink)
        Text(stamp(entry.createdAt) + (entry.editedAt == nil ? "" : ", edited")).look(PhoneText.tileName).foregroundStyle(PhoneLook.dim)
      }
      .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
      .contentShape(Rectangle())
      .contextMenu {
        Button("Change") {
          comment = entry.text
          Task { await appState.deleteTaskComment(taskID: draft.id, commentID: entry.id) }
        }
        Button("Delete", role: .destructive) { Task { await appState.undoable("Comment deleted", [.task(draft.id)]) { await appState.deleteTaskComment(taskID: draft.id, commentID: entry.id) } } }
      }
    }
    HStack(alignment: .bottom, spacing: 8) {
      PhoneField(prompt: "Add a comment", text: $comment, lines: 1...5).frame(minHeight: 46)
      if !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        Button("Add") {
          let text = comment
          comment = ""
          Task { await appState.addTaskComment(taskID: draft.id, text: text) }
        }
        .buttonStyle(PhoneGoStyle())
      }
    }
    if !events.isEmpty {
      Button { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion)) { showsHistory.toggle() } } label: {
        HStack(spacing: 4) {
          Text("History").look(PhoneText.note)
          SerenityIconView(.down, size: 18).rotationEffect(.degrees(showsHistory ? 180 : 0))
        }
        .foregroundStyle(PhoneLook.dim)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if showsHistory {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(events.suffix(30).reversed()) { entry in
            HStack(alignment: .firstTextBaseline) {
              Text(entry.text).foregroundStyle(PhoneLook.ink.opacity(0.74))
              Spacer(minLength: 12)
              Text(stamp(entry.createdAt)).foregroundStyle(PhoneLook.dim)
            }
            .look(PhoneText.detail)
          }
        }
        .padding(.bottom, 6)
        .transition(.opacity)
      }
    }
  }

  private func stamp(_ date: Date) -> String { "\(PhoneClock.day(date)), \(date.formatted(date: .omitted, time: .shortened))" }

  private func save() {
    var draft = draft
    draft.addStep(newStep)
    guard draft.isNamed else {
      PhoneHaptics.warning()
      return withAnimation(.linear(duration: 0.4)) { misses += 1 }
    }
    let now = task.map { TaskDraft(task: $0) }, typed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
    sheets.close()
    guard now != draft || !typed.isEmpty else { return }
    PhoneHaptics.success()
    Task {
      await appState.undoable("\(draft.title.trimmingCharacters(in: .whitespacesAndNewlines)) changed", [.task(draft.id)]) {
        if now != draft { await appState.adjustTask(id: draft.id) { draft.apply(to: &$0) } }
        if !typed.isEmpty { await appState.addTaskComment(taskID: draft.id, text: typed) }
      }
    }
  }
}

// MARK: - Notes for a meeting

struct PhoneNotesSheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  let taskID: String
  @State private var text: String
  @FocusState private var isWriting: Bool

  init(taskID: String, was: String) {
    self.taskID = taskID
    _text = State(initialValue: was)
  }

  var body: some View {
    let task = appState.tasks.first { $0.id == taskID }
    PhoneSheetFrame {
      VStack(alignment: .leading, spacing: 12) {
        Text("Notes for \(task?.title ?? "this")").look(PhoneText.note).foregroundStyle(PhoneLook.dim).accessibilityAddTraits(.isHeader)
        PhoneField(prompt: "What was decided?", text: $text, style: SerenityLook.TextStyle(size: 19, scalesWith: .title3), lines: 6...30)
          .focused($isWriting)
      }
    } foot: {
      Button("Done", action: save).buttonStyle(PhoneSaveStyle())
    }
    .onAppear {
      remember()
      isWriting = true
    }
    .onChange(of: text) { remember() }
  }

  private func remember() {
    let (id, words) = (taskID, text)
    sheets.unsaved = { [weak appState] in
      guard let task = appState?.tasks.first(where: { $0.id == id }), (task.description ?? "") != words else { return nil }
      return .notes(id, words)
    }
  }

  private func save() {
    let words = text.trimmingCharacters(in: .whitespacesAndNewlines), id = taskID
    let changed = (appState.tasks.first { $0.id == id }?.description ?? "") != words
    sheets.close()
    guard changed else { return }
    Task { await appState.undoable("Notes kept", [.task(id)]) { await appState.adjustTask(id: id) { $0.description = words.isEmpty ? nil : words } } }
  }
}

// MARK: - What has no day yet, one at a time

struct PhoneTriageSheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var waiting: [String]?
  @State private var at = 0
  @State private var picksDay = false
  @State private var showsCalendar = false
  @State private var isMoving = false

  var body: some View {
    let ids = waiting ?? [], task = at < ids.count ? appState.tasks.first { $0.id == ids[at] } : nil
    PhoneSheetFrame {
      VStack(alignment: .leading, spacing: 0) {
        if let task {
          HStack {
            Text("\(at + 1) of \(ids.count)").look(PhoneText.note).foregroundStyle(PhoneLook.dim)
            Spacer()
            Menu {
              Button("No project") { set(nil, task) }
              ForEach(appState.projects.filter { !$0.archived }) { project in Button(project.name) { set(project.id, task) } }
            } label: {
              HStack(spacing: 2) {
                Text(project(task) ?? "Add to a project").look(PhoneText.note)
                SerenityIconView(.down, size: 16)
              }
              .foregroundStyle(PhoneLook.dim)
              .frame(minHeight: 44)
              .contentShape(Rectangle())
            }
            .padding(.vertical, -10)
          }
          VStack(alignment: .leading, spacing: 8) {
            Text(task.title).look(SerenityLook.TextStyle(size: 29, weight: .light, tracking: -0.032, scalesWith: .title, growth: 1.6)).foregroundStyle(PhoneLook.ink)
            Text("\(PhoneClock.length(TaskLength.minutes(of: task))), added \(added(task))").look(PhoneText.note).foregroundStyle(PhoneLook.dim)
          }
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, minHeight: 170, alignment: .leading)
          .id(task.id)
          .transition(.asymmetric(insertion: .offset(x: 60).combined(with: .opacity), removal: .offset(x: -70).combined(with: .opacity)))
          if showsCalendar {
            DatePicker("Another day", selection: Binding(get: { Snooze.tomorrow() }, set: { day in choose(task, "\(PhoneClock.day(day))") { await appState.scheduleTask(id: task.id, on: day) } }), in: Date()..., displayedComponents: .date)
              .datePickerStyle(.graphical)
              .tint(PhoneLook.sun)
          } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) { buttons(task) }
          }
        } else {
          Text(ids.isEmpty ? "Everything has a day." : "All of them have a place.")
            .look(SerenityLook.TextStyle(size: 29, weight: .light, tracking: -0.032, scalesWith: .title, growth: 1.6))
            .foregroundStyle(PhoneLook.ink)
            .frame(maxWidth: .infinity, minHeight: 170, alignment: .leading)
        }
      }
      .disabled(isMoving)
    } foot: {
      if let task {
        Button("Delete it") { choose(task, "Deleted \(task.title)", whole: true) { await appState.deleteTask(id: task.id) } }.buttonStyle(PhoneGoStyle(quiet: true, wide: true))
        Spacer()
        Button("Leave it") { next() }.buttonStyle(PhoneGoStyle(quiet: true, wide: true))
      } else {
        Button("Done") { sheets.close() }.buttonStyle(PhoneSaveStyle())
      }
    }
    .onAppear { if waiting == nil { waiting = appState.inboxTasks.map(\.id) } }
  }

  @ViewBuilder
  private func buttons(_ task: TaskEntity) -> some View {
    let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
    if picksDay {
      ForEach(2..<7, id: \.self) { n in
        let day = calendar.date(byAdding: .day, value: n, to: today) ?? today
        button(PhoneClock.shortDay(day)) { choose(task, PhoneClock.shortDay(day)) { await appState.scheduleTask(id: task.id, on: day) } }
      }
      button("Later") { showsCalendar = true }
    } else {
      button("Today") { choose(task, "today") { await appState.scheduleTask(id: task.id, on: today) } }
      button("Tomorrow") { choose(task, "tomorrow") { await appState.scheduleTask(id: task.id, on: Snooze.tomorrow()) } }
      button("Next week") { choose(task, "next Monday") { await appState.scheduleTask(id: task.id, on: PhoneTaskList.nextWeek()) } }
      button("Another day") { picksDay = true }
      button("Someday") { choose(task, "someday") { await appState.keepTaskForSomeday(id: task.id) } }
      button("Already done") { choose(task, "Done: \(task.title)", whole: true) { await appState.toggleTaskCompletion(id: task.id) } }
    }
  }

  private func button(_ title: String, _ run: @escaping () -> Void) -> some View {
    Button {
      PhoneHaptics.selection()
      run()
    } label: {
      Text(title).look(PhoneText.body).foregroundStyle(PhoneLook.ink).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, minHeight: 54).contentShape(Rectangle())
    }
    .buttonStyle(PhoneBigChoiceStyle())
  }

  private func choose(_ task: TaskEntity, _ where_: String, whole: Bool = false, _ run: @escaping () async -> Void) {
    isMoving = true
    Task {
      await appState.undoable(whole ? where_ : "\(task.title), \(where_)", [.task(task.id)], change: run)
      isMoving = false
      next()
    }
  }

  private func next() {
    withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.swapIn, reduceMotion)) {
      picksDay = false
      showsCalendar = false
      at += 1
    }
  }

  private func set(_ project: String?, _ task: TaskEntity) { Task { await appState.setTaskProject(id: task.id, projectID: project) } }
  private func project(_ task: TaskEntity) -> String? { task.projectId.flatMap { id in appState.projects.first { $0.id == id }?.name } }
  private func added(_ task: TaskEntity) -> String {
    let day = PhoneClock.day(task.createdAt)
    return ["Today", "Yesterday"].contains(day) ? day.lowercased() : day
  }
}

struct PhoneBigChoiceStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .foregroundStyle(configuration.isPressed ? .white : PhoneLook.ink)
      .background(configuration.isPressed ? PhoneLook.sun : PhoneLook.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 20, style: .circular))
      .animation(.easeOut(duration: 0.2), value: configuration.isPressed)
  }
}

// MARK: - A new project

struct PhoneProjectSheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @State private var name = ""
  @State private var problem: String?
  @State private var misses: CGFloat = 0
  @FocusState private var isNaming: Bool

  private static let colours = ["#6F8FD8", "#5FA583", "#C9A24A", "#A681BD", "#B98A6A", "#6FA9B5"]

  var body: some View {
    PhoneSheetFrame {
      VStack(alignment: .leading, spacing: 8) {
        Text("New project").look(PhoneText.note).foregroundStyle(PhoneLook.dim).accessibilityAddTraits(.isHeader)
        PhoneField(prompt: "Name", text: $name, style: PhoneText.sheetName)
          .focused($isNaming)
          .submitLabel(.done)
          .onSubmit(add)
          .frame(minHeight: 52)
          .modifier(PhoneShake(times: misses))
        if let problem { Text(problem).look(PhoneText.note).foregroundStyle(PhoneLook.late) }
      }
    } foot: {
      Button("Cancel") { sheets.close() }.buttonStyle(PhoneGoStyle(quiet: true, wide: true))
      Button("Add", action: add).buttonStyle(PhoneSaveStyle())
    }
    .onAppear { isNaming = true }
    .onChange(of: name) { problem = nil }
  }

  private func add() {
    let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let taken = appState.projects.contains { $0.name.localizedCaseInsensitiveCompare(typed) == .orderedSame }
    guard !typed.isEmpty, !taken else {
      problem = taken ? "There is already one with that name" : "Give it a name first"
      PhoneHaptics.warning()
      return withAnimation(.linear(duration: 0.4)) { misses += 1 }
    }
    sheets.close()
    Task {
      _ = await appState.createProject(name: typed, description: "", color: Self.colours[appState.projects.count % Self.colours.count])
      appState.showToast("Added \(typed)")
    }
  }
}
#endif
