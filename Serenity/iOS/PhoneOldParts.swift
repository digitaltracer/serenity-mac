#if os(iOS)
import SwiftUI

// What the screens still in the old look share. Goes with the last of them.

/// A phone card: rounded panel with a hairline border.
struct PhoneCard<Content: View>: View {
  var padding = EdgeInsets(top: 14, leading: 16, bottom: 6, trailing: 16)
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      content
    }
    .padding(padding)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
  }
}

struct PhoneCardHeader<Trailing: View>: View {
  let title: String
  @ViewBuilder var trailing: Trailing

  var body: some View {
    HStack(alignment: .center) {
      Text(title)
        .font(.system(size: 17, weight: .semibold))
        .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 8)
      trailing
    }
    .frame(minHeight: 44)
  }
}

/// A 44pt tick target around a drawn box.
struct PhoneTick: View {
  let isOn: Bool
  var round = false
  let label: String
  let action: () -> Void

  var body: some View {
    Button {
      PhoneHaptics.tick()
      action()
    } label: {
      SerenityCheckbox(isOn: isOn, size: 24, style: round ? .routine : .task)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.leading, -10)
    .accessibilityLabel(label)
    .accessibilityAddTraits(isOn ? [.isSelected] : [])
  }
}

struct PhoneRowDivider: View {
  var body: some View {
    Rectangle()
      .fill(SerenityPalette.thinBorder)
      .frame(height: 1)
  }
}

/// A task with a tick, its project, and swipe to tomorrow, next week or delete.
struct PhoneTaskRow: View {
  @EnvironmentObject private var appState: AppState
  let task: TaskEntity
  @Binding var openRowID: String?
  var onOpen: ((TaskEntity) -> Void)?

  var body: some View {
    HStack(spacing: 6) {
      PhoneTick(isOn: task.completed, label: task.completed ? "Mark incomplete: \(task.title)" : "Mark complete: \(task.title)") {
        Task { await appState.toggleTaskCompletion(id: task.id) }
      }
      VStack(alignment: .leading, spacing: 1) {
        Text(task.title)
          .font(.system(size: 15, weight: .medium))
          .strikethrough(task.completed, color: SerenityPalette.textSecondary)
          .foregroundStyle(task.completed ? SerenityPalette.textSecondary : SerenityPalette.textPrimary)
          .lineLimit(2)
        if let meta = appState.phoneTaskMeta(task) {
          Text(meta)
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
            .lineLimit(1)
        }
      }
      .padding(.vertical, 8)
      Spacer(minLength: 0)
    }
    .frame(minHeight: 56)
    .contentShape(Rectangle())
    .onTapGesture { onOpen?(task) }
    .serenitySwipeActions(rowID: task.id, openRowID: $openRowID, actions: swipeActions)
  }

  private var swipeActions: [SerenitySwipeAction] {
    let calendar = Calendar.current
    let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? Date()
    let nextWeek = PhoneTaskList.nextWeek()
    let deleted = task
    // Done is the tick on the row itself, so the swipe keeps to moving and deleting.
    return [
      SerenitySwipeAction(id: "tomorrow", title: "Tomorrow", systemImage: "sunrise", tint: SerenityPalette.accent) {
        Task { await appState.scheduleTask(id: task.id, on: tomorrow) }
      },
      SerenitySwipeAction(id: "week", title: "Next week", systemImage: "calendar", tint: Color.gray) {
        Task { await appState.scheduleTask(id: task.id, on: nextWeek) }
      },
      SerenitySwipeAction(id: "delete", title: "Delete", systemImage: "trash", tint: Color.red) {
        PhoneHaptics.warning()
        Task {
          await appState.deleteTask(id: deleted.id)
          appState.offerUndo("Deleted “\(deleted.title)”") { [weak appState] in
            await appState?.restoreTask(deleted)
          }
        }
      },
    ]
  }
}

struct PhoneRoutineDots: View {
  let marks: [RoutineDayMark]

  var body: some View {
    HStack(spacing: 3) {
      ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
        RoundedRectangle(cornerRadius: 2, style: .continuous)
          .fill(color(mark))
          .overlay(RoundedRectangle(cornerRadius: 2).stroke(mark == .open ? SerenityPalette.textSecondary : Color.clear, lineWidth: 1))
          .frame(width: 8, height: 8)
      }
    }
    .accessibilityHidden(true)
  }

  private func color(_ mark: RoutineDayMark) -> Color {
    switch mark {
    case .done: return SerenityPalette.routineAccent
    case .skipped: return SerenityPalette.attention.opacity(0.7)
    case .missed: return SerenityPalette.border
    case .open: return Color.clear
    case .off: return SerenityPalette.thinBorder
    }
  }
}

extension RoutineSummary {
  /// "Morning · 5 a week".
  var phoneMeta: String {
    let time: String
    switch routine.timeOfDay {
    case .morning: time = "Morning"
    case .afternoon: time = "Afternoon"
    case .evening: time = "Evening"
    case .anytime: time = "Any time"
    }
    return "\(time) · \(routine.schedule.title)"
  }
}

/// Today's top three, picked from open tasks the way the evening shutdown picks tomorrow's.
struct PhoneTopThreePicker: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss
  @State private var picks: [String] = []

  var body: some View {
    let candidates = appState.tasks
      .filter { !$0.completed }
      .sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
    NavigationStack {
      List {
        ForEach(candidates.prefix(12)) { task in
          let picked = picks.contains(task.id)
          Button {
            PhoneHaptics.selection()
            if let index = picks.firstIndex(of: task.id) {
              picks.remove(at: index)
            } else if picks.count < 3 {
              picks.append(task.id)
            }
          } label: {
            HStack(spacing: 12) {
              SerenityCheckbox(isOn: picked, size: 22)
              Text(task.title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(SerenityPalette.textPrimary)
                .lineLimit(2)
              Spacer(minLength: 4)
              if let due = task.dueDate {
                Text(SerenityDateText.due(due))
                  .font(.system(size: 13))
                  .foregroundStyle(SerenityPalette.textSecondary)
              }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(!picked && picks.count >= 3)
          .accessibilityAddTraits(picked ? [.isSelected] : [])
        }
      }
      .navigationTitle("Today's top three")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            let chosen = picks
            Task {
              await appState.setTopThree(taskIDs: chosen, for: Date())
              dismiss()
            }
          }
        }
      }
    }
    .presentationDragIndicator(.visible)
    .onAppear { picks = appState.topThreeTasks().map(\.id) }
  }
}

extension AppState {
  /// "Serenity 1.0 · due Thu", or nil when there is nothing worth a second line.
  func phoneTaskMeta(_ task: TaskEntity, now: Date = Date()) -> String? {
    var parts: [String] = []
    if let projectId = task.projectId, let project = projects.first(where: { $0.id == projectId }) {
      parts.append(project.name)
    }
    if let due = task.dueDate, !Calendar.current.isDate(due, inSameDayAs: now) {
      parts.append(SerenityDateText.due(due, now: now))
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }
}

extension AppState {
  /// Logs a check-in and offers Undo, which removes that one check-in.
  func phoneQuickLog(_ report: GoalReport, amount: Double, note: String? = nil) async {
    let before = Set((goals.first { $0.id == report.goal.id }?.config.checkIns ?? []).map(\.id))
    await checkInGoal(id: report.goal.id, amount: amount, note: note)
    guard let added = goals.first(where: { $0.id == report.goal.id })?.config.checkIns?.first(where: { !before.contains($0.id) }) else { return }
    PhoneHaptics.success()
    offerUndo(amount == 0 ? "Logged on \(report.goal.title)" : "Logged \(report.amountPhrase(amount)) on \(report.goal.title)") { [weak self] in
      await self?.removeGoalCheckIn(goalID: report.goal.id, checkInID: added.id)
    }
  }
}
#endif
