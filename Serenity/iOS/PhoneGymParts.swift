#if os(iOS)
import SwiftUI

/// A row of choices that scrolls past the screen's edges.
struct GymChips<Value: Hashable>: View {
  let options: [(name: String, value: Value)]
  let selected: Value?
  let choose: (Value) -> Void

  var body: some View {
    ScrollViewReader { scroll in
      ScrollView(.horizontal) {
        HStack(spacing: 6) {
          ForEach(options, id: \.value) { option in
            let isOn = option.value == selected
            Button {
              PhoneHaptics.selection()
              choose(option.value)
            } label: {
              Text(option.name).look(SerenityLook.TextStyle(size: 15, scalesWith: .subheadline, growth: 1.6))
                .foregroundStyle(isOn ? PhoneLook.background : PhoneLook.ink.opacity(0.72))
                .padding(.horizontal, 15)
                .frame(minHeight: 40)
                .background(isOn ? PhoneLook.ink : PhoneLook.ink.opacity(0.07), in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .id(option.value)
          }
        }
        .padding(.horizontal, 20)
      }
      .scrollIndicators(.hidden)
      .padding(.horizontal, -16)
      .onAppear { if let selected { scroll.scrollTo(selected, anchor: .center) } }
    }
  }
}

/// Minus, a number, plus. Holding repeats.
struct PhoneStepper<Middle: View>: View {
  let less: String
  let more: String
  var height: CGFloat = 48
  var reach: CGFloat = 44
  var fills = false
  let step: (Int) -> Void
  @ViewBuilder let middle: Middle

  var body: some View {
    HStack(spacing: 0) {
      button("−", less, -1)
      middle.frame(maxWidth: fills ? .infinity : nil)
      button("+", more, 1)
    }
    .background(.primary.opacity(0.11), in: Capsule())
  }

  private func button(_ sign: String, _ name: String, _ way: Int) -> some View {
    Button {
      PhoneHaptics.selection()
      step(way)
    } label: {
      Text(verbatim: sign).font(.system(size: 21, weight: .light)).frame(width: reach, height: height).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .buttonRepeatBehavior(.enabled)
    .accessibilityLabel(name)
  }
}

/// A number with its unit, as on the steppers.
struct GymNumber: View {
  let number: String
  let unit: String
  var size: CGFloat = 25
  var width: CGFloat = 86

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 3) {
      Text(verbatim: number).font(.system(size: size, weight: .light)).tracking(-0.03 * size).monospacedDigit().contentTransition(.numericText())
      Text(unit).look(PhoneText.tileUnit).opacity(0.7)
    }
    .lineLimit(1)
    .frame(minWidth: width)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(number) \(unit)")
  }
}

/// A number at the end of a row: "8.4 t".
struct GymRowNumber: View {
  let number: String
  var unit: String?

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 5) {
      Text(verbatim: number).look(SerenityLook.TextStyle(size: 27, weight: .light, tracking: -0.04, scalesWith: .title2, growth: 1.5)).monospacedDigit().foregroundStyle(PhoneLook.ink)
      if let unit { Text(unit).look(PhoneText.detail).foregroundStyle(PhoneLook.dim) }
    }
    .lineLimit(1)
    .fixedSize()
  }
}

/// What the Watch measured beside the average: the zones, and how fast the heart came down.
struct GymHeart: View {
  let numbers: WatchWorkoutNumbers
  /// The rate through the workout, where no hill shows it.
  var showsLine = false

  var body: some View {
    let zones = numbers.zones ?? [], longest = max(1, zones.map(\.seconds).max() ?? 1)
    VStack(alignment: .leading, spacing: 12) {
      if showsLine, let trace = numbers.trace {
        GeometryReader { box in
          Path { path in
            for x in stride(from: 0, through: box.size.width, by: 2) {
              let point = CGPoint(x: x, y: box.size.height * (1 - GymPlan.heart(trace, at: x / box.size.width)))
              x == 0 ? path.move(to: point) : path.addLine(to: point)
            }
          }
          .stroke(PhoneLook.sun, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        }
        .frame(height: 54)
        .accessibilityHidden(true)
      }
      ForEach(Array(zones.enumerated()), id: \.offset) { _, zone in
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .firstTextBaseline) {
            Text(WorkoutFormat.zoneRange(zone).isEmpty ? "Heart rate" : "\(WorkoutFormat.zoneRange(zone)) bpm").look(PhoneText.note).foregroundStyle(PhoneLook.ink)
            Spacer()
            Text(WorkoutFormat.zoneTime(zone.seconds)).look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
          }
          GymBar(share: Double(zone.seconds) / Double(longest))
        }
        .accessibilityElement(children: .combine)
      }
      let facts = [numbers.peakHeartRate.map { "Peak \(Int($0.rounded()))" }, numbers.activeCalories.map { "\(Int($0.rounded())) kcal" }, numbers.recovery.map { "down \($0) bpm a minute after you stopped" }].compactMap { $0 }
      if !facts.isEmpty { Text(facts.joined(separator: ", ")).look(PhoneText.detail).foregroundStyle(PhoneLook.dim).fixedSize(horizontal: false, vertical: true) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// A lift's weeks as one quiet line, the latest in the warm colour.
struct GymSpark: View {
  let values: [Double]

  var body: some View {
    GeometryReader { box in
      let points = places(in: box.size)
      Path { path in path.addLines(points) }.stroke(PhoneLook.ink.opacity(0.45), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
      if let last = points.last { Circle().fill(PhoneLook.sun).frame(width: 6, height: 6).position(last) }
    }
    .frame(width: 98, height: 32)
    .accessibilityHidden(true)
  }

  private func places(in size: CGSize) -> [CGPoint] {
    guard let low = values.min(), let high = values.max() else { return [] }
    return values.enumerated().map { i, value in
      CGPoint(x: 4 + CGFloat(i) * (size.width - 8) / CGFloat(max(values.count - 1, 1)), y: high > low ? 26 - (value - low) / (high - low) * 20 : 16)
    }
  }
}

struct GymBar: View {
  let share: Double

  var body: some View {
    GeometryReader { box in
      Capsule().fill(PhoneLook.ink.opacity(0.13))
      Capsule().fill(PhoneLook.ink).frame(width: max(0, min(1, share)) * box.size.width)
    }
    .frame(height: 5)
    .accessibilityHidden(true)
  }
}

/// Words under the hill, each at its place along it.
struct GymHillLabels: View {
  let layout: LandscapeLayout
  let labels: [(place: Double, text: String)]
  let y: CGFloat

  var body: some View {
    ZStack {
      ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
        Text(verbatim: label.text).look(PhoneText.hour).foregroundStyle(.white.opacity(0.6)).fixedSize()
          .position(x: min(max(layout.x(label.place), 24 + CGFloat(label.text.count) * 3.4), layout.width - 16 - CGFloat(label.text.count) * 3.4), y: y)
      }
    }
    .dynamicTypeSize(...DynamicTypeSize.large)
    .frame(width: layout.width, height: layout.height)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}
#endif
