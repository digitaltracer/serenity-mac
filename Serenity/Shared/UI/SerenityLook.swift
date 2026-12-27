import SwiftUI

/// Colours, type and motion of the new design. Screens not rebuilt yet still use `SerenityUI`.
enum SerenityLook {
  struct RGBA: Equatable {
    var red, green, blue, alpha: Double

    init(_ hex: UInt32, _ alpha: Double = 1) {
      red = Double(hex >> 16 & 255) / 255
      green = Double(hex >> 8 & 255) / 255
      blue = Double(hex & 255) / 255
      self.alpha = alpha
    }
  }

  struct Tone: Equatable {
    var light, trueBlack, midnight: RGBA

    init(_ light: RGBA, black: RGBA, midnight: RGBA) {
      self.light = light
      trueBlack = black
      self.midnight = midnight
    }

    func value(dark: Bool, style: SerenityDarkStyle = SerenityUI.darkStyle) -> RGBA {
      dark ? (style == .trueBlack ? trueBlack : midnight) : light
    }

    /// Follows the theme when it is drawn, like the colours in `SerenityUI.Palette`.
    var color: Color {
#if os(macOS)
      Color(nsColor: NSColor(name: nil) { appearance in
        let c = value(dark: [.darkAqua, .vibrantDark].contains(appearance.bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight])))
        return NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
      })
#else
      Color(uiColor: UIColor { traits in
        let c = value(dark: traits.userInterfaceStyle == .dark)
        return UIColor(red: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
      })
#endif
    }
  }

  /// The iPhone's colours.
  enum Phone {
    static let backgroundTone = Tone(RGBA(0xF4F3F0), black: RGBA(0x000000), midnight: RGBA(0x0E1117))
    static let cardTone = Tone(RGBA(0xFFFFFF), black: RGBA(0x171716), midnight: RGBA(0x1B202B))
    static let inkTone = Tone(RGBA(0x191816), black: RGBA(0xF3F1EC), midnight: RGBA(0xE7EAF0))
    static let dimTone = Tone(RGBA(0x726E67), black: RGBA(0x98948C), midnight: RGBA(0xA3ABBA))
    static let hairlineTone = Tone(RGBA(0x191816, 0.14), black: RGBA(0xF3F1EC, 0.15), midnight: RGBA(0xE7EAF0, 0.13))
    /// The one warm colour: now, or next.
    static let sunTone = Tone(RGBA(0xE5763F), black: RGBA(0xF08A52), midnight: RGBA(0xF08A52))
    static let lateTone = Tone(RGBA(0xB8431F), black: RGBA(0xF0925F), midnight: RGBA(0xF0925F))
    static let barTone = Tone(RGBA(0x191816), black: RGBA(0x1E1E1C), midnight: RGBA(0x222836))
    static let onBarTone = Tone(RGBA(0xF6F4EF), black: RGBA(0xF3F1EC), midnight: RGBA(0xE7EAF0))

    static let background = backgroundTone.color
    static let card = cardTone.color
    static let ink = inkTone.color
    static let dim = dimTone.color
    static let hairline = hairlineTone.color
    static let sun = sunTone.color
    static let late = lateTone.color
    static let bar = barTone.color
    static let onBar = onBarTone.color
  }

  /// The Mac's and iPad's colours.
  enum Desk {
    static let windowTone = Tone(RGBA(0xEBEBED), black: RGBA(0x000000), midnight: RGBA(0x0A0C11))
    static let panelTone = Tone(RGBA(0xFFFFFF), black: RGBA(0x0F0F11), midnight: RGBA(0x151922))
    static let raisedTone = Tone(RGBA(0xF4F4F5), black: RGBA(0x18181B), midnight: RGBA(0x1B202B))
    static let pressedTone = Tone(RGBA(0xE9E9EB), black: RGBA(0x27272B), midnight: RGBA(0x282F3E))
    static let inkTone = Tone(RGBA(0x161618), black: RGBA(0xF1F1F3), midnight: RGBA(0xE7EAF0))
    static let midTone = Tone(RGBA(0x5F6067), black: RGBA(0xA2A3AA), midnight: RGBA(0xA3ABBA))
    static let dimTone = Tone(RGBA(0x76777E), black: RGBA(0x7E7F87), midnight: RGBA(0x858E9F))
    static let hairlineTone = Tone(RGBA(0x000000, 0.08), black: RGBA(0xFFFFFF, 0.08), midnight: RGBA(0xFFFFFF, 0.08))
    static let hoverTone = Tone(RGBA(0x000000, 0.04), black: RGBA(0xFFFFFF, 0.04), midnight: RGBA(0xFFFFFF, 0.04))
    static let selectedTone = Tone(RGBA(0x000000, 0.06), black: RGBA(0xFFFFFF, 0.07), midnight: RGBA(0xFFFFFF, 0.07))
    static let accentTone = Tone(RGBA(0xD9592C), black: RGBA(0xF2835A), midnight: RGBA(0xF2835A))
    static let lateTone = Tone(RGBA(0xC0392B), black: RGBA(0xFF8F80), midnight: RGBA(0xFF8F80))

    static let window = windowTone.color
    static let panel = panelTone.color
    static let raised = raisedTone.color
    static let pressed = pressedTone.color
    static let ink = inkTone.color
    static let mid = midTone.color
    static let dim = dimTone.color
    static let hairline = hairlineTone.color
    static let hover = hoverTone.color
    static let selected = selectedTone.color
    static let accent = accentTone.color
    static let late = lateTone.color
  }

  // MARK: Type

  /// Every typeface of the design. Inter (`desk`) and Hanken Grotesk (`deskFigure`) go here once they are bundled.
  enum Face {
    case phone, mono, desk, deskFigure

    func font(size: CGFloat, weight: Font.Weight) -> Font {
      switch self {
      case .phone, .desk, .deskFigure: return .system(size: size, weight: weight)
      case .mono: return .system(size: size, weight: weight, design: .monospaced)
      }
    }
  }

  struct TextStyle: Equatable {
    var face = Face.phone
    var size: CGFloat
    var weight = Font.Weight.regular
    /// Letter spacing as a part of the size, as in the prototype's styles.
    var tracking: CGFloat = 0
    var scalesWith = Font.TextStyle.body
    /// How far Dynamic Type may grow it.
    var growth: CGFloat = 3
  }

  enum PhoneText {
    static let figure = TextStyle(size: 76, weight: .light, tracking: -0.045, scalesWith: .largeTitle, growth: 1.15)
    static let figureUnit = TextStyle(size: 28, tracking: -0.02, scalesWith: .largeTitle, growth: 1.15)
    static let figureLine = TextStyle(size: 17, weight: .medium, tracking: -0.01, growth: 1.5)
    static let date = TextStyle(size: 15, weight: .semibold, scalesWith: .subheadline, growth: 1.5)
    static let hour = TextStyle(face: .mono, size: 11, weight: .medium, scalesWith: .caption2, growth: 1.3)
    static let row = TextStyle(size: 17, weight: .medium, tracking: -0.012)
    static let body = TextStyle(size: 17)
    static let detail = TextStyle(size: 14, scalesWith: .footnote)
    static let note = TextStyle(size: 15, scalesWith: .subheadline)
    static let time = TextStyle(face: .mono, size: 12, tracking: -0.05, scalesWith: .caption, growth: 1.5)
    static let tileFigure = TextStyle(size: 23, tracking: -0.03, scalesWith: .title2, growth: 1.6)
    static let tileUnit = TextStyle(size: 14, scalesWith: .footnote, growth: 1.6)
    static let tileName = TextStyle(size: 13, scalesWith: .footnote, growth: 1.6)
    static let button = TextStyle(size: 15, weight: .medium, scalesWith: .subheadline)
    static let tab = TextStyle(size: 11, weight: .medium, scalesWith: .caption2, growth: 1.3)
  }

  // MARK: Motion

  enum Motion {
    /// `cubic-bezier(.32,.72,0,1)`, the curve almost everything moves on.
    static func ease(_ seconds: Double) -> Animation { .timingCurve(0.32, 0.72, 0, 1, duration: seconds) }

    /// Rows opening, closing and leaving.
    static let row = ease(0.45)
    /// The marker under a tile or a tab.
    static let marker = ease(0.5)
    /// Sheets and the list in and out.
    static let sheet = ease(0.7)
    static let capture = ease(0.55)
    static let swapOut = Animation.easeInOut(duration: 0.13)
    static let swapIn = ease(0.38)

    /// Nil when the system asks for less movement, which makes a change happen at once.
    static func calm(_ animation: Animation, _ reduceMotion: Bool) -> Animation? { reduceMotion ? nil : animation }

    /// The drawn landscape's own curves, from 0 to 1.
    static func settle(_ k: Double) -> Double { 1 - pow(1 - k, 4) }
    static func glide(_ k: Double) -> Double { k < 0.5 ? 8 * pow(k, 4) : 1 - pow(-2 * k + 2, 4) / 2 }
  }
}

private struct LookTextModifier: ViewModifier {
  let style: SerenityLook.TextStyle
  @ScaledMetric private var scaled: CGFloat

  init(_ style: SerenityLook.TextStyle) {
    self.style = style
    _scaled = ScaledMetric(wrappedValue: style.size, relativeTo: style.scalesWith)
  }

  func body(content: Content) -> some View {
    let size = min(scaled, style.size * style.growth)
    content.font(style.face.font(size: size, weight: style.weight)).tracking(style.tracking * size)
  }
}

extension View {
  func look(_ style: SerenityLook.TextStyle) -> some View { modifier(LookTextModifier(style)) }
}
