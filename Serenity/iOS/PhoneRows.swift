#if os(iOS)
import SwiftUI

typealias PhoneLook = SerenityLook.Phone
typealias PhoneText = SerenityLook.PhoneText

/// The dark pill on a row: Start, Log, Open.
struct PhoneGoStyle: ButtonStyle {
  var quiet = false
  /// Fills a sheet's width at its foot.
  var wide = false
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .look(wide ? PhoneText.row : PhoneText.button)
      .lineLimit(1)
      .foregroundStyle(quiet ? PhoneLook.dim : PhoneLook.onBar)
      .padding(.horizontal, quiet && !wide ? 10 : 15)
      .frame(maxWidth: wide && !quiet ? .infinity : nil, minHeight: wide ? 52 : 36)
      .background(quiet ? Color.clear : PhoneLook.bar, in: Capsule())
      .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
      // The pill is 36 high; the finger gets 44.
      .padding(.vertical, wide ? 0 : 4)
      .contentShape(Rectangle())
  }
}

// MARK: - Tiles

struct PhoneTile: Identifiable, Equatable {
  let id: String
  let number: String
  var unit: String?
  let name: String
}

/// Four numbers in one row. The chosen one says what is shown below.
struct PhoneTiles: View {
  let tiles: [PhoneTile]
  let selected: String
  let choose: (String) -> Void

  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var marker

  var body: some View {
    let columns = typeSize.isAccessibilitySize ? 2 : tiles.count
    VStack(spacing: columns == 2 ? 10 : 0) {
      ForEach(Array(stride(from: 0, to: tiles.count, by: columns)), id: \.self) { first in
        HStack(spacing: 0) {
          ForEach(tiles[first..<min(first + columns, tiles.count)]) { tile in button(tile) }
        }
      }
    }
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.marker, reduceMotion), value: selected)
  }

  private func button(_ tile: PhoneTile) -> some View {
    let isOn = tile.id == selected
    return Button {
      guard !isOn else { return }
      PhoneHaptics.selection()
      choose(tile.id)
    } label: {
      VStack(alignment: .leading, spacing: 4) {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
          Text(verbatim: tile.number).look(PhoneText.tileFigure).monospacedDigit().contentTransition(.numericText())
          if let unit = tile.unit { Text(verbatim: unit).look(PhoneText.tileUnit).opacity(0.62) }
        }
        .foregroundStyle(isOn ? PhoneLook.onBar : PhoneLook.ink)
        Text(tile.name).look(PhoneText.tileName).foregroundStyle(isOn ? PhoneLook.onBar : PhoneLook.dim)
      }
      .lineLimit(1)
      .minimumScaleFactor(0.75)
      .padding(.leading, 14)
      .padding(.trailing, 4)
      .padding(.vertical, typeSize.isAccessibilitySize ? 6 : 0)
      .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
      .background {
        if isOn { RoundedRectangle(cornerRadius: 20, style: .circular).fill(PhoneLook.bar).matchedGeometryEffect(id: "marker", in: marker) }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(tile.name), \(tile.number) \(tile.unit ?? "")")
    .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
  }
}

// MARK: - A row that opens in place

/// The circle on the thread: a ring to tick, or a dot for what only happens.
struct PhoneNode: View {
  enum Kind { case tick, moment }

  let kind: Kind
  let isNow: Bool
  let isDone: Bool
  var onCard = false

  var body: some View {
    let ground = onCard ? PhoneLook.card : PhoneLook.background
    ZStack {
      if kind == .moment {
        Circle().fill(PhoneLook.ink).frame(width: 12, height: 12).overlay(Circle().stroke(ground, lineWidth: 4))
      } else {
        Circle().fill(isDone ? PhoneLook.ink : ground)
        Circle().stroke(isDone ? PhoneLook.ink : isNow ? PhoneLook.sun : PhoneLook.ink.opacity(0.48), lineWidth: isNow && !isDone ? 2 : 1.5)
        PhoneCheck()
          .trim(from: 0, to: isDone ? 1 : 0)
          .stroke(ground, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
          .animation(.easeOut(duration: 0.28).delay(isDone ? 0.1 : 0), value: isDone)
      }
    }
    .frame(width: 19, height: 19)
    .animation(.easeOut(duration: 0.3), value: isDone)
  }
}

private struct PhoneCheck: Shape {
  func path(in rect: CGRect) -> Path {
    // The tick of the prototype's 24-point field, seen in its 19-point circle.
    func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + (x - 2.5) * rect.width / 19, y: rect.minY + (y - 2.5) * rect.height / 19) }
    var path = Path()
    path.move(to: at(7.8, 12.3))
    path.addLine(to: at(10.7, 15.2))
    path.addLine(to: at(16.2, 9.2))
    return path
  }
}

/// The lifted card an open row sits on.
struct PhoneOpenCard: ViewModifier {
  let isOpen: Bool
  @Environment(\.colorScheme) private var scheme

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: 22, style: .circular), dark = scheme == .dark
    content
      .background {
        shape.fill(PhoneLook.card)
          .overlay(shape.stroke(Color.white.opacity(dark ? 0.07 : 0), lineWidth: 1))
          .shadow(color: dark ? .black : Color(red: 0.11, green: 0.086, blue: 0.047).opacity(0.1), radius: dark ? 17 : 14, y: dark ? 16 : 10)
          .opacity(isOpen ? 1 : 0)
      }
      .zIndex(isOpen ? 2 : 0)
  }
}

struct PhoneRow<Detail: View, Actions: View>: View {
  let time: String
  /// A length nobody chose is said more quietly.
  var timeIsGuess = false
  let title: String
  var note: String?
  var isLate = false
  var node = PhoneNode.Kind.tick
  var isNow = false
  var isDone = false
  var isOpen = false
  var isFirst = false
  var isLast = false
  var start: (title: String, run: () -> Void)?
  var tick: (() -> Void)?
  let toggle: () -> Void
  @ViewBuilder let detail: Detail
  @ViewBuilder let actions: Actions

  @Environment(\.dynamicTypeSize) private var typeSize
  @ScaledMetric(relativeTo: .caption) private var timeWidth: CGFloat = 54

  var body: some View {
    let large = typeSize.isAccessibilitySize, inset = large ? 48 : min(timeWidth, 72) + 40
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 0) {
        if !large { timeText.frame(width: min(timeWidth, 72) - 6, alignment: .trailing).padding(.trailing, 6) }
        nodeButton(large ? 48 : 34)
        Button(action: toggle) {
          VStack(alignment: .leading, spacing: 1) {
            if large { timeText }
            Text(title).look(PhoneText.row).foregroundStyle(PhoneLook.ink)
            if let note { Text(note).look(PhoneText.detail).foregroundStyle(isLate ? PhoneLook.late : PhoneLook.dim) }
          }
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.vertical, 7)
          .padding(.horizontal, 6)
          .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([title, note, time].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint(isOpen ? "Closes" : "Opens")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        if let start, !isOpen {
          Button(start.title, action: start.run)
            .buttonStyle(PhoneGoStyle())
            .padding(.trailing, 4)
            .accessibilityLabel("\(start.title) \(title)")
            .transition(.opacity)
        }
      }
      if isOpen {
        VStack(alignment: .leading, spacing: 10) {
          VStack(alignment: .leading, spacing: 10) { detail }.fixedSize(horizontal: false, vertical: true).padding(.leading, inset)
          // Under the name when they fit there, from the card's edge when they don't.
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) { actions }.fixedSize().padding(.leading, inset)
            HStack(spacing: 0) { actions }.fixedSize().padding(.leading, 14)
            SerenityFlowLayout(spacing: 2) { actions }.padding(.leading, inset)
          }
        }
        .padding(.trailing, 10)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.opacity.combined(with: .offset(y: -6)))
      }
    }
    .background(alignment: .topLeading) { thread(large ? 24 : min(timeWidth, 72) + 17) }
    .modifier(PhoneOpenCard(isOpen: isOpen))
  }

  private var timeText: some View {
    Text(verbatim: time)
      .look(PhoneText.time)
      .foregroundStyle(isLate ? PhoneLook.late : PhoneLook.dim)
      .opacity(timeIsGuess && !isLate ? 0.6 : 1)
      .lineLimit(1)
      .minimumScaleFactor(0.7)
  }

  /// The hairline joining the rows, left out where a row is open.
  private func thread(_ x: CGFloat) -> some View {
    GeometryReader { box in
      let height = box.size.height
      Path { path in
        path.move(to: CGPoint(x: x, y: isFirst ? height / 2 : 0))
        path.addLine(to: CGPoint(x: x, y: isLast ? height / 2 : height))
      }
      .stroke(PhoneLook.hairline, lineWidth: 1)
    }
    .opacity(isOpen ? 0 : 1)
  }

  @ViewBuilder
  private func nodeButton(_ width: CGFloat) -> some View {
    let mark = PhoneNode(kind: node, isNow: isNow, isDone: isDone, onCard: isOpen)
    if let tick {
      Button(action: tick) { mark.frame(width: width, height: 60).contentShape(Rectangle().inset(by: -5)) }
        .buttonStyle(.plain)
        .accessibilityLabel("Done: \(title)")
    } else {
      mark.frame(width: width, height: 60).accessibilityHidden(true)
    }
  }
}

struct PhoneStep: View {
  let step: TaskSubtask
  let toggle: () -> Void

  var body: some View {
    Button(action: toggle) {
      HStack(spacing: 10) {
        Circle()
          .fill(step.completed ? PhoneLook.ink : .clear)
          .overlay(Circle().stroke(step.completed ? PhoneLook.ink : PhoneLook.ink.opacity(0.45), lineWidth: 1.4))
          .frame(width: 16, height: 16)
        Text(step.title).look(PhoneText.note).strikethrough(step.completed).foregroundStyle(step.completed ? PhoneLook.dim : PhoneLook.ink)
          .multilineTextAlignment(.leading)
      }
      .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(step.completed ? .isSelected : [])
  }
}

// MARK: - The other three tiles

/// A name, a line, something on the right, and its picture under it.
struct PhoneFaceRow<Trailing: View, Picture: View>: View {
  let title: String
  let note: String
  var noteIsLate = false
  /// Goes to a page of its own.
  var leads = false
  var isLast = false
  let open: () -> Void
  @ViewBuilder let trailing: Trailing
  @ViewBuilder let picture: Picture

  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let lines = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
    VStack(alignment: .leading, spacing: 8) {
      lines {
        Button(action: open) {
          HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
              Text(title).look(PhoneText.row).foregroundStyle(PhoneLook.ink)
              Text(note).look(PhoneText.detail).foregroundStyle(noteIsLate ? PhoneLook.late : PhoneLook.dim)
            }
            if leads { SerenityIconView(.forward, size: 18).foregroundStyle(PhoneLook.dim) }
          }
          .multilineTextAlignment(.leading)
          .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        HStack(spacing: 12) { trailing }
      }
      picture
    }
    .padding(.top, 10)
    .padding(.bottom, 15)
    .padding(.leading, 8)
    .padding(.trailing, 6)
    .overlay(alignment: .bottom) { if !isLast { PhoneLook.hairline.frame(height: 1) } }
  }
}

/// The last seven days, today in the warm colour once it is kept.
struct PhoneWeekBars: View {
  let days: [RoutineSummary.Bar]
  @State private var shown = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(spacing: 5) {
      ForEach(Array(days.enumerated()), id: \.offset) { i, day in
        Capsule()
          .fill(day.mark == .done ? (day.isToday ? PhoneLook.sun : PhoneLook.ink.opacity(day.isBeforeThisWeek ? RoutineSummary.Bar.faint : 1)) : PhoneLook.ink.opacity(day.mark == .skipped ? 0.24 : 0.13))
          .frame(height: 5)
          .scaleEffect(x: shown ? 1 : 0.2)
          .animation(SerenityLook.Motion.calm(.easeOut(duration: 0.35).delay(Double(i) * 0.016), reduceMotion), value: shown)
      }
    }
    .onAppear { shown = true }
    .accessibilityElement()
    .accessibilityLabel("Kept on \(days.filter { $0.mark == .done }.count) of the last \(days.count) days")
  }
}

/// How far a goal is, with a mark where it should be by now.
struct PhoneGoalBar: View {
  let fraction: Double
  let expected: Double?
  @State private var shown = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    GeometryReader { box in
      let width = box.size.width
      ZStack(alignment: .leading) {
        Capsule().fill(PhoneLook.ink.opacity(0.13))
        Capsule().fill(PhoneLook.ink).frame(width: shown ? max(0, min(1, fraction)) * width : 0)
      }
      .overlay(alignment: .leading) {
        if let expected { Rectangle().fill(PhoneLook.sun).frame(width: 1.5, height: 13).offset(x: min(max(expected, 0), 1) * (width - 1.5)) }
      }
    }
    .frame(height: 5)
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.9), reduceMotion), value: shown)
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.9), reduceMotion), value: fraction)
    .onAppear { shown = true }
    .accessibilityHidden(true)
  }
}

// MARK: - The quiet line

/// Something Today points out: what it is, why, and what can be done about it right here.
struct PhoneQuietItem: Identifiable {
  struct Choice: Identifiable {
    let title: String
    let run: () -> Void
    var id: String { title }
  }

  let id: String
  let urgency: PhoneTodayExtras.Urgency
  let title: String
  var reason: String?
  /// The likeliest first.
  let choices: [Choice]
}

struct PhoneQuietLine: View {
  let items: [PhoneQuietItem]
  @Binding var isOpen: Bool
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button { isOpen.toggle() } label: {
        HStack(spacing: 10) {
          Circle().fill(PhoneLook.sun).frame(width: 6, height: 6)
          Text(isOpen && items.count > 1 ? "\(items.count) things to look at" : items.first?.title ?? "")
            .look(PhoneText.note).foregroundStyle(PhoneLook.ink.opacity(0.8))
            .multilineTextAlignment(.leading)
            .lineLimit(isOpen || typeSize.isAccessibilitySize ? nil : 1)
          Spacer(minLength: 0)
          if items.count > 1, !isOpen { Text("\(items.count - 1) more").look(PhoneText.note).foregroundStyle(PhoneLook.dim).fixedSize() }
          SerenityIconView(.down, size: 18).foregroundStyle(PhoneLook.dim).rotationEffect(.degrees(isOpen ? 180 : 0))
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(headline)
      .accessibilityHint(isOpen ? "Closes" : "Shows what to do about it")

      if isOpen {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
            if i > 0 { PhoneLook.hairline.frame(height: 1).padding(.vertical, 8) }
            row(item, showsTitle: items.count > 1)
          }
        }
        .padding(.leading, 30)
        .padding(.trailing, 14)
        .padding(.bottom, 10)
        .transition(.opacity.combined(with: .offset(y: -6)))
      }
    }
    .modifier(PhoneOpenCard(isOpen: isOpen))
  }

  private var headline: String {
    guard let first = items.first else { return "" }
    if items.count == 1 { return first.title }
    return "\(first.title), and \(items.count - 1) more"
  }

  private func row(_ item: PhoneQuietItem, showsTitle: Bool) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      if showsTitle { Text(item.title).look(PhoneText.row).foregroundStyle(PhoneLook.ink) }
      if let reason = item.reason { Text(reason).look(PhoneText.note).foregroundStyle(PhoneLook.dim) }
      SerenityFlowLayout(spacing: 2) {
        ForEach(Array(item.choices.enumerated()), id: \.element.id) { i, choice in
          Button(choice.title, action: choice.run).buttonStyle(PhoneGoStyle(quiet: i > 0))
        }
      }
      .padding(.top, 2)
    }
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

// MARK: - The message at the foot

/// One short message over the tab bar, with Undo when there is something to take back.
struct PhoneMessageBar: View {
  let message: String
  var undo: (() -> Void)?

  var body: some View {
    HStack(spacing: 10) {
      Text(message).look(PhoneText.note).foregroundStyle(PhoneLook.ink).lineLimit(2)
      Spacer(minLength: 0)
      if let undo {
        Button("Undo", action: undo)
          .buttonStyle(.plain)
          .look(SerenityLook.TextStyle(size: 15, weight: .semibold, scalesWith: .subheadline))
          .foregroundStyle(PhoneLook.ink)
          .padding(.horizontal, 12)
          .frame(minHeight: 44)
          .contentShape(Rectangle())
      }
    }
    .padding(.leading, 20)
    .padding(.trailing, 8)
    .frame(maxWidth: .infinity, minHeight: 50)
    .modifier(PhoneMessageGround())
    .onAppear { AccessibilityNotification.Announcement(undo == nil ? message : "\(message). Undo available.").post() }
  }
}

private struct PhoneMessageGround: ViewModifier {
  @Environment(\.colorScheme) private var scheme

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: 25, style: .circular)
    content.background {
      shape.fill(PhoneLook.card)
        .overlay(shape.stroke(Color.white.opacity(scheme == .dark ? 0.07 : 0), lineWidth: 1))
        .shadow(color: .black.opacity(scheme == .dark ? 0.8 : 0.12), radius: 15, y: 10)
    }
  }
}
#endif
