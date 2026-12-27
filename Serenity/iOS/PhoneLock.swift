#if os(iOS)
import SwiftUI

/// The locked app as it looks on the iPhone: the landscape with nothing on it, and a ring where the day will be.
/// It only draws; the lock itself is in `LocalLockOverlayView`.
struct PhoneLockFace: View {
  var isReading = false
  var isUnlocked = false
  var hasMissed = false
  var shakes: CGFloat = 0
  var usesFace = true
  var prompt = ""
  var ringLabel = ""
  /// Nil until the sensor was asked.
  var showsPassword: Bool?
  var warning: String?
  @Binding var password: String
  @Binding var reveals: Bool
  var isTyping: FocusState<Bool>.Binding
  var isChecking = false
  var takesNoPassword = false
  var canOpen = false
  /// The way back to the sensor, when there is one.
  var sensorTitle: String?
  let useSensor: () -> Void
  let usePassword: () -> Void
  let open: () -> Void
  let backToSensor: () -> Void
  let forgot: () -> Void

  @StateObject private var land = PhoneLand()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    PhonePlaced { places in
      TimelineView(.everyMinute) { context in page(places, now: context.date) }
    }
    .ignoresSafeArea(.keyboard)
    .background { PhoneSkyFollower(land: land, stage: land.stage, isInSight: true) }
  }

  private func page(_ places: PhonePlaces, now: Date) -> some View {
    let layout = places.land
    // Nothing of the day shows before it is unlocked, so its hill is the one of an empty day.
    let empty = DayShape.make(tasks: [], now: now)
    return ZStack(alignment: .topLeading) {
      PhoneLandView(land: land)
      // The empty sheet of Today.
      UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .circular).fill(PhoneLook.background)
        .frame(height: places.size.height - layout.horizon).offset(y: layout.horizon)
      VStack(alignment: .leading, spacing: 7) {
        Text(TodayBriefing.greeting(now: now))
          .look(SerenityLook.TextStyle(size: 44, weight: .light, tracking: -0.04, scalesWith: .largeTitle, growth: 1.15))
          .lineLimit(1).minimumScaleFactor(0.6)
          .frame(height: places.figure)
        Text("Your day is locked").look(PhoneText.figureLine).opacity(0.84)
      }
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isHeader)
      .padding(.horizontal, 24)
      .offset(y: places.words)
      Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)).replacingOccurrences(of: ",", with: ""))
        .look(PhoneText.date).opacity(0.8)
        .padding(.horizontal, 24)
        .frame(height: 44)
        .offset(y: places.bar)
      VStack(spacing: 16) {
        if showsPassword == true { entry } else if showsPassword == false { ring }
        if let warning { Text(warning).look(PhoneText.note).foregroundStyle(PhoneLook.late).multilineTextAlignment(.center) }
      }
      .padding(.horizontal, 22)
      .frame(maxWidth: .infinity)
      // The ring stands clear of the system's own Face ID box in the middle, the password clear of the keyboard.
      .offset(y: showsPassword == true ? layout.horizon + 34 : max(places.size.height * 0.61, layout.horizon + 40))
    }
    .frame(width: places.size.width, height: places.size.height, alignment: .topLeading)
    .foregroundStyle(PhoneSky.ink(land.stage.takesDarkText))
    .onChange(of: layout, initial: true) { place(layout, empty) }
    .onChange(of: scheme) { place(layout, empty) }
    .onChange(of: now) { land.stage.tick(empty.now) }
  }

  private func place(_ layout: LandscapeLayout, _ day: DayShape) {
    guard layout.width > 0 else { return }
    land.stage.reduceMotion = reduceMotion
    land.stage.place(layout, theme: LandscapeTheme(dark: scheme == .dark))
    land.stage.setHill(day, over: 0)
    land.stage.tick(day.now)
    land.followStatusBar()
  }

  // MARK: The ring

  private var ring: some View {
    VStack(spacing: 14) {
      Button(action: useSensor) { circle }
        .buttonStyle(RingPress())
        .disabled(isReading || isUnlocked)
        .accessibilityLabel(ringLabel)
      VStack(spacing: 0) {
        Text(prompt).look(PhoneText.row).foregroundStyle(PhoneLook.ink)
          .contentTransition(.opacity)
          .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isReading)
        Button("Use password", action: usePassword).buttonStyle(PhoneQuietStyle()).keyboardShortcut(.defaultAction)
      }
      .opacity(isUnlocked ? 0 : 1)
    }
  }

  private var circle: some View {
    ZStack {
      Circle().strokeBorder(isUnlocked ? PhoneLook.ink : hasMissed ? PhoneLook.late : PhoneLook.ink.opacity(0.2), lineWidth: 1.5)
      if isReading && !isUnlocked {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
          Circle().inset(by: 0.75).trim(from: 0, to: 0.28)
            .stroke(PhoneLook.sun, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            .rotationEffect(.degrees(reduceMotion ? -90 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.6) / 2.6 * 360))
        }
      }
      if isUnlocked { SerenityIconView(.tick, size: 42, line: 1.5) } else { Image(systemName: usesFace ? "faceid" : "touchid").font(.system(size: 44, weight: .ultraLight)) }
    }
    .foregroundStyle(PhoneLook.ink)
    .frame(width: 104, height: 104)
    .contentShape(Circle())
    // Inside the shake, which keeps its own timing.
    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isReading)
    .modifier(LockShake(animatableData: shakes))
    .animation(.easeOut(duration: 0.2), value: isUnlocked)
  }

  /// The plain style fades a disabled button, and this one is disabled while it shows the tick.
  private struct RingPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.7 : 1) }
  }

  // MARK: The password

  private var entry: some View {
    VStack(spacing: 6) {
      HStack(spacing: 4) {
        Group {
          if reveals { TextField("", text: $password, prompt: hint) } else { SecureField("", text: $password, prompt: hint) }
        }
        .look(SerenityLook.TextStyle(size: 18))
        .foregroundStyle(PhoneLook.ink)
        .tint(PhoneLook.sun)
        .focused(isTyping)
        .submitLabel(.go)
        .onSubmit(open)
        .accessibilityLabel("Password")
        if !password.isEmpty { Button(reveals ? "Hide" : "Show") { reveals.toggle() }.buttonStyle(PhoneQuietStyle()).accessibilityLabel(reveals ? "Hide password" : "Show password") }
        if isChecking { ProgressView().frame(width: 68) } else { Button("Open", action: open).buttonStyle(PhoneLightStyle()).disabled(!canOpen) }
      }
      .padding(.leading, 20)
      .padding(.trailing, 7)
      .frame(minHeight: 56)
      .overlay(Capsule().strokeBorder(PhoneLook.ink.opacity(0.2), lineWidth: 1))
      .disabled(takesNoPassword)
      .onAppear { isTyping.wrappedValue = true }
      HStack(spacing: 4) {
        if let sensorTitle { Button(sensorTitle, action: backToSensor).disabled(takesNoPassword || isReading) }
        Button("Forgot your password?", action: forgot)
      }
      .buttonStyle(PhoneQuietStyle())
    }
  }

  private var hint: Text { Text("Password").foregroundStyle(PhoneLook.dim) }
}
#endif
