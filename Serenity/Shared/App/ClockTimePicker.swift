import SwiftUI

/// Settings' time of day picker, shared by Nudges and Your day.
struct ClockTimePicker: View {
  let label: String
  @Binding var time: ClockTime

  var body: some View {
    DatePicker(
      label,
      selection: Binding(
        get: { time.on(Date()) ?? Date() },
        set: { time = ClockTime($0) }
      ),
      displayedComponents: .hourAndMinute
    )
    .labelsHidden()
    #if os(macOS)
    .datePickerStyle(.stepperField)
    #endif
    .fixedSize()
  }
}
