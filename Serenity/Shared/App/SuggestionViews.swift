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
