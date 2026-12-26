import Charts
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Drawings

/// Decoded drawing frames, kept so scrolling lists don't decode twice.
@MainActor
final class ExerciseDrawingCache {
  static let shared = ExerciseDrawingCache()
  private var images: [String: Image] = [:]

  func image(id: String, position: Int) -> Image? {
    let key = "\(id)-\(position)"
    if let cached = images[key] { return cached }
    guard let data = ExerciseLibrary.shared.drawingData(id: id, position: position) else { return nil }
    #if canImport(UIKit)
    guard let platform = UIImage(data: data) else { return nil }
    let image = Image(uiImage: platform)
    #else
    guard let platform = NSImage(data: data) else { return nil }
    let image = Image(nsImage: platform)
    #endif
    images[key] = image
    return image
  }
}

/// The exercise in 3D: a still in small tiles, moving in large ones. Without a movement it falls back to the
/// Everkinetic line drawing with a muscle map, then the map alone, then a quiet dashed tile.
struct ExerciseDrawingView: View {
  let libraryId: String?
  var size: CGFloat = 44
  var height: CGFloat?
  var animated = false
  var cornerRadius: CGFloat = 12
  var emptySymbol = "camera"
  /// Width over height of the still, for tiles that aren't square.
  var stillAspect: CGFloat = 1

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var showEnd = false

  var body: some View {
    let entry = ExerciseLibrary.shared.exercise(id: libraryId)
    let frames = libraryId.flatMap { id -> (Image, Image)? in
      guard let start = ExerciseDrawingCache.shared.image(id: id, position: 1),
            let end = ExerciseDrawingCache.shared.image(id: id, position: 2) else { return nil }
      return (start, end)
    }
    let highlight = entry.map(MuscleHighlight.init)
    let side = min(size, height ?? size)
    let large = side >= 120
    let showsMap = highlight?.isEmpty == false && (frames == nil || large)
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    let movement = MovementLibrary.shared.entry(libraryId: libraryId)
    Group {
      if let movement, large {
        MovementView(clip: movement.id, playing: animated)
          .clipShape(shape)
      } else if let movement {
        MovementStillView(clip: movement.id, side: side, aspect: stillAspect) { SerenityPalette.innerCardBackground }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .clipShape(shape)
      } else if frames != nil || showsMap {
        HStack(spacing: 0) {
          if let frames {
            ZStack {
              drawing(frames.0).opacity(showEnd ? 0 : 1)
              drawing(frames.1).opacity(showEnd ? 1 : 0)
            }
            .padding(side * 0.1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
          if showsMap, let highlight {
            MuscleMapView(highlight: highlight, sides: large ? MuscleMap.Side.allCases : [MuscleMap.shared.bestSide(primary: highlight.primary)])
              .padding(large ? side * 0.08 : side * 0.1)
              .frame(maxWidth: frames == nil ? .infinity : nil, maxHeight: .infinity)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SerenityPalette.innerCardBackground, in: shape)
        .clipShape(shape)
        .onAppear(perform: startLoop)
        .onChange(of: animated) { _, _ in startLoop() }
      } else {
        Image(systemName: emptySymbol)
          .font(.system(size: side * 0.38))
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .overlay(shape.strokeBorder(SerenityPalette.border, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
      }
    }
    .frame(width: height == nil ? size : nil, height: height ?? size)
    .frame(maxWidth: height == nil ? nil : .infinity)
    .accessibilityHidden(true)
  }

  private func drawing(_ image: Image) -> some View {
    image
      .renderingMode(.template)
      .resizable()
      .interpolation(.high)
      .scaledToFit()
      .foregroundStyle(SerenityPalette.textPrimary)
  }

  private func startLoop() {
    guard animated, !reduceMotion else {
      showEnd = false
      return
    }
    showEnd = false
    withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
      showEnd = true
    }
  }
}

// MARK: - Muscle map

/// Which outline regions an exercise works, from its muscle tags.
struct MuscleHighlight: Equatable {
  var primary: Set<String>
  var secondary: Set<String>

  init(_ exercise: LibraryExercise) {
    primary = Set(exercise.muscles.flatMap(MuscleMap.regions(for:)))
    secondary = Set(exercise.secondary.flatMap(MuscleMap.regions(for:))).subtracting(primary)
  }

  init() {
    primary = []
    secondary = []
  }

  var isEmpty: Bool { primary.isEmpty && secondary.isEmpty }
}

enum MuscleColors {
  static let primary = Color(red: 0.90, green: 0.28, blue: 0.24)
  static let secondary = primary.opacity(0.45)
  static let body = SerenityPalette.textPrimary.opacity(0.16)
}

/// Front and back body outlines with the worked muscles in red: bright for primary, dim for supporting.
struct MuscleMapView: View {
  let highlight: MuscleHighlight
  var sides: [MuscleMap.Side] = MuscleMap.Side.allCases
  /// Colour strength by region, 0 to 1; replaces the highlight.
  var levels: [String: Double]?

  private static let gap = 10.0

  var body: some View {
    let width = 100 * Double(sides.count) + Self.gap * Double(sides.count - 1)
    Canvas { context, size in
      let scale = min(size.width / width, size.height / 200)
      let origin = CGPoint(x: (size.width - width * scale) / 2, y: (size.height - 200 * scale) / 2)
      for (index, side) in sides.enumerated() {
        let dx = Double(index) * (100 + Self.gap)
        for shape in MuscleMap.shared.shapes(side) where shape.points.count >= 6 {
          var path = Path()
          for i in stride(from: 0, to: shape.points.count - 1, by: 2) {
            let point = CGPoint(x: origin.x + (shape.points[i] + dx) * scale, y: origin.y + shape.points[i + 1] * scale)
            i == 0 ? path.move(to: point) : path.addLine(to: point)
          }
          path.closeSubpath()
          context.fill(path, with: .color(color(shape.region)))
        }
      }
    }
    .aspectRatio(width / 200, contentMode: .fit)
    .accessibilityHidden(true)
  }

  private func color(_ region: String) -> Color {
    if let levels { return levels[region].map { MuscleColors.primary.opacity(0.12 + 0.88 * $0) } ?? MuscleColors.body }
    if highlight.primary.contains(region) { return MuscleColors.primary }
    if highlight.secondary.contains(region) { return MuscleColors.secondary }
    return MuscleColors.body
  }
}

/// "Chest · triceps, shoulders · Barbell" with the muscles in the map's colours.
func exerciseMusclesText(_ exercise: LibraryExercise) -> Text {
  let primary = exercise.muscles.enumerated().map { $0.offset == 0 ? $0.element : $0.element.lowercased() }
  var text = Text(primary.joined(separator: ", ")).foregroundStyle(MuscleColors.primary).fontWeight(.semibold)
  let supporting = exercise.secondary.prefix(2).map { $0.lowercased() }
  if !supporting.isEmpty {
    text = text + Text(" · ") + Text(supporting.joined(separator: ", ")).foregroundStyle(MuscleColors.primary.opacity(0.75))
  }
  if let gear = exercise.equipment.first {
    text = text + Text(" · \(gear)")
  }
  return text
}

// MARK: - Filter chip

struct WorkoutChipStyle: ButtonStyle {
  let selected: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 12.5, weight: .medium))
      .padding(.horizontal, 10)
      .frame(minHeight: 30)
      .foregroundStyle(selected ? SerenityPalette.windowBackground : SerenityPalette.textPrimary)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(selected ? SerenityPalette.textPrimary : SerenityPalette.panelBackgroundRaised)
      )
      .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(selected ? Color.clear : SerenityPalette.thinBorder, lineWidth: 1))
      .opacity(configuration.isPressed ? 0.8 : 1)
      .contentShape(Rectangle())
  }
}

// MARK: - Exercise detail

/// The movement large with its common mistakes, the written steps, and the last three sessions with this lift.
struct ExerciseDetailView: View {
  let libraryId: String?
  let name: String
  let workouts: [WorkoutEntity]
  let today: String
  /// The weight on the bar; nil shows the last one logged.
  var kg: Double?
  let onClose: () -> Void

  var body: some View {
    let entry = ExerciseLibrary.shared.exercise(id: libraryId)
    let movement = MovementLibrary.shared.entry(libraryId: libraryId)
    let history = WorkoutLogic.history(of: WorkoutExerciseKey(libraryId: libraryId, name: name), before: today, in: workouts).prefix(3)
    ScrollView {
      VStack(alignment: .leading, spacing: 13) {
        if let movement {
          MovementFormView(movement: movement, kg: kg ?? history.first?.sets.map(\.weight).max())
        } else {
          ExerciseDrawingView(libraryId: libraryId, size: 196, height: 196, animated: true, cornerRadius: 18)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(name)
            .font(.system(size: 21, weight: .semibold))
          Group {
            if let entry { exerciseMusclesText(entry) } else { Text("Yours · no picture") }
          }
          .font(.system(size: 12.5))
          .foregroundStyle(SerenityPalette.textSecondary)
        }
        if let steps = entry?.steps, !steps.isEmpty {
          VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
              HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(index + 1).")
                  .foregroundStyle(SerenityPalette.textSecondary)
                  .monospacedDigit()
                Text(step)
                  .fixedSize(horizontal: false, vertical: true)
              }
              .font(.system(size: 14))
            }
          }
        }
        if !history.isEmpty {
          VStack(spacing: 0) {
            ForEach(Array(history.enumerated()), id: \.offset) { index, entry in
              if index > 0 { Divider().overlay(SerenityPalette.thinBorder) }
              HStack {
                Text(WorkoutFormat.day(entry.day, today: today).capitalizedFirst)
                  .foregroundStyle(SerenityPalette.textSecondary)
                Spacer()
                Text(WorkoutFormat.sets(entry.sets))
                  .fontWeight(.semibold)
                  .monospacedDigit()
              }
              .font(.system(size: 13.5))
              .frame(minHeight: 40)
            }
          }
          .padding(.horizontal, 12)
          .background(SerenityPalette.windowBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
        }
        ForEach(entry?.credits ?? [], id: \.self) { line in
          Text(line)
            .font(.system(size: 11))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        Button(action: onClose) {
          Text("Close").frame(maxWidth: .infinity, minHeight: 30)
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
      }
      .padding(18)
    }
  }
}

extension String {
  var capitalizedFirst: String {
    prefix(1).uppercased() + dropFirst()
  }
}

// MARK: - Watch heart rate

/// The heart rate line, minutes in each zone and the fall after stopping. Shows only what the Watch gave.
struct WatchHeartView: View {
  let numbers: WatchWorkoutNumbers

  private struct Point: Identifiable {
    let id: Int
    let minute: Double
    let bpm: Int
    /// Goes up after each gap, so the line breaks where nothing was read.
    let run: Int
  }

  var body: some View {
    if numbers.trace != nil || numbers.zones != nil || numbers.recovery != nil {
      VStack(alignment: .leading, spacing: 12) {
        if let trace = numbers.trace { chart(trace) }
        if let zones = numbers.zones { zoneRow(zones) }
        if let recovery = numbers.recovery {
          Label("Down \(recovery) bpm a minute after you stopped", systemImage: "arrow.down.heart")
            .font(SerenityType.scaledSystem(size: 12.5, weight: .medium))
            .foregroundStyle(SerenityPalette.textPrimary)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, 4)
    }
  }

  private func points(_ trace: WatchHeartTrace) -> [Point] {
    var run = 0
    var points: [Point] = []
    for (index, bpm) in trace.bpm.enumerated() {
      guard let bpm else {
        run += 1
        continue
      }
      points.append(Point(id: index, minute: (Double(index) + 0.5) * Double(trace.stepSeconds) / 60, bpm: bpm, run: run))
    }
    return points
  }

  private func chart(_ trace: WatchHeartTrace) -> some View {
    let points = points(trace)
    let low = (points.map(\.bpm).min() ?? 60) - 8
    let high = (points.map(\.bpm).max() ?? 160) + 8
    let length = max(numbers.end.timeIntervalSince(numbers.start) / 60, 1)
    return Chart(points) { point in
      AreaMark(x: .value("Minute", point.minute), yStart: .value("Low", low), yEnd: .value("bpm", point.bpm), series: .value("Run", point.run))
        .foregroundStyle(SerenityPalette.accent.opacity(0.12))
        .accessibilityHidden(true)
      LineMark(x: .value("Minute", point.minute), y: .value("bpm", point.bpm), series: .value("Run", point.run))
        .foregroundStyle(SerenityPalette.accent)
        .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
        .accessibilityLabel("Minute \(Int(point.minute))")
        .accessibilityValue("\(point.bpm) bpm")
    }
    .chartXScale(domain: 0...length)
    .chartYScale(domain: low...high)
    .chartXAxis {
      AxisMarks(values: .automatic(desiredCount: 4)) { value in
        AxisValueLabel(anchor: value.index == 0 ? .topLeading : .top) {
          if let minute = value.as(Double.self) { Text(value.index == 0 ? "Start" : "\(Int(minute)) min") }
        }
      }
    }
    .chartYAxis {
      AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) {
        AxisGridLine().foregroundStyle(SerenityPalette.thinBorder)
        AxisValueLabel()
      }
    }
    .frame(height: 120)
  }

  private func zoneRow(_ zones: [WatchHeartZone]) -> some View {
    let total = max(zones.reduce(0) { $0 + $1.seconds }, 1)
    return VStack(alignment: .leading, spacing: 6) {
      GeometryReader { proxy in
        let shown = zones.indices.filter { zones[$0].seconds > 0 }
        let width = max(proxy.size.width - CGFloat(max(shown.count - 1, 0)) * 2, 0)
        HStack(spacing: 2) {
          ForEach(shown, id: \.self) { index in
            Rectangle()
              .fill(zoneColor(index, of: zones.count))
              .frame(width: width * CGFloat(zones[index].seconds) / CGFloat(total))
          }
        }
      }
      .frame(height: 8)
      .clipShape(Capsule())
      .accessibilityHidden(true)
      HStack(alignment: .top, spacing: 6) {
        ForEach(zones.indices, id: \.self) { index in
          VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
              Circle().fill(zoneColor(index, of: zones.count)).frame(width: 6, height: 6)
              Text("Zone \(index + 1)")
            }
            .foregroundStyle(SerenityPalette.textSecondary)
            Text(WorkoutFormat.zoneTime(zones[index].seconds))
              .fontWeight(.semibold)
              .monospacedDigit()
            Text(WorkoutFormat.zoneRange(zones[index]))
              .foregroundStyle(SerenityPalette.textSecondary)
              .monospacedDigit()
          }
          .font(SerenityType.scaledSystem(size: 11.5, weight: .regular))
          .lineLimit(1)
          .minimumScaleFactor(0.8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityElement(children: .combine)
        }
      }
    }
  }

  private func zoneColor(_ index: Int, of count: Int) -> Color {
    SerenityPalette.accent.opacity(0.25 + 0.75 * Double(index) / Double(max(count - 1, 1)))
  }
}
