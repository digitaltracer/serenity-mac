#if os(iOS)
import HealthKit
import SwiftUI

/// Reads finished Watch workouts from Health (never writes) and ticks the workout routine.
@MainActor
final class PhoneHealthLink: ObservableObject {
  static let shared = PhoneHealthLink()

  struct Notice: Identifiable, Equatable {
    enum Kind: Equatable {
      case ticked(WatchApplyResult)
      case ask(routineIds: [String])
    }

    let sample: WatchWorkoutSample
    let kind: Kind
    var id: String { sample.uuid }
  }

  @Published var notice: Notice?
  @Published private(set) var connected: Bool
  /// Numbers read straight from Health when syncing them is off, by workout id.
  @Published private(set) var localNumbers: [String: WatchWorkoutNumbers] = [:]

  private let store = HKHealthStore()
  private let defaults = UserDefaults.standard
  private let connectedKey = "gym.health.connected"
  private let handledKey = "gym.health.handledWorkouts"
  private var refreshing = false

  private init() {
    connected = UserDefaults.standard.bool(forKey: connectedKey)
  }

  var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

  private var readTypes: Set<HKObjectType> {
    [HKObjectType.workoutType(), HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)]
  }

  /// Asks once to read workouts, heart rate and active energy.
  func connect(appState: AppState) async {
    guard isAvailable else { return }
    do {
      try await store.requestAuthorization(toShare: [], read: readTypes)
      connected = true
      defaults.set(true, forKey: connectedKey)
      await refresh(appState: appState)
    } catch {
      AppLogger.error("Health access failed: \(error.localizedDescription)")
    }
  }

  /// Looks at Watch workouts from the last day and a half. Each one is handled once.
  func refresh(appState: AppState, now: Date = Date()) async {
    guard isAvailable, connected, !refreshing,
          appState.routines.contains(where: { $0.isWorkout && !$0.archived }) else { return }
    refreshing = true
    defer { refreshing = false }
    let samples = await recentGymWorkouts(since: now.addingTimeInterval(-36 * 3600))
    var handled = Set(defaults.stringArray(forKey: handledKey) ?? [])
    for sample in samples.sorted(by: { $0.end < $1.end }) {
      if handled.contains(sample.uuid) {
        await appState.fillWatchNumbers(sample)
        keepLocal(sample, appState: appState)
        continue
      }
      switch WatchWorkoutMatching.claim(sample, routines: appState.routines) {
      case .tick(let routineId):
        let result = await appState.applyWatchWorkout(sample, routineId: routineId, now: now)
        if result.createdTick { notice = Notice(sample: sample, kind: .ticked(result)) }
        keepLocal(sample, appState: appState)
      case .ask(let routineIds):
        if notice == nil { notice = Notice(sample: sample, kind: .ask(routineIds: routineIds)) }
        continue
      case .none:
        break
      }
      handled.insert(sample.uuid)
    }
    defaults.set(Array(handled.suffix(300)), forKey: handledKey)
  }

  func choose(routineId: String?, appState: AppState) async {
    guard let notice, case .ask = notice.kind else { return }
    markHandled(notice.sample.uuid)
    self.notice = nil
    guard let routineId else { return }
    let result = await appState.applyWatchWorkout(notice.sample, routineId: routineId)
    keepLocal(notice.sample, appState: appState)
    if result.createdTick { self.notice = Notice(sample: notice.sample, kind: .ticked(result)) }
  }

  func undo(appState: AppState) async {
    guard let notice, case .ticked(let result) = notice.kind else { return }
    self.notice = nil
    await appState.undoWatchWorkout(result)
    localNumbers[WorkoutEntity.id(routineId: result.routineId, day: result.day)] = nil
  }

  /// The numbers for a workout: synced in the record, else read from Health on this phone.
  func numbers(for workout: WorkoutEntity) -> WatchWorkoutNumbers? {
    workout.log.watch ?? localNumbers[workout.id]
  }

  private func markHandled(_ uuid: String) {
    var handled = defaults.stringArray(forKey: handledKey) ?? []
    if !handled.contains(uuid) { handled.append(uuid) }
    defaults.set(Array(handled.suffix(300)), forKey: handledKey)
  }

  private func keepLocal(_ sample: WatchWorkoutSample, appState: AppState) {
    guard case .tick(let routineId) = WatchWorkoutMatching.claim(sample, routines: appState.routines) else { return }
    let id = WorkoutEntity.id(routineId: routineId, day: WatchWorkoutMatching.dayKey(for: sample))
    localNumbers[id] = sample.numbers
  }

  private func recentGymWorkouts(since start: Date) async -> [WatchWorkoutSample] {
    let types = WatchWorkoutMatching.gymActivityTypes.compactMap { HKWorkoutActivityType(rawValue: $0) }
    let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
      HKQuery.predicateForSamples(withStart: start, end: nil, options: .strictEndDate),
      NSCompoundPredicate(orPredicateWithSubpredicates: types.map { HKQuery.predicateForWorkouts(with: $0) }),
    ])
    let descriptor = HKSampleQueryDescriptor(
      predicates: [.workout(predicate)],
      sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
      limit: 20
    )
    do {
      let bpm = HKUnit.count().unitDivided(by: .minute())
      var samples: [WatchWorkoutSample] = []
      for workout in try await descriptor.result(for: store) {
        let heart = workout.statistics(for: HKQuantityType(.heartRate))
        let readings = await heartReadings(for: workout)
        samples.append(WatchWorkoutSample(
          uuid: workout.uuid.uuidString,
          activityType: workout.workoutActivityType.rawValue,
          start: workout.startDate,
          end: workout.endDate,
          averageHeartRate: heart?.averageQuantity()?.doubleValue(for: bpm),
          peakHeartRate: heart?.maximumQuantity()?.doubleValue(for: bpm),
          activeCalories: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()),
          trace: WatchHeart.trace(readings, start: workout.startDate, end: workout.endDate),
          zones: heartZones(for: workout),
          recovery: WatchHeart.recovery(readings, end: workout.endDate)
        ))
      }
      return samples
    } catch {
      AppLogger.error("Reading Watch workouts failed: \(error.localizedDescription)")
      return []
    }
  }

  /// Five-second averages from the start to just past a minute after the end.
  private func heartReadings(for workout: HKWorkout) async -> [WatchHeart.Reading] {
    let type = HKQuantityType(.heartRate)
    let range = HKQuery.predicateForSamples(withStart: workout.startDate, end: workout.endDate.addingTimeInterval(80), options: .strictStartDate)
    let descriptor = HKStatisticsCollectionQueryDescriptor(
      predicate: .quantitySample(type: type, predicate: range),
      options: .discreteAverage,
      anchorDate: workout.startDate,
      intervalComponents: DateComponents(second: 5)
    )
    do {
      let bpm = HKUnit.count().unitDivided(by: .minute())
      return try await descriptor.result(for: store).statistics().compactMap { bin in
        bin.averageQuantity().map { WatchHeart.Reading(date: bin.startDate, bpm: $0.doubleValue(for: bpm)) }
      }
    } catch {
      AppLogger.error("Reading heart rate failed: \(error.localizedDescription)")
      return []
    }
  }

  private func heartZones(for workout: HKWorkout) -> [WatchHeartZone]? {
    guard #available(iOS 27.0, *), let group = workout.zoneGroup(for: HKQuantityType(.heartRate)) else { return nil }
    let bpm = HKUnit.count().unitDivided(by: .minute())
    let zones = group.zoneDurations.sorted { $0.zone.index < $1.zone.index }.map { item in
      WatchHeartZone(
        lower: item.zone.minimum.map { Int($0.doubleValue(for: bpm).rounded()) },
        upper: item.zone.maximum.map { Int($0.doubleValue(for: bpm).rounded()) },
        seconds: Int(item.duration.rounded())
      )
    }
    return zones.contains { $0.seconds > 0 } ? zones : nil
  }

  static func activityName(_ type: UInt) -> String {
    switch type {
    case 20: return "functional strength training"
    case 63: return "HIIT"
    default: return "strength training"
    }
  }
}

extension View {
  /// Checks Health for new Watch workouts when this appears and when the app comes back.
  func phoneHealthRefresh(_ appState: AppState) -> some View {
    task(id: appState.routines.filter(\.isWorkout).count) {
      await PhoneHealthLink.shared.refresh(appState: appState)
    }
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
      Task { await PhoneHealthLink.shared.refresh(appState: appState) }
    }
  }
}

/// "Gym ticked from your Watch" with Undo, or the question when two routines could claim it.
struct PhoneWatchTickBanner: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject private var link = PhoneHealthLink.shared

  var body: some View {
    if let notice = link.notice {
      let detail = "\(notice.sample.numbers.minutes) min of \(PhoneHealthLink.activityName(notice.sample.activityType)) · ended \(notice.sample.end.formatted(date: .omitted, time: .shortened))"
      switch notice.kind {
      case .ticked(let result):
        HStack(spacing: 10) {
          Image(systemName: "applewatch")
            .font(.system(size: 20))
            .foregroundStyle(SerenityPalette.routineAccent)
          VStack(alignment: .leading, spacing: 1) {
            Text("\(appState.routine(id: result.routineId)?.title ?? "Gym") ticked from your Watch")
              .font(.system(size: 15, weight: .medium))
            Text(detail)
              .font(.system(size: 12.5))
              .foregroundStyle(SerenityPalette.textSecondary)
          }
          Spacer(minLength: 4)
          PhoneLinkButton(title: "Undo") {
            PhoneHaptics.tick()
            Task { await link.undo(appState: appState) }
          }
        }
        .frame(minHeight: 54)
      case .ask(let routineIds):
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 10) {
            Image(systemName: "applewatch")
              .font(.system(size: 20))
              .foregroundStyle(SerenityPalette.textSecondary)
            VStack(alignment: .leading, spacing: 1) {
              Text("Which routine was this Watch workout?")
                .font(.system(size: 15, weight: .medium))
              Text(detail)
                .font(.system(size: 12.5))
                .foregroundStyle(SerenityPalette.textSecondary)
            }
          }
          SerenityFlowLayout(spacing: 8) {
            ForEach(routineIds, id: \.self) { id in
              Button(appState.routine(id: id)?.title ?? "Routine") {
                Task { await link.choose(routineId: id, appState: appState) }
              }
              .buttonStyle(SerenitySecondaryButtonStyle())
            }
            Button("Neither") { Task { await link.choose(routineId: nil, appState: appState) } }
              .buttonStyle(SerenitySecondaryButtonStyle())
          }
        }
        .padding(.vertical, 8)
      }
    }
  }
}

// MARK: - Settings

struct PhoneGymWatchRow: View {
  let routineId: String
  @ObservedObject private var link = PhoneHealthLink.shared

  var body: some View {
    NavigationLink {
      PhoneWatchSettingsView(routineId: routineId)
    } label: {
      HStack(spacing: 10) {
        Image(systemName: "applewatch")
          .foregroundStyle(SerenityPalette.textSecondary)
        Text("Apple Watch")
          .font(.system(size: 15, weight: .medium))
        Spacer()
        Text(link.connected ? "Connected" : "Not connected")
          .font(.system(size: 12.5))
          .foregroundStyle(link.connected ? SerenityPalette.routineAccent : SerenityPalette.textSecondary)
      }
      .frame(minHeight: 40)
    }
  }
}

struct PhoneWatchSettingsView: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject private var link = PhoneHealthLink.shared
  let routineId: String

  var body: some View {
    let plan = appState.routine(id: routineId)?.plan ?? WorkoutPlan()
    List {
      Section {
        HStack {
          Text("Read from Health")
          Spacer()
          if link.connected {
            Text("Connected").foregroundStyle(SerenityPalette.routineAccent).fontWeight(.semibold)
          } else if link.isAvailable {
            Button("Connect") { Task { await link.connect(appState: appState) } }
              .buttonStyle(SerenityPrimaryButtonStyle())
          } else {
            Text("Not on this device").foregroundStyle(SerenityPalette.textSecondary)
          }
        }
        row("Counts as \(appState.routine(id: routineId)?.title ?? "Gym")", "Strength, functional strength, HIIT")
        row("Tick \(appState.routine(id: routineId)?.title ?? "Gym")", "By itself, with Undo")
        Toggle("Sync Watch numbers", isOn: Binding(
          get: { plan.syncWatchNumbers },
          set: { value in Task { await appState.updatePlan(routineId: routineId) { $0.syncWatchNumbers = value } } }
        ))
        .serenitySwitch()
      } footer: {
        Text("Serenity reads workouts, heart rate and active energy, and writes nothing to Health. A run or a walk never ticks it. With syncing on, time, heart rate, zones and calories travel with the workout through iCloud so the Mac shows them; off, only this phone shows them. Ticks land when you next open Serenity.")
      }
    }
    .listStyle(.insetGrouped)
    .scrollContentBackground(.hidden)
    .background(SerenityPalette.windowBackground)
    .navigationTitle("Apple Watch")
    .navigationBarTitleDisplayMode(.inline)
    .phonePushedPage()
  }

  private func row(_ label: String, _ value: String) -> some View {
    HStack(alignment: .firstTextBaseline) {
      Text(label)
      Spacer(minLength: 8)
      Text(value)
        .fontWeight(.semibold)
        .multilineTextAlignment(.trailing)
    }
  }
}
#endif
