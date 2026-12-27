import SwiftUI

/// Every place on the Mac's new pages that takes typing.
enum DeskFieldID: Hashable {
  case add, find, project, wanted
  case projectName(String), projectAbout(String)
  case title(String), notes(String), step(String), stepName(String), tags(String), comment(String)
  case entry(String), entryTitle(String)
  case journalFind
  /// A field that only its own page knows.
  case own(String)
}

/// Keys a field gives away before it uses them itself.
enum DeskFieldKey: Equatable { case enter, tab, escape, up, down }

/// Text that grows with what is in it. On the Mac it is the system's own text view, so that the words
/// understood can be marked while they are typed.
struct DeskField: View {
  let id: DeskFieldID
  @Binding var text: String
  @Binding var focus: DeskFieldID?
  let placeholder: String
  var style = DeskText.body
  var lineHeight: CGFloat = 20
  var color = DeskLook.ink
  var marks: [NSRange] = []
  var minLines = 1
  var maxHeight: CGFloat = .infinity
  var pastePhotos: (([Data]) -> Void)?
  /// Answers true when the key was used.
  var key: (DeskFieldKey) -> Bool = { _ in false }

  var body: some View {
    ZStack(alignment: .topLeading) {
      if text.isEmpty {
        Text(verbatim: placeholder).look(style).foregroundStyle(DeskLook.dim).lineLimit(1)
          .frame(height: lineHeight)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
      field
    }
  }

#if os(macOS)
  private var field: some View {
    DeskTextEditor(field: self)
      .accessibilityLabel(placeholder)
  }
#else
  @FocusState private var isFocused: Bool

  private var field: some View {
    TextField("", text: $text, axis: .vertical)
      .textFieldStyle(.plain)
      .look(style)
      .foregroundStyle(color)
      .frame(minHeight: lineHeight * CGFloat(minLines), maxHeight: maxHeight, alignment: .topLeading)
      .fixedSize(horizontal: false, vertical: true)
      .focused($isFocused)
      .onChange(of: isFocused) { _, now in
        if now { focus = id } else if focus == id { focus = nil }
      }
      .onChange(of: focus, initial: true) { _, now in isFocused = now == id }
      .onChange(of: text) { old, new in
        // A vertical field takes Return as a new line; hand it over instead.
        guard new.count == old.count + 1, new.filter(\.isNewline).count == old.filter(\.isNewline).count + 1, key(.enter) else { return }
        if text == new { text = old }
      }
      .accessibilityLabel(placeholder)
  }
#endif
}

#if os(macOS)
import AppKit

/// Draws the marks as soft rounded grounds; a new one starts warm and settles.
private final class DeskMarkLayout: NSLayoutManager {
  var marks: [NSRange] = []
  var warmth: CGFloat = 0
  var fresh: Set<NSRange> = []

  override func drawBackground(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
    super.drawBackground(forGlyphRange: glyphs, at: origin)
    guard let container = textContainers.first, let length = textStorage?.length else { return }
    for mark in marks where NSMaxRange(mark) <= length {
      let range = glyphRange(forCharacterRange: mark, actualCharacterRange: nil)
      enumerateEnclosingRects(forGlyphRange: range, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { [self] rect, _ in
        let ground = NSBezierPath(roundedRect: rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: 0, dy: 1.5), xRadius: 4, yRadius: 4)
        NSColor(DeskLook.ink).withAlphaComponent(0.13).setFill()
        ground.fill()
        if warmth > 0, fresh.contains(mark) {
          NSColor(DeskLook.accent).withAlphaComponent(0.5 * warmth).setFill()
          ground.fill()
        }
      }
    }
  }
}

final class DeskTextView: NSTextView {
  var focusChanged: (Bool) -> Void = { _ in }
  var pastePhotos: (([Data]) -> Void)?

  /// Listed so that Paste stays enabled when only a picture was copied.
  override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
    pastePhotos == nil ? super.readablePasteboardTypes : super.readablePasteboardTypes + [.png, .tiff, .fileURL]
  }

  /// Pictures dropped here belong to the card around the field.
  override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string] }

  override func paste(_ sender: Any?) {
    let photos = pastePhotos == nil ? [] : CapturePhotoSource.data(on: .general)
    if photos.isEmpty { pasteAsPlainText(sender) } else { pastePhotos?(photos) }
  }

  /// Whether the page itself asked for the cursor.
  var isWanted: () -> Bool = { true }

  override func becomeFirstResponder() -> Bool {
    // A window that opens gives the cursor to its first field; the page is meant to open at rest.
    let hands: Set<NSEvent.EventType> = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .keyDown]
    guard isWanted() || NSApp.currentEvent.map({ hands.contains($0.type) && $0.window === window }) ?? false else { return false }
    let isAccepted = super.becomeFirstResponder()
    if isAccepted { focusChanged(true) }
    return isAccepted
  }

  override func resignFirstResponder() -> Bool {
    let isAccepted = super.resignFirstResponder()
    if isAccepted { focusChanged(false) }
    return isAccepted
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

/// Lets the page scroll when the field itself has nothing to scroll.
private final class DeskTextScroll: NSScrollView {
  override func scrollWheel(with event: NSEvent) {
    if let text = documentView, text.frame.height > contentView.bounds.height + 1 { super.scrollWheel(with: event) } else { nextResponder?.scrollWheel(with: event) }
  }
}

private struct DeskTextEditor: NSViewRepresentable {
  let field: DeskField

  func makeCoordinator() -> Coordinator { Coordinator(field) }

  func makeNSView(context: Context) -> NSScrollView {
    let storage = NSTextStorage(), layout = DeskMarkLayout(), container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    container.widthTracksTextView = true
    container.lineFragmentPadding = 0
    layout.addTextContainer(container)
    storage.addLayoutManager(layout)

    let view = DeskTextView(frame: .zero, textContainer: container)
    view.delegate = context.coordinator
    view.isRichText = false
    view.importsGraphics = false
    view.allowsUndo = true
    view.drawsBackground = false
    view.textContainerInset = .zero
    view.isVerticallyResizable = true
    view.isHorizontallyResizable = false
    view.autoresizingMask = [.width]
    view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.isContinuousSpellCheckingEnabled = field.id != .find
    view.string = field.text
    view.setAccessibilityLabel(field.placeholder)
    let coordinator = context.coordinator
    view.focusChanged = { [weak coordinator] in coordinator?.focusChanged($0) }
    view.isWanted = { [weak coordinator] in coordinator.map { $0.field.focus == $0.field.id } ?? false }

    let scroll = DeskTextScroll()
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.hasVerticalScroller = false
    scroll.verticalScrollElasticity = .none
    scroll.documentView = view
    coordinator.view = view
    apply(to: view)
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let view = scroll.documentView as? DeskTextView else { return }
    context.coordinator.field = field
    if view.string != field.text, !view.hasMarkedText() {
      view.string = field.text
      view.setSelectedRange(NSRange(location: (field.text as NSString).length, length: 0))
    }
    apply(to: view)
    context.coordinator.mark(field.marks)

    let isFirst = scroll.window?.firstResponder === view
    if field.focus == field.id, !isFirst {
      // Not in a window yet on the first pass.
      DispatchQueue.main.async { [weak view, weak coordinator = context.coordinator] in
        guard let view, let window = view.window, let coordinator, coordinator.field.focus == coordinator.field.id, window.firstResponder !== view else { return }
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
      }
    } else if field.focus == nil, isFirst {
      DispatchQueue.main.async { [weak view, weak coordinator = context.coordinator] in
        guard let view, coordinator?.field.focus == nil, view.window?.firstResponder === view else { return }
        view.window?.makeFirstResponder(nil)
      }
    }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
    guard let view = nsView.documentView as? DeskTextView, let layout = view.layoutManager, let container = view.textContainer else { return nil }
    let width = proposal.width ?? 200
    guard width.isFinite, width > 0 else { return CGSize(width: max(width, 0), height: field.lineHeight) }
    if abs(view.frame.width - width) > 0.5 { view.setFrameSize(NSSize(width: width, height: view.frame.height)) }
    container.size = NSSize(width: width, height: .greatestFiniteMagnitude)
    layout.ensureLayout(for: container)
    let used = max(layout.usedRect(for: container).height, field.lineHeight * CGFloat(field.minLines))
    return CGSize(width: width, height: min(ceil(used), field.maxHeight))
  }

  private func apply(to view: DeskTextView) {
    view.pastePhotos = field.pastePhotos
    let weight: NSFont.Weight = field.style.weight == .medium ? .medium : field.style.weight == .semibold ? .semibold : .regular
    let font = NSFont.systemFont(ofSize: field.style.size, weight: weight)
    let paragraph = NSMutableParagraphStyle()
    paragraph.minimumLineHeight = field.lineHeight
    paragraph.maximumLineHeight = field.lineHeight
    let lift = (field.lineHeight - (font.ascender - font.descender)) / 2
    let look: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(field.color), .paragraphStyle: paragraph, .baselineOffset: lift, .kern: field.style.tracking * field.style.size]
    view.typingAttributes = look
    view.insertionPointColor = NSColor(DeskLook.accent)
    guard let storage = view.textStorage, storage.length > 0, !view.hasMarkedText() else { return }
    let whole = NSRange(location: 0, length: storage.length)
    storage.addAttributes(look, range: whole)
  }

  final class Coordinator: NSObject, NSTextViewDelegate {
    var field: DeskField
    weak var view: DeskTextView?
    private var cooling: Timer?

    init(_ field: DeskField) { self.field = field }
    deinit { cooling?.invalidate() }

    func focusChanged(_ isFocused: Bool) {
      if isFocused {
        if field.focus != field.id { field.focus = field.id }
      } else if field.focus == field.id {
        // The next field may be taking over in this same moment.
        DispatchQueue.main.async { [weak self] in
          guard let self, self.field.focus == self.field.id, self.view?.window?.firstResponder !== self.view else { return }
          self.field.focus = nil
        }
      }
    }

    func textDidChange(_ notification: Notification) {
      guard let view, !view.hasMarkedText() else { return }
      field.text = view.string
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
      switch selector {
      case #selector(NSResponder.insertNewline(_:)):
        return NSEvent.modifierFlags.contains(.shift) ? false : field.key(.enter)
      case #selector(NSResponder.insertTab(_:)): return field.key(.tab)
      case #selector(NSResponder.cancelOperation(_:)): return field.key(.escape)
      case #selector(NSResponder.moveUp(_:)): return field.key(.up)
      case #selector(NSResponder.moveDown(_:)):
        return textView.selectedRange().location >= (textView.string as NSString).length ? field.key(.down) : false
      default: return false
      }
    }

    func mark(_ marks: [NSRange]) {
      guard let view, let layout = view.layoutManager as? DeskMarkLayout, layout.marks != marks else { return }
      let text = view.string as NSString
      func words(_ ranges: [NSRange]) -> Set<Int> { Set(ranges.map(\.location)) }
      let old = words(layout.marks)
      layout.fresh = Set(marks.filter { !old.contains($0.location) && NSMaxRange($0) <= text.length })
      layout.marks = marks
      view.needsDisplay = true
      cooling?.invalidate()
      guard !layout.fresh.isEmpty, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
      layout.warmth = 1
      cooling = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak layout, weak view] timer in
        guard let layout, let view else { return timer.invalidate() }
        layout.warmth = max(layout.warmth - 0.11, 0)
        view.needsDisplay = true
        if layout.warmth == 0 { timer.invalidate() }
      }
    }
  }
}
#endif
