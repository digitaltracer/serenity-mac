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
