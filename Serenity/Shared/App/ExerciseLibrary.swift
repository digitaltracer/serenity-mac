import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// One exercise from the bundled Everkinetic list.
struct LibraryExercise: Codable, Equatable, Identifiable, Hashable {
  var id: String
  var name: String
  var muscles: [String]
  var secondary: [String]
  var equipment: [String]
  var steps: [String]
  var drawing: Bool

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

  static let credit = "Exercise drawings by Everkinetic (everkinetic.com), CC BY-SA 4.0."
  static let licenceURL = URL(string: "https://creativecommons.org/licenses/by-sa/4.0/")!
  static let sourceURL = URL(string: "https://github.com/everkinetic/data")!

  let exercises: [LibraryExercise]
  private let byId: [String: LibraryExercise]

  init(exercises: [LibraryExercise]? = nil) {
    let list = exercises ?? Self.loadBundled()
    self.exercises = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    self.byId = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
  }

  func exercise(id: String?) -> LibraryExercise? {
    id.flatMap { byId[$0] }
  }

  func search(_ query: String) -> [LibraryExercise] {
    let words = query.lowercased().split(separator: " ").map(String.init)
    guard !words.isEmpty else { return exercises }
    return exercises.filter { exercise in
      let haystack = ([exercise.name] + exercise.muscles + exercise.equipment).joined(separator: " ").lowercased()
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

  /// Start (1) and end (2) positions as tintable line masks.
  func drawingData(id: String, position: Int) -> Data? {
    Self.dataAsset(named: "ek-\(id)-\(position)")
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

  private static func dataAsset(named name: String) -> Data? {
    #if SWIFT_PACKAGE
    let bundle = Bundle.module
    #else
    let bundle = Bundle.main
    #endif
    return NSDataAsset(name: name, bundle: bundle)?.data
  }
}
