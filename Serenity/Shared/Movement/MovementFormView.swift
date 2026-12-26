import SwiftUI

/// A movement on its stage with its common mistakes. The solid body always does the right form;
/// a mistake is a faint ghost, and the label says which is which.
struct MovementFormView: View {
  let movement: MovementEntry
  var kg: Double?
  var height: CGFloat = 350

  @State private var chosen: MovementMistake?

  var body: some View {
    let ghosts = movement.mistakes.filter(\.hasGhost), spoken = movement.mistakes.filter { !$0.hasGhost }
    VStack(alignment: .leading, spacing: 10) {
      MovementView(clip: movement.id, kg: kg, mistake: chosen)
        .frame(height: height)
        .overlay(alignment: .bottom) { if let chosen { MovementMistakeLabel(mistake: chosen) } }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
      if !ghosts.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          Text("Mistakes to avoid")
            .font(SerenityType.scaledSystem(size: 12.5, weight: .medium))
            .foregroundStyle(SerenityPalette.textSecondary)
          SerenityFlowLayout(spacing: 6) {
            chip("Off", nil)
            ForEach(ghosts) { chip($0.label, $0) }
          }
        }
      }
      if !spoken.isEmpty {
        Text((ghosts.isEmpty ? "Avoid: " : "Also avoid: ") + spoken.map { Self.lowercased($0.label) }.joined(separator: ", ") + ".")
          .font(SerenityType.scaledSystem(size: 12.5, weight: .regular))
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .onChange(of: movement.id) { _, _ in chosen = nil }
  }

  private func chip(_ title: String, _ mistake: MovementMistake?) -> some View {
    Button(title) { chosen = mistake }
      .buttonStyle(WorkoutChipStyle(selected: chosen == mistake))
      .accessibilityAddTraits(chosen == mistake ? .isSelected : [])
      .accessibilityHint(mistake == nil ? "" : "Shows this mistake as a faint outline behind the right form")
  }

  private static func lowercased(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }
}

/// Says which body to follow while a mistake's ghost is showing.
struct MovementMistakeLabel: View {
  let mistake: MovementMistake

  var body: some View {
    HStack(spacing: 6) {
      key("Do this", SerenityPalette.textPrimary, Capsule().fill(LinearGradient(colors: [Color(white: 0.62), Color(white: 0.38)], startPoint: .leading, endPoint: .trailing)))
      key("Avoid: \(mistake.label.prefix(1).lowercased() + mistake.label.dropFirst())", SerenityPalette.textSecondary, Capsule().strokeBorder(SerenityPalette.textSecondary.opacity(0.6), lineWidth: 1))
    }
    .padding(10)
    .accessibilityElement(children: .combine)
  }

  private func key(_ text: String, _ color: Color, _ mark: some View) -> some View {
    HStack(spacing: 7) {
      mark.frame(width: 9, height: 17)
      Text(text)
        .font(SerenityType.scaledSystem(size: 13, weight: .medium))
        .foregroundStyle(color)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
    .padding(.horizontal, 9)
    .padding(.vertical, 5)
    .background(SerenityPalette.panelBackground.opacity(0.8), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
  }
}
