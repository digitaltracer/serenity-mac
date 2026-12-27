import Foundation

extension StandupCard {
  /// It came onto the list, and nothing has been done about it.
  var isOnlyAdded: Bool { column == .since && source == .progress && fact.hasPrefix("Picked up") }
}

extension StandupBoard {
  /// What is worth saying of a column: what the person typed, then the rest in order. What was only added is said when there is nothing else.
  func sayable(_ column: StandupColumn) -> [StandupCard] {
    let all = cards(in: column), told = all.filter { !$0.isOnlyAdded }
    return told.isEmpty ? all : told.filter { $0.source == .manual } + told.filter { $0.source != .manual }
  }

  func onlyAdded() -> [StandupCard] { sayable(.since).contains(where: \.isOnlyAdded) ? [] : cards.filter(\.isOnlyAdded) }
}

/// Puts the stand-up into words on the device, as a person would say it, straight from its list.
/// The AI writes a better one when asked; this one is always there and costs nothing.
enum StandupWords {
  /// The orders this can write. Somebody's own instruction needs the AI, and reads as the classic one here.
  enum Order: String {
    case classic, projects, async, blockersFirst = "blockers-first", terse

    init(instruction: String) {
      let id = StandupWriter.presets.first { $0.instruction == instruction }?.id
      self = id.flatMap(Order.init(rawValue:)) ?? .classic
    }
  }

  /// How many of each group are said.
  static func limit(_ length: StandupLength) -> Int {
    switch length {
    case .short: 2
    case .standard: 4
    case .detailed: 9
    }
  }

  /// Nil when there is nothing to say.
  static func script(
    board: StandupBoard,
    instruction: String,
    length: StandupLength,
    /// The day it is said, which may be tomorrow.
    day: Date = Date(),
    project: (StandupCard) -> String? = { _ in nil },
    calendar: Calendar = .current
  ) -> StandupScript? {
    guard board.hasAnythingToSay else { return nil }
    let order = Order(instruction: instruction), most = limit(length)
    var said: [StandupColumn: [StandupCard]] = [:], more: [StandupColumn: Int] = [:]
    for column in StandupColumn.spoken {
      let all = board.sayable(column)
      said[column] = Array(all.prefix(most))
      more[column] = max(0, all.count - most)
    }
    let since = since(board.window, day: day, calendar: calendar)
    let columns: [StandupColumn] = order == .blockersFirst ? [.blocked, .today, .since] : StandupColumn.spoken

    let spoken: [String]
    switch order {
    case .projects:
      let blocked = said[.blocked] ?? [], groups = groups((said[.since] ?? []) + (said[.today] ?? []), project)
      spoken = groups.map { name, cards in
        let done = cards.filter { $0.column == .since }.map(past), next = cards.filter { $0.column == .today }.map { plan($0, after: said[.since] ?? []) }
        let parts = [done.isEmpty ? nil : "I \(list(done))", next.isEmpty ? nil : "today I'll \(list(next))"].compactMap { $0 }
        return "On \(name), \(parts.joined(separator: ", and "))."
      } + (blocked.isEmpty ? [] : [stuck(blocked, more: 0)])
    case .terse:
      spoken = columns.compactMap { column in
        guard let cards = said[column], !cards.isEmpty else { return nil }
        let name = column == .since ? since : column == .today ? "Today" : "Blocked on"
        return "\(name): \(cards.map(\.title).joined(separator: ", "))."
      }
    default:
      spoken = columns.compactMap { column in
        let cards = said[column] ?? [], rest = more[column] ?? 0
        switch column {
        case .since: return cards.isEmpty ? nil : "\(since) I \(list(cards.map(past)))\(plus(rest))."
        case .today: return cards.isEmpty ? nil : "Today I'll \(list(cards.map { plan($0, after: said[.since] ?? []) }))\(plus(rest))."
        case .blocked: return cards.isEmpty ? (length == .short ? nil : "Nothing is in my way.") : stuck(cards, more: rest)
        case .leftOut: return nil
        }
      }
    }

    let sections = columns.compactMap { column -> StandupSection? in
      guard let cards = said[column], !cards.isEmpty else { return nil }
      let lines = cards.map { "- \($0.title)" + (length == .detailed ? " (\($0.fact))" : "") } + ((more[column] ?? 0) > 0 ? ["- and \(more[column] ?? 0) more"] : [])
      return StandupSection(label: column == .since ? since : column == .today ? "Today" : "Blocked on", title: "", body: lines.joined(separator: "\n"))
    }
    return StandupScript(spoken: spoken.joined(separator: "\n\n"), paste: StandupScript.paste(from: sections), sections: sections, folded: [])
  }

  /// "Since Thursday", as it is true on the day it is said.
  static func since(_ window: StandupWindow, day: Date, calendar: Calendar = .current) -> String {
    if window.anchor == .capped { return "In the last two weeks" }
    if calendar.isDate(window.start, inSameDayAs: day) { return "Since this morning" }
    return "Since \(StandupDateText.day(window.start, now: day, calendar: calendar))"
  }

  // MARK: - Saying a title

  /// "Finished the ranking change", "sent the summary", or "worked on drafting the plan" when it is not done.
  private static func past(_ card: StandupCard) -> String {
    guard let (verb, rest) = verb(card.title) else {
      return card.source == .completed ? "finished \(card.title)" : card.source == .manual ? lowered(card.title) : "worked on \(card.title)"
    }
    return card.source == .completed || card.source == .manual ? "\(verb.past)\(rest)" : "\(card.isOnlyAdded ? "took on" : "worked on") \(verb.doing)\(rest)"
  }

  private static func plan(_ card: StandupCard, after since: [StandupCard]) -> String {
    let goesOn = since.contains { $0.taskID != nil && $0.taskID == card.taskID && !$0.isOnlyAdded }
    guard let (verb, rest) = verb(card.title) else { return "\(goesOn ? "carry on with" : "work on") \(card.title)" }
    return goesOn ? "carry on \(verb.doing)\(rest)" : "\(verb.word)\(rest)"
  }

  private static func stuck(_ cards: [StandupCard], more: Int) -> String {
    let waiting = cards.filter { $0.source == .manual }.map(\.title)
    let stuck = cards.filter { $0.source != .manual }.map { card in verb(card.title).map { "\($0.0.doing)\($0.1)" } ?? card.title }
    let parts = [waiting.isEmpty ? nil : "waiting on \(list(waiting))", stuck.isEmpty ? nil : "stuck on \(list(stuck))"].compactMap { $0 }
    return "I'm \(parts.joined(separator: ", and "))\(plus(more))."
  }

  private static func plus(_ count: Int) -> String { count == 0 ? "" : ", plus \(count) more" }

  static func list(_ items: [String]) -> String {
    guard let last = items.last, items.count > 1 else { return items.first ?? "" }
    return "\(items.dropLast().joined(separator: ", ")) and \(last)"
  }

  private static func groups(_ cards: [StandupCard], _ project: (StandupCard) -> String?) -> [(String, [StandupCard])] {
    var names: [String] = [], found: [String: [StandupCard]] = [:]
    for card in cards {
      let name = project(card) ?? "other things"
      if found[name] == nil { names.append(name) }
      found[name, default: []].append(card)
    }
    return (names.filter { $0 != "other things" } + names.filter { $0 == "other things" }).map { ($0, found[$0] ?? []) }
  }

  private static func lowered(_ text: String) -> String {
    guard let first = text.first, text.dropFirst().first?.isUppercase != true, !text.hasPrefix("I ") else { return text }
    return first.lowercased() + text.dropFirst()
  }

  // MARK: - Verbs

  struct Verb: Equatable {
    let word, past, doing: String
  }

  /// The verb a title starts with and what follows it, or nil: "Landlord reply" must not become "landlorded".
  static func verb(_ title: String) -> (Verb, String)? {
    let parts = title.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
    guard parts.count == 2, let word = parts.first.map({ $0.lowercased() }), !happenings.contains(parts[1].lowercased()) else { return nil }
    let rest = " \(parts[1])"
    if let odd = irregular[word] { return (Verb(word: word, past: odd.0, doing: odd.1), rest) }
    guard regular.contains(word) || doubled.contains(word) else { return nil }
    let stem = String(word.dropLast()), last = word.last ?? " ", before = stem.last ?? " "
    if last == "e" { return (Verb(word: word, past: word + "d", doing: stem + "ing"), rest) }
    if last == "y", !"aeiou".contains(before) { return (Verb(word: word, past: stem + "ied", doing: word + "ing"), rest) }
    if doubled.contains(word) { return (Verb(word: word, past: "\(word)\(last)ed", doing: "\(word)\(last)ing"), rest) }
    return (Verb(word: word, past: word + "ed", doing: word + "ing"), rest)
  }

  private static let irregular: [String: (String, String)] = [
    "write": ("wrote", "writing"), "rewrite": ("rewrote", "rewriting"), "send": ("sent", "sending"), "pay": ("paid", "paying"), "read": ("read", "reading"),
    "set": ("set", "setting"), "find": ("found", "finding"), "take": ("took", "taking"), "make": ("made", "making"), "do": ("did", "doing"), "run": ("ran", "running"),
    "get": ("got", "getting"), "buy": ("bought", "buying"), "put": ("put", "putting"), "meet": ("met", "meeting"), "build": ("built", "building"), "rebuild": ("rebuilt", "rebuilding"),
    "give": ("gave", "giving"), "tell": ("told", "telling"), "speak": ("spoke", "speaking"), "cut": ("cut", "cutting"), "bring": ("brought", "bringing"), "go": ("went", "going"),
    "keep": ("kept", "keeping"), "leave": ("left", "leaving"), "hold": ("held", "holding"), "choose": ("chose", "choosing"), "draw": ("drew", "drawing"), "begin": ("began", "beginning"),
    "think": ("thought", "thinking"), "teach": ("taught", "teaching"), "sell": ("sold", "selling"), "see": ("saw", "seeing"), "split": ("split", "splitting"), "hand": ("handed", "handing"),
  ]

  /// "Design review" and "Test plan" are things, not something to do.
  private static let happenings: Set<String> = ["review", "sync", "meeting", "call", "plan", "session", "document", "doc", "notes", "report", "system", "changes", "issue", "issues", "bug", "bugs", "request", "requests", "work", "list", "page", "day", "log", "results", "run", "party", "workshop", "retro"]

  private static let doubled: Set<String> = ["plan", "ship", "stop", "drop", "wrap", "scan", "tag", "log", "debug", "swap", "trim", "map", "refer", "submit", "commit", "chat", "pin", "prep"]

  private static let regular: Set<String> = [
    "add", "adjust", "agree", "analyse", "analyze", "announce", "answer", "apply", "approve", "arrange", "ask", "attach", "audit", "book", "call", "cancel", "change", "check", "chase", "clean", "clear", "close", "collect", "compare", "complete",
    "configure", "confirm", "connect", "copy", "correct", "cover", "create", "decide", "define", "delete", "deliver", "deploy", "describe", "design", "discuss", "document", "download", "draft", "edit", "email", "enable", "estimate", "explain", "explore", "export",
    "file", "fill", "finalise", "finalize", "finish", "fix", "follow", "gather", "help", "implement", "import", "improve", "install", "integrate", "interview", "introduce", "investigate", "invite", "join", "launch", "learn", "list", "look", "measure", "merge", "migrate", "monitor", "move",
    "negotiate", "onboard", "open", "order", "organise", "organize", "outline", "pack", "pick", "polish", "post", "practise", "prepare", "present", "print", "prioritise", "prioritize", "process", "publish", "record", "reduce", "refactor", "refine", "release", "remove", "renew", "repair", "replace", "reply", "report", "request",
    "research", "resolve", "restore", "return", "review", "revise", "schedule", "settle", "share", "sign", "simplify", "sketch", "solve", "sort", "start", "study", "summarise", "summarize", "support", "sync", "test", "try", "tidy", "train", "translate", "triage", "tune", "turn", "update", "upgrade", "upload", "validate", "verify", "wait", "walk", "water", "work",
  ]
}
