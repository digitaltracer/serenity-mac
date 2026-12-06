#if os(iOS)
import SwiftUI

private struct PhoneGoalEditorTarget: Identifiable {
  let goal: GoalEntity?
  var id: String { goal?.id ?? "new" }
}

/// Goals in the Mac's three shapes, with a log sheet for the ones you count by hand.
struct PhoneGoalsView: View {
  @EnvironmentObject private var appState: AppState
  @State private var editorTarget: PhoneGoalEditorTarget?
  @State private var logReport: GoalReport?
  @State private var showStartFocus = false
  @State private var highlightedGoalID: String?

  var body: some View {
    let reports = appState.goalReports()
    let active = reports.filter { $0.goal.status != .completed }
    let finished = reports.filter { $0.goal.status == .completed }

    ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          header
          if reports.isEmpty {
            PhoneCard(padding: EdgeInsets(top: 20, leading: 16, bottom: 20, trailing: 16)) {
              VStack(alignment: .leading, spacing: 10) {
                Text("No goals yet")
                  .font(.system(size: 17, weight: .semibold))
                Text("A finish line, a weekly or monthly habit, or an area to keep alive.")
                  .font(SerenityType.body)
                  .foregroundStyle(SerenityPalette.textSecondary)
                Button("Create your first goal") { editorTarget = PhoneGoalEditorTarget(goal: nil) }
                  .buttonStyle(SerenityPrimaryButtonStyle())
              }
            }
          } else {
            GoalSummaryPills(reports: active)
            if active.contains(where: { $0.kind != .area && !$0.needsSetup }) {
              Text("The line on each bar is where an even pace puts you today.")
                .font(.system(size: 13))
                .foregroundStyle(SerenityPalette.textSecondary)
            }
            ForEach(GoalKind.allCases, id: \.self) { kind in
              let group = active.filter { $0.kind == kind }
              if !group.isEmpty {
                groupTitle(kind.groupTitle)
                ForEach(group) { report in
                  goalCard(report)
                }
              }
            }
            if !finished.isEmpty {
              groupTitle("Finished")
              ForEach(finished) { report in
                goalCard(report)
              }
            }
          }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
      }
      .onAppear { revealFocusedGoal(proxy) }
      .onChange(of: appState.focusedGoalID) { _, _ in revealFocusedGoal(proxy) }
      .onChange(of: appState.goals.count) { _, _ in revealFocusedGoal(proxy) }
    }
    .refreshable { await appState.refreshCoreWorkflowData() }
    .onAppear { Task { await appState.refreshCoreWorkflowData() } }
    .sheet(item: $editorTarget) { target in
      GoalEditorSheet(goal: target.goal, projects: appState.projects.filter { !$0.archived }, routines: appState.routines.filter { !$0.archived }) { draft in
        Task {
          if let goal = target.goal {
            await appState.updateGoal(id: goal.id, with: draft)
          } else {
            await appState.createGoal(draft)
          }
        }
      }
      .environmentObject(appState)
    }
    .sheet(item: Binding(get: { logReport.map(PhoneLogTarget.init) }, set: { logReport = $0?.report })) { target in
      PhoneGoalLogSheet(report: target.report)
        .environmentObject(appState)
    }
    .sheet(isPresented: $showStartFocus) {
      NavigationStack {
        ScrollView { FocusStartPopover().padding(16) }
          .navigationTitle("Start focus")
          .navigationBarTitleDisplayMode(.inline)
      }
      .environmentObject(appState)
      .presentationDetents([.medium, .large])
    }
  }

  /// Scrolls to the goal a link or Today asked for, flashes it, then clears the request as the Mac does.
  /// Waits for the goals to load so a cold-start link is not dropped.
  private func revealFocusedGoal(_ proxy: ScrollViewProxy) {
    guard let id = appState.focusedGoalID, appState.goals.contains(where: { $0.id == id }) else { return }
    appState.focusedGoalID = nil
    withAnimation(.easeInOut(duration: 0.3)) {
      proxy.scrollTo(id, anchor: .center)
    }
    withAnimation(.easeIn(duration: 0.2)) { highlightedGoalID = id }
    Task { @MainActor in
      try? await Task.sleep(nanoseconds: 1_600_000_000)
      guard highlightedGoalID == id else { return }
      withAnimation(.easeOut(duration: 0.6)) { highlightedGoalID = nil }
    }
  }

  private var header: some View {
    HStack(alignment: .bottom) {
      Text("Goals")
        .font(.system(size: 34, weight: .bold))
        .accessibilityAddTraits(.isHeader)
      Spacer()
      roundButton("calendar.badge.checkmark", label: "Weekly review") { appState.setSection(.review) }
      roundButton("plus", label: "New goal") { editorTarget = PhoneGoalEditorTarget(goal: nil) }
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

  private func groupTitle(_ title: String) -> some View {
    Text(title.uppercased())
      .font(.system(size: 11, weight: .semibold))
      .tracking(0.9)
      .foregroundStyle(SerenityPalette.textSecondary)
      .padding(.top, 8)
  }

  private func goalCard(_ report: GoalReport) -> some View {
    let projectName = report.goal.config.projectId.flatMap { id in appState.projects.first { $0.id == id }?.name }
    let routineName = report.goal.config.routineId.flatMap { id in appState.routines.first { $0.id == id }?.title }
    return PhoneCard(padding: EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(report.goal.title)
            .font(.system(size: 17, weight: .semibold))
          Spacer(minLength: 6)
          Text(report.statusLabel)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(report.statusTint)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(report.statusTint.opacity(0.14), in: Capsule())
        }
        if report.kind == .area {
          GoalActivityStrip(days: report.activityDays)
        } else if !report.needsSetup {
          GoalPaceBar(fraction: report.fraction, expected: report.isPaused ? nil : report.expectedFraction, tint: report.statusTint)
            .accessibilityLabel(report.paceLine())
        }
        Text(report.needsSetup
          ? "Pick what moves it: amounts you log, a routine you tick, or tasks in a project."
          : report.paceLine())
          .font(.system(size: 13))
          .foregroundStyle(SerenityPalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 8) {
          Text(report.sourceLine(projectName: projectName, routineName: routineName))
            .font(.system(size: 13))
            .foregroundStyle(SerenityPalette.textSecondary)
            .lineLimit(2)
          Spacer(minLength: 6)
          action(for: report)
        }
      }
    }
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .stroke(SerenityPalette.accent, lineWidth: 2)
        .opacity(highlightedGoalID == report.id ? 1 : 0)
        .allowsHitTesting(false)
    )
    .id(report.id)
    .contextMenu {
      Button("Edit") { editorTarget = PhoneGoalEditorTarget(goal: report.goal) }
      if report.goal.status == .active {
        if report.isPaused {
          Button("Resume") { Task { await appState.resumeGoal(id: report.goal.id) } }
        } else {
          Button("Pause this week") { Task { await appState.pauseGoalForWeek(id: report.goal.id) } }
        }
      }
      Button("Delete", role: .destructive) { Task { await appState.deleteGoal(id: report.goal.id) } }
    }
  }

  @ViewBuilder
  private func action(for report: GoalReport) -> some View {
    if report.goal.status != .active {
      EmptyView()
    } else if report.needsSetup {
      pill("Choose what counts") { editorTarget = PhoneGoalEditorTarget(goal: report.goal) }
    } else if report.kind == .area {
      pill("Log something") { logReport = report }
    } else {
      switch report.source {
      case .manual:
        pill(report.unit.isEmpty ? "Log" : "Log \(report.unit)") { logReport = report }
      case .projectTasks:
        pill("Open project") { appState.setSection(.projects) }
      case .focusTime:
        pill("Start focus") { showStartFocus = true }
      case .routine:
        pill(report.isPaused ? "Resume" : "Pause this week") {
          Task {
            if report.isPaused {
              await appState.resumeGoal(id: report.goal.id)
            } else {
              await appState.pauseGoalForWeek(id: report.goal.id)
            }
          }
        }
      case .completedTasks, .journalEntries:
        EmptyView()
      }
    }
  }

  private func pill(_ title: String, action: @escaping () -> Void) -> some View {
    Button(title, action: action)
      .font(.system(size: 14, weight: .medium))
      .padding(.horizontal, 14)
      .frame(minHeight: 44)
      .background(SerenityPalette.panelBackgroundRaised, in: Capsule())
      .overlay(Capsule().stroke(SerenityPalette.border, lineWidth: 1))
      .buttonStyle(.plain)
  }
}

private struct PhoneLogTarget: Identifiable {
  let report: GoalReport
  var id: String { report.id }
}

/// Three one-tap amounts, a stepper for anything else, and where the goal lands before you commit.
struct PhoneGoalLogSheet: View {
  @EnvironmentObject private var appState: AppState
  @Environment(\.dismiss) private var dismiss
  let report: GoalReport

  @State private var amount: Double
  @State private var note = ""
  @State private var saving = false

  init(report: GoalReport) {
    self.report = report
    let presets = report.logPresets
    _amount = State(initialValue: report.kind == .area ? 1 : (presets.count > 1 ? presets[1] : (presets.first ?? 1)))
  }

  private var step: Double { GoalLogPreview.step(for: report) }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          VStack(alignment: .leading, spacing: 4) {
            Text(report.goal.title)
              .font(.system(size: 15))
              .foregroundStyle(SerenityPalette.textSecondary)
            if let last = report.lastCheckIn {
              Text("Last: \(report.amountPhrase(last.amount)) \(SerenityDateText.elapsed(last.date))")
                .font(.system(size: 13))
                .foregroundStyle(SerenityPalette.textSecondary)
            }
          }

          if report.kind != .area {
            HStack(spacing: 10) {
              ForEach(report.logPresets.prefix(3), id: \.self) { preset in
                let selected = preset == amount
                Button {
                  PhoneHaptics.selection()
                  amount = preset
                } label: {
                  Text("+\(report.amountPhrase(preset))")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(selected ? SerenityPalette.accent.opacity(0.18) : SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(selected ? SerenityPalette.accent : SerenityPalette.border, lineWidth: selected ? 1.5 : 1))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
              }
            }

            VStack(alignment: .leading, spacing: 8) {
              Text("Other amount")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(SerenityPalette.textSecondary)
              HStack(spacing: 12) {
                stepperButton("minus", label: "Less") { amount = max(step, amount - step) }
                Text(report.amountPhrase(amount))
                  .font(.system(size: 22, weight: .semibold))
                  .monospacedDigit()
                  .frame(maxWidth: .infinity)
                stepperButton("plus", label: "More") { amount += step }
              }
              .padding(6)
              .background(SerenityPalette.inputBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
          }

          VStack(alignment: .leading, spacing: 8) {
            Text(report.kind == .area ? "What you did" : "Note (optional)")
              .font(.system(size: 13, weight: .medium))
              .foregroundStyle(SerenityPalette.textSecondary)
            TextField(report.kind == .area ? "Booked the dentist" : "Felt slow", text: $note, axis: .vertical)
              .lineLimit(1...4)
              .padding(12)
              .background(SerenityPalette.inputBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          }

          if report.kind != .area {
            Text("After this: \(GoalLogPreview.afterLine(goal: report.goal, amount: amount, inputs: appState.goalProgressInputs))")
              .font(SerenityType.bodyLarge)
              .foregroundStyle(SerenityPalette.textPrimary)
              .fixedSize(horizontal: false, vertical: true)
          }

          Button(addTitle) { add() }
            .buttonStyle(SerenityPrimaryButtonStyle())
            .frame(maxWidth: .infinity)
            .disabled(saving || (report.kind == .area && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        }
        .padding(20)
      }
      .navigationTitle(report.kind == .area ? "Log something" : (report.unit.isEmpty ? "Log progress" : "Log \(report.unit)"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
      }
    }
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
  }

  private var addTitle: String {
    report.kind == .area ? "Add" : "Add \(report.amountPhrase(amount))"
  }

  private func stepperButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
    Button {
      PhoneHaptics.selection()
      action()
    } label: {
      Image(systemName: symbol)
        .font(.system(size: 18, weight: .semibold))
        .frame(width: 48, height: 48)
        .background(SerenityPalette.panelBackgroundRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    .buttonStyle(.plain)
    .accessibilityLabel("\(label) by \(report.amountPhrase(step))")
  }

  private func add() {
    saving = true
    let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
    let logged = report.kind == .area ? 0 : amount
    Task {
      await appState.phoneQuickLog(report, amount: logged, note: trimmed.isEmpty ? nil : trimmed)
      saving = false
      dismiss()
    }
  }
}
#endif
