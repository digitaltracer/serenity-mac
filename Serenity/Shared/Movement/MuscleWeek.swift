import SwiftUI

/// How much each muscle worked this week. A set counts in proportion to how hard the exercise works the muscle.
struct MuscleWeek: Equatable {
  private(set) var sets: [String: Double] = [:]
  private(set) var total = 0
  /// Sets of exercises the person named, whose muscles nobody knows.
  private(set) var unknown = 0

  /// Every session of a plan, once each.
  init(plan: WorkoutPlan) {
    for exercise in plan.sessions.flatMap(\.exercises) { add(exercise.sets, libraryId: exercise.libraryId) }
  }

  init(workouts: [WorkoutEntity], today: String, calendar: Calendar = .current) {
    guard let week = WorkoutProgress.weekStart(of: today, calendar: calendar) else { return }
    for workout in workouts where workout.day <= today && WorkoutProgress.weekStart(of: workout.day, calendar: calendar) == week {
      for exercise in workout.log.exercises where !exercise.sets.isEmpty {
        add(exercise.sets.count, libraryId: exercise.libraryId)
      }
    }
  }

  private mutating func add(_ count: Int, libraryId: String?) {
    total += count
    let shares = Self.shares(libraryId: libraryId)
    if shares.isEmpty { unknown += count }
    for (muscle, share) in shares { sets[muscle, default: 0] += share * Double(count) }
  }

  /// Most worked first.
  var rows: [(muscle: String, sets: Double)] {
    sets.map { ($0.key, $0.value) }.sorted { ($0.1, $1.0) > ($1.1, $0.0) }
  }
  var resting: [String] { MovementLibrary.shared.muscles.filter { sets[$0] == nil } }
  /// Colour strength for the body; anything trained is clearly tinted.
  var levels: [String: Float] {
    guard let top = sets.values.max(), top > 0 else { return [:] }
    return sets.mapValues { Float(0.12 + 0.88 * $0 / top) }
  }

  static func shares(libraryId: String?) -> [String: Double] {
    if let movement = MovementLibrary.shared.entry(libraryId: libraryId) {
      return Dictionary(movement.muscles.map { ($0.name, Double($0.share)) }, uniquingKeysWith: max)
    }
    guard let entry = ExerciseLibrary.shared.exercise(id: libraryId) else { return [:] }
    var out: [String: Double] = [:]
    for name in entry.secondary.flatMap(parts(of:)) { out[name] = 0.5 }
    for name in entry.muscles.flatMap(parts(of:)) { out[name] = 1 }
    return out
  }

  /// The areas on the flat body outline; hip flexors and shins have none.
  static func outline(of area: String) -> [String] {
    switch area {
    case "Front Delts": ["front-deltoids"]
    case "Side Delts": ["front-deltoids", "back-deltoids"]
    case "Rear Delts": ["back-deltoids"]
    case "Lats", "Upper Back": ["upper-back"]
    case "Traps": ["trapezius"]
    case "Quads": ["quadriceps"]
    case "Core": ["abs"]
    case "Obliques": ["obliques"]
    // The outline calls the inner thigh "abductors"; the outer hip sits with the glutes.
    case "Abductors": ["gluteal"]
    default: MuscleMap.regions(for: area)
    }
  }

  /// The library's muscle names on the body map's 22 areas.
  static func parts(of muscle: String) -> [String] {
    switch muscle {
    case "Shoulders": ["Front Delts", "Side Delts", "Rear Delts"]
    case "Back": ["Lats", "Upper Back"]
    case "Trapezius": ["Traps"]
    case "Quadriceps": ["Quads"]
    case "Core": ["Core", "Obliques"]
    default: MovementLibrary.shared.muscles.contains(muscle) ? [muscle] : []
    }
  }
}

/// The week on a body, front and back, with the sets beside it.
struct MuscleWeekPanel: View {
  let week: MuscleWeek
  /// A clip that starts standing with the arms a little out.
  private static let standing = "dumbbell-lateral-raise"

  @Environment(\.serenityCompactLayout) private var compact
  @State private var marked: String?
  @State private var showsAll = false

  var body: some View {
    if week.sets.isEmpty {
      Text(week.total == 0 ? "Log a set this week and the muscles it works light up here." : "This week's exercises are your own, so their muscles aren't known.")
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    } else if compact {
      VStack(spacing: 0) {
        bodies.frame(height: 300)
        list(limit: showsAll ? nil : 6)
      }
    } else {
      HStack(spacing: 0) {
        bodies.frame(minWidth: 240, minHeight: 420)
        list(limit: nil).frame(width: 236)
      }
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
  }

  private var bodies: some View {
    HStack(spacing: 0) {
      ForEach([Float(0.3), .pi + 0.3], id: \.self) { yaw in
        MovementView(clip: Self.standing, levels: week.levels, mark: marked, yaw: yaw, bare: true) { _, name in
          marked = name.flatMap { week.sets[$0] == nil || $0 == marked ? nil : $0 }
        }
      }
    }
    .accessibilityElement()
    .accessibilityLabel("Muscles worked this week: " + week.rows.prefix(6).map(\.muscle).joined(separator: ", "))
  }

  private func list(limit: Int?) -> some View {
    let rows = week.rows, top = max(rows.first?.sets ?? 1, 0.1)
    return VStack(alignment: .leading, spacing: 1) {
      Text("This week, \(week.total == 1 ? "1 set" : "\(week.total) sets")")
        .font(SerenityType.scaledSystem(size: 14, weight: .semibold))
        .padding(.horizontal, 6)
        .padding(.bottom, 6)
      ForEach(rows.prefix(limit ?? rows.count), id: \.muscle) { row in
        Button { marked = marked == row.muscle ? nil : row.muscle } label: {
          HStack(spacing: 8) {
            Text(row.muscle)
              .frame(width: 84, alignment: .leading)
              .lineLimit(1)
              .minimumScaleFactor(0.85)
            GeometryReader { proxy in
              Capsule().fill(SerenityPalette.thinBorder)
              Capsule().fill(MuscleColors.primary).frame(width: max(4, proxy.size.width * row.sets / top))
            }
            .frame(height: 6)
            Text(row.sets.formatted(.number.precision(.fractionLength(0...1))))
              .fontWeight(.semibold)
              .monospacedDigit()
              .frame(width: 32, alignment: .trailing)
          }
          .font(SerenityType.scaledSystem(size: 13, weight: .regular))
          .padding(.horizontal, 6)
          .frame(minHeight: compact ? 34 : 23)
          .background(marked == row.muscle ? SerenityPalette.activeItemBackground : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(row.muscle), \(row.sets.formatted(.number.precision(.fractionLength(0...1)))) sets")
        .accessibilityHint("Finds it on the body")
      }
      if let limit, rows.count > limit {
        Button("Show all \(rows.count)") { showsAll = true }
          .buttonStyle(.plain)
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(SerenityPalette.accent)
          .padding(.horizontal, 6)
          .frame(minHeight: 36)
      }
      Text(footnote)
        .font(SerenityType.scaledSystem(size: 12, weight: .regular))
        .foregroundStyle(SerenityPalette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 6)
        .padding(.top, 8)
    }
    .padding(12)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private var footnote: String {
    var parts: [String] = []
    if !week.resting.isEmpty { parts.append("No sets: " + week.resting.joined(separator: ", ").lowercased() + ".") }
    if week.unknown > 0 { parts.append(week.unknown == 1 ? "1 set of your own exercises isn't counted." : "\(week.unknown) sets of your own exercises aren't counted.") }
    parts.append("Supporting muscles count for part of a set.")
    return parts.joined(separator: " ")
  }
}
