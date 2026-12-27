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
    MovementCanvas(options: .init(clip: clip, mistake: mistake, levels: levels, mark: mark, yaw: yaw, bare: bare, playing: playing && phase != .background, still: reduceMotion, look: .panel(scheme), kg: kg), onMuscle: onMuscle)
      .accessibilityHidden(true)
  }
}

/// A movement standing between the back hills and the front one. Lay it over the whole landscape.
struct LandscapeBody: View {
  let stage: LandscapeStage
  let clip: String?
  var kg: Double?
  /// Where it stands by day, and where once the hills have sunk. `foot` counts up from the horizon.
  var spot: MovementSpot
  var deepSpot: MovementSpot?
  var playing = true
  /// Waits at the start of the movement.
  var resting = false
  /// Lets a finger turn the body and pick a muscle.
  var turns = false
  var mistake: MovementMistake?
  /// The muscles of a week, on a plain body that stands still.
  var levels: [String: Float]?
  var yaw: Float?
  var onMuscle: ((_ group: Int, _ name: String?) -> Void)?

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var phase

  var body: some View {
    MovementCanvas(options: .init(clip: levels == nil ? clip ?? "" : MuscleWeek.standing, mistake: mistake, levels: levels, yaw: yaw, bare: levels != nil, playing: playing && phase != .background, still: reduceMotion, look: .dusk, kg: kg, land: .init(stage: stage, spot: spot, deepSpot: deepSpot ?? spot, resting: resting)), onMuscle: onMuscle)
      .allowsHitTesting(turns)
      .accessibilityHidden(true)
  }
}

struct MovementOptions: Equatable {
  struct Land: Equatable {
    let stage: LandscapeStage
    var spot, deepSpot: MovementSpot
    var resting: Bool
    static func == (a: Land, b: Land) -> Bool { a.stage === b.stage && a.spot == b.spot && a.deepSpot == b.deepSpot && a.resting == b.resting }
  }

  var clip: String
  var mistake: MovementMistake?
  var levels: [String: Float]?
  var mark: String?
  var yaw: Float?
  var bare: Bool
  var playing: Bool
  var still: Bool
  var look: MovementLook
  var kg: Double?
  var land: Land?
}

/// The Metal view behind `MovementView`, the same on both platforms.
final class MovementMTKView: MTKView, MTKViewDelegate {
  private let renderer = MovementRenderer()
  private var stage: MovementStage?
  private var options: MovementOptions?
  private var loading: Task<Void, Never>?
  private var last: CFTimeInterval = 0
  /// Colour and depth of the see-through body, which are thrown away after each picture.
  private var scratch: (color: MTLTexture, depth: MTLTexture)?
  private var hillsMoved = false
  /// On its way from one spot to the next, together with the horizon.
  private var glide: (from: MovementSpot, start: CFTimeInterval)?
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
    if let land = new.land, old?.land?.stage !== land.stage { standIn(land.stage) }
    if let from = old?.land?.spot, let to = new.land?.spot, from != to, !new.still, old?.clip.isEmpty == false { glide = (from, CACurrentMediaTime()) }
    if old?.clip != new.clip || old?.bare != new.bare { load(new) } else if let stage { update(stage, from: old, to: new) }
    wake()
  }

  private func standIn(_ land: LandscapeStage) {
    sampleCount = 1
    depthStencilPixelFormat = .invalid
    clearColor = MTLClearColor()
    show(false, over: 0)
    #if os(iOS)
    isOpaque = false
    backgroundColor = .clear
    #else
    layer?.isOpaque = false
    #endif
    land.attach(self)
  }

  /// One exercise gives way to the next by fading.
  private func show(_ on: Bool, over seconds: Double) {
    #if os(iOS)
    UIView.animate(withDuration: seconds, delay: 0, options: [.beginFromCurrentState, on ? .curveEaseOut : .curveEaseInOut]) { self.alpha = on ? 1 : 0 }
    #else
    NSAnimationContext.runAnimationGroup { context in
      context.duration = seconds
      animator().alphaValue = on ? 1 : 0
    }
    #endif
  }

  func landscapeMoved() { hillsMoved = true; wake() }

  private func load(_ new: MovementOptions) {
    loading?.cancel()
    let standing = new.land != nil, fades = standing && stage != nil && !new.still
    if standing, fades || new.clip.isEmpty { show(false, over: new.still ? 0 : 0.2) }
    guard !new.clip.isEmpty else { return stage = nil }
    loading = Task { [weak self] in
      let started = CACurrentMediaTime()
      let made = await Task.detached(priority: .userInitiated) { () -> MovementStage? in
        do { return MovementStage(try MovementLibrary.shared.load(new.clip), kg: new.kg, bare: new.bare, standing: standing) } catch {
          AppLogger.error("Movement \(new.clip) unreadable: \(error)")
          return nil
        }
      }.value
      if fades { try? await Task.sleep(for: .seconds(max(0, 0.2 - (CACurrentMediaTime() - started)))) }
      guard let self, !Task.isCancelled, let made, let now = options else { return }
      if standing { show(true, over: new.still ? 0 : 0.42) }
      if new.bare { if !standing { made.padding = 0.95 }; made.frame = MovementStage.standingFrame; made.turning = false }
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
    stage.resting = new.land?.resting ?? false
    if old?.kg != new.kg { stage.setWeight(new.kg) }
    if stage.mistake != new.mistake { stage.show(new.mistake) }
    if old?.levels != new.levels, let levels = new.levels { stage.setLevels(levels) }
    if old?.mark != new.mark { stage.setMark(new.mark) }
    if let old, old.yaw != new.yaw, let yaw = new.yaw { stage.turn(to: yaw) }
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
    let land = options?.land
    land?.stage.advance(to: now)
    let hills = hillsMoved || land?.stage.isMoving == true || glide != nil
    if let started = glide?.start, now - started > 0.75 { glide = nil }
    hillsMoved = false
    guard stage.advance(dt) || hills else {
      // Nothing moves: stop the clock until something changes.
      if dt > 0 { isPaused = true; last = 0 }
      return
    }
    if let land { return drawStanding(stage, land, renderer) }
    guard drawableSize.width > 0, drawableSize.height > 0, let pass = currentRenderPassDescriptor, let drawable = currentDrawable else { stage.redraw(); return }
    renderer.draw(stage.scene(aspect: Float(drawableSize.width / drawableSize.height)), pass: pass, size: drawableSize) { $0.present(drawable) }
  }

  private func drawStanding(_ stage: MovementStage, _ land: MovementOptions.Land, _ renderer: MovementRenderer) {
    guard drawableSize.width > 0, drawableSize.height > 0, let pass = currentRenderPassDescriptor, let drawable = currentDrawable, let scratch = scratch(for: drawable.texture) else { return stage.redraw() }
    pass.colorAttachments[0].texture = scratch.color
    pass.colorAttachments[0].resolveTexture = drawable.texture
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .multisampleResolve
    pass.depthAttachment.texture = scratch.depth
    pass.depthAttachment.loadAction = .clear
    pass.depthAttachment.storeAction = .dontCare
    pass.depthAttachment.clearDepth = 1
    renderer.draw(stage.scene(in: spot(land), size: bounds.size), pass: pass, size: drawableSize) { $0.present(drawable) }
  }

  private func scratch(for target: MTLTexture) -> (color: MTLTexture, depth: MTLTexture)? {
    if let scratch, scratch.color.width == target.width, scratch.color.height == target.height { return scratch }
    func texture(_ format: MTLPixelFormat) -> MTLTexture? {
      let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: target.width, height: target.height, mipmapped: false)
      d.textureType = .type2DMultisample
      d.sampleCount = MovementGPU.samples
      d.usage = .renderTarget
      #if targetEnvironment(simulator)
      d.storageMode = .private
      #else
      d.storageMode = device?.supportsFamily(.apple2) == true ? .memoryless : .private
      #endif
      return device?.makeTexture(descriptor: d)
    }
    guard let color = texture(MovementGPU.color), let depth = texture(MovementGPU.depth) else { return nil }
    scratch = (color, depth)
    return scratch
  }

  /// The spot now, in this view's points: between day and depth, and standing on the horizon as it moves.
  private func spot(_ land: MovementOptions.Land) -> MovementSpot {
    var day = land.spot
    if let glide { day = glide.from.mixed(land.spot, SerenityLook.Motion.glide(min(max((CACurrentMediaTime() - glide.start) / 0.72, 0), 1))) }
    var spot = day.mixed(land.deepSpot, land.stage.state.depth)
    spot.foot = LandscapeLight.base(land.stage.state, land.stage.layout) - spot.foot
    // What lies on the floor stands on top of the front hill, so its head and hands stay in sight.
    if stage?.isLow == true { spot.foot = min(spot.foot, land.stage.highest(from: spot.x - spot.width / 2, to: spot.x + spot.width / 2) + 2) }
    return spot
  }

  // MARK: Touch

  private func drag(_ x: CGFloat, _ y: CGFloat) { stage?.drag(Float(x), Float(y)); wake() }

  private func tap(_ point: CGPoint, flipped: Bool) {
    let at = SIMD2(Float(point.x / max(bounds.width, 1)) * 2 - 1, (Float(point.y / max(bounds.height, 1)) * 2 - 1) * (flipped ? -1 : 1))
    guard let stage, bounds.width > 0, bounds.height > 0, let hit = options?.land.map({ stage.muscle(at: at, in: spot($0), size: bounds.size) }) ?? stage.muscle(at: at, aspect: Float(bounds.width / bounds.height)) else {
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
