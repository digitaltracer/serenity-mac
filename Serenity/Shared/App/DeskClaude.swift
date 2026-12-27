#if os(macOS)
import AppKit
import SwiftUI

/// Claude Desktop and Claude Code: whether they may use Serenity, and what they changed.
struct DeskClaudeSettings: View {
  @ObservedObject private var bridge = ClaudeBridgeController.shared
  var body: some View { DeskClaudeContent(settings: bridge.settings, status: bridge.status, socketPath: bridge.socketPath) }
}

private struct DeskClaudeContent: View {
  @ObservedObject var settings: ClaudeBridgeSettings
  let status: ClaudeBridgeController.Status
  let socketPath: String?
  @State private var state = ClaudeDesktopInstaller.State.notAdded
  @State private var asksToAdd = false
  @State private var asksToRemove = false
  @State private var hasJustChanged = false
  @State private var isRestarting = false
  @State private var problem: String?
  @State private var hasCopied = false
  private let installer = ClaudeDesktopInstaller.live

  private var configPath: String { (installer.configURL.path as NSString).abbreviatingWithTildeInPath }

  var body: some View {
    let failure: String? = if case .failed(let why) = status { why } else { nil }
    VStack(alignment: .leading, spacing: 0) {
      DeskSettingRow(title: "Connect to Claude", note: failure ?? "Claude Desktop and Claude Code can read your day and change tasks, goals and routines. Only apps running as you on this Mac can connect", isProblem: failure != nil, isFirst: true) {
        DeskSwitch(name: "Connect to Claude", isOn: settings.isEnabled) { settings.isEnabled = $0 }
      }
      if settings.isEnabled {
        DeskSettingSwitch(title: "Let Claude read and write my journal", note: "Off unless you turn it on", isOn: $settings.journalAccess)
      }
      DeskSettingRow(title: "Claude Desktop", note: problem ?? desktop, isProblem: problem != nil) { desktopAction }
      if state != .helperMissing {
        DeskSettingRow(title: "Claude Code", note: "One command, pasted once in Terminal. Answers come back as text") {
          Button(hasCopied ? "Copied" : "Copy command") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(installer.claudeCodeCommand, forType: .string)
            hasCopied = true
          }
          .buttonStyle(DeskEdgeStyle())
          .help(installer.claudeCodeCommand)
        }
      }
      DeskHeading("Changed by Claude")
      if settings.activity.isEmpty { Text("Nothing yet.").look(DeskText.body).foregroundStyle(DeskLook.mid).padding(.vertical, 6) }
      ForEach(settings.activity.prefix(12)) { entry in
        HStack(alignment: .firstTextBaseline, spacing: 14) {
          Text(verbatim: entry.summary).foregroundStyle(DeskLook.mid).frame(maxWidth: .infinity, alignment: .leading)
          Text(verbatim: SettingsWords.ago(entry.date) ?? "").foregroundStyle(DeskLook.dim).fixedSize()
        }
        .look(DeskText.body).lineLimit(1)
        .frame(minHeight: 30)
        .accessibilityElement(children: .combine)
      }
      if !settings.activity.isEmpty { Button("Clear this list") { settings.clearActivity() }.buttonStyle(DeskQuietStyle(height: 36)).padding(.leading, -12) }
      DeskMore(title: "If something is wrong") {
        DeskLines(lines: [
          socketPath.map { "Connection: \($0)" },
          { if case .pointsElsewhere(let path) = state { "Claude Desktop starts: \((path as NSString).abbreviatingWithTildeInPath)" } else { nil } }(),
          "Claude Desktop's settings: \(configPath)",
          state == .helperMissing ? nil : "Command for Claude Code: \(installer.claudeCodeCommand)",
        ].compactMap { $0 })
      }
      .padding(.top, 10)
    }
    .onAppear { state = installer.state() }
    .alert("Add Serenity to Claude Desktop?", isPresented: $asksToAdd) {
      Button("Add") { change(installer.install) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This goes into Claude Desktop's settings file, \(configPath):\n\n\(installer.entrySnippet)\n\nYour other settings stay as they are, and a copy of the file is saved beside it first.\(settings.isEnabled ? "" : " Connect to Claude will be turned on.")")
    }
    .alert("Remove Serenity from Claude Desktop?", isPresented: $asksToRemove) {
      Button("Remove", role: .destructive) { change(installer.remove) }
      Button("Cancel", role: .cancel) {}
    } message: { Text("Claude Desktop will stop seeing Serenity after it restarts. Nothing in Serenity is deleted.") }
  }

  private var desktop: String {
    switch state {
    case .helperMissing: "This build does not include the connector. Use Serenity built from Xcode or the installed app"
    case .claudeNotFound: "Not installed. With it you can ask about your day, and see the Today card in the chat"
    case .notAdded: "Ask about your day, and see the Today card in the chat"
    case .added: hasJustChanged ? "Added. Restart Claude Desktop to load it" : "Added. Ask Claude “What's on today in Serenity?”"
    case .pointsElsewhere(let path): "It is set to \(path.contains("/DerivedData/") ? "a test build of Serenity from Xcode" : "another copy of Serenity"). Switch it, so that Claude talks to this app"
    }
  }

  @ViewBuilder
  private var desktopAction: some View {
    Group {
      switch state {
      case .helperMissing: EmptyView()
      case .claudeNotFound: Button("Get Claude Desktop") { if let url = URL(string: "https://claude.ai/download") { NSWorkspace.shared.open(url) } }
      case .notAdded: Button("Add") { asksToAdd = true }.accessibilityLabel("Add to Claude Desktop")
      case .pointsElsewhere: Button("Switch to this copy") { asksToAdd = true }
      case .added:
        if hasJustChanged || !ClaudeDesktopInstaller.isClaudeRunning {
          Button(ClaudeDesktopInstaller.isClaudeRunning ? "Restart Claude Desktop" : "Open Claude Desktop") {
            isRestarting = true
            Task {
              await ClaudeDesktopInstaller.restartClaude()
              (isRestarting, hasJustChanged) = (false, false)
            }
          }
          .disabled(isRestarting)
        }
        if !hasJustChanged { Button("Remove") { asksToRemove = true }.accessibilityLabel("Remove from Claude Desktop") }
      }
    }
    .buttonStyle(DeskEdgeStyle())
  }

  private func change(_ action: () throws -> Void) {
    do {
      try action()
      problem = nil
      hasJustChanged = true
      if !settings.isEnabled, installer.state() == .added { settings.isEnabled = true }
    } catch {
      problem = error.localizedDescription
    }
    state = installer.state()
  }
}
#endif
