import SwiftUI

/// A page without rows of its own: it scrolls as one piece and comes in softly.
struct DeskPlainPage<Content: View>: View {
  @ViewBuilder let content: () -> Content
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isIn = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) { content() }
        .padding(EdgeInsets(top: 30, leading: DeskPage.edge, bottom: 60, trailing: DeskPage.edge))
        .deskColumn()
        .opacity(isIn || reduceMotion ? 1 : 0)
        .offset(y: isIn || reduceMotion ? 0 : 8)
    }
    .scrollIndicators(.never)
    .coordinateSpace(.named(DeskPage.space))
    .onAppear { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.36), reduceMotion)) { isIn = true } }
  }
}

/// A quiet heading inside a page.
struct DeskHeading: View {
  let text: String
  var top: CGFloat = 26

  init(_ text: String, top: CGFloat = 26) {
    self.text = text
    self.top = top
  }

  var body: some View {
    Text(verbatim: text).look(DeskText.nav).foregroundStyle(DeskLook.mid).frame(minHeight: 20)
      .padding(EdgeInsets(top: top, leading: 0, bottom: 8, trailing: 0))
      .accessibilityAddTraits(.isHeader)
  }
}

/// Two or three choices side by side, one of them on.
struct DeskSegments<Value: Hashable>: View {
  let choices: [(name: String, value: Value)]
  let selected: Value
  let choose: (Value) -> Void
  @Namespace private var marker
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(spacing: 1) {
      ForEach(choices, id: \.value) { choice in
        let isOn = choice.value == selected
        Button { choose(choice.value) } label: {
          Text(verbatim: choice.name).look(DeskText.detail).lineLimit(1).fixedSize()
            .foregroundStyle(isOn ? DeskLook.ink : DeskLook.mid)
            .padding(.horizontal, 10).frame(height: 26)
            .background { if isOn { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(DeskLook.segment).shadow(color: .black.opacity(0.12), radius: 1.5, y: 1).matchedGeometryEffect(id: "on", in: marker) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
      }
    }
    .padding(2)
    .background(DeskLook.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.32), reduceMotion), value: selected)
  }
}

extension SerenityLook.Desk {
  /// What stands on a control's own ground: white on light, the pressed tone on dark.
  static let segment = SerenityLook.Tone(SerenityLook.RGBA(0xFFFFFF), black: SerenityLook.RGBA(0x38383B), midnight: SerenityLook.RGBA(0x38404F)).color
}

struct DeskSwitch: View {
  let name: String
  let isOn: Bool
  let turn: (Bool) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Button { turn(!isOn) } label: {
      Capsule().fill(isOn ? DeskLook.ink : DeskLook.ink.opacity(0.2))
        .frame(width: 36, height: 22)
        .overlay(alignment: .leading) {
          Circle().fill(isOn ? DeskLook.panel : .white).shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
            .frame(width: 18, height: 18).offset(x: isOn ? 16 : 2)
        }
        .contentShape(Rectangle().inset(by: -6))
    }
    .buttonStyle(.plain)
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.32), reduceMotion), value: isOn)
    .accessibilityRepresentation { Toggle(name, isOn: Binding(get: { isOn }, set: turn)) }
  }
}

/// A word that opens a menu, without the ground of a chip.
struct DeskMenuWord<Menu: View>: View {
  let id: String
  let text: String
  var width: CGFloat = 212
  @ViewBuilder let menu: () -> Menu
  @EnvironmentObject private var desk: DeskModel

  var body: some View {
    let isOpen = desk.menu?.id == id
    Button { desk.menu = isOpen ? nil : DeskMenu(id: id, width: width, content: AnyView(menu())) } label: { Text(verbatim: text) }
      .buttonStyle(DeskQuietStyle(look: .faint, height: 28, padding: 4, text: DeskText.detail))
      .anchorPreference(key: DeskMenuKey.self, value: .bounds) { isOpen ? $0 : nil }
      .accessibilityValue(isOpen ? "Open" : "")
  }
}

/// A field with a thin edge, for one line or a few.
struct DeskRingField: View {
  let id: DeskFieldID
  let placeholder: String
  @Binding var text: String
  var height: CGFloat = 32
  var minLines = 1
  var trailing: CGFloat = 11
  var submit: () -> Void = {}
  @EnvironmentObject private var desk: DeskModel

  var body: some View {
    DeskField(id: id, text: $text, focus: $desk.focus, placeholder: placeholder, style: DeskText.body, lineHeight: 20, minLines: minLines, maxHeight: minLines > 1 ? .infinity : 20, key: { key in
      guard key == .enter, minLines == 1 else { return false }
      submit()
      return true
    })
    .padding(EdgeInsets(top: (height - 20) / 2, leading: 11, bottom: (height - 20) / 2, trailing: trailing))
    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DeskLook.ink.opacity(desk.focus == id ? 0.34 : 0.15), lineWidth: 1).allowsHitTesting(false))
    .contentShape(Rectangle())
    .onTapGesture { desk.focus = id }
  }
}

/// Something older that opens in place under its own line.
struct DeskOlderRow<Content: View>: View {
  let title: String
  let preview: String
  let isOpen: Bool
  let isFirst: Bool
  /// Whether the short line stays while it is open.
  var keepsPreview = false
  let turn: () -> Void
  @ViewBuilder let content: () -> Content
  @State private var isOver = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button(action: turn) {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
          Text(verbatim: title).foregroundStyle(DeskLook.ink).frame(width: 190, alignment: .leading)
          if !isOpen || keepsPreview { Text(verbatim: preview).foregroundStyle(isOver ? DeskLook.mid : DeskLook.dim) }
          Spacer(minLength: 0)
        }
        .look(DeskText.body).lineLimit(1)
        .frame(minHeight: 40)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .deskHover($isOver)
      .accessibilityValue(isOpen ? "Open" : "Closed")
      if isOpen { content().padding(.bottom, 10).transition(.opacity) }
    }
    .overlay(alignment: .top) { if !isFirst { DeskLook.hairline.frame(height: 1) } }
  }
}
