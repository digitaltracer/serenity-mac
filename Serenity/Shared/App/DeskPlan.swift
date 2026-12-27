import SwiftUI

/// A task being carried to another day or hour. Apart from the page, so that moving the pointer draws only the mark and its name.
@MainActor
private final class DeskPlanDrag: ObservableObject {
  enum Target: Equatable { case noDay, day(Int), hour(Int, Double), behind }

  @Published var place = CGPoint.zero
  @Published var target: Target?
  var title = ""
  var minutes = 0.0
  /// How far below its top the block was taken.
  var hold: CGFloat = 0

  /// Where things stand on the page, kept without drawing anything.
  var columns: [Int: CGRect] = [:]
  var tray = CGRect.zero
}

/// The week: a block is as tall as it is long. What has no hour waits at the top of its day, what has no day waits below.
struct DeskPlanPage: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @StateObject private var drag = DeskPlanDrag()
  @State private var lifted: String?
  @State private var showsPlaces = false
  @State private var showsAllLoose = false
  @State private var hasRisen = false
  @State private var isForward = true
  @State private var height: CGFloat = 700
  @State private var headHeight: CGFloat = 230
  @State private var contentHeight: CGFloat = 0
  @State private var editsBlock: String?
  @State private var booksFocus = false

  private static let axis: CGFloat = 52
  private static let looseShown = 5

  private func calm(_ animation: Animation) -> Animation? { SerenityLook.Motion.calm(animation, reduceMotion) }

  var body: some View {
    TimelineView(.everyMinute) { context in
      let now = DeskNow.date(context.date), week = shape(now)
      page(week, now)
    }
    .onAppear {
      desk.rows = []
      desk.loose = []
      hasRisen = true
    }
    .sheet(isPresented: Binding(get: { editsBlock != nil }, set: { if !$0 { editsBlock = nil } })) { if let id = editsBlock { FocusEditSheet(blockID: id).environmentObject(appState) } }
    .sheet(isPresented: $booksFocus) {
      FocusPlanSheet(goals: appState.goals.filter { $0.status == .active }) { title, start, minutes, goalID in Task { await appState.planFocusBlock(title: title, start: start, minutes: minutes, goalId: goalID) } }
    }
  }

  private func shape(_ now: Date) -> DeskWeekShape {
    let day = DeskDay(appState, now: now)
    return DeskWeekShape.make(week: desk.week, today: day.flow, tasks: appState.tasks, focusBlocks: appState.focusBlocks, routines: { appState.routineSummaries(now: $0) }, hours: appState.dayHours, nextID: day.nextID, now: now)
  }

  /// An hour is taller where the window has room for it.
  private func hourHeight(_ week: DeskWeekShape) -> CGFloat {
    let span = week.hours.upperBound - week.hours.lowerBound
    return min(max((height - headHeight - (week.noDay.isEmpty ? 84 : 131) - 14 - 16) / span, 24), 46)
  }

  private func page(_ week: DeskWeekShape, _ now: Date) -> some View {
    let hour = hourHeight(week)
    return VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          VStack(alignment: .leading, spacing: 0) {
            head(week).padding(EdgeInsets(top: 30, leading: 30, bottom: 0, trailing: 18))
            Group {
              names(week).padding(.top, 17)
              loose(week)
            }
            .id(desk.week)
            .transition(slide)
          }
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headHeight = $0 }
          grid(week, now, hour).id(desk.week).transition(slide)
        }
        .padding(EdgeInsets(top: 0, leading: 14, bottom: 14, trailing: 26))
        .contentShape(Rectangle())
        .onTapGesture { if desk.open != nil { shut() } }
        .deskColumn()
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
      }
      .scrollIndicators(.never)
      .scrollBounceBehavior(.basedOnSize)
      .frame(maxHeight: contentHeight > 0 ? contentHeight : nil)
      tray(week).padding(EdgeInsets(top: 0, leading: 26, bottom: 14, trailing: 26)).deskColumn()
      Spacer(minLength: 0)
    }
    .contentShape(Rectangle())
    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    .overlay { DeskPlanSlot(drag: drag, week: week, hourHeight: hour) }
    .coordinateSpace(.named(DeskPage.space))
    .overlayPreferenceValue(DeskCardKey.self) { anchor in card(anchor) }
    .animation(calm(SerenityLook.Motion.ease(0.42)), value: week.days)
    .animation(calm(SerenityLook.Motion.ease(0.42)), value: week.noDay.map(\.id))
  }

  private var slide: AnyTransition {
    let by: CGFloat = reduceMotion ? 0 : isForward ? 30 : -30
    return .asymmetric(insertion: .opacity.combined(with: .offset(x: by)), removal: .identity)
  }

  private func shut() { withAnimation(calm(SerenityLook.Motion.ease(0.2))) { desk.close() } }

  // MARK: The head

  private func head(_ week: DeskWeekShape) -> some View {
    let first = week.days.first?.date ?? Date(), last = week.days.last?.date ?? Date(), isSame = Calendar.current.isDate(first, equalTo: last, toGranularity: .month)
    let from = first.formatted(isSame ? .dateTime.day() : .dateTime.day().month(.wide)), to = last.formatted(.dateTime.day().month(.wide))
    return DeskHead(figureLine: desk.week < 0 ? "Done" : "Planned", figure: DeskClock.hours(week.minutes), unit: "h") {
      HStack(spacing: 6) {
        Text("Plan").accessibilityAddTraits(.isHeader)
        DeskDots(id: "plan", label: "More about planning", rows: [
          ("Plan my day", { appState.setSection(.home); desk.turn(to: .todo); desk.showsQuiet = true; appState.planMyDay() }),
          ("Book focus time", { booksFocus = true }),
          ("Start a focus session", { desk.startsFocus = true }),
        ])
      }
    } line: {
      HStack(spacing: 1) {
        Text("\(from) to \(to)").padding(.trailing, 7)
        DeskIconButton(icon: .back, label: "The week before", size: 24, iconSize: 17) { turn(by: -1) }.disabled(desk.week <= -12)
        DeskIconButton(icon: .forward, label: "The week after", size: 24, iconSize: 18) { turn(by: 1) }.disabled(desk.week >= 26)
        if desk.week != 0 { Button("This week") { turn(by: -desk.week) }.buttonStyle(DeskQuietStyle(height: 24, padding: 7, text: DeskText.detail)) }
      }
    } middle: { EmptyView() }
  }

  private func turn(by weeks: Int) {
    isForward = weeks > 0
    desk.close()
    withAnimation(calm(SerenityLook.Motion.ease(0.38))) { desk.week += weeks }
  }

  // MARK: Days

  private func names(_ week: DeskWeekShape) -> some View {
    columns(week) { day in
      let isToday = day.offset == 0
      return VStack(alignment: .leading, spacing: 1) {
        HStack(alignment: .bottom, spacing: 0) {
          Text(verbatim: isToday ? "Today" : day.date.formatted(.dateTime.weekday(.abbreviated))).look(DeskText.detail).foregroundStyle(isToday ? DeskLook.ink : DeskLook.mid)
          Spacer(minLength: 0)
          Text(day.date.formatted(.dateTime.day())).look(DeskText.style(25, .light, tracking: -0.04, figure: true)).foregroundStyle(isToday ? DeskLook.ink : DeskLook.mid).offset(y: 3)
        }
        .frame(height: 20, alignment: .bottom)
        Text(verbatim: DeskClock.length(day.minutes)).look(DeskText.style(12)).foregroundStyle(DeskLook.dim).frame(height: 15)
      }
      .lineLimit(1)
      .fixedSize(horizontal: false, vertical: true)
      .padding(EdgeInsets(top: 0, leading: 9, bottom: 9, trailing: 9))
      .accessibilityElement(children: .combine)
    }
  }

  private func columns<Cell: View>(_ week: DeskWeekShape, alignment: VerticalAlignment = .top, @ViewBuilder _ cell: @escaping (DeskWeekShape.Day) -> Cell) -> some View {
    HStack(alignment: alignment, spacing: 6) {
      Color.clear.frame(width: Self.axis, height: 1)
      ForEach(week.days) { day in cell(day).frame(maxWidth: .infinity, alignment: .topLeading) }
    }
  }

  /// What has a day but no hour.
  private func loose(_ week: DeskWeekShape) -> some View {
    let most = week.days.map(\.loose.count).max() ?? 0
    return columns(week) { day in
      VStack(alignment: .leading, spacing: 3) {
        ForEach(showsAllLoose ? day.loose : Array(day.loose.prefix(day.loose.count > Self.looseShown ? Self.looseShown - 1 : Self.looseShown))) { entry in
          DeskPlanLoose(entry: entry, isOpen: desk.open == .task(entry.id)) { pick(entry) }
            .opacity(lifted == entry.id ? 0.3 : 1)
            .modifier(DeskPlanCarry(isOn: canMove(entry, day), lift: { lift(entry, at: $0, hold: 8, week: week) }, drop: drop))
            .modifier(DeskCardAnchor(isOn: desk.open == .task(entry.id)))
            .transition(.opacity)
        }
        if day.loose.count > Self.looseShown { more(showsAllLoose ? "Fewer" : "\(day.loose.count - Self.looseShown + 1) more") }
      }
      .frame(maxWidth: .infinity, minHeight: 22, alignment: .topLeading)
      .background { DeskPlanGlow(drag: drag, target: .day(day.offset)) }
    }
    .overlay(alignment: .topLeading) {
      Text("Any time").look(DeskText.style(11.5)).foregroundStyle(DeskLook.dim).frame(width: Self.axis - 4, height: 22, alignment: .trailing).opacity(most > 0 || desk.week >= 0 ? 1 : 0)
    }
    .padding(.bottom, 8)
  }

  private func more(_ title: String) -> some View {
    Button(title) { withAnimation(calm(SerenityLook.Motion.ease(0.3))) { showsAllLoose.toggle() } }.buttonStyle(DeskQuietStyle(look: .faint, height: 20, padding: 8, text: DeskText.style(12)))
  }

  private func canMove(_ entry: DayShape.Entry, _ day: DeskWeekShape.Day) -> Bool { day.offset >= 0 && entry.kind == .task && !entry.isDone }

  // MARK: Hours

  private func grid(_ week: DeskWeekShape, _ now: Date, _ hour: CGFloat) -> some View {
    let from = week.hours.lowerBound, tall = CGFloat(week.hours.upperBound - from) * hour
    return columns(week) { day in
      column(day, week, now, hour)
        .frame(height: tall)
        .background(day.offset == 0 ? DeskLook.pressed.opacity(0.62) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .background(DeskLook.raised, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(DeskPage.space)) } action: { drag.columns[day.offset] = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(DeskClock.day(day.date, now: now))
    }
    .overlay(alignment: .topLeading) { marks(week, hour) }
    .animation(.easeOut(duration: 0.18), value: showsPlaces)
  }

  private func marks(_ week: DeskWeekShape, _ hour: CGFloat) -> some View {
    let from = week.hours.lowerBound, named = stride(from: 0, through: 24, by: 3).filter { Double($0) > from + 0.4 && Double($0) < week.hours.upperBound }
    return ForEach(named, id: \.self) { mark in
      Text(DeskClock.mark(mark)).look(DeskText.style(11.5)).foregroundStyle(DeskLook.dim).fixedSize()
        .frame(width: Self.axis - 4, height: 14, alignment: .trailing)
        .offset(y: CGFloat(Double(mark) - from) * hour - 7)
    }
    .accessibilityHidden(true)
  }

  private func column(_ day: DeskWeekShape.Day, _ week: DeskWeekShape, _ now: Date, _ hour: CGFloat) -> some View {
    let from = week.hours.lowerBound
    return GeometryReader { space in
      ForEach(Array(day.blocks.enumerated()), id: \.element.id) { i, item in block(item, i, day, week, hour, space.size.width) }
      if showsPlaces { ForEach(week.places.filter { $0.offset == day.offset }, id: \.id) { place in outline(place, from, hour, space.size.width) } }
      if day.offset == 0 {
        Capsule().fill(DeskLook.accent).frame(width: space.size.width + 6, height: 2)
          .offset(x: -3, y: CGFloat(DeskClock.hour(of: now) - from) * hour - 1)
          .allowsHitTesting(false)
      }
    }
  }

  private func block(_ item: DeskWeekShape.Block, _ i: Int, _ day: DeskWeekShape.Day, _ week: DeskWeekShape, _ hour: CGFloat, _ wide: CGFloat) -> some View {
    let lanes = CGFloat(item.lanes), width = max((wide - 6 - (lanes - 1) * 2) / lanes, 1)
    let own = CGFloat(min(item.end, 24) - item.start) * hour - 2, room = CGFloat(min(item.room, 24) - item.start) * hour - 1.5
    // A short one is given room for its name only as far as the next one allows.
    let height = max(3, min(max(15, own), room)), isUp = hasRisen || reduceMotion
    let delay = 0.06 + Double((day.offset + 84) % 7 * 4 + i) * 0.013
    return DeskPlanBlock(block: item, height: height, isOpen: desk.open == .task(item.id)) { pick(item.entry) }
      .frame(width: width, height: height)
      .opacity(lifted == item.id ? 0.3 : 1)
      .modifier(DeskPlanCarry(isOn: canMove(item.entry, day), lift: { lift(item.entry, at: $0, hold: nil, week: week) }, drop: drop))
      .modifier(DeskCardAnchor(isOn: desk.open == .task(item.id)))
      .scaleEffect(y: isUp ? 1 : 0.3, anchor: .top)
      .opacity(isUp ? 1 : 0)
      .animation(calm(SerenityLook.Motion.ease(0.52).delay(delay)), value: hasRisen)
      .offset(x: 3 + CGFloat(item.lane) * (width + 2), y: CGFloat(item.start - week.hours.lowerBound) * hour)
      .transition(.opacity)
  }

  /// Where something without a day would go.
  private func outline(_ place: DeskWeekShape.Place, _ from: Double, _ hour: CGFloat, _ wide: CGFloat) -> some View {
    let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
    return shape.fill(DeskLook.accent.opacity(0.16))
      .overlay(shape.strokeBorder(DeskLook.accent, lineWidth: 1.5))
      .frame(width: max(wide - 6, 1), height: max(15, CGFloat(place.minutes / 60) * hour - 2))
      .offset(x: 3, y: CGFloat(place.hour - from) * hour)
      .allowsHitTesting(false)
      .transition(.opacity)
  }

  private func pick(_ entry: DayShape.Entry) {
    switch entry.kind {
    case .workout: appState.openRoutine(entry.id)
    case .focus: editsBlock = entry.id
    case .task, .meeting:
      let row = DeskModel.Row.task(entry.id)
      withAnimation(calm(SerenityLook.Motion.ease(0.2))) { if desk.open == row { desk.close() } else { desk.close(); desk.open = row } }
    }
  }

  // MARK: Not planned yet

  private func tray(_ week: DeskWeekShape) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text("Not planned yet").foregroundStyle(DeskLook.mid)
        Text("\(week.noDay.count)").foregroundStyle(DeskLook.dim)
        Spacer()
        if !week.noDay.isEmpty, desk.week >= 0 {
          Button("Fit them in") { fitIn(week) }.buttonStyle(DeskFitStyle()).onHover { showsPlaces = $0 }
        }
      }
      .look(DeskText.nav)
      .frame(height: 28)
      .padding(.leading, 6)
      .padding(.trailing, 4)
      if week.noDay.isEmpty {
        Text("Everything has a day.").look(DeskText.nav).foregroundStyle(DeskLook.dim).padding(EdgeInsets(top: 0, leading: 6, bottom: 6, trailing: 6))
      } else if week.noDay.count <= 6 {
        HStack(spacing: 6) { ForEach(week.noDay) { task in waiting(task, week).frame(maxWidth: .infinity) } }
      } else {
        ScrollView(.horizontal) { LazyHStack(spacing: 6) { ForEach(week.noDay) { task in waiting(task, week).frame(width: 148) } } }.scrollIndicators(.never).frame(height: 70).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
      }
    }
    .padding(EdgeInsets(top: 11, leading: 12, bottom: 12, trailing: 12))
    .background { DeskPlanGlow(drag: drag, target: .noDay) }
    .background(DeskLook.raised, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    .contentShape(Rectangle())
    .onTapGesture { if desk.open != nil { shut() } }
    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(DeskPage.space)) } action: { drag.tray = $0 }
  }

  private func waiting(_ task: TaskEntity, _ week: DeskWeekShape) -> some View {
    let entry = DayShape.Entry(id: task.id, title: task.title, kind: .task, minutes: TaskLength.minutes(of: task))
    return DeskPlanWaiting(entry: entry, isOpen: desk.open == .task(task.id)) { pick(entry) }
      .opacity(lifted == task.id ? 0.3 : 1)
      .modifier(DeskPlanCarry(isOn: true, lift: { lift(entry, at: $0, hold: 8, week: week) }, drop: drop))
      .modifier(DeskCardAnchor(isOn: desk.open == .task(task.id)))
      .transition(.opacity)
  }

  private func fitIn(_ week: DeskWeekShape) {
    showsPlaces = false
    guard !week.places.isEmpty else { return appState.showToast("There is no room left in these days") }
    let calendar = Calendar.current, today = calendar.startOfDay(for: DeskNow.date(Date())), count = week.places.count
    let places = week.places.compactMap { place in calendar.date(byAdding: .day, value: place.offset, to: today).map { (place.id, DeskClock.date(on: $0, hour: place.hour)) } }
    Task {
      await appState.undoable(count == 1 ? "1 thing has a day" : "\(count) things have a day", places.map { .task($0.0) }) {
        for (id, date) in places { await appState.adjustTask(id: id) { $0.dueDate = date } }
      }
    }
  }

  // MARK: Carrying

  private func lift(_ entry: DayShape.Entry, at value: DragGesture.Value, hold: CGFloat?, week: DeskWeekShape) {
    let hour = hourHeight(week)
    if lifted != entry.id {
      desk.close()
      lifted = entry.id
      drag.title = entry.title
      drag.minutes = entry.minutes
      let block = week.days.lazy.compactMap { day in day.blocks.first { $0.id == entry.id }.map { (day.offset, $0.start) } }.first
      drag.hold = hold ?? block.flatMap { offset, start in drag.columns[offset].map { value.startLocation.y - $0.minY - (start - week.hours.lowerBound) * hour } } ?? 8
    }
    drag.place = value.location
    let target = target(at: value.location, week, hour)
    if target != drag.target { drag.target = target }
  }

  private func target(at point: CGPoint, _ week: DeskWeekShape, _ hour: CGFloat) -> DeskPlanDrag.Target? {
    if point.y >= drag.tray.minY { return .noDay }
    guard let (offset, column) = drag.columns.first(where: { offset, frame in week.days.contains { $0.offset == offset } && point.x >= frame.minX - 3 && point.x <= frame.maxX + 3 }) else { return nil }
    if offset < 0 { return .behind }
    if point.y < column.minY { return .day(offset) }
    let from = week.hours.lowerBound, now = (DeskClock.hour(of: DeskNow.date(Date())) * 4).rounded(.up) / 4
    let raw = ((from + (point.y - column.minY - drag.hold) / hour) * 4).rounded() / 4, last = week.hours.upperBound - drag.minutes / 60
    return .hour(offset, min(max(raw, offset == 0 ? now : from), max(last, offset == 0 ? now : from)))
  }

  private func drop() {
    let id = lifted, target = drag.target
    lifted = nil
    drag.target = nil
    guard let id, let target else { return }
    let today = Calendar.current.startOfDay(for: DeskNow.date(Date()))
    func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: today) ?? today }
    Task {
      switch target {
      case .noDay: await appState.deskMove(id, to: .none)
      case .day(let offset): await appState.deskPlace(id, on: day(offset), hour: nil)
      case .hour(let offset, let hour): await appState.deskPlace(id, on: day(offset), hour: hour)
      case .behind: appState.showToast("That day is over")
      }
    }
  }

  // MARK: The card

  @ViewBuilder
  private func card(_ anchor: Anchor<CGRect>?) -> some View {
    if let anchor, case .task(let id) = desk.open, let task = appState.task(id) {
      GeometryReader { space in
        DeskCardPlace(block: space[anchor]) {
          DeskTaskCard(task: task, most: space.size.height - 24).id(id).transition(.opacity.combined(with: .scale(scale: 0.97)))
        }
      }
    }
  }
}

// MARK: - Pieces

private struct DeskCardKey: PreferenceKey {
  static let defaultValue: Anchor<CGRect>? = nil
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

private struct DeskCardAnchor: ViewModifier {
  let isOn: Bool
  func body(content: Content) -> some View { content.anchorPreference(key: DeskCardKey.self, value: .bounds) { isOn ? $0 : nil } }
}

/// Beside its block, on the side that has room, and always whole on the page.
private struct DeskCardPlace: Layout {
  let block: CGRect

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard let card = subviews.first else { return }
    let size = card.sizeThatFits(ProposedViewSize(width: 348, height: nil))
    let right = block.maxX + 10, x = right + size.width > bounds.width - 10 ? block.minX - size.width - 10 : right
    let y = min(block.minY - 12, bounds.height - 12 - size.height)
    card.place(at: CGPoint(x: bounds.minX + max(x, 14), y: bounds.minY + max(y, 12)), proposal: ProposedViewSize(size))
  }
}

private struct DeskTaskCard: View {
  let task: TaskEntity
  let most: CGFloat
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 13, style: .continuous), isDark = scheme == .dark
    ViewThatFits(in: .vertical) {
      DeskOpenTask(task: task, isCard: true)
      ScrollView { DeskOpenTask(task: task, isCard: true) }.scrollIndicators(.never)
    }
    .frame(width: 348)
    .frame(maxHeight: most)
    .fixedSize(horizontal: false, vertical: true)
    .background(isDark ? DeskLook.floating : DeskLook.panel, in: shape)
    .overlay(shape.stroke(isDark ? Color.white.opacity(0.11) : DeskLook.hairline, lineWidth: 1).allowsHitTesting(false))
    .contentShape(shape)
    .onTapGesture {}
    .shadow(color: .black.opacity(isDark ? 0.75 : 0.24), radius: 30, y: 20)
  }
}

/// Lets a block be carried. A finger scrolls the page instead; there the day and hour are changed on the card.
private struct DeskPlanCarry: ViewModifier {
  let isOn: Bool
  let lift: (DragGesture.Value) -> Void
  let drop: () -> Void

  func body(content: Content) -> some View {
#if os(macOS)
    content.highPriorityGesture(DragGesture(minimumDistance: 5, coordinateSpace: .named(DeskPage.space)).onChanged(lift).onEnded { _ in drop() }, including: isOn ? .all : .subviews)
#else
    content
#endif
  }
}

private struct DeskPlanBlock: View {
  let block: DeskWeekShape.Block
  let height: CGFloat
  let isOpen: Bool
  let open: () -> Void
  @State private var isOver = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: height < 13 ? 2 : 5, style: .continuous)
    Button(action: open) {
      ZStack(alignment: height < 25 ? .leading : .topLeading) {
        shape.fill(DeskLook.panel)
        shape.fill(ground)
        if height >= 13 {
          Text(verbatim: block.entry.title).look(DeskText.style(height < 25 ? 11.5 : 12, tracking: -0.012))
            .lineLimit(height < 25 ? 1 : max(1, Int((height - 6) / 15)))
            .multilineTextAlignment(.leading)
            .foregroundStyle(block.look == .next ? Color(red: 0.11, green: 0.051, blue: 0.024) : block.look == .done ? DeskLook.dim : DeskLook.ink)
            .padding(.horizontal, 7)
            .padding(.vertical, height < 25 ? 0 : 3)
        }
      }
      .clipShape(shape)
      .overlay(shape.stroke(DeskLook.ink, lineWidth: 1.5).opacity(isOver || isOpen ? 1 : 0))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .deskHover($isOver)
    .zIndex(isOver || isOpen ? 1 : 0)
    .help(height < 13 || block.lanes > 1 ? block.entry.title : "")
    .accessibilityLabel(label)
  }

  private var ground: Color {
    switch block.look {
    case .next: DeskLook.accent
    case .set: DeskLook.ink.opacity(0.34)
    case .task: DeskLook.ink.opacity(0.17)
    case .done: DeskLook.ink.opacity(0.07)
    }
  }

  private var label: String {
    let entry = block.entry
    return "\(entry.title), \(entry.isRoughly ? "some time around here" : "\(DeskClock.full(block.start)), \(DeskClock.length(entry.minutes))")\(block.look == .done ? ", done" : "")"
  }
}

private struct DeskPlanLoose: View {
  let entry: DayShape.Entry
  let isOpen: Bool
  let open: () -> Void
  @State private var isOver = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    Button(action: open) {
      Text(verbatim: entry.title).look(DeskText.style(12, tracking: -0.012)).lineLimit(1).foregroundStyle(isOver || isOpen ? DeskLook.ink : entry.isDone ? DeskLook.dim : DeskLook.mid)
        .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 22, maxHeight: 22, alignment: .leading)
        .background(isOver || isOpen ? DeskLook.pressed : .clear, in: shape)
        .overlay(shape.strokeBorder(DeskLook.hairline, lineWidth: 1))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .deskHover($isOver)
    .animation(.easeOut(duration: 0.12), value: isOver)
    .accessibilityLabel("\(entry.title), any time, \(DeskClock.length(entry.minutes))")
  }
}

private struct DeskPlanWaiting: View {
  let entry: DayShape.Entry
  let isOpen: Bool
  let open: () -> Void
  @State private var isOver = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    Button(action: open) {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: entry.title).look(DeskText.style(13)).lineLimit(2).multilineTextAlignment(.leading).foregroundStyle(DeskLook.ink)
        Spacer(minLength: 0)
        Text(DeskClock.length(entry.minutes)).look(DeskText.style(12)).foregroundStyle(DeskLook.dim)
      }
      .padding(EdgeInsets(top: 7, leading: 10, bottom: 8, trailing: 10))
      .frame(maxWidth: .infinity, minHeight: 70, maxHeight: 70, alignment: .topLeading)
      .background(DeskLook.panel, in: shape)
      .overlay(shape.strokeBorder(DeskLook.ink, lineWidth: 1.5).opacity(isOver || isOpen ? 1 : 0))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .deskHover($isOver)
    .accessibilityLabel("\(entry.title), no day yet, \(DeskClock.length(entry.minutes))")
  }
}

/// Lights the place a task would be put down in.
private struct DeskPlanGlow: View {
  @ObservedObject var drag: DeskPlanDrag
  let target: DeskPlanDrag.Target

  var body: some View {
    RoundedRectangle(cornerRadius: target == .noDay ? 11 : 7, style: .continuous).fill(DeskLook.selected).opacity(drag.target == target ? 1 : 0).animation(.easeOut(duration: 0.15), value: drag.target == target)
  }
}

/// The hour a task would get, and its name at the pointer.
private struct DeskPlanSlot: View {
  @ObservedObject var drag: DeskPlanDrag
  let week: DeskWeekShape
  let hourHeight: CGFloat

  var body: some View {
    ZStack(alignment: .topLeading) {
      Color.clear
      if case .hour(let offset, let hour) = drag.target, let column = drag.columns[offset] {
        Text(DeskClock.short(hour)).look(DeskText.style(12, .medium)).foregroundStyle(DeskLook.panel).padding(.horizontal, 7)
          .frame(width: column.width, height: max(15, drag.minutes / 60 * hourHeight - 2), alignment: .topLeading)
          .background(DeskLook.ink, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
          .opacity(0.92)
          .offset(x: column.minX, y: column.minY + (hour - week.hours.lowerBound) * hourHeight)
      }
      if let target = drag.target {
        Text(verbatim: drag.title + words(target)).look(DeskText.style(14, .medium)).foregroundStyle(DeskLook.panel).lineLimit(1).truncationMode(.middle)
          .padding(.horizontal, 12).frame(height: 32).frame(maxWidth: 340, alignment: .leading).fixedSize(horizontal: true, vertical: false)
          .background(DeskLook.ink, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
          .offset(x: drag.place.x + 14, y: drag.place.y + 12)
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private func words(_ target: DeskPlanDrag.Target) -> String {
    func day(_ offset: Int) -> String { week.days.first { $0.offset == offset }?.date.formatted(.dateTime.weekday(.abbreviated)) ?? "" }
    return switch target {
    case .noDay: ", no day yet"
    case .day(let offset): ", \(offset == 0 ? "today" : day(offset)), any time"
    case .hour: ""
    case .behind: ", that day is over"
    }
  }
}

private struct DeskFitStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View { Shape(configuration: configuration) }

  private struct Shape: View {
    let configuration: Configuration
    @State private var isOver = false
    var body: some View {
      configuration.label.look(DeskText.style(13, .medium)).foregroundStyle(isOver ? DeskLook.panel : DeskLook.ink)
        .padding(.horizontal, 11).frame(height: 28)
        .background(isOver ? DeskLook.ink : DeskLook.pressed, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle()).deskHover($isOver).animation(.easeOut(duration: 0.15), value: isOver)
    }
  }
}

extension AppState {
  /// Puts a task on a day, at an hour or at none.
  func deskPlace(_ id: String, on day: Date, hour: Double?) async {
    guard let task = task(id) else { return }
    let due = hour.map { DeskClock.date(on: day, hour: $0) } ?? Calendar.current.startOfDay(for: day)
    guard task.dueDate != due || Snooze.isSnoozed(task.tags) else { return }
    await undoable("\(task.title), \(DeskClock.dayInLine(day))\(hour.map { " at \(DeskClock.full($0))" } ?? "")", [.task(id)]) {
      await adjustTask(id: id) { task in
        task.dueDate = due
        task.tags.removeAll { $0 == Self.somedayTag || Snooze.isTag($0) }
      }
    }
  }
}
