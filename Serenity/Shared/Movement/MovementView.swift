import MetalKit
import SwiftUI

extension MovementLook {
  /// Matches the panel around it in every theme.
  static func panel(_ scheme: ColorScheme) -> MovementLook {
    guard scheme == .dark else { return MovementLook(light: true, middle: SIMD3(0.985, 0.99, 1), edge: SIMD3(0.93, 0.95, 0.97)) }
    return SerenityUI.darkStyle == .trueBlack ? MovementLook() : MovementLook(middle: SIMD3(0.125, 0.145, 0.19), edge: SIMD3(0.082, 0.098, 0.133))
  }

  /// A little brighter, so a small body stands out from the row.
  static func tile(_ scheme: ColorScheme) -> MovementLook {
    var look = panel(scheme)
    if !look.light { look.middle *= 2; look.edge *= 1.7 }
    return look
  }
}

/// What a movement shows. Everything is a value, so SwiftUI drives it.
struct MovementView: View {
  let clip: String
  /// The logged weight; plates follow it.
  var kg: Double?
  var mistake: MovementMistake?
  var levels: [String: Float]?
  var mark: String?
  /// Opening camera, for the week's front and back.
  var yaw: Float?
  /// A plain standing body without gear.
  var bare = false
  var playing = true
  var onMuscle: ((_ group: Int, _ name: String?) -> Void)?

  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var phase

  var body: some View {
    MovementCanvas(options: .init(clip: clip, kg: kg, mistake: mistake, levels: levels, mark: mark, yaw: yaw, bare: bare, playing: playing && phase != .background, still: reduceMotion, look: .panel(scheme)), onMuscle: onMuscle)
      .accessibilityHidden(true)
  }
}

struct MovementOptions: Equatable {
  var clip: String
  var kg: Double?
  var mistake: MovementMistake?
  var levels: [String: Float]?
  var mark: String?
  var yaw: Float?
  var bare: Bool
  var playing: Bool
  var still: Bool
  var look: MovementLook
}

/// The Metal view behind `MovementView`, the same on both platforms.
final class MovementMTKView: MTKView, MTKViewDelegate {
  private let renderer = MovementRenderer()
  private var stage: MovementStage?
  private var options: MovementOptions?
  private var loading: Task<Void, Never>?
  private var last: CFTimeInterval = 0
  var onMuscle: ((Int, String?) -> Void)?

  init() {
    super.init(frame: .zero, device: MovementGPU.shared?.device)
    colorPixelFormat = MovementGPU.color
    depthStencilPixelFormat = MovementGPU.depth
    sampleCount = MovementGPU.samples
    clearDepth = 1
    preferredFramesPerSecond = 60
    autoResizeDrawable = true
    delegate = self
    isPaused = true
    #if os(iOS)
    isOpaque = true
    let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
    pan.delegate = self
    addGestureRecognizer(pan)
    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    #endif
  }

  @available(*, unavailable) required init(coder: NSCoder) { fatalError("not used") }

  func apply(_ new: MovementOptions) {
    let old = options
    options = new
    if old?.clip != new.clip || old?.bare != new.bare { load(new) } else if let stage { update(stage, from: old, to: new) }
    wake()
  }

  private func load(_ new: MovementOptions) {
    loading?.cancel()
    loading = Task { [weak self] in
      let made = await Task.detached(priority: .userInitiated) { () -> MovementStage? in
        do { return MovementStage(try MovementLibrary.shared.load(new.clip), kg: new.kg, bare: new.bare) } catch {
          AppLogger.error("Movement \(new.clip) unreadable: \(error)")
          return nil
        }
      }.value
      guard let self, !Task.isCancelled, let made, let now = options else { return }
      if new.bare { made.padding = 0.95; made.frame = 12; made.turning = false }
      if let yaw = now.yaw { made.setAngle(yaw: yaw, pitch: 0.05) }
      made.onPlateLanded = { MovementHaptics.landed() }
      if now.still { made.still = true; if !now.bare { made.frame = Float(made.clip.frames) * 0.45 } }
      stage = made
      update(made, from: nil, to: now)
      last = 0
      wake()
    }
  }

  private func update(_ stage: MovementStage, from old: MovementOptions?, to new: MovementOptions) {
    stage.look = new.look
    stage.still = new.still
    stage.playing = new.playing && !new.bare
    if old?.kg != new.kg { stage.setWeight(new.kg) }
    if stage.mistake != new.mistake { stage.show(new.mistake) }
    if old?.levels != new.levels, let levels = new.levels { stage.setLevels(levels) }
    if old?.mark != new.mark { stage.setMark(new.mark) }
    stage.redraw()
  }

  private func wake() { isPaused = window == nil }

  #if os(macOS)
  override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); last = 0; stage?.redraw(); wake() }
  #else
  override func didMoveToWindow() { super.didMoveToWindow(); last = 0; stage?.redraw(); wake() }
  #endif

  // MARK: Drawing

  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { stage?.redraw(); wake() }

  func draw(in view: MTKView) {
    guard let stage, let renderer else { isPaused = stage == nil; return }
    let now = CACurrentMediaTime(), dt = last == 0 ? 0 : Float(min(now - last, 1.0 / 12))
    last = now
    guard stage.advance(dt) else {
      // Nothing moves: stop the clock until something changes.
      if dt > 0 { isPaused = true; last = 0 }
      return
    }
    guard drawableSize.width > 0, drawableSize.height > 0, let pass = currentRenderPassDescriptor, let drawable = currentDrawable else { stage.redraw(); return }
    renderer.draw(stage.scene(aspect: Float(drawableSize.width / drawableSize.height)), pass: pass, size: drawableSize) { $0.present(drawable) }
  }

  // MARK: Touch

  private func drag(_ x: CGFloat, _ y: CGFloat) { stage?.drag(Float(x), Float(y)); wake() }

  private func tap(_ point: CGPoint, flipped: Bool) {
    guard let stage, bounds.width > 0, bounds.height > 0, let hit = stage.muscle(at: SIMD2(Float(point.x / bounds.width) * 2 - 1, (Float(point.y / bounds.height) * 2 - 1) * (flipped ? -1 : 1)), aspect: Float(bounds.width / bounds.height)) else {
      if let stage, stage.only > 0 { stage.solo(stage.only); wake() }
      onMuscle?(0, nil)
      return
    }
    if options?.levels == nil, hit.group > 0 || stage.only > 0 { stage.solo(hit.group > 0 ? hit.group : stage.only) }
    onMuscle?(hit.group, hit.name)
    wake()
  }

  #if os(macOS)
  private var moved: CGFloat = 0
  override var acceptsFirstResponder: Bool { false }
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) { moved = 0 }
  override func mouseDragged(with event: NSEvent) { moved += abs(event.deltaX) + abs(event.deltaY); if moved > 3 { drag(event.deltaX, event.deltaY) } }
  override func mouseUp(with event: NSEvent) { if moved <= 3 { tap(convert(event.locationInWindow, from: nil), flipped: false) } }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
  #else
  @objc private func panned(_ pan: UIPanGestureRecognizer) { let d = pan.translation(in: self); pan.setTranslation(.zero, in: self); drag(d.x, d.y) }
  @objc private func tapped(_ tap: UITapGestureRecognizer) { self.tap(tap.location(in: self), flipped: true) }
  #endif
}

#if os(iOS)
extension MovementMTKView: UIGestureRecognizerDelegate {
  /// Sideways turns the body; up and down still scrolls the page.
  override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
    guard let pan = gesture as? UIPanGestureRecognizer else { return true }
    let v = pan.velocity(in: self)
    return abs(v.x) > abs(v.y)
  }
}

private struct MovementCanvas: UIViewRepresentable {
  let options: MovementOptions
  let onMuscle: ((Int, String?) -> Void)?
  func makeUIView(context: Context) -> MovementMTKView { MovementMTKView() }
  func updateUIView(_ view: MovementMTKView, context: Context) { view.onMuscle = onMuscle; view.apply(options) }
}
#else
private struct MovementCanvas: NSViewRepresentable {
  let options: MovementOptions
  let onMuscle: ((Int, String?) -> Void)?
  func makeNSView(context: Context) -> MovementMTKView { MovementMTKView() }
  func updateNSView(_ view: MovementMTKView, context: Context) { view.onMuscle = onMuscle; view.apply(options) }
}
#endif

enum MovementHaptics {
  static func landed() {
    #if os(iOS)
    UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.7)
    #endif
  }
}
