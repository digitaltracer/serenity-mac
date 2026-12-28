import SwiftUI

/// Where everything is kept, how much there is, and copies of it.
struct DeskDataSettings: View {
  @EnvironmentObject private var appState: AppState
  @State private var isWorking = false
#if os(macOS)
  private let device = "This Mac"
#else
  private let device = "This iPad"
#endif

  var body: some View {
    let place = appState.settings.backendProfile, state = appState.validationState(for: place)
    VStack(alignment: .leading, spacing: 0) {
      DeskSettingRow(title: "Kept in", note: switching ?? (place != .sqliteLocal || (state != .unknown && !state.isAvailable) ? state.message : "Routines and focus always stay on \(device.prefix(1).lowercased() + device.dropFirst())"), isProblem: hasFailed || (state != .unknown && !state.isAvailable), isFirst: true) {
        DeskPick(name: "Kept in", choices: BackendProfile.allCases.map { (name($0), $0) }, selected: place) { next in
          Task {
            await appState.handleBackendProfileSelection(next)
            await appState.refreshBackendDiagnostics()
          }
        }
      }
      if place != .sqliteLocal {
        DeskSettingRow(title: "Connection", note: "Asks the server whether it answers") {
          Button("Check") { check() }.buttonStyle(DeskEdgeStyle()).disabled(isWorking)
        }
      }
      figures
      DeskSettingRow(title: "Backup", note: appState.lastDatabaseBackupPath.map { "Saved in \(($0 as NSString).abbreviatingWithTildeInPath)" } ?? "A copy of everything, in Serenity's folder for backups") { button("Back up now") { await appState.createDatabaseBackup() } }
      DeskSettingRow(title: "Check the data", note: checked, isProblem: isDamaged) { button("Check") { await appState.runDatabaseIntegrityCheck() } }
      DeskSettingRow(title: "Export", note: appState.lastDatabaseExportPath.map { "Saved in \(($0 as NSString).abbreviatingWithTildeInPath)" } ?? "Everything in one file") { button("Export") { await appState.exportCoreDataSnapshot() } }
      VStack(alignment: .leading, spacing: 0) {
        DeskMore(title: "Set up Serenity Cloud", note: isSignedIn ? "Signed in" : "") { DeskCloudSetup(isSignedIn: isSignedIn) }
        DeskMore(title: "Set up a PostgreSQL server of your own") { DeskPostgresSetup() }
        DeskMore(title: "If something is wrong") {
          DeskLines(lines: appState.databaseManagementLines + appState.backendDiagnosticsLines)
          HStack(spacing: 8) {
            Button("Look again") { check() }.disabled(isWorking)
            Button("Prepare the data again") { prepareAgain() }.help("Opens the data afresh and brings it up to date. Nothing is deleted.")
          }
          .buttonStyle(DeskEdgeStyle())
          .padding(.bottom, 12)
        }
      }
      .padding(.top, 14)
    }
    .task {
      await appState.refreshDatabaseManagement()
      await appState.refreshActiveBackendValidation()
      await appState.refreshBackendDiagnostics()
    }
  }

  private func prepareAgain() {
    Task {
      await appState.bootstrapLocalDatabase()
      if case .ready = appState.databaseBootstrapState { appState.showToast("The data is ready") }
    }
  }

  private func name(_ profile: BackendProfile) -> String {
    switch profile {
    case .sqliteLocal: device
    case .serenityCloud: "Serenity Cloud"
    case .externalPostgres: "My own PostgreSQL"
    }
  }

  private var switching: String? {
    switch appState.backendSwitchState {
    case .idle: nil
    case .switching(let target): "Moving to \(name(target))…"
    case .succeeded(let message), .failed(let message): message
    }
  }

  private var hasFailed: Bool { if case .failed = appState.backendSwitchState { true } else { false } }
  private var isSignedIn: Bool { if case .authenticated = appState.authSessionState { true } else { false } }
  private var isDamaged: Bool { appState.databaseIntegrityCheckResult != "Not run" && !appState.databaseIntegrityCheckResult.lowercased().contains("ok") }
  private var checked: String {
    if isDamaged { return appState.databaseIntegrityCheckResult }
    return appState.databaseIntegrityCheckResult == "Not run" ? "Looks for anything damaged" : "Everything is in order"
  }

  private func check() {
    isWorking = true
    Task {
      await appState.refreshDatabaseManagement()
      await appState.refreshActiveBackendValidation()
      await appState.refreshBackendDiagnostics()
      isWorking = false
    }
  }

  private func button(_ title: String, _ run: @escaping () async -> Void) -> some View {
    Button(title) {
      isWorking = true
      Task {
        await run()
        isWorking = false
      }
    }
    .buttonStyle(DeskEdgeStyle()).disabled(isWorking)
  }

  private var figures: some View {
    let all: [(String, String)] = [
      (appState.tasks.count.formatted(), "tasks"),
      (appState.journalEntries.count.formatted(), appState.journalEntries.count == 1 ? "journal entry" : "journal entries"),
      (appState.workouts.count.formatted(), appState.workouts.count == 1 ? "workout" : "workouts"),
      size.map { ($0, "MB in all") } ?? (appState.goals.count.formatted(), appState.goals.count == 1 ? "goal" : "goals"),
    ]
    return HStack(spacing: 16) {
      ForEach(all, id: \.1) { number, unit in
        VStack(alignment: .leading, spacing: 0) {
          Text(verbatim: number).look(DeskText.style(30, .light, tracking: -0.04, figure: true)).monospacedDigit().foregroundStyle(DeskLook.ink).frame(height: 34)
          Text(verbatim: unit).look(DeskText.detail).foregroundStyle(DeskLook.dim)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
      }
    }
    .padding(.vertical, 18)
    .overlay(alignment: .top) { DeskLook.hairline.frame(height: 1) }
  }

  /// The size of the file, in megabytes.
  private var size: String? {
    let mark = "SQLite path: "
    guard let path = appState.databaseManagementLines.first(where: { $0.hasPrefix(mark) })?.dropFirst(mark.count),
          let bytes = (try? FileManager.default.attributesOfItem(atPath: String(path)))?[.size] as? Int else { return nil }
    return (Double(bytes) / 1_048_576).formatted(.number.precision(.fractionLength(1)))
  }
}

private struct DeskSetupField: View {
  let name: String
  let example: String
  @Binding var text: String
  var isSecret = false

  var body: some View {
    HStack(spacing: 14) {
      Text(verbatim: name).look(DeskText.body).foregroundStyle(DeskLook.mid).frame(width: 128, alignment: .leading).accessibilityHidden(true)
      if isSecret { DeskSecretField(placeholder: example, text: $text) } else { DeskRingField(id: .own("setup-\(name)"), placeholder: example, text: $text) }
    }
    .padding(.vertical, 4)
  }
}

private struct DeskCloudSetup: View {
  let isSignedIn: Bool
  @EnvironmentObject private var appState: AppState
  @State private var address = ""
  @State private var token = ""
  @State private var signInAddress = ""
  @State private var client = ""
  @State private var redirect = ""
  @State private var code = ""
  @State private var problem: String?
  @State private var canSignIn = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      DeskSetupField(name: "Address", example: "https://", text: $address)
      DeskSetupField(name: "Access token", example: isSignedIn ? "Not needed, you are signed in" : "Or sign in below", text: $token, isSecret: true)
      HStack(spacing: 8) {
        Button("Save") { run { await appState.configureSerenityCloud(baseURL: address, accessToken: token) } }.disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
        Button("Use my sign-in") { run { await appState.configureSerenityCloudFromSignedInSession(baseURLOverride: address); token = "" } }.disabled(!isSignedIn)
        Button("Forget it") { run { await appState.clearSerenityCloudConfiguration(); token = "" } }
      }
      .buttonStyle(DeskEdgeStyle())
      .padding(.vertical, 8)
      DeskHeading("Signing in", top: 12)
      DeskSettingNote(status, isProblem: { if case .failed = appState.authSessionState { true } else { false } }()).padding(.bottom, 6)
      DeskSetupField(name: "Sign-in address", example: "https://", text: $signInAddress)
      DeskSetupField(name: "Client ID", example: "serenity-mac", text: $client)
      DeskSetupField(name: "Comes back to", example: "serenity://", text: $redirect)
      if let problem { DeskSettingNote(problem, isProblem: true).padding(.vertical, 4) }
      HStack(spacing: 8) {
        Button("Save") {
          Task {
            do {
              try await appState.saveOAuthConfiguration(baseURL: signInAddress, clientID: client, redirectURI: redirect)
              problem = nil
              load()
            } catch { problem = error.localizedDescription }
          }
        }
        Button("Forget it") {
          Task {
            await appState.clearOAuthConfiguration()
            problem = nil
            load()
          }
        }
      }
      .buttonStyle(DeskEdgeStyle())
      .padding(.vertical, 8)
      DeskSetupField(name: "Code", example: canSignIn ? "Paste the code you were given" : "Save the address first", text: $code)
      HStack(spacing: 8) {
        Button("Sign in") {
          let typed = code
          Task {
            await appState.loginWithAuthorizationCode(typed)
            if case .authenticated = appState.authSessionState { code = "" }
          }
        }
        .disabled(!canSignIn || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        Button("Sign out") { Task { await appState.logout() } }.disabled(!isSignedIn)
      }
      .buttonStyle(DeskEdgeStyle())
      .padding(EdgeInsets(top: 8, leading: 0, bottom: 14, trailing: 0))
    }
    .onAppear {
      load()
      let saved = appState.cloudBaseURLForSettings()
      address = saved.isEmpty ? signInAddress : saved
    }
  }

  private var status: String {
    switch appState.authSessionState {
    case .authenticated: "You are signed in."
    case .authenticating, .refreshing: "Signing in…"
    case .failed(let message): message
    case .unauthenticated: canSignIn ? "Not signed in." : "Not signed in. It needs an address and a client ID first."
    }
  }

  private func load() {
    let saved = appState.oauthConfigurationForSettings()
    canSignIn = saved != nil
    signInAddress = saved?.baseURL.absoluteString ?? ""
    client = saved?.clientID ?? ""
    redirect = saved?.redirectURI ?? ""
  }

  private func run(_ change: @escaping () async -> Void) {
    Task {
      await change()
      await appState.refreshBackendDiagnostics()
    }
  }
}

private struct DeskPostgresSetup: View {
  @EnvironmentObject private var appState: AppState
  @State private var host = ""
  @State private var port = "5432"
  @State private var database = ""
  @State private var user = ""
  @State private var password = ""
  @State private var encryption = "require"

  private static let modes: [(title: String, value: String)] = [("Off", "disable"), ("Preferred", "prefer"), ("Required", "require"), ("Required, authority checked", "verify-ca"), ("Required, server checked", "verify-full")]

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      DeskSetupField(name: "Server", example: "db.example.com", text: $host)
      DeskSetupField(name: "Port", example: "5432", text: $port)
      DeskSetupField(name: "Database", example: "serenity", text: $database)
      DeskSetupField(name: "User", example: "me", text: $user)
      DeskSetupField(name: "Password", example: "Kept in the keychain", text: $password, isSecret: true)
      HStack(spacing: 14) {
        Text("Encryption").look(DeskText.body).foregroundStyle(DeskLook.mid).frame(width: 128, alignment: .leading)
        DeskPick(name: "Encryption", choices: Self.modes, selected: encryption, width: 240) { encryption = $0 }
      }
      .padding(.vertical, 4)
      HStack(spacing: 8) {
        Button("Save") { run { await appState.configureExternalPostgres(host: host, port: port, database: database, username: user, password: password, sslMode: encryption) } }.disabled(host.trimmingCharacters(in: .whitespaces).isEmpty)
        Button("Forget it") { run { await appState.clearExternalPostgresConfiguration(); password = "" } }
      }
      .buttonStyle(DeskEdgeStyle())
      .padding(EdgeInsets(top: 8, leading: 0, bottom: 14, trailing: 0))
    }
    .onAppear {
      guard let saved = appState.externalPostgresDiagnosticsForSettings() else { return }
      (host, port, database, user, encryption) = (saved.host, String(saved.port), saved.database, saved.username, saved.sslMode)
    }
  }

  private func run(_ change: @escaping () async -> Void) {
    Task {
      await change()
      await appState.refreshBackendDiagnostics()
    }
  }
}
