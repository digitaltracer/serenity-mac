#if os(iOS)
import SwiftUI

private struct PhoneRoutineEditorTarget: Identifiable {
  let routine: RoutineEntity?
  var id: String { routine?.id ?? "new" }
}

/// Every routine with its week. Swipe a row for Not today or Edit.
struct PhoneRoutinesView: View {
  @EnvironmentObject private var appState: AppState
  @State private var openRowID: String?
  @State private var editorTarget: PhoneRoutineEditorTarget?
  @State private var gymRoutineID: String?

  var body: some View {
    let summaries = appState.routineSummaries()
    let today = summaries.filter(\.isScheduledToday)
    let other = summaries.filter { !$0.isScheduledToday }
    let done = today.filter { $0.today == .done }.count

    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        VStack(alignment: .leading, spacing: 2) {
          Text("\(done) of \(today.count) done today")
            .font(SerenityType.bodyMedium)
          Text("Tick today only. A missed day resets the streak; a skip keeps it.")
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
        }

        if summaries.isEmpty {
          Button("Add your first routine") { editorTarget = PhoneRoutineEditorTarget(routine: nil) }
            .buttonStyle(SerenityPrimaryButtonStyle())
        }
        if !today.isEmpty {
          PhoneCard(padding: EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)) {
            ForEach(Array(today.enumerated()), id: \.element.id) { index, summary in
              if index > 0 { PhoneRowDivider() }
              row(summary)
            }
          }
        }
        if !other.isEmpty {
          Text("NOT ON TODAY")
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.9)
            .foregroundStyle(SerenityPalette.textSecondary)
            .padding(.top, 6)
          PhoneCard(padding: EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)) {
            ForEach(Array(other.enumerated()), id: \.element.id) { index, summary in
              if index > 0 { PhoneRowDivider() }
              row(summary)
            }
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
    }
    // The title rides in the navigation bar beside the back button rather than in a second header.
    .navigationTitle("Routines")
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Button {
          editorTarget = PhoneRoutineEditorTarget(routine: nil)
        } label: {
          Image(systemName: "plus")
        }
        .accessibilityLabel("New routine")
      }
    }
    .sheet(item: $editorTarget) { target in
      RoutineEditorSheet(routine: target.routine) { title, schedule, timeOfDay in
        Task {
          if var routine = target.routine {
            routine.title = title
            routine.schedule = schedule
            routine.timeOfDay = timeOfDay
            await appState.updateRoutine(routine)
          } else {
            await appState.createRoutine(title: title, schedule: schedule, timeOfDay: timeOfDay)
          }
        }
      }
      .withKind { title, schedule, timeOfDay, kind, starter in
        Task {
          let id = await appState.saveRoutine(target.routine, title: title, schedule: schedule, timeOfDay: timeOfDay, kind: kind, starter: starter)
          if target.routine == nil, kind == .workout { gymRoutineID = id }
        }
      }
    }
    .navigationDestination(item: $gymRoutineID) { id in
      PhoneGymView(routineId: id)
    }
  }

  private func row(_ summary: RoutineSummary) -> some View {
    let done = summary.today == .done
    let skipped = summary.today == .skipped
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        if summary.isScheduledToday {
          PhoneTick(isOn: done, round: true, label: done ? "Mark \(summary.routine.title) not done today" : "Mark \(summary.routine.title) done today") {
            Task { await appState.toggleRoutineDone(id: summary.routine.id) }
          }
        }
        VStack(alignment: .leading, spacing: 1) {
          HStack(spacing: 4) {
            Text(summary.routine.title)
              .font(.system(size: 15, weight: .medium))
            if summary.routine.isWorkout {
              Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(SerenityPalette.textSecondary)
            }
          }
          Text(summary.routine.isWorkout ? "Workout · \(summary.phoneMeta)" : summary.phoneMeta)
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        .contentShape(Rectangle())
        .onTapGesture {
          if summary.routine.isWorkout { gymRoutineID = summary.routine.id }
        }
        .accessibilityAddTraits(summary.routine.isWorkout ? .isButton : [])
        .accessibilityHint(summary.routine.isWorkout ? "Opens sessions and history" : "")
        Spacer(minLength: 6)
        VStack(alignment: .trailing, spacing: 1) {
          Text(skipped ? "skipped" : summary.streakLabel)
            .font(.system(size: 13, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(skipped || (summary.streak == 0 && summary.wasReset) ? SerenityPalette.attention : SerenityPalette.textPrimary)
          if let note = streakNote(summary) {
            Text(note)
              .font(.system(size: 12))
              .foregroundStyle(SerenityPalette.textSecondary)
          }
        }
        Button {
          openRowID = openRowID == summary.id ? nil : summary.id
        } label: {
          Image(systemName: "ellipsis")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(SerenityPalette.textSecondary)
            .frame(width: 36, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More for \(summary.routine.title)")
      }
      week(summary)
    }
    .padding(.vertical, 10)
    .serenitySwipeActions(rowID: summary.id, openRowID: $openRowID, actions: actions(summary))
  }

  private func streakNote(_ summary: RoutineSummary) -> String? {
    if let progress = summary.weekProgress {
      return "\(progress.done) of \(progress.target) this week"
    }
    if summary.wasReset, summary.streak == 0 { return "missed a day" }
    return nil
  }

  private func week(_ summary: RoutineSummary) -> some View {
    let marks = summary.lastSevenDays
    return HStack(spacing: 6) {
      ForEach(Array(marks.enumerated()), id: \.offset) { index, mark in
        Text(dayLetter(index: index, count: marks.count))
          .font(.system(size: 11, weight: index == marks.count - 1 ? .bold : .medium))
          .frame(maxWidth: .infinity, minHeight: 24)
          .foregroundStyle(mark == .done ? Color.white : SerenityPalette.textSecondary)
          .background(fill(mark), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(mark == .open ? SerenityPalette.textSecondary : Color.clear, lineWidth: 1))
      }
    }
    .padding(.leading, summary.isScheduledToday ? 34 : 0)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Last seven days: \(marks.filter { $0 == .done }.count) done")
  }

  /// The strip ends on today, so letters count back from today's weekday.
  private func dayLetter(index: Int, count: Int) -> String {
    let calendar = Calendar.current
    let day = calendar.date(byAdding: .day, value: index - (count - 1), to: RoutineDay.current()) ?? Date()
    let weekday = calendar.component(.weekday, from: day)
    return String(RoutineSchedule.shortWeekdaySymbol(weekday).prefix(1))
  }

  private func fill(_ mark: RoutineDayMark) -> Color {
    switch mark {
    case .done: return SerenityPalette.routineAccent
    case .skipped: return SerenityPalette.attention.opacity(0.25)
    case .missed: return SerenityPalette.border.opacity(0.6)
    case .open: return Color.clear
    case .off: return SerenityPalette.thinBorder.opacity(0.5)
    }
  }

  private func actions(_ summary: RoutineSummary) -> [SerenitySwipeAction] {
    var actions: [SerenitySwipeAction] = []
    if summary.isScheduledToday {
      let skipped = summary.today == .skipped
      actions.append(SerenitySwipeAction(id: "skip", title: skipped ? "Undo skip" : "Not today", systemImage: "moon.zzz", tint: SerenityPalette.attention) {
        PhoneHaptics.tick()
        Task { await appState.toggleRoutineSkip(id: summary.routine.id) }
      })
    }
    actions.append(SerenitySwipeAction(id: "edit", title: "Edit", systemImage: "pencil", tint: SerenityPalette.accent) {
      editorTarget = PhoneRoutineEditorTarget(routine: summary.routine)
    })
    return actions
  }
}
#endif
