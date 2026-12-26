import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// One exercise from the bundled list: MoveKit's open data, with Everkinetic drawings and steps where they match.
struct LibraryExercise: Codable, Equatable, Identifiable, Hashable {
  enum Source: String, Codable { case movekit, everkinetic }

  var id: String
  var name: String
  var aliases: [String] = []
  var muscles: [String]
  var secondary: [String]
  var equipment: [String]
  var steps: [String]
  var drawing: Bool
  /// Everkinetic ids merged into this one; saved workouts that use them still resolve here.
  var formerIds: [String] = []
  var source: Source = .everkinetic

  /// Who to credit under this exercise.
  var credits: [String] {
    var lines: [String] = []
    if source == .movekit { lines.append(ExerciseLibrary.dataCredit) }
    if drawing { lines.append(ExerciseLibrary.credit) }
    if MovementLibrary.shared.entry(libraryId: id) != nil { lines.append(MovementLibrary.credit) }
    return lines
  }

  /// "Shoulders, triceps · Barbell".
  var detail: String {
    let muscleText = (muscles + secondary.prefix(1)).enumerated().map { index, muscle in
      index == 0 ? muscle : muscle.lowercased()
    }.joined(separator: ", ")
    let gear = equipment.first ?? ""
    return [muscleText, gear].filter { !$0.isEmpty }.joined(separator: " · ")
  }
}

/// The exercise list and drawings that ship inside the app. Never synced.
final class ExerciseLibrary {
  static let shared = ExerciseLibrary()

  static let credit = "Written steps and drawings by Everkinetic (everkinetic.com), CC BY-SA 4.0."
  static let licenceURL = URL(string: "https://creativecommons.org/licenses/by-sa/4.0/")!
  static let sourceURL = URL(string: "https://github.com/everkinetic/data")!
  static let dataCredit = "Exercise data by MoveKit (movekit.com), CC BY 4.0."
  static let dataLicenceURL = URL(string: "https://creativecommons.org/licenses/by/4.0/")!
  static let muscleMapCredit = "Muscle map from react-body-highlighter, MIT licence."
  static let muscleMapLicenceURL = URL(string: "https://github.com/giavinh79/react-body-highlighter/blob/master/LICENSE")!

  let exercises: [LibraryExercise]
  private let byId: [String: LibraryExercise]

  init(exercises: [LibraryExercise]? = nil) {
    let list = exercises ?? Self.loadBundled()
    self.exercises = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    self.byId = Dictionary(list.flatMap { exercise in ([exercise.id] + exercise.formerIds).map { ($0, exercise) } }, uniquingKeysWith: { first, _ in first })
  }

  func exercise(id: String?) -> LibraryExercise? {
    id.flatMap { byId[$0] }
  }

  func search(_ query: String) -> [LibraryExercise] {
    let words = query.lowercased().split(separator: " ").map(String.init)
    guard !words.isEmpty else { return exercises }
    return exercises.filter { exercise in
      let haystack = ([exercise.name] + exercise.aliases + exercise.muscles + exercise.equipment).joined(separator: " ").lowercased()
      return words.allSatisfy { haystack.contains($0) }
    }
  }

  /// Exercises that share a primary muscle, the one passed in left out.
  func sameMuscles(as id: String?) -> [LibraryExercise] {
    guard let base = exercise(id: id) else { return exercises }
    let muscles = Set(base.muscles)
    return exercises.filter { $0.id != base.id && !muscles.isDisjoint(with: $0.muscles) }
  }

  // MARK: Drawings

  /// Start (1) and end (2) positions as tintable line masks. A merged id reads its exercise's drawing.
  func drawingData(id: String, position: Int) -> Data? {
    guard let entry = exercise(id: id), entry.drawing else { return nil }
    return Self.dataAsset(named: "ek-\(entry.id)-\(position)")
  }

  private static func loadBundled() -> [LibraryExercise] {
    guard let data = dataAsset(named: "exercise-library") else {
      AppLogger.error("Exercise library missing from the bundle")
      return []
    }
    do {
      return try JSONDecoder().decode([LibraryExercise].self, from: data)
    } catch {
      AppLogger.error("Exercise library unreadable: \(error.localizedDescription)")
      return []
    }
  }

  fileprivate static func dataAsset(named name: String) -> Data? {
    #if SWIFT_PACKAGE
    let bundle = Bundle.module
    #else
    let bundle = Bundle.main
    #endif
    return NSDataAsset(name: name, bundle: bundle)?.data
  }
}

// MARK: - Muscle map

/// Front and back body outlines, one shape per muscle region, in a 100 by 200 box.
struct MuscleMap: Decodable {
  struct Shape: Decodable {
    var region: String
    /// Flat x, y pairs.
    var points: [Double]
  }

  enum Side: CaseIterable { case front, back }

  var front: [Shape]
  var back: [Shape]

  static let shared: MuscleMap = {
    guard let data = ExerciseLibrary.dataAsset(named: "muscle-map"),
          let map = try? JSONDecoder().decode(MuscleMap.self, from: data) else {
      AppLogger.error("Muscle map missing from the bundle")
      return MuscleMap(front: [], back: [])
    }
    return map
  }()

  func shapes(_ side: Side) -> [Shape] { side == .front ? front : back }

  /// The outline regions a library muscle lights up. Tibialis has none.
  static func regions(for muscle: String) -> [String] {
    switch muscle {
    case "Chest": ["chest"]
    case "Shoulders": ["front-deltoids", "back-deltoids"]
    case "Biceps": ["biceps"]
    case "Triceps": ["triceps"]
    case "Forearms": ["forearm"]
    case "Back": ["upper-back"]
    case "Lower Back": ["lower-back"]
    case "Trapezius": ["trapezius"]
    case "Core": ["abs", "obliques"]
    case "Quadriceps": ["quadriceps"]
    case "Hamstrings": ["hamstring"]
    case "Glutes": ["gluteal"]
    case "Calves": ["calves", "left-soleus", "right-soleus"]
    // The outline names the inner thigh "abductors" on the front and "adductor" on the back.
    case "Adductors": ["abductors", "adductor"]
    case "Neck": ["neck"]
    default: []
    }
  }

  /// The side that shows more of the primary muscles, for tiles too small for both.
  func bestSide(primary: Set<String>) -> Side {
    let count = { (side: Side) in shapes(side).filter { primary.contains($0.region) }.count }
    return count(.back) > count(.front) ? .back : .front
  }
}
