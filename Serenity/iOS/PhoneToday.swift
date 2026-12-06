#if os(iOS)
import SwiftUI

/// A phone card: rounded panel with a hairline border.
struct PhoneCard<Content: View>: View {
  var padding = EdgeInsets(top: 14, leading: 16, bottom: 6, trailing: 16)
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      content
    }
    .padding(padding)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
  }
}

struct PhoneCardHeader<Trailing: View>: View {
  let title: String
  @ViewBuilder var trailing: Trailing

  var body: some View {
    HStack(alignment: .center) {
      Text(title)
        .font(.system(size: 17, weight: .semibold))
        .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 8)
      trailing
    }
    .frame(minHeight: 44)
  }
}

struct PhoneLinkButton: View {
  let title: String
  var tint = SerenityPalette.accent
  let action: () -> Void

  var body: some View {
    Button(title, action: action)
      .font(.system(size: 14, weight: .medium))
      .foregroundStyle(tint)
      .frame(minHeight: 44)
      .buttonStyle(.plain)
  }
}

/// A 44pt tick target around a drawn box.
struct PhoneTick: View {
  let isOn: Bool
  var round = false
  let label: String
  let action: () -> Void

  var body: some View {
    Button {
      PhoneHaptics.tick()
      action()
    } label: {
      SerenityCheckbox(isOn: isOn, size: 24, style: round ? .routine : .task)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.leading, -10)
    .accessibilityLabel(label)
    .accessibilityAddTraits(isOn ? [.isSelected] : [])
  }
}

struct PhoneRowDivider: View {
  var body: some View {
    Rectangle()
      .fill(SerenityPalette.thinBorder)
      .frame(height: 1)
  }
}

struct PhoneTodayView: View {
  @EnvironmentObject private var appState: AppState
  @State private var splittingTask: TaskEditorDraft?
  @State private var standupPending = 0
  @State private var showFullPlan = false

  var body: some View {
    TimelineView(.periodic(from: .now, by: 60)) { context in
      let now = context.date
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          header(now)
          Text(briefing(now))
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
          if let progress = appState.captureCommandProgress {
            Label(progress.message, systemImage: "hourglass")
              .font(SerenityType.body)
              .foregroundStyle(SerenityPalette.textSecondary)
          }
          if let preview = appState.pendingCaptureDraft {
            CaptureDraftPreviewCard(preview: preview)
          }
          if let preview = appState.pendingAIQuickCapturePreview {
            AIQuickCapturePreviewCard(preview: preview)
          }
          ForEach(appState.focusMoves(now: now)) { move in
            FocusMoveCard(move: move)
          }
          let proposals = appState.focusProposals(now: now)
          if !proposals.isEmpty {
            FocusProposalsCard(proposals: proposals, compact: true)
          }
          TodaySuggestedCard(compact: true)
          TodaySlippingCard(compact: true) { splittingTask = TaskEditorDraft(task: $0) }
          ForEach(order(now), id: \.self) { card in
            cardView(card, now: now)
          }
          footer
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 16)
      }
      .scrollDismissesKeyboard(.interactively)
      .refreshable { await appState.refreshCoreWorkflowData() }
    }
    .sheet(item: $splittingTask) { draft in
      PhoneTaskEditorSheet(draft: draft)
        .environmentObject(appState)
    }
    .onAppear {
      Task { await appState.refreshCoreWorkflowData() }
    }
    .task(id: appState.tasks.count) {
      standupPending = await appState.standupPendingCount()
    }
    .sheet(isPresented: $showFullPlan) {
      NavigationStack {
        ScrollView {
          TodayPlanPanel()
            .padding(16)
        }
        .navigationTitle("Today's plan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .confirmationAction) {
            Button("Done") { showFullPlan = false }
          }
        }
      }
      .environmentObject(appState)
      .presentationDragIndicator(.visible)
    }
  }

  private func order(_ now: Date) -> [PhoneTodayCard] {
    let routinesOpen = appState.routineSummaries(now: now).contains { $0.isScheduledToday && $0.today == nil }
    let shutdownDue = TodayBriefing.shutdownDue(now: now, lastShutdownDay: appState.lastShutdownDay)
    return PhoneTodayLayout.order(now: now, routinesOpen: routinesOpen, shutdownDue: shutdownDue)
  }

  @ViewBuilder
  private func cardView(_ card: PhoneTodayCard, now: Date) -> some View {
    switch card {
    case .focus:
      PhoneFocusCard(onOpen: { appState.isPhoneFocusPresented = true })
    case .needsYou:
      TodayNeedsYouPanel(standupPending: standupPending)
    case .nextUp:
      PhoneNextUpCard(now: now, onFullPlan: { showFullPlan = true })
    case .topThree:
      PhoneTopThreeCard()
    case .routines:
      PhoneRoutinesCard(now: now)
    case .goals:
      PhoneGoalsCard()
    case .shutdown:
      PhoneShutdownCard()
    }
  }

  private func header(_ now: Date) -> some View {
    HStack(alignment: .bottom, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
          .font(.system(size: 11, weight: .semibold))
          .tracking(0.9)
          .foregroundStyle(SerenityPalette.textSecondary)
        Text("Today")
          .font(.system(size: 34, weight: .bold))
          .accessibilityAddTraits(.isHeader)
      }
      Spacer()
      roundButton("magnifyingglass", label: "Search") { appState.openGlobalSearch() }
      roundButton("ellipsis", label: "More: routines, stand-up, weekly review, settings") {
        appState.isPhoneMorePresented = true
      }
    }
  }

  private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(SerenityPalette.textSecondary)
        .frame(width: 44, height: 44)
        .background(SerenityPalette.panelBackground, in: Circle())
        .overlay(Circle().stroke(SerenityPalette.border, lineWidth: 1))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }

  private func briefing(_ now: Date) -> String {
    let blocks = appState.focusBlocks(on: now)
    let plan = TodayBriefing.planItems(tasks: appState.unsnoozedTasks, focusBlocks: blocks, day: now)
    let behind = appState.goalReports(now: now).first { report in
      if case .behind = report.pace, report.goal.status == .active { return true }
      return false
    }
    return TodayBriefing.sentence(
      meetings: plan.timed.filter { $0.kind == .calendar }.count,
      focusMinutes: blocks.filter { $0.status != .done }.reduce(0) { $0 + $1.plannedMinutes },
      behindGoal: behind,
      inboxCount: appState.inboxTasks.count
    )
  }

  @ViewBuilder
  private var footer: some View {
    switch appState.iCloudSyncState {
    case .succeeded(let at, _, _):
      footerText("In step with your Mac · synced \(at.formatted(date: .omitted, time: .shortened))")
    case .syncing:
      footerText("Syncing with iCloud…")
    case .unavailable, .failed:
      footerText("iCloud sync is off, so this iPhone has its own copy")
    case .idle:
      EmptyView()
    }
  }

  private func footerText(_ text: String) -> some View {
    Text(text)
      .font(.system(size: 12))
      .foregroundStyle(SerenityPalette.textSecondary)
      .frame(maxWidth: .infinity)
      .padding(.top, 4)
  }
}

// MARK: - Focus

private struct PhoneFocusCard: View {
  @EnvironmentObject private var appState: AppState
  let onOpen: () -> Void
  @State private var showStart = false
  @State private var showPlan = false

  var body: some View {
    Group {
      if let block = appState.activeFocusBlock {
        TimelineView(.periodic(from: .now, by: 1)) { context in
          running(block, now: context.date)
        }
      } else if let planned = appState.plannedFocusBlockNearby() {
        next(planned)
      } else {
        idle
      }
    }
    .sheet(isPresented: $showStart) {
      NavigationStack {
        ScrollView { FocusStartPopover().padding(16) }
          .navigationTitle("Start focus")
          .navigationBarTitleDisplayMode(.inline)
      }
      .environmentObject(appState)
      .presentationDetents([.medium, .large])
      .presentationDragIndicator(.visible)
    }
    .sheet(isPresented: $showPlan) {
      FocusPlanSheet(goals: appState.goals.filter { $0.status == .active }) { title, start, minutes, goalID in
        Task { await appState.planFocusBlock(title: title, start: start, minutes: minutes, goalId: goalID) }
      }
    }
  }

  private func running(_ block: FocusBlockEntity, now: Date) -> some View {
    let paused = block.status == .paused
    let todays = appState.focusBlocks(on: now)
    let position = (todays.firstIndex { $0.id == block.id } ?? 0) + 1
    return PhoneCard(padding: EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)) {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Text(paused ? "PAUSED" : "FOCUS SESSION")
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.9)
            .foregroundStyle(paused ? SerenityPalette.attention : SerenityPalette.accent)
          Spacer()
          Text("\(position) of \(todays.count) today")
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        HStack(alignment: .center) {
          Text(FocusBlockTiming.clockText(for: block, now: now))
            .font(.system(size: 40, weight: .semibold))
            .monospacedDigit()
            .opacity(paused ? 0.55 : 1)
            .accessibilityLabel(FocusBlockTiming.remainingText(for: block, now: now))
          Spacer()
          PhoneFocusPauseButton(block: block, diameter: 52)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(block.title)
            .font(.system(size: 17, weight: .semibold))
          Text(appState.phoneFocusCaption(block))
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        HStack(spacing: 8) {
          if !block.isOpenEnded {
            PhoneFocusNudge(block: block, minutes: -5)
            PhoneFocusNudge(block: block, minutes: 5)
          }
          Button("Finish") {
            PhoneHaptics.warning()
            Task { await appState.finishFocusBlock(id: block.id) }
          }
          .buttonStyle(SerenitySecondaryButtonStyle())
          Spacer(minLength: 0)
          Button("Open", action: onOpen)
            .buttonStyle(SerenityPrimaryButtonStyle())
            .accessibilityLabel("Open the focus session full screen")
        }
      }
    }
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .stroke(paused ? SerenityPalette.border : SerenityPalette.accent.opacity(0.6), lineWidth: 1.5)
    )
  }

  private func next(_ block: FocusBlockEntity) -> some View {
    PhoneCard(padding: EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)) {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .firstTextBaseline) {
          Text("NEXT FOCUS")
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.9)
            .foregroundStyle(SerenityPalette.accent)
          Spacer()
          Text("\(block.start.formatted(date: .omitted, time: .shortened)) to \(block.end.formatted(date: .omitted, time: .shortened))")
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(block.title)
            .font(.system(size: 20, weight: .semibold))
          Text(appState.phoneFocusCaption(block))
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        HStack(spacing: 8) {
          Button("Start now") {
            Task {
              await appState.startFocusBlock(id: block.id)
              onOpen()
            }
          }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .frame(maxWidth: .infinity)
          Text(TodayBriefing.durationText(minutes: block.plannedMinutes))
            .font(SerenityType.bodyMedium)
            .foregroundStyle(SerenityPalette.textSecondary)
            .padding(.horizontal, 12)
            .accessibilityLabel("Length: \(TodayBriefing.durationText(minutes: block.plannedMinutes))")
        }
      }
    }
  }

  private var idle: some View {
    PhoneCard(padding: EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)) {
      VStack(alignment: .leading, spacing: 12) {
        Text("FOCUS")
          .font(.system(size: 11, weight: .semibold))
          .tracking(0.9)
          .foregroundStyle(SerenityPalette.textSecondary)
        Text("Nothing planned. Start a session now or book one for later.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
        HStack(spacing: 8) {
          Button("Start focus") { showStart = true }
            .buttonStyle(SerenityPrimaryButtonStyle())
          Button("Plan focus") { showPlan = true }
            .buttonStyle(SerenitySecondaryButtonStyle())
        }
      }
    }
  }
}

struct PhoneFocusPauseButton: View {
  @EnvironmentObject private var appState: AppState
  let block: FocusBlockEntity
  let diameter: CGFloat

  var body: some View {
    let paused = block.status == .paused
    Button {
      PhoneHaptics.tick()
      Task {
        if paused {
          await appState.resumeFocusBlock(id: block.id)
        } else {
          await appState.pauseFocusBlock(id: block.id)
        }
      }
    } label: {
      Image(systemName: paused ? "play.fill" : "pause.fill")
        .font(.system(size: diameter * 0.34, weight: .bold))
        .foregroundStyle(SerenityPalette.windowBackground)
        .frame(width: diameter, height: diameter)
        .background(Circle().fill(SerenityPalette.textPrimary))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(paused ? "Resume focus" : "Pause focus")
  }
}

struct PhoneFocusNudge: View {
  @EnvironmentObject private var appState: AppState
  let block: FocusBlockEntity
  let minutes: Int

  var body: some View {
    Button(minutes < 0 ? "−\(-minutes) min" : "+\(minutes) min") {
      PhoneHaptics.selection()
      Task { await appState.extendFocusBlock(id: block.id, byMinutes: minutes) }
    }
    .buttonStyle(SerenitySecondaryButtonStyle())
    .accessibilityLabel(minutes < 0 ? "Five minutes shorter" : "Five minutes longer")
  }
}

extension AppState {
  /// "Serenity 1.0 · logs time to Deep work", from the session's goal or task.
  func phoneFocusCaption(_ block: FocusBlockEntity) -> String {
    var parts: [String] = []
    if let taskId = block.taskId,
       let task = tasks.first(where: { $0.id == taskId }),
       let projectId = task.projectId,
       let project = projects.first(where: { $0.id == projectId }) {
      parts.append(project.name)
    }
    if let goalID = block.goalId, let goal = goals.first(where: { $0.id == goalID }) {
      parts.append("logs time to \(goal.title)")
    } else {
      parts.append("logs time to every focus-time goal")
    }
    let text = parts.joined(separator: " · ")
    return text.prefix(1).uppercased() + text.dropFirst()
  }
}

/// Full-screen focus with a ring timer. Leaving it keeps the session running.
struct PhoneFocusScreen: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss
  @State private var showLink = false
  @State private var confirmDelete = false

  var body: some View {
    Group {
      if let block = appState.activeFocusBlock {
        TimelineView(.periodic(from: .now, by: 1)) { context in
          content(block, now: context.date)
        }
        .sheet(isPresented: $showLink) {
          FocusLinkSheet(blockID: block.id)
            .environmentObject(appState)
        }
        .confirmationDialog("Delete this focus session?", isPresented: $confirmDelete, titleVisibility: .visible) {
          Button("Delete session", role: .destructive) {
            Task { await appState.deleteFocusBlock(id: block.id) }
          }
        } message: {
          Text(FocusEditSheet.deleteMessage(for: block))
        }
      } else {
        Color.clear.onAppear { dismiss() }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(SerenityPalette.windowBackground.ignoresSafeArea())
    .onChange(of: appState.activeFocusBlock?.id) { _, id in
      if id == nil { dismiss() }
    }
  }

  private func content(_ block: FocusBlockEntity, now: Date) -> some View {
    let paused = block.status == .paused
    let todays = appState.focusBlocks(on: now)
    let position = (todays.firstIndex { $0.id == block.id } ?? 0) + 1
    let minutes = PhoneFocusRing.minutesSoFar(block, now: now)

    return ScrollView {
      VStack(spacing: 22) {
        HStack {
          Button {
            dismiss()
          } label: {
            Label("Today", systemImage: "chevron.left")
              .font(.system(size: 17, weight: .medium))
              .frame(minHeight: 44)
          }
          .buttonStyle(.plain)
          .foregroundStyle(SerenityPalette.accent)
          .accessibilityLabel("Back to Today, session keeps running")
          Spacer()
          Text("\(position) of \(todays.count) today")
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
        }

        ring(block, paused: paused, now: now)

        HStack(spacing: 28) {
          if !block.isOpenEnded { PhoneFocusNudge(block: block, minutes: -5) }
          PhoneFocusPauseButton(block: block, diameter: 72)
          if !block.isOpenEnded { PhoneFocusNudge(block: block, minutes: 5) }
        }

        VStack(spacing: 4) {
          Text(block.title)
            .font(.system(size: 22, weight: .semibold))
            .multilineTextAlignment(.center)
          Text(appState.phoneFocusCaption(block))
            .font(SerenityType.body)
            .foregroundStyle(SerenityPalette.textSecondary)
            .multilineTextAlignment(.center)
        }

        linked(block)

        VStack(spacing: 10) {
          Button("Finish and log \(minutes) min") {
            PhoneHaptics.warning()
            Task { await appState.finishFocusBlock(id: block.id) }
          }
          .buttonStyle(SerenityPrimaryButtonStyle())
          .frame(maxWidth: .infinity)
          Button("Link…") { showLink = true }
            .buttonStyle(SerenitySecondaryButtonStyle())
            .frame(maxWidth: .infinity)
          Text("Also on your Lock Screen and Dynamic Island")
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
          Button("Delete", role: .destructive) {
            if block.activeSeconds(at: Date()) < AppState.quickDeleteSeconds {
              Task { await appState.deleteFocusBlock(id: block.id) }
            } else {
              confirmDelete = true
            }
          }
          .frame(minHeight: 44)
        }
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 8)
    }
  }

  private func ring(_ block: FocusBlockEntity, paused: Bool, now: Date) -> some View {
    let fraction = PhoneFocusRing.fraction(for: block, now: now)
    let tint = paused ? SerenityPalette.attention : SerenityPalette.accent
    return ZStack {
      Circle()
        .stroke(SerenityPalette.border, lineWidth: 12)
      Circle()
        .trim(from: 0, to: fraction)
        .stroke(tint, style: StrokeStyle(lineWidth: 12, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .animation(.linear(duration: 1), value: fraction)
      VStack(spacing: 6) {
        Text(paused ? "Paused" : "Focus session")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(paused ? SerenityPalette.attention : SerenityPalette.textSecondary)
        Text(FocusBlockTiming.clockText(for: block, now: now))
          .font(.system(size: 52, weight: .semibold))
          .monospacedDigit()
          .opacity(paused ? 0.55 : 1)
          .minimumScaleFactor(0.6)
          .lineLimit(1)
        Text(endLine(block, now: now))
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      .padding(28)
    }
    .frame(width: 260, height: 260)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(paused ? "Paused" : "Focus session"), \(FocusBlockTiming.remainingText(for: block, now: now))")
  }

  private func endLine(_ block: FocusBlockEntity, now: Date) -> String {
    guard let end = PhoneFocusRing.endDate(for: block, now: now) else { return "No set length" }
    if FocusBlockTiming.remainingSeconds(for: block, now: now) < 0 {
      return FocusBlockTiming.remainingText(for: block, now: now)
    }
    return "ends \(end.formatted(date: .omitted, time: .shortened))"
  }

  @ViewBuilder
  private func linked(_ block: FocusBlockEntity) -> some View {
    let task = block.taskId.flatMap { id in appState.tasks.first { $0.id == id } }
    let entry = block.journalEntryId.flatMap { id in appState.journalEntries.first { $0.id == id } }
    if task != nil || entry != nil {
      PhoneCard {
        if let task {
          HStack(spacing: 6) {
            PhoneTick(isOn: task.completed, label: task.completed ? "Mark incomplete: \(task.title)" : "Mark complete: \(task.title)") {
              Task { await appState.toggleTaskCompletion(id: task.id) }
            }
            Text(task.title)
              .font(SerenityType.bodyLarge)
              .strikethrough(task.completed, color: SerenityPalette.textSecondary)
              .foregroundStyle(task.completed ? SerenityPalette.textSecondary : SerenityPalette.textPrimary)
            Spacer()
          }
          .frame(minHeight: 52)
        }
        if let entry {
          HStack(spacing: 12) {
            Image(systemName: "book.closed")
              .foregroundStyle(SerenityPalette.textSecondary)
              .accessibilityHidden(true)
            Text(entry.title ?? "Journal entry")
              .font(SerenityType.bodyLarge)
            Spacer()
          }
          .frame(minHeight: 52)
        }
      }
      .accessibilityLabel("Linked tasks")
    }
  }
}

// MARK: - Next up

private struct PhoneNextUpCard: View {
  @EnvironmentObject private var appState: AppState
  let now: Date
  let onFullPlan: () -> Void

  var body: some View {
    let plan = TodayBriefing.planItems(tasks: appState.unsnoozedTasks, focusBlocks: appState.focusBlocks(on: now), day: now, now: now)
    let nextUp = PhoneNextUp.make(timed: plan.timed, untimed: plan.untimed, now: now)

    PhoneCard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16)) {
      PhoneCardHeader(title: "Next up") {
        HStack(spacing: 14) {
          if !appState.showsDayPlan(now: now) {
            PhoneLinkButton(title: "Plan my day") { appState.planMyDay(now: now) }
          }
          PhoneLinkButton(title: "Full plan", action: onFullPlan)
        }
      }
      if nextUp.rows.first?.isNow != true {
        nowLine
      }
      if nextUp.isEmpty {
        Text("Nothing else has a time today.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .padding(.vertical, 12)
      }
      ForEach(nextUp.rows) { row in
        PhoneRowDivider()
        planRow(row)
      }
      if let later = nextUp.later {
        PhoneRowDivider()
        HStack(spacing: 10) {
          Text("Later")
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
            .frame(width: 48, alignment: .leading)
          RoundedRectangle(cornerRadius: 3).stroke(SerenityPalette.textSecondary, lineWidth: 1.5).frame(width: 10, height: 10)
          VStack(alignment: .leading, spacing: 1) {
            Text(later.count == 1 ? "1 more today" : "\(later.count) more today")
              .font(.system(size: 15, weight: .medium))
            Text(later.titles.joined(separator: ", "))
              .font(.system(size: 13))
              .foregroundStyle(SerenityPalette.textSecondary)
              .lineLimit(1)
          }
          Spacer(minLength: 0)
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .onTapGesture(perform: onFullPlan)
      }
    }
  }

  private var nowLine: some View {
    HStack(spacing: 8) {
      Circle().fill(SerenityPalette.attention).frame(width: 8, height: 8)
      Text("Now \(now.formatted(date: .omitted, time: .shortened))")
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(SerenityPalette.attention)
      Rectangle().fill(SerenityPalette.attention).frame(height: 1.5)
    }
    .padding(.bottom, 6)
    .accessibilityElement(children: .combine)
  }

  private func planRow(_ row: PhoneNextUp.Row) -> some View {
    let item = row.item
    return HStack(spacing: 10) {
      Text(row.isNow ? "Now" : item.start.formatted(.dateTime.hour().minute()))
        .font(.system(size: 13, weight: row.isNow ? .semibold : .regular))
        .monospacedDigit()
        .foregroundStyle(row.isNow ? SerenityPalette.attention : SerenityPalette.textSecondary)
        .frame(width: 48, alignment: .leading)
      swatch(item.kind)
      VStack(alignment: .leading, spacing: 1) {
        Text(item.kind == .focus ? "Focus · \(item.title)" : item.title)
          .font(.system(size: 15, weight: .medium))
          .lineLimit(1)
        Text(meta(item))
          .font(.system(size: 13))
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      Spacer(minLength: 0)
    }
    .frame(minHeight: 56)
    .accessibilityElement(children: .combine)
  }

  private func swatch(_ kind: PlanItem.Kind) -> some View {
    RoundedRectangle(cornerRadius: 3, style: .continuous)
      .fill(kind == .focus ? SerenityPalette.accent : (kind == .calendar ? SerenityPalette.textSecondary.opacity(0.55) : Color.clear))
      .overlay(RoundedRectangle(cornerRadius: 3).stroke(kind == .task ? SerenityPalette.textSecondary : Color.clear, lineWidth: 1.5))
      .frame(width: 10, height: 10)
      .accessibilityHidden(true)
  }

  private func meta(_ item: PlanItem) -> String {
    let length = TodayBriefing.durationText(minutes: item.end.timeIntervalSince(item.start) / 60)
    switch item.kind {
    case .calendar: return "\(length) · Calendar"
    case .focus: return length
    case .task: return "Task"
    }
  }
}

// MARK: - Top three

private struct PhoneTopThreeCard: View {
  @EnvironmentObject private var appState: AppState
  @State private var openRowID: String?

  var body: some View {
    let tasks = appState.topThreeTasks()
    if !tasks.isEmpty {
      PhoneCard {
        PhoneCardHeader(title: "Top three") {
          Text("\(tasks.filter(\.completed).count) of \(tasks.count) done")
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
        }
        ForEach(tasks) { task in
          PhoneRowDivider()
          PhoneTaskRow(task: task, openRowID: $openRowID)
        }
      }
    }
  }
}

/// A task with a tick, its project, and swipe to tomorrow, next week or delete.
struct PhoneTaskRow: View {
  @EnvironmentObject private var appState: AppState
  let task: TaskEntity
  @Binding var openRowID: String?
  var onOpen: ((TaskEntity) -> Void)?

  var body: some View {
    HStack(spacing: 6) {
      PhoneTick(isOn: task.completed, label: task.completed ? "Mark incomplete: \(task.title)" : "Mark complete: \(task.title)") {
        Task { await appState.toggleTaskCompletion(id: task.id) }
      }
      VStack(alignment: .leading, spacing: 1) {
        Text(task.title)
          .font(.system(size: 15, weight: .medium))
          .strikethrough(task.completed, color: SerenityPalette.textSecondary)
          .foregroundStyle(task.completed ? SerenityPalette.textSecondary : SerenityPalette.textPrimary)
          .lineLimit(2)
        if let meta = appState.phoneTaskMeta(task) {
          Text(meta)
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
            .lineLimit(1)
        }
      }
      .padding(.vertical, 8)
      Spacer(minLength: 0)
    }
    .frame(minHeight: 56)
    .contentShape(Rectangle())
    .onTapGesture { onOpen?(task) }
    .serenitySwipeActions(rowID: task.id, openRowID: $openRowID, actions: swipeActions)
  }

  private var swipeActions: [SerenitySwipeAction] {
    let calendar = Calendar.current
    let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? Date()
    let nextWeek = PhoneTaskList.nextWeek()
    let deleted = task
    // Done is the tick on the row itself, so the swipe keeps to moving and deleting.
    return [
      SerenitySwipeAction(id: "tomorrow", title: "Tomorrow", systemImage: "sunrise", tint: SerenityPalette.accent) {
        Task { await appState.scheduleTask(id: task.id, on: tomorrow) }
      },
      SerenitySwipeAction(id: "week", title: "Next week", systemImage: "calendar", tint: Color.gray) {
        Task { await appState.scheduleTask(id: task.id, on: nextWeek) }
      },
      SerenitySwipeAction(id: "delete", title: "Delete", systemImage: "trash", tint: Color.red) {
        PhoneHaptics.warning()
        Task {
          await appState.deleteTask(id: deleted.id)
          appState.offerUndo("Deleted “\(deleted.title)”") { [weak appState] in
            await appState?.restoreTask(deleted)
          }
        }
      },
    ]
  }
}

extension AppState {
  /// "Serenity 1.0 · due Thu", or nil when there is nothing worth a second line.
  func phoneTaskMeta(_ task: TaskEntity, now: Date = Date()) -> String? {
    var parts: [String] = []
    if let projectId = task.projectId, let project = projects.first(where: { $0.id == projectId }) {
      parts.append(project.name)
    }
    if let due = task.dueDate, !Calendar.current.isDate(due, inSameDayAs: now) {
      parts.append(SerenityDateText.due(due, now: now))
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }
}

// MARK: - Routines

private struct PhoneRoutinesCard: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject private var healthLink = PhoneHealthLink.shared
  let now: Date

  var body: some View {
    let summaries = appState.routineSummaries(now: now).filter(\.isScheduledToday)
    let done = summaries.filter { $0.today == .done }.count

    PhoneCard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16)) {
      PhoneCardHeader(title: "Routines") {
        PhoneLinkButton(title: summaries.isEmpty ? "All routines" : "\(done) of \(summaries.count) · All routines") {
          appState.setSection(.routines)
        }
      }
      if healthLink.notice != nil {
        PhoneRowDivider()
        PhoneWatchTickBanner()
      }
      if summaries.isEmpty {
        Text("No routines today.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
          .padding(.bottom, 12)
      }
      ForEach(summaries) { summary in
        PhoneRowDivider()
        PhoneRoutineRow(summary: summary)
      }
    }
    .phoneHealthRefresh(appState)
  }
}

struct PhoneRoutineRow: View {
  @EnvironmentObject private var appState: AppState
  let summary: RoutineSummary
  @State private var workoutRequest: PhoneWorkoutRequest?

  var body: some View {
    let done = summary.today == .done
    let workout = summary.routine.isWorkout
    HStack(spacing: 6) {
      PhoneTick(isOn: done, round: true, label: done ? "Mark \(summary.routine.title) not done today" : "Mark \(summary.routine.title) done today") {
        Task { await appState.toggleRoutineDone(id: summary.routine.id) }
      }
      VStack(alignment: .leading, spacing: 1) {
        Text(summary.routine.title)
          .font(.system(size: 15, weight: .medium))
          .lineLimit(1)
        Text(workout ? workoutMeta : summary.phoneMeta)
          .font(.system(size: 13))
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(1)
      }
      .padding(.vertical, 8)
      Spacer(minLength: 4)
      if workout, let title = startTitle {
        Button(title) { workoutRequest = appState.phoneWorkoutRequest(routineId: summary.routine.id) }
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(SerenityPalette.primaryActionForeground)
          .padding(.horizontal, 13)
          .frame(minHeight: 34)
          .background(SerenityPalette.primaryActionBackground, in: Capsule())
          .frame(minHeight: 44)
          .buttonStyle(.plain)
          .accessibilityLabel("\(title) \(summary.routine.title)")
      } else {
        if !workout { PhoneRoutineDots(marks: summary.lastSevenDays) }
        Text(workout ? (summary.weekProgress.map { "\($0.done) of \($0.target)" } ?? summary.streakLabel) : summary.streakLabel)
          .font(.system(size: 13, weight: .medium))
          .monospacedDigit()
          .foregroundStyle(summary.streak == 0 && summary.wasReset ? SerenityPalette.attention : SerenityPalette.textPrimary)
          .frame(minWidth: 54, alignment: .trailing)
      }
    }
    .frame(minHeight: 56)
    .phoneWorkoutLauncher($workoutRequest)
  }

  /// Start until ticked; Resume while a logged workout is open.
  private var startTitle: String? {
    let today = appState.todayWorkout(routineId: summary.routine.id)
    if let today, today.hasSets, !today.isFinished { return "Resume" }
    return summary.today == .done ? nil : "Start"
  }

  private var workoutMeta: String {
    if let line = appState.workoutRowSummary(routineId: summary.routine.id) { return line }
    if let progress = summary.weekProgress { return "\(progress.done) of \(progress.target) this week" }
    return summary.phoneMeta
  }
}

struct PhoneRoutineDots: View {
  let marks: [RoutineDayMark]

  var body: some View {
    HStack(spacing: 3) {
      ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
        RoundedRectangle(cornerRadius: 2, style: .continuous)
          .fill(color(mark))
          .overlay(RoundedRectangle(cornerRadius: 2).stroke(mark == .open ? SerenityPalette.textSecondary : Color.clear, lineWidth: 1))
          .frame(width: 8, height: 8)
      }
    }
    .accessibilityHidden(true)
  }

  private func color(_ mark: RoutineDayMark) -> Color {
    switch mark {
    case .done: return SerenityPalette.routineAccent
    case .skipped: return SerenityPalette.attention.opacity(0.7)
    case .missed: return SerenityPalette.border
    case .open: return Color.clear
    case .off: return SerenityPalette.thinBorder
    }
  }
}

extension RoutineSummary {
  /// "Morning · 5 a week".
  var phoneMeta: String {
    let time: String
    switch routine.timeOfDay {
    case .morning: time = "Morning"
    case .afternoon: time = "Afternoon"
    case .evening: time = "Evening"
    case .anytime: time = "Any time"
    }
    return "\(time) · \(routine.schedule.title)"
  }
}

// MARK: - Goals

private struct PhoneGoalsCard: View {
  @EnvironmentObject private var appState: AppState

  var body: some View {
    let reports = appState.goalReports()
      .filter { $0.kind != .area && $0.goal.status == .active }
      .sorted { lhs, rhs in
        if lhs.needsAttention != rhs.needsAttention { return lhs.needsAttention }
        return lhs.fraction > rhs.fraction
      }
      .prefix(3)

    PhoneCard(padding: EdgeInsets(top: 4, leading: 16, bottom: 16, trailing: 16)) {
      PhoneCardHeader(title: "Goals on pace") {
        PhoneLinkButton(title: "All goals") { appState.setSection(.goals) }
      }
      if reports.isEmpty {
        Text("Set a goal and its pace shows up here.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
      }
      VStack(alignment: .leading, spacing: 16) {
        ForEach(Array(reports)) { report in
          PhoneGoalPaceRow(report: report)
        }
      }
    }
  }
}

struct PhoneGoalPaceRow: View {
  @EnvironmentObject private var appState: AppState
  let report: GoalReport
  var onLog: ((GoalReport) -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(report.goal.title)
          .font(.system(size: 15, weight: .medium))
          .lineLimit(1)
        Spacer(minLength: 6)
        Text(report.statusLabel)
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(report.statusTint)
      }
      GoalPaceBar(fraction: report.fraction, expected: report.isPaused ? nil : report.expectedFraction, tint: report.statusTint)
      HStack(alignment: .center, spacing: 8) {
        Text(report.paceLine())
          .font(.system(size: 13))
          .foregroundStyle(SerenityPalette.textSecondary)
          .lineLimit(2)
        Spacer(minLength: 6)
        if report.isManual, !report.needsSetup {
          quickLog
        }
      }
    }
    .contentShape(Rectangle())
    .onTapGesture {
      appState.focusedGoalID = report.id
      appState.setSection(.goals)
    }
  }

  private var quickAmount: Double {
    if report.logsByOne { return 1 }
    let presets = report.logPresets
    return presets.count > 1 ? presets[1] : (presets.first ?? 1)
  }

  private var quickLog: some View {
    Button("+\(report.amountPhrase(quickAmount))") {
      if let onLog {
        onLog(report)
      } else {
        Task { await appState.phoneQuickLog(report, amount: quickAmount) }
      }
    }
    .font(.system(size: 14, weight: .medium))
    .padding(.horizontal, 14)
    .frame(minHeight: 44)
    .background(SerenityPalette.panelBackgroundRaised, in: Capsule())
    .overlay(Capsule().stroke(SerenityPalette.border, lineWidth: 1))
    .buttonStyle(.plain)
    .accessibilityLabel("Log \(report.amountPhrase(quickAmount)) for \(report.goal.title)")
  }
}

extension AppState {
  /// Logs a check-in and offers Undo, which removes that one check-in.
  func phoneQuickLog(_ report: GoalReport, amount: Double, note: String? = nil) async {
    let before = Set((goals.first { $0.id == report.goal.id }?.config.checkIns ?? []).map(\.id))
    await checkInGoal(id: report.goal.id, amount: amount, note: note)
    guard let added = goals.first(where: { $0.id == report.goal.id })?.config.checkIns?.first(where: { !before.contains($0.id) }) else { return }
    PhoneHaptics.success()
    offerUndo(amount == 0 ? "Logged on \(report.goal.title)" : "Logged \(report.amountPhrase(amount)) on \(report.goal.title)") { [weak self] in
      await self?.removeGoalCheckIn(goalID: report.goal.id, checkInID: added.id)
    }
  }
}

// MARK: - Shutdown

private struct PhoneShutdownCard: View {
  @EnvironmentObject private var appState: AppState

  var body: some View {
    PhoneCard(padding: EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)) {
      HStack(spacing: 12) {
        Image(systemName: "moon")
          .font(.system(size: 18))
          .foregroundStyle(SerenityPalette.textSecondary)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(appState.isShutdownDone ? "Day closed" : "Evening shutdown")
            .font(.system(size: 17, weight: .semibold))
          Text(appState.isShutdownDone
            ? "Tomorrow's top three are set."
            : "Close loops, pick tomorrow's top three, one journal line")
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 8)
        Button(appState.isShutdownDone ? "Again" : "Start") {
          appState.isShutdownPresented = true
        }
        .buttonStyle(SerenitySecondaryButtonStyle())
      }
    }
  }
}
#endif
