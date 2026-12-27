import Foundation

/// Seven days as Plan draws them: what stands at an hour, what has only its day, and what could still be fitted in.
struct DeskWeekShape: Equatable {
  struct Block: Identifiable, Equatable {
    /// `next` is what is yours to begin now; `set` is a meeting or anything else with a place of its own.
    enum Look { case task, set, next, done }

    let entry: DayShape.Entry
    let start: Double
    let look: Look
    /// Things at the same time stand side by side.
    var lane = 0
    var lanes = 1
    /// Where the next thing in its lane begins, which a short one may not cover.
    var room = Double.infinity

    var id: String { entry.id }
    var end: Double { start + entry.minutes / 60 }
  }

  struct Day: Identifiable, Equatable {
    /// 0 is today.
    let offset: Int
    let date: Date
    let blocks: [Block]
    /// On the day, at no hour.
    let loose: [DayShape.Entry]
    /// What is still to do; for a day behind you, what was done.
    let minutes: Double

    var id: Int { offset }
  }

  struct Place: Equatable {
    let id: String
    let offset: Int
    let hour: Double
    let minutes: Double
  }

  let days: [Day]
  let noDay: [TaskEntity]
  /// Where each thing without a day would go.
  let places: [Place]
  /// The hours that are drawn.
  let hours: ClosedRange<Double>

  var minutes: Double { days.reduce(0) { $0 + $1.minutes } }

  /// `today` is the flow of the day as Today shows it; `week` counts from the one that starts today.
  static func make(
    week: Int, today flow: DayFlow, tasks: [TaskEntity], focusBlocks: [FocusBlockEntity], routines: (Date) -> [RoutineSummary], hours dayHours: DayHours, nextID: String?, now: Date, calendar: Calendar = .current
  ) -> DeskWeekShape {
    let today = calendar.startOfDay(for: now)
    let days = (0..<7).map { $0 + week * 7 }.map { offset -> Day in
      let date = calendar.date(byAdding: .day, value: offset, to: today) ?? today
      var blocks: [Block] = [], loose: [DayShape.Entry] = [], minutes = 0.0
      if offset == 0 {
        let shape = DayShape.make(tasks: tasks, focusBlocks: focusBlocks, routines: routines(now), hours: dayHours, now: now, calendar: calendar)
        blocks = shape.entries.filter { $0.isDone && !$0.isBooked }.compactMap { entry in entry.hour.map { Block(entry: entry, start: $0, look: .done) } }
        for stop in flow.stops {
          guard let start = stop.start, start < 24 else {
            loose.append(stop.entry)
            continue
          }
          blocks.append(Block(entry: stop.entry, start: start, look: stop.id == nextID ? .next : stop.isFixed && stop.entry.kind != .task ? .set : .task))
        }
        minutes = flow.stops.reduce(0) { $0 + $1.entry.minutes }
      } else if offset > 0 {
        let onDay = tasks.filter { !$0.completed && TaskShelf.day(of: $0, now: now, calendar: calendar) == date }
        // "3 times a week" says nothing about which days, so only a workout with days of its own is on one.
        let workouts = routines(date).filter { if case .weekdays = $0.routine.schedule { $0.routine.isWorkout } else { false } }
        let shape = DayShape.make(tasks: onDay, focusBlocks: focusBlocks, routines: workouts, hours: dayHours, now: date, calendar: calendar)
        let open = shape.entries.filter { !$0.isDone && !$0.isBooked }
        for entry in open {
          // A task hidden until this day keeps its old hour, which is not one of this day's.
          if let hour = entry.hour, !entry.isLate { blocks.append(Block(entry: entry, start: hour, look: entry.kind == .task ? .task : .set)) } else { loose.append(entry) }
        }
        minutes = open.reduce(0) { $0 + $1.minutes }
      } else {
        let end = calendar.date(byAdding: .minute, value: 24 * 60 - 1, to: date) ?? date
        let shape = DayShape.make(tasks: tasks, focusBlocks: focusBlocks, routines: routines(end).filter { $0.today == .done }, hours: dayHours, now: end, calendar: calendar)
        let done = shape.entries.filter { $0.isDone && !$0.isBooked }
        for entry in done { if let hour = entry.hour { blocks.append(Block(entry: entry, start: hour, look: .done)) } else { loose.append(entry) } }
        minutes = done.reduce(0) { $0 + $1.minutes }
      }
      return Day(offset: offset, date: date, blocks: laned(blocks), loose: loose, minutes: minutes)
    }
    let noDay = TaskShelf.make(tasks, now: now, calendar: calendar).noDay.tasks
    let first = days.flatMap(\.blocks).map(\.start).min() ?? 9, last = days.flatMap(\.blocks).map(\.end).max() ?? 18
    return DeskWeekShape(days: days, noDay: noDay, places: fit(noDay, into: days, hours: dayHours, calendar: calendar), hours: max(0, min(7.5, first.rounded(.down)))...min(24, max(21.5, last.rounded(.up))))
  }

  /// Things that overlap share the width of the day.
  static func laned(_ blocks: [Block]) -> [Block] {
    var result: [Block] = [], group: [Block] = [], ends: [Double] = []
    func close() {
      for var block in group {
        block.lanes = ends.count
        block.room = group.filter { $0.lane == block.lane && $0.start > block.start }.map(\.start).min() ?? .infinity
        result.append(block)
      }
      group = []
      ends = []
    }
    for var block in blocks.sorted(by: { ($0.start, -$0.entry.minutes) < ($1.start, -$1.entry.minutes) }) {
      if let last = ends.max(), block.start >= last - 0.001 { close() }
      let lane = ends.firstIndex { $0 <= block.start + 0.001 } ?? ends.count
      if lane == ends.count { ends.append(block.end) } else { ends[lane] = block.end }
      block.lane = lane
      group.append(block)
    }
    close()
    // The first of the next group also ends the room of what stands before it.
    for i in result.indices {
      let next = result.filter { $0.start > result[i].start && $0.start >= result[i].end - 0.001 && ($0.lanes == 1 || result[i].lanes == 1 || $0.lane == result[i].lane) }.map(\.start).min() ?? .infinity
      result[i].room = min(result[i].room, next)
    }
    return result
  }

  /// The emptiest working day first, in your working hours, around what is there, and never more than the day holds.
  static func fit(_ tasks: [TaskEntity], into days: [Day], hours: DayHours, calendar: Calendar = .current) -> [Place] {
    let from = Double(hours.start.minutesFromMidnight) / 60, to = Double(hours.end.minutesFromMidnight) / 60
    let working = days.filter { $0.offset > 0 && !calendar.isDateInWeekend($0.date) }
    var busy = Dictionary(uniqueKeysWithValues: working.map { ($0.offset, $0.blocks.map { ($0.start, $0.end) }) }), load = Dictionary(uniqueKeysWithValues: working.map { ($0.offset, $0.minutes / 60) }), places: [Place] = []
    for task in tasks {
      let minutes = TaskLength.minutes(of: task), length = minutes / 60
      search: for day in working.map(\.offset).sorted(by: { (load[$0] ?? 0, $0) < (load[$1] ?? 0, $1) }) where (load[day] ?? 0) + length <= to - from {
        for hour in stride(from: from, through: to - length, by: 0.25) where busy[day, default: []].allSatisfy({ hour + length <= $0.0 + 0.001 || hour >= $0.1 - 0.001 }) {
          busy[day, default: []].append((hour, hour + length))
          load[day, default: 0] += length
          places.append(Place(id: task.id, offset: day, hour: hour, minutes: minutes))
          break search
        }
      }
    }
    return places
  }
}
