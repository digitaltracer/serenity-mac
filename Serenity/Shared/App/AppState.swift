import Foundation

public enum BackendProfile: String, CaseIterable, Identifiable, Sendable {
  case sqliteLocal
  case serenityCloud
  case externalPostgres

  public var id: String { rawValue }

  var title: String {
    switch self {
    case .sqliteLocal:
      return "SQLite (Local)"
    case .serenityCloud:
      return "Serenity Cloud"
    case .externalPostgres:
      return "External PostgreSQL"
    }
  }
}

struct AppSettings {
  var backendProfile: BackendProfile = .sqliteLocal
  var localLockEnabled = false
}

enum AppThemePreference: String, CaseIterable, Identifiable {
  case system
  case light
  // Raw value kept as "dark" so saved and synced preferences still resolve.
  case dark
  case trueBlack

  var id: String { rawValue }

  var title: String {
    switch self {
    case .system:
      return "System"
    case .light:
      return "Light"
    case .dark:
      return "Midnight"
    case .trueBlack:
      return "True Black"
    }
  }

  var darkStyle: SerenityDarkStyle {
    self == .trueBlack ? .trueBlack : .midnight
  }
}

enum DatabaseBootstrapState: Equatable {
  case idle
  case bootstrapping
  case ready(path: String, appliedCount: Int)
  case failed(message: String)
}

enum CoreWorkflowState: Equatable {
  case idle
  case loading
  case ready
  case failed(message: String)
}

enum BackendSwitchState: Equatable {
  case idle
  case switching(target: BackendProfile)
  case succeeded(message: String)
  case failed(message: String)
}

struct AppAlert: Identifiable {
  let id = UUID()
  let title: String
  let message: String
}

struct AppToast: Identifiable {
  let id = UUID()
  let message: String
}

enum CoreWorkflowError: Error, LocalizedError {
  case unavailableBackend(String)
  case unsupportedBackend(BackendProfile)

  var errorDescription: String? {
    switch self {
    case .unavailableBackend(let reason):
      return reason
    case .unsupportedBackend(let profile):
      return "\(profile.title) data workflows are not implemented yet."
    }
  }
}

enum OAuthConfigurationValidationError: Error, LocalizedError {
  case missingField(String)
  case invalidBaseURL
  case invalidRedirectURI

  var errorDescription: String? {
    switch self {
    case .missingField(let field):
      return "\(field) is required."
    case .invalidBaseURL:
      return "OAuth base URL must be a valid http(s) URL."
    case .invalidRedirectURI:
      return "OAuth redirect URI must be a valid URI."
    }
  }
}

@MainActor
final class AppState: ObservableObject {
  static let themePreferenceDefaultsKey = "serenity.ui.themePreference"
  static let lastShutdownDayKey = "serenity.daily.lastShutdownDay"
  static let reviewUsesJournalKey = "serenity.review.useJournal"
  static let lastSectionDefaultsKey = "serenity.ui.lastSection"
  static let notificationsEnabledDefaultsKey = "serenity.notifications.enabled"
  static let slackSyncEnabledDefaultsKey = "serenity.slack.syncEnabled"
  static let slackPollIntervalDefaultsKey = "serenity.slack.pollIntervalMinutes"
  static let slackRelevanceDefaultsKey = "serenity.slack.relevance"
  static let googleSyncEnabledDefaultsKey = "serenity.google.syncEnabled"
  static let githubSyncEnabledDefaultsKey = "serenity.github.syncEnabled"
  static let notificationLeadMinutesDefaultsKey = "serenity.notifications.leadMinutes"
  static let localLockEnabledDefaultsKey = "serenity.security.localLock.enabled"
  static let aiQuickCapturePreviewThreshold = 0.75
  private let settingsSync: SettingsSyncCoordinator
  private var settingsSyncObserver: NSObjectProtocol?

  @Published var selectedSection: AppSection? = .home
  /// Where Today's header last sat beside the sidebar, in window coordinates. The lock screen greets there.
  @Published var pendingSettingsTab: SettingsTab?
  @Published var settings = AppSettings()
  @Published var themePreference: AppThemePreference = .system {
    didSet { SerenityUI.darkStyle = themePreference.darkStyle }
  }
  @Published var backendSelectionState = BackendProfileSelectionState(
    activeProfile: .sqliteLocal,
    descriptors: BackendProfileRegistry.live.orderedDescriptors,
    validations: [:],
    lastValidatedAt: [:]
  )
  @Published var activeAlert: AppAlert?
  @Published var activeToast: AppToast?
  @Published var databaseBootstrapState: DatabaseBootstrapState = .idle
  @Published var backendSwitchState: BackendSwitchState = .idle
  @Published var backendDiagnosticsLines: [String] = []
  @Published var authSessionState: AuthSessionState = .unauthenticated
  @Published var localLockStatus: LocalLockStatus = .disabled
  @Published var biometricAvailability: BiometricAuthAvailability = .unavailable(reason: "Not checked")

  @Published var coreWorkflowState: CoreWorkflowState = .idle
  @Published var tasks: [TaskEntity] = []
  @Published var projects: [ProjectEntity] = []
  @Published var journalEntries: [JournalEntryEntity] = []
  @Published var goals: [GoalEntity] = []
  @Published var routines: [RoutineEntity] = []
  @Published var routineChecks: [RoutineCheckEntity] = []
  @Published var focusBlocks: [FocusBlockEntity] = []
  /// Newest week first.
  @Published var weeklyReviews: [WeeklyReviewEntity] = []
  @Published var workouts: [WorkoutEntity] = []
  /// Per device, like Claude's journal switch: off keeps every part of the journal out of reviews.
  @Published var reviewUsesJournal = UserDefaults.standard.bool(forKey: AppState.reviewUsesJournalKey) {
    didSet { UserDefaults.standard.set(reviewUsesJournal, forKey: Self.reviewUsesJournalKey) }
  }
  /// Set when another screen opens Goals on one goal; Goals expands it and clears this.
  @Published var focusedGoalID: String?
  /// A routine to point out when Routines next opens.
  @Published var focusedRoutineID: String?
  /// The ActionHub task filter to open on, set by links from Today.
  @Published var requestedActionHubFilter: ActionHubTaskFilter?
  /// Shows the voice capture sheet. The Mac also opens it as a floating panel from the global shortcut.
  @Published var isVoiceCapturePresented = false
  /// A deletion that can still be taken back, shown as a prominent bar until it times out.
  @Published private(set) var undoToast: UndoToast?
  @Published var isInboxTriagePresented = false
  @Published var isShutdownPresented = false
  @Published private(set) var lastShutdownDay: String? = UserDefaults.standard.string(forKey: AppState.lastShutdownDayKey)
  @Published private(set) var snoozedAttention: [String: String] =
    UserDefaults.standard.dictionary(forKey: AppState.snoozedAttentionKey) as? [String: String] ?? [:]
  @Published private(set) var todayOrder = TodayOrder(stored: UserDefaults.standard.dictionary(forKey: AppState.todayOrderKey))
  @Published var taskFilter = TaskWorkflowFilter()
  @Published var selectedTaskIDs: Set<String> = []
  /// The project whose page is open.
  @Published var openProjectID: String?
  @Published var journalDateRangeEnabled = false
  @Published var journalRangeStartDate: Date = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
  @Published var journalRangeEndDate: Date = Date()
  @Published var journalSearchText = ""
  @Published var includeArchivedProjects = true
  /// Set by ⇧⌘N; Today consumes and clears it.
  @Published var shouldFocusQuickCapture = false
  /// Set by ⌘F; the active section's list view consumes and clears it.
  @Published var shouldFocusSectionSearch = false
  @Published var notificationsEnabled = false
  @Published var notificationLeadMinutes = 0
  @Published var nudgePreferences = NudgePreferences.decode(UserDefaults.standard.string(forKey: NudgePreferences.defaultsKey))
  @Published var dayHours = DayHours.decode(UserDefaults.standard.string(forKey: DayHours.defaultsKey))
  @Published var showNudgesOnThisDevice = UserDefaults.standard.object(forKey: NudgePreferences.showOnThisDeviceKey) as? Bool ?? true
  @Published var notificationsDenied = false
  /// Set by the journal nudge; the journal opens an empty composer and clears it.
  @Published var journalComposeRequested = false
  /// The day "Plan my day" was asked for on this device, which shows proposals even with the nudge off.
  @Published var dayPlanRequestedDay: String?
  private var hasBootstrapped = false
  /// The shared suggestion list, as the Mac last wrote it.
  @Published var suggestions: [Suggestion] = SuggestionStore.decodeList(UserDefaults.standard.string(forKey: SuggestionStore.listKey))
  /// Decisions made on the iPhone, written only there.
  @Published var phoneSuggestionDecisions: [String: SuggestionDecision] =
    SuggestionStore.decodeDecisions(UserDefaults.standard.object(forKey: SuggestionStore.phoneDecisionsKey))
  /// The meeting the open voice capture is following up on.
  @Published var meetingFollowUp: MeetingFollowUp?
  @Published var dayPlanDismissedDay: String? = UserDefaults.standard.string(forKey: AppState.dayPlanDismissedKey)
  @Published var isGlobalSearchPresented = false
  @Published var isHelpCenterPresented = false
  /// The phone's More sheet, opened from Today.
  @Published var isPhoneMorePresented = false
  /// A workout and the plan editor have the iPhone's screen to themselves.
  @Published var hidesPhoneBar = false
  /// Counts taps on the iPhone tab that is already open, which take its page back to the start.
  @Published var phoneTabAgain = 0
  /// The phone's full-screen focus view.
  @Published var isPhoneFocusPresented = false
  /// A serenity:// link from a widget or the Lock Screen, waiting for the phone shell.
  @Published var phoneDeepLink: URL?
  @Published var globalSearchQuery = ""
  @Published var globalSearchResults: [GlobalSearchResult] = []
  @Published var databaseManagementLines: [String] = []
  @Published var databaseIntegrityCheckResult = "Not run"
  @Published var lastDatabaseBackupPath: String?
  @Published var lastDatabaseExportPath: String?
  @Published var googleIntegrationState: GoogleIntegrationState = .disconnected
  @Published var githubIntegrationState: GitHubIntegrationState = .empty
  @Published var slackIntegrationState: SlackIntegrationState = .disconnected
  @Published var slackProposals: [SlackProposal] = []
  @Published var pendingCaptureDraft: CaptureDraftPreview?
  @Published var captureCommandProgress: CaptureCommandProgress?
  @Published var slackRelevanceSettings: SlackRelevanceSettings = .default
  @Published var slackConfigured = false
  @Published var slackChannelsWatched = 0
  @Published var slackLastPass: SlackSyncPass?
  @Published var slackPollIntervalMinutes = 15
  @Published var integrationSyncInProgress = false
  @Published var integrationDiagnosticsLines: [String] = []
  @Published var googleCalendarConfigured = false
  @Published var aiModelCatalog: [AICredentialProvider: [String]] = [:]
  @Published var aiModelRefreshesInFlight: Set<String> = []
  @Published var aiCredentials: [AICredentialEntity] = []
  @Published var aiSettings: AISettingsEntity = .defaultValue
  @Published var standups: [StandupEntity] = []
  @Published var standupBoard: StandupBoard?
  @Published var standupScript: StandupScript?
  /// The instruction the current script was written to, including a just-for-today one, so a
  /// revision keeps to it instead of falling back to the standing format.
  private var standupScriptInstruction: String?
  @Published var standupWrittenByModel = false
  @Published var standupIsWriting = false
  @Published var standupIsRevising = false
  @Published var standupSaveToJournal = true
  /// Once you have moved or added a card, the board stops regathering itself
  /// underneath you.
  @Published var standupBoardEdited = false
  private var pendingStandupDraft: StandupDraft?
  @Published var aiUsageEntries: [AIUsageEntity] = []
  @Published var aiModelRates: [AIModelRateEntity] = []
  @Published var aiStatusMessage = "AI features require a configured provider key."
  @Published var pendingAIQuickCapturePreview: AIQuickCapturePreview?
  @Published var pendingPhotoCapture: PhotoCapturePreview?
  @Published var iCloudSyncState: ICloudSyncState = .idle
  @Published var syncWatch = AppState.storedSyncWatch()

  private let sqliteBackendAdapter: SQLiteBackendAdapter
  private var serenityCloudAdapter: SerenityCloudAdapter?
  private var externalPostgresAdapter: ExternalPostgresAdapter?
  private let backendProfileManager: BackendProfileManager
  private let backendConfigurationStore: BackendConfigurationStore
  private let authSessionManager: AuthSessionManager
  private let localLockManager: LocalLockManager
  private let biometricAuthService: BiometricAuthService
  private let securityAuditService: SecurityAuditService
  private let sensitiveOperationRateGuard: SensitiveOperationRateGuard
  private let googleIntegrationService: GoogleIntegrationService
  private let githubIntegrationService: GitHubIntegrationService
  private let slackIntegrationService: SlackIntegrationService
  private var slackMessageReader: SlackMessageReader?
  private var slackRepositories: GRDBSlackRepositorySet?
  private var slackPollTask: Task<Void, Never>?
  private var calendarRefreshTask: Task<Void, Never>?
  private var standupPrepTask: Task<Void, Never>?
  private var suggestionPollTask: Task<Void, Never>?
  /// The last good GitHub fetch; the Mac folds it into the suggestion list.
  var githubSuggestions: [Suggestion] = []
  private var slackSyncInFlight: Task<IntegrationSyncOutcome?, Never>?
  private let aiWorkflowService: AIWorkflowService
  private let notificationCenter: NotificationCenterAdapter = SystemNotificationCenter()
  private lazy var notificationScheduler = NotificationScheduler(center: notificationCenter)
  private var iCloudSyncEngine: ICloudSyncEngine?

  private var sqliteCoreRepositories: GRDBCoreRepositorySet?
  private var globalSearchDocuments: [GlobalSearchDocument] = []

  init(
    backendProfileManager: BackendProfileManager = BackendProfileManager(),
    sqliteBackendAdapter: SQLiteBackendAdapter = SQLiteBackendAdapter(),
    serenityCloudAdapter: SerenityCloudAdapter? = SerenityCloudConfiguration.fromStoredOrEnvironment().map {
      SerenityCloudAdapter(configuration: $0)
    },
    externalPostgresAdapter: ExternalPostgresAdapter? = ExternalPostgresConfiguration.fromStoredOrEnvironment().map {
      ExternalPostgresAdapter(configuration: $0)
    },
    backendConfigurationStore: BackendConfigurationStore = BackendConfigurationStore(),
    authSessionManager: AuthSessionManager = AuthSessionManager(),
    localLockManager: LocalLockManager = LocalLockManager(),
    biometricAuthService: BiometricAuthService = BiometricAuthService(),
    securityAuditService: SecurityAuditService? = nil,
    sensitiveOperationRateGuard: SensitiveOperationRateGuard = SensitiveOperationRateGuard(),
    googleIntegrationService: GoogleIntegrationService? = nil,
    githubIntegrationService: GitHubIntegrationService = GitHubIntegrationService(),
    slackIntegrationService: SlackIntegrationService? = nil,
    aiWorkflowService: AIWorkflowService? = nil,
    settingsSync: SettingsSyncCoordinator = .shared
  ) {
    self.settingsSync = settingsSync
    self.backendProfileManager = backendProfileManager
    self.sqliteBackendAdapter = sqliteBackendAdapter
    self.serenityCloudAdapter = serenityCloudAdapter
    self.externalPostgresAdapter = externalPostgresAdapter
    self.backendConfigurationStore = backendConfigurationStore
    self.authSessionManager = authSessionManager
    self.localLockManager = localLockManager
    self.biometricAuthService = biometricAuthService
    self.securityAuditService = securityAuditService ?? SecurityAuditService(sqliteBackendAdapter: sqliteBackendAdapter)
    self.sensitiveOperationRateGuard = sensitiveOperationRateGuard
    self.googleIntegrationService = googleIntegrationService ?? GoogleIntegrationService()
    self.githubIntegrationService = githubIntegrationService
    self.slackIntegrationService = slackIntegrationService ?? SlackIntegrationService()
    self.aiWorkflowService = aiWorkflowService ?? AIWorkflowService(sqliteBackendAdapter: sqliteBackendAdapter)

    if let storedTheme = UserDefaults.standard.string(forKey: Self.themePreferenceDefaultsKey),
       let preference = AppThemePreference(rawValue: storedTheme) {
      themePreference = preference
    }
    // Observers don't fire for assignments made in init.
    SerenityUI.darkStyle = themePreference.darkStyle

    settings.localLockEnabled = UserDefaults.standard.bool(forKey: Self.localLockEnabledDefaultsKey)

    if let storedSection = UserDefaults.standard.string(forKey: Self.lastSectionDefaultsKey),
       let section = AppSection(rawValue: storedSection) {
      selectedSection = section
    }

    notificationsEnabled = UserDefaults.standard.bool(forKey: Self.notificationsEnabledDefaultsKey)
    notificationLeadMinutes = UserDefaults.standard.integer(forKey: Self.notificationLeadMinutesDefaultsKey)

    attachSerenityCloudTokenProvider()

    settingsSyncObserver = NotificationCenter.default.addObserver(
      forName: .settingsDidChangeRemotely,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      let keys = (notification.userInfo?["changedKeys"] as? [String]) ?? []
      Task { @MainActor [weak self] in
        self?.applyRemoteSettingChanges(Set(keys))
      }
    }
  }

  deinit {
    if let settingsSyncObserver {
      NotificationCenter.default.removeObserver(settingsSyncObserver)
    }
  }

  private func applyRemoteSettingChanges(_ keys: Set<String>) {
    if keys.contains(Self.themePreferenceDefaultsKey) {
      if let storedTheme = UserDefaults.standard.string(forKey: Self.themePreferenceDefaultsKey),
         let preference = AppThemePreference(rawValue: storedTheme) {
        themePreference = preference
      }
    }
    if keys.contains(Self.localLockEnabledDefaultsKey) {
      settings.localLockEnabled = UserDefaults.standard.bool(forKey: Self.localLockEnabledDefaultsKey)
    }
    if keys.contains(Self.lastShutdownDayKey) {
      lastShutdownDay = UserDefaults.standard.string(forKey: Self.lastShutdownDayKey)
      syncTaskNotifications()
    }
    if keys.contains(NudgePreferences.defaultsKey) {
      reloadNudgePreferences()
    }
    if keys.contains(DayHours.defaultsKey) {
      reloadDayHours()
    }
    if keys.contains(SuggestionStore.listKey) || keys.contains(SuggestionStore.phoneDecisionsKey) {
      suggestionStoreChanged()
    }
    if keys.contains(Self.dayPlanDismissedKey) {
      dayPlanDismissedDay = UserDefaults.standard.string(forKey: Self.dayPlanDismissedKey)
      syncTaskNotifications()
    }
    if keys.contains(Self.snoozedAttentionKey) {
      snoozedAttention = UserDefaults.standard.dictionary(forKey: Self.snoozedAttentionKey) as? [String: String] ?? [:]
    }
    if keys.contains(Self.todayOrderKey) {
      todayOrder = TodayOrder(stored: UserDefaults.standard.dictionary(forKey: Self.todayOrderKey))
    }
  }

  var filteredTasks: [TaskEntity] {
    tasks.filter { task in
      switch taskFilter.completion {
      case .all:
        break
      case .open:
        if task.completed { return false }
      case .completed:
        if !task.completed { return false }
      }

      if let priority = taskFilter.priority.matches,
         task.priority != priority {
        return false
      }

      let query = taskFilter.query.trimmingCharacters(in: .whitespacesAndNewlines)
      if query.isEmpty {
        return true
      }

      let haystack = [
        task.title,
        task.description ?? "",
        TaskLength.shownTags(task.tags).joined(separator: " "),
        task.subtasks.map(\.title).joined(separator: " "),
      ]
        .joined(separator: " ")
        .lowercased()

      return haystack.contains(query.lowercased())
    }
  }

  var todayTasks: [TaskEntity] {
    let today = Calendar.current.startOfDay(for: Date())
    return tasks
      .filter { task in
        guard let dueDate = task.dueDate, !Snooze.isSnoozed(task.tags) else { return false }
        return Calendar.current.isDate(dueDate, inSameDayAs: today)
      }
      .sorted { lhs, rhs in
        (lhs.dueDate ?? lhs.createdAt) < (rhs.dueDate ?? rhs.createdAt)
      }
  }

  var overdueTasks: [TaskEntity] {
    let startOfToday = Calendar.current.startOfDay(for: Date())
    return tasks
      .filter { task in
        guard let dueDate = task.dueDate, !Snooze.isSnoozed(task.tags) else { return false }
        // A meeting that has passed is over, not late.
        return !task.completed && dueDate < startOfToday && !WeeklyRecap.isCalendarEvent(task)
      }
      .sorted { lhs, rhs in
        (lhs.dueDate ?? lhs.createdAt) < (rhs.dueDate ?? rhs.createdAt)
      }
  }

  /// Dated beyond today but close enough to matter. Without this band a task
  /// captured as "tomorrow" would belong to no band at all and vanish from Home
  /// the moment it was saved.
  var upcomingTasks: [TaskEntity] {
    let calendar = Calendar.current
    let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))
    guard
      let startOfTomorrow,
      let horizon = calendar.date(byAdding: .day, value: 7, to: startOfTomorrow)
    else {
      return []
    }

    return tasks
      .filter { task in
        guard !task.completed, let dueDate = task.dueDate, !Snooze.isSnoozed(task.tags) else { return false }
        return dueDate >= startOfTomorrow && dueDate < horizon
      }
      .sorted { ($0.dueDate ?? $0.createdAt) < ($1.dueDate ?? $1.createdAt) }
  }

  /// What the menu bar shows at a glance: everything still owed today.
  var menuBarRemainingCount: Int {
    overdueTasks.count + todayLeft.count
  }

  /// When that number next changes by itself: a meeting of today ends, or the day does.
  func menuBarNextChange(after now: Date = Date()) -> Date {
    let calendar = Calendar.current, midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(3600)
    return tasks.compactMap { task in
      guard !task.completed, WeeklyRecap.isCalendarEvent(task), let due = task.dueDate, DeskClock.isTimed(due), let end = TaskLength.interval(of: task)?.end else { return nil }
      return end > now ? end : nil
    }.min().map { min($0, midnight) } ?? midnight
  }

  /// Open today, without the meetings that are over.
  var todayLeft: [TaskEntity] {
    let now = Date()
    return todayTasks.filter { task in
      guard !task.completed else { return false }
      guard WeeklyRecap.isCalendarEvent(task), let due = task.dueDate, DeskClock.isTimed(due) else { return true }
      return (TaskLength.interval(of: task)?.end ?? due) > now
    }
  }

  /// Captured but not yet scheduled. Quick capture lands here, so Home has to
  /// show it — otherwise anything typed without a date disappears on send.
  /// Undated open tasks waiting to be sorted. Ones kept for someday have been sorted, so they leave.
  var inboxTasks: [TaskEntity] {
    tasks
      .filter { !$0.completed && $0.dueDate == nil && !$0.tags.contains(Self.somedayTag) && !Snooze.isSnoozed($0.tags) }
      .sorted { $0.createdAt > $1.createdAt }
  }

  nonisolated static let somedayTag = "someday"

  /// Every task except the snoozed ones, for Today's plan.
  var unsnoozedTasks: [TaskEntity] {
    tasks.filter { !Snooze.isSnoozed($0.tags) }
  }

  // MARK: Snooze

  static let snoozedAttentionKey = "serenity.today.snoozedAttention"

  func snoozeTask(id: String, until day: Date) async {
    guard let previous = tasks.first(where: { $0.id == id })?.tags else { return }
    await adjustTask(id: id) { task in
      task.tags.removeAll(where: Snooze.isTag)
      task.tags.append(Snooze.tag(until: day))
    }
    offerUndo("Snoozed until \(Self.snoozeDayText(day))") { [weak self] in
      await self?.adjustTask(id: id) { $0.tags = previous }
    }
  }

  func isAttentionSnoozed(_ id: String, now: Date = Date()) -> Bool {
    Snooze.isHidden(id, in: snoozedAttention, on: now)
  }

  func snoozeAttention(id: String, until day: Date, now: Date = Date()) {
    let previous = snoozedAttention
    var next = Snooze.pruned(previous, on: now)
    next[id] = RoutineDay.key(for: Calendar.current.startOfDay(for: day))
    saveSnoozedAttention(next)
    offerUndo("Snoozed until \(Self.snoozeDayText(day))") { [weak self] in
      self?.saveSnoozedAttention(previous)
    }
  }

  /// Hides a Today card until `day` without an Undo, for when the card's own action already has one.
  func hideAttention(id: String, until day: Date, now: Date = Date()) {
    var next = Snooze.pruned(snoozedAttention, on: now)
    next[id] = RoutineDay.key(for: Calendar.current.startOfDay(for: day))
    saveSnoozedAttention(next)
  }

  private func saveSnoozedAttention(_ value: [String: String]) {
    snoozedAttention = value
    SettingsSyncCoordinator.shared.setSyncable(value.isEmpty ? nil : value, forKey: Self.snoozedAttentionKey)
  }

  // MARK: Today's order

  static let todayOrderKey = "serenity.today.order"

  /// Keeps the order today's list was dragged into, on every device, until the day is over.
  func setTodayOrder(_ ids: [String], now: Date = Date()) {
    let previous = todayOrder, next = TodayOrder(day: TodayOrder.key(for: now), ids: ids)
    guard next != previous else { return }
    saveTodayOrder(next)
    offerUndo("New order") { [weak self] in self?.saveTodayOrder(previous) }
  }

  private func saveTodayOrder(_ value: TodayOrder?) {
    todayOrder = value
    SettingsSyncCoordinator.shared.setSyncable(value?.stored, forKey: Self.todayOrderKey)
  }

  static func snoozeDayText(_ day: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDate(day, inSameDayAs: Snooze.tomorrow()) { return "tomorrow" }
    return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
  }

  var filteredJournalEntries: [JournalEntryEntity] {
    guard journalDateRangeEnabled else {
      return journalEntries
    }

    let interval = DateInterval(start: min(journalRangeStartDate, journalRangeEndDate), end: max(journalRangeStartDate, journalRangeEndDate))
    return journalEntries.filter { interval.contains($0.date) }
  }

  func setSection(_ section: AppSection?) {
    selectedSection = section

    if let section {
      AppLogger.info("Section selected: \(section.rawValue)")
      // Deliberately not synced through iCloud: theme should follow you between
      // devices, but which pane this Mac was on should not.
      UserDefaults.standard.set(section.rawValue, forKey: Self.lastSectionDefaultsKey)
    }
  }

  func setSection(_ section: AppSection?, settingsTab tab: SettingsTab) {
    pendingSettingsTab = tab
    setSection(section)
  }

  func openGlobalSearch(prefill query: String? = nil) {
    isHelpCenterPresented = false
    isGlobalSearchPresented = true

    if let query {
      setGlobalSearchQuery(query)
    }
  }

  func closeGlobalSearch() {
    isGlobalSearchPresented = false
  }

  func openHelpCenter() {
    isGlobalSearchPresented = false
    isHelpCenterPresented = true
  }

  func closeHelpCenter() {
    isHelpCenterPresented = false
  }

  func selectGlobalSearchResult(_ result: GlobalSearchResult) {
    setSection(result.type.targetSection)
    closeGlobalSearch()
  }

  func setThemePreference(_ preference: AppThemePreference) {
    themePreference = preference
    settingsSync.setSyncable(preference.rawValue, forKey: Self.themePreferenceDefaultsKey)
    AppLogger.info("Theme preference updated: \(preference.rawValue)")
  }

  func showError(title: String, message: String) {
    AppLogger.error("\(title): \(message)")
    activeAlert = AppAlert(title: title, message: message)
  }

  func showToast(_ message: String) {
    AppLogger.info("Toast: \(message)")
    activeToast = AppToast(message: message)

    Task {
      try? await Task.sleep(for: .seconds(3))
      if activeToast?.message == message {
        activeToast = nil
      }
    }
  }

  /// An unreachable remote backend stays selected: it has no local copy, so falling back to SQLite
  /// would show a different dataset. The banner offers Retry and "Switch to local" instead.
  func loadBackendSelectionState() async {
    var state = await backendProfileManager.currentState()
    backendSelectionState = state
    settings.backendProfile = state.activeProfile

    if state.activeProfile == .serenityCloud {
      await refreshSerenityCloudToken(force: false)
    }

    state = await backendProfileManager.refreshValidation()
    backendSelectionState = state

    await refreshBackendDiagnostics()
  }

  func retryActiveBackend() async {
    if backendSelectionState.activeProfile == .serenityCloud {
      await refreshSerenityCloudToken(force: false)
    }
    await refreshActiveBackendValidation()
    if !backendSelectionState.activeProfileUnavailable {
      await refreshCoreWorkflowData()
    }
  }

  /// The only path that saves a move off an unreachable backend.
  func switchToLocalBackend() async {
    await handleBackendProfileSelection(.sqliteLocal)
    await bootstrapLocalDatabaseIfNeeded()
    await refreshCoreWorkflowData()
  }

  /// A signed-in session's token expires hourly. The stored cloud copy follows each refresh, so
  /// neither the backend check nor a request goes out with a dead token. `nil` when the cloud
  /// token was typed in rather than taken from the session.
  @discardableResult
  func refreshSerenityCloudToken(force: Bool) async -> String? {
    let followsSession: Bool
    if let recorded = backendConfigurationStore.serenityCloudUsesSignedInSession() {
      followsSession = recorded
    } else {
      followsSession = await authSessionManager.hasStoredSession()
    }
    guard followsSession else { return nil }

    let state = force
      ? await authSessionManager.refreshSession(force: true)
      : await authSessionManager.refreshSessionIfNeeded()
    authSessionState = state
    guard case .authenticated(let session) = state else { return nil }

    if let stored = backendConfigurationStore.loadSerenityCloudConfiguration(),
       stored.accessToken != session.accessToken {
      _ = try? backendConfigurationStore.saveSerenityCloudConfiguration(
        baseURLString: stored.baseURL.absoluteString,
        accessToken: session.accessToken,
        timeout: stored.timeout
      )
    }
    return session.accessToken
  }

  private func attachSerenityCloudTokenProvider() {
    serenityCloudAdapter?.accessTokenProvider = { [weak self] force in
      await self?.refreshSerenityCloudToken(force: force)
    }
  }

  /// Loads everything once, whether a window opened or Serenity started at login with none.
  func bootstrapOnce() async {
    guard !hasBootstrapped else { return }
    hasBootstrapped = true
    await bootstrapAuthSession()
    await bootstrapLocalLockState()
    await loadBackendSelectionState()
    await refreshActiveBackendValidation()
    await bootstrapLocalDatabaseIfNeeded()
    await refreshCoreWorkflowData()
    await requestNudgePermissionIfNeeded()
    await bootstrapIntegrations()
    await bootstrapAIWorkflows()
    await refreshDatabaseManagement()
  }

  func bootstrapAuthSession() async {
    await authSessionManager.updateConfiguration(OAuthEnvironmentConfiguration.fromStoredOrEnvironment())
    authSessionState = await authSessionManager.bootstrap()
  }

  func oauthConfigurationForSettings() -> OAuthEnvironmentConfiguration? {
    OAuthEnvironmentConfiguration.fromStoredOrEnvironment()
  }

  func saveOAuthConfiguration(baseURL: String, clientID: String, redirectURI: String) async throws {
    let trimmedBaseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedRedirectURI = redirectURI.trimmingCharacters(in: .whitespacesAndNewlines)

    guard !trimmedBaseURL.isEmpty else {
      throw OAuthConfigurationValidationError.missingField("OAuth base URL")
    }
    guard !trimmedClientID.isEmpty else {
      throw OAuthConfigurationValidationError.missingField("OAuth client ID")
    }
    guard !trimmedRedirectURI.isEmpty else {
      throw OAuthConfigurationValidationError.missingField("OAuth redirect URI")
    }

    guard
      let parsedBaseURL = URL(string: trimmedBaseURL),
      let scheme = parsedBaseURL.scheme?.lowercased(),
      scheme == "http" || scheme == "https"
    else {
      throw OAuthConfigurationValidationError.invalidBaseURL
    }

    guard
      let parsedRedirect = URL(string: trimmedRedirectURI),
      parsedRedirect.scheme != nil
    else {
      throw OAuthConfigurationValidationError.invalidRedirectURI
    }

    let configuration = OAuthEnvironmentConfiguration(
      baseURL: parsedBaseURL,
      clientID: trimmedClientID,
      redirectURI: trimmedRedirectURI
    )
    configuration.persist()
    await authSessionManager.updateConfiguration(configuration)
    if case .failed(let message) = authSessionState, message == OAuthClientError.notConfigured.localizedDescription {
      authSessionState = .unauthenticated
    }
    showToast("OAuth configuration saved")
  }

  func clearOAuthConfiguration() async {
    OAuthEnvironmentConfiguration.clearStored()
    let fallback = OAuthEnvironmentConfiguration.fromEnvironment()
    await authSessionManager.updateConfiguration(fallback)
    if case .failed(let message) = authSessionState, message == OAuthClientError.notConfigured.localizedDescription {
      authSessionState = .unauthenticated
    }

    if fallback == nil {
      showToast("OAuth configuration cleared")
    } else {
      showToast("Using environment OAuth defaults")
    }
  }

  func loginWithAuthorizationCode(_ code: String) async {
    guard await assertRateLimit(for: .signIn, operationName: "Sign in") else { return }

    let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      showToast("Authorization code is required")
      return
    }

    authSessionState = await authSessionManager.login(withAuthorizationCode: trimmed)
    let succeeded: Bool = {
      if case .authenticated = authSessionState {
        return true
      }
      return false
    }()

    await securityAuditService.record(
      eventType: .authentication,
      severity: succeeded ? .info : .warning,
      message: succeeded ? "User signed in" : "Sign in failed",
      metadata: ["source": "settings"]
    )
  }

  func logout() async {
    guard await assertRateLimit(for: .signOut, operationName: "Sign out") else { return }

    authSessionState = await authSessionManager.logout()
    await securityAuditService.record(
      eventType: .authentication,
      severity: .info,
      message: "User signed out",
      metadata: ["source": "settings"]
    )
  }

  func bootstrapLocalLockState() async {
    localLockStatus = await localLockManager.bootstrap(isEnabled: settings.localLockEnabled)
    biometricAvailability = biometricAuthService.availability()
  }

  func handleLocalLockToggle(_ enabled: Bool, password: String? = nil) async {
    guard await assertRateLimit(for: .localLockToggle, operationName: "Local lock toggle") else { return }

    if enabled {
      let trimmed = password?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      guard !trimmed.isEmpty else {
        settings.localLockEnabled = false
        showToast("Choose a password first")
        return
      }

      localLockStatus = await localLockManager.setEnabled(true, password: trimmed)
      settings.localLockEnabled = true
      settingsSync.setSyncable(true, forKey: Self.localLockEnabledDefaultsKey)
      await securityAuditService.record(
        eventType: .localLock,
        severity: .info,
        message: "Local lock enabled"
      )
      showToast("The lock is on")
    } else {
      localLockStatus = await localLockManager.setEnabled(false, password: nil)
      settings.localLockEnabled = false
      settingsSync.setSyncable(false, forKey: Self.localLockEnabledDefaultsKey)
      await securityAuditService.record(
        eventType: .localLock,
        severity: .warning,
        message: "Local lock disabled"
      )
      showToast("The lock is off")
    }
  }

  func lockAppNow() async {
    guard settings.localLockEnabled else {
      showToast("Turn the lock on first")
      return
    }

    localLockStatus = await localLockManager.lock()
    await securityAuditService.record(
      eventType: .localLock,
      severity: .info,
      message: "App locked manually"
    )
  }

  func unlockAppWithPassword(_ password: String) async {
    guard await assertRateLimit(for: .passwordUnlock, operationName: "Password unlock") else { return }

    let trimmedPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedPassword.isEmpty else {
      showToast("Type your password")
      return
    }

    localLockStatus = await localLockManager.unlock(password: trimmedPassword)
    let severity: SecurityAuditSeverity = {
      if case .unlocked = localLockStatus { return .info }
      if case .lockedOut = localLockStatus { return .critical }
      return .warning
    }()

    await securityAuditService.record(
      eventType: .localLock,
      severity: severity,
      message: "Password unlock attempt",
      metadata: ["status": statusMessage(for: localLockStatus)]
    )
  }

  @discardableResult
  func unlockAppWithBiometrics() async -> BiometricAuthOutcome {
    guard await assertRateLimit(for: .biometricUnlock, operationName: "Biometric unlock") else { return .failed }

    biometricAvailability = biometricAuthService.availability()

    guard case .available = biometricAvailability else {
      showToast("This device has nothing to unlock with. Use your password")
      return .failed
    }

    // The lock screen's own tick says it there.
    let showsTick = isLockOverlayVisible
    let outcome = await biometricAuthService.attempt(reason: "Unlock Serenity")
    if outcome == .success {
      localLockStatus = await localLockManager.unlockWithBiometric()
      if !showsTick { showToast("Unlocked with biometrics") }
      await securityAuditService.record(
        eventType: .biometricUnlock,
        severity: .info,
        message: "Unlocked with biometrics"
      )
    } else {
      if outcome == .failed { showToast("That did not work. Try again, or use your password") }
      await securityAuditService.record(
        eventType: .biometricUnlock,
        severity: outcome == .cancelled ? .info : .warning,
        message: outcome == .cancelled ? "Biometric prompt dismissed" : "Biometric authentication failed"
      )
    }
    return outcome
  }

  var isLockOverlayVisible: Bool {
    guard settings.localLockEnabled else { return false }
    switch localLockStatus {
    case .locked, .lockedOut:
      return true
    case .disabled, .unlocked:
      return false
    }
  }

  func statusMessage(for lockStatus: LocalLockStatus) -> String {
    switch lockStatus {
    case .disabled:
      return "Local lock disabled"
    case .unlocked:
      return "Unlocked"
    case .locked(let attemptsRemaining):
      return "Locked (\(attemptsRemaining) attempts remaining before lockout)"
    case .lockedOut(let until):
      return "Locked out until \(Self.backendDiagnosticsDateFormatter.string(from: until))"
    }
  }

  func handleBackendProfileSelection(_ profile: BackendProfile) async {
    guard profile != backendSelectionState.activeProfile else { return }
    guard await assertRateLimit(for: .backendSwitch, operationName: "Backend switch") else { return }

    backendSwitchState = .switching(target: profile)
    let switchResult = await backendProfileManager.switchProfile(to: profile)
    backendSelectionState = switchResult.state
    settings.backendProfile = switchResult.activeProfile

    if switchResult.switched {
      let message = "Primary backend switched to \(switchResult.activeProfile.title)"
      backendSwitchState = .succeeded(message: message)
      showToast(message)
      AppLogger.info("Backend profile changed to: \(switchResult.activeProfile.rawValue)")
      await securityAuditService.record(
        eventType: .backendSwitch,
        severity: .info,
        message: "Primary backend switched",
        metadata: ["activeProfile": switchResult.activeProfile.rawValue]
      )
    } else {
      let message = switchResult.validationState.message
      backendSwitchState = .failed(message: message)
      showToast("\(profile.title): \(message)")
      AppLogger.error("Backend switch to \(profile.rawValue) failed: \(message)")
      await securityAuditService.record(
        eventType: .backendSwitch,
        severity: .warning,
        message: "Primary backend switch rejected",
        metadata: [
          "requestedProfile": profile.rawValue,
          "reason": message,
        ]
      )
    }

    await refreshBackendDiagnostics()
    await refreshCoreWorkflowData()
    await refreshDatabaseManagement()
  }

  func configureSerenityCloud(baseURL: String, accessToken: String, fromSignedInSession: Bool = false) async {
    do {
      let configuration = try backendConfigurationStore.saveSerenityCloudConfiguration(
        baseURLString: baseURL,
        accessToken: accessToken
      )
      backendConfigurationStore.setSerenityCloudUsesSignedInSession(fromSignedInSession)
      serenityCloudAdapter = SerenityCloudAdapter(configuration: configuration)
      attachSerenityCloudTokenProvider()
      showToast("Serenity Cloud configuration saved")

      await refreshActiveBackendValidation()
      await refreshBackendDiagnostics()

      if backendSelectionState.activeProfile == .serenityCloud {
        await refreshCoreWorkflowData()
      }
    } catch {
      showError(title: "Cloud configuration failed", message: error.localizedDescription)
    }
  }

  func configureSerenityCloudFromSignedInSession(baseURLOverride: String? = nil) async {
    let trimmedOverride = baseURLOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let resolvedBaseURL: String
    if !trimmedOverride.isEmpty {
      resolvedBaseURL = trimmedOverride
    } else if let oauthConfiguration = OAuthEnvironmentConfiguration.fromStoredOrEnvironment() {
      resolvedBaseURL = oauthConfiguration.baseURL.absoluteString
    } else {
      showError(
        title: "Cloud configuration failed",
        message: "Provide a cloud base URL or save OAuth configuration first."
      )
      return
    }

    authSessionState = await authSessionManager.refreshSessionIfNeeded()
    guard case .authenticated(let session) = authSessionState else {
      showError(
        title: "Sign in required",
        message: "Sign in from the Auth Session section, then click Use signed-in session."
      )
      return
    }

    await configureSerenityCloud(baseURL: resolvedBaseURL, accessToken: session.accessToken, fromSignedInSession: true)
  }

  func clearSerenityCloudConfiguration() async {
    backendConfigurationStore.clearSerenityCloudConfiguration()
    serenityCloudAdapter = nil

    if settings.backendProfile == .serenityCloud {
      await handleBackendProfileSelection(.sqliteLocal)
    }

    await refreshActiveBackendValidation()
    await refreshBackendDiagnostics()
    showToast("Serenity Cloud configuration cleared")
  }

  func configureExternalPostgres(
    host: String,
    port: String,
    database: String,
    username: String,
    password: String,
    sslMode: String
  ) async {
    let trimmedPort = port.trimmingCharacters(in: .whitespacesAndNewlines)
    let parsedPort = UInt16(trimmedPort.isEmpty ? "5432" : trimmedPort)
    guard let parsedPort else {
      showToast("PostgreSQL port must be a valid number")
      return
    }

    do {
      let configuration = try backendConfigurationStore.saveExternalPostgresConfiguration(
        host: host,
        port: parsedPort,
        database: database,
        username: username,
        password: password,
        sslMode: sslMode
      )
      externalPostgresAdapter = ExternalPostgresAdapter(configuration: configuration)
      showToast("PostgreSQL configuration saved")

      await refreshActiveBackendValidation()
      await refreshBackendDiagnostics()

      if backendSelectionState.activeProfile == .externalPostgres {
        await refreshCoreWorkflowData()
      }
    } catch {
      showError(title: "PostgreSQL configuration failed", message: error.localizedDescription)
    }
  }

  func clearExternalPostgresConfiguration() async {
    backendConfigurationStore.clearExternalPostgresConfiguration()
    externalPostgresAdapter = nil

    if settings.backendProfile == .externalPostgres {
      await handleBackendProfileSelection(.sqliteLocal)
    }

    await refreshActiveBackendValidation()
    await refreshBackendDiagnostics()
    showToast("PostgreSQL configuration cleared")
  }

  func cloudBaseURLForSettings() -> String {
    serenityCloudAdapter?.diagnostics().baseURL ?? ""
  }

  func externalPostgresDiagnosticsForSettings() -> ExternalPostgresDiagnostics? {
    externalPostgresAdapter?.diagnostics()
  }

  func refreshActiveBackendValidation() async {
    let updatedState = await backendProfileManager.refreshValidation()
    backendSelectionState = updatedState
    await refreshBackendDiagnostics()
  }

  func validationState(for profile: BackendProfile) -> BackendProfileValidationState {
    backendSelectionState.validations[profile] ?? .unknown
  }

  func bootstrapLocalDatabaseIfNeeded() async {
    guard settings.backendProfile == .sqliteLocal else { return }
    guard case .idle = databaseBootstrapState else { return }

    await bootstrapLocalDatabase()
  }

  func bootstrapLocalDatabase() async {
    databaseBootstrapState = .bootstrapping

    do {
      let summary = try await sqliteBackendAdapter.bootstrap()
      let repositories = try sqliteBackendAdapter.makeCoreRepositories()
      sqliteCoreRepositories = repositories
      await installICloudSyncEngine(using: repositories)

      databaseBootstrapState = .ready(
        path: summary.databasePath,
        appliedCount: summary.appliedMigrations.count
      )

      if summary.appliedMigrations.isEmpty {
        showToast("Local database ready")
      } else {
        showToast("Applied \(summary.appliedMigrations.count) migration(s)")
      }

      AppLogger.info(
        "Database bootstrap complete at \(summary.databasePath). Applied: \(summary.appliedMigrations.count), Skipped: \(summary.skippedMigrations.count)"
      )
      await refreshBackendDiagnostics()
      await refreshDatabaseManagement()
    } catch {
      sqliteCoreRepositories = nil
      let message = (error as NSError).localizedDescription
      databaseBootstrapState = .failed(message: message)
      showError(title: "Your data could not be opened", message: message)
      await refreshBackendDiagnostics()
      await refreshDatabaseManagement()
    }
  }

  func bootstrapIntegrations() async {
    googleCalendarConfigured = googleIntegrationService.isConfigured

    do {
      let restoredSession = await googleIntegrationService.restorePreviousSession()
      let storedSession = try await googleIntegrationService.currentSession()
      if let googleSession = restoredSession ?? storedSession {
        googleIntegrationState.connected = true
        googleIntegrationState.userEmail = googleSession.userEmail
        googleIntegrationState.expiresAt = googleSession.expiresAt
        googleIntegrationState.syncEnabled = UserDefaults.standard.bool(forKey: Self.googleSyncEnabledDefaultsKey)
      } else {
        googleIntegrationState = .disconnected
      }
    } catch {
      googleIntegrationState.lastError = error.localizedDescription
    }
    restartCalendarRefresh()
    restartStandupPrep()
    restartSuggestionPolling()

    slackConfigured = slackIntegrationService.isConfigured

    if let slackSession = try? slackIntegrationService.currentSession() {
      slackIntegrationState.connected = true
      slackIntegrationState.teamName = slackSession.teamName
      slackIntegrationState.userName = slackSession.userName
      slackIntegrationState.expiresAt = slackSession.expiresAt
      // A stored session means the user connected on purpose, so default the
      // toggle on rather than restoring it silently off.
      slackIntegrationState.syncEnabled = UserDefaults.standard.object(
        forKey: Self.slackSyncEnabledDefaultsKey
      ) as? Bool ?? true
      if let stored = UserDefaults.standard.object(forKey: Self.slackPollIntervalDefaultsKey) as? Int {
        slackPollIntervalMinutes = max(1, stored)
      }
      if let data = UserDefaults.standard.data(forKey: Self.slackRelevanceDefaultsKey),
         let stored = try? JSONDecoder().decode(SlackRelevanceSettings.self, from: data) {
        slackRelevanceSettings = stored
      }
    } else {
      slackIntegrationState = .disconnected
    }
    await loadSlackProposals()
    restartSlackPolling()
    if slackIntegrationState.connected, slackIntegrationState.syncEnabled {
      Task { _ = await self.syncSlackNow() }
    }

    githubIntegrationState.syncEnabled = UserDefaults.standard.bool(forKey: Self.githubSyncEnabledDefaultsKey)
    do {
      let tokens = try await githubIntegrationService.listTokens()
      githubIntegrationState.tokens = tokens
    } catch {
      githubIntegrationState.lastError = error.localizedDescription
    }

    await refreshIntegrationDiagnostics()
  }

  func connectGoogleIntegration() async {
    AppLogger.info("connectGoogleIntegration: starting")
    do {
      let session = try await googleIntegrationService.signIn()
      AppLogger.info("connectGoogleIntegration: signIn returned email=\(session.userEmail ?? "nil")")
      googleIntegrationState.connected = true
      googleIntegrationState.userEmail = session.userEmail
      googleIntegrationState.expiresAt = session.expiresAt
      googleIntegrationState.lastError = nil
      showToast("Google is connected")
      await refreshIntegrationDiagnostics()
    } catch {
      AppLogger.error("connectGoogleIntegration: signIn threw \(error)")
      googleIntegrationState.lastError = error.localizedDescription
      showError(title: "Google could not be connected", message: error.localizedDescription)
      await refreshIntegrationDiagnostics()
    }
  }

  func connectGoogleWithAccessToken(
    accessToken: String,
    refreshToken: String?,
    userEmail: String?,
    expiresInHours: Int
  ) async {
    let trimmedToken = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedToken.isEmpty else {
      showToast("Google access token is required")
      return
    }

    let expiresAt = Calendar.current.date(byAdding: .hour, value: max(1, expiresInHours), to: Date())
    do {
      _ = try await googleIntegrationService.connectWithToken(
        accessToken: trimmedToken,
        refreshToken: refreshToken?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true ? nil : refreshToken,
        expiresAt: expiresAt,
        userEmail: userEmail?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true ? nil : userEmail
      )
      googleIntegrationState.connected = true
      googleIntegrationState.userEmail = userEmail
      googleIntegrationState.expiresAt = expiresAt
      googleIntegrationState.lastError = nil
      showToast("Google token connected")
      await refreshIntegrationDiagnostics()
    } catch {
      googleIntegrationState.lastError = error.localizedDescription
      showError(title: "Google token connect failed", message: error.localizedDescription)
      await refreshIntegrationDiagnostics()
    }
  }

  func disconnectGoogleIntegration() async {
    do {
      try await googleIntegrationService.disconnect()
      googleIntegrationState = .disconnected
      showToast("Google is disconnected")
    } catch {
      googleIntegrationState.lastError = error.localizedDescription
      showError(title: "Google could not be disconnected", message: error.localizedDescription)
    }
    await refreshIntegrationDiagnostics()
  }

  func setGoogleIntegrationSyncEnabled(_ enabled: Bool) async {
    googleIntegrationState.syncEnabled = enabled
    UserDefaults.standard.set(enabled, forKey: Self.googleSyncEnabledDefaultsKey)
    restartCalendarRefresh()
    await refreshIntegrationDiagnostics()
  }

  func addGitHubIntegrationToken(token: String, displayName: String?) async {
    do {
      let tokens = try await githubIntegrationService.addToken(token, displayName: displayName)
      githubIntegrationState.tokens = tokens
      githubIntegrationState.lastError = nil
      showToast("GitHub is connected")
      await refreshIntegrationDiagnostics()
    } catch {
      githubIntegrationState.lastError = error.localizedDescription
      showError(title: "GitHub could not be connected", message: error.localizedDescription)
      await refreshIntegrationDiagnostics()
    }
  }

  func removeGitHubIntegrationToken(id: String) async {
    do {
      githubIntegrationState.tokens = try await githubIntegrationService.removeToken(id: id)
      showToast("GitHub is disconnected")
      await refreshIntegrationDiagnostics()
    } catch {
      githubIntegrationState.lastError = error.localizedDescription
      showError(title: "GitHub could not be disconnected", message: error.localizedDescription)
      await refreshIntegrationDiagnostics()
    }
  }

  func toggleGitHubIntegrationToken(id: String) async {
    do {
      githubIntegrationState.tokens = try await githubIntegrationService.toggleTokenActive(id: id)
      await refreshIntegrationDiagnostics()
    } catch {
      githubIntegrationState.lastError = error.localizedDescription
      showError(title: "GitHub could not be connected", message: error.localizedDescription)
      await refreshIntegrationDiagnostics()
    }
  }

  func setGitHubIntegrationSyncEnabled(_ enabled: Bool) async {
    githubIntegrationState.syncEnabled = enabled
    UserDefaults.standard.set(enabled, forKey: Self.githubSyncEnabledDefaultsKey)
    await refreshIntegrationDiagnostics()
  }

  /// Each provider runs on its own, so one expired token reports its failure without costing the
  /// others their sync.
  @discardableResult
  func syncIntegrationsNow() async -> [IntegrationSyncOutcome] {
    integrationSyncInProgress = true
    var outcomes: [IntegrationSyncOutcome] = []

    defer {
      integrationSyncInProgress = false
    }

    if let outcome = await syncGoogleCalendar() {
      outcomes.append(outcome)
    }

    if githubIntegrationState.syncEnabled && !githubIntegrationState.tokens.isEmpty {
      do {
        _ = try await sqliteBackendAdapter.bootstrap()
        let ledger = try sqliteBackendAdapter.makeGitHubImportLedger()
        let payload = try await githubIntegrationService.syncGitHubPullRequests(
          existingTasks: tasks,
          existingProjects: projects,
          alreadyImported: try ledger.importedIDs()
        )
        if let project = payload.project {
          try await saveProject(project)
        }
        for task in payload.tasks {
          try await saveTask(task)
        }
        try ledger.record(payload.newlyImportedIDs)
        githubIntegrationState.tokens = (try? await githubIntegrationService.listTokens()) ?? githubIntegrationState.tokens
        githubIntegrationState.lastSyncAt = Date()
        githubIntegrationState.lastError = nil
        outcomes.append(
          IntegrationSyncOutcome(
            provider: .github,
            importedTasks: payload.importedCount,
            detail: "Imported \(payload.importedCount) GitHub PR task(s)"
          )
        )
      } catch {
        githubIntegrationState.lastError = error.localizedDescription
        outcomes.append(
          IntegrationSyncOutcome(
            provider: .github,
            importedTasks: 0,
            detail: "GitHub failed: \(error.localizedDescription)",
            failed: true
          )
        )
      }
    }

    if slackIntegrationState.connected && slackIntegrationState.syncEnabled {
      if let slackOutcome = await syncSlackNow() {
        outcomes.append(slackOutcome)
      } else {
        outcomes.append(
          IntegrationSyncOutcome(
            provider: .slack,
            importedTasks: 0,
            detail: "Slack failed: \(slackIntegrationState.lastError ?? "sync did not finish")",
            failed: true
          )
        )
      }
    }

    if outcomes.isEmpty {
      showToast("Nothing is connected yet")
    } else if outcomes.contains(where: \.failed) {
      showError(
        title: "Some integrations did not sync",
        message: outcomes.map(\.detail).joined(separator: "\n")
      )
    } else {
      showToast(outcomes.map(\.detail).joined(separator: " • "))
    }

    await refreshCoreWorkflowData()
    await refreshIntegrationDiagnostics()
    return outcomes
  }

  // MARK: Slack

  func connectSlackIntegration() async {
    do {
      let session = try await slackIntegrationService.signIn()
      slackIntegrationState.connected = true
      slackIntegrationState.teamName = session.teamName
      slackIntegrationState.userName = session.userName
      slackIntegrationState.expiresAt = session.expiresAt
      slackIntegrationState.syncEnabled = true
      UserDefaults.standard.set(true, forKey: Self.slackSyncEnabledDefaultsKey)
      slackIntegrationState.lastError = nil
      showToast("Connected to \(session.teamName ?? "Slack")")
      restartSlackPolling()
      _ = await syncSlackNow()
      await refreshIntegrationDiagnostics()
    } catch IntegrationServiceError.slackAuthorizationCancelled {
      await refreshIntegrationDiagnostics()
    } catch {
      slackIntegrationState.lastError = error.localizedDescription
      showError(title: "Slack could not be connected", message: error.localizedDescription)
      await refreshIntegrationDiagnostics()
    }
  }

  func disconnectSlackIntegration() async {
    do {
      try await slackIntegrationService.disconnect()
      slackIntegrationState = .disconnected
      slackMessageReader = nil
      slackProposals = []
      restartSlackPolling()
      showToast("Slack is disconnected")
    } catch {
      slackIntegrationState.lastError = error.localizedDescription
      showError(title: "Slack could not be disconnected", message: error.localizedDescription)
    }

    await refreshIntegrationDiagnostics()
  }

  func setSlackIntegrationSyncEnabled(_ enabled: Bool) async {
    slackIntegrationState.syncEnabled = enabled
    UserDefaults.standard.set(enabled, forKey: Self.slackSyncEnabledDefaultsKey)
    restartSlackPolling()
    await refreshIntegrationDiagnostics()
  }

  func setSlackPollIntervalMinutes(_ minutes: Int) {
    slackPollIntervalMinutes = max(1, minutes)
    UserDefaults.standard.set(slackPollIntervalMinutes, forKey: Self.slackPollIntervalDefaultsKey)
    restartSlackPolling()
  }

  /// Polls only while the app is running — a quit Mac app checks nothing, which
  /// is why the Integrations row says so rather than leaving it to be guessed.
  @discardableResult
  func syncGoogleCalendar() async -> IntegrationSyncOutcome? {
    guard googleIntegrationState.connected && googleIntegrationState.syncEnabled else { return nil }
    do {
      let payload = try await googleIntegrationService.syncCalendarTasks(
        existingTasks: tasks,
        existingProjects: projects
      )
      if let project = payload.project {
        try await saveProject(project)
      }
      for task in payload.tasks {
        try await saveTask(task)
      }
      googleIntegrationState.lastSyncAt = Date()
      googleIntegrationState.lastError = nil
      return IntegrationSyncOutcome(
        provider: .google,
        importedTasks: payload.importedCount,
        detail: "Imported \(payload.importedCount) Google calendar task(s)"
      )
    } catch {
      googleIntegrationState.lastError = error.localizedDescription
      return IntegrationSyncOutcome(
        provider: .google,
        importedTasks: 0,
        detail: "Google Calendar failed: \(error.localizedDescription)",
        failed: true
      )
    }
  }

  /// The Mac re-reads the calendar every 15 minutes so a moved meeting re-plans focus without a manual sync.
  func restartCalendarRefresh() {
    calendarRefreshTask?.cancel()
    calendarRefreshTask = nil
    #if os(macOS)
    guard !Self.isRunningUnderXCTest, googleIntegrationState.connected, googleIntegrationState.syncEnabled else { return }
    calendarRefreshTask = Task { [weak self] in
      while !Task.isCancelled {
        if self?.googleIntegrationState.lastSyncAt.map({ Date().timeIntervalSince($0) > 10 * 60 }) ?? true,
           await self?.syncGoogleCalendar()?.failed == false {
          await self?.refreshCoreWorkflowData()
        }
        try? await Task.sleep(nanoseconds: 15 * 60 * 1_000_000_000)
      }
    }
    #endif
  }

  /// About 20 minutes before the stand-up, the Mac pulls GitHub, Slack and the calendar so the draft is current.
  func restartStandupPrep() {
    standupPrepTask?.cancel()
    standupPrepTask = nil
    #if os(macOS)
    guard !Self.isRunningUnderXCTest else { return }
    standupPrepTask = Task { [weak self] in
      var preparedDay: String?
      while !Task.isCancelled {
        if let self, self.nudgePreferences.standupReady {
          let now = Date()
          let today = Calendar.current.startOfDay(for: now)
          let key = RoutineDay.key(for: today)
          if preparedDay != key,
             let start = NudgePlan.standupMeeting(on: today, self.nudgeContext(now: now))?.dueDate,
             start > now, start.timeIntervalSince(now) <= 25 * 60 {
            preparedDay = key
            await self.syncIntegrationsNow()
            if self.slackIntegrationState.connected { _ = await self.syncSlackNow() }
            await self.refreshCoreWorkflowData()
          }
        }
        try? await Task.sleep(nanoseconds: 5 * 60 * 1_000_000_000)
      }
    }
    #endif
  }

  func restartSlackPolling() {
    slackPollTask?.cancel()
    slackPollTask = nil

    guard !Self.isRunningUnderXCTest else { return }
    guard slackIntegrationState.connected, slackIntegrationState.syncEnabled else { return }

    slackPollTask = Task { [weak self] in
      while !Task.isCancelled {
        guard let interval = self?.slackPollIntervalMinutes else { return }
        try? await Task.sleep(nanoseconds: UInt64(max(1, interval)) * 60 * 1_000_000_000)
        guard !Task.isCancelled else { return }
        await self?.syncSlackNow()
      }
    }
  }

  func setSlackRelevanceSettings(_ settings: SlackRelevanceSettings) {
    slackRelevanceSettings = settings
    if let data = try? JSONEncoder().encode(settings) {
      UserDefaults.standard.set(data, forKey: Self.slackRelevanceDefaultsKey)
    }
  }

  func loadSlackProposals() async {
    guard slackIntegrationState.connected else {
      slackProposals = []
      return
    }

    do {
      let repositories = try await requireSlackRepositories()
      slackProposals = try repositories.proposals.fetchPending()
    } catch {
      slackProposals = []
      slackIntegrationState.lastError = error.localizedDescription
    }
    rebuildSuggestions()
  }

  /// Settles a Slack proposal decided from the Suggested list, where the task was already made.
  func markSlackProposal(id: String, status: SlackProposalStatus) async {
    let proposal = slackProposals.first { $0.id == id }
    // One taken back is no longer among the waiting ones.
    guard proposal != nil || status == .pending else { return }
    do {
      let repositories = try await requireSlackRepositories()
      let now = Date()
      try repositories.proposals.updateStatus(id: id, status: status, decidedAt: now)
      if let proposal {
        try repositories.proposals.supersedePending(
          channelID: proposal.source.channelID,
          threadTS: proposal.source.threadTS,
          excluding: id,
          at: now
        )
      }
      slackProposals = try repositories.proposals.fetchPending()
    } catch {
      AppLogger.error("Suggestions: could not settle Slack proposal: \(error.localizedDescription)")
    }
  }

  /// The Mac re-reads GitHub every 15 minutes for review requests and assignments.
  func restartSuggestionPolling() {
    suggestionPollTask?.cancel()
    suggestionPollTask = nil
    #if os(macOS)
    guard !Self.isRunningUnderXCTest, nudgePreferences.suggestedTasks else { return }
    suggestionPollTask = Task { [weak self] in
      while !Task.isCancelled {
        await self?.refreshGitHubSuggestions()
        try? await Task.sleep(nanoseconds: 15 * 60 * 1_000_000_000)
      }
    }
    #endif
  }

  func refreshGitHubSuggestions() async {
    guard githubIntegrationState.syncEnabled, !githubIntegrationState.tokens.isEmpty else { return }
    do {
      githubSuggestions = try await githubIntegrationService.fetchSuggestions()
      rebuildSuggestions()
    } catch {
      AppLogger.error("Suggestions: GitHub fetch failed: \(error.localizedDescription)")
    }
  }

  /// One pass: read what is new, drop what is not aimed at you, ask the model
  /// about the rest, and queue whatever it proposes for review. Nothing here
  /// writes to a task.
  @discardableResult
  func syncSlackNow(now: Date = Date()) async -> IntegrationSyncOutcome? {
    guard slackIntegrationState.connected, slackIntegrationState.syncEnabled else { return nil }

    // Two passes over the same window would queue duplicate proposals, so a caller joins the running one.
    if let running = slackSyncInFlight {
      return await running.value
    }
    let pass = Task { await self.runSlackSync(now: now) }
    slackSyncInFlight = pass
    defer { slackSyncInFlight = nil }
    return await pass.value
  }

  private func runSlackSync(now: Date) async -> IntegrationSyncOutcome? {
    do {
      let session = try await slackIntegrationService.activeSession()
      slackIntegrationState.expiresAt = session.expiresAt

      let repositories = try await requireSlackRepositories()
      let reader = slackReader()
      let previousCursors = try repositories.cursors.fetchAll()

      let batch = try await reader.fetchNewActivity(
        session: session,
        cursors: previousCursors,
        now: now,
        deadline: now.addingTimeInterval(120)
      )
      slackChannelsWatched = batch.cursors.count

      let filtered = SlackRelevanceFilter.filter(
        messages: batch.messages,
        ownUserID: session.userID,
        ownGroupIDs: await reader.ownGroups(session: session, now: now),
        participatedThreads: Set(batch.cursors.flatMap(\.participatedThreadTS)),
        seenKeys: try repositories.seenMessages.seenKeys(),
        settings: slackRelevanceSettings
      )

      try repositories.seenMessages.record(
        filtered.rejected.map { SlackSeenMessage(channelID: $0.channelID, ts: $0.ts, outcome: .filtered) },
        at: now
      )

      AppLogger.info(
        "Slack sync: \(batch.channelsScanned) channel(s), \(batch.messages.count) new message(s), "
          + "\(filtered.signals.count) aimed at you"
      )

      var proposed = 0
      var failedChannels: Set<String> = []

      if !filtered.signals.isEmpty {
        guard let credential = defaultSlackCredential() else {
          throw AIWorkflowError.noCredentialConfigured
        }

        let names = await reader.userNameMap()
        let outcome = try await aiWorkflowService.proposeSlackDecisions(
          signals: filtered.signals,
          credentialID: credential.id,
          openTasks: tasks,
          projects: quickCaptureProjectContext,
          availableTags: quickCaptureAvailableTags,
          names: names,
          ownName: session.userName ?? "the user",
          now: now
        )

        let failedSignals = Set(outcome.failedSignalIDs)
        let decisions = Dictionary(
          outcome.decisions.map { ($0.signalID, $0) },
          uniquingKeysWith: { first, _ in first }
        )
        var seenEntries: [SlackSeenMessage] = []

        for signal in filtered.signals {
          // A failed signal is recorded nowhere, so the retry below re-reads it
          // rather than losing it to a transient provider error.
          if failedSignals.contains(signal.id) {
            failedChannels.insert(signal.anchor.channelID)
            continue
          }

          let proposal = decisions[signal.id].flatMap {
            SlackProposalMapper.proposal(
              from: $0,
              signal: signal,
              workspaceURL: session.teamURL,
              names: names,
              now: now
            )
          }

          if let proposal {
            try repositories.proposals.save(proposal)
            // A thread that keeps moving would otherwise stack up one pending
            // proposal per sync. The newest reflects where the conversation
            // actually got to.
            try repositories.proposals.supersedePending(
              channelID: proposal.source.channelID,
              threadTS: proposal.source.threadTS,
              excluding: proposal.id,
              at: now
            )
            proposed += 1
          }

          seenEntries.append(
            contentsOf: signal.seenCandidates.map {
              SlackSeenMessage(
                channelID: $0.channelID,
                ts: $0.ts,
                outcome: proposal == nil ? .ignored : .proposed
              )
            }
          )
        }

        try repositories.seenMessages.record(seenEntries, at: now)
        slackIntegrationState.lastError = outcome.lastError
      } else {
        slackIntegrationState.lastError = nil
      }

      if !batch.failures.isEmpty {
        let channels = batch.failures.map { "#\($0.channelName): \($0.message)" }.joined(separator: "; ")
        let channelError = "Could not read \(batch.failures.count) channel(s) — \(channels)"
        slackIntegrationState.lastError = [slackIntegrationState.lastError, channelError]
          .compactMap { $0 }
          .joined(separator: " · ")
      }

      // Cursors advance last, and not at all for a channel whose signals failed:
      // the seen table makes a re-read cheap, whereas a skipped window is gone.
      let previousByChannel = Dictionary(
        previousCursors.map { ($0.channelID, $0) },
        uniquingKeysWith: { first, _ in first }
      )
      let cursorsToSave = batch.cursors.map { cursor -> SlackChannelCursor in
        guard failedChannels.contains(cursor.channelID) else { return cursor }
        var held = cursor
        held.lastTS = previousByChannel[cursor.channelID]?.lastTS
        return held
      }
      try repositories.cursors.save(cursorsToSave)

      slackIntegrationState.lastSyncAt = now
      slackLastPass = SlackSyncPass(
        at: now,
        channelsScanned: batch.channelsScanned,
        messagesRead: batch.messages.count,
        signals: filtered.signals.count,
        proposalsCreated: proposed,
        stoppedOnDeadline: batch.reachedDeadline
      )
      AppLogger.info("Slack sync: \(proposed) proposal(s) queued for review")

      await loadSlackProposals()
      announceSlackProposals(newlyProposed: proposed)

      return IntegrationSyncOutcome(
        provider: .slack,
        importedTasks: proposed,
        detail: proposed == 0
          ? "Slack: nothing new to review"
          : "Slack: \(proposed) proposal(s) waiting"
      )
    } catch {
      slackIntegrationState.lastError = error.localizedDescription
      AppLogger.error("Slack sync failed: \(error.localizedDescription)")
      await refreshIntegrationDiagnostics()
      return nil
    }
  }

  func acceptSlackProposal(id: String) async {
    guard let proposal = slackProposals.first(where: { $0.id == id }) else { return }

    do {
      let repositories = try await requireSlackRepositories()
      let now = Date()

      switch proposal.kind {
      case .create:
        try await applySlackCreate(proposal, at: now)
      case .update:
        guard let taskID = proposal.targetTaskID, tasks.contains(where: { $0.id == taskID }) else {
          try repositories.proposals.updateStatus(id: id, status: .superseded, decidedAt: now)
          showToast("That task is gone, so there was nothing to change")
          await loadSlackProposals()
          return
        }
        try await applySlackUpdate(proposal, taskID: taskID, at: now)
      }

      try repositories.proposals.updateStatus(id: id, status: .accepted, decidedAt: now)
      try repositories.proposals.supersedePending(
        channelID: proposal.source.channelID,
        threadTS: proposal.source.threadTS,
        excluding: id,
        at: now
      )

      await refreshCoreWorkflowData()
      await loadSlackProposals()
    } catch {
      showError(title: "Could not apply the Slack proposal", message: error.localizedDescription)
    }
  }

  func dismissSlackProposal(id: String) async {
    guard let proposal = slackProposals.first(where: { $0.id == id }) else { return }

    do {
      let repositories = try await requireSlackRepositories()
      let now = Date()
      try repositories.proposals.updateStatus(id: id, status: .dismissed, decidedAt: now)
      try repositories.proposals.supersedePending(
        channelID: proposal.source.channelID,
        threadTS: proposal.source.threadTS,
        excluding: id,
        at: now
      )
      await loadSlackProposals()
    } catch {
      showError(title: "Could not dismiss the Slack proposal", message: error.localizedDescription)
    }
  }

  func dismissAllSlackProposals() async {
    do {
      let repositories = try await requireSlackRepositories()
      let now = Date()
      for proposal in slackProposals {
        try repositories.proposals.updateStatus(id: proposal.id, status: .dismissed, decidedAt: now)
      }
      await loadSlackProposals()
    } catch {
      showError(title: "Could not clear the Slack proposals", message: error.localizedDescription)
    }
  }

  // MARK: - Capture commands

  /// Runs a `/slack` or `/github` line: fetch the source material, draft the
  /// task, and hold it for confirmation. Nothing is written here.
  @discardableResult
  func submitCaptureCommand(_ command: CaptureCommand, typedText: String, now: Date = Date()) async -> Bool {
    pendingCaptureDraft = nil

    do {
      let sources = try await captureSources(for: command)
      guard !sources.isEmpty else {
        captureCommandProgress = nil
        showToast("Nothing to read from that link")
        return false
      }

      let labels = sources.map(CaptureCommandDrafter.label(for:)).joined(separator: ", ")

      // No credential is not a dead end: the material is already in hand, so
      // assemble what can be assembled and say it was done without a model.
      guard let credential = defaultSlackCredential() else {
        captureCommandProgress = nil
        pendingCaptureDraft = CaptureDraftPreview(
          typedText: typedText,
          kind: command.kind,
          drafts: fallbackDrafts(for: sources, context: command.context, now: now),
          draftedByModel: false
        )
        showToast("Drafted from \(labels) without a model — add an AI key in Settings › AI Provider for more detail")
        return true
      }

      captureCommandProgress = .drafting
      let drafts = try await aiWorkflowService.draftCaptureCommand(
        sources: sources,
        context: command.context,
        credentialID: credential.id,
        openTasks: tasks,
        projects: quickCaptureProjectContext,
        availableTags: quickCaptureAvailableTags,
        now: now
      )
      captureCommandProgress = nil

      guard !drafts.isEmpty else {
        showToast("Could not draft a task from \(labels) — try adding what you want in your own words")
        return false
      }

      pendingCaptureDraft = CaptureDraftPreview(
        typedText: typedText,
        kind: command.kind,
        drafts: drafts,
        draftedByModel: true
      )
      return true
    } catch {
      captureCommandProgress = nil
      showError(title: "The link could not be read", message: error.localizedDescription)
      return false
    }
  }

  /// A command is an explicit instruction about one conversation, so it reads
  /// straight past the relevance filter, the seen table and the channel cursors
  /// the background sync relies on. Routing it through any of those would make
  /// it silently do nothing for a message the sync had already handled.
  private func captureSources(for command: CaptureCommand) async throws -> [CaptureSource] {
    var sources: [CaptureSource] = []

    for reference in command.references {
      switch reference {
      case .slack(let slackReference):
        guard slackIntegrationState.connected else {
          throw CaptureCommandError.slackNotConnected
        }
        let session = try await slackIntegrationService.activeSession()
        slackIntegrationState.expiresAt = session.expiresAt

        captureCommandProgress = .reading("#\(slackReference.channelID)")
        let excerpt = try await slackReader().fetchConversation(
          session: session,
          reference: slackReference
        )
        captureCommandProgress = .reading("#\(excerpt.channelName)")
        sources.append(.slack(excerpt))

      case .github(let githubReference):
        guard !githubIntegrationState.tokens.filter(\.isActive).isEmpty else {
          throw CaptureCommandError.githubNotConnected
        }

        captureCommandProgress = .reading(githubReference.slug)
        let snapshot = try await githubIntegrationService.fetchPullRequest(githubReference)
        sources.append(.github(snapshot))
      }
    }

    return sources
  }

  /// What a command produces with no AI credential configured: the title and
  /// the links, a date only if the user's own words carried one, and the origin
  /// tag so a later paste still recognises it.
  private func fallbackDrafts(for sources: [CaptureSource], context: String, now: Date) -> [CaptureDraft] {
    let parsedContext = QuickCaptureDateParser.parse(context)
    let links = sources.compactMap(CaptureCommandDrafter.link(for:))
    let labels = sources.map(CaptureCommandDrafter.label(for:))

    let title: String
    if let first = sources.first, case .github(let snapshot) = first, sources.count == 1 {
      title = snapshot.title
    } else if !parsedContext.title.isEmpty {
      title = parsedContext.title
    } else {
      title = "Follow up on \(labels.joined(separator: ", "))"
    }

    let description = ([context.trimmingCharacters(in: .whitespacesAndNewlines)] + links)
      .filter { !$0.isEmpty }
      .joined(separator: "\n\n")

    let draft = CaptureDraft(
      kind: .create,
      payload: SlackProposalPayload(
        title: title,
        description: description.isEmpty ? nil : description,
        dueDate: parsedContext.dueDate
      ),
      confidence: 0,
      reason: "Assembled without a model — no AI credential is configured.",
      sourceLabel: labels.joined(separator: ", ")
    )

    return CaptureCommandDrafter.redirectingDuplicates(
      [
        CaptureCommandDrafter.tagged(
          draft,
          sources: sources,
          coveringKeys: sources.indices.map(CaptureCommandDrafter.key(for:))
        )
      ],
      sources: sources,
      tasks: tasks
    )
  }

  /// Writes every draft in the held preview. One Save, because the user issued
  /// one command.
  @discardableResult
  func savePendingCaptureDraft(now: Date = Date()) async -> Bool {
    guard let preview = pendingCaptureDraft, !preview.drafts.isEmpty else { return false }

    var created = 0
    var updated = 0

    do {
      for draft in preview.drafts {
        let attribution = captureAttribution(for: draft, at: now)

        switch draft.resolvedKind {
        case .create:
          try await applyDraftCreate(draft.resolvedPayload, attribution: attribution, at: now)
          created += 1
        case .update:
          // The task can have been deleted between the draft and the Save.
          guard let taskID = draft.targetTaskID, tasks.contains(where: { $0.id == taskID }) else {
            var orphaned = draft
            orphaned.chosenKind = .create
            try await applyDraftCreate(orphaned.resolvedPayload, attribution: attribution, at: now)
            created += 1
            continue
          }
          try await applyDraftUpdate(draft.payload, taskID: taskID, attribution: attribution, at: now)
          updated += 1
        }
      }

      pendingCaptureDraft = nil
      showToast(captureSaveSummary(created: created, updated: updated))
      await refreshCoreWorkflowData()
      return true
    } catch {
      showError(title: "The task could not be added", message: error.localizedDescription)
      return false
    }
  }

  /// The user's answer to a match they disagree with: the same drafted work,
  /// written as a new task instead of over the one it was aimed at.
  func chooseCaptureDraftKind(_ kind: CaptureDraftKind, forDraftID id: String) {
    guard let index = pendingCaptureDraft?.drafts.firstIndex(where: { $0.id == id }) else { return }
    pendingCaptureDraft?.drafts[index].chosenKind = kind
  }

  func discardPendingCaptureDraft() {
    pendingCaptureDraft = nil
  }

  private func captureSaveSummary(created: Int, updated: Int) -> String {
    switch (created, updated) {
    case (0, 0):
      return "Nothing to save"
    case (let created, 0):
      return "Created \(created) task\(created == 1 ? "" : "s")"
    case (0, let updated):
      return "Updated \(updated) task\(updated == 1 ? "" : "s")"
    default:
      return "Created \(created), updated \(updated)"
    }
  }

  private func captureAttribution(for draft: CaptureDraft, at now: Date) -> TaskActivityEntry {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "d MMM yyyy"

    return TaskActivityEntry(
      id: UUID().uuidString,
      kind: .event,
      text: "Drafted from \(draft.sourceLabel), \(formatter.string(from: now))",
      createdAt: now
    )
  }

  private func applySlackCreate(_ proposal: SlackProposal, at now: Date) async throws {
    try await applyDraftCreate(
      proposal.payload,
      attribution: slackAttribution(for: proposal, at: now),
      at: now
    )
  }

  private func applySlackUpdate(_ proposal: SlackProposal, taskID: String, at now: Date) async throws {
    try await applyDraftUpdate(
      proposal.payload,
      taskID: taskID,
      attribution: slackAttribution(for: proposal, at: now),
      at: now
    )
  }

  /// Writes a drafted task, whoever drafted it. The attribution line is the
  /// only thing that differs between a Slack proposal and a capture command.
  func applyDraftCreate(
    _ payload: SlackProposalPayload,
    attribution: TaskActivityEntry,
    at now: Date
  ) async throws {
    let completed = payload.statusChange == .completed

    let task = TaskEntity(
      id: UUID().uuidString,
      title: payload.title ?? "Untitled",
      description: payload.description,
      completed: completed,
      completedAt: completed ? now : nil,
      priority: payload.priority ?? .medium,
      dueDate: payload.dueDate,
      projectId: validQuickCaptureProjectID(payload.projectId),
      tags: payload.tags,
      createdAt: now,
      updatedAt: now,
      subtasks: payload.subtasks.enumerated().map { offset, title in
        TaskSubtask(id: UUID().uuidString, title: title, completed: false, order: offset)
      },
      recurring: nil,
      userId: nil,
      activity: [attribution]
    )

    try await saveTask(task)
  }

  /// Writes only the fields the draft actually changes. `saveTask` diffs the
  /// result and logs what moved, so this adds just the line saying where it
  /// came from.
  func applyDraftUpdate(
    _ payload: SlackProposalPayload,
    taskID: String,
    attribution: TaskActivityEntry,
    at now: Date
  ) async throws {
    guard var task = tasks.first(where: { $0.id == taskID }) else { return }

    if let title = payload.title { task.title = title }
    if let description = payload.description { task.description = description }
    if let priority = payload.priority { task.priority = priority }
    if let dueDate = payload.dueDate { task.dueDate = dueDate }
    if let projectID = validQuickCaptureProjectID(payload.projectId) { task.projectId = projectID }

    if !payload.tags.isEmpty {
      var tags = task.tags
      for tag in payload.tags where !tags.contains(tag) {
        tags.append(tag)
      }
      task.tags = tags
    }

    if !payload.subtasks.isEmpty {
      let start = task.subtasks.count
      task.subtasks.append(
        contentsOf: payload.subtasks.enumerated().map { offset, title in
          TaskSubtask(id: UUID().uuidString, title: title, completed: false, order: start + offset)
        }
      )
    }

    let wasCompleted = task.completed
    switch payload.statusChange {
    case .completed:
      task.completed = true
      task.completedAt = now
    case .reopened:
      task.completed = false
      task.completedAt = nil
    case .none:
      break
    }

    task.updatedAt = now
    task.activity.append(attribution)
    try await saveTask(task)

    if task.completed, !wasCompleted, let successor = RecurrenceEngine.successor(for: task) {
      try await saveTask(successor)
    }
  }

  private func slackAttribution(for proposal: SlackProposal, at now: Date) -> TaskActivityEntry {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "d MMM yyyy"

    return TaskActivityEntry(
      id: UUID().uuidString,
      kind: .event,
      text: "From Slack · \(proposal.source.author) in #\(proposal.source.channelName), \(formatter.string(from: proposal.source.sentAt))",
      createdAt: now
    )
  }

  /// One notification for the batch, replacing the previous one. Firing per
  /// proposal would turn a quiet feature into a noisy one.
  private func announceSlackProposals(newlyProposed: Int) {
    guard notificationsEnabled, newlyProposed > 0 else { return }

    let total = slackProposals.count
    let title = total == 1 ? "1 Slack item needs a decision" : "\(total) Slack items need a decision"
    let body = newlyProposed == total ? nil : "\(newlyProposed) new since the last check"

    Task { [notificationCenter] in
      await notificationCenter.postNow(id: "slack-proposals", title: title, body: body)
    }
  }

  private func defaultSlackCredential() -> AICredentialEntity? {
    Self.preferredCredential(in: aiCredentials, activeProvider: aiSettings.activeProvider)
  }

  /// Slack sync and capture commands pick a key the way the stand-up does: the active provider
  /// first, then priority.
  nonisolated static func preferredCredential(
    in credentials: [AICredentialEntity],
    activeProvider: AICredentialProvider?
  ) -> AICredentialEntity? {
    credentials
      .filter(\.enabled)
      .sorted { lhs, rhs in
        if let activeProvider, (lhs.provider == activeProvider) != (rhs.provider == activeProvider) {
          return lhs.provider == activeProvider
        }
        return lhs.priority == rhs.priority ? lhs.createdAt < rhs.createdAt : lhs.priority < rhs.priority
      }
      .first
  }

  private func slackReader() -> SlackMessageReader {
    if let slackMessageReader {
      return slackMessageReader
    }

    let reader = SlackMessageReader(client: slackIntegrationService.client)
    slackMessageReader = reader
    return reader
  }

  private func requireSlackRepositories() async throws -> GRDBSlackRepositorySet {
    if let slackRepositories {
      return slackRepositories
    }

    _ = try await requireSQLiteCoreRepositories()
    let repositories = try sqliteBackendAdapter.makeSlackRepositories()
    slackRepositories = repositories
    return repositories
  }

  func refreshIntegrationDiagnostics() async {
    var lines: [String] = []
    lines.append("Google configured: \(googleCalendarConfigured ? "yes" : "no")")
    lines.append("Google connected: \(googleIntegrationState.connected ? "yes" : "no")")
    lines.append("Google sync enabled: \(googleIntegrationState.syncEnabled ? "yes" : "no")")
    if let userEmail = googleIntegrationState.userEmail {
      lines.append("Google account: \(userEmail)")
    }
    if let lastSyncAt = googleIntegrationState.lastSyncAt {
      lines.append("Google last sync: \(Self.backendDiagnosticsDateFormatter.string(from: lastSyncAt))")
    }
    if let error = googleIntegrationState.lastError {
      lines.append("Google error: \(error)")
    }

    lines.append("Slack configured: \(slackConfigured ? "yes" : "no")")
    lines.append("Slack connected: \(slackIntegrationState.connected ? "yes" : "no")")
    lines.append("Slack sync enabled: \(slackIntegrationState.syncEnabled ? "yes" : "no")")
    if let teamName = slackIntegrationState.teamName {
      lines.append("Slack workspace: \(teamName)")
    }
    if let expiresAt = slackIntegrationState.expiresAt {
      lines.append("Slack token expires: \(expiresAt)")
    }
    if let lastSyncAt = slackIntegrationState.lastSyncAt {
      lines.append("Slack last sync: \(lastSyncAt)")
    }
    lines.append("Slack channels watched: \(slackChannelsWatched)")
    if let pass = slackLastPass {
      lines.append("Slack last pass: \(Self.backendDiagnosticsDateFormatter.string(from: pass.at))")
      lines.append("Slack messages read: \(pass.messagesRead) across \(pass.channelsScanned) channel(s)")
      lines.append("Slack aimed at you: \(pass.signals)")
      lines.append("Slack proposals created: \(pass.proposalsCreated)")
      if pass.stoppedOnDeadline {
        lines.append("Slack pass hit its time budget — more will arrive next sync")
      }
    } else {
      lines.append("Slack last pass: never")
    }
    lines.append("Slack pending proposals: \(slackProposals.count)")
    if let error = slackIntegrationState.lastError {
      lines.append("Slack last error: \(error)")
    }
    lines.append("GitHub tokens: \(githubIntegrationState.tokens.count)")
    lines.append("GitHub sync enabled: \(githubIntegrationState.syncEnabled ? "yes" : "no")")
    if let lastSyncAt = githubIntegrationState.lastSyncAt {
      lines.append("GitHub last sync: \(Self.backendDiagnosticsDateFormatter.string(from: lastSyncAt))")
    }
    if let error = githubIntegrationState.lastError {
      lines.append("GitHub error: \(error)")
    }

    integrationDiagnosticsLines = lines
  }

  func bootstrapAIWorkflows() async {
    aiModelCatalog = await aiWorkflowService.modelCatalog()
    await refreshAIWorkflows()
  }

  func refreshAIWorkflows() async {
    do {
      try await aiWorkflowService.syncCredentialsWithKeychain()
    } catch {
      AppLogger.error("AI key sync failed: \(error.localizedDescription)")
    }
    do {
      let snapshot = try await aiWorkflowService.fetchSnapshot(limit: 200)
      aiCredentials = snapshot.credentials
      aiSettings = snapshot.settings
      aiUsageEntries = snapshot.usage
      aiModelRates = snapshot.modelRates
      standups = snapshot.standups

      if aiCredentials.contains(where: { $0.enabled }) {
        aiStatusMessage = "AI is ready."
      } else {
        aiStatusMessage = "AI features require a configured provider key."
      }
    } catch {
      aiStatusMessage = "Failed to load AI state: \(error.localizedDescription)"
    }
  }

  func validateAICredentialKey(
    provider: AICredentialProvider,
    apiKey: String,
    baseURL: String? = nil
  ) async throws -> [String] {
    let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    return try await aiWorkflowService.validateAPIKey(
      provider: provider,
      apiKey: trimmed,
      baseURL: baseURL
    )
  }

  func addAICredential(
    provider: AICredentialProvider,
    name: String,
    apiKey: String,
    modelPreference: String?,
    availableModels: [String]? = nil,
    baseURL: String? = nil
  ) async {
    let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedKey.isEmpty else {
      showToast("Paste the key first")
      return
    }

    let trimmedBaseURL = baseURL?.trimmingCharacters(in: .whitespacesAndNewlines)
    if provider == .custom, trimmedBaseURL?.isEmpty ?? true {
      showToast("It needs an address first")
      return
    }

    // Saving without pressing Verify would otherwise store no model list, leaving the credential on
    // the compiled-in catalog. A failure here is not fatal — the key still saves.
    var resolvedModels = availableModels
    if resolvedModels?.isEmpty ?? true {
      resolvedModels = try? await aiWorkflowService.validateAPIKey(
        provider: provider,
        apiKey: trimmedKey,
        baseURL: trimmedBaseURL
      )
    }

    do {
      _ = try await aiWorkflowService.addCredential(
        provider: provider,
        name: name,
        apiKey: trimmedKey,
        modelPreference: modelPreference,
        availableModels: resolvedModels,
        baseURL: trimmedBaseURL
      )
      showToast("The key is added")
      await refreshAIWorkflows()
    } catch {
      showError(title: "The key could not be added", message: error.localizedDescription)
      await refreshAIWorkflows()
    }
  }

  /// Asks the provider for the key's current models. A quiet refresh only speaks up when it finds
  /// new models or the chosen one is gone.
  func refreshAICredentialModels(id: String, quiet: Bool = false) async {
    guard !aiModelRefreshesInFlight.contains(id) else { return }
    aiModelRefreshesInFlight.insert(id)
    defer { aiModelRefreshesInFlight.remove(id) }
    let name = aiCredentials.first { $0.id == id }?.name ?? "This key"
    do {
      let refresh = try await aiWorkflowService.refreshCredentialModels(id: id)
      await refreshAIWorkflows()
      if let message = Self.modelRefreshMessage(refresh, name: name, quiet: quiet) {
        showToast(message)
      }
    } catch {
      let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
      AppLogger.error("Refreshing models for \(name) failed: \(message)")
      if !quiet {
        showToast("Couldn't refresh \(name): \(message)")
      }
    }
  }

  /// Refreshes, quietly, every enabled key whose list is a week old or was never fetched.
  func refreshStaleAICredentialModels(now: Date = Date(), maxAge: TimeInterval = 7 * 86_400) async {
    let stale = aiCredentials.filter {
      $0.enabled && AICredentialModelList(metadataJSON: $0.metadataJSON).isStale(now: now, maxAge: maxAge)
    }
    for credential in stale {
      await refreshAICredentialModels(id: credential.id, quiet: true)
    }
  }

  nonisolated static func modelRefreshMessage(_ refresh: AICredentialModelRefresh, name: String, quiet: Bool) -> String? {
    if let retired = refresh.retiredSelection {
      return "\(retired) is no longer offered for \(name). Pick another model."
    }
    if !refresh.added.isEmpty {
      let shown = refresh.added.prefix(3).joined(separator: ", ")
      let more = refresh.added.count > 3 ? " and \(refresh.added.count - 3) more" : ""
      let noun = refresh.added.count == 1 ? "model" : "models"
      return "\(refresh.added.count) new \(noun) for \(name): \(shown)\(more)"
    }
    guard !quiet else { return nil }
    let count = "\(refresh.models.count) \(refresh.models.count == 1 ? "model" : "models")"
    return refresh.isFirstList ? "Loaded \(count) for \(name)" : "\(name) is up to date · \(count)"
  }

  func updateAICredentialEnabled(id: String, enabled: Bool) async {
    do {
      _ = try await aiWorkflowService.updateCredential(id: id, enabled: enabled)
      if !enabled { forgetVoiceTranscriptionSource(ifKey: id) }
      await refreshAIWorkflows()
    } catch {
      showError(title: "The key could not be changed", message: error.localizedDescription)
    }
  }

  func updateAICredentialModel(id: String, modelPreference: String?) async {
    do {
      _ = try await aiWorkflowService.updateCredential(id: id, modelPreference: modelPreference)
      await refreshAIWorkflows()
    } catch {
      showError(title: "The model could not be changed", message: error.localizedDescription)
    }
  }

  func deleteAICredential(id: String) async {
    do {
      try await aiWorkflowService.deleteCredential(id: id)
      forgetVoiceTranscriptionSource(ifKey: id)
      showToast("The key is removed")
      await refreshAIWorkflows()
    } catch {
      showError(title: "The key could not be removed", message: error.localizedDescription)
    }
  }

  func saveAIModelRate(
    provider: AIUsageProvider,
    model: String,
    inputUSDPerMillion: Double,
    outputUSDPerMillion: Double
  ) async {
    let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedModel.isEmpty else {
      showToast("Model name is required")
      return
    }

    do {
      let rate = AIModelRateEntity(
        provider: provider,
        model: trimmedModel,
        inputUSDPerMillion: max(0, inputUSDPerMillion),
        outputUSDPerMillion: max(0, outputUSDPerMillion),
        source: .user
      )
      try await aiWorkflowService.saveModelRate(rate)
      showToast("Model rate saved")
      await refreshAIWorkflows()
    } catch {
      showError(title: "Failed to save model rate", message: error.localizedDescription)
      await refreshAIWorkflows()
    }
  }

  func deleteAIModelRate(provider: AIUsageProvider, model: String) async {
    do {
      try await aiWorkflowService.deleteModelRate(provider: provider, model: model)
      showToast("Model rate removed")
      await refreshAIWorkflows()
    } catch {
      showError(title: "Failed to remove model rate", message: error.localizedDescription)
      await refreshAIWorkflows()
    }
  }

  func resetAIModelRatesToDefaults() async {
    do {
      try await aiWorkflowService.resetModelRatesToDefaults()
      showToast("Default model rates restored")
      await refreshAIWorkflows()
    } catch {
      showError(title: "Failed to reset model rates", message: error.localizedDescription)
      await refreshAIWorkflows()
    }
  }

  func refreshMissingAIModelRatesFromLiteLLM() async {
    do {
      let count = try await aiWorkflowService.refreshMissingModelRatesFromLiteLLM()
      showToast(count == 1 ? "Fetched 1 model rate" : "Fetched \(count) model rates")
      await refreshAIWorkflows()
    } catch {
      showError(title: "Failed to refresh LiteLLM pricing", message: error.localizedDescription)
      await refreshAIWorkflows()
    }
  }

  func setAIActiveProvider(_ provider: AICredentialProvider?) async {
    var updated = aiSettings
    updated.activeProvider = provider

    do {
      try await aiWorkflowService.saveSettings(updated)
      await refreshAIWorkflows()
    } catch {
      showError(title: "The AI settings could not be saved", message: error.localizedDescription)
    }
  }

  // MARK: - Stand-up

  /// The last stand-up is both the window anchor and the source of carry-over,
  /// so a stale copy would silently replay yesterday. Read it fresh rather than
  /// trusting whatever the last refresh left in `standups`.
  private func latestStandup() async -> StandupEntity? {
    do {
      return try await aiWorkflowService.fetchLatestStandup()
    } catch {
      AppLogger.error("Standup: failed to read the last stand-up: \(error.localizedDescription)")
      return standups.max { $0.generatedAt < $1.generatedAt }
    }
  }

  /// What Home's strip reports before anything is opened.
  func standupPendingCount(now: Date = Date()) async -> Int {
    let recall = await latestStandup()?.recall
    return StandupPlanner.build(tasks: tasks, recall: recall, now: now).reportableCount
  }

  func buildStandupBoard(now: Date = Date()) async {
    let previous = await latestStandup()
    standupScript = nil
    standupScriptInstruction = nil
    standupBoardEdited = false
    standupBoard = StandupPlanner.build(tasks: tasks, recall: previous?.recall, now: now, saidOn: nextStandup(now: now))
  }

  func moveStandupCard(id: String, to column: StandupColumn) {
    guard var board = standupBoard, let index = board.cards.firstIndex(where: { $0.id == id }) else { return }
    guard board.cards[index].column != column else { return }

    let previousID = board.cards[index].id
    var card = board.cards[index]
    card.column = column
    // The id carries the column, so a moved card has to be re-keyed or a second
    // move of the same task collides with where it used to be.
    if let taskID = card.taskID {
      card.id = StandupCard.cardID(taskID: taskID, column: column)
    }

    // Both keys go: the row being moved, and any card already sitting in the
    // destination for this task. A task may hold two columns, never two cards
    // in one.
    board.cards.removeAll { $0.id == previousID || $0.id == card.id }
    board.cards.insert(card, at: min(index, board.cards.count))
    standupBoard = board
    standupBoardEdited = true
  }

  func addStandupCard(title: String, to column: StandupColumn) {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, var board = standupBoard else { return }

    board.cards.append(
      StandupCard(
        id: "manual:\(UUID().uuidString)",
        taskID: nil,
        column: column,
        title: trimmed,
        fact: "Not tracked in Serenity",
        source: .manual
      )
    )
    standupBoard = board
    standupBoardEdited = true
  }

  func removeStandupCard(id: String) {
    guard var board = standupBoard else { return }
    board.cards.removeAll { $0.id == id }
    standupBoard = board
    standupBoardEdited = true
  }

  func setStandupLength(_ length: StandupLength) async {
    var updated = aiSettings
    updated.standupLength = length

    do {
      try await aiWorkflowService.saveSettings(updated)
      aiSettings = updated
    } catch {
      showError(title: "The length could not be saved", message: error.localizedDescription)
    }
  }

  func setStandupFormat(_ instruction: String) async {
    var updated = aiSettings
    updated.standupFormat = instruction.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty

    do {
      try await aiWorkflowService.saveSettings(updated)
      aiSettings = updated
      showToast("Your format is kept")
    } catch {
      showError(title: "The format could not be saved", message: error.localizedDescription)
    }
  }

  /// `instructionOverride` is the just-for-today escape: the morning someone
  /// asks for it differently, without rewriting the standing rule.
  func writeStandup(instructionOverride: String? = nil, now: Date = Date()) async {
    guard let board = standupBoard else { return }

    standupIsWriting = true
    defer { standupIsWriting = false }

    let instruction = instructionOverride?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
      ?? aiSettings.resolvedStandupFormat
    do {
      let draft = try await aiWorkflowService.writeStandup(
        board: board,
        instruction: instruction,
        length: aiSettings.resolvedStandupLength,
        now: now
      )
      standupScript = draft.script
      standupScriptInstruction = instruction
      standupWrittenByModel = draft.writtenByModel
      pendingStandupDraft = draft
    } catch {
      showError(title: "The stand-up could not be written", message: error.localizedDescription)
    }
  }

  /// Asking for a change instead of typing one. The model gets the confirmed
  /// facts back alongside the script it wrote, so a revision cannot wander off
  /// the board; `remember` promotes today's ask to the standing instruction.
  func reviseStandup(ask: String, remember: Bool = false, now: Date = Date()) async {
    let trimmed = ask.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, let board = standupBoard, let script = standupScript else { return }

    standupIsRevising = true
    defer { standupIsRevising = false }

    do {
      let draft = try await aiWorkflowService.reviseStandup(
        board: board,
        script: script,
        ask: trimmed,
        instruction: standupScriptInstruction ?? aiSettings.resolvedStandupFormat,
        length: aiSettings.resolvedStandupLength,
        now: now
      )
      standupScript = draft.script
      standupWrittenByModel = draft.writtenByModel
      pendingStandupDraft = merge(draft, onto: pendingStandupDraft)

      if remember {
        await rememberStandupAsk(trimmed)
      }
    } catch {
      showError(title: "The stand-up could not be changed", message: error.localizedDescription)
    }
  }

  /// The saved stand-up should report what it cost altogether, not what its
  /// last pass cost.
  private func merge(_ draft: StandupDraft, onto previous: StandupDraft?) -> StandupDraft {
    guard let previous else { return draft }
    var merged = draft
    merged.promptTokens += previous.promptTokens
    merged.completionTokens += previous.completionTokens
    return merged
  }

  private func rememberStandupAsk(_ ask: String) async {
    let existing = aiSettings.resolvedStandupFormat
    guard !existing.localizedCaseInsensitiveContains(ask) else { return }
    await setStandupFormat("\(existing)\n\(ask)")
  }

  /// Makes these words the stand-up, until its list or its shape changes.
  func keepStandupWords(_ script: StandupScript) {
    standupScript = script
    standupScriptInstruction = standupScriptInstruction ?? aiSettings.resolvedStandupFormat
    pendingStandupDraft = merge(StandupDraft(script: script, writtenByModel: standupWrittenByModel, provider: pendingStandupDraft?.provider ?? .local, promptTokens: 0, completionTokens: 0), onto: pendingStandupDraft)
  }

  /// Changes the list or its shape and puts the words together again. Words written or kept before can be had back.
  func rewriteStandup(_ change: () -> Void, undo: (@MainActor () async -> Void)? = nil) {
    let was = (standupBoard, standupBoardEdited, standupScript, standupScriptInstruction, standupWrittenByModel, pendingStandupDraft)
    change()
    guard was.2 != nil else { return }
    (standupScript, standupScriptInstruction, standupWrittenByModel, pendingStandupDraft) = (nil, nil, false, nil)
    offerUndo("Written again from your list") { [weak self] in
      guard let self else { return }
      (standupBoard, standupBoardEdited, standupScript, standupScriptInstruction, standupWrittenByModel, pendingStandupDraft) = was
      await undo?()
    }
  }

  func updateStandupScript(spoken: String) {
    guard var script = standupScript else { return }
    script.spoken = spoken
    standupScript = script
  }

  @discardableResult
  func saveStandup(now: Date = Date()) async -> Bool {
    guard let board = standupBoard, let script = standupScript, let draft = pendingStandupDraft else {
      return false
    }

    let standup = StandupEntity(
      id: UUID().uuidString,
      generatedAt: now,
      windowStart: board.window.start,
      windowEnd: board.window.end,
      spoken: script.spoken,
      paste: script.paste,
      folded: script.folded,
      items: board.cards.map {
        StandupItem(
          id: $0.id,
          taskID: $0.taskID,
          column: $0.column,
          title: $0.title,
          fact: $0.fact,
          source: $0.source
        )
      },
      formatInstruction: standupScriptInstruction ?? aiSettings.resolvedStandupFormat,
      length: aiSettings.resolvedStandupLength,
      writtenByModel: draft.writtenByModel,
      provider: draft.provider,
      promptTokens: draft.promptTokens,
      completionTokens: draft.completionTokens,
      totalTokens: draft.totalTokens,
      createdAt: now,
      updatedAt: now
    )

    do {
      try await aiWorkflowService.saveStandup(standup)

      if standupSaveToJournal {
        await createJournalEntry(
          title: "Stand-up",
          content: script.paste,
          mood: nil,
          tags: ["standup"]
        )
      }

      triggerICloudSync()
      discardStandup()
      await refreshAIWorkflows()
      // Rebuild rather than leaving the board nil: the window now anchors to
      // the stand-up just saved, and the screen should say that plainly
      // instead of sitting on the "gathering" message forever.
      await buildStandupBoard(now: now)
      showToast(standupSaveToJournal ? "Stand-up saved to your journal" : "Stand-up saved")
      return true
    } catch {
      showError(title: "The stand-up could not be saved", message: error.localizedDescription)
      return false
    }
  }

  func deleteStandup(id: String) async {
    do {
      try await aiWorkflowService.deleteStandup(id: id)
      triggerICloudSync()
      await refreshAIWorkflows()
    } catch {
      showError(title: "The stand-up could not be deleted", message: error.localizedDescription)
    }
  }

  func deleteStandupWithUndo(_ standup: StandupEntity) async {
    await deleteStandup(id: standup.id)
    guard !standups.contains(where: { $0.id == standup.id }) else { return }
    offerUndo("Deleted that stand-up") { [weak self] in
      guard let self else { return }
      var old = standup
      old.updatedAt = Date()
      try? await aiWorkflowService.saveStandup(old)
      triggerICloudSync()
      await refreshAIWorkflows()
    }
  }

  func discardStandup() {
    standupBoard = nil
    standupBoardEdited = false
    standupScript = nil
    standupScriptInstruction = nil
    standupWrittenByModel = false
    pendingStandupDraft = nil
  }

  @discardableResult
  /// The one path every capture box takes — the main window and the menu bar alike: a `/slack` or
  /// `/github` command, the AI when a key is chosen, `journal:`, or a plain task. Returns whether the
  /// text was used up, so the box clears only then; a failed save keeps what was typed.
  func submitCapture(_ text: String, credentialID: String?) async -> Bool {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return false }

    do {
      if let command = try CaptureCommandParser.parse(text) {
        discardPendingAIQuickCapturePreview()
        return await submitCaptureCommand(command, typedText: text)
      }
    } catch {
      showError(title: "That command could not run", message: error.localizedDescription)
      return false
    }

    if let credentialID {
      return await submitAIQuickCapture(input: text, credentialID: credentialID)
    }

    discardPendingAIQuickCapturePreview()

    let saved: Bool
    if text.lowercased().hasPrefix("journal:") {
      let content = text.replacingOccurrences(of: "journal:", with: "", options: [.caseInsensitive])
        .trimmingCharacters(in: .whitespacesAndNewlines)
      saved = await createJournalEntry(
        title: "",
        content: content.isEmpty ? text : content,
        mood: nil,
        tags: []
      )
    } else {
      let parsed = QuickCaptureDateParser.parse(text)
      saved = await createTask(
        title: parsed.title,
        priority: .medium,
        dueDate: parsed.dueDate,
        tags: [],
        subtaskTitles: []
      )
    }
    await refreshCoreWorkflowData()
    return saved
  }

  /// The key a capture box uses when nobody picked one: the first enabled, by priority.
  var defaultQuickCaptureCredentialID: String? {
    aiCredentials
      .filter(\.enabled)
      .sorted { $0.priority == $1.priority ? $0.createdAt < $1.createdAt : $0.priority < $1.priority }
      .first?
      .id
  }

  func submitAIQuickCapture(input: String, credentialID: String) async -> Bool {
    let trimmedInput = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedInput.isEmpty else {
      showToast("Write something first")
      return false
    }

    do {
      let classification = try await aiWorkflowService.classifyQuickCapture(
        input: trimmedInput,
        credentialID: credentialID,
        projects: quickCaptureProjectContext,
        availableTags: quickCaptureAvailableTags,
        now: Date()
      )

      if classification.confidence < Self.aiQuickCapturePreviewThreshold {
        pendingAIQuickCapturePreview = AIQuickCapturePreview(
          originalInput: trimmedInput,
          classification: classification
        )
        showToast("Look at it before it is added")
        await refreshAIWorkflows()
        return false
      }

      let saved = try await saveAIQuickCaptureClassification(classification)
      await refreshAIWorkflows()
      return saved
    } catch {
      aiStatusMessage = error.localizedDescription
      showError(title: "AI quick capture failed", message: error.localizedDescription)
      await refreshAIWorkflows()
      return false
    }
  }

  @discardableResult
  func savePendingAIQuickCapturePreview() async -> Bool {
    guard let preview = pendingAIQuickCapturePreview else { return false }

    do {
      let saved = try await saveAIQuickCaptureClassification(preview.classification)
      if saved {
        pendingAIQuickCapturePreview = nil
      }
      await refreshAIWorkflows()
      return saved
    } catch {
      showError(title: "What was found could not be added", message: error.localizedDescription)
      await refreshAIWorkflows()
      return false
    }
  }

  func discardPendingAIQuickCapturePreview() {
    pendingAIQuickCapturePreview = nil
  }

  private func saveAIQuickCaptureClassification(_ classification: AIQuickCaptureClassification) async throws -> Bool {
    switch classification.kind {
    case .tasks:
      let validTasks = classification.tasks.filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
      guard !validTasks.isEmpty else {
        showToast("There was no task in it")
        return false
      }

      let projectLookup = try await ensureQuickCaptureProjects(for: classification.newProjects)

      for draft in validTasks {
        let now = Date()
        let trimmedDescription = draft.description?.trimmingCharacters(in: .whitespacesAndNewlines)
        let task = TaskEntity(
          id: UUID().uuidString,
          title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
          description: trimmedDescription?.isEmpty == true ? nil : trimmedDescription,
          completed: false,
          completedAt: nil,
          priority: draft.priority,
          dueDate: draft.dueDate,
          projectId: resolvedQuickCaptureProjectID(for: draft, projectLookup: projectLookup),
          tags: normalizedQuickCaptureValues(draft.tags),
          createdAt: now,
          updatedAt: now,
          subtasks: normalizedQuickCaptureValues(draft.subtasks).enumerated().map { offset, title in
            TaskSubtask(id: UUID().uuidString, title: title, completed: false, order: offset)
          },
          recurring: nil,
          userId: nil
        )
        try await createTask(task)
      }

      showToast("Created \(validTasks.count) task\(validTasks.count == 1 ? "" : "s")")
      await refreshCoreWorkflowData()
      return true

    case .journal:
      guard let draft = classification.journal else {
        showToast("There was nothing for the journal in it")
        return false
      }

      let content = draft.content.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !content.isEmpty else {
        showToast("There was nothing for the journal in it")
        return false
      }

      let title = draft.title?.trimmingCharacters(in: .whitespacesAndNewlines)
      let now = Date()
      let entry = JournalEntryEntity(
        id: UUID().uuidString,
        title: title?.isEmpty == true ? nil : title,
        content: content,
        date: now,
        tags: normalizedQuickCaptureValues(draft.tags),
        createdAt: now,
        updatedAt: now,
        pinned: false,
        mood: draft.mood,
        attachments: [],
        userId: nil
      )
      try await createJournalEntry(entry)
      showToast("Saved in your journal")
      await refreshCoreWorkflowData()
      return true
    }
  }

  private var quickCaptureProjectContext: [AIQuickCaptureProjectContext] {
    projects.map { project in
      AIQuickCaptureProjectContext(
        id: project.id,
        name: project.name,
        description: project.description,
        archived: project.archived
      )
    }
  }

  private var quickCaptureAvailableTags: [String] {
    Self.promptTags(from: tasks.flatMap(\.tags) + journalEntries.flatMap(\.tags))
  }

  /// The tags a prompt offers the model. Link tags tie a task to its Slack thread or pull request;
  /// offered back, the model copies them onto unrelated work. The rest are capped at the most used.
  nonisolated static func promptTags(from tags: [String], limit: Int = 50) -> [String] {
    let linkPrefixes = ["slack-thread-", "github-pr-"]
    var counts: [String: Int] = [:]
    var spelling: [String: String] = [:]
    for tag in tags {
      let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
      let key = trimmed.lowercased()
      guard !trimmed.isEmpty, !linkPrefixes.contains(where: key.hasPrefix) else { continue }
      counts[key, default: 0] += 1
      spelling[key] = spelling[key] ?? trimmed
    }
    return counts
      .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
      .prefix(limit)
      .compactMap { spelling[$0.key] }
  }

  private func validQuickCaptureProjectID(_ projectID: String?) -> String? {
    guard let projectID = projectID?.trimmingCharacters(in: .whitespacesAndNewlines), !projectID.isEmpty else {
      return nil
    }
    return projects.contains { $0.id == projectID && !$0.archived } ? projectID : nil
  }

  private func ensureQuickCaptureProjects(for drafts: [AIQuickCaptureProjectDraft]) async throws -> [String: String] {
    var lookup: [String: String] = [:]
    for project in projects where !project.archived {
      let key = normalizedQuickCaptureProjectName(project.name)
      guard !key.isEmpty, lookup[key] == nil else { continue }
      lookup[key] = project.id
    }

    for draft in drafts {
      let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
      let key = normalizedQuickCaptureProjectName(name)
      guard !key.isEmpty, lookup[key] == nil else { continue }

      let now = Date()
      let description = draft.description?.trimmingCharacters(in: .whitespacesAndNewlines)
      let project = ProjectEntity(
        id: UUID().uuidString,
        name: name,
        description: description?.isEmpty == true ? nil : description,
        color: "#4A90E2",
        icon: nil,
        createdAt: now,
        updatedAt: now,
        archived: false,
        userId: nil
      )
      try await createProject(project)
      lookup[key] = project.id
    }

    return lookup
  }

  private func resolvedQuickCaptureProjectID(
    for draft: AIQuickCaptureTaskDraft,
    projectLookup: [String: String]
  ) -> String? {
    if let projectID = validQuickCaptureProjectID(draft.projectId) {
      return projectID
    }

    guard let projectName = draft.projectName else { return nil }
    return projectLookup[normalizedQuickCaptureProjectName(projectName)]
  }

  private func normalizedQuickCaptureProjectName(_ name: String) -> String {
    name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  }

  private func normalizedQuickCaptureValues(_ values: [String]) -> [String] {
    var seen: Set<String> = []
    var normalized: [String] = []
    for value in values {
      let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      let key = trimmed.lowercased()
      guard !seen.contains(key) else { continue }
      seen.insert(key)
      normalized.append(trimmed)
    }
    return normalized
  }

  func refreshCoreWorkflowData() async {
    coreWorkflowState = .loading

    do {
      let loadedTasks = try await fetchTasks()
      let loadedProjects = try await fetchProjects()
      let loadedJournalEntries = try await fetchJournalEntries()
      let loadedGoals = try await fetchGoals()
      let loadedRoutines = try await fetchRoutineData()

      tasks = loadedTasks.sorted { $0.createdAt > $1.createdAt }
      projects = loadedProjects.sorted { lhs, rhs in
        if lhs.archived != rhs.archived {
          return lhs.archived == false
        }

        return lhs.updatedAt > rhs.updatedAt
      }
      journalEntries = loadedJournalEntries.sorted { $0.date > $1.date }
      goals = loadedGoals.sorted { $0.updatedAt > $1.updatedAt }
      routines = loadedRoutines.routines
      routineChecks = loadedRoutines.checks
      focusBlocks = loadedRoutines.focusBlocks
      weeklyReviews = try await fetchWeeklyReviews()
      workouts = try await fetchWorkouts()

      selectedTaskIDs = selectedTaskIDs.filter { id in tasks.contains(where: { $0.id == id }) }
      rebuildGlobalSearchIndex()
      setGlobalSearchQuery(globalSearchQuery)

      coreWorkflowState = .ready
      syncTaskNotifications()
      await refreshDatabaseManagement()
      await refreshIntegrationDiagnostics()
    } catch {
      let message = error.localizedDescription
      coreWorkflowState = .failed(message: message)
      showError(title: "Your data could not be loaded", message: message)
    }
  }

  // MARK: Notifications

  /// Runs after every data refresh. Because the scheduler diffs desired against
  /// pending, completing, deleting or rescheduling a task cancels its reminder
  /// without any explicit call at those sites.
  func syncTaskNotifications() {
    let now = Date()
    var occurrences: [NotifiableOccurrence] = []
    if notificationsEnabled {
      occurrences += TaskNotificationPlan.occurrences(for: tasks, leadMinutes: notificationLeadMinutes)
      occurrences += WeeklyReview.reminderOccurrences(reviews: weeklyReviews, routines: routines, tasks: tasks, now: now)
    }
    occurrences += plannedNudges(now: now)
    let shaped = NudgeShaping.shape(occurrences, preferences: nudgePreferences, now: now)
    Task { [notificationScheduler] in
      await notificationScheduler.reconcile(shaped)
    }
  }

  /// Waits for a pass to finish, so a button pressed on a notification reaches iCloud before the app is suspended.
  func syncICloudAndWait(timeout: TimeInterval = 20) async {
    guard let engine = iCloudSyncEngine else { return }
    await engine.sync()
    let deadline = Date().addingTimeInterval(timeout)
    while iCloudSyncState == .syncing, Date() < deadline {
      try? await Task.sleep(nanoseconds: 250_000_000)
    }
  }

  func setNotificationsEnabled(_ enabled: Bool) async {
    guard enabled else {
      notificationsEnabled = false
      UserDefaults.standard.set(false, forKey: Self.notificationsEnabledDefaultsKey)
      syncTaskNotifications()
      return
    }

    let granted = await SystemNotificationCenter().authorizationGranted()
    guard granted else {
      notificationsEnabled = false
      UserDefaults.standard.set(false, forKey: Self.notificationsEnabledDefaultsKey)
      showError(
        title: "Notifications not allowed",
        message: "Enable notifications for Serenity in System Settings › Notifications."
      )
      return
    }

    notificationsEnabled = true
    UserDefaults.standard.set(true, forKey: Self.notificationsEnabledDefaultsKey)
    syncTaskNotifications()
  }

  func setNotificationLeadMinutes(_ minutes: Int) {
    notificationLeadMinutes = minutes
    UserDefaults.standard.set(minutes, forKey: Self.notificationLeadMinutesDefaultsKey)
    syncTaskNotifications()
  }

  /// Takes you to the capture field rather than inventing a task. This used to
  /// save a placeholder titled "Quick task <date>", which was a stub, not a
  /// feature.
  func focusQuickCapture() {
    setSection(.home)
    shouldFocusQuickCapture = true
  }

  func openActionHub(filter: ActionHubTaskFilter) {
    requestedActionHubFilter = filter
    setSection(.actionHub)
  }

  /// ⌘F narrows the list you are looking at; ⌘K searches everything.
  func focusSectionSearch() {
    setSection(.actionHub)
    shouldFocusSectionSearch = true
  }

  @discardableResult
  func createTask(
    title: String,
    priority: TaskPriority,
    dueDate: Date?,
    tags: [String],
    subtaskTitles: [String],
    description: String = "",
    projectID: String? = nil,
    id: String = UUID().uuidString
  ) async -> Bool {
    let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedTitle.isEmpty else {
      showToast("It needs a name")
      return false
    }

    let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedProjectID: String? = {
      guard let rawProjectID = projectID?.trimmingCharacters(in: .whitespacesAndNewlines),
            !rawProjectID.isEmpty else {
        return nil
      }
      return rawProjectID
    }()
    let now = Date()
    let task = TaskEntity(
      id: id,
      title: trimmedTitle,
      description: trimmedDescription.isEmpty ? nil : trimmedDescription,
      completed: false,
      completedAt: nil,
      priority: priority,
      dueDate: dueDate,
      projectId: normalizedProjectID,
      tags: tags
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty },
      createdAt: now,
      updatedAt: now,
      subtasks: subtaskTitles.enumerated().map { offset, title in
        TaskSubtask(id: UUID().uuidString, title: title, completed: false, order: offset)
      },
      recurring: nil,
      userId: nil
    )

    do {
      try await createTask(task)
      showToast("Task added")
      await refreshCoreWorkflowData()
      return true
    } catch {
      showError(title: "The task could not be added", message: error.localizedDescription)
      return false
    }
  }

  @discardableResult
  func updateTask(
    id: String,
    title: String,
    description: String,
    priority: TaskPriority,
    dueDate: Date?,
    projectID: String?,
    tags: [String],
    subtasks: [TaskSubtask]? = nil,
    recurring: TaskRecurringPattern? = nil
  ) async -> Bool {
    guard let existing = tasks.first(where: { $0.id == id }) else { return false }
    let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedTitle.isEmpty else {
      showToast("It needs a name")
      return false
    }

    let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedProjectID: String? = {
      guard let rawProjectID = projectID?.trimmingCharacters(in: .whitespacesAndNewlines),
            !rawProjectID.isEmpty else {
        return nil
      }
      return rawProjectID
    }()

    var updated = existing
    updated.title = trimmedTitle
    updated.description = trimmedDescription.isEmpty ? nil : trimmedDescription
    updated.priority = priority
    updated.dueDate = dueDate
    updated.projectId = normalizedProjectID
    updated.tags = tags
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    updated.recurring = recurring
    if let subtasks {
      updated.subtasks = subtasks
    }
    updated.updatedAt = Date()

    do {
      try await saveTask(updated)
      showToast("Task changed")
      await refreshCoreWorkflowData()
      return true
    } catch {
      showError(title: "The task could not be changed", message: error.localizedDescription)
      return false
    }
  }

  func toggleTaskCompletion(id: String) async {
    guard let task = tasks.first(where: { $0.id == id }) else { return }

    var updated = task
    updated.completed.toggle()
    updated.completedAt = updated.completed ? Date() : nil
    updated.updatedAt = Date()

    do {
      try await saveTask(updated)

      // Completing a recurring task rolls the series forward. The completed
      // instance stays as history, which is what a streak will be computed from.
      if updated.completed, let successor = RecurrenceEngine.successor(for: updated) {
        try await saveTask(successor)
        showToast("Repeats \(SerenityDateText.due(successor.dueDate ?? Date()).lowercased())")
      }

      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The task could not be changed", message: error.localizedDescription)
    }
  }

  func deleteTask(id: String) async {
    do {
      try await deleteTask(id: id, in: settings.backendProfile)
      selectedTaskIDs.remove(id)
      showToast("Task deleted")
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The task could not be deleted", message: error.localizedDescription)
    }
  }

  /// Puts back a task deleted moments ago under its own id, so Undo restores exactly what was there.
  func restoreTask(_ task: TaskEntity) async {
    do {
      try await createTask(task)
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The task could not be brought back", message: error.localizedDescription)
    }
  }

  func toggleTaskSelection(id: String) {
    if selectedTaskIDs.contains(id) {
      selectedTaskIDs.remove(id)
    } else {
      selectedTaskIDs.insert(id)
    }
  }

  func clearTaskSelection() {
    selectedTaskIDs.removeAll()
  }

  func markSelectedTasksCompleted() async {
    guard !selectedTaskIDs.isEmpty else { return }

    do {
      for id in selectedTaskIDs {
        guard let task = tasks.first(where: { $0.id == id }), !task.completed else { continue }
        var updated = task
        updated.completed = true
        updated.completedAt = Date()
        updated.updatedAt = Date()
        try await saveTask(updated)
        // The same roll-forward a single tick does, so a repeating task done in bulk still repeats.
        if let successor = RecurrenceEngine.successor(for: updated) {
          try await saveTask(successor)
        }
      }

      showToast("Updated \(selectedTaskIDs.count) tasks")
      selectedTaskIDs.removeAll()
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The tasks could not be changed", message: error.localizedDescription)
    }
  }

  func deleteSelectedTasks() async {
    guard !selectedTaskIDs.isEmpty else { return }

    do {
      for id in selectedTaskIDs {
        try await deleteTask(id: id, in: settings.backendProfile)
      }

      showToast("Deleted \(selectedTaskIDs.count) tasks")
      selectedTaskIDs.removeAll()
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The tasks could not be deleted", message: error.localizedDescription)
    }
  }

  func addSubtask(taskID: String, title: String) async {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    guard let task = tasks.first(where: { $0.id == taskID }) else { return }

    var updated = task
    updated.subtasks.append(
      TaskSubtask(
        id: UUID().uuidString,
        title: trimmed,
        completed: false,
        order: updated.subtasks.count
      )
    )
    updated.updatedAt = Date()

    do {
      try await saveTask(updated)
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The step could not be added", message: error.localizedDescription)
    }
  }

  func toggleSubtask(taskID: String, subtaskID: String) async {
    guard let task = tasks.first(where: { $0.id == taskID }) else { return }

    var updated = task
    guard let index = updated.subtasks.firstIndex(where: { $0.id == subtaskID }) else { return }

    updated.subtasks[index].completed.toggle()
    updated.updatedAt = Date()

    do {
      try await saveTask(updated)
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The step could not be changed", message: error.localizedDescription)
    }
  }

  func addTaskComment(taskID: String, text: String) async {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    guard let task = tasks.first(where: { $0.id == taskID }) else { return }

    var updated = task
    updated.activity.append(
      TaskActivityEntry(
        id: UUID().uuidString,
        kind: .comment,
        text: trimmed,
        createdAt: Date()
      )
    )
    updated.updatedAt = Date()

    do {
      try await saveTask(updated)
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The comment could not be added", message: error.localizedDescription)
    }
  }

  func updateTaskComment(taskID: String, commentID: String, text: String) async {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    guard let task = tasks.first(where: { $0.id == taskID }) else { return }

    var updated = task
    guard let index = updated.activity.firstIndex(where: { $0.id == commentID }) else { return }
    guard updated.activity[index].kind == .comment else { return }
    guard updated.activity[index].text != trimmed else { return }

    updated.activity[index].text = trimmed
    updated.activity[index].editedAt = Date()
    updated.updatedAt = Date()

    do {
      try await saveTask(updated)
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The comment could not be changed", message: error.localizedDescription)
    }
  }

  func deleteTaskComment(taskID: String, commentID: String) async {
    guard let task = tasks.first(where: { $0.id == taskID }) else { return }

    var updated = task
    guard let index = updated.activity.firstIndex(where: { $0.id == commentID }) else { return }
    guard updated.activity[index].kind == .comment else { return }

    updated.activity.remove(at: index)
    updated.updatedAt = Date()

    do {
      try await saveTask(updated)
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The comment could not be deleted", message: error.localizedDescription)
    }
  }

  @discardableResult
  func createProject(name: String, description: String, color: String) async -> ProjectEntity? {
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedName.isEmpty else {
      showToast("It needs a name")
      return nil
    }

    let now = Date()
    let project = ProjectEntity(
      id: UUID().uuidString,
      name: trimmedName,
      description: description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : description,
      color: color,
      icon: nil,
      createdAt: now,
      updatedAt: now,
      archived: false,
      userId: nil
    )

    do {
      try await createProject(project)
      showToast("Project added")
      await refreshCoreWorkflowData()
      return project
    } catch {
      showError(title: "The project could not be added", message: error.localizedDescription)
      return nil
    }
  }

  func toggleProjectArchive(id: String) async {
    guard let project = projects.first(where: { $0.id == id }) else { return }

    var updated = project
    updated.archived.toggle()
    updated.updatedAt = Date()

    do {
      try await saveProject(updated)
      showToast(updated.archived ? "Project archived" : "Project unarchived")
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The project could not be changed", message: error.localizedDescription)
    }
  }

  func updateProject(
    id: String,
    name: String,
    description: String,
    color: String
  ) async {
    guard let existing = projects.first(where: { $0.id == id }) else { return }
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedName.isEmpty else {
      showToast("It needs a name")
      return
    }

    var updated = existing
    updated.name = trimmedName
    updated.description = description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : description
    updated.color = color
    updated.updatedAt = Date()

    do {
      try await saveProject(updated)
      showToast("Project changed")
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The project could not be changed", message: error.localizedDescription)
    }
  }

  func deleteProject(id: String) async {
    do {
      try await deleteProject(id: id, in: settings.backendProfile)
      showToast("Project deleted")
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The project could not be deleted", message: error.localizedDescription)
    }
  }

  @discardableResult
  func createJournalEntry(
    title: String,
    content: String,
    mood: JournalMood?,
    tags: [String],
    id: String = UUID().uuidString
  ) async -> Bool {
    let trimmedContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedContent.isEmpty else {
      showToast("Nothing to save yet")
      return false
    }

    let now = Date()
    let resolvedTitle = await journalTitle(title, content: trimmedContent, date: now)
    let entry = JournalEntryEntity(
      id: id,
      title: resolvedTitle,
      content: trimmedContent,
      date: now,
      tags: tags.filter { !$0.isEmpty },
      createdAt: now,
      updatedAt: now,
      pinned: false,
      mood: mood,
      attachments: [],
      userId: nil
    )

    do {
      try await createJournalEntry(entry)
      showToast("Saved in your journal")
      await refreshCoreWorkflowData()
      return true
    } catch {
      showError(title: "The entry could not be saved", message: error.localizedDescription)
      return false
    }
  }

  func toggleJournalPin(id: String) async {
    guard let entry = journalEntries.first(where: { $0.id == id }) else { return }

    var updated = entry
    updated.pinned.toggle()
    updated.updatedAt = Date()

    do {
      try await saveJournalEntry(updated)
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The entry could not be changed", message: error.localizedDescription)
    }
  }

  func updateJournalEntry(
    id: String,
    title: String,
    content: String,
    mood: JournalMood?,
    tags: [String]
  ) async {
    guard let existing = journalEntries.first(where: { $0.id == id }) else { return }
    let trimmedContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedContent.isEmpty else {
      showToast("Nothing to save yet")
      return
    }

    var updated = existing
    updated.title = await journalTitle(title, content: trimmedContent, date: existing.date)
    updated.content = trimmedContent
    updated.mood = mood
    updated.tags = tags.filter { !$0.isEmpty }
    updated.updatedAt = Date()

    do {
      try await saveJournalEntry(updated)
      showToast("Journal entry changed")
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The entry could not be changed", message: error.localizedDescription)
    }
  }

  func deleteJournalEntry(id: String) async {
    do {
      try await deleteJournalEntry(id: id, in: settings.backendProfile)
      showToast("Journal entry deleted")
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The entry could not be deleted", message: error.localizedDescription)
    }
  }

  func createGoal(title: String, target: Double, type: GoalType, priority: GoalPriority) async {
    let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedTitle.isEmpty else {
      showToast("It needs a name")
      return
    }

    let normalizedTarget = max(1, target)
    let now = Date()
    let periodStart = Calendar.current.startOfDay(for: now)
    let periodEnd = Calendar.current.date(byAdding: .day, value: 7, to: periodStart) ?? now

    let goal = GoalEntity(
      id: UUID().uuidString,
      title: trimmedTitle,
      description: nil,
      type: type,
      config: GoalConfig(
        targetCount: normalizedTarget,
        projectId: nil,
        priority: nil,
        streakDays: nil,
        targetRate: nil,
        timeframe: .weekly
      ),
      progress: GoalProgress(
        current: 0,
        target: normalizedTarget,
        percentage: 0,
        isCompleted: false,
        periodStart: periodStart,
        periodEnd: periodEnd
      ),
      status: .active,
      priority: priority,
      reminders: [],
      createdAt: now,
      updatedAt: now,
      userId: nil
    )

    do {
      try await createGoal(goal)
      showToast("Goal added")
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The goal could not be added", message: error.localizedDescription)
    }
  }

  func incrementGoalProgress(id: String) async {
    guard let goal = goals.first(where: { $0.id == id }) else { return }

    var updated = goal
    let target = max(1, updated.progress.target)
    let current = min(target, updated.progress.current + 1)
    let percentage = min(100, (current / target) * 100)

    updated.progress.current = current
    updated.progress.percentage = percentage
    updated.progress.isCompleted = current >= target
    updated.status = updated.progress.isCompleted ? .completed : .active
    updated.updatedAt = Date()

    do {
      try await saveGoal(updated)
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The goal could not be changed", message: error.localizedDescription)
    }
  }

  func deleteGoal(id: String) async {
    do {
      try await deleteGoal(id: id, in: settings.backendProfile)
      showToast("Goal deleted")
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The goal could not be deleted", message: error.localizedDescription)
    }
  }

  // MARK: - Goal reports

  var goalProgressInputs: GoalProgressInputs {
    GoalProgressInputs(
      tasks: tasks,
      routineChecks: routineChecks,
      journalEntries: journalEntries,
      focusHours: focusBlocks
        .filter { $0.status == .done && $0.loggedMinutes > 0 }
        .map { (date: $0.finishedAt ?? $0.end, hours: $0.loggedMinutes / 60, goalId: $0.goalId) }
    )
  }

  /// Live progress and pace for every goal that is not abandoned, most urgent first.
  func goalReports(now: Date = Date()) -> [GoalReport] {
    let inputs = goalProgressInputs
    return goals
      .filter { $0.status != .failed }
      .map { GoalReports.report(for: $0, inputs: inputs, now: now) }
  }

  func createGoal(_ draft: GoalDraft, id: String = UUID().uuidString) async {
    let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else {
      showToast("It needs a name")
      return
    }

    let now = Date()
    let config = draft.apply(
      to: GoalConfig(targetCount: nil, projectId: nil, priority: nil, streakDays: nil, targetRate: nil, timeframe: .weekly),
      now: now
    )
    let goal = GoalEntity(
      id: id,
      title: title,
      description: draft.why.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
      type: .weeklyTasks,
      config: config,
      progress: GoalProgress(
        current: 0,
        target: max(config.targetCount ?? 1, 1),
        percentage: 0,
        isCompleted: false,
        periodStart: now,
        periodEnd: config.dueDate ?? now
      ),
      status: .active,
      priority: .medium,
      reminders: [],
      createdAt: now,
      updatedAt: now,
      userId: nil
    )

    do {
      try await createGoal(goal)
      showToast("Goal added")
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The goal could not be added", message: error.localizedDescription)
    }
  }

  func updateGoal(id: String, with draft: GoalDraft) async {
    guard var goal = goals.first(where: { $0.id == id }) else { return }
    let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else {
      showToast("It needs a name")
      return
    }
    let now = Date()
    goal.title = title
    goal.description = draft.why.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    goal.config = draft.apply(to: goal.config, now: now)
    goal.progress.target = max(goal.config.targetCount ?? 1, 1)
    goal.updatedAt = now
    await persistGoal(goal, failureTitle: "The goal could not be changed")
  }

  /// Takes the goal off the hook until next week starts: it shows as paused, not behind.
  func pauseGoalForWeek(id: String, now: Date = Date()) async {
    guard var goal = goals.first(where: { $0.id == id }) else { return }
    let week = Calendar.serenity.dateInterval(of: .weekOfYear, for: now)
    goal.config.pausedUntil = week?.end ?? now.addingTimeInterval(7 * 86_400)
    goal.updatedAt = now
    await persistGoal(goal, failureTitle: "The goal could not be paused")
  }

  func resumeGoal(id: String) async {
    guard var goal = goals.first(where: { $0.id == id }), goal.config.pausedUntil != nil else { return }
    goal.config.pausedUntil = nil
    goal.updatedAt = Date()
    await persistGoal(goal, failureTitle: "The goal could not go on")
  }

  /// Logs progress by hand, such as kilometres run. Works on any goal; automatic sources add to it.
  func checkInGoal(id: String, amount: Double, note: String?, date: Date = Date()) async {
    guard var goal = goals.first(where: { $0.id == id }), amount != 0 || note?.isEmpty == false else { return }
    let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    goal.config.checkIns = (goal.config.checkIns ?? []) + [GoalCheckIn(date: date, amount: amount, note: trimmedNote)]
    goal.updatedAt = Date()
    await persistGoal(goal, failureTitle: "That could not be logged")
  }

  func removeGoalCheckIn(goalID: String, checkInID: String) async {
    guard var goal = goals.first(where: { $0.id == goalID }) else { return }
    goal.config.checkIns = goal.config.checkIns?.filter { $0.id != checkInID }
    goal.updatedAt = Date()
    await persistGoal(goal, failureTitle: "It could not be taken away")
  }

  func setGoalStatus(id: String, status: GoalStatus) async {
    guard var goal = goals.first(where: { $0.id == id }) else { return }
    goal.status = status
    goal.updatedAt = Date()
    await persistGoal(goal, failureTitle: "The goal could not be changed")
  }

  private func persistGoal(_ goal: GoalEntity, failureTitle: String) async {
    do {
      try await saveGoal(goal)
      await refreshCoreWorkflowData()
    } catch {
      showError(title: failureTitle, message: error.localizedDescription)
    }
  }

  // MARK: - Routines

  /// Active routines with today's state and streaks, in the order they were added.
  func routineSummaries(now: Date = Date()) -> [RoutineSummary] {
    let checksByRoutine = Dictionary(grouping: routineChecks, by: \.routineId)
    return routines
      .filter { !$0.archived }
      .map { routine in
        let checks = (checksByRoutine[routine.id] ?? []).reduce(into: [String: RoutineCheckStatus]()) { map, check in
          map[check.day] = check.status
        }
        return RoutineStreaks.summary(for: routine, checks: checks, now: now)
      }
  }

  var archivedRoutines: [RoutineEntity] {
    routines.filter(\.archived)
  }

  func createRoutine(title: String, schedule: RoutineSchedule, timeOfDay: RoutineTimeOfDay) async {
    let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedTitle.isEmpty else {
      showToast("It needs a name")
      return
    }

    let now = Date()
    let routine = RoutineEntity(
      id: UUID().uuidString,
      title: trimmedTitle,
      schedule: schedule,
      timeOfDay: timeOfDay,
      archived: false,
      createdAt: now,
      updatedAt: now
    )
    await mutateLocalData(failureTitle: "The routine could not be added") { repositories in
      try repositories.routines.save(routine)
    }
  }

  func updateRoutine(_ routine: RoutineEntity) async {
    var updated = routine
    updated.title = routine.title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !updated.title.isEmpty else {
      showToast("It needs a name")
      return
    }
    updated.updatedAt = Date()
    await mutateLocalData(failureTitle: "The routine could not be changed") { repositories in
      try repositories.routines.save(updated)
    }
  }

  func setRoutineArchived(id: String, archived: Bool) async {
    guard var routine = routines.first(where: { $0.id == id }) else { return }
    routine.archived = archived
    routine.updatedAt = Date()
    await mutateLocalData(failureTitle: "The routine could not be changed") { repositories in
      try repositories.routines.save(routine)
    }
  }

  func deleteRoutine(id: String) async {
    await mutateLocalData(failureTitle: "The routine could not be deleted") { repositories in
      try repositories.routineChecks.deleteAll(routineId: id)
      try repositories.workouts.deleteAll(routineId: id)
      try repositories.routines.delete(id: id)
    }
  }

  /// Marks today done, or clears it. Only today can change: past days are never backfilled.
  func toggleRoutineDone(id: String, now: Date = Date()) async {
    await setTodayMark(routineID: id, toggling: .done, now: now)
  }

  /// A skip is planned rest: it keeps the streak without counting toward it.
  func toggleRoutineSkip(id: String, now: Date = Date()) async {
    await setTodayMark(routineID: id, toggling: .skipped, now: now)
  }

  private func setTodayMark(routineID: String, toggling status: RoutineCheckStatus, now: Date) async {
    guard let routine = routines.first(where: { $0.id == routineID }) else { return }
    let today = RoutineDay.current(now: now)
    guard RoutineStreaks.isScheduled(routine.schedule, on: today) else { return }

    let day = RoutineDay.key(for: today)
    let id = RoutineCheckEntity.id(routineId: routineID, day: day)
    let existing = routineChecks.first(where: { $0.id == id })

    await mutateLocalData(failureTitle: "The routine could not be changed") { repositories in
      if existing?.status == status {
        try repositories.routineChecks.delete(id: id)
      } else {
        try repositories.routineChecks.save(
          RoutineCheckEntity(
            routineId: routineID,
            day: day,
            status: status,
            createdAt: existing?.createdAt ?? now,
            updatedAt: now
          )
        )
      }
    }
  }

  func mutateLocalData(
    failureTitle: String,
    _ change: (GRDBCoreRepositorySet) throws -> Void
  ) async {
    guard settings.backendProfile == .sqliteLocal else {
      showError(title: failureTitle, message: Self.routinesNeedLocalStorageMessage)
      return
    }
    do {
      let repositories = try await requireSQLiteCoreRepositories()
      try change(repositories)
      routines = try repositories.routines.fetchAll()
      routineChecks = try repositories.routineChecks.fetchAll()
      focusBlocks = try repositories.focusBlocks.fetchAll()
      workouts = try repositories.workouts.fetchAll()
      triggerICloudSync()
      syncTaskNotifications()
    } catch {
      showError(title: failureTitle, message: error.localizedDescription)
    }
  }

  static let routinesNeedLocalStorageMessage =
    "Routines and focus blocks are kept in this device's database and synced with iCloud. Switch to local storage in Settings > Database to use them."

  // MARK: - Journal titles

  /// How long an untitled entry waits on the model for a title before falling back to the date.
  static let journalTitleTimeout: Duration = .seconds(8)

  /// The typed title, else one from the active AI model, else the entry's date and time. Every entry
  /// leaves with a title.
  func journalTitle(_ typed: String, content: String, date: Date) async -> String {
    let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty { return trimmed }

    let service = aiWorkflowService
    let suggestion: String? = await withTaskGroup(of: String?.self) { group in
      group.addTask { try? await service.suggestJournalTitle(content: content) }
      group.addTask {
        try? await Task.sleep(for: Self.journalTitleTimeout)
        return nil
      }
      let first = await group.next() ?? nil
      group.cancelAll()
      return first
    }

    return Self.cleanJournalTitle(suggestion) ?? Self.datedJournalTitle(date)
  }

  static func cleanJournalTitle(_ raw: String?) -> String? {
    guard var title = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
    title = title.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’").union(.whitespaces))
    while let last = title.last, ".!?:;,".contains(last) { title.removeLast() }
    guard !title.isEmpty else { return nil }
    return String(title.prefix(80))
  }

  static func datedJournalTitle(_ date: Date) -> String {
    date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).hour().minute())
  }

  // MARK: - Sorting, shutdown and review

  /// Saves a small change to a task without a toast, for the triage, shutdown and review flows.
  func adjustTask(id: String, _ change: (inout TaskEntity) -> Void) async {
    guard var task = tasks.first(where: { $0.id == id }) else { return }
    change(&task)
    task.updatedAt = Date()
    do {
      try await saveTask(task)
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The task could not be changed", message: error.localizedDescription)
    }
  }

  func scheduleTask(id: String, on day: Date?) async {
    await adjustTask(id: id) { task in
      task.dueDate = day.map { Calendar.current.startOfDay(for: $0) }
      task.tags.removeAll { $0 == Self.somedayTag }
    }
  }

  func keepTaskForSomeday(id: String) async {
    await adjustTask(id: id) { task in
      task.dueDate = nil
      if !task.tags.contains(Self.somedayTag) { task.tags.append(Self.somedayTag) }
    }
  }

  /// Nil goes back to the usual length.
  func setTaskLength(id: String, minutes: Int?) async {
    await adjustTask(id: id) { $0.tags = TaskLength.tags($0.tags, minutes: minutes) }
  }

  func setTaskProject(id: String, projectID: String?) async {
    await adjustTask(id: id) { $0.projectId = projectID }
  }

  /// Tomorrow's top three carry a dated tag, so they sync with the tasks and expire on their own.
  static func topThreeTag(for day: Date) -> String {
    "top-\(RoutineDay.key(for: Calendar.current.startOfDay(for: day)))"
  }

  func topThreeTasks(on day: Date = Date()) -> [TaskEntity] {
    let tag = Self.topThreeTag(for: day)
    return tasks.filter { $0.tags.contains(tag) && !Snooze.isSnoozed($0.tags, on: day) }.sorted { $0.createdAt < $1.createdAt }
  }

  func setTopThree(taskIDs: [String], for day: Date) async {
    let tag = Self.topThreeTag(for: day)
    let chosen = Set(taskIDs.prefix(3))
    for task in tasks where task.tags.contains(tag) != chosen.contains(task.id) {
      await adjustTask(id: task.id) { task in
        if chosen.contains(task.id) {
          task.tags.append(tag)
          if task.dueDate == nil || task.dueDate! < Calendar.current.startOfDay(for: day) {
            task.dueDate = Calendar.current.startOfDay(for: day)
          }
        } else {
          task.tags.removeAll { $0 == tag }
        }
      }
    }
  }

  var isShutdownDone: Bool {
    lastShutdownDay == RoutineDay.key(for: RoutineDay.current())
  }

  func completeShutdown(journalLine: String, now: Date = Date()) async {
    let line = journalLine.trimmingCharacters(in: .whitespacesAndNewlines)
    if !line.isEmpty {
      _ = await createJournalEntry(title: "Shutdown · \(now.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))", content: line, mood: nil, tags: ["shutdown"])
    }
    let key = RoutineDay.key(for: RoutineDay.current(now: now))
    SettingsSyncCoordinator.shared.setSyncable(key, forKey: Self.lastShutdownDayKey)
    lastShutdownDay = key
    syncTaskNotifications()
  }

  // MARK: Weekly review

  var isWeeklyReviewDone: Bool {
    weeklyReview(forWeek: WeeklyReview.weekKey(for: Date()))?.completedAt != nil
  }

  /// Anything finished, focused on or ticked off in the week, so a new install isn't asked to review nothing.
  func hadActivity(inWeekStarting start: Date) -> Bool {
    let end = WeeklyReview.calendar.date(byAdding: .day, value: 7, to: start) ?? start
    let inWeek: (Date) -> Bool = { $0 >= start && $0 < end }
    return tasks.contains { $0.completed && ($0.completedAt.map(inWeek) ?? false) }
      || focusBlocks.contains { $0.status == .done && inWeek($0.start) }
      || routineChecks.contains { GoalReports.date(fromDayKey: $0.day).map(inWeek) ?? false }
  }

  var isWeeklyReviewDue: Bool {
    WeeklyReview.isDue(
      completedWeeks: Set(weeklyReviews.filter { $0.completedAt != nil }.map(\.weekKey)),
      hadActivity: hadActivity(inWeekStarting: WeeklyReview.reviewedWeekStart(for: Date()))
    )
  }

  /// The week's review record, with its findings worked out once and kept, so reopening it doesn't
  /// ask the AI provider again or reshuffle what was shown.
  @discardableResult
  func prepareWeeklyReview(weekStart: Date? = nil, now: Date = Date()) async -> WeeklyReviewEntity {
    let start = weekStart ?? WeeklyReview.reviewedWeekStart(for: now)
    let key = WeeklyReview.weekKey(forWeekStart: start)
    let existing = weeklyReview(forWeek: key) ?? WeeklyReviewEntity(weekKey: key, weekStart: start, createdAt: now, updatedAt: now)
    guard existing.payload.preparedAt == nil, existing.completedAt == nil else { return existing }

    await settleOutcomes(beforeWeek: start, now: now)
    let recap = weeklyRecap(weekStart: start, now: now)
    let enriched = await enrichWeeklyFindings(recap, now: now)
    var review = weeklyReview(forWeek: key) ?? existing
    guard review.payload.preparedAt == nil else { return review }
    review.payload.findings = enriched.findings
    review.payload.writtenByModel = enriched.writtenByModel
    review.payload.preparedAt = now
    review.payload.keptLines = WeeklyReview.startingLines(recap)
    await saveWeeklyReview(review, now: now)
    return review
  }

  /// Writes down how the previous review's changes went, for the line at the top of this one.
  private func settleOutcomes(beforeWeek start: Date, now: Date) async {
    guard let previousStart = WeeklyReview.calendar.date(byAdding: .day, value: -7, to: start),
          let previous = weeklyReview(forWeek: WeeklyReview.weekKey(forWeekStart: previousStart)),
          previous.payload.liveActions.contains(where: { $0.outcomeText == nil })
    else { return }
    let format = RecapFormat(calendar: WeeklyReview.calendar, locale: .current)
    await updateWeeklyReview(weekKey: previous.weekKey, now: now) { payload in
      for index in payload.actions.indices where payload.actions[index].undoneAt == nil && payload.actions[index].outcomeText == nil {
        let result = WeeklyReview.outcome(of: payload.actions[index], tasks: tasks, focusBlocks: focusBlocks, routines: routines, routineChecks: routineChecks, now: now, format: format)
        payload.actions[index].outcome = result.status
        payload.actions[index].outcomeText = result.text
      }
    }
  }

  func todayReviewInsight(now: Date = Date()) -> WeeklyReview.TodayInsight {
    WeeklyReview.todayInsight(
      reviews: weeklyReviews,
      tasks: tasks,
      focusBlocks: focusBlocks,
      routines: routines,
      routineChecks: routineChecks,
      now: now,
      format: RecapFormat(calendar: WeeklyReview.calendar, locale: .current)
    )
  }

  func dismissReviewCheckIn(weekKey: String, now: Date = Date()) async {
    await updateWeeklyReview(weekKey: weekKey, now: now) { $0.checkInSeenAt = now }
  }

  func updateWeeklyReview(weekKey: String, now: Date = Date(), _ change: (inout WeeklyReviewPayload) -> Void) async {
    guard var review = weeklyReview(forWeek: weekKey) else { return }
    change(&review.payload)
    await saveWeeklyReview(review, now: now)
  }

  /// Does what the finding offers and records how to take it back.
  /// Accepts a finding's action; `slots` books those times instead of the ones it proposed.
  func acceptFinding(_ findingId: String, weekKey: String, slots: [DateInterval]? = nil, now: Date = Date()) async {
    guard let review = weeklyReview(forWeek: weekKey),
          let finding = review.payload.findings.first(where: { $0.id == findingId }),
          var action = finding.action,
          !review.payload.liveActions.contains(where: { $0.findingId == findingId })
    else { return }
    var title = finding.actionTitle ?? finding.title
    if let slots, case .bookFocus(let blockTitle, let goalId, _) = action {
      guard !slots.isEmpty else { return }
      let chosen = slots.sorted { $0.start < $1.start }
      action = .bookFocus(title: blockTitle, goalId: goalId, slots: chosen)
      title = "Book \(RecapFormat(calendar: WeeklyReview.calendar, locale: .current).slotList(chosen))"
    }
    guard let accepted = await perform(action, id: findingId, findingId: findingId, kind: finding.kind, title: title, now: now) else { return }
    await updateWeeklyReview(weekKey: weekKey, now: now) { payload in
      payload.actions.removeAll { $0.id == accepted.id }
      payload.actions.append(accepted)
    }
    syncTaskNotifications()
  }

  /// Free weekday times over the next week for "Pick other times", each `minutes` long.
  func otherFocusSlots(minutes: Int = WeeklyRecap.focusSlotMinutes, now: Date = Date()) -> [DateInterval] {
    let calendar = WeeklyReview.calendar
    return WeeklyRecap.openSlots(
      busy: WeeklyRecap.busyIntervals(tasks: tasks, focusBlocks: focusBlocks, calendar: calendar),
      from: now,
      until: calendar.date(byAdding: .day, value: 8, to: calendar.startOfDay(for: now)) ?? now,
      hours: WeeklyRecap.otherSlotHours,
      minutes: minutes,
      calendar: calendar
    )
  }

  /// Writes a reply draft into the task's notes and onto the clipboard. Nothing is sent.
  @discardableResult
  func draftEmail(forTask taskId: String, copy: (String) -> Void = StandupClipboard.copy) async -> String? {
    guard let task = tasks.first(where: { $0.id == taskId }) else { return nil }
    let draft = WeeklyRecap.emailDraft(for: task)
    await addTaskComment(taskID: taskId, text: "Email draft:\n\n\(draft)")
    copy(draft)
    return draft
  }

  private func perform(
    _ action: WeeklyAction,
    id: String,
    findingId: String?,
    kind: WeeklyFinding.Kind?,
    title: String,
    now: Date
  ) async -> WeeklyAcceptedAction? {
    var accepted = WeeklyAcceptedAction(id: id, findingId: findingId, kind: kind, action: action, title: title, acceptedAt: now)
    switch action {
    case .bookFocus(let blockTitle, let goalId, let slots):
      for slot in slots {
        let blockID = UUID().uuidString
        await planFocusBlock(title: blockTitle, start: slot.start, minutes: Int(slot.duration / 60), goalId: goalId, id: blockID)
        if focusBlocks.contains(where: { $0.id == blockID }) { accepted.focusBlockIds.append(blockID) }
      }
      guard !accepted.focusBlockIds.isEmpty else { return nil }
    case .firstOnToday(let taskId):
      guard let task = tasks.first(where: { $0.id == taskId }) else { return nil }
      accepted.previousDueDate = task.dueDate
      accepted.previousTags = task.tags
      let today = Calendar.current.startOfDay(for: now)
      let tag = Self.topThreeTag(for: now)
      await adjustTask(id: taskId) { task in
        if !task.tags.contains(tag) { task.tags.append(tag) }
        task.tags.removeAll { $0 == Self.somedayTag }
        // Date-only, so an all-day task doesn't quietly become a timed one.
        if task.dueDate.map({ !Calendar.current.isDate($0, inSameDayAs: today) }) ?? true {
          task.dueDate = today
        }
      }
    case .scheduleTask(let taskId, let day):
      guard let task = tasks.first(where: { $0.id == taskId }) else { return nil }
      accepted.previousDueDate = task.dueDate
      accepted.previousTags = task.tags
      await scheduleTask(id: taskId, on: day)
    case .pauseGoal(let goalId):
      guard let goal = goals.first(where: { $0.id == goalId }) else { return nil }
      accepted.previousPausedUntil = goal.config.pausedUntil
      await pauseGoalForWeek(id: goalId, now: now)
    case .lateEveningReminder:
      break
    }
    return accepted
  }

  /// Takes an accepted action back: deletes what it booked, or puts the task or goal as it was.
  func undoReviewAction(_ actionId: String, weekKey: String, now: Date = Date()) async {
    guard let review = weeklyReview(forWeek: weekKey),
          let accepted = review.payload.actions.first(where: { $0.id == actionId && $0.undoneAt == nil })
    else { return }
    switch accepted.action {
    case .bookFocus:
      await removeFocusBlocks(ids: accepted.focusBlockIds)
    case .firstOnToday(let taskId):
      let tag = Self.topThreeTag(for: accepted.acceptedAt)
      await adjustTask(id: taskId) { task in
        task.dueDate = accepted.previousDueDate
        task.tags.removeAll { $0 == tag }
        if accepted.previousTags?.contains(Self.somedayTag) == true, !task.tags.contains(Self.somedayTag) {
          task.tags.append(Self.somedayTag)
        }
      }
    case .scheduleTask(let taskId, _):
      await adjustTask(id: taskId) { task in
        task.dueDate = accepted.previousDueDate
        if accepted.previousTags?.contains(Self.somedayTag) == true, !task.tags.contains(Self.somedayTag) {
          task.tags.append(Self.somedayTag)
        }
      }
    case .pauseGoal(let goalId):
      await setGoalPause(id: goalId, until: accepted.previousPausedUntil)
    case .lateEveningReminder:
      break
    }
    await updateWeeklyReview(weekKey: weekKey, now: now) { payload in
      if let index = payload.actions.firstIndex(where: { $0.id == actionId }) {
        payload.actions[index].undoneAt = now
      }
    }
    syncTaskNotifications()
  }

  func markFindingNotUseful(_ findingId: String, reason: WeeklyFindingFeedback.Reason, weekKey: String, now: Date = Date()) async {
    guard let review = weeklyReview(forWeek: weekKey), let finding = review.payload.findings.first(where: { $0.id == findingId }) else { return }
    await updateWeeklyReview(weekKey: weekKey, now: now) { payload in
      payload.feedback.removeAll { $0.findingId == findingId }
      payload.feedback.append(WeeklyFindingFeedback(findingId: findingId, kind: finding.kind, reason: reason, weekStart: review.weekStart))
    }
  }

  func undoNotUseful(_ findingId: String, weekKey: String, now: Date = Date()) async {
    await updateWeeklyReview(weekKey: weekKey, now: now) { payload in
      payload.feedback.removeAll { $0.findingId == findingId }
    }
  }

  /// Applies the open-item decisions, pauses and picks, writes the journal entry, and marks the week done.
  func completeWeeklyReview(weekKey: String, now: Date = Date()) async {
    guard let draft = weeklyReview(forWeek: weekKey), draft.completedAt == nil else { return }
    let recap = weeklyRecap(weekStart: draft.weekStart, now: now)

    for (taskId, choice) in draft.payload.carry.sorted(by: { $0.key < $1.key }) {
      guard tasks.contains(where: { $0.id == taskId && !$0.completed }) else { continue }
      switch choice {
      case .monday, .thisWeek:
        await scheduleTask(id: taskId, on: WeeklyReview.carryDueDate(choice, now: now))
      case .someday:
        await keepTaskForSomeday(id: taskId)
      case .drop:
        await deleteTask(id: taskId)
      }
    }
    for goalId in draft.payload.pausedGoalIds {
      guard let goal = goals.first(where: { $0.id == goalId }), !(goal.config.pausedUntil.map { $0 > now } ?? false) else { continue }
      await pauseGoalForWeek(id: goalId, now: now)
    }
    for pick in draft.payload.picks {
      if let findingId = pick.findingId { await acceptFinding(findingId, weekKey: weekKey, now: now) }
    }

    guard var review = weeklyReview(forWeek: weekKey) else { return }
    let today = Calendar.current.startOfDay(for: now)
    let topTag = Self.topThreeTag(for: now)
    for index in review.payload.picks.indices where review.payload.picks[index].findingId == nil {
      let pick = review.payload.picks[index]
      if let taskId = pick.taskId, tasks.contains(where: { $0.id == taskId }) {
        await adjustTask(id: taskId) { task in
          if !task.tags.contains(topTag) { task.tags.append(topTag) }
          task.tags.removeAll { $0 == Self.somedayTag }
          if task.dueDate.map({ $0 < today }) ?? true { task.dueDate = today }
        }
      } else if pick.taskId == nil {
        let taskID = UUID().uuidString
        if await createTask(title: pick.title, priority: .medium, dueDate: today, tags: [WeeklyReview.tag, topTag], subtaskTitles: [], id: taskID) {
          review.payload.picks[index].taskId = taskID
        }
      }
    }

    let format = RecapFormat(calendar: WeeklyReview.calendar, locale: .current)
    let entryID = UUID().uuidString
    let text = WeeklyReview.journalText(recap: recap, payload: review.payload, accepted: review.payload.liveActions)
    if await createJournalEntry(title: WeeklyReview.journalTitle(weekStart: review.weekStart, format: format), content: text, mood: nil, tags: [WeeklyReview.tag], id: entryID) {
      review.payload.journalEntryId = entryID
    }
    review.payload.snapshot = WeeklyReview.snapshot(of: recap)
    review.completedAt = now
    await saveWeeklyReview(review, now: now)
  }

  private func setGoalPause(id: String, until date: Date?) async {
    guard var goal = goals.first(where: { $0.id == id }) else { return }
    goal.config.pausedUntil = date
    goal.updatedAt = Date()
    await persistGoal(goal, failureTitle: "The goal could not be changed")
  }

  func removeFocusBlocks(ids: [String]) async {
    let present = ids.filter { id in focusBlocks.contains { $0.id == id } }
    guard !present.isEmpty else { return }
    await mutateLocalData(failureTitle: "The focus time could not be taken away") { repositories in
      for id in present { try repositories.focusBlocks.delete(id: id) }
    }
  }

  // MARK: - Voice capture

  var voiceCaptureContext: VoiceCaptureContext {
    VoiceCaptureContext(
      goals: goals
        .filter { $0.status == .active && $0.config.kind != .area && ($0.config.source ?? .manual) == .manual }
        .map { VoiceCaptureContext.Goal(id: $0.id, title: $0.title, unit: $0.config.unit ?? "") },
      routines: routines.filter { !$0.archived }.map { VoiceCaptureContext.Routine(id: $0.id, title: $0.title) },
      projects: projects.filter { !$0.archived }.map { VoiceCaptureContext.Project(id: $0.id, name: $0.name) },
      openTasks: tasks.filter { !$0.completed && !WeeklyRecap.isCalendarEvent($0) }.map { VoiceCaptureContext.OpenTask(id: $0.id, title: $0.title) }
    )
  }

  func transcribeVoiceCapture(fileURL: URL) async throws -> VoiceTranscript {
    try await aiWorkflowService.transcribeVoiceCapture(fileURL: fileURL)
  }

  func testVoiceTranscription(credentialID: String, model: VoiceTranscriptionModel) async throws {
    try await aiWorkflowService.testVoiceTranscription(credentialID: credentialID, model: model)
  }

  /// A disabled or deleted key stops being the transcription choice, so the default rule applies again.
  private func forgetVoiceTranscriptionSource(ifKey id: String) {
    guard VoiceTranscriptionSource(storedValue: VoiceTranscriptionSettings.storedSource) == .key(id: id) else { return }
    UserDefaults.standard.removeObject(forKey: VoiceTranscriptionSettings.sourceKey)
  }

  func splitVoiceCapture(transcript: String) async throws -> [VoiceCaptureItem] {
    try await aiWorkflowService.splitVoiceCapture(transcript: transcript, context: voiceCaptureContext)
  }

  func readPhotoTasks(_ photos: [CapturePhoto], instruction: String, credentialID: String? = nil) async throws -> [VoiceCaptureItem] {
    try await aiWorkflowService.readPhotoTasks(
      images: photos.map(\.jpeg),
      instruction: instruction.trimmingCharacters(in: .whitespacesAndNewlines),
      context: voiceCaptureContext,
      credentialID: credentialID
    )
  }

  /// The Mac's photo capture: what the photos hold waits in `pendingPhotoCapture` for a Save.
  func submitPhotoCapture(_ photos: [CapturePhoto], instruction: String, credentialID: String) async {
    pendingPhotoCapture = nil
    do {
      let items = try await readPhotoTasks(photos, instruction: instruction, credentialID: credentialID)
      if items.isEmpty {
        showToast(PhotoCaptureParser.nothingFound(photoCount: photos.count))
      } else {
        pendingPhotoCapture = PhotoCapturePreview(photoCount: photos.count, items: items)
      }
    } catch {
      showError(title: "The photo could not be read", message: error.localizedDescription)
    }
    await refreshAIWorkflows()
  }

  func savePendingPhotoCapture() async -> Bool {
    guard let preview = pendingPhotoCapture,
          await saveVoiceCaptureItems(preview.items, tag: "photo") > 0
    else { return false }
    pendingPhotoCapture = nil
    return true
  }

  /// Saves the items left switched on and reports how many made it.
  @discardableResult
  func saveVoiceCaptureItems(_ items: [VoiceCaptureItem], tag: String = "voice", now: Date = Date()) async -> Int {
    var saved = 0
    let meeting = meetingFollowUp
    meetingFollowUp = nil
    for item in items where item.include {
      switch item.kind {
      case .task:
        let due = item.dueDate.map { item.hasTime ? $0 : Calendar.current.startOfDay(for: $0) }
        let tags = TaskLength.tags([tag] + (meeting.map { [$0.tag] } ?? []), minutes: item.minutes)
        if await createTask(title: item.text, priority: .medium, dueDate: due, tags: tags, subtaskTitles: [], description: meeting?.note ?? "", projectID: item.projectId, id: item.id) {
          saved += 1
        }
      case .journal:
        if await createJournalEntry(title: "", content: item.text, mood: nil, tags: [tag], id: item.id) {
          saved += 1
        }
      case .goalCheckIn:
        guard let goalID = item.goalId, goals.contains(where: { $0.id == goalID }) else { continue }
        await checkInGoal(id: goalID, amount: item.amount ?? 0, note: item.text, date: now)
        saved += 1
      case .routineDone:
        guard let routineID = item.routineId else { continue }
        let alreadyDone = routineSummaries(now: now).first { $0.id == routineID }?.today == .done
        if !alreadyDone {
          await toggleRoutineDone(id: routineID, now: now)
        }
        saved += 1
      case .taskDone:
        guard let task = tasks.first(where: { $0.id == item.taskId }) else { continue }
        if !task.completed { await toggleTaskCompletion(id: task.id) }
        saved += 1
      }
    }
    if saved > 0 {
      showToast(saved == 1 ? "Saved 1 item from \(tag)" : "Saved \(saved) items from \(tag)")
    }
    return saved
  }

  // MARK: - Undo

  struct UndoToast: Identifiable {
    let id = UUID()
    let message: String
    let undo: @MainActor () async -> Void
  }

  static let undoToastSeconds: Double = 8

  func offerUndo(_ message: String, undo: @escaping @MainActor () async -> Void) {
    let toast = UndoToast(message: message, undo: undo)
    undoToast = toast
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(Self.undoToastSeconds))
      if self?.undoToast?.id == toast.id { self?.undoToast = nil }
    }
  }

  func performUndo() async {
    guard let toast = undoToast else { return }
    undoToast = nil
    await toast.undo()
  }

  func dismissUndo() {
    undoToast = nil
  }

  // MARK: - Focus blocks

  /// A block left running past this is assumed forgotten, so finishing it logs no more than this.
  static let maximumFocusMinutes: Double = 240

  /// The session under way, running or paused. There is at most one.
  var activeFocusBlock: FocusBlockEntity? {
    focusBlocks.first(where: \.isActive)
  }

  func focusBlocks(on day: Date, calendar: Calendar = .current) -> [FocusBlockEntity] {
    focusBlocks.filter { calendar.isDate($0.start, inSameDayAs: day) }.sorted { $0.start < $1.start }
  }

  /// A planned block close enough to now that starting focus should pick it up.
  func plannedFocusBlockNearby(now: Date = Date()) -> FocusBlockEntity? {
    focusBlocks(on: now)
      .filter { $0.status == .planned && $0.end > now && $0.start.timeIntervalSince(now) < 30 * 60 }
      .min { $0.start < $1.start }
  }

  func planFocusBlock(title: String, start: Date, minutes: Int, goalId: String?, id: String = UUID().uuidString) async {
    let now = Date()
    let block = FocusBlockEntity(
      id: id,
      title: Self.focusTitle(title),
      start: start,
      end: start.addingTimeInterval(Double(min(max(minutes, Self.focusLengthRange.lowerBound), Self.focusLengthRange.upperBound)) * 60),
      goalId: goalId,
      taskIds: [],
      status: .planned,
      startedAt: nil,
      finishedAt: nil,
      loggedMinutes: 0,
      createdAt: now,
      updatedAt: now
    )
    await mutateLocalData(failureTitle: "The focus time could not be booked") { repositories in
      try repositories.focusBlocks.save(block)
    }
  }

  /// Starts a planned block now, moving its slot to the actual start. Any other session finishes first.
  func startFocusBlock(id: String, now: Date = Date()) async {
    guard let block = focusBlocks.first(where: { $0.id == id }), block.status == .planned else { return }
    await begin(block, title: block.title, minutes: block.plannedMinutes, goalId: block.goalId, now: now)
  }

  static let focusLengthDefaultsKey = "serenity.focus.lastMinutes"
  static let focusLengthRange = 5...240

  /// The length the last session was started with, so a one-step start runs your usual length.
  /// Nil means no set length.
  static var lastFocusMinutes: Int? {
    get {
      guard UserDefaults.standard.object(forKey: focusLengthDefaultsKey) != nil else { return 50 }
      let stored = UserDefaults.standard.integer(forKey: focusLengthDefaultsKey)
      return stored == 0 ? nil : min(max(stored, focusLengthRange.lowerBound), focusLengthRange.upperBound)
    }
    set { UserDefaults.standard.set(newValue ?? 0, forKey: focusLengthDefaultsKey) }
  }

  /// Starts a session named for what it is on, for `minutes` or with no set length when nil. A block
  /// planned around now is started with these details instead of opening a second one beside it.
  func startFocus(
    title: String,
    minutes: Int?,
    goalId: String?,
    taskId: String? = nil,
    journalEntryId: String? = nil,
    now: Date = Date()
  ) async {
    Self.lastFocusMinutes = minutes.map { min(max($0, Self.focusLengthRange.lowerBound), Self.focusLengthRange.upperBound) }
    let base = plannedFocusBlockNearby(now: now) ?? FocusBlockEntity(
      id: UUID().uuidString,
      title: "",
      start: now,
      end: now,
      goalId: nil,
      taskIds: [],
      status: .planned,
      startedAt: nil,
      finishedAt: nil,
      loggedMinutes: 0,
      createdAt: now,
      updatedAt: now
    )
    var linked = base
    if let taskId { linked.taskIds = [taskId] }
    if let journalEntryId { linked.journalEntryId = journalEntryId }
    let length = minutes.map { Double(min(max($0, Self.focusLengthRange.lowerBound), Self.focusLengthRange.upperBound)) }
    await begin(linked, title: title, minutes: length, goalId: goalId, now: now)
  }

  /// Starts a session on `task` at the last length used.
  func startFocus(on task: TaskEntity, now: Date = Date()) async {
    await startFocus(title: task.title, minutes: Self.lastFocusMinutes, goalId: nil, taskId: task.id, now: now)
  }

  func isFocusing(onTask id: String) -> Bool {
    activeFocusBlock?.taskIds.contains(id) == true
  }

  private func begin(_ block: FocusBlockEntity, title: String, minutes: Double?, goalId: String?, now: Date) async {
    let previous = activeFocusBlock.flatMap { $0.id == block.id ? nil : finished($0, now: now) }
    var started = block
    started.title = Self.focusTitle(title)
    started.goalId = goalId
    started.start = now
    started.isOpenEnded = minutes == nil
    started.end = now.addingTimeInterval((minutes ?? 0) * 60)
    started.status = .running
    started.startedAt = now
    started.pausedAt = nil
    started.pausedSeconds = 0
    started.updatedAt = now
    let session = started
    await mutateLocalData(failureTitle: "The focus could not be started") { repositories in
      if let previous { try repositories.focusBlocks.save(previous) }
      try repositories.focusBlocks.save(session)
    }
    if let previous { await recordFocusOnTask(previous) }
  }

  /// Adds or takes time off a session with a set length, never below five minutes.
  func extendFocusBlock(id: String, byMinutes minutes: Int) async {
    guard var block = focusBlocks.first(where: { $0.id == id }), block.isActive, !block.isOpenEnded else { return }
    let planned = block.end.timeIntervalSince(block.start) - block.pausedSeconds
    let target = min(max(planned + Double(minutes) * 60, Double(Self.focusLengthRange.lowerBound) * 60), Double(Self.focusLengthRange.upperBound) * 60)
    block.end = block.end.addingTimeInterval(target - planned)
    block.updatedAt = Date()
    let changed = block
    await mutateLocalData(failureTitle: "The length could not be changed") { repositories in
      try repositories.focusBlocks.save(changed)
    }
  }

  func renameFocusBlock(id: String, title: String) async {
    guard var block = focusBlocks.first(where: { $0.id == id }) else { return }
    let newTitle = Self.focusTitle(title)
    guard newTitle != block.title else { return }
    block.title = newTitle
    block.updatedAt = Date()
    let renamed = block
    await mutateLocalData(failureTitle: "The focus could not be renamed") { repositories in
      try repositories.focusBlocks.save(renamed)
    }
    if renamed.status == .done { await recordFocusOnTask(renamed) }
  }

  /// Points a session at a task, or at none. A finished session's time moves with the link.
  func linkFocusBlock(id: String, toTask taskId: String?) async {
    guard var block = focusBlocks.first(where: { $0.id == id }) else { return }
    let previousTask = block.taskId
    guard previousTask != taskId else { return }
    block.taskIds = taskId.map { [$0] } ?? []
    block.updatedAt = Date()
    let linked = block
    await mutateLocalData(failureTitle: "The focus could not be linked") { repositories in
      try repositories.focusBlocks.save(linked)
    }
    if let previousTask { await removeFocusRecord(blockID: id, fromTask: previousTask) }
    if linked.status == .done { await recordFocusOnTask(linked) }
  }

  func linkFocusBlock(id: String, toJournalEntry entryId: String?) async {
    guard var block = focusBlocks.first(where: { $0.id == id }), block.journalEntryId != entryId else { return }
    block.journalEntryId = entryId
    block.updatedAt = Date()
    let linked = block
    await mutateLocalData(failureTitle: "The focus could not be linked") { repositories in
      try repositories.focusBlocks.save(linked)
    }
  }

  /// Writes a journal entry for a session and links the two. An empty title gets one written for it.
  @discardableResult
  func createJournalEntryForFocusBlock(id: String, title: String, content: String) async -> Bool {
    let before = Set(journalEntries.map(\.id))
    guard await createJournalEntry(title: title, content: content, mood: nil, tags: ["focus"]),
          let entry = journalEntries.first(where: { !before.contains($0.id) })
    else { return false }
    await linkFocusBlock(id: id, toJournalEntry: entry.id)
    return true
  }

  /// The editable parts of a focus block. Which ones apply depends on where the session is.
  struct FocusBlockEdit: Equatable {
    var title: String
    var goalId: String?
    /// Planned blocks only.
    var start: Date
    /// Planned blocks only.
    var minutes: Int
    /// Finished sessions only.
    var loggedMinutes: Double

    init(block: FocusBlockEntity) {
      title = block.title == "Focus" ? "" : block.title
      goalId = block.goalId
      start = block.start
      minutes = Int(block.plannedMinutes.rounded())
      loggedMinutes = block.loggedMinutes.rounded()
    }
  }

  /// Saves an edit. A finished session's corrected minutes carry through to its linked task.
  func editFocusBlock(id: String, _ edit: FocusBlockEdit) async {
    guard var block = focusBlocks.first(where: { $0.id == id }) else { return }
    block.title = Self.focusTitle(edit.title)
    block.goalId = edit.goalId
    switch block.status {
    case .planned:
      let minutes = min(max(edit.minutes, Self.focusLengthRange.lowerBound), Self.focusLengthRange.upperBound)
      block.start = edit.start
      block.end = edit.start.addingTimeInterval(Double(minutes) * 60)
    case .done:
      block.loggedMinutes = min(max(edit.loggedMinutes, 0), Self.maximumFocusMinutes)
      block.end = (block.startedAt ?? block.start).addingTimeInterval(block.loggedMinutes * 60 + block.pausedSeconds)
    case .running, .paused:
      break
    }
    block.updatedAt = Date()
    let edited = block
    await mutateLocalData(failureTitle: "The focus could not be saved") { repositories in
      try repositories.focusBlocks.save(edited)
    }
    if edited.status == .done { await recordFocusOnTask(edited) }
  }

  /// What a session is linked to, for a one-line caption on the plan.
  func focusLinkSummary(for block: FocusBlockEntity) -> String? {
    let task = block.taskId.flatMap { id in tasks.first { $0.id == id } }?.title
    let entry = block.journalEntryId.flatMap { id in journalEntries.first { $0.id == id } }.map { $0.title ?? "Journal entry" }
    let parts = [task, entry].compactMap { $0 }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  /// Finished focus time spent on a task, in minutes.
  func focusMinutes(onTask taskId: String) -> Double {
    focusBlocks.filter { $0.status == .done && $0.taskId == taskId }.reduce(0) { $0 + $1.loggedMinutes }
  }

  func focusMinutes(onJournalEntry entryId: String) -> Double {
    focusBlocks.filter { $0.status == .done && $0.journalEntryId == entryId }.reduce(0) { $0 + $1.loggedMinutes }
  }

  static func focusActivityID(blockID: String) -> String {
    "focus-\(blockID)"
  }

  /// One line per session in the task's history, replaced rather than duplicated when it changes.
  private func recordFocusOnTask(_ block: FocusBlockEntity) async {
    guard block.status == .done, let taskId = block.taskId, tasks.contains(where: { $0.id == taskId }) else { return }
    let activityID = Self.focusActivityID(blockID: block.id)
    let duration = TodayBriefing.durationText(minutes: block.loggedMinutes)
    let text = block.title == "Focus" ? "Focused \(duration)" : "Focused \(duration) · \(block.title)"
    await adjustTask(id: taskId) { task in
      task.activity.removeAll { $0.id == activityID }
      task.activity.append(TaskActivityEntry(id: activityID, kind: .event, text: text, createdAt: block.finishedAt ?? block.end))
      task.activity.sort { $0.createdAt < $1.createdAt }
    }
  }

  private func removeFocusRecord(blockID: String, fromTask taskId: String) async {
    let activityID = Self.focusActivityID(blockID: blockID)
    guard tasks.first(where: { $0.id == taskId })?.activity.contains(where: { $0.id == activityID }) == true else { return }
    await adjustTask(id: taskId) { $0.activity.removeAll { $0.id == activityID } }
  }

  func pauseFocusBlock(id: String, now: Date = Date()) async {
    guard var block = focusBlocks.first(where: { $0.id == id }), block.status == .running else { return }
    block.status = .paused
    block.pausedAt = now
    block.updatedAt = now
    let paused = block
    await mutateLocalData(failureTitle: "The focus could not be paused") { repositories in
      try repositories.focusBlocks.save(paused)
    }
  }

  /// Resuming pushes the block's end back by the pause, so the plan shows when it will really finish.
  func resumeFocusBlock(id: String, now: Date = Date()) async {
    guard var block = focusBlocks.first(where: { $0.id == id }), block.status == .paused, let pausedAt = block.pausedAt else { return }
    let pause = max(now.timeIntervalSince(pausedAt), 0)
    block.pausedSeconds += pause
    block.pausedAt = nil
    block.end = block.end.addingTimeInterval(pause)
    block.status = .running
    block.updatedAt = now
    let resumed = block
    await mutateLocalData(failureTitle: "The focus could not go on") { repositories in
      try repositories.focusBlocks.save(resumed)
    }
  }

  func finishFocusBlock(id: String, now: Date = Date()) async {
    guard let block = focusBlocks.first(where: { $0.id == id }), block.isActive else { return }
    let done = finished(block, now: now)
    await mutateLocalData(failureTitle: "The focus could not be finished") { repositories in
      try repositories.focusBlocks.save(done)
    }
    await recordFocusOnTask(done)
  }

  /// Deletes a session and offers to bring it back for a few seconds.
  func deleteFocusBlock(id: String) async {
    guard let deleted = focusBlocks.first(where: { $0.id == id }) else { return }
    await mutateLocalData(failureTitle: "The focus could not be deleted") { repositories in
      try repositories.focusBlocks.delete(id: id)
    }
    if let taskId = deleted.taskId { await removeFocusRecord(blockID: id, fromTask: taskId) }
    offerUndo(deleted.status == .planned ? "Planned focus deleted" : "Session deleted") { [weak self] in
      await self?.restoreFocusBlock(deleted)
    }
  }

  /// Puts a deleted session back as it was, its task line included. A running one keeps its clock.
  func restoreFocusBlock(_ block: FocusBlockEntity) async {
    var restored = block
    if restored.isActive, activeFocusBlock != nil {
      restored = finished(restored, now: Date())
    }
    let saved = restored
    await mutateLocalData(failureTitle: "The focus could not be brought back") { repositories in
      try repositories.focusBlocks.save(saved)
    }
    await recordFocusOnTask(saved)
  }

  /// A session this young was most likely started by mistake, so deleting it skips the question.
  static let quickDeleteSeconds: Double = 60

  static func focusTitle(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? "Focus" : trimmed
  }

  /// Logs only focused time: pauses are left out, and a session left running is capped.
  private func finished(_ block: FocusBlockEntity, now: Date) -> FocusBlockEntity {
    var done = block
    done.loggedMinutes = min(block.activeSeconds(at: now) / 60, Self.maximumFocusMinutes)
    done.status = .done
    done.finishedAt = now
    if let pausedAt = block.pausedAt {
      done.pausedSeconds += max(now.timeIntervalSince(pausedAt), 0)
      done.pausedAt = nil
    }
    done.end = min(now, (block.startedAt ?? block.start).addingTimeInterval(done.loggedMinutes * 60 + done.pausedSeconds))
    done.updatedAt = now
    return done
  }

  /// Routines and focus blocks only live in the local database; other backends get none.
  private func fetchWeeklyReviews() async throws -> [WeeklyReviewEntity] {
    guard settings.backendProfile == .sqliteLocal else { return [] }
    return try await requireSQLiteCoreRepositories().weeklyReviews.fetchAll()
  }

  func weeklyRecapInputs() -> WeeklyRecapInputs {
    WeeklyRecapInputs(
      tasks: tasks,
      projects: projects,
      focusBlocks: focusBlocks,
      routines: routines,
      routineChecks: routineChecks,
      goals: goals,
      journalEntries: reviewUsesJournal ? journalEntries : [],
      useJournal: reviewUsesJournal,
      feedback: weeklyReviews.flatMap(\.payload.feedback)
    )
  }

  func weeklyRecap(weekStart: Date, now: Date = Date()) -> WeeklyRecap {
    WeeklyRecap.build(inputs: weeklyRecapInputs(), weekStart: weekStart, now: now)
  }

  /// Serenity's findings, rewritten and added to by the AI provider when one is set. Anything the
  /// reply cites that wasn't sent, or any failure, leaves Serenity's own text.
  func enrichWeeklyFindings(_ recap: WeeklyRecap, now: Date = Date()) async -> (findings: [WeeklyFinding], writtenByModel: Bool) {
    let inputs = weeklyRecapInputs()
    let input = WeeklyReviewWriter.input(recap: recap, inputs: inputs, now: now)
    do {
      let prompt = try WeeklyReviewWriter.userPrompt(input)
      guard let reply = try await aiWorkflowService.writeWeeklyReview(userPrompt: prompt) else {
        return (recap.findings, false)
      }
      let result = try WeeklyReviewWriter.merge(
        responseText: reply,
        input: input,
        userPrompt: prompt,
        deterministic: recap.findings,
        feedback: inputs.feedback,
        hasHistory: recap.hasPatterns,
        weekStart: recap.weekStart,
        nextWeekday: WeeklyReview.nextWeekday(after: now)
      )
      for reason in result.rejected {
        AppLogger.info("Weekly review: dropped model output, \(reason)")
      }
      await refreshAIWorkflows()
      return (result.findings, result.rewritten + result.added > 0)
    } catch {
      AppLogger.error("Weekly review: kept Serenity's findings, the model call failed: \(error.localizedDescription)")
      return (recap.findings, false)
    }
  }

  func weeklyReview(forWeek weekKey: String) -> WeeklyReviewEntity? {
    weeklyReviews.first { $0.weekKey == weekKey }
  }

  /// Saves a review, keeping the newest-first order, and sends it to iCloud.
  @discardableResult
  func saveWeeklyReview(_ review: WeeklyReviewEntity, now: Date = Date()) async -> Bool {
    var review = review
    review.updatedAt = now
    guard settings.backendProfile == .sqliteLocal else {
      showError(title: "The review could not be saved", message: Self.routinesNeedLocalStorageMessage)
      return false
    }
    do {
      let repositories = try await requireSQLiteCoreRepositories()
      try repositories.weeklyReviews.save(review)
      weeklyReviews.removeAll { $0.id == review.id }
      weeklyReviews.append(review)
      weeklyReviews.sort { $0.weekStart > $1.weekStart }
      triggerICloudSync()
      return true
    } catch {
      showError(title: "The review could not be saved", message: error.localizedDescription)
      return false
    }
  }

  private func fetchRoutineData() async throws -> (routines: [RoutineEntity], checks: [RoutineCheckEntity], focusBlocks: [FocusBlockEntity]) {
    guard settings.backendProfile == .sqliteLocal else { return ([], [], []) }
    let repositories = try await requireSQLiteCoreRepositories()
    return (try repositories.routines.fetchAll(), try repositories.routineChecks.fetchAll(), try repositories.focusBlocks.fetchAll())
  }

  func setGlobalSearchQuery(_ query: String) {
    globalSearchQuery = query

    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      globalSearchResults = []
      return
    }

    let lowercasedTerms = trimmed.lowercased().split(separator: " ").map(String.init)

    let scored = globalSearchDocuments.compactMap { document -> (GlobalSearchResult, Int)? in
      let combined = "\(document.title) \(document.body)".lowercased()
      let matchCount = lowercasedTerms.reduce(into: 0) { count, term in
        if combined.contains(term) {
          count += 1
        }
      }

      guard matchCount == lowercasedTerms.count else {
        return nil
      }

      let score = (document.title.lowercased().contains(trimmed.lowercased()) ? 10 : 0) + matchCount
      let result = GlobalSearchResult(
        type: document.type,
        entityID: document.entityID,
        title: document.title,
        subtitle: document.body,
        updatedAt: document.updatedAt
      )

      return (result, score)
    }

    globalSearchResults = scored
      .sorted { lhs, rhs in
        if lhs.1 == rhs.1 {
          return lhs.0.updatedAt > rhs.0.updatedAt
        }

        return lhs.1 > rhs.1
      }
      .map(\.0)
  }

  func refreshDatabaseManagement() async {
    var lines: [String] = []
    lines.append("Active backend: \(backendSelectionState.activeProfile.title)")
    lines.append("Tasks: \(tasks.count)")
    lines.append("Projects: \(projects.count)")
    lines.append("Journal entries: \(journalEntries.count)")
    lines.append("Goals: \(goals.count)")

    if let backup = lastDatabaseBackupPath {
      lines.append("Last backup: \(backup)")
    }

    if let export = lastDatabaseExportPath {
      lines.append("Last export: \(export)")
    }

    do {
      lines.append("SQLite path: \(try sqliteBackendAdapter.currentDatabasePath())")
      lines.append("Integrity check: \(databaseIntegrityCheckResult)")
    } catch {
      lines.append("SQLite diagnostics unavailable: \(error.localizedDescription)")
    }

    databaseManagementLines = lines
  }

  func runDatabaseIntegrityCheck() async {
    do {
      databaseIntegrityCheckResult = try sqliteBackendAdapter.runQuickIntegrityCheck()
      showToast(databaseIntegrityCheckResult.lowercased() == "ok" ? "Your data is sound" : "Something is damaged: \(databaseIntegrityCheckResult)")
    } catch {
      databaseIntegrityCheckResult = "failed"
      showError(title: "The data could not be checked", message: error.localizedDescription)
    }

    await refreshDatabaseManagement()
  }

  func createDatabaseBackup() async {
    do {
      _ = try await requireSQLiteCoreRepositories()
      let summary = try sqliteBackendAdapter.createBackup()
      lastDatabaseBackupPath = summary.backupPath
      showToast("Backup created")
    } catch {
      showError(title: "Backup failed", message: error.localizedDescription)
    }

    await refreshDatabaseManagement()
  }

  func exportCoreDataSnapshot() async {
    let snapshot = CoreDataExportSnapshot(
      exportedAt: Date(),
      backend: settings.backendProfile.rawValue,
      tasks: tasks.map { task in
        TaskExportItem(
          id: task.id,
          title: task.title,
          description: task.description,
          completed: task.completed,
          completedAt: task.completedAt,
          priority: task.priority.rawValue,
          dueDate: task.dueDate,
          projectId: task.projectId,
          tags: task.tags,
          subtasks: task.subtasks.map { subtask in
            TaskExportSubtask(
              id: subtask.id,
              title: subtask.title,
              completed: subtask.completed,
              order: subtask.order
            )
          },
          createdAt: task.createdAt,
          updatedAt: task.updatedAt
        )
      },
      projects: projects.map { project in
        ProjectExportItem(
          id: project.id,
          name: project.name,
          description: project.description,
          color: project.color,
          icon: project.icon,
          archived: project.archived,
          createdAt: project.createdAt,
          updatedAt: project.updatedAt
        )
      },
      journalEntries: journalEntries.map { entry in
        JournalExportItem(
          id: entry.id,
          title: entry.title,
          content: entry.content,
          date: entry.date,
          tags: entry.tags,
          pinned: entry.pinned,
          mood: entry.mood?.rawValue,
          createdAt: entry.createdAt,
          updatedAt: entry.updatedAt
        )
      },
      goals: goals.map { goal in
        GoalExportItem(
          id: goal.id,
          title: goal.title,
          description: goal.description,
          type: goal.type.rawValue,
          status: goal.status.rawValue,
          priority: goal.priority.rawValue,
          progressCurrent: goal.progress.current,
          progressTarget: goal.progress.target,
          progressPercentage: goal.progress.percentage,
          progressCompleted: goal.progress.isCompleted,
          createdAt: goal.createdAt,
          updatedAt: goal.updatedAt
        )
      }
    )

    do {
      let applicationSupportDirectory = try FileManager.default.url(
        for: .applicationSupportDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
      )
      let exportsDirectory = applicationSupportDirectory
        .appendingPathComponent("Serenity", isDirectory: true)
        .appendingPathComponent("exports", isDirectory: true)
      try FileManager.default.createDirectory(at: exportsDirectory, withIntermediateDirectories: true)

      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.timeZone = TimeZone(secondsFromGMT: 0)
      formatter.dateFormat = "yyyyMMdd-HHmmss"

      let filename = "serenity-export-\(formatter.string(from: Date())).json"
      let destination = exportsDirectory.appendingPathComponent(filename)

      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      encoder.dateEncodingStrategy = .iso8601

      let data = try encoder.encode(snapshot)
      try data.write(to: destination, options: .atomic)
      lastDatabaseExportPath = destination.path
      showToast("Data export complete")
    } catch {
      showError(title: "Export failed", message: error.localizedDescription)
    }

    await refreshDatabaseManagement()
  }

  func refreshBackendDiagnostics() async {
    var lines: [String] = []
    let active = backendSelectionState.activeProfile

    lines.append("Active profile: \(active.title)")
    lines.append("Validation: \(validationState(for: active).message)")

    if let lastValidated = backendSelectionState.lastValidatedAt[active] {
      lines.append("Last validation: \(Self.backendDiagnosticsDateFormatter.string(from: lastValidated))")
    } else {
      lines.append("Last validation: never")
    }

    do {
      let sqlite = try sqliteBackendAdapter.diagnostics()
      lines.append("SQLite path: \(sqlite.databasePath)")
      lines.append("SQLite bootstrapped: \(sqlite.isBootstrapped ? "yes" : "no")")
    } catch {
      lines.append("SQLite diagnostics error: \(error.localizedDescription)")
    }

    if let serenityCloudAdapter {
      let cloud = serenityCloudAdapter.diagnostics()
      lines.append("Cloud base URL: \(cloud.baseURL)")
      lines.append("Cloud access token configured: \(cloud.hasAccessToken ? "yes" : "no")")
      if let lastHealthyAt = cloud.lastHealthyAt {
        lines.append("Cloud last healthy: \(Self.backendDiagnosticsDateFormatter.string(from: lastHealthyAt))")
      }
    } else {
      lines.append("Cloud adapter: not configured")
    }

    if let externalPostgresAdapter {
      let postgres = externalPostgresAdapter.diagnostics()
      lines.append("PostgreSQL endpoint: \(postgres.host):\(postgres.port) / \(postgres.database)")
      lines.append("PostgreSQL user: \(postgres.username)")
      lines.append("PostgreSQL SSL mode: \(postgres.sslMode)")
      if let lastHealthyAt = postgres.lastHealthyAt {
        lines.append("PostgreSQL last healthy: \(Self.backendDiagnosticsDateFormatter.string(from: lastHealthyAt))")
      }
    } else {
      lines.append("PostgreSQL adapter: not configured")
    }

    backendDiagnosticsLines = lines
  }

  private func rebuildGlobalSearchIndex() {
    var documents: [GlobalSearchDocument] = []

    documents += tasks.map { task in
      GlobalSearchDocument(
        type: .task,
        entityID: task.id,
        title: task.title,
        body: [task.description ?? "", TaskLength.shownTags(task.tags).joined(separator: " "), task.subtasks.map(\.title).joined(separator: " ")]
          .joined(separator: " "),
        updatedAt: task.updatedAt
      )
    }

    documents += projects.map { project in
      GlobalSearchDocument(
        type: .project,
        entityID: project.id,
        title: project.name,
        body: [project.description ?? "", project.color].joined(separator: " "),
        updatedAt: project.updatedAt
      )
    }

    documents += journalEntries.map { entry in
      GlobalSearchDocument(
        type: .journal,
        entityID: entry.id,
        title: entry.title ?? "Journal Entry",
        body: [entry.content, entry.tags.joined(separator: " ")].joined(separator: " "),
        updatedAt: entry.updatedAt
      )
    }

    documents += goals.map { goal in
      GlobalSearchDocument(
        type: .goal,
        entityID: goal.id,
        title: goal.title,
        body: [goal.description ?? "", goal.type.rawValue, goal.status.rawValue].joined(separator: " "),
        updatedAt: goal.updatedAt
      )
    }

    globalSearchDocuments = documents
  }

  func requireSQLiteCoreRepositories() async throws -> GRDBCoreRepositorySet {
    if let sqliteCoreRepositories {
      return sqliteCoreRepositories
    }

    let summary = try await sqliteBackendAdapter.bootstrap()
    let repositories = try sqliteBackendAdapter.makeCoreRepositories()
    sqliteCoreRepositories = repositories
    await installICloudSyncEngine(using: repositories)

    if case .ready = databaseBootstrapState {
      // Already reflected by an explicit bootstrap call.
    } else {
      databaseBootstrapState = .ready(path: summary.databasePath, appliedCount: summary.appliedMigrations.count)
    }

    guard let sqliteCoreRepositories else {
      throw CoreWorkflowError.unavailableBackend("Could not initialize SQLite repositories")
    }

    return sqliteCoreRepositories
  }

  // MARK: - iCloud sync

  /// Builds the iCloud sync engine on first access to a repository set and
  /// kicks off an initial round-trip in the background. Idempotent — calling
  /// it twice with the same set is a no-op.
  ///
  /// Skipped under XCTest because the test binary is unsigned and lacks the
  /// CloudKit entitlement; talking to the CloudKit XPC service from a detached
  /// task would crash the test process at teardown.
  private func installICloudSyncEngine(using repositories: GRDBCoreRepositorySet) async {
    guard iCloudSyncEngine == nil else { return }
    guard !Self.isRunningUnderXCTest else { return }

    await aiWorkflowService.configureCloudSync(pendingStore: repositories.pendingSyncChanges)

    let aiRepositories: GRDBAIRepositorySet
    do {
      aiRepositories = try sqliteBackendAdapter.makeAIRepositories(pendingStore: repositories.pendingSyncChanges)
      try CloudSyncInitialExporter(
        coreRepositories: repositories,
        aiRepositories: aiRepositories
      ).enqueueIfNeeded()
    } catch {
      AppLogger.error("iCloudSync: failed to prepare sync repositories: \(error.localizedDescription)")
      return
    }

    guard let standupRepository = aiRepositories.standups as? SyncAwareStandupRepository else {
      AppLogger.error("iCloudSync: AI repositories were not sync-aware.")
      return
    }

    let exporter = CloudSyncInitialExporter(coreRepositories: repositories, aiRepositories: aiRepositories)
    let engine = ICloudSyncEngine(
      pendingStore: repositories.pendingSyncChanges,
      stateStore: repositories.cloudSyncState,
      recordStore: repositories.cloudSyncRecords,
      recordKinds: [
        TaskSyncRecordKind(repository: repositories.tasks),
        ProjectSyncRecordKind(repository: repositories.projects),
        JournalEntrySyncRecordKind(repository: repositories.journal),
        GoalSyncRecordKind(repository: repositories.goals),
        RoutineSyncRecordKind(repository: repositories.routines),
        RoutineCheckSyncRecordKind(repository: repositories.routineChecks),
        FocusBlockSyncRecordKind(repository: repositories.focusBlocks),
        WeeklyReviewSyncRecordKind(repository: repositories.weeklyReviews),
        WorkoutSyncRecordKind(repository: repositories.workouts),
        StandupSyncRecordKind(repository: standupRepository),
      ],
      stateUpdate: { [weak self] state in
        Task { @MainActor [weak self] in
          self?.noteSync(state)
        }
      },
      changesApplied: { [weak self] applied in
        Task { @MainActor [weak self] in
          await self?.reloadAfterICloudPull(entityTypes: Set(applied.keys))
        }
      },
      zoneReset: {
        // The engine has cleared the "exported" flag, so this queues every local record again.
        try exporter.enqueueIfNeeded()
      },
      logger: { message in
        AppLogger.info("iCloudSync: \(message)")
      }
    )
    iCloudSyncEngine = engine

    // Initial pass picks up anything queued before the engine existed plus
    // any remote changes that landed while we were offline.
    triggerICloudSync()
  }

  /// Pulled records are already in SQLite; reloading the affected collections puts them on screen,
  /// and later edits start from the pulled copy instead of reverting it.
  func reloadAfterICloudPull(entityTypes: Set<String>) async {
    let core: Set<String> = [
      SyncEntityType.task,
      SyncEntityType.project,
      SyncEntityType.journalEntry,
      SyncEntityType.goal,
      SyncEntityType.routine,
      SyncEntityType.routineCheck,
      SyncEntityType.focusBlock,
      SyncEntityType.weeklyReview,
      SyncEntityType.workout,
    ]
    if !entityTypes.isDisjoint(with: core) {
      await refreshCoreWorkflowData()
    }
    if !entityTypes.isSubset(of: core) {
      await refreshAIWorkflows()
    }
  }

  /// Fire-and-forget kick to the engine. A call made mid-sync queues one more pass, so calling
  /// this from many save/delete sites is fine.
  func triggerICloudSync() {
    guard let engine = iCloudSyncEngine else { return }
    Task.detached(priority: .utility) {
      await engine.sync()
    }
  }

  /// True when the host process has loaded XCTest (SPM `xctest` runner or
  /// Xcode test bundle). Used to gate features that talk to system XPC
  /// services we can't reach from an unsigned test binary.
  private static let isRunningUnderXCTest: Bool = NSClassFromString("XCTestCase") != nil

  /// Called from the app delegate when CloudKit delivers a silent push for
  /// the SerenityZone subscription.
  func handleICloudRemoteNotification() {
    triggerICloudSync()
  }

  private func fetchTasks() async throws -> [TaskEntity] {
    switch settings.backendProfile {
    case .sqliteLocal:
      let repositories = try await requireSQLiteCoreRepositories()
      return try repositories.tasks.fetchAll()
    case .serenityCloud:
      guard let serenityCloudAdapter else {
        throw CoreWorkflowError.unavailableBackend("Serenity Cloud adapter is not configured")
      }
      return try await serenityCloudAdapter.listTasks()
    case .externalPostgres:
      guard let externalPostgresAdapter else {
        throw CoreWorkflowError.unavailableBackend("External PostgreSQL adapter is not configured")
      }
      return try await externalPostgresAdapter.listTasks()
    }
  }

  func createTask(_ task: TaskEntity) async throws {
    switch settings.backendProfile {
    case .sqliteLocal:
      let repositories = try await requireSQLiteCoreRepositories()
      try repositories.tasks.save(task)
      triggerICloudSync()
    case .serenityCloud:
      guard let serenityCloudAdapter else {
        throw CoreWorkflowError.unavailableBackend("Serenity Cloud adapter is not configured")
      }
      _ = try await serenityCloudAdapter.createTask(task)
    case .externalPostgres:
      guard let externalPostgresAdapter else {
        throw CoreWorkflowError.unavailableBackend("External PostgreSQL adapter is not configured")
      }
      _ = try await externalPostgresAdapter.createTask(task)
    }
  }

  /// `recordsHistory` is off only when Undo puts a task back, so taking a change back leaves no trace of it.
  func saveTask(_ task: TaskEntity, recordsHistory: Bool = true) async throws {
    let task = recordsHistory ? recordingActivity(for: task) : task

    switch settings.backendProfile {
    case .sqliteLocal:
      let repositories = try await requireSQLiteCoreRepositories()
      try repositories.tasks.save(task)
      triggerICloudSync()
    case .serenityCloud:
      guard let serenityCloudAdapter else {
        throw CoreWorkflowError.unavailableBackend("Serenity Cloud adapter is not configured")
      }
      _ = try await serenityCloudAdapter.updateTask(task)
    case .externalPostgres:
      guard let externalPostgresAdapter else {
        throw CoreWorkflowError.unavailableBackend("External PostgreSQL adapter is not configured")
      }
      _ = try await externalPostgresAdapter.updateTask(task)
    }
  }

  /// Every task write funnels through `saveTask`, so this is the one place that
  /// has both the old and the new task — and the only place events get logged.
  private func recordingActivity(for task: TaskEntity) -> TaskEntity {
    guard let previous = tasks.first(where: { $0.id == task.id }) else { return task }

    let names = Dictionary(projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    let events = TaskActivityRecorder.events(from: previous, to: task, projectNames: names)
    guard !events.isEmpty else { return task }

    var recorded = task
    recorded.activity.append(contentsOf: events)
    return recorded
  }

  func deleteTask(id: String, in profile: BackendProfile) async throws {
    switch profile {
    case .sqliteLocal:
      let repositories = try await requireSQLiteCoreRepositories()
      try repositories.tasks.delete(id: id)
      triggerICloudSync()
    case .serenityCloud:
      guard let serenityCloudAdapter else {
        throw CoreWorkflowError.unavailableBackend("Serenity Cloud adapter is not configured")
      }
      try await serenityCloudAdapter.deleteTask(id: id)
    case .externalPostgres:
      guard let externalPostgresAdapter else {
        throw CoreWorkflowError.unavailableBackend("External PostgreSQL adapter is not configured")
      }
      try await externalPostgresAdapter.deleteTask(id: id)
    }
  }

  private func fetchProjects() async throws -> [ProjectEntity] {
    switch settings.backendProfile {
    case .sqliteLocal:
      let repositories = try await requireSQLiteCoreRepositories()
      return try repositories.projects.fetchAll(includeArchived: includeArchivedProjects)
    case .serenityCloud:
      guard let serenityCloudAdapter else {
        throw CoreWorkflowError.unavailableBackend("Serenity Cloud adapter is not configured")
      }
      return try await serenityCloudAdapter.listProjects()
    case .externalPostgres:
      guard let externalPostgresAdapter else {
        throw CoreWorkflowError.unavailableBackend("External PostgreSQL adapter is not configured")
      }
      let projects = try await externalPostgresAdapter.listProjects()
      if includeArchivedProjects {
        return projects
      }
      return projects.filter { !$0.archived }
    }
  }

  func createProject(_ project: ProjectEntity) async throws {
    switch settings.backendProfile {
    case .sqliteLocal:
      let repositories = try await requireSQLiteCoreRepositories()
      try repositories.projects.save(project)
      triggerICloudSync()
    case .serenityCloud:
      guard let serenityCloudAdapter else {
        throw CoreWorkflowError.unavailableBackend("Serenity Cloud adapter is not configured")
      }
      _ = try await serenityCloudAdapter.createProject(project)
    case .externalPostgres:
      guard let externalPostgresAdapter else {
        throw CoreWorkflowError.unavailableBackend("External PostgreSQL adapter is not configured")
      }
      _ = try await externalPostgresAdapter.createProject(project)
    }
  }

  func saveProject(_ project: ProjectEntity) async throws {
    switch settings.backendProfile {
    case .sqliteLocal:
      let repositories = try await requireSQLiteCoreRepositories()
      try repositories.projects.save(project)
      triggerICloudSync()
    case .serenityCloud:
      guard let serenityCloudAdapter else {
        throw CoreWorkflowError.unavailableBackend("Serenity Cloud adapter is not configured")
      }
      _ = try await serenityCloudAdapter.updateProject(project)
    case .externalPostgres:
      guard let externalPostgresAdapter else {
        throw CoreWorkflowError.unavailableBackend("External PostgreSQL adapter is not configured")
      }
      _ = try await externalPostgresAdapter.updateProject(project)
    }
  }

  func deleteProject(id: String, in profile: BackendProfile) async throws {
    switch profile {
    case .sqliteLocal:
      let repositories = try await requireSQLiteCoreRepositories()
      try repositories.projects.delete(id: id)
      triggerICloudSync()
    case .serenityCloud:
      guard let serenityCloudAdapter else {
        throw CoreWorkflowError.unavailableBackend("Serenity Cloud adapter is not configured")
      }
      try await serenityCloudAdapter.deleteProject(id: id)
    case .externalPostgres:
      guard let externalPostgresAdapter else {
        throw CoreWorkflowError.unavailableBackend("External PostgreSQL adapter is not configured")
      }
      try await externalPostgresAdapter.deleteProject(id: id)
    }
  }

  private func fetchJournalEntries() async throws -> [JournalEntryEntity] {
    switch settings.backendProfile {
    case .sqliteLocal:
      let repositories = try await requireSQLiteCoreRepositories()
      if journalDateRangeEnabled {
        let range = DateInterval(start: min(journalRangeStartDate, journalRangeEndDate), end: max(journalRangeStartDate, journalRangeEndDate))
        return try repositories.journal.fetch(in: range)
      }

      return try repositories.journal.fetchAll()
    case .serenityCloud:
      guard let serenityCloudAdapter else {
        throw CoreWorkflowError.unavailableBackend("Serenity Cloud adapter is not configured")
      }
      return try await serenityCloudAdapter.listJournalEntries()
    case .externalPostgres:
      guard let externalPostgresAdapter else {
        throw CoreWorkflowError.unavailableBackend("External PostgreSQL adapter is not configured")
      }
      let entries = try await externalPostgresAdapter.listJournalEntries()
      if journalDateRangeEnabled {
        let start = min(journalRangeStartDate, journalRangeEndDate)
        let end = max(journalRangeStartDate, journalRangeEndDate)
        return entries.filter { $0.date >= start && $0.date <= end }
      }
      return entries
    }
  }

  func createJournalEntry(_ entry: JournalEntryEntity) async throws {
    switch settings.backendProfile {
    case .sqliteLocal:
      let repositories = try await requireSQLiteCoreRepositories()
      try repositories.journal.save(entry)
      triggerICloudSync()
    case .serenityCloud:
      guard let serenityCloudAdapter else {
        throw CoreWorkflowError.unavailableBackend("Serenity Cloud adapter is not configured")
      }
      _ = try await serenityCloudAdapter.createJournalEntry(entry)
    case .externalPostgres:
      guard let externalPostgresAdapter else {
        throw CoreWorkflowError.unavailableBackend("External PostgreSQL adapter is not configured")
      }
      _ = try await externalPostgresAdapter.createJournalEntry(entry)
    }
  }

  func saveJournalEntry(_ entry: JournalEntryEntity) async throws {
    switch settings.backendProfile {
    case .sqliteLocal:
      let repositories = try await requireSQLiteCoreRepositories()
      try repositories.journal.save(entry)
      triggerICloudSync()
    case .serenityCloud:
      guard let serenityCloudAdapter else {
        throw CoreWorkflowError.unavailableBackend("Serenity Cloud adapter is not configured")
      }
      _ = try await serenityCloudAdapter.updateJournalEntry(entry)
    case .externalPostgres:
      guard let externalPostgresAdapter else {
        throw CoreWorkflowError.unavailableBackend("External PostgreSQL adapter is not configured")
      }
      _ = try await externalPostgresAdapter.updateJournalEntry(entry)
    }
  }

  func deleteJournalEntry(id: String, in profile: BackendProfile) async throws {
    switch profile {
    case .sqliteLocal:
      let repositories = try await requireSQLiteCoreRepositories()
      try repositories.journal.delete(id: id)
      triggerICloudSync()
    case .serenityCloud:
      guard let serenityCloudAdapter else {
        throw CoreWorkflowError.unavailableBackend("Serenity Cloud adapter is not configured")
      }
      try await serenityCloudAdapter.deleteJournalEntry(id: id)
    case .externalPostgres:
      guard let externalPostgresAdapter else {
        throw CoreWorkflowError.unavailableBackend("External PostgreSQL adapter is not configured")
      }
      try await externalPostgresAdapter.deleteJournalEntry(id: id)
    }
  }

  private func fetchGoals() async throws -> [GoalEntity] {
    switch settings.backendProfile {
    case .sqliteLocal:
      let repositories = try await requireSQLiteCoreRepositories()
      return try repositories.goals.fetchAll()
    case .serenityCloud:
      guard let serenityCloudAdapter else {
        throw CoreWorkflowError.unavailableBackend("Serenity Cloud adapter is not configured")
      }
      return try await serenityCloudAdapter.listGoals()
    case .externalPostgres:
      guard let externalPostgresAdapter else {
        throw CoreWorkflowError.unavailableBackend("External PostgreSQL adapter is not configured")
      }
      return try await externalPostgresAdapter.listGoals()
    }
  }

  func createGoal(_ goal: GoalEntity) async throws {
    switch settings.backendProfile {
    case .sqliteLocal:
      let repositories = try await requireSQLiteCoreRepositories()
      try repositories.goals.save(goal)
      triggerICloudSync()
    case .serenityCloud:
      guard let serenityCloudAdapter else {
        throw CoreWorkflowError.unavailableBackend("Serenity Cloud adapter is not configured")
      }
      _ = try await serenityCloudAdapter.createGoal(goal)
    case .externalPostgres:
      guard let externalPostgresAdapter else {
        throw CoreWorkflowError.unavailableBackend("External PostgreSQL adapter is not configured")
      }
      _ = try await externalPostgresAdapter.createGoal(goal)
    }
  }

  func saveGoal(_ goal: GoalEntity) async throws {
    switch settings.backendProfile {
    case .sqliteLocal:
      let repositories = try await requireSQLiteCoreRepositories()
      try repositories.goals.save(goal)
      triggerICloudSync()
    case .serenityCloud:
      guard let serenityCloudAdapter else {
        throw CoreWorkflowError.unavailableBackend("Serenity Cloud adapter is not configured")
      }
      _ = try await serenityCloudAdapter.updateGoal(goal)
    case .externalPostgres:
      guard let externalPostgresAdapter else {
        throw CoreWorkflowError.unavailableBackend("External PostgreSQL adapter is not configured")
      }
      _ = try await externalPostgresAdapter.updateGoal(goal)
    }
  }

  func deleteGoal(id: String, in profile: BackendProfile) async throws {
    switch profile {
    case .sqliteLocal:
      let repositories = try await requireSQLiteCoreRepositories()
      try repositories.goals.delete(id: id)
      triggerICloudSync()
    case .serenityCloud:
      guard let serenityCloudAdapter else {
        throw CoreWorkflowError.unavailableBackend("Serenity Cloud adapter is not configured")
      }
      try await serenityCloudAdapter.deleteGoal(id: id)
    case .externalPostgres:
      guard let externalPostgresAdapter else {
        throw CoreWorkflowError.unavailableBackend("External PostgreSQL adapter is not configured")
      }
      try await externalPostgresAdapter.deleteGoal(id: id)
    }
  }

  private static let backendDiagnosticsDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .medium
    return formatter
  }()

  private func assertRateLimit(for operation: SensitiveOperation, operationName: String) async -> Bool {
    let decision = await sensitiveOperationRateGuard.evaluate(operation)
    guard decision.allowed else {
      let retrySeconds = Int(decision.retryAfter.rounded(.up))
      let message = "\(operationName) is temporarily rate-limited. Try again in \(retrySeconds)s."
      showToast(message)
      await securityAuditService.record(
        eventType: .securityPolicy,
        severity: .warning,
        message: "Rate guard blocked operation",
        metadata: [
          "operation": operation.rawValue,
          "retryAfterSeconds": "\(retrySeconds)",
        ]
      )
      return false
    }

    return true
  }
}
