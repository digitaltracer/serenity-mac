#if os(iOS)
import SwiftUI

// Small parts the menu's pages share.

/// A field in a ring of its own, at a size for a finger.
struct PhoneRingField: View {
  let prompt: String
  @Binding var text: String
  var height: CGFloat = 42
  var trailing: CGFloat = 15
  @FocusState private var isTyping: Bool

  var body: some View {
    PhoneField(prompt: prompt, text: $text)
      .focused($isTyping)
      .padding(.leading, 15)
      .padding(.trailing, trailing)
      .frame(minHeight: height)
      .overlay(Capsule().strokeBorder(PhoneLook.ink.opacity(0.16), lineWidth: 1))
      .contentShape(Capsule())
      // All of the ring takes the tap, not only the line of text.
      .onTapGesture { isTyping = true }
  }
}

/// The light pill for the one thing a form does: Log, Copy, Add.
struct PhoneLightStyle: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .look(PhoneText.button)
      .lineLimit(1)
      .foregroundStyle(PhoneLook.background)
      .padding(.horizontal, 17)
      .frame(minHeight: 40)
      .background(PhoneLook.ink, in: Capsule())
      .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.35)
      .padding(.vertical, 2)
      .contentShape(Rectangle())
  }
}

/// A word that does something, without a ground.
struct PhoneQuietStyle: ButtonStyle {
  var isStrong = false
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .look(isStrong ? PhoneText.button : PhoneText.note)
      .lineLimit(1)
      .minimumScaleFactor(0.6)
      .foregroundStyle(isStrong ? PhoneLook.ink : PhoneLook.dim)
      .padding(.horizontal, 12)
      .frame(minHeight: 44)
      .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
      .contentShape(Rectangle())
  }
}

/// A pill that opens a short list. Write it as the label of a `Menu`.
struct PhonePill: View {
  let title: String
  var isPlain = false
  init(_ title: String, isPlain: Bool = false) {
    self.title = title
    self.isPlain = isPlain
  }

  var body: some View {
    Text(title)
      .look(isPlain ? PhoneText.detail : PhoneText.note)
      .lineLimit(1)
      .foregroundStyle(isPlain ? PhoneLook.dim : PhoneLook.ink)
      .padding(.horizontal, isPlain ? 4 : 13)
      .frame(minHeight: 38)
      .background(isPlain ? Color.clear : PhoneLook.ink.opacity(0.07), in: Capsule())
      .padding(.vertical, 3)
      .contentShape(Rectangle())
  }
}

/// One choice out of a short list, on a pill that says what is chosen.
struct PhonePick<Value: Hashable>: View {
  let name: String
  let choices: [(title: String, value: Value)]
  let selected: Value
  var isPlain = false
  let choose: (Value) -> Void

  var body: some View {
    Menu {
      Picker(name, selection: Binding(get: { selected }, set: { choose($0) })) {
        ForEach(choices, id: \.value) { Text($0.title).tag($0.value) }
      }
    } label: {
      PhonePill(choices.first { $0.value == selected }?.title ?? name, isPlain: isPlain)
    }
    .accessibilityLabel(name)
    .accessibilityValue(choices.first { $0.value == selected }?.title ?? "")
  }
}

struct PhoneIconButton: View {
  let icon: SerenityIcon
  let label: String
  var size: CGFloat = 19
  let run: () -> Void

  var body: some View {
    Button(action: run) {
      SerenityIconView(icon, size: size).foregroundStyle(PhoneLook.dim).frame(width: 40, height: 44).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }
}

/// A switch in the one warm colour.
struct PhoneSwitch: View {
  let name: String
  let isOn: Bool
  let set: (Bool) -> Void

  var body: some View {
    Toggle(name, isOn: Binding(get: { isOn }, set: { set($0) })).labelsHidden().tint(PhoneLook.sun).fixedSize()
  }
}

/// A line of a list that opens in place: a heading, a first line of what is in it, and all of it once open.
struct PhoneOlderRow<Content: View>: View {
  let title: String
  let preview: String
  let isOpen: Bool
  var isFirst = false
  let toggle: () -> Void
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button(action: toggle) {
        VStack(alignment: .leading, spacing: 1) {
          Text(title).look(PhoneText.row).foregroundStyle(PhoneLook.ink)
          if !isOpen { Text(preview).look(PhoneText.note).foregroundStyle(PhoneLook.dim).lineLimit(1) }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(isOpen ? .isSelected : [])
      if isOpen { content.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8).transition(.opacity.combined(with: .offset(y: -6))) }
    }
    .overlay(alignment: .top) { if !isFirst { PhoneLook.hairline.frame(height: 1) } }
  }
}

/// A heading on a page, in line with its text.
struct PhonePageHeading: View {
  let title: String
  init(_ title: String) { self.title = title }
  var body: some View { PhoneHeading(title).padding(.horizontal, -8) }
}

/// What a goal has reached, large and light.
struct PhoneGoalFigure: View {
  let report: GoalReport
  var showsUnit = true

  var body: some View {
    let unit = report.goal.config.unit ?? ""
    HStack(alignment: .firstTextBaseline, spacing: report.isMoney ? 2 : 4) {
      if report.isMoney { Text(unit).look(PhoneText.detail).foregroundStyle(PhoneLook.dim) }
      Text(verbatim: GoalReport.number(report.current)).look(SerenityLook.TextStyle(size: 27, weight: .light, tracking: -0.04, scalesWith: .title, growth: 1.6)).monospacedDigit()
        .foregroundStyle(PhoneLook.ink).contentTransition(.numericText())
      if showsUnit, !report.isMoney, !unit.isEmpty { Text(unit).look(PhoneText.detail).foregroundStyle(PhoneLook.dim) }
    }
    .lineLimit(1)
    .fixedSize()
    .accessibilityElement(children: .combine)
  }
}

/// Things beside each other, or under each other once the text is very large.
struct PhoneBeside<Content: View>: View {
  var spacing: CGFloat = 8
  var alignment = VerticalAlignment.center
  @ViewBuilder let content: Content
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing)) : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
    layout { content }
  }
}
#endif
