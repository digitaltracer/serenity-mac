import SwiftUI

/// Today's "Suggested": asks from Slack and GitHub, each with Dismiss and Add task.
struct TodaySuggestedCard: View {
  @EnvironmentObject private var appState: AppState
  var compact = false

  var body: some View {
    let items = appState.pendingSuggestions
    if !items.isEmpty {
      VStack(alignment: .leading, spacing: compact ? 4 : 12) {
        HStack(alignment: .firstTextBaseline) {
          Text("Suggested")
            .font(SerenityType.scaledSystem(size: 17, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
          Spacer(minLength: 8)
          Text(compact ? "\(items.count) new" : subtitle(items))
            .font(SerenityType.scaledSystem(size: 12))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
          if index > 0 {
            Divider().overlay(SerenityPalette.thinBorder)
          }
          if compact {
            compactRow(item)
          } else {
            row(item)
          }
        }
      }
      .padding(compact ? EdgeInsets(top: 14, leading: 16, bottom: 6, trailing: 16) : EdgeInsets(top: 18, leading: 18, bottom: 18, trailing: 18))
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(SerenityPalette.thinBorder, lineWidth: 1))
    }
  }

  private func subtitle(_ items: [Suggestion]) -> String {
    guard let oldest = items.map(\.createdAt).min() else { return "" }
    if Calendar.current.isDateInToday(oldest) { return "Aimed at you today" }
    return "Aimed at you since \(oldest.formatted(.dateTime.weekday(.wide)))"
  }

  private func chip(_ source: Suggestion.Source) -> some View {
    Text(source == .slack ? "SLACK" : "GITHUB")
      .font(SerenityType.scaledSystem(size: 10, weight: .bold))
      .tracking(0.3)
      .foregroundStyle(source == .slack ? SerenityPalette.accent : SerenityPalette.textSecondary)
      .padding(.horizontal, 6)
      .padding(.vertical, 2)
      .background(
        (source == .slack ? SerenityPalette.accent : SerenityPalette.textSecondary).opacity(0.14),
        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
      )
  }

  private func dueText(_ item: Suggestion) -> String? {
    guard let due = item.due else { return nil }
    let text = SerenityDateText.due(due)
    return "Due \(["Today", "Tomorrow", "Yesterday"].contains(text) ? text.lowercased() : text)"
  }

  private func row(_ item: Suggestion) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        chip(item.source)
        Text(item.place)
          .font(SerenityType.scaledSystem(size: 12))
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
      }
      Text(item.title)
        .font(SerenityType.bodyMedium)
        .fixedSize(horizontal: false, vertical: true)
      if let quote = item.quote {
        Text(quote)
          .font(SerenityType.scaledSystem(size: 13))
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(3)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: 8) {
        if let due = dueText(item) {
          Text(due)
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        Spacer(minLength: 0)
        Button("Dismiss") { Task { await appState.dismissSuggestion(item) } }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        Button("Add task") { Task { await appState.acceptSuggestion(item) } }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)
      }
      .padding(.top, 2)
    }
  }

  private func compactRow(_ item: Suggestion) -> some View {
    HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        Text("\(item.source == .slack ? "SLACK" : "GITHUB") · \(item.place.components(separatedBy: " · ").first ?? item.place)")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
        Text(item.title)
          .font(.system(size: 15, weight: .medium))
          .lineLimit(2)
        if let due = dueText(item) {
          Text(due)
            .font(.system(size: 12))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
      Spacer(minLength: 4)
      Button { Task { await appState.dismissSuggestion(item) } } label: {
        Image(systemName: "xmark")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Dismiss \(item.title)")
      Button { Task { await appState.acceptSuggestion(item) } } label: {
        Image(systemName: "plus")
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(SerenityPalette.primaryActionForeground)
          .frame(width: 36, height: 36)
          .background(SerenityPalette.primaryActionBackground, in: Circle())
          .frame(width: 44, height: 44)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Add \(item.title)")
    }
    .padding(.vertical, 6)
  }
}

/// Today's "Slipping": a task that keeps moving, or a goal behind pace mid-week, each with its next step.
struct TodaySlippingCard: View {
  @EnvironmentObject private var appState: AppState
  var compact = false
  let onSplit: (TaskEntity) -> Void

  var body: some View {
    let tasks = appState.slippingTasks()
    let goals = appState.catchUps()
    if !tasks.isEmpty || !goals.isEmpty {
        VStack(alignment: .leading, spacing: 12) {
          Text(compact ? "SLIPPING" : "Slipping")
            .font(compact ? .system(size: 11, weight: .semibold) : SerenityType.scaledSystem(size: 17, weight: .semibold))
            .tracking(compact ? 0.9 : 0)
            .foregroundStyle(compact ? SerenityPalette.attention : SerenityPalette.textPrimary)
            .accessibilityAddTraits(.isHeader)
          ForEach(tasks.prefix(compact ? 1 : 3)) { item in
            block(
              title: item.task.title,
              reason: "Moved \(item.moves) times since \(item.since.formatted(.dateTime.day().month(.abbreviated))).",
              actions: [
                ("Split it", false, {
                  appState.splitSlippingTask(item)
                  onSplit(item.task)
                }),
                ("Book 45 min", true, { Task { await appState.bookSlippingFocus(item) } }),
                (compact ? "Drop" : "Drop it", false, { Task { await appState.dropSlippingTask(item) } }),
              ]
            )
          }
          ForEach(goals.prefix(compact ? 1 : 2)) { goal in
            block(
              title: goal.title,
              reason: goal.reason,
              actions: [
                ("Book 30 min tonight", true, { Task { await appState.bookCatchUp(goal) } }),
                ("Not now", false, { appState.skipCatchUp(goal) }),
              ]
            )
          }
        }
        .padding(compact ? 16 : 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(SerenityPalette.thinBorder, lineWidth: 1))
    }
  }

  private func block(title: String, reason: String, actions: [(String, Bool, () -> Void)]) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(SerenityType.bodyMedium)
          .fixedSize(horizontal: false, vertical: true)
        Text(reason)
          .font(SerenityType.scaledSystem(size: 13))
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: 6) {
        ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
          Button(action.0, action: action.2)
            .buttonStyle(SerenityPillButtonStyle(selected: action.1))
            .hoverCursor(.pointingHand)
        }
      }
    }
  }
}
