import SwiftUI

/// Small pictures of movements for lists, drawn once and kept while there is memory for them.
actor MovementStills {
  static let shared = MovementStills()

  private final class Kept { let image: CGImage; init(_ image: CGImage) { self.image = image } }
  private static let kept: NSCache<NSString, Kept> = {
    let cache = NSCache<NSString, Kept>()
    cache.countLimit = 400
    return cache
  }()
  private var renderer: MovementRenderer?

  private static func key(_ clip: String, _ size: Int, _ aspect: CGFloat, _ look: MovementLook) -> NSString { "\(clip)-\(size)-\(aspect)-\(look.light)-\(look.edge)" as NSString }

  /// One that is already drawn, for the first frame of a row.
  nonisolated static func ready(_ clip: String, size: Int, aspect: CGFloat = 1, look: MovementLook) -> CGImage? { kept.object(forKey: key(clip, size, aspect, look))?.image }

  /// `size` is the height in pixels; `aspect` is width over height.
  func image(_ clip: String, size: Int, aspect: CGFloat = 1, look: MovementLook) -> CGImage? {
    if let image = Self.ready(clip, size: size, aspect: aspect, look: look) { return image }
    guard !Task.isCancelled else { return nil }
    if renderer == nil { renderer = MovementRenderer() }
    guard let renderer, let loaded = try? MovementLibrary.shared.load(clip) else { return nil }
    let stage = MovementStage(loaded)
    stage.still = true
    stage.look = look
    stage.padding = aspect > 1 ? 0.92 : 0.84
    stage.frame = Float(loaded.frames) / 2
    if Self.showsBack(loaded.entry) { stage.setAngle(yaw: 2.5, pitch: 0.12) }
    var scene = stage.scene(aspect: Float(aspect))
    scene.lines = []
    guard let image = renderer.image(scene, width: Int(CGFloat(size) * aspect), height: size) else { return nil }
    Self.kept.setObject(Kept(image), forKey: Self.key(clip, size, aspect, look))
    return image
  }

  /// Lifts for the back of the body are told apart from behind.
  private static func showsBack(_ entry: MovementEntry) -> Bool {
    guard let first = entry.muscles.first?.name, !entry.muscles.isEmpty else { return false }
    return ["Lats", "Upper Back", "Traps", "Rear Delts", "Lower Back", "Hamstrings"].contains(first) && !entry.id.contains("pulldown") && !entry.id.contains("curl")
  }
}

/// A movement's still, with `placeholder` until it is drawn.
struct MovementStillView<Placeholder: View>: View {
  let clip: String
  let side: CGFloat
  var aspect: CGFloat = 1
  @ViewBuilder let placeholder: Placeholder

  @Environment(\.displayScale) private var scale
  @Environment(\.colorScheme) private var scheme
  @State private var image: CGImage?

  var body: some View {
    let look = MovementLook.tile(scheme), size = Int((side * scale).rounded()), shown = image ?? MovementStills.ready(clip, size: size, aspect: aspect, look: look)
    ZStack {
      if let shown { Image(decorative: shown, scale: scale).resizable().scaledToFill() } else { placeholder }
    }
    .task(id: "\(clip)-\(scheme)-\(size)") {
      // Rows that only fly past shouldn't cost a picture.
      if MovementStills.ready(clip, size: size, aspect: aspect, look: look) == nil { try? await Task.sleep(for: .milliseconds(60)) }
      guard !Task.isCancelled else { return }
      image = await MovementStills.shared.image(clip, size: size, aspect: aspect, look: look)
    }
  }
}
