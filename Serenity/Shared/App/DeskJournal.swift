import SwiftUI

/// One month of writing, as plain numbers.
struct JournalMonth: Equatable {
  let start: Date
  /// Words written on each day, the first of the month first.
  let words: [Int]
  let entries: Int
  /// Today's place in it, when it is this month.
  let today: Int?

  init(_ all: [JournalEntryEntity], containing day: Date, now: Date, calendar: Calendar = .current) {
    start = calendar.dateInterval(of: .month, for: day)?.start ?? day
    var words = Array(repeating: 0, count: calendar.range(of: .day, in: .month, for: start)?.count ?? 30), entries = 0
    for entry in all where calendar.isDate(entry.date, equalTo: start, toGranularity: .month) {
      words[calendar.component(.day, from: entry.date) - 1] += max(1, MonthShape.words(in: entry.content))
      entries += 1
    }
    self.words = words
    self.entries = entries
    today = calendar.isDate(now, equalTo: start, toGranularity: .month) ? calendar.component(.day, from: now) - 1 : nil
  }

  var daysWritten: Int { words.filter { $0 > 0 }.count }

  /// How high a day stands, from 0 to 1.
  func height(_ day: Int) -> Double {
    guard words[day] > 0 else { return 0 }
    return max(0.09, (Double(words[day]) / Double(max(30, words.max() ?? 0))).squareRoot())
  }

  /// What is written under a day; nothing stands so close to "Today" that the two would touch.
  func mark(_ day: Int) -> String {
    if day == today { return "Today" }
    return [0, 6, 13, 20, 27].contains(day) && abs(day - (today ?? 99)) > 2 ? "\(day + 1)" : ""
  }

  func date(_ day: Int, calendar: Calendar = .current) -> Date { calendar.date(byAdding: .day, value: day, to: start) ?? start }
}

/// The month by how much you wrote, one place to write, and everything written under it.
struct DeskJournalPage: View {
  private struct Line: Identifiable {
    let entry: JournalEntryEntity
    /// Said once for each day.
    var heading: String?
    var isFirst = false
    var endsDay = false
    var isPinned = false
    var id: DeskModel.Row { .entry(entry.id) }
  }

  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// Months before this one.
  @State private var back = 0
  @State private var day: Date?
  @State private var tag: String?

  private func calm(_ animation: Animation) -> Animation? { SerenityLook.Motion.calm(animation, reduceMotion) }
  private var isWhole: Bool { back == 0 && day == nil && tag == nil && query.isEmpty }
  private var query: String { appState.journalSearchText.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    TimelineView(.everyMinute) { context in page(DeskNow.date(context.date)) }
      .onAppear(perform: arrive)
      .onDisappear {
        let unsaved = desk.unsaved
        desk.add.clear()
        desk.unsaved = unsaved
        appState.journalSearchText = ""
      }
      // Kept with every letter: the next page takes the box over before this one is gone.
      .onReceive(desk.add.$text) { text in if desk.add.isJournal { desk.unsaved = text } }
      .onChange(of: appState.journalComposeRequested) { _, _ in arrive() }
  }

  private func arrive() {
    let add = desk.add
    if !add.isJournal || add.text.isEmpty {
      let unsaved = desk.unsaved
      add.isJournal = true
      add.clear()
      add.text = unsaved
    }
    add.appState = appState
    guard appState.journalComposeRequested else { return }
    appState.journalComposeRequested = false
    Task { desk.focus = .add }
  }

  private func page(_ now: Date) -> some View {
    let month = JournalMonth(appState.journalEntries, containing: Calendar.current.date(byAdding: .month, value: -back, to: now) ?? now, now: now)
    let lines = lines(now, in: month)
    return DeskListPage {
      VStack(alignment: .leading, spacing: 0) {
        DeskHead(figureLine: "You wrote on", figure: "\(month.daysWritten)", unit: month.daysWritten == 1 ? "day" : "days") {
          Text("Journal").accessibilityAddTraits(.isHeader)
        } line: {
          HStack(spacing: 2) {
            Text(verbatim: "\(month.entries == 0 ? "No" : "\(month.entries)") \(month.entries == 1 ? "entry" : "entries") in \(name(month.start, now))").padding(.trailing, 6)
            if let first = appState.journalEntries.map(\.date).min(), !Calendar.current.isDate(first, equalTo: now, toGranularity: .month) {
              DeskIconButton(icon: .back, label: "The month before", size: 24, iconSize: 17) { turn(by: 1) }.disabled(first >= month.start)
              DeskIconButton(icon: .forward, label: "The month after", size: 24, iconSize: 17) { turn(by: -1) }.disabled(back == 0)
              if back > 0 { Button("This month") { turn(by: -back) }.buttonStyle(DeskQuietStyle(look: .faint, height: 24, padding: 7, text: DeskText.detail)) }
            }
          }
        } middle: { EmptyView() }
        DeskJournalBars(month: month, chosen: day, now: now) { chosen in
          (day, tag) = (chosen == day ? nil : chosen, nil)
          appState.journalSearchText = ""
        }
        .padding(.top, 22)
      }
    } list: {
      Group {
        if !appState.journalEntries.isEmpty { filters(now).padding(.horizontal, 4) }
        ForEach(lines) { line in row(line) }
        if lines.isEmpty { nothing }
      }
      .padding(.horizontal, DeskPage.rowEdge)
    }
    .animation(calm(SerenityLook.Motion.ease(0.42)), value: lines.map(\.id))
    .onChange(of: lines.map(\.id), initial: true) { _, ids in
      desk.rows = ids
      if let selected = desk.selected, !ids.contains(selected) { desk.selected = nil }
    }
    .onChange(of: desk.open, initial: true) { _, open in
      // Opened from Find while the page shows something else.
      if let open, !lines.contains(where: { $0.id == open }) { showAll() }
    }
  }

  private func name(_ month: Date, _ now: Date) -> String {
    month.formatted(Calendar.current.isDate(month, equalTo: now, toGranularity: .year) ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
  }

  private func turn(by months: Int) {
    back = max(0, back + months)
    (day, tag) = (nil, nil)
    appState.journalSearchText = ""
  }

  private func showAll() {
    (back, day, tag) = (0, nil, nil)
    appState.journalSearchText = ""
  }

  // MARK: What is listed

  private func lines(_ now: Date, in month: JournalMonth) -> [Line] {
    let calendar = Calendar.current
    let found = JournalPreview.matching(appState.journalEntries, query: query).filter { entry in
      if let day { return calendar.isDate(entry.date, inSameDayAs: day) }
      if let tag { return entry.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame } }
      return back == 0 || calendar.isDate(entry.date, equalTo: month.start, toGranularity: .month)
    }
    .sorted { ($0.date, $0.createdAt) > ($1.date, $1.createdAt) }
    let pinned = isWhole ? found.filter(\.pinned) : []
    var lines = pinned.enumerated().map { i, entry in Line(entry: entry, heading: i == 0 ? "Pinned" : nil, endsDay: i == pinned.count - 1, isPinned: true) }
    let rest = pinned.isEmpty ? found : found.filter { !$0.pinned }
    for (i, entry) in rest.enumerated() {
      let starts = i == 0 || !calendar.isDate(entry.date, inSameDayAs: rest[i - 1].date)
      let ends = i == rest.count - 1 || !calendar.isDate(entry.date, inSameDayAs: rest[i + 1].date)
      lines.append(Line(entry: entry, heading: starts ? DeskWords.journalDay(entry.date, now: now) : nil, endsDay: ends))
    }
    if !lines.isEmpty { lines[0].isFirst = true }
    return lines
  }

  private func row(_ line: Line) -> some View {
    HStack(alignment: .top, spacing: 0) {
      Text(verbatim: line.heading ?? "").look(DeskText.nav).foregroundStyle(DeskLook.mid).lineLimit(1)
        .frame(width: 128, alignment: .leading).padding(.top, 13)
        .accessibilityAddTraits(.isHeader).accessibilityHidden(line.heading == nil)
      DeskJournalRow(entry: line.entry, saysDay: line.isPinned)
    }
    .padding(EdgeInsets(top: line.heading == nil ? 0 : 8, leading: 0, bottom: line.endsDay ? 8 : 0, trailing: 0))
    .overlay(alignment: .top) { if line.heading != nil, !line.isFirst { DeskLook.hairline.frame(height: 1) } }
    .padding(.horizontal, 12)
    .padding(.top, line.isFirst ? 14 : 0)
    .id(line.id)
    .transition(.opacity.combined(with: .offset(y: desk.landed == line.id ? -40 : -8)))
  }

  private var nothing: some View {
    HStack(spacing: 4) {
      if appState.journalEntries.isEmpty {
        Text("What you write shows here.")
      } else {
        Text(back > 0 && day == nil && tag == nil && query.isEmpty ? "Nothing was written that month." : "Nothing matches.")
        Button("Show everything", action: showAll).buttonStyle(DeskQuietStyle(look: .faint, padding: 8))
      }
    }
    .look(DeskText.body).foregroundStyle(DeskLook.mid)
    .padding(EdgeInsets(top: 26, leading: 12, bottom: 26, trailing: 12))
  }

  // MARK: Narrowing it

  private func filters(_ now: Date) -> some View {
    let tags = JournalPreview.tagCounts(appState.journalEntries).map(\.tag)
    // The chosen one stays in sight, however seldom it is used.
    let shown = Array(tags.prefix(7)) + (tag.map { tag in tags.prefix(7).contains(tag) ? [] : [tag] } ?? [])
    return HStack(alignment: .top, spacing: 12) {
      SerenityFlowLayout(spacing: 2) {
        if let day {
          DeskFilter(name: DeskWords.journalDay(day, now: now), isOn: true, closes: true) { self.day = nil }
        }
        ForEach(shown, id: \.self) { name in
          DeskFilter(name: name, isOn: tag == name) {
            (tag, day, back) = (tag == name ? nil : name, nil, 0)
          }
        }
        if tags.count > 7 { more(tags) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      HStack(spacing: 7) {
        SerenityIconView(.find, size: 16).foregroundStyle(DeskLook.dim)
        DeskField(
          id: .journalFind, text: Binding(get: { appState.journalSearchText }, set: { typed in
            appState.journalSearchText = typed
            if !typed.isEmpty { (day, tag, back) = (nil, nil, 0) }
          }),
          focus: $desk.focus, placeholder: "Find in the journal", style: DeskText.detail, lineHeight: 18, maxHeight: 18, key: { key in
            guard key == .down || key == .enter else { return key == .up }
            desk.step(1)
            return true
          }
        )
        .frame(width: 122)
        if !appState.journalSearchText.isEmpty { DeskIconButton(icon: .close, label: "Clear", size: 22, iconSize: 13) { appState.journalSearchText = "" } }
      }
      .frame(height: 26)
    }
    .padding(.top, 8)
  }

  private func more(_ tags: [String]) -> some View {
    let isOpen = desk.menu?.id == "journal-tags"
    return DeskFilter(name: "More", isOn: isOpen) {
      desk.menu = isOpen ? nil : DeskMenu(id: "journal-tags", content: AnyView(ScrollView {
        VStack(spacing: 0) {
          ForEach(JournalPreview.tagCounts(appState.journalEntries), id: \.tag) { item in
            DeskMenuRow(title: item.tag, note: "\(item.count)", isChosen: tag == item.tag) {
              desk.menu = nil
              (tag, day, back) = (tag == item.tag ? nil : item.tag, nil, 0)
            }
          }
        }
      }
      .scrollIndicators(.never)
      .frame(height: min(CGFloat(tags.count) * 30, 300))))
    }
    .anchorPreference(key: DeskMenuKey.self, value: .bounds) { isOpen ? $0 : nil }
  }
}

/// A word that narrows a list, quiet until it is chosen.
struct DeskFilter: View {
  let name: String
  let isOn: Bool
  /// Shows a cross, because a click takes it away.
  var closes = false
  let choose: () -> Void
  @State private var isOver = false

  var body: some View {
    Button(action: choose) {
      HStack(spacing: 5) {
        Text(verbatim: name).look(DeskText.detail)
        if closes { SerenityIconView(.close, size: 12) }
      }
      .lineLimit(1)
      .foregroundStyle(isOn || isOver ? DeskLook.ink : DeskLook.dim)
      .padding(.horizontal, 9).frame(height: 26)
      .background(isOn ? DeskLook.pressed : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .deskHover($isOver)
    .accessibilityLabel(closes ? "\(name), show everything" : name)
    .accessibilityAddTraits(isOn ? .isSelected : [])
  }
}

/// A bar for every day of the month, as high as you wrote. A click shows that day.
private struct DeskJournalBars: View {
  let month: JournalMonth
  let chosen: Date?
  let now: Date
  let choose: (Date) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var hasRisen = false

  var body: some View {
    HStack(spacing: 3) {
      ForEach(month.words.indices, id: \.self) { i in
        let date = month.date(i)
        Bar(
          height: hasRisen || reduceMotion ? month.height(i) : 0, words: month.words[i], mark: month.mark(i), name: DeskWords.journalDay(date, now: now),
          isToday: i == month.today, isOn: chosen.map { Calendar.current.isDate($0, inSameDayAs: date) } ?? false
        ) { choose(date) }
          .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.52).delay(Double(i) * 0.016), reduceMotion), value: hasRisen)
          .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.42), reduceMotion), value: month)
      }
    }
    .onAppear { hasRisen = true }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("The month, by how much you wrote")
  }

  private struct Bar: View {
    let height: Double
    let words: Int
    let mark: String
    let name: String
    let isToday: Bool
    let isOn: Bool
    let choose: () -> Void
    @State private var isOver = false

    var body: some View {
      VStack(spacing: 5) {
        ZStack(alignment: .bottom) {
          if height == 0 { DeskLook.hairline.frame(height: 2) }
          RoundedRectangle(cornerRadius: 5, style: .continuous).fill(ground).frame(height: 56 * height)
        }
        .frame(maxWidth: .infinity, minHeight: 56, maxHeight: 56, alignment: .bottom)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        Text(verbatim: mark).look(DeskText.style(12)).foregroundStyle(isToday ? DeskLook.ink : DeskLook.dim).fixedSize().frame(width: 0, height: 16)
      }
      .contentShape(Rectangle())
      .onTapGesture { if words > 0 { choose() } }
      .deskHover($isOver)
      .accessibilityElement(children: .ignore)
      .accessibilityAddTraits(words > 0 ? .isButton : [])
      .help(words == 0 ? name : "\(name), \(words) \(words == 1 ? "word" : "words")")
      .accessibilityLabel("\(name), \(words == 0 ? "nothing" : "\(words) words")")
      .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var ground: Color { isOn ? DeskLook.ink : isToday ? DeskLook.accent : DeskLook.ink.opacity(isOver ? 0.62 : 0.34) }
  }
}

/// An entry on its page: what you wrote first, when and how under it.
struct DeskJournalRow: View {
  let entry: JournalEntryEntity
  /// Pinned ones stand apart from their day, so they name it.
  let saysDay: Bool
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let row = DeskModel.Row.entry(entry.id)
    DeskRowGround(row: row) { isActive in
      if desk.open == row {
        DeskOpenEntry(entry: entry, isPage: true)
      } else {
        HStack(alignment: .top, spacing: 12) {
          VStack(alignment: .leading, spacing: 0) {
            if let title = DeskWords.title(of: entry) { Text(verbatim: title).look(DeskText.entryTitle).frame(minHeight: 23).padding(.bottom, 1) }
            if !entry.content.isEmpty { Text(words).look(DeskText.entry).lineSpacing(6.5).lineLimit(12).padding(.vertical, 3) }
            SerenityFlowLayout(spacing: 12) {
              Text(verbatim: saysDay ? DeskWords.journalDay(entry.date, now: DeskNow.date(Date())) : DeskClock.full(DeskClock.hour(of: entry.date)))
              if let mood = entry.mood { Text(verbatim: DeskWords.mood(mood)) }
              ForEach(entry.tags, id: \.self) { Text(verbatim: "#\($0)") }
              if focused > 0 { Text(verbatim: "From \(DeskClock.length(focused)) of focus") }
              if !entry.attachments.isEmpty { Text(entry.attachments.count == 1 ? "1 attachment" : "\(entry.attachments.count) attachments") }
            }
            .look(DeskText.detail).foregroundStyle(DeskLook.dim).frame(minHeight: 20).padding(.top, 5)
          }
          .foregroundStyle(DeskLook.ink)
          .frame(maxWidth: DeskText.entryWidth, alignment: .leading)
          Spacer(minLength: 0)
          HStack(spacing: 0) {
            DeskIconButton(icon: .pin, label: entry.pinned ? "Unpin" : "Pin", size: 30) { pin() }
            DeskIconButton(icon: .bin, label: "Delete this entry", size: 30, hint: "Delete") { delete() }
          }
          .opacity(isActive ? 1 : 0)
          .padding(EdgeInsets(top: -4, leading: 0, bottom: -4, trailing: -5))
          .accessibilityHidden(true)
        }
        .padding(EdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 14))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .contextMenu {
          Button("Open", action: open)
          Button(entry.pinned ? "Unpin" : "Pin", action: pin)
          Button("Delete", role: .destructive, action: delete)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: entry.pinned ? "Unpin" : "Pin", pin)
        .accessibilityAction(named: "Delete", delete)
      }
    }
  }

  private var words: AttributedString {
    (try? AttributedString(markdown: entry.content, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(entry.content)
  }

  private var focused: Double { appState.focusMinutes(onJournalEntry: entry.id) }
  private func open() { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion)) { desk.show(.entry(entry.id)) } }
  private func pin() { Task { await appState.deskPin(entry) } }
  private func delete() { Task { await appState.deskDeleteEntry(entry.id) } }
}

extension DeskText {
  static let entry = style(15.5, tracking: -0.004)
  static let entryTitle = style(15.5, .medium, tracking: -0.01)
  static let entryWidth: CGFloat = 556
}

extension DeskWords {
  /// "Friday 25", or "Fri 28 November" outside this month: it stands in a narrow column.
  static func journalDay(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
    let away = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    if away == 0 || away == -1 { return away == 0 ? "Today" : "Yesterday" }
    let number = date.formatted(.dateTime.day())
    if calendar.isDate(date, equalTo: now, toGranularity: .month) { return "\(date.formatted(.dateTime.weekday(.wide))) \(number)" }
    let isThisYear = calendar.isDate(date, equalTo: now, toGranularity: .year), short = date.formatted(.dateTime.weekday(.abbreviated))
    return isThisYear ? "\(short) \(number) \(date.formatted(.dateTime.month(.wide)))" : "\(short) \(number) \(date.formatted(.dateTime.month(.abbreviated).year()))"
  }
}

extension AppState {
  /// Saves exactly what was written; a title comes only when it is asked for.
  func deskWrite(_ words: String, mood: JournalMood?, tags: [String], id: String) async {
    let now = Date()
    do {
      try await createJournalEntry(JournalEntryEntity(id: id, title: nil, content: words, date: now, tags: tags, createdAt: now, updatedAt: now, pinned: false, mood: mood, attachments: [], userId: nil))
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "Your entry could not be saved", message: error.localizedDescription)
    }
  }

  func deskPin(_ entry: JournalEntryEntity) async {
    await undoable(entry.pinned ? "Not pinned any more" : "Pinned to the top", [.entry(entry.id)]) { await toggleJournalPin(id: entry.id) }
  }
}
