import SwiftUI

enum DayPlanText {
  static func range(_ start: Date, _ end: Date) -> String {
    let style = Date.FormatStyle.dateTime.hour().minute()
    return "\(start.formatted(style))–\(end.formatted(style))"
  }

  static func bookAll(_ count: Int) -> String {
    switch count {
    case 1: return "Book it"
    case 2: return "Book both"
    default: return "Book all"
    }
  }
}

/// "2 focus blocks fit between your meetings", with Dismiss and Book, above or inside today's plan.
struct FocusProposalsCard: View {
  @EnvironmentObject private var appState: AppState
  let proposals: [FocusProposal]
  var compact = false

  var body: some View {
    let tint = SerenityPalette.accent
    VStack(alignment: .leading, spacing: compact ? 10 : 0) {
      if compact {
        Text(proposals.count == 1 ? "A focus block fits today" : "\(proposals.count) focus blocks fit today")
          .font(.system(size: 15, weight: .semibold))
        ForEach(proposals) { proposal in
          VStack(alignment: .leading, spacing: 2) {
            Text(proposal.title)
              .font(.system(size: 14, weight: .semibold))
              .lineLimit(1)
            Text(phoneWhen(proposal))
              .font(.system(size: 12))
              .foregroundStyle(SerenityPalette.textSecondary)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
          .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .strokeBorder(tint.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
          )
        }
        HStack(spacing: 8) {
          Button { appState.dismissDayPlan() } label: {
            Text("Not today").frame(maxWidth: .infinity)
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          Button { Task { await appState.bookFocus(proposals) } } label: {
            Text(DayPlanText.bookAll(proposals.count)).frame(maxWidth: .infinity)
          }
          .buttonStyle(SerenityPrimaryButtonStyle())
        }
      } else {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 12) {
            labels
            Spacer(minLength: 8)
            buttons
          }
          VStack(alignment: .leading, spacing: 10) {
            labels
            buttons
          }
        }
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(tint.opacity(0.30), lineWidth: 1))
  }

  private var labels: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(proposals.count == 1 ? "A focus block fits between your meetings" : "\(proposals.count) focus blocks fit between your meetings")
        .font(SerenityType.bodyMedium)
      Text("For your top tasks. Nothing is booked until you say so.")
        .font(SerenityType.scaledSystem(size: 13))
        .foregroundStyle(SerenityPalette.textSecondary)
    }
  }

  private var buttons: some View {
    HStack(spacing: 8) {
      Button("Dismiss") { appState.dismissDayPlan() }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
      Button(DayPlanText.bookAll(proposals.count)) { Task { await appState.bookFocus(proposals) } }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
    }
  }

  private func phoneWhen(_ proposal: FocusProposal) -> String {
    let range = DayPlanText.range(proposal.start, proposal.end)
    if let after = proposal.after { return "\(range) · after \(after)" }
    return "\(range) · \(proposal.reason.rawValue)"
  }
}

/// A meeting moved onto a booked block: Move it to the next slot, or Keep it.
struct FocusMoveCard: View {
  @EnvironmentObject private var appState: AppState
  let move: FocusMove

  var body: some View {
    let tint = SerenityPalette.attention
    VStack(alignment: .leading, spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        Text("\(move.meeting) now overlaps your focus block")
          .font(SerenityType.bodyMedium)
          .fixedSize(horizontal: false, vertical: true)
        Text("\(move.title) was \(DayPlanText.range(move.from.start, move.from.end)). Move it to \(DayPlanText.range(move.to.start, move.to.end))?")
          .font(SerenityType.scaledSystem(size: 13))
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: 8) {
        Spacer(minLength: 0)
        Button("Keep") { appState.keepFocusBlock(move) }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        Button("Move") { Task { await appState.applyFocusMove(move) } }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(tint.opacity(0.30), lineWidth: 1))
  }
}

/// A proposed block drawn dashed on the plan, with its own Book button.
struct GhostFocusBlock: View {
  @EnvironmentObject private var appState: AppState
  let proposal: FocusProposal

  var body: some View {
    let tint = SerenityPalette.accent
    VStack(alignment: .leading, spacing: 2) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text("Focus · \(proposal.title)")
          .font(SerenityType.bodyMedium)
          .foregroundStyle(SerenityPalette.textPrimary)
          .lineLimit(1)
        Spacer(minLength: 4)
        Button("Book") { Task { await appState.bookFocus([proposal]) } }
          .font(SerenityType.scaledSystem(size: 12, weight: .semibold))
          .foregroundStyle(SerenityPalette.primaryActionForeground)
          .padding(.horizontal, 10)
          .frame(height: 24)
          .background(SerenityPalette.primaryActionBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
          .buttonStyle(.plain)
          .hoverCursor(.pointingHand)
          .accessibilityLabel("Book focus for \(proposal.title)")
      }
      Text("\(DayPlanText.range(proposal.start, proposal.end)) · \(proposal.reason.rawValue)")
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
        .lineLimit(1)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .strokeBorder(tint.opacity(0.65), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
    )
  }
}
