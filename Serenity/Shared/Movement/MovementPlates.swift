import Foundation
import simd

/// Which plates make up a weight, and how each one looks.
enum MovementPlates {
  struct Disc {
    var weight: Double
    var radius: Float
    var thickness: Float
    var stripe: UInt32
  }

  static let bar = [
    Disc(weight: 20, radius: 0.225, thickness: 0.034, stripe: 0x2F6FE8),
    Disc(weight: 10, radius: 0.168, thickness: 0.027, stripe: 0x2FB06C),
    Disc(weight: 5, radius: 0.132, thickness: 0.022, stripe: 0xE2E2E2),
    Disc(weight: 2.5, radius: 0.102, thickness: 0.018, stripe: 0xE3A53A),
    Disc(weight: 1.25, radius: 0.08, thickness: 0.014, stripe: 0x98A0AA),
  ]
  static let bell = [
    Disc(weight: 10, radius: 0.1, thickness: 0.03, stripe: 0x2F6FE8),
    Disc(weight: 5, radius: 0.086, thickness: 0.024, stripe: 0xE2E2E2),
    Disc(weight: 2, radius: 0.07, thickness: 0.015, stripe: 0xE3A53A),
    Disc(weight: 1, radius: 0.056, thickness: 0.012, stripe: 0x2FB06C),
  ]

  static func discs(_ kind: MovementMount.Kind) -> [Disc] { kind == .bell ? bell : bar }

  /// Plates on one side, heaviest first, as many as fit. `rest` is what these plates can't make up.
  static func side(_ mount: MovementMount, kg: Double) -> (plates: [Double], rest: Double) {
    guard mount.kind != .stack else { return ([], 0) }
    var left = max(kg - mount.own, 0) / 2, plates: [Double] = []
    var room = [Float](repeating: mount.end - mount.start, count: max(mount.axes.count, 1))
    for disc in discs(mount.kind) {
      while left >= disc.weight - 0.0001 {
        let sleeve = plates.count % room.count
        guard room[sleeve] >= disc.thickness else { return (plates, left) }
        room[sleeve] -= disc.thickness
        plates.append(disc.weight)
        left -= disc.weight
      }
    }
    return (plates, left)
  }

  /// "20 kg bar, 20, 10 and 1.25 on each side". Nil where the plates can't add up to the weight, and
  /// for dumbbells and stacks, which nobody loads by hand.
  static func caption(_ mount: MovementMount, kg: Double) -> String? {
    guard mount.kind == .bar || mount.kind == .press, kg > 0, kg >= mount.own else { return nil }
    let (plates, rest) = side(mount, kg: kg)
    guard rest < 0.001 else { return nil }
    let names = plates.map(WorkoutFormat.weight)
    let list = names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names.last!
    if mount.kind == .press { return "\(list) on each side" }
    let own = "\(WorkoutFormat.weight(mount.own)) kg bar"
    return names.isEmpty ? "\(own), no plates" : "\(own), \(list) on each side"
  }

  /// Plates of a 20-plate, 5 kg a plate stack that hang from the pin.
  static func stackCount(kg: Double) -> Int { max(1, min(20, Int((kg / 5).rounded()))) }

  // MARK: Shape

  private static let lock = NSLock()
  nonisolated(unsafe) private static var made: [String: MovementMeshData] = [:]

  /// A plate with a rim, a recessed face, a coloured stripe, a steel hub and its weight painted on both sides.
  /// The hole runs along x.
  static func mesh(_ kind: MovementMount.Kind, _ weight: Double) -> MovementMeshData {
    let small = kind == .bell, key = "\(small)-\(weight)"
    return lock.withLock {
      if let found = made[key] { return found }
      let disc = discs(kind).first { $0.weight == weight } ?? discs(kind)[0]
      let mesh = build(disc, small: small)
      made[key] = mesh
      return mesh
    }
  }

  static let tags = ["rim", "stripe", "steel", "paint"]

  private static func build(_ disc: Disc, small: Bool) -> MovementMeshData {
    var builder = MeshBuilder(tags: tags)
    let r = disc.radius, h = disc.thickness / 2, hole: Float = small ? 0.013 : 0.0255
    let hub: Float = small ? 0.026 : min(0.052, r * 0.5), face = h * 0.55, edge = min(0.004, h * 0.3), lip = r * 0.1
    builder.ring(0, from: (-h + edge, r), to: (-h * 0.42, r))
    builder.ring(1, from: (-h * 0.42, r), to: (h * 0.42, r))
    builder.ring(0, from: (h * 0.42, r), to: (h - edge, r))
    for s in [Float(-1), 1] {
      let steps: [(Int, (Float, Float), (Float, Float))] = [
        (0, (h - edge, r), (h, r - edge)), (0, (h, r - edge), (h, r - lip * 0.35)), (1, (h, r - lip * 0.35), (h, r - lip * 0.75)),
        (0, (h, r - lip * 0.75), (h, r - lip)), (0, (h, r - lip), (face, r - lip * 1.35)), (0, (face, r - lip * 1.35), (face, hub * 1.18)),
        (2, (face, hub * 1.18), (h * 0.92, hub)), (2, (h * 0.92, hub), (h * 0.92, hole)),
      ]
      for (group, a, b) in steps { builder.ring(group, from: (s * a.0, a.1), to: (s * b.0, b.1)) }
      builder.number(3, WorkoutFormat.weight(disc.weight), side: s, x: s * (face + 0.0009), inner: hub * 1.18, outer: r - lip * 1.35)
    }
    return builder.mesh()
  }

  /// A steel tube along x, for collars and handles.
  static func tube(_ from: Float, _ to: Float, radius: Float) -> MovementMeshData {
    let key = "tube-\(from)-\(to)-\(radius)"
    return lock.withLock {
      if let found = made[key] { return found }
      var builder = MeshBuilder(tags: ["steel"])
      builder.ring(0, from: (from, radius), to: (to, radius))
      builder.ring(0, from: (from, radius), to: (from, 0))
      builder.ring(0, from: (to, radius), to: (to, 0))
      let mesh = builder.mesh()
      made[key] = mesh
      return mesh
    }
  }
}

/// Collects triangles by material.
struct MeshBuilder {
  let tags: [String]
  private var vertices: [MovementVertex] = []
  private var lists: [[UInt32]]
  private static let glyphs: [Character: [SIMD2<Float>]] = [
    "0": [[0.1, 0.15], [0.1, 0.85], [0.2, 1], [0.5, 1], [0.6, 0.85], [0.6, 0.15], [0.5, 0], [0.2, 0], [0.1, 0.15]],
    "1": [[0.15, 0.78], [0.4, 1], [0.4, 0]],
    "2": [[0.1, 0.8], [0.2, 1], [0.5, 1], [0.6, 0.85], [0.6, 0.62], [0.1, 0], [0.62, 0]],
    "5": [[0.6, 1], [0.12, 1], [0.1, 0.55], [0.45, 0.6], [0.6, 0.45], [0.6, 0.15], [0.48, 0], [0.2, 0], [0.08, 0.12]],
    ".": [[0.3, 0], [0.3, 0.08]],
  ]

  init(tags: [String]) {
    self.tags = tags
    lists = [[UInt32]](repeating: [], count: tags.count)
  }

  mutating func triangle(_ group: Int, _ p: [SIMD3<Float>], _ n: [SIMD3<Float>]) {
    let base = UInt32(vertices.count), faces = simd_dot(simd_cross(p[1] - p[0], p[2] - p[0]), n[0]) >= 0
    for i in faces ? [0, 1, 2] : [0, 2, 1] { vertices.append(MovementVertex(p[i], n[i])) }
    lists[group] += [base, base + 1, base + 2]
  }

  /// A band around the x axis between two (x, radius) points.
  mutating func ring(_ group: Int, from a: (x: Float, r: Float), to b: (x: Float, r: Float), segments: Int = 48) {
    // Outwards is away from the middle of the plate, or away from the axis along a cylinder.
    var flat = SIMD2<Float>(-(b.r - a.r), b.x - a.x)
    flat /= max(simd_length(flat), 1e-9)
    let side = a.x + b.x
    if abs(a.x - b.x) < 1e-6 ? flat.x * side < 0 : (a.r == b.r ? flat.y < 0 : flat.x * side < 0) { flat = -flat }
    for i in 0..<segments {
      let t = [Float(i), Float(i + 1)].map { $0 / Float(segments) * 2 * .pi }
      func p(_ q: (x: Float, r: Float), _ t: Float) -> SIMD3<Float> { SIMD3(q.x, q.r * cos(t), q.r * sin(t)) }
      let n = t.map { SIMD3(flat.x, flat.y * cos($0), flat.y * sin($0)) }
      triangle(group, [p(a, t[0]), p(b, t[0]), p(b, t[1])], [n[0], n[0], n[1]])
      triangle(group, [p(a, t[0]), p(b, t[1]), p(a, t[1])], [n[0], n[1], n[1]])
    }
  }

  /// A number painted twice on a plate's face, once the other way up.
  mutating func number(_ group: Int, _ text: String, side: Float, x: Float, inner: Float, outer: Float) {
    let height = (outer - inner) * 0.5, middle = (outer + inner) / 2, normal = SIMD3<Float>(side, 0, 0)
    func advance(_ c: Character) -> Float { c == "." ? 0.32 : 0.78 }
    let width = (text.reduce(Float(-0.08)) { $0 + advance($1) }) * height
    for turn in [Float(1), -1] {
      var at = -width / 2
      for c in text {
        let line = Self.glyphs[c] ?? [], shift: Float = c == "." ? -0.14 : 0
        for (a, b) in zip(line, line.dropFirst()) {
          let d = simd_normalize(b - a) * 0.075, across = SIMD2(-d.y, d.x)
          let corners = [a - d + across, b + d + across, b + d - across, a - d - across].map { q -> SIMD3<Float> in
            SIMD3(x, (middle + (q.y - 0.5) * height) * turn, -side * (at + (q.x + shift) * height) * turn)
          }
          triangle(group, [corners[0], corners[1], corners[2]], [normal, normal, normal])
          triangle(group, [corners[0], corners[2], corners[3]], [normal, normal, normal])
        }
        at += advance(c) * height
      }
    }
  }

  func mesh() -> MovementMeshData {
    var indices: [UInt32] = [], groups: [MovementGear.Group] = []
    for (tag, list) in zip(tags, lists) where !list.isEmpty {
      groups.append(.init(tag: tag, range: indices.count..<indices.count + list.count, color: 0))
      indices += list
    }
    return MovementMeshData(vertices: vertices, indices: indices, groups: groups)
  }

  /// Unit shapes for simple parts: 0 cylinder, 1 box, 2 ball, all along y.
  static let shapes: [MovementMeshData] = [cylinder(), box(), ball()]

  private static func cylinder() -> MovementMeshData {
    var b = MeshBuilder(tags: [""])
    let steps = 24
    for i in 0..<steps {
      let t = [Float(i), Float(i + 1)].map { $0 / Float(steps) * 2 * .pi }, n = t.map { SIMD3<Float>(cos($0), 0, sin($0)) }
      let low = n.map { $0 * 0.5 - SIMD3(0, 0.5, 0) }, high = n.map { $0 * 0.5 + SIMD3(0, 0.5, 0) }, up = SIMD3<Float>(0, 1, 0)
      b.triangle(0, [low[0], high[0], high[1]], [n[0], n[0], n[1]])
      b.triangle(0, [low[0], high[1], low[1]], [n[0], n[1], n[1]])
      b.triangle(0, [up * 0.5, high[0], high[1]], [up, up, up])
      b.triangle(0, [up * -0.5, low[0], low[1]], [-up, -up, -up])
    }
    return b.mesh()
  }

  private static func box() -> MovementMeshData {
    var b = MeshBuilder(tags: [""])
    for axis in 0..<3 { for s in [Float(-1), 1] {
      var n = SIMD3<Float>(), u = SIMD3<Float>(), v = SIMD3<Float>()
      n[axis] = s; u[(axis + 1) % 3] = 0.5; v[(axis + 2) % 3] = 0.5
      let c = n * 0.5, q = [c - u - v, c + u - v, c + u + v, c - u + v]
      b.triangle(0, [q[0], q[1], q[2]], [n, n, n])
      b.triangle(0, [q[0], q[2], q[3]], [n, n, n])
    } }
    return b.mesh()
  }

  private static func ball() -> MovementMeshData {
    var b = MeshBuilder(tags: [""])
    let rows = 14, columns = 24
    func p(_ r: Int, _ c: Int) -> SIMD3<Float> {
      let a = Float(r) / Float(rows) * .pi, t = Float(c) / Float(columns) * 2 * .pi
      return SIMD3(sin(a) * cos(t), cos(a), sin(a) * sin(t))
    }
    for r in 0..<rows { for c in 0..<columns {
      let q = [p(r, c), p(r, c + 1), p(r + 1, c + 1), p(r + 1, c)]
      if r > 0 { b.triangle(0, [q[0], q[1], q[2]].map { $0 * 0.5 }, [q[0], q[1], q[2]]) }
      if r < rows - 1 { b.triangle(0, [q[0], q[2], q[3]].map { $0 * 0.5 }, [q[0], q[2], q[3]]) }
    } }
    return b.mesh()
  }
}

/// Plates on their way on and off, and the pin of a weight stack.
final class MovementLoader {
  final class Plate {
    let weight: Double
    let slot: Int
    let disc: MovementPlates.Disc
    let mesh: MovementMeshData
    /// Bumper plates keep the bar off the floor even when light.
    let swell: Float
    var time: Float
    var leaving = false
    var glow: Float = 0
    var place: Float = 0
    init(_ weight: Double, slot: Int, kind: MovementMount.Kind, swell: Bool, time: Float) {
      self.weight = weight
      self.slot = slot
      self.time = time
      disc = MovementPlates.discs(kind).first { $0.weight == weight } ?? MovementPlates.discs(kind)[0]
      mesh = MovementPlates.mesh(kind, weight)
      self.swell = swell ? 0.225 / disc.radius : 1
    }
  }

  let mount: MovementMount
  /// Gear the plates move with.
  let gearName: String
  private(set) var kg: Double
  private(set) var plates: [Plate] = []
  private(set) var busy = false
  private(set) var collar: Float = 0
  private(set) var pinOut: Float = 0
  private(set) var pinSlot: Float
  /// Stack plates on the pin, and how far the stack is let down while the pin moves.
  private(set) var hanging: Int
  private(set) var drop: Float = 0
  private var next: Int
  private var time: Float = 9
  private var thud: Float = 9
  private let bumpers: Bool

  init(mount: MovementMount, gearName: String, kg: Double, bumpers: Bool) {
    self.mount = mount
    self.gearName = gearName
    self.kg = kg
    self.bumpers = bumpers
    hanging = MovementPlates.stackCount(kg: kg)
    next = hanging
    pinSlot = Float(20 - hanging)
    for (i, w) in MovementPlates.side(mount, kg: kg).plates.enumerated() { add(w, i, 9) }
    settle()
  }

  var step: Float { mount.kind == .bell ? 0.2 : 0.4 }
  /// A short tremble when a plate lands.
  var shake: Float { thud < 0.5 ? sin(thud * 62) * exp(-thud * 11) : 0 }

  private func add(_ weight: Double, _ slot: Int, _ time: Float) {
    plates.append(Plate(weight, slot: slot, kind: mount.kind, swell: bumpers && slot == 0 && weight < 20, time: time))
  }

  func set(_ kg: Double, animated: Bool) {
    guard kg != self.kg else { return }
    self.kg = kg
    if mount.kind == .stack {
      next = MovementPlates.stackCount(kg: kg)
      guard next != hanging || busy else { return }
      if animated { busy = true; time = 0 } else { hanging = next; pinSlot = Float(20 - next) }
      return
    }
    let want = MovementPlates.side(mount, kg: kg).plates
    if !animated {
      plates = []
      for (i, w) in want.enumerated() { add(w, i, 9) }
      settle()
      return
    }
    let now = plates.filter { !$0.leaving }
    let same = zip(want, now).prefix { $0 == $1.weight }.count
    guard same < now.count || same < want.count else { return }
    busy = true
    for (j, plate) in now[same...].reversed().enumerated() { plate.leaving = true; plate.time = -0.06 * Float(j) - 0.1 }
    let gone = now.count - same
    for (j, w) in want[same...].enumerated() { add(w, same + j, -(gone > 0 ? 0.36 + 0.05 * Float(gone) : 0.32) - 0.22 * Float(j)) }
    settle()
  }

  /// Where each plate rests, packed from the middle outwards.
  private func settle() {
    var length = [Float](repeating: 0, count: max(mount.axes.count, 1))
    for plate in plates where !plate.leaving {
      let sleeve = plate.slot % length.count, thickness = plate.disc.thickness + 0.0015
      plate.place = mount.start + length[sleeve] + thickness / 2
      length[sleeve] += thickness
    }
    filled = length
  }
  private(set) var filled: [Float] = [0]

  /// Distance from the middle and size of a plate right now.
  func pose(_ plate: Plate) -> (x: Float, size: Float) {
    if plate.leaving {
      let u = min(max(plate.time / 0.3, 0), 1)
      return (plate.place + step * u * u, 1 - max(0, (u - 0.6) / 0.4))
    }
    let u = min(max(plate.time / 0.55, 0), 1)
    return (plate.place + step * pow(1 - u, 2.6), min(max(plate.time / 0.1, 0), 1))
  }

  /// Moves everything on. True while something is still moving; `landed` when a plate hits home.
  func advance(_ dt: Float, landed: () -> Void) -> Bool {
    time += dt
    thud += dt
    func ease(_ a: Float, _ b: Float, _ k: Float) -> Float { a + (b - a) * min(1, dt * k) }
    if mount.kind == .stack {
      guard busy else { drop = ease(drop, 0, 7); return drop > 0.001 }
      drop = ease(drop, 1, 12)
      pinOut = time < 0.5 ? ease(pinOut, 1, 16) : time < 0.85 ? 1 : ease(pinOut, 0, 14)
      if time > 0.45 { pinSlot = ease(pinSlot, Float(20 - next), 12) }
      if time > 0.85, hanging != next { hanging = next; thud = 0; landed() }
      if time > 1.2 { pinOut = 0; pinSlot = Float(20 - next); hanging = next; busy = false }
      return true
    }
    var live = false
    for plate in plates {
      let before = plate.time
      plate.time += dt
      plate.glow = max(0, plate.glow - dt * 1.7)
      if !plate.leaving, before < 0.46, plate.time >= 0.46 { plate.glow = 1; thud = 0; landed() }
      if plate.time < 0.57 || plate.glow > 0 { live = true }
    }
    plates.removeAll { $0.leaving && $0.time >= 0.3 }
    let moving = plates.contains { $0.time < 0.55 }
    collar = ease(collar, moving ? 1 : 0, 14)
    if busy, !moving, collar < 0.01 { busy = false }
    return live || busy || collar > 0.002 || thud < 0.5
  }
}
