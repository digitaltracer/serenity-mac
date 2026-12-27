import SwiftUI

/// A movement standing on whatever is behind it, in the landscape's light but without its hills.
struct MovementStand: View {
  let clip: String?
  var kg: Double?
  var mistake: MovementMistake?
  /// The muscles of a week on a body that stands still.
  var levels: [String: Float]?
  var yaw: Float?
  /// Room under the feet, and above the head.
  var foot = 14.0
  var head = 10.0
  /// Keeps people the same size from one exercise to the next; nil fills the room.
  var perMetre: Double?
  var turns = false
  var onMuscle: ((_ group: Int, _ name: String?) -> Void)?

  @StateObject private var ground = LandscapeStage()

  var body: some View {
    GeometryReader { box in
      let size = box.size, tall = max(size.height - foot - head, 1)
      LandscapeBody(
        stage: ground, clip: clip, kg: kg, spot: MovementSpot(x: size.width / 2, foot: 0, width: size.width * 0.94, height: tall, perMetre: perMetre ?? tall / 1.95),
        turns: turns, mistake: mistake, levels: levels, yaw: yaw, onMuscle: onMuscle
      )
      .onChange(of: size, initial: true) { _, size in ground.place(LandscapeLayout(width: size.width, height: size.height, horizon: size.height - foot), theme: .trueBlack) }
    }
  }
}
