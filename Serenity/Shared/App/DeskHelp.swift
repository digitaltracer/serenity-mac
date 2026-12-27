import SwiftUI

/// Help: something to look for, the keys, what each page is for, and four ways to put things right.
struct DeskHelpSheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @State private var wanted = ""

  var body: some View {
    let typed = wanted.trimmingCharacters(in: .whitespacesAndNewlines), topics = typed.isEmpty ? HelpTopic.topics : HelpTopic.topics.filter { $0.matches(typed) }
    DeskSheetCard(title: "Help", width: 640) {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 9) {
          SerenityIconView(.find, size: 17).foregroundStyle(DeskLook.dim)
          DeskField(id: .own("help-find"), text: $wanted, focus: $desk.focus, placeholder: "What do you want to know?", maxHeight: 20)
        }
        .padding(.horizontal, 11).frame(height: 36)
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DeskLook.ink.opacity(0.15), lineWidth: 1).allowsHitTesting(false))
#if os(macOS)
        if typed.isEmpty { keys.padding(.top, 18) }
#endif
        VStack(alignment: .leading, spacing: 0) {
          ForEach(topics) { topic in
            DeskHelpRow(topic: topic, isFirst: topic.id == topics.first?.id) { section in
              desk.closeSheet(in: appState)
              appState.setSection(section)
            }
          }
          if topics.isEmpty { Text("Nothing here speaks of that.").look(DeskText.body).foregroundStyle(DeskLook.dim).padding(.vertical, 10) }
        }
        .padding(.top, 14)
      }
    } foot: {
      Button("Load everything again") { run("Everything is loaded again") { await appState.refreshCoreWorkflowData(); await appState.refreshAIWorkflows() } }
      Button("Ask the connections again") { run("The connections were asked again") { await appState.refreshIntegrationDiagnostics() } }
      Button("Check the data") { Task { await appState.runDatabaseIntegrityCheck() } }
      Spacer(minLength: 0)
    }
    .buttonStyle(DeskQuietStyle(look: .filled, height: 30, text: DeskText.detail))
    .onAppear { desk.focus = .own("help-find") }
  }

  private var keys: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 34), count: 2), spacing: 0) {
      ForEach(HelpTopic.keys, id: \.name) { key in
        HStack(spacing: 10) {
          Text(verbatim: key.name).foregroundStyle(DeskLook.mid)
          Spacer(minLength: 0)
          Text(verbatim: key.keys).foregroundStyle(DeskLook.ink)
        }
        .look(DeskText.nav).lineLimit(1).frame(height: 28)
        .accessibilityElement(children: .combine)
      }
    }
  }

  private func run(_ message: String, _ work: @escaping () async -> Void) {
    Task {
      await work()
      appState.showToast(message)
    }
  }
}

private struct DeskHelpRow: View {
  let topic: HelpTopic
  let isFirst: Bool
  let open: (AppSection) -> Void

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 20) {
      Text(verbatim: topic.title).look(DeskText.body).foregroundStyle(DeskLook.ink).frame(width: 150, alignment: .leading)
      Text(verbatim: topic.text).look(DeskText.body).lineSpacing(3).foregroundStyle(DeskLook.mid).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
      if let section = topic.section {
        Button("Open") { open(section) }.buttonStyle(DeskQuietStyle(look: .faint, height: 22, padding: 0, text: DeskText.detail)).accessibilityLabel("Open \(topic.title)")
      } else {
        Color.clear.frame(width: 32, height: 1)
      }
    }
    .padding(.vertical, 12)
    .overlay(alignment: .top) { DeskLook.hairline.frame(height: 1).opacity(isFirst ? 0 : 1) }
  }
}
