import SwiftUI

/// A page with one list: its head scrolls away, the add box stays at the top, and a row that opens is brought into sight.
/// Long lists hand over their rows one by one, in a `Group`: a lazy stack inside this one goes blank when a long list turns into a short one.
struct DeskListPage<Head: View, List: View>: View {
  var showsAdd = true
  /// Room at the foot of the list.
  var foot: CGFloat = 60
  @ViewBuilder let head: () -> Head
  @ViewBuilder let list: () -> List

  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var height: CGFloat = 700

  private func calm(_ animation: Animation) -> Animation? { SerenityLook.Motion.calm(animation, reduceMotion) }

  var body: some View {
    ScrollViewReader { scroller in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
          head()
            .padding(EdgeInsets(top: 30, leading: DeskPage.edge, bottom: 0, trailing: DeskPage.edge))
            .id("top")
          Section {
            list()
            Color.clear.frame(height: foot)
          } header: {
            if showsAdd { addBox }
          }
        }
        .deskColumn()
      }
      .scrollIndicators(.never)
      .coordinateSpace(.named(DeskPage.space))
      .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
      .onChange(of: appState.activeFocusBlock?.id) { _, block in
        // The clock is at the top.
        if block != nil { withAnimation(calm(SerenityLook.Motion.ease(0.52))) { scroller.scrollTo("top", anchor: .top) } }
      }
      .onChange(of: desk.reveal, initial: true) { _, row in
        guard let row else { return }
        desk.reveal = nil
        Task { await bring(row, with: scroller) }
      }
    }
  }

  private func bring(_ row: DeskModel.Row, with scroller: ScrollViewProxy) async {
    try? await Task.sleep(for: .milliseconds(reduceMotion ? 20 : 310))
    guard let frame = desk.frames[row] else { return withAnimation(calm(SerenityLook.Motion.ease(0.35))) { scroller.scrollTo(row, anchor: UnitPoint(x: 0.5, y: 0.35)) } }
    let isTall = frame.height > height - 220
    if frame.maxY > height - 70 || frame.minY < 80 {
      withAnimation(calm(SerenityLook.Motion.ease(0.35))) { scroller.scrollTo(row, anchor: isTall || frame.minY < 80 ? UnitPoint(x: 0.5, y: 130 / max(height, 1)) : UnitPoint(x: 0.5, y: 1 - 76 / max(height, 1))) }
    }
  }

  private var addBox: some View {
    DeskAddBox(add: desk.add)
      .padding(EdgeInsets(top: 20, leading: DeskPage.edge, bottom: 8, trailing: DeskPage.edge))
      .background(alignment: .top) {
        VStack(spacing: 0) {
          DeskLook.panel
          LinearGradient(colors: [DeskLook.panel, DeskLook.panel.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 6)
        }
      }
  }
}

/// A line that opens and closes what is under it.
struct DeskFoldRow: View {
  let fold: DeskModel.Fold
  let name: String
  let count: Int
  @EnvironmentObject private var desk: DeskModel

  var body: some View {
    let isOpen = desk.folds.contains(fold)
    Button {
      if isOpen { desk.folds.remove(fold) } else { desk.folds.insert(fold) }
    } label: {
      HStack(spacing: 8) {
        Text(name)
        Text("\(count)").foregroundStyle(DeskLook.dim)
        SerenityIconView(.down, size: 16).rotationEffect(.degrees(isOpen ? 0 : -90))
      }
    }
    .buttonStyle(DeskFoldStyle())
    .padding(.top, 18)
    .accessibilityLabel("\(name), \(count)")
    .accessibilityValue(isOpen ? "Open" : "Closed")
  }
}

/// A heading in a list, with how many there are and how long they take.
struct DeskGroupHead<Side: View>: View {
  let name: String
  let count: Int
  @ViewBuilder let side: () -> Side

  var body: some View {
    HStack(spacing: 8) {
      Text(verbatim: name).foregroundStyle(DeskLook.mid).accessibilityAddTraits(.isHeader)
      Text("\(count)").foregroundStyle(DeskLook.dim)
      Spacer(minLength: 8)
      side().foregroundStyle(DeskLook.dim)
    }
    .look(DeskText.nav)
    .lineLimit(1)
    .frame(minHeight: 20)
    .padding(EdgeInsets(top: 20, leading: 14, bottom: 5, trailing: 14))
  }
}

/// The three dots beside a title.
struct DeskDots: View {
  let id: String
  let label: String
  let rows: [(title: String, run: () -> Void)]
  @EnvironmentObject private var desk: DeskModel

  var body: some View {
    let isOpen = desk.menu?.id == id
    DeskIconButton(icon: .more, label: label, size: 28, iconSize: 17, hint: "More") {
      desk.menu = isOpen ? nil : DeskMenu(id: id, width: 186, content: AnyView(VStack(spacing: 0) {
        ForEach(rows, id: \.title) { row in DeskMenuRow(title: row.title) { desk.menu = nil; row.run() } }
      }))
    }
    .background(isOpen ? DeskLook.selected : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    .anchorPreference(key: DeskMenuKey.self, value: .bounds) { isOpen ? $0 : nil }
  }
}
