import Foundation

public enum AIProvider: String, Codable, CaseIterable, Sendable {
  case openai
  case gemini
  case anthropic
  case nvidia
  case custom
  case local
}

public enum AIUsageProvider: String, Codable, CaseIterable, Sendable {
  case openai
  case gemini
  case anthropic
  case nvidia
  case custom

  /// LiteLLM files NIM models under `nvidia_nim`; every other provider matches its raw value.
  /// A custom domain has no slug of its own — it is priced by whoever publishes the model it proxies.
  var litellmSlug: String {
    switch self {
    case .nvidia:
      return "nvidia_nim"
    case .openai, .gemini, .anthropic, .custom:
      return rawValue
    }
  }
}

public enum AIUsageOperation: String, Codable, CaseIterable, Sendable {
  /// Old rows from the retired Insights screen; nothing logs this any more.
  case retiredInsights = "analyze"
  case recap
  case quickadd
  case summary
  case slack
  case transcription

  /// What Cost Center calls each kind of call; the raw values are fixed by the `ai_usage` CHECK constraint.
  var label: String {
    switch self {
    case .retiredInsights: return "Insights (retired)"
    case .recap: return "Weekly review"
    case .quickadd: return "Capture"
    case .summary: return "Stand-up"
    case .slack: return "Slack"
    case .transcription: return "Voice transcription"
    }
  }
}

public struct AIUsageEntity: Identifiable, Equatable, Sendable {
  public var id: String
  public var timestamp: Date
  public var provider: AIUsageProvider
  public var operation: AIUsageOperation
  public var model: String?
  public var promptTokens: Int
  public var completionTokens: Int
  public var totalTokens: Int
  public var inputCostUSD: Double?
  public var outputCostUSD: Double?
  public var totalCostUSD: Double?

  public init(
    id: String,
    timestamp: Date,
    provider: AIUsageProvider,
    operation: AIUsageOperation,
    model: String? = nil,
    promptTokens: Int,
    completionTokens: Int,
    totalTokens: Int,
    inputCostUSD: Double? = nil,
    outputCostUSD: Double? = nil,
    totalCostUSD: Double? = nil
  ) {
    self.id = id
    self.timestamp = timestamp
    self.provider = provider
    self.operation = operation
    self.model = model
    self.promptTokens = promptTokens
    self.completionTokens = completionTokens
    self.totalTokens = totalTokens
    self.inputCostUSD = inputCostUSD
    self.outputCostUSD = outputCostUSD
    self.totalCostUSD = totalCostUSD
  }
}

public enum AIModelRateSource: String, Codable, CaseIterable, Sendable {
  case seeded
  case user
  case litellm
}

public struct AIModelRateEntity: Identifiable, Equatable, Sendable {
  public var id: String
  public var provider: AIUsageProvider
  public var model: String
  public var inputUSDPerMillion: Double
  public var outputUSDPerMillion: Double
  public var source: AIModelRateSource
  public var updatedAt: Date

  public init(
    id: String? = nil,
    provider: AIUsageProvider,
    model: String,
    inputUSDPerMillion: Double,
    outputUSDPerMillion: Double,
    source: AIModelRateSource,
    updatedAt: Date = Date()
  ) {
    let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
    self.id = id ?? "\(provider.rawValue)::\(trimmedModel.lowercased())"
    self.provider = provider
    self.model = trimmedModel
    self.inputUSDPerMillion = inputUSDPerMillion
    self.outputUSDPerMillion = outputUSDPerMillion
    self.source = source
    self.updatedAt = updatedAt
  }
}

public enum AICredentialProvider: String, Codable, CaseIterable, Sendable {
  case openai
  case gemini
  case anthropic
  case nvidia
  /// An OpenAI-compatible service at a domain the user supplies; the URL lives on the credential.
  case custom
}

public struct AICredentialEntity: Identifiable, Equatable, Sendable {
  public var id: String
  public var provider: AICredentialProvider
  public var name: String
  public var apiKeyEncrypted: String
  public var modelPreference: String?
  public var enabled: Bool
  public var priority: Int
  public var metadataJSON: String
  public var lastUsedAt: Date?
  public var totalRequests: Int
  public var totalTokens: Int
  public var successCount: Int
  public var errorCount: Int
  public var lastError: String?
  public var lastErrorAt: Date?
  public var createdAt: Date
  public var updatedAt: Date

  public init(
    id: String,
    provider: AICredentialProvider,
    name: String,
    apiKeyEncrypted: String,
    modelPreference: String?,
    enabled: Bool,
    priority: Int,
    metadataJSON: String,
    lastUsedAt: Date?,
    totalRequests: Int,
    totalTokens: Int,
    successCount: Int,
    errorCount: Int,
    lastError: String?,
    lastErrorAt: Date?,
    createdAt: Date,
    updatedAt: Date
  ) {
    self.id = id
    self.provider = provider
    self.name = name
    self.apiKeyEncrypted = apiKeyEncrypted
    self.modelPreference = modelPreference
    self.enabled = enabled
    self.priority = priority
    self.metadataJSON = metadataJSON
    self.lastUsedAt = lastUsedAt
    self.totalRequests = totalRequests
    self.totalTokens = totalTokens
    self.successCount = successCount
    self.errorCount = errorCount
    self.lastError = lastError
    self.lastErrorAt = lastErrorAt
    self.createdAt = createdAt
    self.updatedAt = updatedAt
  }
}

public struct AIPreferredModels: Codable, Equatable, Sendable {
  public var openai: String?
  public var gemini: String?
  public var anthropic: String?
  public var nvidia: String?

  public init(openai: String?, gemini: String?, anthropic: String?, nvidia: String? = nil) {
    self.openai = openai
    self.gemini = gemini
    self.anthropic = anthropic
    self.nvidia = nvidia
  }
}

public struct AISettingsEntity: Codable, Equatable, Sendable {
  public var activeProvider: AICredentialProvider?
  public var preferredModels: AIPreferredModels?
  /// How this team runs stand-up, in the user's own words. Optional so a
  /// settings blob written before stand-ups existed still decodes.
  public var standupFormat: String?
  public var standupLength: StandupLength?

  public init(
    activeProvider: AICredentialProvider?,
    preferredModels: AIPreferredModels?,
    standupFormat: String? = nil,
    standupLength: StandupLength? = nil
  ) {
    self.activeProvider = activeProvider
    self.preferredModels = preferredModels
    self.standupFormat = standupFormat
    self.standupLength = standupLength
  }

  /// The instruction a stand-up is written to before anyone has changed it.
  /// Lives with the setting rather than with the writer, so the stored shape
  /// does not depend on the thing that consumes it.
  public static let defaultStandupFormat = """
    Go in the order: what landed, what I'm on, what's in my way. Name the PR or ticket number when \
    there is one. Never say "worked on" — say what actually changed. Keep the blocker last and make \
    the ask explicit, including who I need it from.
    """

  /// What the writer is handed when nothing has been set yet.
  public var resolvedStandupFormat: String {
    standupFormat?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? Self.defaultStandupFormat
  }

  public var resolvedStandupLength: StandupLength {
    standupLength ?? .standard
  }

  public static let defaultValue = AISettingsEntity(
    activeProvider: nil,
    preferredModels: nil
  )
}

public enum AIQuickCaptureKind: String, Codable, CaseIterable, Sendable {
  case tasks
  case journal
}

public struct AIQuickCaptureTaskDraft: Codable, Equatable, Sendable, Identifiable {
  public var id: String
  public var title: String
  public var description: String?
  public var priority: TaskPriority
  public var dueDate: Date?
  public var projectId: String?
  public var projectName: String?
  public var tags: [String]
  public var subtasks: [String]

  public init(
    id: String = UUID().uuidString,
    title: String,
    description: String?,
    priority: TaskPriority,
    dueDate: Date?,
    projectId: String?,
    projectName: String? = nil,
    tags: [String],
    subtasks: [String]
  ) {
    self.id = id
    self.title = title
    self.description = description
    self.priority = priority
    self.dueDate = dueDate
    self.projectId = projectId
    self.projectName = projectName
    self.tags = tags
    self.subtasks = subtasks
  }
}

public struct AIQuickCaptureProjectDraft: Codable, Equatable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var description: String?

  public init(
    id: String = UUID().uuidString,
    name: String,
    description: String?
  ) {
    self.id = id
    self.name = name
    self.description = description
  }
}

public struct AIQuickCaptureJournalDraft: Codable, Equatable, Sendable {
  public var title: String?
  public var content: String
  public var mood: JournalMood?
  public var tags: [String]

  public init(title: String?, content: String, mood: JournalMood?, tags: [String]) {
    self.title = title
    self.content = content
    self.mood = mood
    self.tags = tags
  }
}

public struct AIQuickCaptureClassification: Codable, Equatable, Sendable {
  public var kind: AIQuickCaptureKind
  public var confidence: Double
  public var newProjects: [AIQuickCaptureProjectDraft]
  public var tasks: [AIQuickCaptureTaskDraft]
  public var journal: AIQuickCaptureJournalDraft?

  public init(
    kind: AIQuickCaptureKind,
    confidence: Double,
    newProjects: [AIQuickCaptureProjectDraft] = [],
    tasks: [AIQuickCaptureTaskDraft],
    journal: AIQuickCaptureJournalDraft?
  ) {
    self.kind = kind
    self.confidence = confidence
    self.newProjects = newProjects
    self.tasks = tasks
    self.journal = journal
  }
}

public struct AIQuickCaptureProjectContext: Codable, Equatable, Sendable {
  public var id: String
  public var name: String
  public var description: String?
  public var archived: Bool

  public init(id: String, name: String, description: String?, archived: Bool) {
    self.id = id
    self.name = name
    self.description = description
    self.archived = archived
  }
}

public struct AIQuickCapturePreview: Identifiable, Equatable, Sendable {
  public var id: String
  public var originalInput: String
  public var classification: AIQuickCaptureClassification

  public init(
    id: String = UUID().uuidString,
    originalInput: String,
    classification: AIQuickCaptureClassification
  ) {
    self.id = id
    self.originalInput = originalInput
    self.classification = classification
  }
}

/// One confirmed line of a stand-up, frozen as it was spoken about. Stored
/// alongside the script so tomorrow's board can tell you what you said about a
/// task today, and phrase the follow-up as movement rather than repetition.
public struct StandupItem: Codable, Equatable, Sendable, Identifiable {
  public var id: String
  public var taskID: String?
  public var column: StandupColumn
  public var title: String
  public var fact: String
  public var source: StandupCardSource

  public init(
    id: String,
    taskID: String?,
    column: StandupColumn,
    title: String,
    fact: String,
    source: StandupCardSource
  ) {
    self.id = id
    self.taskID = taskID
    self.column = column
    self.title = title
    self.fact = fact
    self.source = source
  }
}

/// How much of the detail reaches the spoken script. A per-day lever; the
/// standing format instruction outranks it when the two disagree.
public enum StandupLength: String, Codable, CaseIterable, Sendable {
  case short
  case standard
  case detailed

  public var title: String {
    switch self {
    case .short:
      return "Short"
    case .standard:
      return "Standard"
    case .detailed:
      return "Detailed"
    }
  }

  /// Roughly how many words the script should run to. Spoken English lands
  /// around 130 words a minute, so these are 20, 40 and 70 seconds.
  public var wordTarget: Int {
    switch self {
    case .short:
      return 45
    case .standard:
      return 100
    case .detailed:
      return 160
    }
  }
}

public struct StandupEntity: Identifiable, Equatable, Sendable {
  public var id: String
  public var generatedAt: Date
  public var windowStart: Date
  public var windowEnd: Date
  public var spoken: String
  public var paste: String
  public var folded: [String]
  public var items: [StandupItem]
  public var formatInstruction: String
  public var length: StandupLength
  public var writtenByModel: Bool
  public var provider: AIProvider
  public var promptTokens: Int
  public var completionTokens: Int
  public var totalTokens: Int
  public var createdAt: Date
  public var updatedAt: Date

  public init(
    id: String,
    generatedAt: Date,
    windowStart: Date,
    windowEnd: Date,
    spoken: String,
    paste: String,
    folded: [String],
    items: [StandupItem],
    formatInstruction: String,
    length: StandupLength,
    writtenByModel: Bool,
    provider: AIProvider,
    promptTokens: Int,
    completionTokens: Int,
    totalTokens: Int,
    createdAt: Date,
    updatedAt: Date
  ) {
    self.id = id
    self.generatedAt = generatedAt
    self.windowStart = windowStart
    self.windowEnd = windowEnd
    self.spoken = spoken
    self.paste = paste
    self.folded = folded
    self.items = items
    self.formatInstruction = formatInstruction
    self.length = length
    self.writtenByModel = writtenByModel
    self.provider = provider
    self.promptTokens = promptTokens
    self.completionTokens = completionTokens
    self.totalTokens = totalTokens
    self.createdAt = createdAt
    self.updatedAt = updatedAt
  }
}

extension StandupEntity {
  /// What this stand-up said, in the shape tomorrow's board reads. A task can
  /// hold two items — progress yesterday and work left today — so the columns
  /// are ranked rather than left to whichever was stored last: being stuck
  /// outranks being planned, which outranks having moved.
  var recall: StandupRecall {
    var mentions: [String: StandupMention] = [:]
    var ranks: [String: Int] = [:]

    for item in items {
      guard let taskID = item.taskID else { continue }
      let rank: Int
      switch item.column {
      case .blocked:
        rank = 0
      case .today:
        rank = 1
      case .since:
        rank = 2
      case .leftOut:
        continue
      }

      if let existing = ranks[taskID], existing <= rank { continue }
      ranks[taskID] = rank
      mentions[taskID] = StandupMention(column: item.column, fact: item.fact)
    }

    return StandupRecall(generatedAt: generatedAt, mentions: mentions)
  }
}
