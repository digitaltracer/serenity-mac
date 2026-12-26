import SwiftUI

/// What the picker hands back: a library exercise, or one named by the person.
struct PickedExercise: Hashable {
  var libraryId: String?
  var name: String
}

/// The picker sheet: play a movement at the top, tick as many as you want, add them together.
struct ExercisePickerView: View {
  enum Mode: Equatable {
    /// Where the exercises go, for "Add 2 to Push".
    case add(to: String)
    case swap(name: String, libraryId: String?)
  }

  let mode: Mode
  /// Main areas of the session being added to; empty leaves the "Fits" filter out.
  var fitting: Set<String> = []
  /// Already where these would go: listed last and not offered again.
  var present: Set<WorkoutExerciseKey> = []
  var footnote: String?
  let workouts: [WorkoutEntity]
  let plans: [WorkoutPlan]
  let onPick: ([PickedExercise]) -> Void
  let onCancel: () -> Void

  @State private var query = ""
  @State private var scope: ExerciseCatalogue.Scope = .all
  @State private var gear: ExerciseGear?
  @State private var shown: PickedExercise?
  @State private var chosen: [PickedExercise] = []

  var body: some View {
    let catalogue = ExerciseCatalogue(workouts: workouts, plans: plans)
    let found = catalogue.results(query, scope: scope, gear: gear, areas: areas).filter { !isBeingSwapped($0) }
    let rows = found.filter { !present.contains($0.key) } + found.filter { present.contains($0.key) }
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
      if let shown {
        ExerciseDrawingView(libraryId: shown.libraryId, size: 176, height: 176, animated: true, cornerRadius: 16)
          .overlay(alignment: .bottomLeading) {
            Text(shown.name)
              .font(.system(size: 13, weight: .semibold))
              .padding(.horizontal, 9)
              .padding(.vertical, 5)
              .background(SerenityPalette.panelBackground.opacity(0.8), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
              .padding(9)
          }
      }
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass")
          .foregroundStyle(SerenityPalette.textSecondary)
        TextField("Search, or name your own", text: $query)
          .textFieldStyle(.plain)
          #if os(iOS)
          .textInputAutocapitalization(.never)
          #endif
        gearMenu
      }
      .serenityInputField()
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ForEach(scopes, id: \.scope) { item in
            Button(item.title) {
              scope = item.scope
              query = ""
            }
            .buttonStyle(WorkoutChipStyle(selected: query.isEmpty && scope == item.scope))
            .accessibilityAddTraits(query.isEmpty && scope == item.scope ? .isSelected : [])
          }
        }
      }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if let own = catalogue.ownName(query) { ownRow(own) }
          ForEach(rows) { row($0) }
          if rows.isEmpty, query.isEmpty {
            Text(scope == .yours ? "Exercises you do or name show up here." : "Nothing here with that gear.")
              .font(SerenityType.body)
              .foregroundStyle(SerenityPalette.textSecondary)
              .padding(.vertical, 14)
          }
        }
        .padding(.horizontal, 12)
        .background(SerenityPalette.windowBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
      }
      Button { onPick(chosen) } label: {
        Text(confirmTitle)
          .font(.system(size: 15, weight: .semibold))
          .lineLimit(1)
          .foregroundStyle(chosen.isEmpty ? SerenityPalette.textSecondary : SerenityPalette.accent)
          .frame(maxWidth: .infinity, minHeight: 44)
          .background((chosen.isEmpty ? SerenityPalette.textSecondary : SerenityPalette.accent).opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(chosen.isEmpty)
      .keyboardShortcut(.defaultAction)
      if let footnote {
        Text(footnote)
          .font(.system(size: 12.5))
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(maxWidth: .infinity)
          .multilineTextAlignment(.center)
      }
    }
    .onAppear {
      if !areas.isEmpty { scope = .fits }
      if shown == nil {
        shown = catalogue.results(scope: areas.isEmpty ? .all : .fits, areas: areas).first { !isBeingSwapped($0) && !present.contains($0.key) }?.picked
      }
    }
  }

  // MARK: Words

  private var title: String {
    switch mode {
    case .add(let place): "Add to \(place)"
    case .swap(let name, _): "Swap \(name)"
    }
  }

  private var confirmTitle: String {
    switch mode {
    case .add(let place): chosen.isEmpty ? "Tick the ones to add" : "Add \(chosen.count) to \(place)"
    case .swap: chosen.first.map { "Swap in \($0.name)" } ?? "Tick the one to swap in"
    }
  }

  private var scopes: [(scope: ExerciseCatalogue.Scope, title: String)] {
    var list: [(ExerciseCatalogue.Scope, String)] = [(.yours, "Yours"), (.all, "All")] + MuscleGroup.allCases.map { (.group($0), $0.rawValue) }
    if !areas.isEmpty {
      switch mode {
      case .add(let place): list.insert((.fits, "Fits \(place)"), at: 0)
      case .swap: list.insert((.fits, "Same muscles"), at: 0)
      }
    }
    return list
  }

  private var areas: Set<String> {
    if case .swap(_, let libraryId) = mode { return ExerciseCatalogue.areas(libraryId: libraryId) }
    return fitting
  }

  private func isBeingSwapped(_ entry: ExerciseCatalogue.Entry) -> Bool {
    guard case .swap(let name, let libraryId) = mode else { return false }
    return entry.key == WorkoutExerciseKey(libraryId: ExerciseLibrary.shared.exercise(id: libraryId)?.id, name: name)
  }

  // MARK: Rows

  private var gearMenu: some View {
    Menu {
      Picker("Gear", selection: $gear) {
        Text("Any gear").tag(ExerciseGear?.none)
        ForEach(ExerciseGear.allCases) { Text($0.rawValue).tag(Optional($0)) }
      }
      .pickerStyle(.inline)
    } label: {
      Text(gear?.rawValue ?? "Any gear")
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(gear == nil ? SerenityPalette.textSecondary : SerenityPalette.accent)
    }
    .fixedSize()
    .accessibilityLabel("Gear: \(gear?.rawValue ?? "any")")
  }

  private func row(_ entry: ExerciseCatalogue.Entry) -> some View {
    let picked = entry.picked, ticked = chosen.contains(picked), here = present.contains(entry.key)
    return HStack(spacing: 10) {
      Button { shown = picked } label: {
        HStack(spacing: 10) {
          ExerciseDrawingView(libraryId: entry.libraryId)
          VStack(alignment: .leading, spacing: 1) {
            Text(entry.name)
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(SerenityPalette.textPrimary)
              .multilineTextAlignment(.leading)
            Text([ExerciseLibrary.shared.exercise(id: entry.libraryId)?.detail ?? "Yours", here ? "already here" : entry.isYours ? entry.history : nil].compactMap { $0 }.joined(separator: " · "))
              .font(.system(size: 12.5))
              .foregroundStyle(SerenityPalette.textSecondary)
              .lineLimit(1)
          }
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint("Plays the movement")
      Button { tick(picked) } label: {
        Image(systemName: here ? "checkmark" : ticked ? "checkmark.circle.fill" : "circle")
          .font(.system(size: here ? 15 : 22))
          .foregroundStyle(ticked ? SerenityPalette.accent : SerenityPalette.textSecondary)
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(here)
      .accessibilityLabel(here ? "\(entry.name) is already here" : "Choose \(entry.name)")
      .accessibilityAddTraits(ticked ? .isSelected : [])
    }
    .padding(.vertical, 5)
    .padding(.leading, 6)
    .background(shown == picked ? SerenityPalette.activeItemBackground : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .padding(.horizontal, -6)
    .overlay(alignment: .top) { Rectangle().fill(SerenityPalette.thinBorder).frame(height: 1) }
  }

  private func ownRow(_ name: String) -> some View {
    let picked = PickedExercise(libraryId: nil, name: name)
    return Button { tick(picked) } label: {
      HStack(spacing: 10) {
        ExerciseDrawingView(libraryId: nil, emptySymbol: chosen.contains(picked) ? "checkmark" : "plus")
        VStack(alignment: .leading, spacing: 1) {
          Text("Use “\(name)”")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(SerenityPalette.textPrimary)
          Text("Your own exercise, without a picture")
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

  private func tick(_ picked: PickedExercise) {
    if let index = chosen.firstIndex(of: picked) {
      chosen.remove(at: index)
    } else if case .swap = mode {
      chosen = [picked]
    } else {
      chosen.append(picked)
    }
    if picked.libraryId != nil { shown = picked }
  }
}
