#if os(iOS)
import SwiftUI

/// Today hour by hour: what has a time, where focus still fits, and what has no time.
struct PhoneHoursPage: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @StateObject private var list = PhoneListModel()
  @ScaledMetric(relativeTo: .footnote) private var hourHeight: CGFloat = 60

  var body: some View {
    TimelineView(.everyMinute) { _ in page(Date()) }
  }

  private func page(_ now: Date) -> some View {
    let blocks = appState.focusBlocks(on: now), booked = Set(blocks.flatMap(\.taskIds))
    // A task with a session of its own is met there.
    let plan = TodayBriefing.planItems(tasks: appState.unsnoozedTasks.filter { !booked.contains($0.id) }, focusBlocks: blocks, day: now, now: now)
    let proposals = appState.focusProposals(now: now), moves = appState.focusMoves(now: now)
    let loose = plan.untimed.filter { !$0.completed && !list.leaving.contains($0.id) }
    let asked = appState.dayPlanRequestedDay == RoutineDay.key(for: Calendar.current.startOfDay(for: now))
    return PhonePageBody(title: now.formatted(.dateTime.weekday(.wide))) {
      VStack(alignment: .leading, spacing: 14) {
        PhoneBeside(spacing: 4) {
          if appState.activeFocusBlock == nil {
            Button("Start focus") { sheets.open(.focus(.starting(appState))) }.buttonStyle(PhoneGoStyle())
          }
          Button("Book focus") { sheets.open(.focus(.booking(now: now))) }.buttonStyle(PhoneGoStyle(quiet: true))
          if proposals.isEmpty, !asked { Button("Plan my day") { appState.planMyDay(now: now) }.buttonStyle(PhoneGoStyle(quiet: true)) }
        }
        ForEach(moves) { move in
          offer("\(move.meeting) now overlaps your focus", "\(move.title) was \(DayPlanText.range(move.from.start, move.from.end)). It would fit \(DayPlanText.range(move.to.start, move.to.end)).",
                "Move it", { await appState.applyFocusMove(move) }, "Keep it") { appState.keepFocusBlock(move) }
        }
        if !proposals.isEmpty {
          offer(proposals.count == 1 ? "There is room for focus" : "There is room for focus \(proposals.count) times", "Drawn with a broken line below. Nothing is booked until you say so.",
                DayPlanText.bookAll(proposals.count), { await appState.bookFocus(proposals) }, "Not today") { appState.dismissDayPlan(now: now) }
        } else if asked {
          Text("There is no more room for focus before \(appState.dayHours.end.text()), or nothing open to focus on.").look(PhoneText.note).foregroundStyle(PhoneLook.dim)
        }
        if plan.timed.isEmpty, proposals.isEmpty {
          PhoneNothing("Nothing has a time today.")
        } else {
          // What is only proposed takes its place among the rest, so that nothing lies over anything.
          let offered = proposals.map { PlanItem(id: $0.id, title: $0.title, start: $0.start, end: $0.end, kind: .focus, isDone: false) }
          grid(HourLanes.placed(plan.timed + offered, atLeast: Double(26 / hourHeight) * 60), proposals: proposals, now: now).padding(.top, 8)
        }
        if !loose.isEmpty {
          VStack(alignment: .leading, spacing: 0) {
            PhoneHeading("Any time today")
            ForEach(Array(loose.enumerated()), id: \.element.id) { i, task in
              PhoneEntryRow(list: list, entry: DayShape.Entry(task: task, now: now), task: task, now: now, isFirst: i == 0, isLast: i == loose.count - 1)
            }
          }
          .padding(.horizontal, -8)
        }
      }
    }
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion), value: plan.timed.map(\.id) + proposals.map(\.id) + loose.map(\.id))
  }

  private func offer(_ title: String, _ text: String, _ yes: String, _ run: @escaping () async -> Void, _ no: String, _ leave: @escaping () -> Void) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).look(PhoneText.row).foregroundStyle(PhoneLook.ink)
      Text(text).look(PhoneText.note).foregroundStyle(PhoneLook.dim)
      PhoneBeside(spacing: 4) {
        Button(yes) { Task { await run() } }.buttonStyle(PhoneGoStyle())
        Button(no, action: leave).buttonStyle(PhoneGoStyle(quiet: true))
      }
      .padding(.top, 2)
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(EdgeInsets(top: 14, leading: 18, bottom: 10, trailing: 18))
    .frame(maxWidth: .infinity, alignment: .leading)
    .modifier(PhoneOpenCard(isOpen: true))
    .padding(.horizontal, -8)
  }

  // MARK: The hours

  private func grid(_ items: [PlanItem], proposals: [FocusProposal], now: Date) -> some View {
    let hours = HourLanes.hours(items, day: appState.dayHours, now: now)
    func y(_ date: Date) -> CGFloat { CGFloat(HourLanes.hour(date, on: now) - Double(hours.lowerBound)) * hourHeight }
    return GeometryReader { box in
      let left: CGFloat = 52, lane = max(box.size.width - left, 80)
      ZStack(alignment: .topLeading) {
        ForEach(Array(hours), id: \.self) { hour in
          HStack(spacing: 0) {
            Text(PhoneClock.text(hour: Double(hour % 24))).look(PhoneText.time).foregroundStyle(PhoneLook.dim).frame(width: left, alignment: .leading)
            PhoneLook.hairline.frame(height: 1)
          }
          .frame(height: 20)
          .offset(y: CGFloat(hour - hours.lowerBound) * hourHeight - 10)
          .accessibilityHidden(true)
        }
        ForEach(items) { item in
          let width = lane / CGFloat(item.columns), height = max(y(item.end) - y(item.start) - 3, 23)
          Group {
            if let proposal = proposals.first(where: { $0.id == item.id }) { ghost(proposal, height: height) } else { block(item, height: height, now: now) }
          }
            .frame(width: max(width - (item.column < item.columns - 1 ? 4 : 0), 36), height: height)
            .offset(x: left + width * CGFloat(item.column), y: y(item.start) + 1.5)
        }
        if y(now) >= 0, y(now) <= CGFloat(hours.count - 1) * hourHeight {
          HStack(spacing: 0) {
            Circle().fill(PhoneLook.sun).frame(width: 9, height: 9)
            PhoneLook.sun.frame(height: 1.5)
          }
          .frame(width: lane + 9)
          .offset(x: left - 9, y: y(now) - 4.5)
          .allowsHitTesting(false)
          .accessibilityElement()
          .accessibilityLabel("Now, \(now.formatted(date: .omitted, time: .shortened))")
        }
      }
    }
    .frame(height: CGFloat(hours.count - 1) * hourHeight + 12)
  }

  private func block(_ item: PlanItem, height: CGFloat, now: Date) -> some View {
    let shape = RoundedRectangle(cornerRadius: min(12, height / 3), style: .circular)
    let session = item.kind == .focus ? appState.focusBlocks.first { "focus-\($0.id)" == item.id } : nil
    let isOver = item.isDone || (item.kind == .calendar && item.end <= now)
    let isTall = height >= 40, range = "\(PhoneClock.text(hour: HourLanes.hour(item.start, on: now))) to \(PhoneClock.text(hour: HourLanes.hour(item.end, on: now)))"
    return Button { open(item) } label: {
      HStack(alignment: isTall ? .top : .center, spacing: 6) {
        VStack(alignment: .leading, spacing: 0) {
          Text(item.title).look(SerenityLook.TextStyle(size: height < 30 ? 13 : 15, weight: .medium, scalesWith: .footnote)).foregroundStyle(PhoneLook.ink).lineLimit(height >= 66 ? 2 : 1)
          if isTall { Text(caption(item, session, range)).look(PhoneText.tileName).foregroundStyle(PhoneLook.ink.opacity(0.7)).lineLimit(1) }
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 11)
      .padding(.vertical, isTall ? 6 : 0)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isTall ? .topLeading : .leading)
      .opacity(isOver ? 0.55 : 1)
      // As in the Mac's Plan: lighter for a time others count on. Orange is only what goes on now.
      .background(session?.isActive == true ? PhoneLook.sun.opacity(0.3) : PhoneLook.ink.opacity(isOver ? 0.07 : item.kind == .calendar ? 0.3 : 0.16), in: shape)
      .background(PhoneLook.background, in: shape)
      // A short one is small to see, not to touch.
      .contentShape(Rectangle().inset(by: min(0, (height - 40) / 2)))
    }
    .buttonStyle(.plain)
    .overlay(alignment: .topTrailing) {
      if let session, session.status == .planned, height >= 44, item.columns == 1 {
        Button("Start") { start(session) }.buttonStyle(PhoneGoStyle()).padding(.trailing, 6).accessibilityLabel("Start \(item.title)")
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(item.title), \(range)\(isOver ? ", over" : "")")
    .accessibilityActions { if let session, session.status == .planned { Button("Start") { start(session) } } }
  }

  private func caption(_ item: PlanItem, _ session: FocusBlockEntity?, _ range: String) -> String {
    guard let session else { return range }
    switch session.status {
    case .planned: return session.title == "Focus" ? range : "Focus, \(range)"
    case .running, .paused: return session.status == .paused ? "Focus, paused" : "Focus, \(FocusBlockTiming.remainingText(for: session, now: Date()))"
    case .done: return "Focus, \(PhoneClock.length(session.loggedMinutes)) kept"
    }
  }

  private func ghost(_ proposal: FocusProposal, height: CGFloat) -> some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .circular)
    return HStack(alignment: .top, spacing: 6) {
      VStack(alignment: .leading, spacing: 0) {
        Text(proposal.title).look(SerenityLook.TextStyle(size: 15, weight: .medium, scalesWith: .footnote)).foregroundStyle(PhoneLook.ink).lineLimit(height >= 66 ? 2 : 1)
        Text("\(PhoneClock.text(hour: HourLanes.hour(proposal.start, on: proposal.start))) to \(PhoneClock.text(hour: HourLanes.hour(proposal.end, on: proposal.start))), \(proposal.reason.rawValue)").look(PhoneText.tileName).foregroundStyle(PhoneLook.dim).lineLimit(1)
      }
      .padding(.vertical, 6)
      Spacer(minLength: 0)
      Button("Book") { Task { await appState.bookFocus([proposal]) } }.buttonStyle(PhoneGoStyle(quiet: true)).accessibilityLabel("Book focus for \(proposal.title)")
    }
    .padding(.leading, 11)
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .frame(height: height, alignment: .top)
    .background(PhoneLook.background, in: shape)
    .overlay(shape.strokeBorder(PhoneLook.ink.opacity(0.42), style: StrokeStyle(lineWidth: 1.2, dash: [4, 4])))
  }

  private func open(_ item: PlanItem) {
    PhoneHaptics.selection()
    if item.kind == .focus {
      guard let block = appState.focusBlocks.first(where: { "focus-\($0.id)" == item.id }) else { return }
      return block.isActive ? showClock() : sheets.open(.focus(PhoneFocusForm(block)))
    }
    guard let task = appState.tasks.first(where: { "task-\($0.id)" == item.id }) else { return }
    sheets.open(item.kind == .calendar ? .notes(task.id, task.description ?? "") : .task(TaskDraft(task: task)))
  }

  private func start(_ block: FocusBlockEntity) {
    PhoneHaptics.success()
    Task {
      await appState.startFocusBlock(id: block.id)
      showClock()
    }
  }

  private func showClock() {
    appState.setSection(.home)
    appState.isPhoneFocusPresented = true
  }
}
#endif
