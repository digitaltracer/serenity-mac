import SwiftUI

/// Tasks drafted from a Slack thread or a pull request, and captures the provider was not sure of. Nothing is saved before you say so.
struct DeskDrafts: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel

  var body: some View {
    VStack(spacing: 8) {
      if let preview = appState.pendingCaptureDraft { fetched(preview).transition(.opacity) }
      if let preview = appState.pendingAIQuickCapturePreview { unsure(preview).transition(.opacity) }
    }
    .padding(.bottom, appState.pendingCaptureDraft == nil && appState.pendingAIQuickCapturePreview == nil ? 0 : 10)
  }

  private func card<Content: View, Buttons: View>(_ title: String, _ note: String?, @ViewBuilder content: () -> Content, @ViewBuilder buttons: () -> Buttons) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        Text(verbatim: title).look(DeskText.body).foregroundStyle(DeskLook.mid)
        if let note { Text(verbatim: note).look(DeskText.detail).foregroundStyle(DeskLook.dim) }
        Spacer(minLength: 0)
        buttons()
      }
      .frame(minHeight: 30)
      content()
    }
    .padding(EdgeInsets(top: 9, leading: 14, bottom: 10, trailing: 10))
    .background(DeskLook.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(DeskLook.hairline, lineWidth: 1).allowsHitTesting(false))
  }

  // MARK: From a link

  private func fetched(_ preview: CaptureDraftPreview) -> some View {
    let from = preview.kind == .slack ? "Slack" : "GitHub", first = preview.drafts.first?.resolvedKind
    return card(preview.drafts.count == 1 ? "Drafted from \(from)" : "\(preview.drafts.count) drafted from \(from)", preview.draftedByModel ? nil : "without an AI provider") {
      ForEach(preview.drafts) { draft in row(draft) }
    } buttons: {
      Button("Discard") {
        appState.discardPendingCaptureDraft()
        // The line comes back, so that a near miss can be tried again.
        desk.add.text = preview.typedText
        desk.focus = .add
      }
      .buttonStyle(DeskQuietStyle())
      Button(preview.drafts.count > 1 ? "Save \(preview.drafts.count)" : first == .update ? "Apply" : "Save") { Task { await appState.savePendingCaptureDraft() } }
        .buttonStyle(DeskQuietStyle(look: .strong))
    }
  }

  private func row(_ draft: CaptureDraft) -> some View {
    let isUpdate = draft.resolvedKind == .update, words = draft.resolvedPayload
    let target = isUpdate ? draft.targetTaskID.flatMap(appState.task) : nil
    let changes = DraftChanges.rows(payload: words, isUpdate: isUpdate, target: target)
    return VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        Text(verbatim: words.title ?? target?.title ?? "Untitled").look(DeskText.opened).foregroundStyle(DeskLook.ink).fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        if draft.matchesExistingTask {
          HStack(spacing: 1) {
            ForEach([CaptureDraftKind.create, .update], id: \.self) { kind in
              Button(kind == .create ? "New task" : "Update") { appState.chooseCaptureDraftKind(kind, forDraftID: draft.id) }
                .buttonStyle(DeskQuietStyle(look: draft.resolvedKind == kind ? .filled : .plain, height: 26, padding: 10, text: DeskText.detail))
                .accessibilityAddTraits(draft.resolvedKind == kind ? .isSelected : [])
            }
          }
          .accessibilityLabel("Save this draft as")
        }
      }
      if !changes.isEmpty { DraftChangeRowsView(rows: changes) }
      if let reason = draft.reason { Text(verbatim: reason).look(DeskText.detail).lineSpacing(2).foregroundStyle(DeskLook.mid).fixedSize(horizontal: false, vertical: true) }
      if !draft.sourceLabel.isEmpty {
        HStack(spacing: 10) {
          Text(verbatim: "From \(draft.sourceLabel)").foregroundStyle(DeskLook.dim)
          ForEach(Array(draft.sourceLinks.enumerated()), id: \.offset) { i, link in
            if let url = URL(string: link) { Link(draft.sourceLinks.count > 1 ? "Open \(i + 1)" : "Open", destination: url).foregroundStyle(DeskLook.ink) }
          }
        }
        .look(DeskText.detail)
      }
    }
    .padding(.top, 8)
    .padding(.trailing, 4)
  }

  // MARK: Not sure

  private func unsure(_ preview: AIQuickCapturePreview) -> some View {
    let found = preview.classification
    return card(found.kind == .journal ? "Is this for the journal?" : found.tasks.count == 1 ? "Is this right?" : "Are these right?", nil) {
      if found.kind == .journal, let entry = found.journal {
        line(entry.title ?? "", nil)
        Text(verbatim: entry.content).look(DeskText.body).foregroundStyle(DeskLook.ink).lineLimit(5).padding(.top, 4)
        line("", [entry.mood.map(DeskWords.mood), entry.tags.isEmpty ? nil : entry.tags.joined(separator: ", ")].compactMap { $0 }.joined(separator: ", "))
      } else {
        ForEach(found.tasks) { task in
          line(task.title, [
            task.dueDate.map { DeskClock.isTimed($0) ? "\(DeskClock.day($0)) at \(DeskClock.short(DeskClock.hour(of: $0)))" : DeskClock.day($0) },
            appState.projects.first { $0.id == task.projectId }?.name, task.priority == .medium ? nil : DeskWords.priority(task.priority),
            task.subtasks.isEmpty ? nil : "\(task.subtasks.count) steps", task.tags.isEmpty ? nil : task.tags.joined(separator: ", "),
          ].compactMap { $0 }.joined(separator: ", "))
        }
      }
    } buttons: {
      Button("Discard") { appState.discardPendingAIQuickCapturePreview() }.buttonStyle(DeskQuietStyle())
      Button("Save") { Task { await appState.savePendingAIQuickCapturePreview() } }.buttonStyle(DeskQuietStyle(look: .strong))
    }
  }

  @ViewBuilder
  private func line(_ title: String, _ note: String?) -> some View {
    if !title.isEmpty || !(note ?? "").isEmpty {
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        if !title.isEmpty { Text(verbatim: title).look(DeskText.row).foregroundStyle(DeskLook.ink).lineLimit(2) }
        if let note, !note.isEmpty { Text(verbatim: note).look(DeskText.detail).foregroundStyle(DeskLook.dim).lineLimit(1) }
        Spacer(minLength: 0)
      }
      .frame(minHeight: 32)
    }
  }
}
