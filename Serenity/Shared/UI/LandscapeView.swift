import MetalKit
import SwiftUI

/// The landscape's movement. It lives outside SwiftUI's updates, so a moving hill never redraws the list under it.
@MainActor
final class LandscapeStage: ObservableObject {
  /// Changes only when the sky passes between light and dark.
  @Published private(set) var takesDarkText = false

  private(set) var state = LandscapeState()
  private(set) var layout = LandscapeLayout(width: 0, height: 0)
  private(set) var theme = LandscapeTheme.trueBlack
  /// Follows the system's Reduce Motion: every change then happens at once.
  var reduceMotion = false

  enum Part: Hashable {
    case hill, light, sun, depth, rise, glow, lift, dot, pose
  }

  private struct Move {
    let start: CFTimeInterval
    let seconds: Double
    let curve: (Double) -> Double
    let apply: (inout LandscapeState, Double) -> Void
    let done: (() -> Void)?
  }

  private var moves: [Part: Move] = [:]
  private var edges: [SIMD4<Double>] = []
  private let views = NSHashTable<LandscapeMTKView>.weakObjects()
  private let bodies = NSHashTable<MovementMTKView>.weakObjects()

  var isMoving: Bool { !moves.isEmpty }

  // MARK: What a screen asks for

  func place(_ layout: LandscapeLayout, theme: LandscapeTheme) {
    guard layout != self.layout || theme != self.theme else { return }
    if layout.width != self.layout.width { edges = LandscapeLight.edges(layout) }
    self.layout = layout
    self.theme = theme
    changed()
  }

  /// `height` says how high the hill stands at a place along it, 0 to 1.
  func setHill(over seconds: Double = 1.1, _ height: (Double) -> Double) {
    let old = state.hill, new = (0..<layout.samples).map { height(layout.u(Double($0) * LandscapeLayout.step)) }
    guard new != old || moves[.hill] != nil else { return }
    guard old.count == new.count else { return set(.hill) { $0.hill = new } }
    move(.hill, seconds) { state, k in state.hill = zip(old, new).map { $0 + ($1 - $0) * k } }
  }

  func setHill(_ day: DayShape, over seconds: Double = 1.1) {
    setHill(over: seconds) { day.height(at: LandscapeLayout.hour(u: $0)) }
  }

  /// The hour under a finger, or a jump. Stops the sun if it was gliding.
  func setHour(_ hour: Double) {
    set(.sun) { state in
      state.hour = hour
      state.rise = 1
    }
  }

  /// The time now, once a minute: one picture. A sun already on its way is left alone.
  func tick(_ hour: Double) {
    if moves[.sun] == nil { setHour(hour) }
  }

  /// The sun gliding to an hour, as it does back to now after a drag.
  func glide(toHour hour: Double, over seconds: Double = 1, each: ((Double) -> Void)? = nil, done: (() -> Void)? = nil) {
    let from = state.hour
    move(.sun, seconds, SerenityLook.Motion.glide, done: done) { state, k in
      state.hour = from + (hour - from) * k
      each?(state.hour)
    }
  }

  /// Lights a stretch of the hill for the row that is open; nil lets it fade.
  func light(_ stretch: ClosedRange<Double>?) {
    let from = state.litAmount
    if let stretch {
      state.lit = stretch
      move(.light, 0.26) { $0.litAmount = max(from, $1) }
    } else if state.lit != nil {
      move(.light, 0.26, done: { [weak self] in self?.set(.light) { $0.lit = nil } }) { $0.litAmount = from * (1 - $1) }
    }
  }

  /// The hills come up and the sun crosses to now.
  func open(atHour hour: Double) {
    guard !reduceMotion else { return setHour(hour) }
    let dawn = DayShape.firstHour + 0.3
    move(.sun, 1.9, SerenityLook.Motion.glide) { state, k in
      state.rise = k
      state.hour = dawn + (hour - dawn) * k
    }
  }

  /// Night falls and the hills sink for focus, or come back.
  func focus(_ on: Bool) {
    let depth = state.depth, night = state.night, to = on ? 1.0 : 0
    move(.depth, on ? 1.1 : 0.9, SerenityLook.Motion.glide) { state, k in
      state.depth = depth + (to - depth) * k
      state.night = night + (to - night) * k
    }
  }

  /// The horizon and the light behind a body going to another place.
  func settle(lift: Double, glow: Double, over seconds: Double = 0.72) {
    let from = state.lift, light = state.glow ?? glow
    guard from != lift || light != glow || state.glow == nil else { return }
    move(.lift, seconds, SerenityLook.Motion.glide) { state, k in
      state.lift = from + (lift - from) * k
      state.glow = light + (glow - light) * k
    }
  }

  /// The dot going to a place along the hill, with the warm stretch behind it; nil hides it.
  func point(_ place: Double?, warm: ClosedRange<Double>?, over seconds: Double = 0.42) {
    let from = state.dot, amount = state.dotAmount
    move(.dot, seconds) { state, k in
      state.warm = warm ?? -1 ... -1
      state.dotAmount = amount + ((place == nil ? 0 : 1) - amount) * k
      if let place { state.dot = amount < 0.05 ? place : (from ?? place) + (place - (from ?? place)) * k }
    }
  }

  /// What a screen makes of the landscape: whether the sun stands in it, and where the dot and the warm stretch are.
  struct Pose: Equatable {
    var sun = 1.0
    /// Nil follows the sun.
    var dot: Double?
    var warm: ClosedRange<Double>?

    static let time = Pose()
    static func place(_ u: Double, warm: ClosedRange<Double>) -> Pose { Pose(sun: 0, dot: u, warm: warm) }
  }

  func turn(_ pose: Pose, over seconds: Double = 0.8) {
    let sun = state.sun, under = LandscapeLayout.u(hour: state.hour), from = state.dot ?? under, to = pose.dot ?? under
    state.warm = pose.warm
    state.glow = 0.75
    if state.depth > 0 { focus(false) }
    move(.pose, seconds, SerenityLook.Motion.glide, done: { [weak self] in self?.state.dot = pose.dot }) { state, k in
      state.sun = sun + (pose.sun - sun) * k
      state.dot = from + (to - from) * k
    }
  }

  func breathe(_ amount: Double) {
    guard !reduceMotion else { return }
    set(.glow) { $0.breath = amount }
  }

  /// Any other change, at once.
  func change(_ edit: (inout LandscapeState) -> Void) {
    edit(&state)
    changed()
  }

  // MARK: Movement

  private func set(_ part: Part, _ edit: (inout LandscapeState) -> Void) {
    moves[part] = nil
    let before = state
    edit(&state)
    if state != before { changed() }
  }

  private func move(_ part: Part, _ seconds: Double, _ curve: @escaping (Double) -> Double = SerenityLook.Motion.settle, done: (() -> Void)? = nil, _ apply: @escaping (inout LandscapeState, Double) -> Void) {
    if part == .sun, state.rise < 1 { state.rise = 1 }
    guard !reduceMotion else {
      moves[part] = nil
      apply(&state, 1)
      changed()
      done?()
      return
    }
    moves[part] = Move(start: CACurrentMediaTime(), seconds: seconds, curve: curve, apply: apply, done: done)
    apply(&state, 0)
    changed()
  }

  /// Brings every movement to `now`. The back and the front both ask, and get the same picture.
  func advance(to now: CFTimeInterval) {
    guard !moves.isEmpty else { return }
    var finished: [Move] = []
    for (part, move) in moves {
      let k = min(max((now - move.start) / move.seconds, 0), 1)
      move.apply(&state, move.curve(k))
      if k >= 1 {
        moves[part] = nil
        finished.append(move)
      }
    }
    finished.forEach { $0.done?() }
    followText()
  }

  private func changed() {
    followText()
    views.allObjects.forEach { $0.wake() }
    bodies.allObjects.forEach { $0.landscapeMoved() }
  }

  private func followText() {
    let dark = LandscapeLight.takesDarkText(state, theme)
    if dark != takesDarkText { takesDarkText = dark }
  }

  /// The top of the front hill between two places across.
  func highest(from left: Double, to right: Double) -> Double {
    let last = edges.count - 1
    guard last > 0 else { return LandscapeLight.base(state, layout) }
    let a = min(max(Int(left / LandscapeLayout.step), 0), last), b = min(max(Int(right / LandscapeLayout.step), a), last)
    return stride(from: a, through: b, by: 2).map { LandscapeLight.ridge(state, layout, edge: edges[$0].w, at: $0) }.min() ?? LandscapeLight.base(state, layout)
  }

  // MARK: Drawing

  fileprivate func attach(_ view: LandscapeMTKView) { views.add(view) }
  /// A body standing in the landscape, which moves with its hills.
  func attach(_ body: MovementMTKView) { bodies.add(body) }

  fileprivate func picture(pixels: Double) -> (LandscapeUniforms, [SIMD4<Float>])? {
    guard layout.width > 0, layout.height > 0, !edges.isEmpty else { return nil }
    let ridges = LandscapeLight.ridges(state, layout, edges: edges)
    return (LandscapeLight.uniforms(state, layout, theme, ridges: ridges, pixels: pixels), ridges)
  }
}

/// The landscape, or only what stands behind or before a body.
struct LandscapeView: View {
  let stage: LandscapeStage
  var part = LandscapeGPU.Part.whole

  var body: some View {
    LandscapeCanvas(stage: stage, part: part)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}

final class LandscapeMTKView: MTKView, MTKViewDelegate {
  private let part: LandscapeGPU.Part
  private weak var stage: LandscapeStage?

  init(stage: LandscapeStage, part: LandscapeGPU.Part) {
    self.stage = stage
    self.part = part
    super.init(frame: .zero, device: LandscapeGPU.shared?.device)
    colorPixelFormat = LandscapeGPU.color
    framebufferOnly = true
    preferredFramesPerSecond = 60
    isPaused = true
    delegate = self
#if os(iOS)
    isOpaque = part != .front
    backgroundColor = .clear
#else
    layer?.isOpaque = part != .front
    colorspace = CGColorSpace(name: CGColorSpace.sRGB)
#endif
    stage.attach(self)
  }

  @available(*, unavailable) required init(coder: NSCoder) { fatalError("not used") }

  func wake() { isPaused = window == nil }

#if os(macOS)
  override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); wake() }
#else
  override func didMoveToWindow() { super.didMoveToWindow(); wake() }
#endif

  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { wake() }

  func draw(in view: MTKView) {
    guard let stage else { return isPaused = true }
    stage.advance(to: CACurrentMediaTime())
    guard drawableSize.width > 0, bounds.width > 0, let (uniforms, ridges) = stage.picture(pixels: drawableSize.width / bounds.width) else { return isPaused = true }
    // Without a picture to draw into, keep the clock and try again on the next one.
    guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable else { return }
    LandscapeGPU.shared?.draw(uniforms, ridges: ridges, part: part, pass: pass) { $0.present(drawable) }
    if !stage.isMoving { isPaused = true }
  }
}

#if os(iOS)
private struct LandscapeCanvas: UIViewRepresentable {
  let stage: LandscapeStage
  let part: LandscapeGPU.Part
  func makeUIView(context: Context) -> LandscapeMTKView { LandscapeMTKView(stage: stage, part: part) }
  func updateUIView(_ view: LandscapeMTKView, context: Context) {}
}
#else
private struct LandscapeCanvas: NSViewRepresentable {
  let stage: LandscapeStage
  let part: LandscapeGPU.Part
  func makeNSView(context: Context) -> LandscapeMTKView { LandscapeMTKView(stage: stage, part: part) }
  func updateNSView(_ view: LandscapeMTKView, context: Context) {}
}
#endif

/// The hours written along the foot of the hill.
struct LandscapeHours: View {
  let layout: LandscapeLayout
  var hours = Array(stride(from: 8, through: 22, by: 2))

  var body: some View {
    ZStack {
      ForEach(hours, id: \.self) { hour in
        Text(verbatim: "\(hour % 12 == 0 ? 12 : hour % 12)")
          .look(SerenityLook.PhoneText.hour)
          .foregroundStyle(.white.opacity(0.6))
          .position(x: layout.x(LandscapeLayout.u(hour: Double(hour))), y: layout.horizon - 17)
      }
    }
    .frame(width: layout.width, height: layout.height)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// The one large figure of a screen: numbers with their units set small beside them.
struct LandscapeFigure: View {
  struct Piece: Equatable {
    var number: String
    var unit: String?
  }

  let pieces: [Piece]

  init(_ pieces: [Piece]) { self.pieces = pieces }

  init(minutes: Double) { self.init(Self.pieces(minutes: minutes)) }

  static func pieces(minutes: Double) -> [Piece] {
    let all = max(0, Int(minutes.rounded())), hours = all / 60, rest = all % 60
    return (hours > 0 ? [Piece(number: "\(hours)", unit: "h")] : []) + (rest > 0 || hours == 0 ? [Piece(number: "\(rest)", unit: "min")] : [])
  }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 0) {
      ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in
        Text(verbatim: piece.number).look(SerenityLook.PhoneText.figure).monospacedDigit()
        if let unit = piece.unit {
          Text(verbatim: unit).look(SerenityLook.PhoneText.figureUnit).padding(.leading, 5).padding(.trailing, 10)
        }
      }
    }
    .lineLimit(1)
    .padding(.leading, -5)
    .accessibilityElement(children: .combine)
  }
}
