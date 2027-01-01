import Foundation

/// What the add box makes of the words typed into it, on the device and as they are typed.
struct DeskReading: Equatable {
  var title = ""
  /// The start of the day it names, nil when it names none.
  var day: Date?
  var hour: Double?
  var minutes: Int?
  var projectID: String?
  var tags: [String] = []
  var repeats: TaskRecurringPattern?
  /// The words that were understood, to be marked in the field.
  var marks: [NSRange] = []

  static func read(_ text: String, projects: [ProjectEntity] = [], now: Date = Date(), calendar: Calendar = .current) -> DeskReading {
    var result = DeskReading(), rest = text as NSString
    let whole = NSRange(location: 0, length: rest.length)

    /// Takes the words out but keeps every place, so later marks still fit the typed text.
    func take(_ range: NSRange) {
      result.marks.append(range)
      rest = rest.replacingCharacters(in: range, with: String(repeating: "\u{1}", count: range.length)) as NSString
    }
    func first(_ pattern: NSRegularExpression) -> NSTextCheckingResult? { pattern.firstMatch(in: rest as String, range: whole) }
    func word(_ match: NSTextCheckingResult, _ i: Int) -> String? { match.range(at: i).location == NSNotFound ? nil : rest.substring(with: match.range(at: i)) }

    if let match = first(repeating) {
      switch word(match, 2)?.lowercased() {
      case "day", "days": result.repeats = word(match, 1).flatMap(Int.init).map { TaskRecurringPattern(type: .custom, interval: $0, endDate: nil) } ?? TaskRecurringPattern(type: .daily, interval: 1, endDate: nil)
      case "weekday": result.repeats = TaskRecurringPattern(type: .daily, interval: 1, endDate: nil, weekdaysOnly: true)
      case "week": result.repeats = TaskRecurringPattern(type: .weekly, interval: 1, endDate: nil)
      default: result.repeats = TaskRecurringPattern(type: .monthly, interval: 1, endDate: nil)
      }
      take(match.range)
    }
    while let match = first(hash), let name = word(match, 1) {
      if let project = project(named: name, in: projects) { result.projectID = project.id } else { result.tags.append(name.lowercased()) }
      take(match.range)
    }
    if let match = first(length), let number = word(match, 1), let unit = word(match, 2), let amount = Double(number.replacingOccurrences(of: ",", with: ".")) {
      let minutes = Int(amount * (unit.lowercased().hasPrefix("h") ? 60 : 1))
      if TaskLength.range.contains(minutes) {
        result.minutes = minutes
        take(match.range)
      }
    }
    if let match = first(clock), let hour = word(match, 1).flatMap(Double.init), hour <= 12 {
      let isLate = word(match, 3)?.lowercased().hasPrefix("p") ?? false
      result.hour = hour.truncatingRemainder(dividingBy: 12) + (isLate ? 12 : 0) + (word(match, 2).flatMap(Double.init) ?? 0) / 60
      take(match.range)
    } else if let match = first(bareClock), let hour = (word(match, 1) ?? word(match, 3)).flatMap(Double.init), hour < 24 {
      let minutes = (word(match, 2) ?? word(match, 4)).flatMap(Double.init) ?? 0
      // "at 4" is the afternoon, "at 9" the morning.
      result.hour = (hour > 0 && (hour < 8 || hour == 12) ? hour.truncatingRemainder(dividingBy: 12) + 12 : hour) + minutes / 60
      take(match.range)
    }

    let today = calendar.startOfDay(for: now)
    if let match = first(day), let name = word(match, 2)?.lowercased() {
      switch name {
      case "today": result.day = today
      case "tonight":
        result.day = today
        result.hour = result.hour ?? 20
      case "tomorrow": result.day = calendar.date(byAdding: .day, value: 1, to: today)
      default:
        let weekday = (weekdays.firstIndex { name.hasPrefix($0) } ?? 0) + 1
        var away = (weekday - calendar.component(.weekday, from: today) + 7) % 7
        if away == 0 { away = 7 }
        result.day = calendar.date(byAdding: .day, value: away, to: today)
        if word(match, 1)?.lowercased().contains("next") == true, let day = result.day,
           let sunday = calendar.date(byAdding: .day, value: (8 - calendar.component(.weekday, from: today)) % 7, to: today), day <= sunday {
          result.day = calendar.date(byAdding: .day, value: 7, to: day)
        }
      }
      if let part = word(match, 3)?.lowercased(), result.hour == nil {
        result.hour = part == "morning" ? 9 : part == "afternoon" ? 15 : 20
      }
      take(match.range)
    } else if let found = dates?.matches(in: rest as String, range: whole).first(where: { match in
      let said = rest.substring(with: match.range).lowercased()
      return said.contains(where: \.isNumber) && months.contains { said.contains($0) } || said.contains("next week")
    }), let date = found.date {
      result.day = calendar.startOfDay(for: date)
      let before = rest.substring(to: found.range.location) as NSString
      let lead = leadIn.firstMatch(in: before as String, range: NSRange(location: 0, length: before.length))?.range
      take(lead.map { NSRange(location: $0.location, length: NSMaxRange(found.range) - $0.location) } ?? found.range)
    }

    let left = (rest as String).replacingOccurrences(of: "\u{1}", with: " ")
    result.title = tidy(left)
    if result.title.isEmpty { result.title = tidy(text) }
    result.marks.sort { $0.location < $1.location }
    return result
  }

  /// The projects a "#" being typed at the end could mean.
  static func projects(for text: String, in projects: [ProjectEntity]) -> [ProjectEntity] {
    let typed = text as NSString
    guard let match = openHash.firstMatch(in: text, range: NSRange(location: 0, length: typed.length)) else { return [] }
    let start = plain(typed.substring(with: match.range(at: 1)))
    return projects.filter { !$0.archived && plain($0.name).hasPrefix(start) && plain($0.name) != start }
  }

  private static func project(named name: String, in projects: [ProjectEntity]) -> ProjectEntity? {
    projects.first { !$0.archived && plain($0.name) == plain(name) }
  }

  private static func plain(_ name: String) -> String { name.lowercased().filter { $0.isLetter || $0.isNumber } }

  private static func tidy(_ text: String) -> String {
    var words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
      .replacingOccurrences(of: " ,", with: ",")
      .trimmingCharacters(in: CharacterSet(charactersIn: " ,;"))
    let range = NSRange(words.startIndex..., in: words)
    if let match = opening.firstMatch(in: words, range: range), let polite = Range(match.range, in: words), polite.upperBound < words.endIndex { words.removeSubrange(polite) }
    return words.prefix(1).uppercased() + words.dropFirst()
  }

  // MARK: Several things at once

  /// The separate things a line names, or the whole line when it is one.
  static func parts(_ text: String) -> [String] {
    let whole = [text.trimmingCharacters(in: .whitespacesAndNewlines)]
    let pieces = text.components(separatedBy: CharacterSet(charactersIn: ",;\n")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    guard pieces.count > 1 else { return whole }
    let all = pieces.flatMap { piece -> [String] in
      let halves = piece.replacingOccurrences(of: #"^and\s+"#, with: "", options: [.regularExpression, .caseInsensitive]).components(separatedBy: " and ")
      return halves.count > 1 && halves.allSatisfy(standsAlone) ? halves : [halves.joined(separator: " and ")]
    }
    return all.allSatisfy(standsAlone) ? all : whole
  }

  /// "Buy milk" can be a thing of its own; "oranges" and "the designer" belong to what is before them.
  private static func standsAlone(_ piece: String) -> Bool {
    let words = piece.lowercased().split(separator: " ")
    return words.count > 1 && !clinging.contains(String(words[0]))
  }

  /// Long and loose enough that only the AI provider can take it apart.
  static func needsHelp(_ text: String) -> Bool {
    guard parts(text).count == 1 else { return false }
    let words = text.split(whereSeparator: \.isWhitespace).count
    let breaks = text.contains(where: { ",;\n".contains($0) }) || text.range(of: #"[.!?]\s+\S"#, options: .regularExpression) != nil
    return words >= 12 && breaks
  }

  /// A reminder or a deadline, which only the AI provider reads for what it means.
  static func namesDeadline(_ text: String) -> Bool { deadline.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil }

  // MARK: Patterns

  private static func pattern(_ text: String) -> NSRegularExpression { try! NSRegularExpression(pattern: text, options: .caseInsensitive) }

  private static let repeating = pattern(#"\bevery\s+(?:(\d{1,2})\s+)?(days?|weekday|week|month)\b"#)
  private static let hash = pattern(#"(?<!\S)#([\p{L}_][\w-]*)"#)
  private static let openHash = pattern(#"(?:^|\s)#([\w-]*)$"#)
  private static let length = pattern(#"\b(?:for\s+)?(\d{1,3}(?:[.,]5)?)\s*(min|mins|minutes|minute|h|hr|hrs|hour|hours)\b"#)
  private static let clock = pattern(#"\b(?:at\s+)?(\d{1,2})(?::(\d\d))?\s*(am|pm)\b"#)
  private static let bareClock = pattern(#"\bat\s+(\d{1,2})(?::(\d\d))?\b(?!\s*[%/:-]?\d)|\b(\d{1,2}):(\d\d)\b"#)
  private static let deadline = pattern(#"\b(?:remind\s+me|before)\b|\bby\s+(?:the\s+|next\s+|this\s+)?(?:\d|(?:sun|mon|tues|wednes|thurs|fri|satur)day\b|today\b|tonight\b|tomorrow\b|week\b|month\b|end\b|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b)"#)
  private static let weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
  private static let day = pattern(#"\b((?:on|by|for|this|next|due|before|until)\s+(?:next\s+)?)?(today|tonight|tomorrow|(?:sun|mon|tues|wednes|thurs|fri|satur)day)\b(?:\s+(morning|afternoon|evening))?"#)
  private static let leadIn = pattern(#"\b(?:on|by|for|due|before|until)\s+$"#)
  private static let opening = pattern(#"^(?:and|please|i need to|i have to|remind me to)\s+"#)
  private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
  private static let dates = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
  private static let clinging: Set<String> = [
    "the", "a", "an", "my", "his", "her", "their", "our", "your", "this", "that", "these", "those", "who", "which", "but", "or", "to", "with", "without", "for", "from",
    "in", "on", "at", "of", "by", "as", "if", "so", "then", "because", "when", "where", "including", "especially", "maybe", "not", "also", "about", "before", "after",
  ]
}
