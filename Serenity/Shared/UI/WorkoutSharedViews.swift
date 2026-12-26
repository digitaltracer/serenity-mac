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

// MARK: - Exercise picker

/// What the picker hands back: a library exercise, or one named by the person.
struct PickedExercise: Equatable {
  var libraryId: String?
  var name: String
}

/// One picker for adding, swapping mid-workout and editing a session.
struct ExercisePickerView: View {
  enum Filter: String, CaseIterable, Identifiable {
    case sameMuscles = "Same muscles"
    case recent = "Recent"
    case yours = "Yours"
    case all = "All"
    var id: String { rawValue }
  }

  let title: String
  /// Swap starts on exercises for the same muscles as this one.
  var baseLibraryId: String?
  var footnote: String?
  let workouts: [WorkoutEntity]
  let plans: [WorkoutPlan]
  let onPick: (PickedExercise) -> Void
  let onCancel: () -> Void

  @State private var query = ""
  @State private var filter: Filter = .all
  @State private var ownName = ""
  @State private var addingOwn = false
  @FocusState private var ownFocused: Bool

  private var library: ExerciseLibrary { .shared }

  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack {
        Text(title)
          .font(.system(size: 20, weight: .semibold))
          .lineLimit(1)
        Spacer()
        Button("Cancel", action: onCancel)
          .buttonStyle(.plain)
          .font(.system(size: 15, weight: .medium))
          .foregroundStyle(SerenityPalette.accent)
          .frame(minHeight: 44)
      }
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass")
          .foregroundStyle(SerenityPalette.textSecondary)
        TextField("Search exercises", text: $query)
          .textFieldStyle(.plain)
          #if os(iOS)
          .textInputAutocapitalization(.never)
          #endif
      }
      .serenityInputField()
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ForEach(availableFilters) { item in
            Button(item.rawValue) { filter = item }
              .buttonStyle(WorkoutChipStyle(selected: filter == item))
          }
        }
      }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          ownRow
          ForEach(rows, id: \.key) { row in
            Divider().overlay(SerenityPalette.thinBorder)
            Button {
              onPick(PickedExercise(libraryId: row.libraryId, name: row.name))
            } label: {
              HStack(spacing: 10) {
                ExerciseDrawingView(libraryId: row.libraryId)
                VStack(alignment: .leading, spacing: 1) {
                  Text(row.name)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(SerenityPalette.textPrimary)
                    .multilineTextAlignment(.leading)
                  Text(row.detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(SerenityPalette.textSecondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
              }
              .padding(.vertical, 7)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
          if rows.isEmpty {
            Text(filter == .yours ? "Exercises you add by name show up here." : "Nothing matches. Add it by name above.")
              .font(SerenityType.body)
              .foregroundStyle(SerenityPalette.textSecondary)
              .padding(.vertical, 14)
          }
        }
        .padding(.horizontal, 12)
        .background(SerenityPalette.windowBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
      }
      if let footnote {
        Text(footnote)
          .font(.system(size: 12.5))
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(maxWidth: .infinity)
          .multilineTextAlignment(.center)
      }
    }
    .onAppear {
      if baseLibraryId != nil, library.exercise(id: baseLibraryId) != nil {
        filter = .sameMuscles
      } else if !recentKeys.isEmpty {
        filter = .recent
      }
    }
  }

  private var availableFilters: [Filter] {
    library.exercise(id: baseLibraryId) == nil ? [.recent, .yours, .all] : Filter.allCases
  }

  @ViewBuilder private var ownRow: some View {
    if addingOwn {
      HStack(spacing: 10) {
        ExerciseDrawingView(libraryId: nil, emptySymbol: "plus")
        TextField("Exercise name", text: $ownName)
          .textFieldStyle(.plain)
          .focused($ownFocused)
          .onSubmit(addOwn)
        Button("Add", action: addOwn)
          .buttonStyle(SerenityPrimaryButtonStyle())
          .disabled(ownName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      .padding(.vertical, 7)
    } else {
      Button {
        ownName = query
        addingOwn = true
        ownFocused = true
      } label: {
        HStack(spacing: 10) {
          ExerciseDrawingView(libraryId: nil, emptySymbol: "plus")
          VStack(alignment: .leading, spacing: 1) {
            Text("Add your own by name")
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(SerenityPalette.textPrimary)
            Text("For anything the library lacks")
              .font(.system(size: 12.5))
              .foregroundStyle(SerenityPalette.textSecondary)
          }
          Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
  }

  private func addOwn() {
    let name = ownName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { return }
    let match = library.exercises.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    onPick(PickedExercise(libraryId: match?.id, name: match?.name ?? name))
  }

  private struct Row {
    var key: String
    var libraryId: String?
    var name: String
    var detail: String
  }

  /// Most recent sets by exercise, for "last 6 kg".
  private var lastWeights: [WorkoutExerciseKey: Double] {
    var result: [WorkoutExerciseKey: Double] = [:]
    for workout in workouts.sorted(by: { $0.day > $1.day }) {
      for exercise in workout.log.exercises where result[exercise.key] == nil {
        if let top = exercise.sets.map(\.weight).max() { result[exercise.key] = top }
      }
    }
    return result
  }

  private var recentKeys: [(key: WorkoutExerciseKey, libraryId: String?, name: String)] {
    var seen = Set<WorkoutExerciseKey>()
    var result: [(WorkoutExerciseKey, String?, String)] = []
    for workout in workouts.sorted(by: { $0.day > $1.day }) {
      for exercise in workout.log.exercises where !exercise.sets.isEmpty && seen.insert(exercise.key).inserted {
        result.append((exercise.key, exercise.libraryId, exercise.name))
      }
    }
    return result
  }

  private var ownExercises: [(key: WorkoutExerciseKey, name: String)] {
    var seen = Set<WorkoutExerciseKey>()
    var result: [(WorkoutExerciseKey, String)] = []
    let names = plans.flatMap(\.sessions).flatMap(\.exercises).filter { $0.libraryId == nil }.map(\.name)
      + workouts.flatMap(\.log.exercises).filter { $0.libraryId == nil }.map(\.name)
    for name in names {
      let key = WorkoutExerciseKey(libraryId: nil, name: name)
      if seen.insert(key).inserted { result.append((key, name)) }
    }
    return result.sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
  }

  private var rows: [Row] {
    let weights = lastWeights
    func detail(_ libraryId: String?, name: String) -> String {
      let key = WorkoutExerciseKey(libraryId: libraryId, name: name)
      let base = library.exercise(id: libraryId)?.detail ?? "Yours"
      if let weight = weights[key] {
        return weight > 0 ? "\(base) · last \(WorkoutFormat.weight(weight)) kg" : base
      }
      return "\(base) · new to you"
    }
    var list: [Row]
    switch filter {
    case .sameMuscles:
      // Lifts you have done come first, then ones with a drawing.
      list = library.sameMuscles(as: baseLibraryId)
        .sorted { lhs, rhs in
          let l = (weights[WorkoutExerciseKey(libraryId: lhs.id, name: lhs.name)] != nil, lhs.drawing)
          let r = (weights[WorkoutExerciseKey(libraryId: rhs.id, name: rhs.name)] != nil, rhs.drawing)
          if l != r { return l.0 != r.0 ? l.0 : l.1 }
          return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        .map { Row(key: $0.id, libraryId: $0.id, name: $0.name, detail: detail($0.id, name: $0.name)) }
    case .recent:
      list = recentKeys.map { Row(key: $0.key.value, libraryId: $0.libraryId, name: $0.name, detail: detail($0.libraryId, name: $0.name)) }
    case .yours:
      list = ownExercises.map { Row(key: $0.key.value, libraryId: nil, name: $0.name, detail: detail(nil, name: $0.name)) }
    case .all:
      list = library.exercises.map { Row(key: $0.id, libraryId: $0.id, name: $0.name, detail: detail($0.id, name: $0.name)) }
    }
    let words = query.lowercased().split(separator: " ").map(String.init)
    guard !words.isEmpty else { return list }
    if filter != .all, filter != .yours {
      // Searching widens to the whole library so nothing is hidden behind a chip.
      list = library.exercises.map { Row(key: $0.id, libraryId: $0.id, name: $0.name, detail: detail($0.id, name: $0.name)) }
        + ownExercises.map { Row(key: $0.key.value, libraryId: nil, name: $0.name, detail: detail(nil, name: $0.name)) }
    }
    return list.filter { row in
      let aliases = library.exercise(id: row.libraryId)?.aliases ?? []
      let haystack = ([row.name, row.detail] + aliases).joined(separator: " ").lowercased()
      return words.allSatisfy { haystack.contains($0) }
    }
  }
}

struct WorkoutChipStyle: ButtonStyle {
  let selected: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 12.5, weight: .medium))
      .padding(.horizontal, 10)
      .frame(minHeight: 30)
      .foregroundStyle(SerenityPalette.textPrimary)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(selected ? SerenityPalette.activeItemBackground : SerenityPalette.panelBackgroundRaised)
      )
      .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(selected ? SerenityPalette.border : SerenityPalette.thinBorder, lineWidth: 1))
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
