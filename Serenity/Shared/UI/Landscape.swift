import Foundation
import simd

/// Where the landscape stands in its space. Heights follow the screen; the hours, lines and sun keep their size.
struct LandscapeLayout: Equatable {
  /// The height it was drawn for.
  static let drawnHeight = 956.0
  static let margin = 26.0
  static let step = 2.0

  var width: Double
  var height: Double
  /// Where the front hill meets the list.
  var horizon: Double

  var scale: Double { height / Self.drawnHeight }
  var samples: Int { Int((width / Self.step).rounded(.up)) + 1 }

  init(width: Double, height: Double, horizon: Double? = nil) {
    self.width = width
    self.height = height
    self.horizon = horizon ?? 396 * height / Self.drawnHeight
  }

  /// Keeps the midday sun clear of a figure that ends at `textBottom`.
  static func horizon(height: Double, textBottom: Double) -> Double {
    let scale = height / drawnHeight
    return max(396 * scale, textBottom + 152 * scale + 27).rounded()
  }

  /// A place along the hill, 0 at its left end and 1 at its right.
  func x(_ u: Double) -> Double { Self.margin + u * (width - 2 * Self.margin) }
  func u(_ x: Double) -> Double { (x - Self.margin) / (width - 2 * Self.margin) }

  static func u(hour: Double) -> Double { (hour - DayShape.firstHour) / (DayShape.lastHour - DayShape.firstHour) }
  static func hour(u: Double) -> Double { DayShape.firstHour + u * (DayShape.lastHour - DayShape.firstHour) }
}

/// Which surface the hills stand on.
enum LandscapeTheme: Equatable {
  case light, trueBlack, midnight

  init(dark: Bool, style: SerenityDarkStyle = SerenityUI.darkStyle) { self = !dark ? .light : style == .trueBlack ? .trueBlack : .midnight }

  var isDark: Bool { self != .light }
}

/// One picture of the landscape. Everything that can move is a number here.
struct LandscapeState: Equatable {
  /// The hill's heights, one for each two points across.
  var hill: [Double] = []
  /// The hour the light and the sun stand at.
  var hour = 12.0
  /// 0 to 1 while the hills come up.
  var rise = 1.0
  /// 1 while the sun shows the time, 0 where it is only light behind a body.
  var sun = 1.0
  var night = 0.0
  /// How far the hills have sunk for focus.
  var depth = 0.0
  var breath = 0.0
  /// The stretch drawn in the warm colour; nil means up to now.
  var warm: ClosedRange<Double>?
  /// The stretch lit up for an open row.
  var lit: ClosedRange<Double>?
  var litAmount = 0.0
  /// Where the dot stands; nil means under the sun.
  var dot: Double?
  /// Where the light gathers when there is no sun.
  var glow: Double?
  /// The same once the hills have sunk, when a body moves to another place.
  var deepGlow: Double?
  /// Keeps the bars and the dot while the hills are down, as in a workout.
  var showsBarsBelow = false
  /// How far the horizon has come up from its place, in points, to leave a list more room.
  var lift = 0.0
  var dotAmount = 1.0
}

/// The numbers the shader draws from. The layout matches `Scene` in the shader.
struct LandscapeUniforms {
  var size = SIMD2<Float>()
  var pixels: Float = 1
  var base: Float = 0
  var skyTop = SIMD4<Float>(), skyLow = SIMD4<Float>(), warm = SIMD4<Float>()
  var hillTop = (SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>())
  var hillLow = (SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>())
  /// Top and height of each back hill's shading.
  var hillFade = (SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>())
  var frontTop = SIMD4<Float>(), frontLow = SIMD4<Float>(), sunLow = SIMD4<Float>()
  /// x, y, how much of it shows, and the size of its glow.
  var sun = SIMD4<Float>()
  var glow = SIMD4<Float>()
  /// x, y, how much of it shows.
  var dot = SIMD4<Float>()
  /// left, right, the end of the warm stretch and its start.
  var bars = SIMD4<Float>()
  /// left, right and strength of the lit stretch.
  var lit = SIMD4<Float>()
  /// strength of the bars, their rise, where they end above the base, height of the front hill's shading.
  var barLook = SIMD4<Float>()
  var part: Int32 = 0
  var count: Int32 = 0
  var spare = SIMD2<Int32>()
}

/// Turns a state into the shader's numbers.
enum LandscapeLight {
  typealias RGB = SIMD3<Double>

  private static func rgb(_ hex: UInt32) -> RGB { RGB(Double(hex >> 16 & 255), Double(hex >> 8 & 255), Double(hex & 255)) }
  private static func mix(_ a: RGB, _ b: RGB, _ k: Double) -> RGB { a + (b - a) * k }
  private static func out(_ c: RGB) -> SIMD4<Float> { SIMD4(Float(c.x / 255), Float(c.y / 255), Float(c.z / 255), 1) }

  /// The sky's two colours by the hour. The first row is the night before the dawn.
  private static let hours: [(Double, RGB, RGB)] = [
    (4, rgb(0x20222E), rgb(0x4A4654)), (6, rgb(0xB9B7C4), rgb(0xEFCFBD)), (8.5, rgb(0xCFD6DA), rgb(0xF2E3D2)), (12.5, rgb(0xC9D3D6), rgb(0xEEEBE2)),
    (16, rgb(0xD3CFC6), rgb(0xF3DCBA)), (18.7, rgb(0xA99AA6), rgb(0xF0B48C)), (20.3, rgb(0x5B5A70), rgb(0xC48B80)), (23, rgb(0x20222E), rgb(0x4A4654)),
  ]

  static func sky(_ hour: Double) -> (top: RGB, low: RGB) {
    let i = max(0, (hours.lastIndex { $0.0 < hour } ?? 0)), a = hours[min(i, hours.count - 2)], b = hours[min(i, hours.count - 2) + 1]
    let k = min(max((hour - a.0) / (b.0 - a.0), 0), 1)
    return (mix(a.1, b.1, k), mix(a.2, b.2, k))
  }

  private static func shaded(_ state: LandscapeState, _ theme: LandscapeTheme) -> (top: RGB, low: RGB) {
    var (a, b) = sky(state.hour)
    if theme.isDark {
      a = mix(a, theme == .trueBlack ? RGB(6, 7, 10) : RGB(11, 14, 20), 0.8)
      b = mix(b, theme == .trueBlack ? RGB(14, 12, 12) : RGB(18, 18, 24), 0.52)
    }
    return (mix(a, RGB(13, 15, 22), state.night * 0.9), mix(b, RGB(62, 48, 48), state.night * 0.72))
  }

  /// Whether text on the sky has to be dark.
  static func takesDarkText(_ state: LandscapeState, _ theme: LandscapeTheme) -> Bool {
    let c = shaded(state, theme).top
    return c.x * 0.3 + c.y * 0.59 + c.z * 0.11 > 128
  }

  /// The uneven edge every hill shares.
  static func rough(_ x: Double, _ s: Double) -> Double {
    sin(x * 0.011 + s) * 0.5 + sin(x * 0.023 + s * 2.3) * 0.27 + sin(x * 0.051 + s * 3.7) * 0.13 + sin(x * 0.117 + s * 1.9) * 0.055 + sin(x * 0.27 + s * 5.1) * 0.022
  }

  /// height above the horizon, unevenness, nearness, seed
  static let back: [(rise: Double, rough: Double, near: Double, seed: Double)] = [(122, 46, 0.13, 1.2), (92, 38, 0.27, 4.1), (64, 30, 0.47, 7.7)]

  /// The unevenness of the four edges, which only the width changes.
  static func edges(_ layout: LandscapeLayout) -> [SIMD4<Double>] {
    (0..<layout.samples).map { i in
      let x = Double(i) * LandscapeLayout.step
      return SIMD4(rough(x, back[0].seed), rough(x * 1.25, back[1].seed), rough(x * 1.5, back[2].seed), rough(x * 2.2, 2.6))
    }
  }

  static func base(_ state: LandscapeState, _ layout: LandscapeLayout) -> Double { layout.horizon - state.lift + state.depth * 300 * layout.scale }

  static func ridge(_ state: LandscapeState, _ layout: LandscapeLayout, edge: Double, at i: Int) -> Double {
    let height = pow(max(0, i < state.hill.count ? state.hill[i] : 0), 0.86) * 66 * (1 + state.depth * 0.5)
    return base(state, layout) - (34 + (height + edge * 2.6) * state.rise) * layout.scale
  }

  /// The y of all four edges at every sample.
  static func ridges(_ state: LandscapeState, _ layout: LandscapeLayout, edges: [SIMD4<Double>]) -> [SIMD4<Float>] {
    let base = base(state, layout), k = layout.scale, sunk = 1 - state.rise
    return edges.enumerated().map { i, edge in
      SIMD4(
        Float(base + (-back[0].rise - edge.x * back[0].rough + sunk * 26) * k),
        Float(base + (-back[1].rise - edge.y * back[1].rough + sunk * 42) * k),
        Float(base + (-back[2].rise - edge.z * back[2].rough + sunk * 58) * k),
        Float(ridge(state, layout, edge: edge.w, at: i))
      )
    }
  }

  static func uniforms(_ state: LandscapeState, _ layout: LandscapeLayout, _ theme: LandscapeTheme, ridges: [SIMD4<Float>], pixels: Double) -> LandscapeUniforms {
    var u = LandscapeUniforms()
    let base = base(state, layout), k = layout.scale, dark = theme.isDark
    let (a, b) = shaded(state, theme), isNight = dark || state.night > 0.5
    let warm = isNight ? RGB(246, 170, 118) : RGB(255, 214, 170)
    let ink = theme == .trueBlack ? RGB(9, 9, 10) : theme == .midnight ? RGB(16, 19, 26) : mix(RGB(28, 27, 26), RGB(10, 11, 15), state.night)

    u.size = SIMD2(Float(layout.width), Float(layout.height))
    u.pixels = Float(pixels)
    u.base = Float(base)
    u.count = Int32(ridges.count)
    u.skyTop = out(a)
    u.skyLow = out(b)
    u.warm = out(warm)

    var tops: [SIMD4<Float>] = [], lows: [SIMD4<Float>] = [], fades: [SIMD4<Float>] = []
    for hill in back {
      let c = mix(b, mix(ink, a, 0.12), hill.near + (dark ? 0.16 : 0))
      tops.append(out(mix(c, warm, 0.1)))
      lows.append(out(mix(c, b, 0.62)))
      fades.append(SIMD4(Float(base - (hill.rise + hill.rough) * k), Float((hill.rough + 74) * k), 0, 0))
    }
    u.hillTop = (tops[0], tops[1], tops[2])
    u.hillLow = (lows[0], lows[1], lows[2])
    u.hillFade = (fades[0], fades[1], fades[2])
    u.frontTop = out(mix(ink, warm, dark ? 0.16 : 0.1))
    u.frontLow = out(ink)
    u.sunLow = out(isNight ? RGB(244, 165, 113) : RGB(246, 185, 138))

    let place = min(max(LandscapeLayout.u(hour: state.hour), 0), 1), day = min(max((state.hour - 6.5) / 14, 0), 1), s = state.sun
    let sunX = layout.x(place), sunY = base - (96 + sin(day * .pi) * 56 * state.rise - (1 - state.rise) * 60) * k
    let glowDay = state.glow ?? place, glowX = layout.x(glowDay + ((state.deepGlow ?? glowDay) - glowDay) * state.depth), glowY = base - (120 + state.depth * 90) * k
    let x = sunX * s + glowX * (1 - s), y = sunY * s + glowY * (1 - s)
    u.sun = SIMD4(Float(x), Float(y), Float(s), Float((1 + (1 - s) * 0.35) * (1 + state.breath * 0.06) * k))
    let strength = dark ? 0.75 : 1
    u.glow = SIMD4(Float(0.3 * strength), Float(0.42 * strength), Float(0.5 * s * strength), 0)

    let shown = state.showsBarsBelow && state.depth > 0.5 ? 1 : 1 - state.depth
    let dotX = state.dot.map(layout.x) ?? sunX, spot = min(max(dotX / LandscapeLayout.step, 0), Double(ridges.count - 1))
    let left = Int(spot), next = min(left + 1, ridges.count - 1)
    let dotY = ridges.isEmpty ? 0 : ridges[left].w + (ridges[next].w - ridges[left].w) * Float(spot - Double(left))
    u.dot = SIMD4(Float(dotX), dotY, Float(state.rise * shown * state.dotAmount), 0)

    let stretch = state.warm.map { ($0.lowerBound, $0.upperBound) } ?? (-1, place)
    u.bars = SIMD4(Float(LandscapeLayout.margin), Float(layout.width - LandscapeLayout.margin), Float(layout.x(stretch.1)), Float(layout.x(stretch.0)))
    if let lit = state.lit { u.lit = SIMD4(Float(layout.x(lit.lowerBound)), Float(layout.x(lit.upperBound)), Float(state.litAmount), 1) }
    u.barLook = SIMD4(Float(shown), Float(min(1, state.rise * 1.2)), Float(22 * k), Float(120 * k))
    return u
  }
}
