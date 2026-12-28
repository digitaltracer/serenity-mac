import SwiftUI
import Charts
import LocalAuthentication
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

struct SerenityAppScene: View {
  @ObservedObject var appState: AppState
  /// Keeps the lock screen up for a moment after unlocking, so its tick is seen before it fades.
  @State private var lockScreenLingers = false
#if os(iOS)
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
#endif

  var body: some View {
    ZStack {
      if !appState.isLockOverlayVisible {
        appContent
          .safeAreaInset(edge: .top, spacing: 0) {
            if appState.backendSelectionState.activeProfileUnavailable {
              BackendUnavailableBanner()
            }
          }
      }
      if appState.isLockOverlayVisible || lockScreenLingers {
        LocalLockOverlayView()
          .allowsHitTesting(appState.isLockOverlayVisible)
          .transition(.opacity)
          .zIndex(1)
      }
    }
    .onChange(of: appState.isLockOverlayVisible, initial: true) { _, locked in
      if locked {
        lockScreenLingers = true
      } else if lockScreenLingers {
        withAnimation(.easeOut(duration: 0.35).delay(0.45)) { lockScreenLingers = false }
      }
    }
    // Midnight and True Black share the dark appearance, so switching between them must rebuild for colors to re-resolve.
    .id(appState.themePreference.darkStyle)
    .environmentObject(appState)
    .environment(\.serenityCompactLayout, isCompactLayout)
    .groupBoxStyle(SerenityPanelGroupBoxStyle())
    .tint(SerenityPalette.accent)
    .foregroundStyle(SerenityPalette.textPrimary)
    .environment(\.calendar, .serenity)
    .preferredColorScheme(appState.themePreference.colorScheme)
    .onOpenURL { url in
      if url.scheme == "serenity" {
        appState.phoneDeepLink = url
      } else {
        GoogleCalendarConfiguration.handleSignInURL(url)
      }
    }
#if os(iOS)
    .overlay(alignment: .bottom) {
      if isCompactLayout, let message = appState.undoToast?.message ?? appState.activeToast?.message {
        PhoneMessageBar(message: message, undo: appState.undoToast.map { _ in { Task { await appState.performUndo() } } })
          .id(message)
          .padding(.horizontal, 20)
          .padding(.bottom, 78)
          .frame(maxHeight: .infinity, alignment: .bottom)
          .ignoresSafeArea(.keyboard, edges: .bottom)
          .transition(.opacity.combined(with: .offset(y: 12)))
      }
    }
    .animation(SerenityLook.Motion.ease(0.4), value: isCompactLayout ? appState.undoToast?.message ?? appState.activeToast?.message : nil)
#endif
    .alert(item: $appState.activeAlert) { alert in
      Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
    }
    .task {
      await bootstrap()
    }
    .onAppear {
      activateApplicationIfNeeded()
      AppLogger.info("Native shell loaded")
    }
  }

  @MainActor
  private func bootstrap() async {
    await appState.bootstrapOnce()
  }

  private func activateApplicationIfNeeded() {
#if os(macOS)
    // Opened at login: stay in the menu bar with no window.
    if LoginItem.shared.consumeLoginLaunch() {
      NSApp.setActivationPolicy(.accessory)
      DispatchQueue.main.async {
        NSApp.windows.filter { $0.canBecomeMain }.forEach { $0.close() }
      }
      return
    }
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
#endif
  }

  /// Only an iPhone-sized surface is compact. Regular-width iPad keeps the
  /// split view, so this is a size-class question rather than a platform one.
  private var isCompactLayout: Bool {
#if os(iOS)
    horizontalSizeClass == .compact
#else
    false
#endif
  }

  @ViewBuilder
  private var appContent: some View {
#if os(iOS)
    if isCompactLayout {
      SerenityPhoneTabShell()
    } else {
      DeskFrame().modifier(PadLinks())
    }
#else
    DeskFrame()
#endif
  }
}

extension AppThemePreference {
  var colorScheme: ColorScheme? {
    switch self {
    case .system:
      return nil
    case .light:
      return .light
    case .dark, .trueBlack:
      return .dark
    }
  }

  var topBarSymbol: String {
    switch self {
    case .system:
      return "desktopcomputer"
    case .light:
      return "sun.max"
    case .dark:
      return "moon"
    case .trueBlack:
      return "moon.fill"
    }
  }

  var moreRowDetail: String {
    title
  }
}

enum SerenityCursor {
  case arrow
  case iBeam
  case pointingHand
}

struct HoverCursorModifier: ViewModifier {
  let cursor: SerenityCursor

  func body(content: Content) -> some View {
#if os(macOS)
    if #available(macOS 13.0, *) {
      content
        .onContinuousHover { phase in
          switch phase {
          case .active:
            cursor.nativeCursor.set()
          case .ended:
            NSCursor.arrow.set()
          }
        }
    } else {
      content
        .onHover { hovering in
          if hovering {
            cursor.nativeCursor.set()
          } else {
            NSCursor.arrow.set()
          }
        }
    }
#else
    content
#endif
  }
}

extension View {
  func hoverCursor(_ cursor: SerenityCursor) -> some View {
    modifier(HoverCursorModifier(cursor: cursor))
  }
}

#if os(macOS)
extension SerenityCursor {
  var nativeCursor: NSCursor {
    switch self {
    case .arrow:
      return .arrow
    case .iBeam:
      return .iBeam
    case .pointingHand:
      return .pointingHand
    }
  }
}
#endif

private struct SerenityPanelGroupBoxStyle: GroupBoxStyle {
  func makeBody(configuration: Configuration) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      configuration.label
        .font(SerenityType.bodyLarge.weight(.semibold))
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)

      Divider()
        .overlay(SerenityPalette.thinBorder)

      configuration.content
        .padding(16)
    }
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }
}

#if os(iOS)
#endif

private extension AppSection {
  var subtitle: String {
    switch self {
    case .home:
      return "Your day at a glance"
    case .actionHub:
      return "Task and project control center"
    case .plan:
      return "The week ahead"
    case .journal:
      return "Capture notes, mood, and reflections"
    case .goals:
      return "Track progress against measurable targets"
    case .routines:
      return "Tick off today's habits. A day stays open until 3 AM"
    case .review:
      return "Last week against your usual one, with the evidence behind every finding"
    case .projects:
      return "Organize work across active initiatives"
    case .integrations:
      return "Manage external providers and sync health"
    case .standup:
      return "Build today's stand-up from what actually happened, then say it"
    case .settings:
      return "Appearance, AI provider, spend, app lock, and database controls"
    }
  }
}

/// The drafted-task confirmation for a /slack or /github capture, on Today on both platforms.
struct CaptureDraftPreviewCard: View {
  @EnvironmentObject private var appState: AppState
  let preview: CaptureDraftPreview
  /// Gets the typed line back so a near miss can be re-run.
  var onDiscard: (String) -> Void = { _ in }

  /// The confirmation surface for a command. Always shown, whatever the
  /// confidence: a drafted task is six lines long and cost a round trip, so
  /// reading it before it is written is the point.
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        Label(
          preview.drafts.count == 1 ? "Drafted task" : "\(preview.drafts.count) drafted tasks",
          systemImage: preview.kind == .slack ? "number" : "chevron.left.forwardslash.chevron.right"
        )
        .font(SerenityType.sectionTitle)
        .foregroundStyle(SerenityPalette.textPrimary)

        Spacer()

        if !preview.draftedByModel {
          Text("No AI key")
            .font(SerenityType.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(SerenityPalette.panelBackgroundRaised, in: Capsule())
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }

      ForEach(preview.drafts) { draft in
        captureDraftRow(draft)
      }

      HStack(spacing: 8) {
        Spacer()

        Button("Discard") {
          appState.discardPendingCaptureDraft()
          // The typed line comes back so a near miss can be re-run with one word
          // changed rather than pasted again.
          onDiscard(preview.typedText)
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)

        Button(saveButtonTitle(for: preview)) {
          Task { await appState.savePendingCaptureDraft() }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
      }
    }
    .padding(16)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  /// The badge states which task the draft would write to, so it is also where
  /// that decision is made: a match the user disagrees with becomes its own
  /// task without losing the draft. A draft that matched nothing has no second
  /// shape to offer, so it stays a plain label.
  @ViewBuilder
  private func draftKindControl(_ draft: CaptureDraft) -> some View {
    if draft.matchesExistingTask {
      HStack(spacing: 2) {
        draftKindSegment(.create, in: draft)
        draftKindSegment(.update, in: draft)
      }
      .padding(2)
      .background(SerenityPalette.panelBackground, in: Capsule())
      .overlay(Capsule().stroke(SerenityPalette.thinBorder, lineWidth: 1))
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Save this draft as")
    } else {
      Text("New task")
        .font(SerenityType.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(SerenityPalette.headerIconBackground, in: Capsule())
        .foregroundStyle(SerenityPalette.accent)
    }
  }

  private func draftKindSegment(_ kind: CaptureDraftKind, in draft: CaptureDraft) -> some View {
    let selected = draft.resolvedKind == kind

    return Button {
      appState.chooseCaptureDraftKind(kind, forDraftID: draft.id)
    } label: {
      Text(kind == .create ? "New task" : "Update")
        .font(SerenityType.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(selected ? SerenityPalette.accent : SerenityPalette.textSecondary)
        .background(selected ? SerenityPalette.headerIconBackground : Color.clear, in: Capsule())
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityAddTraits(selected ? [.isSelected] : [])
  }

  private func saveButtonTitle(for preview: CaptureDraftPreview) -> String {
    guard preview.drafts.count > 1 else {
      return preview.drafts.first?.resolvedKind == .update ? "Apply update" : "Save task"
    }
    return "Save \(preview.drafts.count) tasks"
  }

  private func captureDraftRow(_ draft: CaptureDraft) -> some View {
    let isUpdate = draft.resolvedKind == .update
    let payload = draft.resolvedPayload
    // A draft saved as new work is not about the task it matched, so nothing
    // below reads from that task any more.
    let target = isUpdate ? draft.targetTaskID.flatMap({ id in appState.tasks.first { $0.id == id } }) : nil

    return VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        // One paste can be part-new and part-already-tracked, so the badge sits
        // on every row rather than on the card.
        draftKindControl(draft)

        Text(payload.title ?? target?.title ?? "Untitled")
          .font(SerenityType.bodyLarge.weight(.semibold))
          .foregroundStyle(SerenityPalette.textPrimary)
          .fixedSize(horizontal: false, vertical: true)

        Spacer(minLength: 8)

        if draft.confidence > 0 {
          Text("\(Int(draft.confidence * 100))%")
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }

      let changes = DraftChanges.rows(
        payload: payload,
        isUpdate: isUpdate,
        target: target
      )
      if !changes.isEmpty {
        DraftChangeRowsView(rows: changes)
      }

      if let reason = draft.reason {
        Text(reason)
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      if !draft.sourceLabel.isEmpty {
        HStack(spacing: 6) {
          Text("from \(draft.sourceLabel)")
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)

          ForEach(Array(draft.sourceLinks.enumerated()), id: \.offset) { index, link in
            if let url = URL(string: link) {
              Link(destination: url) {
                Text("open\(draft.sourceLinks.count > 1 ? " \(index + 1)" : "")")
                  .font(SerenityType.caption)
                  .foregroundStyle(SerenityPalette.accent)
              }
              .hoverCursor(.pointingHand)
            }
          }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(12)
    .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
  }
}

/// The low-confidence AI capture to confirm before saving, on Today on both platforms.
struct AIQuickCapturePreviewCard: View {
  private static let quickCapturePreviewDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    return formatter
  }()

  @EnvironmentObject private var appState: AppState
  let preview: AIQuickCapturePreview
  var onSaved: () -> Void = {}

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        Label(previewTitle(for: preview.classification), systemImage: "sparkles")
          .font(SerenityType.sectionTitle)
          .foregroundStyle(SerenityPalette.textPrimary)

        Spacer()

        Text("\(Int(preview.classification.confidence * 100))%")
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      switch preview.classification.kind {
      case .tasks:
        VStack(alignment: .leading, spacing: 8) {
          ForEach(preview.classification.tasks) { task in
            aiQuickCaptureTaskPreviewRow(task)
          }
        }
      case .journal:
        if let journal = preview.classification.journal {
          aiQuickCaptureJournalPreview(journal)
        }
      }

      HStack {
        Spacer()
        Button("Cancel") {
          appState.discardPendingAIQuickCapturePreview()
        }
        .buttonStyle(.borderless)
        .foregroundStyle(SerenityPalette.textSecondary)
        .hoverCursor(.pointingHand)

        Button("Save") {
          Task {
            let saved = await appState.savePendingAIQuickCapturePreview()
            if saved {
              onSaved()
            }
          }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
      }
    }
    .padding(16)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }

  private func aiQuickCaptureTaskPreviewRow(_ task: AIQuickCaptureTaskDraft) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 8) {
        Image(systemName: "checkmark.circle")
          .foregroundStyle(SerenityPalette.accent)
        Text(task.title)
          .font(SerenityType.bodyLarge)
          .foregroundStyle(SerenityPalette.textPrimary)
          .lineLimit(2)
        Spacer()
        Text(task.priority.rawValue.capitalized)
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      let metadata = taskPreviewMetadata(task)
      if !metadata.isEmpty {
        Text(metadata.joined(separator: " · "))
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(2)
      }
    }
    .padding(10)
    .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
  }

  private func aiQuickCaptureJournalPreview(_ journal: AIQuickCaptureJournalDraft) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      if let title = journal.title, !title.isEmpty {
        Text(title)
          .font(SerenityType.bodyLarge)
          .foregroundStyle(SerenityPalette.textPrimary)
      }

      Text(journal.content)
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
        .lineLimit(5)

      let metadata = journalPreviewMetadata(journal)
      if !metadata.isEmpty {
        Text(metadata.joined(separator: " · "))
          .font(SerenityType.caption)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
    }
    .padding(10)
    .background(SerenityPalette.innerCardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
  }

  private func previewTitle(for classification: AIQuickCaptureClassification) -> String {
    switch classification.kind {
    case .tasks:
      return "Review \(classification.tasks.count) Task\(classification.tasks.count == 1 ? "" : "s")"
    case .journal:
      return "Review Journal Entry"
    }
  }

  private func taskPreviewMetadata(_ task: AIQuickCaptureTaskDraft) -> [String] {
    var metadata: [String] = []
    if let dueDate = task.dueDate {
      metadata.append(Self.quickCapturePreviewDateFormatter.string(from: dueDate))
    }
    if let projectName = projectName(for: task.projectId) {
      metadata.append(projectName)
    }
    if !task.tags.isEmpty {
      metadata.append(task.tags.map { "#\($0)" }.joined(separator: " "))
    }
    if !task.subtasks.isEmpty {
      metadata.append("\(task.subtasks.count) subtask\(task.subtasks.count == 1 ? "" : "s")")
    }
    return metadata
  }

  private func journalPreviewMetadata(_ journal: AIQuickCaptureJournalDraft) -> [String] {
    var metadata: [String] = []
    if let mood = journal.mood {
      metadata.append(mood.rawValue.capitalized)
    }
    if !journal.tags.isEmpty {
      metadata.append(journal.tags.map { "#\($0)" }.joined(separator: " "))
    }
    return metadata
  }

  private func projectName(for projectID: String?) -> String? {
    guard let projectID else { return nil }
    return appState.projects.first { $0.id == projectID }?.name
  }
}

/// One field a draft would change, rendered as before → after so a mis-targeted
/// update is visible before it is applied rather than after.
struct DraftChangeRow: Identifiable {
  let id = UUID()
  let label: String
  let before: String?
  let after: String
}

/// Shared by the Slack review inbox and the Home draft card. A second, subtly
/// different diff renderer is how two surfaces start disagreeing about what a
/// change looks like.
enum DraftChanges {
  static func rows(
    payload: SlackProposalPayload,
    isUpdate: Bool,
    target: TaskEntity?
  ) -> [DraftChangeRow] {
    var rows: [DraftChangeRow] = []

    if isUpdate, let title = payload.title, title != target?.title {
      rows.append(DraftChangeRow(label: "Title", before: target?.title, after: title))
    }

    if let dueDate = payload.dueDate {
      rows.append(
        DraftChangeRow(label: "Due", before: target?.dueDate.map(stamp), after: stamp(dueDate))
      )
    }

    if let priority = payload.priority, priority != target?.priority {
      rows.append(
        DraftChangeRow(
          label: "Priority",
          before: target?.priority.rawValue.capitalized,
          after: priority.rawValue.capitalized
        )
      )
    }

    switch payload.statusChange {
    case .completed:
      rows.append(DraftChangeRow(label: "Status", before: target == nil ? nil : "Open", after: "Done"))
    case .reopened:
      rows.append(DraftChangeRow(label: "Status", before: target == nil ? nil : "Done", after: "Open"))
    case .none:
      break
    }

    if !payload.subtasks.isEmpty {
      rows.append(
        DraftChangeRow(
          label: "Subtasks",
          before: nil,
          after: payload.subtasks.joined(separator: ", ")
        )
      )
    }

    if let description = payload.description, !isUpdate {
      rows.append(DraftChangeRow(label: "Notes", before: nil, after: description))
    }

    return rows
  }

  static func stamp(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "EEE d MMM yyyy"
    return formatter.string(from: date)
  }
}

struct DraftChangeRowsView: View {
  let rows: [DraftChangeRow]

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      ForEach(rows) { row in
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(row.label)
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
            .frame(width: 66, alignment: .leading)

          if let before = row.before {
            Text(before)
              .font(SerenityType.body)
              .foregroundStyle(SerenityPalette.textSecondary)
              .strikethrough()
            Image(systemName: "arrow.right")
              .font(SerenityType.caption)
              .foregroundStyle(SerenityPalette.textSecondary)
          }

          Text(row.after)
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }
}

/// How journal entries read in lists: Markdown rendered inline, stand-ups split into their items.
enum JournalPreview {
  struct StandupItem: Equatable {
    var label: String?
    var title: String
    var text: String
  }

  static let moods: [JournalMood] = [.happy, .excited, .neutral, .stressed, .sad]

  static func title(for mood: JournalMood) -> String {
    mood.rawValue.capitalized
  }

  static func color(for mood: JournalMood) -> Color {
    switch mood {
    case .happy: return SerenityPalette.routineAccent
    case .neutral: return SerenityPalette.textSecondary
    case .sad: return SerenityPalette.accent
    case .excited: return SerenityPalette.attention
    case .stressed: return Color.red.opacity(0.8)
    }
  }

  /// Block Markdown (headings, list and quote markers) flattened to one run of text, inline styles kept.
  static func inline(_ content: String) -> AttributedString {
    let flattened = flatten(plainLines(content))
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (try? AttributedString(markdown: flattened, options: options)) ?? AttributedString(flattened)
  }

  /// Lines run together; one without closing punctuation gets a dot so a heading doesn't merge into its paragraph.
  static func flatten(_ lines: [String]) -> String {
    lines.enumerated().reduce(into: "") { result, pair in
      guard pair.offset > 0 else { result = pair.element; return }
      let ends = result.last.map { ".!?:;,…".contains($0) } ?? true
      result += (ends ? " " : " · ") + pair.element
    }
  }

  static func plainLines(_ content: String) -> [String] {
    content.components(separatedBy: .newlines).compactMap { raw in
      var line = raw.trimmingCharacters(in: .whitespaces)
      for pattern in [#"^#{1,6}\s+"#, #"^>\s?"#, #"^[-*+]\s+\[[ xX]\]\s+"#, #"^[-*+]\s+"#, #"^\d+[.)]\s+"#] {
        if let range = line.range(of: pattern, options: .regularExpression) {
          line.removeSubrange(range)
        }
      }
      return line.isEmpty || line.range(of: #"^([-*_]\s*){3,}$"#, options: .regularExpression) != nil ? nil : line
    }
  }

  static func isStandup(_ entry: JournalEntryEntity) -> Bool {
    entry.tags.contains { $0.caseInsensitiveCompare("standup") == .orderedSame }
  }

  /// Paragraphs that open with a bold line such as `**P0 · Fix tagging**`; empty when the text has none.
  static func standupItems(_ content: String) -> [StandupItem] {
    let blocks = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
    let items: [StandupItem] = blocks.compactMap { block in
      let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map { String($0).trimmingCharacters(in: .whitespaces) }
      guard let first = lines.first, first.hasPrefix("**"), first.hasSuffix("**"), first.count > 4 else { return nil }
      let heading = String(first.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
      let parts = heading.components(separatedBy: " · ")
      let label = parts.count > 1 ? parts[0] : nil
      let title = parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : heading
      return StandupItem(label: label, title: title, text: flatten(plainLines(lines.dropFirst().joined(separator: "\n"))))
    }
    return items
  }

  static func matching(_ entries: [JournalEntryEntity], query: String) -> [JournalEntryEntity] {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !needle.isEmpty else { return entries }
    return entries.filter { entry in
      (entry.title ?? "").localizedCaseInsensitiveContains(needle)
        || entry.content.localizedCaseInsensitiveContains(needle)
        || entry.tags.contains { $0.localizedCaseInsensitiveContains(needle) }
    }
  }

  static func groupedByDay(_ entries: [JournalEntryEntity], calendar: Calendar = .current) -> [(day: Date, entries: [JournalEntryEntity])] {
    Dictionary(grouping: entries) { calendar.startOfDay(for: $0.date) }
      .map { (day: $0.key, entries: $0.value.sorted { $0.date > $1.date }) }
      .sorted { $0.day > $1.day }
  }

  /// "Today" / "Yesterday" / a weekday this week, else the weekday, with the date beside it.
  static func dayHeading(_ day: Date, now: Date = Date(), calendar: Calendar = .current) -> (title: String, date: String) {
    let full = day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    let short = day.formatted(.dateTime.day().month(.wide))
    if calendar.isDate(day, inSameDayAs: now) { return ("Today", full) }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
      return ("Yesterday", full)
    }
    let sameYear = calendar.isDate(day, equalTo: now, toGranularity: .year)
    return (day.formatted(.dateTime.weekday(.wide)), sameYear ? short : day.formatted(.dateTime.day().month(.wide).year()))
  }

  static func tagCounts(_ entries: [JournalEntryEntity]) -> [(tag: String, count: Int)] {
    var counts: [String: (tag: String, count: Int)] = [:]
    for tag in entries.flatMap(\.tags) {
      let key = tag.lowercased()
      counts[key] = (counts[key]?.tag ?? tag, (counts[key]?.count ?? 0) + 1)
    }
    return counts.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.tag < $1.tag }
  }
}

enum StandupClipboard {
  static func copy(_ text: String) {
#if os(macOS)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
#else
    UIPasteboard.general.string = text
#endif
  }
}

/// The empty page, with a fingerprint or face in a ring where the day will be.
private struct LocalLockOverlayView: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.serenityCompactLayout) private var compactLayout
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
#if os(macOS)
  @Environment(\.controlActiveState) private var controlActiveState
#else
  @Environment(\.scenePhase) private var scenePhase
#endif
  @State private var password = ""
  @State private var revealPassword = false
  @State private var isUnlockingWithPassword = false
  @State private var isUnlockingWithBiometrics = false
  @State private var biometry = LABiometryType.none
  @State private var checkedBiometry = false
  @State private var autoPrompt = LockAutoPrompt()
  @State private var prefersPassword = false
  @State private var misses = 0
  @State private var lastTryMissed = false
  @State private var shakes: CGFloat = 0
  @State private var ringHovered = false
  @FocusState private var passwordFieldFocused: Bool

  private static let missesBeforePassword = 3

  var body: some View {
    Group { if compactLayout { phoneBody } else { deskBody } }
    .onChange(of: isInFront, initial: true) { promptOnce() }
    .onChange(of: isUnlocked) { _, unlocked in startOver(unlocked) }
    // The field is off while a password is checked, which takes the keyboard from it.
    .onChange(of: isUnlockingWithPassword) { _, checking in if !checking, showsPassword { passwordFieldFocused = true } }
  }

  // MARK: Mac and iPad

  /// The window as it will be, with nothing on it, so that only the day fades in.
  private var deskBody: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    return ZStack(alignment: .topLeading) {
      shape.fill(DeskLook.panel).overlay(shape.stroke(DeskLook.hairline, lineWidth: 1))
      TimelineView(.everyMinute) { context in
        DeskHeader(title: TodayBriefing.greeting(now: context.date), line: "\(DeskClock.long(context.date)). Your day is locked", figureLine: "", figure: "") { EmptyView() }
      }
      .padding(EdgeInsets(top: 30, leading: DeskPage.edge, bottom: 0, trailing: DeskPage.edge))
      VStack(spacing: 18) {
        if showsPassword { deskPassword } else if checkedBiometry { deskRing }
        if let warning = lockoutMessage ?? attemptsWarning {
          Text(verbatim: warning).look(DeskText.detail).foregroundStyle(DeskLook.late).multilineTextAlignment(.center)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .padding(EdgeInsets(top: 8, leading: 212, bottom: 8, trailing: 8))
    .ignoresSafeArea(.keyboard)
    .background(DeskLook.window.ignoresSafeArea())
#if os(macOS)
    .ignoresSafeArea(.container, edges: .top)
#endif
  }

  private var deskRing: some View {
    VStack(spacing: 20) {
      Button(action: unlockWithBiometrics) { deskCircle }
        .buttonStyle(LockRingButtonStyle())
        .disabled(isUnlockingWithBiometrics || isUnlocked)
        .accessibilityLabel(isUnlocked ? "Unlocked" : "\(biometryName) to open")
        .onHover { ringHovered = $0 }
        .onDisappear { ringHovered = false }
      VStack(spacing: 5) {
        Text(ringPrompt).look(DeskText.style(16)).foregroundStyle(DeskLook.ink)
          .contentTransition(.opacity)
          .animation(readingAnimation, value: isUnlockingWithBiometrics)
        Button("or press Return for your password") { prefersPassword = true }
          .buttonStyle(DeskQuietStyle(look: .faint, height: 22, padding: 0, text: DeskText.detail))
          .keyboardShortcut(.defaultAction)
      }
      .opacity(isUnlocked ? 0 : 1)
    }
  }

  private var deskCircle: some View {
    ZStack {
      Circle().strokeBorder(isUnlocked ? DeskLook.ink : lastTryMissed ? DeskLook.late : DeskLook.ink.opacity(ringHovered && !isUnlockingWithBiometrics ? 0.34 : 0.16), lineWidth: 1.5)
      if isUnlockingWithBiometrics && !isUnlocked { readingArc(DeskLook.accent) }
      if isUnlocked {
        SerenityIconView(.tick, size: 46, line: 1.5).foregroundStyle(DeskLook.ink)
      } else {
        Image(systemName: biometry == .faceID ? "faceid" : "touchid").font(.system(size: 54, weight: .ultraLight)).foregroundStyle(DeskLook.ink)
      }
    }
    .frame(width: 120, height: 120)
    .contentShape(Circle())
    // Inside the shake, which keeps its own timing.
    .animation(readingAnimation, value: isUnlockingWithBiometrics)
    .modifier(LockShake(animatableData: shakes))
    .animation(.easeOut(duration: 0.2), value: isUnlocked)
  }

  private var deskPassword: some View {
    VStack(spacing: 14) {
      HStack(spacing: 8) {
        Group {
          if revealPassword { TextField("Password", text: $password) } else { SecureField("Password", text: $password) }
        }
        .textFieldStyle(.plain)
        .look(DeskText.field)
        .foregroundStyle(DeskLook.ink)
        .tint(DeskLook.accent)
        .focused($passwordFieldFocused)
        .submitLabel(.go)
        .onSubmit(unlockWithPassword)
        if !password.isEmpty {
          Button(revealPassword ? "Hide" : "Show") { revealPassword.toggle() }
            .buttonStyle(DeskQuietStyle(look: .faint, height: 26, padding: 4, text: DeskText.detail))
            .accessibilityLabel(revealPassword ? "Hide password" : "Show password")
        }
        if isUnlockingWithPassword {
          ProgressView().controlSize(.small).frame(width: 52)
        } else {
          Button("Open", action: unlockWithPassword).buttonStyle(DeskQuietStyle(look: .strong, height: 28, padding: 11, text: DeskText.detail)).disabled(unlockDisabled)
        }
      }
      .padding(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 7))
      .frame(width: 320, height: 42)
      .background(DeskLook.raised, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(DeskLook.ink.opacity(passwordFieldFocused ? 0.3 : 0.12), lineWidth: 1).allowsHitTesting(false))
      .disabled(isLockedOut || isUnlockingWithPassword || isUnlocked)
      .onAppear { passwordFieldFocused = true }
      HStack(spacing: 20) {
        if isBiometricAvailable {
          Button(biometricButtonTitle, action: useBiometrics).disabled(isLockedOut || isUnlockingWithPassword || isUnlockingWithBiometrics)
        }
        Button("Forgot your password?", action: forgot)
      }
      .buttonStyle(DeskQuietStyle(look: .faint, height: 24, padding: 0, text: DeskText.detail))
    }
  }

  private func useBiometrics() {
    prefersPassword = false
    misses = 0
    unlockWithBiometrics()
  }

  private func forgot() {
    appState.setSection(.settings)
    appState.showToast("A new password can be set in Settings, once it is open")
  }

  private func startOver(_ unlocked: Bool) {
    // Locked again while the last unlock was still fading out.
    guard !unlocked else { return }
    autoPrompt.reset()
    misses = 0
    lastTryMissed = false
    prefersPassword = false
    promptOnce()
  }

  // MARK: iPhone

  @ViewBuilder
  private var phoneBody: some View {
#if os(iOS)
    PhoneLockFace(
      isReading: isUnlockingWithBiometrics, isUnlocked: isUnlocked, hasMissed: lastTryMissed, shakes: shakes, usesFace: biometry == .faceID,
      prompt: ringPrompt, ringLabel: isUnlocked ? "Unlocked" : "\(biometryName) to open", showsPassword: checkedBiometry ? showsPassword : nil,
      warning: lockoutMessage ?? attemptsWarning, password: $password, reveals: $revealPassword, isTyping: $passwordFieldFocused,
      isChecking: isUnlockingWithPassword, takesNoPassword: isLockedOut || isUnlockingWithPassword || isUnlocked, canOpen: !unlockDisabled,
      sensorTitle: isBiometricAvailable ? biometricButtonTitle : nil,
      useSensor: unlockWithBiometrics, usePassword: { prefersPassword = true }, open: unlockWithPassword,
      backToSensor: useBiometrics,
      forgot: forgot
    )
#endif
  }

  private var isInFront: Bool {
#if os(macOS)
    controlActiveState == .key
#else
    scenePhase == .active
#endif
  }

  private func promptOnce() {
    // Read here too, since a lid can open or a finger be enrolled while the app is behind.
    biometry = BiometricAuthService.readyBiometry()
    checkedBiometry = true
    if autoPrompt.shouldStart(inFront: isInFront, sensorReady: !showsPassword) {
      unlockWithBiometrics()
    }
  }

  // MARK: Ring

  /// Only the system prompt reads a finger or face; without one the ring is a button and says so.
  private var ringPrompt: String {
    if isUnlockingWithBiometrics { return "\(biometryName) to open" }
#if os(macOS)
    return "Click to use \(biometryName)"
#else
    return "Tap to use \(biometryName)"
#endif
  }

  private var readingAnimation: Animation? {
    reduceMotion ? nil : .easeOut(duration: 0.2)
  }

  private func readingArc(_ colour: Color) -> some View {
    TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
      Circle()
        .inset(by: 0.75)
        .trim(from: 0, to: 0.28)
        .stroke(colour, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        .rotationEffect(.degrees(reduceMotion ? -90 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.6) / 2.6 * 360))
    }
  }

  // MARK: State

  private var showsPassword: Bool {
    guard checkedBiometry, !isUnlocked else { return false }
    return prefersPassword || isLockedOut || !isBiometricAvailable || biometry == .none || misses >= Self.missesBeforePassword
  }

  private var biometryName: String {
    biometry == .faceID ? "Face ID" : "Touch ID"
  }

  /// With no sensor the same system prompt still takes the account password or passcode.
  private var biometricButtonTitle: String {
    if biometry != .none { return "Use \(biometryName)" }
#if os(macOS)
    return "Use Mac password"
#else
    return "Use device passcode"
#endif
  }

  private var isUnlocked: Bool {
    !appState.isLockOverlayVisible
  }

  private var unlockDisabled: Bool {
    password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLockedOut || isUnlockingWithPassword || isUnlockingWithBiometrics
  }

  private var isLockedOut: Bool {
    if case .lockedOut = appState.localLockStatus {
      return true
    }
    return false
  }

  private var isBiometricAvailable: Bool {
    if case .available = appState.biometricAvailability {
      return true
    }
    return false
  }

  private var attemptsWarning: String? {
    guard case .locked(let attemptsRemaining) = appState.localLockStatus else { return nil }
    guard attemptsRemaining < 5 else { return nil }
    if attemptsRemaining == 1 {
      return "Last attempt before temporary lockout"
    }
    return "\(attemptsRemaining) attempts remaining"
  }

  private var lockoutMessage: String? {
    guard case .lockedOut(let until) = appState.localLockStatus else { return nil }
    let remainingSeconds = max(0, Int(until.timeIntervalSinceNow.rounded(.up)))
    if remainingSeconds <= 0 {
      return "Too many failed attempts. Try again shortly."
    }
    return "Too many failed attempts. Try again in \(formattedDuration(seconds: remainingSeconds))."
  }

  private func formattedDuration(seconds: Int) -> String {
    let minutes = seconds / 60
    let remainder = seconds % 60
    if minutes > 0 {
      return "\(minutes)m \(remainder)s"
    }
    return "\(remainder)s"
  }

  private func unlockWithPassword() {
    guard !unlockDisabled else { return }

    let submitted = password.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !submitted.isEmpty else { return }

    isUnlockingWithPassword = true
    Task {
      await appState.unlockAppWithPassword(submitted)
      if case .unlocked = appState.localLockStatus {
        password = ""
      }
      isUnlockingWithPassword = false
    }
  }

  private func unlockWithBiometrics() {
    guard isBiometricAvailable, !isLockedOut else { return }
    guard !isUnlockingWithBiometrics else { return }

    isUnlockingWithBiometrics = true
    autoPrompt.markUsed()
    lastTryMissed = false
    Task {
      let outcome = await appState.unlockAppWithBiometrics()
      isUnlockingWithBiometrics = false
      guard !isUnlocked else { return }
      // The sensor may have locked itself out.
      biometry = BiometricAuthService.readyBiometry()
      guard outcome != .cancelled else { return }
      misses += 1
      lastTryMissed = true
      if !reduceMotion {
        withAnimation(.linear(duration: 0.3)) { shakes += 1 }
      }
    }
  }
}

/// The plain style fades a disabled button, and this one is disabled while it shows the tick.
private struct LockRingButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .opacity(configuration.isPressed ? 0.7 : 1)
  }
}

/// One small side-to-side shake per whole step of `animatableData`.
struct LockShake: GeometryEffect {
  var animatableData: CGFloat

  func effectValue(size: CGSize) -> ProjectionTransform {
    ProjectionTransform(CGAffineTransform(translationX: 5 * sin(animatableData * .pi * 4), y: 0))
  }
}

struct GitHubFlavoredMarkdownView: View {
  let markdown: String
  var compact = false

  private var blocks: [TaskMarkdownBlock] {
    TaskMarkdownParser.parse(markdown)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: compact ? 5 : 8) {
      ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
        blockView(block)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder
  private func blockView(_ block: TaskMarkdownBlock) -> some View {
    switch block {
    case .heading(let level, let text):
      Text(TaskMarkdownParser.inlineAttributedString(text))
        .font(headingFont(level: level))
        .foregroundStyle(SerenityPalette.textPrimary)
        .lineLimit(compact ? 2 : nil)
        .padding(.top, compact ? 0 : headingTopPadding(level: level))

    case .paragraph(let text):
      Text(TaskMarkdownParser.inlineAttributedString(text))
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
        .lineLimit(compact ? 3 : nil)
        .fixedSize(horizontal: false, vertical: true)

    case .unorderedListItem(let text):
      unorderedListRow(text)

    case .orderedListItem(let number, let text):
      HStack(alignment: .top, spacing: 8) {
        Text("\(number).")
          .font(SerenityType.caption.weight(.semibold))
          .foregroundStyle(SerenityPalette.textSecondary)
          .frame(width: 24, alignment: .trailing)
          .padding(.top, 1)
        Text(TaskMarkdownParser.inlineAttributedString(text))
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(compact ? 2 : nil)
          .fixedSize(horizontal: false, vertical: true)
      }

    case .taskListItem(let completed, let text):
      HStack(alignment: .top, spacing: 8) {
        SerenityCheckbox(isOn: completed, size: 13)
          .padding(.top, 3)
        Text(TaskMarkdownParser.inlineAttributedString(text))
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .strikethrough(completed)
          .lineLimit(compact ? 2 : nil)
          .fixedSize(horizontal: false, vertical: true)
      }

    case .blockquote(let text):
      HStack(alignment: .top, spacing: 10) {
        RoundedRectangle(cornerRadius: 2)
          .fill(SerenityPalette.accent.opacity(0.55))
          .frame(width: 3)
        GitHubFlavoredMarkdownView(markdown: text, compact: compact)
      }

    case .image(let image):
      MarkdownRemoteImage(image: image, compact: compact)

    case .table(let table):
      markdownTable(table)

    case .disclosure(let disclosure):
      MarkdownDisclosureSection(disclosure: disclosure, compact: compact)

    case .codeBlock(let text):
      Text(verbatim: text)
        .font(SerenityType.scaledSystem(size: 13, weight: .regular, design: .monospaced))
        .foregroundStyle(SerenityPalette.textPrimary)
        .lineLimit(compact ? 4 : nil)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SerenityPalette.inputBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(SerenityPalette.thinBorder, lineWidth: 1)
        )

    case .divider:
      Rectangle()
        .fill(SerenityPalette.thinBorder)
        .frame(height: 1)
        .padding(.vertical, compact ? 1 : 4)
    }
  }

  private func unorderedListRow(_ text: String) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Circle()
        .fill(SerenityPalette.textSecondary)
        .frame(width: 5, height: 5)
        .padding(.top, SerenityType.scaledSize(8))
      Text(TaskMarkdownParser.inlineAttributedString(text))
        .font(SerenityType.body)
        .foregroundStyle(SerenityPalette.textSecondary)
        .lineLimit(compact ? 2 : nil)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func headingFont(level: Int) -> Font {
    switch level {
    case 1:
      return compact ? SerenityType.bodyLarge.weight(.semibold) : SerenityType.sectionTitle
    case 2:
      return SerenityType.bodyLarge.weight(.semibold)
    default:
      return SerenityType.bodyMedium.weight(.semibold)
    }
  }

  private func markdownTable(_ table: TaskMarkdownTable) -> some View {
    ScrollView(.horizontal, showsIndicators: !compact) {
      Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
        GridRow {
          ForEach(Array(table.headers.enumerated()), id: \.offset) { index, header in
            tableCell(header, column: index, alignment: table.alignments[safe: index] ?? .leading, isHeader: true)
          }
        }

        ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
          GridRow {
            ForEach(Array(table.headers.indices), id: \.self) { index in
              tableCell(
                row[safe: index] ?? "",
                column: index,
                alignment: table.alignments[safe: index] ?? .leading,
                isHeader: false
              )
            }
          }
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .stroke(SerenityPalette.thinBorder, lineWidth: 1)
      )
    }
  }

  private func tableCell(_ text: String, column: Int, alignment: TaskMarkdownTableAlignment, isHeader: Bool) -> some View {
    Text(TaskMarkdownParser.inlineAttributedString(text))
      .font(isHeader ? SerenityType.caption.weight(.semibold) : SerenityType.body)
      .foregroundStyle(isHeader ? SerenityPalette.textPrimary : SerenityPalette.textSecondary)
      .lineLimit(compact ? 2 : nil)
      .multilineTextAlignment(alignment.textAlignment)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 10)
      .padding(.vertical, isHeader ? 8 : 9)
      .frame(minWidth: compact ? 96 : 118, maxWidth: compact ? 180 : 240, alignment: alignment.frameAlignment)
      .background(isHeader ? SerenityPalette.inputBackground : SerenityPalette.innerCardBackground.opacity(column.isMultiple(of: 2) ? 0.72 : 0.46))
      .overlay(alignment: .trailing) {
        Rectangle()
          .fill(SerenityPalette.thinBorder)
          .frame(width: 1)
      }
      .overlay(alignment: .bottom) {
        Rectangle()
          .fill(SerenityPalette.thinBorder)
          .frame(height: 1)
      }
  }

  private func headingTopPadding(level: Int) -> CGFloat {
    level == 1 ? 4 : 2
  }
}

private struct MarkdownRemoteImage: View {
  let image: TaskMarkdownImage
  let compact: Bool

  var body: some View {
    if let url = URL(string: image.url), ["http", "https"].contains(url.scheme?.lowercased()) {
      AsyncImage(url: url) { phase in
        switch phase {
        case .empty:
          imagePlaceholder(label: image.altText.isEmpty ? "Loading image..." : image.altText)
        case .success(let loadedImage):
          loadedImage
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity)
            .frame(maxHeight: compact ? 140 : 320)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(SerenityPalette.thinBorder, lineWidth: 1)
            )
            .accessibilityLabel(image.altText.isEmpty ? "Markdown image" : image.altText)
        case .failure:
          imagePlaceholder(label: image.altText.isEmpty ? "Image could not be loaded" : image.altText)
        @unknown default:
          imagePlaceholder(label: image.altText.isEmpty ? "Image unavailable" : image.altText)
        }
      }
    } else {
      imagePlaceholder(label: image.altText.isEmpty ? image.url : image.altText)
    }
  }

  private func imagePlaceholder(label: String) -> some View {
    HStack(spacing: 8) {
      Image(systemName: "photo")
        .font(SerenityType.caption.weight(.semibold))
      Text(label)
        .font(SerenityType.body)
        .lineLimit(compact ? 2 : nil)
      Spacer(minLength: 0)
    }
    .foregroundStyle(SerenityPalette.textSecondary)
    .padding(12)
    .frame(maxWidth: .infinity, minHeight: compact ? 72 : 96, alignment: .leading)
    .background(SerenityPalette.inputBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
  }
}

private struct MarkdownDisclosureSection: View {
  let disclosure: TaskMarkdownDisclosure
  let compact: Bool

  @State private var isExpanded: Bool

  init(disclosure: TaskMarkdownDisclosure, compact: Bool) {
    self.disclosure = disclosure
    self.compact = compact
    _isExpanded = State(initialValue: disclosure.initiallyExpanded)
  }

  var body: some View {
    DisclosureGroup(isExpanded: $isExpanded) {
      GitHubFlavoredMarkdownView(markdown: disclosure.body, compact: compact)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    } label: {
      Text(TaskMarkdownParser.inlineAttributedString(disclosure.summary))
        .font(SerenityType.bodyMedium.weight(.semibold))
        .foregroundStyle(SerenityPalette.textPrimary)
        .lineLimit(compact ? 2 : nil)
    }
    .padding(12)
    .background(SerenityPalette.inputBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(SerenityPalette.thinBorder, lineWidth: 1)
    )
  }
}

private enum TaskMarkdownBlock {
  case heading(level: Int, text: String)
  case paragraph(String)
  case unorderedListItem(String)
  case orderedListItem(number: Int, text: String)
  case taskListItem(completed: Bool, text: String)
  case blockquote(String)
  case image(TaskMarkdownImage)
  case table(TaskMarkdownTable)
  case disclosure(TaskMarkdownDisclosure)
  case codeBlock(String)
  case divider
}

private struct TaskMarkdownImage {
  let altText: String
  let url: String
}

private struct TaskMarkdownTable {
  let headers: [String]
  let alignments: [TaskMarkdownTableAlignment]
  let rows: [[String]]
}

private struct TaskMarkdownDisclosure {
  let summary: String
  let body: String
  let initiallyExpanded: Bool
}

private enum TaskMarkdownTableAlignment {
  case leading
  case center
  case trailing

  var textAlignment: TextAlignment {
    switch self {
    case .leading:
      return .leading
    case .center:
      return .center
    case .trailing:
      return .trailing
    }
  }

  var frameAlignment: Alignment {
    switch self {
    case .leading:
      return .leading
    case .center:
      return .center
    case .trailing:
      return .trailing
    }
  }
}

private enum TaskMarkdownParser {
  static func parse(_ markdown: String) -> [TaskMarkdownBlock] {
    var blocks: [TaskMarkdownBlock] = []
    var paragraphLines: [String] = []
    var codeLines: [String] = []
    var insideCodeBlock = false
    let rawLines = markdown.components(separatedBy: .newlines)
    var index = 0

    func flushParagraph() {
      let paragraph = paragraphLines
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: "\n")
      if !paragraph.isEmpty {
        blocks.append(.paragraph(paragraph))
      }
      paragraphLines.removeAll()
    }

    while index < rawLines.count {
      let rawLine = rawLines[index]
      let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)

      if line.hasPrefix("```") {
        if insideCodeBlock {
          blocks.append(.codeBlock(codeLines.joined(separator: "\n")))
          codeLines.removeAll()
          insideCodeBlock = false
        } else {
          flushParagraph()
          insideCodeBlock = true
        }
        index += 1
        continue
      }

      if insideCodeBlock {
        codeLines.append(rawLine)
        index += 1
        continue
      }

      guard !line.isEmpty else {
        flushParagraph()
        index += 1
        continue
      }

      if let disclosure = disclosure(from: rawLines, startIndex: index) {
        flushParagraph()
        blocks.append(.disclosure(disclosure.value))
        index = disclosure.nextIndex
      } else if let blockquote = blockquote(from: rawLines, startIndex: index) {
        flushParagraph()
        blocks.append(.blockquote(blockquote.value))
        index = blockquote.nextIndex
      } else if let table = table(from: rawLines, startIndex: index) {
        flushParagraph()
        blocks.append(.table(table.value))
        index = table.nextIndex
      } else if let image = image(from: line) {
        flushParagraph()
        blocks.append(.image(image))
        index += 1
      } else if isDivider(line) {
        flushParagraph()
        blocks.append(.divider)
        index += 1
      } else if let heading = heading(from: line) {
        flushParagraph()
        blocks.append(.heading(level: heading.level, text: heading.text))
        index += 1
      } else if let task = taskListItem(from: line) {
        flushParagraph()
        blocks.append(.taskListItem(completed: task.completed, text: task.text))
        index += 1
      } else if let unordered = unorderedListItem(from: line) {
        flushParagraph()
        blocks.append(.unorderedListItem(unordered))
        index += 1
      } else if let ordered = orderedListItem(from: line) {
        flushParagraph()
        blocks.append(.orderedListItem(number: ordered.number, text: ordered.text))
        index += 1
      } else {
        paragraphLines.append(rawLine)
        index += 1
      }
    }

    if insideCodeBlock {
      blocks.append(.codeBlock(codeLines.joined(separator: "\n")))
    }
    flushParagraph()
    return blocks
  }

  static func shouldCollapseInTaskList(_ markdown: String) -> Bool {
    let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }

    let lineCount = trimmed.components(separatedBy: .newlines).count
    if trimmed.count > 320 || lineCount > 6 {
      return true
    }

    let blocks = parse(trimmed)
    if blocks.count > 4 {
      return true
    }

    return blocks.contains { block in
      switch block {
      case .codeBlock, .disclosure, .image, .table:
        return true
      case .heading, .paragraph, .unorderedListItem, .orderedListItem, .taskListItem, .blockquote, .divider:
        return false
      }
    }
  }

  static func inlineAttributedString(_ markdown: String) -> AttributedString {
    var options = AttributedString.MarkdownParsingOptions()
    options.interpretedSyntax = .inlineOnlyPreservingWhitespace
    return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
  }

  private static func heading(from line: String) -> (level: Int, text: String)? {
    let hashes = line.prefix { $0 == "#" }
    guard (1...6).contains(hashes.count), line.dropFirst(hashes.count).hasPrefix(" ") else {
      return nil
    }
    let text = line.dropFirst(hashes.count).trimmingCharacters(in: .whitespacesAndNewlines)
    return (hashes.count, text)
  }

  private static func taskListItem(from line: String) -> (completed: Bool, text: String)? {
    for marker in ["- [ ] ", "* [ ] ", "+ [ ] "] where line.hasPrefix(marker) {
      return (false, String(line.dropFirst(marker.count)))
    }
    for marker in ["- [x] ", "* [x] ", "+ [x] ", "- [X] ", "* [X] ", "+ [X] "] where line.hasPrefix(marker) {
      return (true, String(line.dropFirst(marker.count)))
    }
    return nil
  }

  private static func unorderedListItem(from line: String) -> String? {
    for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
      return String(line.dropFirst(marker.count))
    }
    return nil
  }

  private static func orderedListItem(from line: String) -> (number: Int, text: String)? {
    guard let dotIndex = line.firstIndex(of: ".") else { return nil }
    let numberText = line[..<dotIndex]
    guard let number = Int(numberText) else { return nil }

    let remainder = line[line.index(after: dotIndex)...]
    guard remainder.hasPrefix(" ") else { return nil }
    return (number, remainder.trimmingCharacters(in: .whitespacesAndNewlines))
  }

  private static func isDivider(_ line: String) -> Bool {
    let characters = Set(line)
    return line.count >= 3 &&
      (characters == Set<Character>("-") || characters == Set<Character>("*") || characters == Set<Character>("_"))
  }

  private static func image(from line: String) -> TaskMarkdownImage? {
    guard line.hasPrefix("!["), line.hasSuffix(")") else { return nil }
    guard let closeBracket = line.firstIndex(of: "]") else { return nil }
    let openParen = line.index(after: closeBracket)
    guard openParen < line.endIndex, line[openParen] == "(" else { return nil }

    let altText = String(line[line.index(line.startIndex, offsetBy: 2)..<closeBracket])
    let urlStart = line.index(after: openParen)
    let urlEnd = line.index(before: line.endIndex)
    let url = line[urlStart..<urlEnd].trimmingCharacters(in: .whitespacesAndNewlines)
    guard !url.isEmpty else { return nil }
    return TaskMarkdownImage(altText: altText, url: url)
  }

  private static func blockquote(from rawLines: [String], startIndex: Int) -> (value: String, nextIndex: Int)? {
    guard rawLines[startIndex].trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(">") else {
      return nil
    }

    var quoteLines: [String] = []
    var index = startIndex
    while index < rawLines.count {
      let line = rawLines[index].trimmingCharacters(in: .whitespacesAndNewlines)
      guard line.hasPrefix(">") else { break }
      quoteLines.append(strippingBlockquoteMarker(from: line))
      index += 1
    }

    return (quoteLines.joined(separator: "\n"), index)
  }

  private static func strippingBlockquoteMarker(from line: String) -> String {
    guard line.hasPrefix(">") else { return line }
    var stripped = String(line.dropFirst())
    if stripped.hasPrefix(" ") {
      stripped.removeFirst()
    }
    return stripped
  }

  private static func disclosure(from rawLines: [String], startIndex: Int) -> (value: TaskMarkdownDisclosure, nextIndex: Int)? {
    let firstLine = rawLines[startIndex].trimmingCharacters(in: .whitespacesAndNewlines)
    guard firstLine.lowercased().hasPrefix("<details") else { return nil }

    var lines: [String] = []
    var index = startIndex
    var foundClosingTag = false
    while index < rawLines.count {
      lines.append(rawLines[index])
      if rawLines[index].range(of: "</details>", options: [.caseInsensitive]) != nil {
        foundClosingTag = true
        index += 1
        break
      }
      index += 1
    }

    let rawDisclosure = lines.joined(separator: "\n")
    let initiallyExpanded = firstLine.range(of: "open", options: [.caseInsensitive]) != nil
    let contentAfterOpeningTag = removingOpeningDetailsTag(from: rawDisclosure)
    let contentWithoutClosingTag = removingClosingDetailsTag(from: contentAfterOpeningTag, foundClosingTag: foundClosingTag)
    let extracted = extractingSummary(from: contentWithoutClosingTag)
    let summary = extracted.summary.trimmingCharacters(in: .whitespacesAndNewlines)
    let body = extracted.body.trimmingCharacters(in: .whitespacesAndNewlines)

    return (
      TaskMarkdownDisclosure(
        summary: summary.isEmpty ? "Details" : summary,
        body: body,
        initiallyExpanded: initiallyExpanded
      ),
      index
    )
  }

  private static func removingOpeningDetailsTag(from text: String) -> String {
    guard
      let start = text.range(of: "<details", options: [.caseInsensitive]),
      let close = text[start.lowerBound...].firstIndex(of: ">")
    else {
      return text
    }

    var result = text
    result.removeSubrange(start.lowerBound...close)
    return result
  }

  private static func removingClosingDetailsTag(from text: String, foundClosingTag: Bool) -> String {
    guard
      foundClosingTag,
      let range = text.range(of: "</details>", options: [.caseInsensitive])
    else {
      return text
    }

    var result = text
    result.removeSubrange(range)
    return result
  }

  private static func extractingSummary(from text: String) -> (summary: String, body: String) {
    guard
      let openingRange = text.range(of: "<summary>", options: [.caseInsensitive]),
      let closingRange = text.range(of: "</summary>", options: [.caseInsensitive])
    else {
      return ("Details", text)
    }

    let summary = String(text[openingRange.upperBound..<closingRange.lowerBound])
    let body = String(text[..<openingRange.lowerBound]) + String(text[closingRange.upperBound...])
    return (summary, body)
  }

  private static func table(from rawLines: [String], startIndex: Int) -> (value: TaskMarkdownTable, nextIndex: Int)? {
    guard startIndex + 1 < rawLines.count else { return nil }

    let headerLine = rawLines[startIndex].trimmingCharacters(in: .whitespacesAndNewlines)
    let separatorLine = rawLines[startIndex + 1].trimmingCharacters(in: .whitespacesAndNewlines)
    guard headerLine.contains("|"), isTableSeparatorRow(separatorLine) else { return nil }

    let headers = tableCells(from: headerLine)
    let alignments = tableAlignments(from: separatorLine)
    guard !headers.isEmpty, !headers.allSatisfy(\.isEmpty), alignments.count == headers.count else { return nil }

    var rows: [[String]] = []
    var index = startIndex + 2
    while index < rawLines.count {
      let line = rawLines[index].trimmingCharacters(in: .whitespacesAndNewlines)
      guard !line.isEmpty, line.contains("|"), !isTableSeparatorRow(line) else { break }
      rows.append(normalizedTableRow(tableCells(from: line), columnCount: headers.count))
      index += 1
    }

    return (
      TaskMarkdownTable(headers: headers, alignments: alignments, rows: rows),
      index
    )
  }

  private static func tableCells(from line: String) -> [String] {
    var content = line.trimmingCharacters(in: .whitespacesAndNewlines)
    if content.first == "|" {
      content.removeFirst()
    }
    if content.last == "|" {
      content.removeLast()
    }
    return content
      .split(separator: "|", omittingEmptySubsequences: false)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
  }

  private static func tableAlignments(from line: String) -> [TaskMarkdownTableAlignment] {
    tableCells(from: line).map { cell in
      let trimmed = cell.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.hasPrefix(":"), trimmed.hasSuffix(":") {
        return .center
      }
      if trimmed.hasSuffix(":") {
        return .trailing
      }
      return .leading
    }
  }

  private static func isTableSeparatorRow(_ line: String) -> Bool {
    let cells = tableCells(from: line)
    guard !cells.isEmpty else { return false }
    return cells.allSatisfy { cell in
      let trimmed = cell.trimmingCharacters(in: .whitespacesAndNewlines)
      let dashCount = trimmed.filter { $0 == "-" }.count
      let allowed = trimmed.allSatisfy { $0 == "-" || $0 == ":" }
      return allowed && dashCount >= 3
    }
  }

  private static func normalizedTableRow(_ cells: [String], columnCount: Int) -> [String] {
    if cells.count == columnCount {
      return cells
    }
    if cells.count > columnCount {
      return Array(cells.prefix(columnCount))
    }
    return cells + Array(repeating: "", count: columnCount - cells.count)
  }
}

private extension Collection {
  subscript(safe index: Index) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}

enum ProjectColorCodec {
  static let fallbackHex = "#4A90E2"
  static let fallbackColor = Color(red: 0.29, green: 0.56, blue: 0.89)

  static func color(from hex: String) -> Color? {
    let sanitized = hex
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "#", with: "")
      .uppercased()

    guard sanitized.count == 6 else { return nil }

    var value: UInt64 = 0
    guard Scanner(string: sanitized).scanHexInt64(&value) else { return nil }

    let red = Double((value & 0xFF0000) >> 16) / 255.0
    let green = Double((value & 0x00FF00) >> 8) / 255.0
    let blue = Double(value & 0x0000FF) / 255.0

    return Color(red: red, green: green, blue: blue)
  }

  static func hex(from color: Color) -> String {
#if os(macOS)
    guard let converted = NSColor(color).usingColorSpace(.sRGB) else {
      return fallbackHex
    }

    let red = Int(round(converted.redComponent * 255))
    let green = Int(round(converted.greenComponent * 255))
    let blue = Int(round(converted.blueComponent * 255))
#else
    let converted = UIColor(color)
    var redComponent: CGFloat = 0
    var greenComponent: CGFloat = 0
    var blueComponent: CGFloat = 0
    var alphaComponent: CGFloat = 0

    guard converted.getRed(&redComponent, green: &greenComponent, blue: &blueComponent, alpha: &alphaComponent) else {
      return fallbackHex
    }

    let red = Int(round(redComponent * 255))
    let green = Int(round(greenComponent * 255))
    let blue = Int(round(blueComponent * 255))
#endif

    return String(format: "#%02X%02X%02X", red, green, blue)
  }
}

/// Stays up while the chosen remote backend is unreachable. Nothing falls back on its own: the
/// local database is a different dataset, so moving to it is the user's decision.
private struct BackendUnavailableBanner: View {
  @EnvironmentObject private var appState: AppState
  @State private var retrying = false

  var body: some View {
    let profile = appState.backendSelectionState.activeProfile
    HStack(spacing: 14) {
      Circle().fill(DeskLook.late).frame(width: 7, height: 7)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: "\(profile.title) cannot be reached").look(DeskText.style(14, .medium)).foregroundStyle(DeskLook.ink)
        Text("What you see may be old, and changes are not saved until it is back.").look(DeskText.detail).foregroundStyle(DeskLook.mid)
      }
      .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 8)
      Button(retrying ? "Trying" : "Try again") {
        retrying = true
        Task {
          await appState.retryActiveBackend()
          retrying = false
        }
      }
      .buttonStyle(DeskQuietStyle(look: .filled))
      .disabled(retrying)
      Button("Use this device") { Task { await appState.switchToLocalBackend() } }.buttonStyle(DeskQuietStyle())
    }
    .padding(EdgeInsets(top: 8, leading: Self.leading, bottom: 8, trailing: 16))
    .background(DeskLook.window)
    .help(appState.validationState(for: profile).message)
    .accessibilityElement(children: .contain)
  }

  /// Clear of the window's own buttons.
  private static let leading: CGFloat = {
#if os(macOS)
    88
#else
    20
#endif
  }()
}

// MARK: - Routines

extension RoutineSchedule {
  var title: String {
    switch self {
    case .daily:
      return "Every day"
    case .timesPerWeek(let count):
      return "\(count) a week"
    case .weekdays(let days):
      let set = Set(days)
      if set == [2, 3, 4, 5, 6] { return "Weekdays" }
      if set == [1, 7] { return "Weekends" }
      return Self.orderedWeekdays().filter(set.contains).map(Self.shortWeekdaySymbol).joined(separator: ", ")
    }
  }

  /// Weekday numbers, Monday first.
  static func orderedWeekdays(calendar: Calendar = .serenity) -> [Int] {
    (0..<7).map { ((calendar.firstWeekday - 1 + $0) % 7) + 1 }
  }

  static func shortWeekdaySymbol(_ weekday: Int) -> String {
    Calendar.current.shortStandaloneWeekdaySymbols[(weekday - 1) % 7]
  }
}

// MARK: - Today

enum FocusBlockTiming {
  /// The block's length as planned, not counting pauses that pushed its end back.
  static func plannedSeconds(for block: FocusBlockEntity) -> Double {
    max(block.end.timeIntervalSince(block.start) - block.pausedSeconds, 0)
  }

  static func remainingSeconds(for block: FocusBlockEntity, now: Date) -> Double {
    plannedSeconds(for: block) - block.activeSeconds(at: now)
  }

  static func remainingText(for block: FocusBlockEntity, now: Date) -> String {
    if block.isOpenEnded {
      return "\(Int((block.activeSeconds(at: now) / 60).rounded(.down))) min so far"
    }
    let remaining = remainingSeconds(for: block, now: now) / 60
    if remaining >= 1 {
      return "\(Int(remaining.rounded())) min left"
    }
    return "\(Int((-remaining).rounded())) min over"
  }

  /// Counts down, then shows +mm:ss once the planned time is used up. With no set length it counts up.
  static func clockText(for block: FocusBlockEntity, now: Date) -> String {
    if block.isOpenEnded {
      return format(seconds: Int(block.activeSeconds(at: now).rounded(.down)))
    }
    let remaining = remainingSeconds(for: block, now: now)
    let text = format(seconds: Int(abs(remaining).rounded(.down)))
    return remaining < 0 ? "+" + text : text
  }

  private static func format(seconds: Int) -> String {
    if seconds >= 3600 {
      return String(format: "%d:%02d:%02d", seconds / 3600, seconds % 3600 / 60, seconds % 60)
    }
    return String(format: "%02d:%02d", seconds / 60, seconds % 60)
  }
}

// MARK: - Voice capture

extension Notification.Name {
  /// Posted by the Mac's global shortcut when a press or a released hold should end the recording.
  static let voiceCaptureFinishRequested = Notification.Name("Serenity.voiceCaptureFinishRequested")
}

// MARK: - Focus session

/// Any length from 5 minutes to 4 hours, with quick picks, or no set length at all.
private struct FocusLengthPicker: View {
  @Binding var minutes: Int?
  var allowsOpenEnded = true

  @State private var text = ""

  private static let presets = [15, 25, 45, 60, 90]

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        ForEach(Self.presets, id: \.self) { preset in
          Button(preset < 60 ? "\(preset)m" : (preset == 60 ? "1h" : "\(preset)m")) {
            minutes = preset
          }
          .buttonStyle(SerenityPillButtonStyle(selected: minutes == preset))
          .hoverCursor(.pointingHand)
        }
      }
      HStack(spacing: 8) {
        TextField("50", text: $text)
          .textFieldStyle(.plain)
          .serenityInputField()
          .frame(width: 80)
          .disabled(minutes == nil)
          .onChange(of: text) { _, value in
            // Kept as typed; the 5-minute to 4-hour range is applied when the session starts.
            if let number = Int(value.filter(\.isNumber)), number > 0 {
              minutes = number
            }
          }
        Text("minutes")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
        if allowsOpenEnded {
          Spacer(minLength: 8)
          Toggle("No set length", isOn: Binding(
            get: { minutes == nil },
            set: { minutes = $0 ? nil : (Int(text) ?? 50) }
          ))
          .serenitySwitch()
          .font(SerenityType.body)
        }
      }
    }
    .onAppear { text = minutes.map(String.init) ?? "" }
    .onChange(of: minutes) { _, value in
      if let value, Int(text) != value { text = String(value) }
    }
  }
}

/// Points a session at a task or a journal entry, during the session or any time after it.
struct FocusLinkSheet: View {
  private enum Kind: Hashable {
    case task
    case journal
  }

  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss

  let blockID: String

  @State private var kind: Kind = .task
  @State private var query = ""
  @State private var writingEntry = false
  @State private var entryTitle = ""
  @State private var entryContent = ""

  /// Open tasks, the ones due soonest first.
  static func taskChoices(_ tasks: [TaskEntity]) -> [TaskEntity] {
    tasks
      .filter { !$0.completed }
      .sorted { ($0.dueDate ?? .distantFuture, $0.createdAt) < ($1.dueDate ?? .distantFuture, $1.createdAt) }
  }

  private var block: FocusBlockEntity? {
    appState.focusBlocks.first { $0.id == blockID }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Link this session")
          .font(SerenityType.sectionTitle)
        Spacer()
        Button("Done") { dismiss() }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .hoverCursor(.pointingHand)
          .keyboardShortcut(.defaultAction)
      }

      Picker("Link to", selection: $kind) {
        Text("Task").tag(Kind.task)
        Text("Journal entry").tag(Kind.journal)
      }
      .labelsHidden()
      .pickerStyle(.segmented)

      if writingEntry {
        newEntryForm
      } else {
        TextField(kind == .task ? "Search open tasks" : "Search journal entries", text: $query)
          .textFieldStyle(.plain)
          .serenityInputField()

        if kind == .journal {
          Button {
            entryTitle = block.map { $0.title == "Focus" ? "" : $0.title } ?? ""
            writingEntry = true
          } label: {
            Label("New entry from this session", systemImage: "square.and.pencil")
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        }

        ScrollView {
          VStack(alignment: .leading, spacing: 4) {
            switch kind {
            case .task:
              ForEach(matchingTasks.prefix(40)) { task in
                choiceRow(task.title, detail: task.dueDate.map { SerenityDateText.due($0) }, selected: block?.taskId == task.id) {
                  Task { await appState.linkFocusBlock(id: blockID, toTask: block?.taskId == task.id ? nil : task.id) }
                }
              }
            case .journal:
              ForEach(matchingEntries.prefix(40)) { entry in
                choiceRow(entry.title ?? entry.content, detail: entry.date.formatted(date: .abbreviated, time: .omitted), selected: block?.journalEntryId == entry.id) {
                  Task { await appState.linkFocusBlock(id: blockID, toJournalEntry: block?.journalEntryId == entry.id ? nil : entry.id) }
                }
              }
            }
          }
        }
        .frame(minHeight: 220, maxHeight: 360)
      }
    }
    .padding(20)
    .frame(minWidth: 480)
  }

  private var matchingTasks: [TaskEntity] {
    let choices = Self.taskChoices(appState.tasks)
    let trimmed = query.trimmingCharacters(in: .whitespaces).lowercased()
    return trimmed.isEmpty ? choices : choices.filter { $0.title.lowercased().contains(trimmed) }
  }

  private var matchingEntries: [JournalEntryEntity] {
    let trimmed = query.trimmingCharacters(in: .whitespaces).lowercased()
    guard !trimmed.isEmpty else { return appState.journalEntries }
    return appState.journalEntries.filter { "\($0.title ?? "") \($0.content)".lowercased().contains(trimmed) }
  }

  private func choiceRow(_ title: String, detail: String?, selected: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 10) {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
          .foregroundStyle(selected ? SerenityPalette.accent : SerenityPalette.textSecondary)
        Text(title)
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textPrimary)
          .lineLimit(1)
        Spacer(minLength: 8)
        if let detail {
          Text(detail)
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? SerenityPalette.activeItemBackground : .clear))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverCursor(.pointingHand)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private var newEntryForm: some View {
    VStack(alignment: .leading, spacing: 10) {
      TextField("Title (leave blank and one is written for you)", text: $entryTitle)
        .textFieldStyle(.plain)
        .serenityInputField()
      TextEditor(text: $entryContent)
        .font(SerenityType.body)
        .scrollContentBackground(.hidden)
        .serenityTextArea(minHeight: 140)
      HStack {
        Spacer()
        Button("Back") { writingEntry = false }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        Button("Save and link") {
          let title = entryTitle
          let content = entryContent
          Task {
            if await appState.createJournalEntryForFocusBlock(id: blockID, title: title, content: content) {
              writingEntry = false
              entryContent = ""
            }
          }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
        .disabled(entryContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
  }
}

/// Rename, retime, correct or delete any focus session, planned, running or finished.
struct FocusEditSheet: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss

  let blockID: String

  @State private var edit: AppState.FocusBlockEdit?
  @State private var showLinks = false
  @State private var confirmDelete = false

  static func deleteMessage(for block: FocusBlockEntity) -> String {
    switch block.status {
    case .planned:
      return "The planned block is removed from today's plan."
    case .running, .paused:
      return "The session stops and none of its time is logged."
    case .done:
      var message = "Its \(TodayBriefing.durationText(minutes: block.loggedMinutes)) will no longer count toward your goals"
      message += block.taskId == nil ? "." : ", and the linked task loses its line for it."
      return message
    }
  }

  private var block: FocusBlockEntity? {
    appState.focusBlocks.first { $0.id == blockID }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if let block, edit != nil {
        form(block)
      } else {
        Text("This session no longer exists.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
        HStack {
          Spacer()
          Button("Close") { dismiss() }
            .buttonStyle(SerenitySecondaryButtonStyle())
        }
      }
    }
    .padding(20)
    .frame(minWidth: 460)
    .onAppear {
      if edit == nil, let block { edit = AppState.FocusBlockEdit(block: block) }
    }
    .sheet(isPresented: $showLinks) {
      FocusLinkSheet(blockID: blockID)
        .environmentObject(appState)
    }
  }

  @ViewBuilder
  private func form(_ block: FocusBlockEntity) -> some View {
    Text(heading(for: block))
      .font(SerenityType.sectionTitle)

    field("Title") {
      TextField("What it was for (blank reads as Focus)", text: binding(\.title))
        .textFieldStyle(.plain)
        .serenityInputField()
    }

    switch block.status {
    case .planned:
      field("Starts") {
        DatePicker("Starts", selection: binding(\.start), displayedComponents: [.date, .hourAndMinute])
          .labelsHidden()
      }
      field("Length") {
        FocusLengthPicker(
          minutes: Binding(get: { edit?.minutes }, set: { edit?.minutes = $0 ?? edit?.minutes ?? 50 }),
          allowsOpenEnded: false
        )
      }
    case .done:
      field("Minutes logged") {
        HStack(spacing: 8) {
          TextField("45", value: binding(\.loggedMinutes), format: .number)
            .textFieldStyle(.plain)
            .serenityInputField()
            .frame(width: 90)
          Text("Fix this if the timer ran on after you stopped working.")
            .font(SerenityType.caption)
            .foregroundStyle(SerenityPalette.textSecondary)
        }
      }
    case .running, .paused:
      Text("Change the length from the focus card while it runs.")
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
    }

    let goals = appState.goals.filter { $0.status == .active }
    if !goals.isEmpty {
      field("Counts toward") {
        Picker("Goal", selection: binding(\.goalId)) {
          Text("Every focus-time goal").tag(String?.none)
          ForEach(goals) { goal in
            Text(goal.title).tag(Optional(goal.id))
          }
        }
        .labelsHidden()
      }
    }

    field("Linked to") {
      HStack(spacing: 10) {
        Text(appState.focusLinkSummary(for: block) ?? "Nothing yet")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
        Spacer()
        Button("Change links…") { showLinks = true }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
      }
    }

    HStack {
      Button("Delete session…", role: .destructive) {
        confirmDelete = true
      }
      .buttonStyle(.borderless)
      .hoverCursor(.pointingHand)
      Spacer()
      Button("Cancel") { dismiss() }
        .buttonStyle(SerenitySecondaryButtonStyle())
        .hoverCursor(.pointingHand)
      Button("Save") {
        if let edit {
          Task { await appState.editFocusBlock(id: blockID, edit) }
        }
        dismiss()
      }
      .buttonStyle(SerenityPrimaryButtonStyle())
      .hoverCursor(.pointingHand)
      .keyboardShortcut(.defaultAction)
    }
    .confirmationDialog("Delete this focus session?", isPresented: $confirmDelete, titleVisibility: .visible) {
      Button("Delete session", role: .destructive) {
        Task { await appState.deleteFocusBlock(id: blockID) }
        dismiss()
      }
    } message: {
      Text(Self.deleteMessage(for: block))
    }
  }

  private func heading(for block: FocusBlockEntity) -> String {
    switch block.status {
    case .planned:
      return "Edit planned focus"
    case .running, .paused:
      return "Edit focus session"
    case .done:
      return "Edit finished session"
    }
  }

  private func binding<Value>(_ keyPath: WritableKeyPath<AppState.FocusBlockEdit, Value>) -> Binding<Value> {
    Binding(
      get: { edit![keyPath: keyPath] },
      set: { edit?[keyPath: keyPath] = $0 }
    )
  }

  private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(label)
        .font(SerenityType.caption)
        .foregroundStyle(SerenityPalette.textSecondary)
      content()
    }
  }
}
