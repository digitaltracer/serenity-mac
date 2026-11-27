#if os(iOS)
import SwiftUI

/// ActionHub as plain lists. Boards and project setup stay on the Mac.
struct PhoneTasksView: View {
  @EnvironmentObject private var appState: AppState
  @State private var list: PhoneTaskList = .today
  @State private var openRowID: String?
  @State private var editorDraft: TaskEditorDraft?
  @State private var openProjectID: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        Text("Tasks")
          .font(.system(size: 34, weight: .bold))
          .accessibilityAddTraits(.isHeader)
        picker
        content
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
    }
    .refreshable { await appState.refreshCoreWorkflowData() }
    .onAppear { Task { await appState.refreshCoreWorkflowData() } }
    .sheet(item: $editorDraft) { draft in
      PhoneTaskEditorSheet(draft: draft)
        .environmentObject(appState)
    }
    .navigationDestination(item: $openProjectID) { id in
      PhoneProjectTasksView(projectID: id, onOpen: { editorDraft = TaskEditorDraft(task: $0) })
        .background { SerenityDetailBackground() }
        .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: PhoneTabBarMetrics.reserved) }
    }
  }

  private var picker: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(PhoneTaskList.allCases) { item in
          let selected = item == list
          let count = item == .projects ? appState.projects.filter { !$0.archived }.count : item.tasks(from: appState.tasks).filter { !$0.completed }.count
          Button {
            PhoneHaptics.selection()
            list = item
          } label: {
            Text(count > 0 ? "\(item.title) \(count)" : item.title)
              .font(.system(size: 14, weight: .semibold))
              .padding(.horizontal, 14)
              .frame(minHeight: 36)
              .foregroundStyle(selected ? SerenityPalette.primaryActionForeground : SerenityPalette.textPrimary)
              .background(selected ? SerenityPalette.primaryActionBackground : SerenityPalette.panelBackground, in: Capsule())
              .overlay(Capsule().stroke(selected ? Color.clear : SerenityPalette.border, lineWidth: 1))
          }
          .buttonStyle(.plain)
          .frame(minHeight: 44)
          .accessibilityAddTraits(selected ? [.isSelected] : [])
        }
      }
    }
  }

  @ViewBuilder
  private var content: some View {
    switch list {
    case .projects:
      projects
    case .upcoming:
      let groups = PhoneTaskList.groupedByDay(list.tasks(from: appState.tasks))
      if groups.isEmpty {
        empty("Nothing scheduled after today.")
      }
      ForEach(groups, id: \.day) { group in
        PhoneCard {
          PhoneCardHeader(title: group.day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))) { EmptyView() }
          rows(group.tasks)
        }
      }
    default:
      let tasks = list.tasks(from: appState.tasks)
      if list == .inbox, !tasks.isEmpty {
        Button("Sort them one at a time") { appState.isInboxTriagePresented = true }
          .buttonStyle(SerenitySecondaryButtonStyle())
      }
      if tasks.isEmpty {
        empty(emptyText)
      } else {
        PhoneCard {
          rows(tasks, first: true)
        }
      }
    }
  }

  private var emptyText: String {
    switch list {
    case .inbox: return "Inbox zero. New captures without a day land here."
    case .today: return "Nothing due today."
    case .someday: return "Nothing kept for someday."
    default: return ""
    }
  }

  private func rows(_ tasks: [TaskEntity], first: Bool = false) -> some View {
    ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
      if !(first && index == 0) { PhoneRowDivider() }
      PhoneTaskRow(task: task, openRowID: $openRowID, onOpen: { editorDraft = TaskEditorDraft(task: $0) })
    }
  }

  private var projects: some View {
    let active = appState.projects.filter { !$0.archived }
    return Group {
      if active.isEmpty {
        empty("No projects yet. Set them up on the Mac.")
      } else {
        PhoneCard {
          ForEach(Array(active.enumerated()), id: \.element.id) { index, project in
            if index > 0 { PhoneRowDivider() }
            let open = appState.tasks.filter { $0.projectId == project.id && !$0.completed }.count
            Button {
              openProjectID = project.id
            } label: {
              HStack {
                Text(project.name)
                  .font(.system(size: 15, weight: .medium))
                  .foregroundStyle(SerenityPalette.textPrimary)
                Spacer()
                Text(open == 1 ? "1 open" : "\(open) open")
                  .font(.system(size: 13))
                  .foregroundStyle(SerenityPalette.textSecondary)
                Image(systemName: "chevron.right")
                  .font(.system(size: 12, weight: .semibold))
                  .foregroundStyle(SerenityPalette.textSecondary)
              }
              .frame(minHeight: 52)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
        }
      }
    }
  }

  private func empty(_ text: String) -> some View {
    Text(text)
      .font(SerenityType.body)
      .foregroundStyle(SerenityPalette.textSecondary)
      .padding(.vertical, 12)
  }
}

private struct PhoneProjectTasksView: View {
  @EnvironmentObject private var appState: AppState
  let projectID: String
  let onOpen: (TaskEntity) -> Void
  @State private var openRowID: String?

  var body: some View {
    let project = appState.projects.first { $0.id == projectID }
    let tasks = appState.tasks
      .filter { $0.projectId == projectID }
      .sorted { lhs, rhs in
        if lhs.completed != rhs.completed { return !lhs.completed }
        return (lhs.dueDate ?? .distantFuture) < (rhs.dueDate ?? .distantFuture)
      }
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        if let description = project?.description, !description.isEmpty {
          Text(description)
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        if tasks.isEmpty {
          Text("No tasks in this project.")
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
        } else {
          PhoneCard {
            ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
              if index > 0 { PhoneRowDivider() }
              PhoneTaskRow(task: task, openRowID: $openRowID, onOpen: onOpen)
            }
          }
        }
      }
      .padding(16)
    }
    .navigationTitle(project?.name ?? "Project")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(.visible, for: .navigationBar)
  }
}

/// The shared task editor in a sheet: read, rename, retime, tick subtasks.
struct PhoneTaskEditorSheet: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss
  @State var draft: TaskEditorDraft

  var body: some View {
    NavigationStack {
      TaskEditorView(
        draft: $draft,
        availableProjects: appState.projects.filter { !$0.archived },
        onCancel: { dismiss() },
        onSave: {
          let saved = await appState.updateTask(
            id: draft.id,
            title: draft.title,
            description: draft.description,
            priority: draft.priority,
            dueDate: draft.hasDueDate ? draft.dueDate : nil,
            projectID: draft.selectedProjectID,
            tags: draft.savedTags,
            subtasks: draft.savedSubtasks,
            recurring: draft.savedRecurrence
          )
          if saved { dismiss() }
          return saved
        }
      )
    }
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
    .interactiveDismissDisabled(draft.isDirty)
  }
}
#endif
