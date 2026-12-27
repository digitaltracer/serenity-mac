import SwiftUI

/// The voice as silk: soft ribbons that rest as one glowing thread and swell with how loud you speak.
/// When you stop they settle, a light passes along, and the thread fades as the things you said take its place.
struct DeskSilk: View {
  @ObservedObject var recorder: VoiceRecorder
  let voice: DeskAddModel.Voice
  @StateObject private var state = SilkState()
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.animation(minimumInterval: reduceMotion ? 0.16 : nil)) { context in
      Canvas { canvas, size in
        let level = voice == .listening ? DeskSilk.loudness(recorder) : 0
        state.advance(to: context.date.timeIntervalSinceReferenceDate, level: level, voice: voice)
        draw(&canvas, size)
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  static func loudness(_ recorder: VoiceRecorder) -> Double { max((recorder.levels.last ?? 0) - 0.04, 0) }

  /// Waves across, speed, start, height, colour.
  private static let ribbons: [(Double, Double, Double, Double, Int)] = [
    (1.05, 0.62, 0, 1, 0), (1.45, -0.85, 1.3, 0.86, 1), (1.8, 1.1, 2.6, 0.7, 2), (1.25, -0.5, 4.1, 0.92, 0), (2.1, 0.95, 5.2, 0.52, 3), (1.6, -1.2, 0.7, 0.62, 1),
  ]
  private static let dark: [UInt32] = [0xF2835A, 0xF7B270, 0xE2627A, 0xFFE2D0]
  private static let light: [UInt32] = [0xDE5C2E, 0xEC9646, 0xCE4A68, 0xF0B08C]

  private func draw(_ canvas: inout GraphicsContext, _ size: CGSize) {
    let isDark = scheme == .dark, colours = isDark ? Self.dark : Self.light
    let middle = size.height - 44, rise = reduceMotion ? 1 : 1 - pow(1 - min(state.age / 0.7, 1), 3)
    let from = (size.width - 60) * (1 - rise) + 26 * rise, to = size.width - 26, width = max(to - from, 1)
    canvas.blendMode = isDark ? .plusLighter : .multiply

    func shade(_ i: Int, _ strength: Double) -> GraphicsContext.Shading {
      let rgb = SerenityLook.RGBA(colours[i]), colour = Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
      let stops = [(0.0, 0.0), (0.16, 0.45), (0.5, 1.0), (0.84, 0.45), (1.0, 0.0)].map { Gradient.Stop(color: colour.opacity(strength * $0.1), location: $0.0) }
      return .linearGradient(Gradient(stops: stops), startPoint: CGPoint(x: from, y: 0), endPoint: CGPoint(x: to, y: 0))
    }

    if voice == .parting {
      let left = 1 - pow(min(state.sinceChange / 0.64, 1), 3)
      var thread = Path()
      thread.move(to: CGPoint(x: from, y: middle))
      thread.addLine(to: CGPoint(x: to, y: middle))
      for (line, strength) in [(7.0, 0.1), (2.5, 0.28), (1, 0.9)] { canvas.stroke(thread, with: shade(0, strength * left), lineWidth: line) }
      return
    }

    let height = 3 + pow(max(state.level, 0), 0.7) * 46, count = max(40, Int(width / 7))
    let lines = Self.ribbons.map { waves, speed, start, tall, _ in
      (0...count).map { i -> CGPoint in
        let u = Double(i) / Double(count), swell = pow(max(0, 1 - pow(2 * u - 1, 2)), 2.1), a = u * .pi * 2 * waves
        let y = sin(a + state.phase * speed + start) * 0.78 + sin(a * 0.55 - state.phase * speed * 0.7 + start * 2) * 0.34
        return CGPoint(x: from + u * width, y: middle + swell * height * tall * y)
      }
    }
    for (i, line) in lines.enumerated() {
      let next = lines[(i + 1) % lines.count], colour = Self.ribbons[i].4
      var sheet = Path()
      sheet.addLines(line + next.reversed())
      sheet.closeSubpath()
      canvas.fill(sheet, with: shade(colour, (isDark ? 0.1 : 0.08) + state.level * 0.09))
      var edge = Path()
      edge.addLines(line)
      let strokes: [(Double, Double)] = isDark ? [(15, 0.028), (8, 0.05), (3.5, 0.11), (1.1, 0.4)] : [(5, 0.07), (1.2, 0.5)]
      for (thick, strength) in strokes { canvas.stroke(edge, with: shade(colour, strength), style: StrokeStyle(lineWidth: thick, lineCap: .round, lineJoin: .round)) }
    }

    if voice == .sorting, !reduceMotion {
      let k = (state.sinceChange / 1.05).truncatingRemainder(dividingBy: 1), strength = pow(max(0, sin(k * .pi)), 0.7)
      let core = SerenityLook.RGBA(colours[isDark ? 3 : 0]), glow = SerenityLook.RGBA(colours[0])
      func colour(_ c: SerenityLook.RGBA, _ alpha: Double) -> Color { Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: alpha) }
      var light = canvas
      light.translateBy(x: from + width * k, y: middle)
      light.scaleBy(x: 1, y: 0.11)
      let gradient = Gradient(stops: [.init(color: colour(core, 0.85 * strength), location: 0), .init(color: colour(glow, 0.3 * strength), location: 0.35), .init(color: colour(glow, 0), location: 1)])
      light.fill(Path(ellipseIn: CGRect(x: -110, y: -110, width: 220, height: 220)), with: .radialGradient(gradient, center: .zero, startRadius: 0, endRadius: 110))
    }
  }
}

/// Moves between frames without asking anything to redraw.
@MainActor
private final class SilkState: ObservableObject {
  private(set) var level = 0.0
  private(set) var phase = 0.0
  private(set) var age = 0.0
  private(set) var sinceChange = 0.0
  private var last: Double?
  private var voice = DeskAddModel.Voice.off

  func advance(to time: Double, level aim: Double, voice: DeskAddModel.Voice) {
    let step = min(max(time - (last ?? time), 0), 0.05)
    last = time
    if voice != self.voice {
      if self.voice == .off { age = 0 }
      self.voice = voice
      sinceChange = 0
    }
    age += step
    sinceChange += step
    level += (aim - level) * (1 - exp(-step * (aim > level ? 13 : 4.5)))
    phase += step * (1.5 + level * 4.2)
  }
}

/// The card's edge glows as strongly as the voice.
struct DeskGlowEdge: View {
  @ObservedObject var recorder: VoiceRecorder

  var body: some View {
    let level = DeskSilk.loudness(recorder)
    RoundedRectangle(cornerRadius: 12, style: .continuous)
      .strokeBorder(DeskLook.accent.opacity(0.26 + level * 0.44), lineWidth: 1)
      .shadow(color: DeskLook.accent.opacity(0.2 + level * 0.4), radius: 12 + level * 18)
      .animation(.linear(duration: 0.1), value: level)
      .allowsHitTesting(false)
  }
}

/// The words as they are heard, each arriving softly.
struct DeskHeard: View {
  @ObservedObject var live: LiveTranscriber
  let heard: String
  let isSorting: Bool
  let isJournal: Bool
  @State private var sweep = false

  var body: some View {
    let words = (live.isRunning ? live.text : heard).split(separator: " ").map(String.init)
    Group {
      if words.isEmpty {
        Text(isSorting ? (isJournal ? "Writing it down" : "Listening back") : isJournal ? "Say what you want to remember" : "Say several things at once").look(DeskText.field).foregroundStyle(DeskLook.dim)
      } else {
        SerenityFlowLayout(spacing: 4) {
          ForEach(Array(words.enumerated()), id: \.offset) { _, word in Word(word: word) }
        }
        .overlay(alignment: .topLeading) {
          if isSorting {
            // The same words in the warm colour, seen only where the light passes.
            SerenityFlowLayout(spacing: 4) {
              ForEach(Array(words.enumerated()), id: \.offset) { _, word in Text(verbatim: word).look(DeskText.field).foregroundStyle(DeskLook.accent) }
            }
            .mask {
              GeometryReader { space in
                LinearGradient(colors: [.clear, .black, .clear], startPoint: .leading, endPoint: .trailing)
                  .frame(width: space.size.width * 0.35)
                  .offset(x: sweep ? space.size.width : -space.size.width * 0.35)
              }
            }
            .onAppear { withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { sweep = true } }
            .onDisappear { sweep = false }
          }
        }
      }
    }
    .frame(minHeight: 22, alignment: .topLeading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(words.isEmpty ? "Listening" : words.joined(separator: " "))
    .accessibilityAddTraits(.updatesFrequently)
  }

  private struct Word: View {
    let word: String
    @State private var isHere = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      Text(verbatim: word).look(DeskText.field)
        .foregroundStyle(isHere ? DeskLook.ink : DeskLook.accent)
        .opacity(isHere || reduceMotion ? 1 : 0)
        .blur(radius: isHere || reduceMotion ? 0 : 7)
        .onAppear { withAnimation(.timingCurve(0.2, 0.7, 0.2, 1, duration: 0.7)) { isHere = true } }
    }
  }
}

struct DeskVoiceControls: View {
  @ObservedObject var recorder: VoiceRecorder
  let isSorting: Bool
  let isJournal: Bool
  let cancel: () -> Void
  let stop: () -> Void

  var body: some View {
    let level = DeskSilk.loudness(recorder), seconds = Int(recorder.elapsed)
    HStack(spacing: 4) {
      Text(isSorting ? (isJournal ? "Writing" : "Sorting") : String(format: "%d:%02d", seconds / 60, seconds % 60))
        .look(DeskText.nav).monospacedDigit().foregroundStyle(DeskLook.mid).padding(.trailing, 6)
      DeskIconButton(icon: .close, label: "Cancel", iconSize: 16, action: cancel)
      if !isSorting {
        Button(action: stop) {
          ZStack {
            Circle().fill(DeskLook.accent.opacity(0.11)).scaleEffect(1 + level * 1.05)
            Circle().fill(DeskLook.accent.opacity(0.2)).scaleEffect(1 + level * 0.5)
            Circle().fill(DeskLook.accent)
            RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(.white).frame(width: 10, height: 10)
          }
          .frame(width: 30, height: 30)
          .animation(.linear(duration: 0.1), value: level)
        }
        .buttonStyle(.plain)
        .padding(.leading, 5)
        .padding(.trailing, 4)
        .accessibilityLabel("Stop and sort")
        .help("Stop, ⌥Space")
      }
    }
  }
}
