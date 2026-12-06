#if os(iOS)
import SwiftUI

/// Tasks captured without a date, one at a time: say when you'll do it and the next one comes up.
struct PhoneInboxSheet: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss

  private struct LastChoice {
    let taskID: String
    let message: String
    let completed: Bool
  }

  @State private var lastChoice: LastChoice?
  @State private var otherDay = Snooze.tomorrow()
  @State private var pickingDay = false
  @State private var confirmDelete = false

  var body: some View {
    let tasks = appState.inboxTasks
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          if let task = tasks.first {
            Text("You captured these without a date, so they won't come up on any day until you pick one.")
              .font(SerenityType.body)
              .foregroundStyle(SerenityPalette.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
            card(task, remaining: tasks.count)
          } else {
            empty
          }
          if let lastChoice {
            HStack {
              Text(lastChoice.message)
                .font(SerenityType.body)
                .foregroundStyle(SerenityPalette.textSecondary)
              Spacer()
              Button("Undo") { undo(lastChoice) }
                .font(SerenityType.bodyMedium)
                .frame(minHeight: 44)
            }
          }
        }
        .padding(20)
      }
      .navigationTitle("New tasks")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
        }
      }
    }
    .presentationDetents([.large])
    .presentationDragIndicator(.visible)
  }

  private func card(_ task: TaskEntity, remaining: Int) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      VStack(alignment: .leading, spacing: 6) {
        Text(remaining == 1 ? "Last one" : "\(remaining) to go")
          .font(.system(size: 12, weight: .semibold))
          .textCase(.uppercase)
          .tracking(0.8)
          .foregroundStyle(SerenityPalette.textSecondary)
        Text(task.title)
          .font(.system(size: 22, weight: .semibold))
          .fixedSize(horizontal: false, vertical: true)
        Text(meta(task))
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      VStack(alignment: .leading, spacing: 10) {
        Text("When will you do it?")
          .font(.system(size: 15, weight: .semibold))
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
          dayButton("Today", detail: nil, task: task, day: Calendar.current.startOfDay(for: Date()))
          dayButton("Tomorrow", detail: Snooze.tomorrow().formatted(.dateTime.weekday(.abbreviated)), task: task, day: Snooze.tomorrow())
          dayButton("Next week", detail: nextWeek.formatted(.dateTime.weekday(.abbreviated).day()), task: task, day: nextWeek)
          choiceButton("Someday", detail: "No date, not in the way") {
            choose(task, message: "Kept for someday") { await appState.keepTaskForSomeday(id: task.id) }
          }
        }
        if pickingDay {
          DatePicker("Another day", selection: $otherDay, in: Date()..., displayedComponents: .date)
            .datePickerStyle(.graphical)
          Button("Use \(otherDay.formatted(.dateTime.weekday(.wide).day().month(.wide)))") {
            let day = otherDay
            pickingDay = false
            choose(task, message: "Moved to \(day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))") {
              await appState.scheduleTask(id: task.id, on: day)
            }
          }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .frame(maxWidth: .infinity)
        } else {
          Button("Another day…") { pickingDay = true }
            .font(SerenityType.bodyMedium)
            .frame(minHeight: 44)
        }
      }

      Rectangle().fill(SerenityPalette.thinBorder).frame(height: 1)

      HStack(spacing: 10) {
        Menu {
          Button("No project") { Task { await appState.setTaskProject(id: task.id, projectID: nil) } }
          ForEach(appState.projects.filter { !$0.archived }) { project in
            Button(project.name) { Task { await appState.setTaskProject(id: task.id, projectID: project.id) } }
          }
        } label: {
          Label(projectName(task) ?? "Add to a project", systemImage: "folder")
            .font(SerenityType.bodyMedium)
            .lineLimit(1)
        }
        Spacer(minLength: 8)
        Button {
          choose(task, message: "Marked done", completed: true) { await appState.toggleTaskCompletion(id: task.id) }
        } label: {
          Image(systemName: "checkmark.circle")
            .font(.system(size: 20))
            .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Already done")
        Button(role: .destructive) {
          confirmDelete = true
        } label: {
          Image(systemName: "trash")
            .font(.system(size: 18))
            .foregroundStyle(.red)
            .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Delete")
        .confirmationDialog("Delete “\(task.title)”?", isPresented: $confirmDelete, titleVisibility: .visible) {
          Button("Delete task", role: .destructive) {
            lastChoice = nil
            Task { await appState.deleteTask(id: task.id) }
          }
        }
      }
    }
    .padding(18)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
  }

  private var nextWeek: Date {
    PhoneTaskList.nextWeek()
  }

  private func dayButton(_ title: String, detail: String?, task: TaskEntity, day: Date) -> some View {
    choiceButton(title, detail: detail) {
      choose(task, message: title == "Today" ? "Moved to today" : "Moved to \(title.lowercased())") {
        await appState.scheduleTask(id: task.id, on: day)
      }
    }
  }

  private func choiceButton(_ title: String, detail: String?, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 2) {
        Text(title)
          .font(.system(size: 16, weight: .semibold))
        if let detail {
          Text(detail)
            .font(.system(size: 12))
            .foregroundStyle(SerenityPalette.textSecondary)
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, minHeight: 56)
      .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
      .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    .buttonStyle(.plain)
  }

  private var empty: some View {
    VStack(spacing: 10) {
      Image(systemName: "checkmark.circle")
        .font(.system(size: 40))
        .foregroundStyle(SerenityPalette.routineAccent)
      Text("Every task has a day")
        .font(.system(size: 20, weight: .semibold))
      Text("New captures without a date will show up here.")
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
        .multilineTextAlignment(.center)
      Button("Done") { dismiss() }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .padding(.top, 6)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 40)
  }

  private func meta(_ task: TaskEntity) -> String {
    let when = SerenityDateText.elapsed(task.createdAt)
    var parts = ["Captured \(when.prefix(1).lowercased() + when.dropFirst())"]
    if let project = projectName(task) { parts.append(project) }
    return parts.joined(separator: " · ")
  }

  private func projectName(_ task: TaskEntity) -> String? {
    task.projectId.flatMap { id in appState.projects.first { $0.id == id }?.name }
  }

  private func choose(_ task: TaskEntity, message: String, completed: Bool = false, _ action: @escaping () async -> Void) {
    PhoneHaptics.tick()
    lastChoice = LastChoice(taskID: task.id, message: message, completed: completed)
    pickingDay = false
    Task { await action() }
  }

  /// Puts the task back with no day; a completed one is reopened.
  private func undo(_ choice: LastChoice) {
    lastChoice = nil
    Task {
      if choice.completed {
        await appState.toggleTaskCompletion(id: choice.taskID)
      } else {
        await appState.scheduleTask(id: choice.taskID, on: nil)
      }
    }
  }
}
#endif
