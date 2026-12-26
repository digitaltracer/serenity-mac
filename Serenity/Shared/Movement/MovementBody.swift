import Foundation
import simd

// Skinning follows talktofit-3d-exercises (MIT). The relaxed joints are new: the source's skin tears
// at shoulders and hips, so the pack spreads the bone weights there and `relax` keeps the skin's shape.

/// The body's skin and the bones that move it. Four variants differ only in the hands.
final class MovementRig: @unchecked Sendable {
  struct Joint {
    var name: String
    /// Turning point for blends between two poses.
    var pivot = SIMD3<Float>()
    var rest = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    var origin = SIMD3<Float>()
  }

  let joints: [Joint]
  let count: Int
  /// Drawn vertex → vertex of the seamless skin.
  let weld: [UInt16]
  let uv: [UInt16]
  let drawn: [UInt16]
  /// The drawn triangles on the seamless skin.
  let triangles: [Int32]
  let atlas: [UInt8]
  let spans: [UInt8]
  let bones: [UInt8]
  let bind: [SIMD4<Float>]
  let rest: [SIMD3<Float>]
  /// Skin that follows the arms, where a plain blend of matrices would pinch.
  let round: [Bool]
  // Where the skin relaxes: its vertices, their neighbours, the triangles around them, and the detail to put back.
  let soft: [Int32]
  let mask: [Float]
  let first: [Int32]
  let near: [Int32]
  let softTriangles: [Int32]
  private(set) var detail: [SIMD3<Float>] = []
  /// The renderer's copy of the parts that never change.
  var gpu: AnyObject?

  private struct Header: Decodable { var rig: String; var joints: [String] }

  init(_ blob: MovementBlob) throws {
    let header = try blob.header(Header.self)
    joints = header.joints.map { Self.joint($0, rig: header.rig) }
    let weld = try blob.summed("weld"), drawn = try blob.summed("indices")
    self.weld = weld
    self.drawn = drawn
    let uvInts = try blob.ints("uv"), uvRows = try blob.shape("uv")[0]
    var uv = [UInt16](repeating: 0, count: uvRows * 2)
    for c in 0..<2 {
      var sum: UInt16 = 0
      for r in 0..<uvRows { sum &+= UInt16(bitPattern: uvInts[c * uvRows + r]); uv[2 * r + c] = sum }
    }
    self.uv = uv
    let triangles = drawn.map { Int32(weld[Int($0)]) }
    self.triangles = triangles
    atlas = Array(try blob.bytes("atlas"))
    let spans = Array(try blob.bytes("spans")), bones = Array(try blob.bytes("bones"))
    let packed = try blob.ints("bind"), rows = try blob.shape("bind")[0]
    let bind = (0..<rows).map { r in SIMD4<Float>(Float(packed[r]), Float(packed[rows + r]), Float(packed[2 * rows + r]), Float(packed[3 * rows + r])) / 16000 }
    (self.spans, self.bones, self.bind) = (spans, bones, bind)
    count = spans.count
    guard bones.count == rows, spans.reduce(0, { $0 + Int($1) }) == rows, triangles.allSatisfy({ $0 < spans.count }) else { throw MovementError.damaged(header.rig) }

    var rest = [SIMD3<Float>](repeating: .zero, count: count), round = [Bool](repeating: false, count: count)
    var c = 0
    for i in 0..<count {
      for _ in 0..<spans[i] {
        let j = joints[Int(bones[c])], b = bind[c]
        rest[i] += j.rest.act(SIMD3(b.x, b.y, b.z)) + j.origin * b.w
        if spans[i] > 1, b.w > 0, j.name.hasPrefix("upper") || j.name.hasPrefix("fore") { round[i] = true }
        c += 1
      }
    }
    self.rest = rest
    self.round = round

    let mask = try blob.bytes("mask").map { Float($0) / 255 }
    self.mask = mask
    var neighbours = [[Int32]](repeating: [], count: count), softTriangles: [Int32] = []
    for t in stride(from: 0, to: triangles.count, by: 3) {
      let a = triangles[t], b = triangles[t + 1], d = triangles[t + 2]
      guard mask[Int(a)] > 0 || mask[Int(b)] > 0 || mask[Int(d)] > 0 else { continue }
      softTriangles += [a, b, d]
      for (x, y) in [(a, b), (b, d), (d, a)] where x != y {
        if mask[Int(x)] > 0, !neighbours[Int(x)].contains(y) { neighbours[Int(x)].append(y) }
        if mask[Int(y)] > 0, !neighbours[Int(y)].contains(x) { neighbours[Int(y)].append(x) }
      }
    }
    self.softTriangles = softTriangles
    var first: [Int32] = [], near: [Int32] = [], soft: [Int32] = []
    for i in 0..<count where !neighbours[i].isEmpty {
      soft.append(Int32(i))
      first.append(Int32(near.count))
      near += neighbours[i]
    }
    first.append(Int32(near.count))
    (self.soft, self.first, self.near) = (soft, first, near)
    let relaxer = MovementRelaxer(self)
    detail = relaxer.detail(of: rest)
  }

  private static func joint(_ name: String, rig: String) -> Joint {
    let open = rig.contains("-palm-"), side: Float = name.hasSuffix("L") ? -1 : 1
    func at(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> { SIMD3(side * x, y, z) * 1.82 }
    var joint = Joint(name: name)
    if name.hasPrefix("upper") { joint.pivot = at(0.106, 0.782, -0.029) }
    if name.hasPrefix("fore") { joint.pivot = at(0.162, 0.641, -0.032) }
    if name.hasPrefix("grip") {
      let along = simd_normalize(SIMD3<Float>(side * (open ? 0.38 : 0.35), -1, open ? 0.12 : 0.1))
      let across = simd_normalize(simd_cross(along, SIMD3(0, 0, open ? -1 : 1)))
      joint.rest = simd_quatf(simd_float3x3(across, along, simd_cross(across, along)))
      joint.origin = at(0.212, 0.52, -0.004) + joint.rest.act(SIMD3(0, 0.09, open ? 0 : 0.015))
    }
    return joint
  }
}

/// Smooths the bent skin around shoulders and hips, then puts the resting detail back ("delta mush").
final class MovementRelaxer {
  private let rig: MovementRig
  private var a: [SIMD3<Float>]
  private var b: [SIMD3<Float>]
  private var normals: [SIMD3<Float>]
  private static let rounds = 14

  init(_ rig: MovementRig) {
    self.rig = rig
    a = [SIMD3<Float>](repeating: .zero, count: rig.count)
    b = a
    normals = a
  }

  private func smooth(_ points: UnsafePointer<SIMD3<Float>>) {
    let soft = rig.soft, first = rig.first, near = rig.near, mask = rig.mask, triangles = rig.softTriangles, count = rig.count
    a.withUnsafeMutableBufferPointer { pa in b.withUnsafeMutableBufferPointer { pb in normals.withUnsafeMutableBufferPointer { n in
      soft.withUnsafeBufferPointer { soft in first.withUnsafeBufferPointer { first in near.withUnsafeBufferPointer { near in mask.withUnsafeBufferPointer { mask in triangles.withUnsafeBufferPointer { triangles in
        pa.baseAddress!.update(from: points, count: count)
        pb.baseAddress!.update(from: points, count: count)
        var from = pa.baseAddress!, to = pb.baseAddress!
        // An even number of rounds, so the result ends up in `a`.
        for _ in 0..<Self.rounds {
          for s in 0..<soft.count {
            let i = Int(soft[s]), start = Int(first[s]), end = Int(first[s + 1])
            var sum = SIMD3<Float>()
            for c in start..<end { sum += from[Int(near[c])] }
            let k = mask[i]
            to[i] = from[i] * (1 - k) + sum * (k / Float(end - start))
          }
          swap(&from, &to)
        }
        for s in 0..<soft.count { n[Int(soft[s])] = .zero }
        var t = 0
        while t < triangles.count {
          let i = Int(triangles[t]), j = Int(triangles[t + 1]), k = Int(triangles[t + 2])
          let face = simd_cross(from[j] - from[i], from[k] - from[i])
          n[i] += face; n[j] += face; n[k] += face
          t += 3
        }
      } } } } }
    } } }
  }

  /// Normal, a tangent towards one fixed neighbour, and the third axis.
  private func frame(_ s: Int) -> simd_float3x3 {
    let i = Int(rig.soft[s]), n = normals[i] / max(simd_length(normals[i]), 1e-12)
    var t = a[Int(rig.near[Int(rig.first[s])])] - a[i]
    t -= n * simd_dot(t, n)
    t /= max(simd_length(t), 1e-12)
    return simd_float3x3(n, t, simd_cross(n, t))
  }

  func detail(of rest: [SIMD3<Float>]) -> [SIMD3<Float>] {
    rest.withUnsafeBufferPointer { smooth($0.baseAddress!) }
    return rig.soft.indices.map { s in frame(s).transpose * (rest[Int(rig.soft[s])] - a[Int(rig.soft[s])]) }
  }

  func relax(_ points: UnsafeMutablePointer<SIMD3<Float>>) {
    smooth(points)
    for s in rig.soft.indices { points[Int(rig.soft[s])] = a[Int(rig.soft[s])] + frame(s) * rig.detail[s] }
  }
}

/// The body of one clip, moved to a frame. Holds no graphics objects, so it runs in tests.
final class MovementBody {
  let clip: MovementClip
  let rig: MovementRig
  private(set) var points: [SIMD3<Float>]
  private(set) var normals: [SIMD3<Float>]
  /// Position of the bar, for clips with one bar.
  private(set) var bar = SIMD3<Float>()
  /// Both ends of every moving simple part, and position and turn of every moving machine part.
  private(set) var ends: [Float]
  private(set) var places: [Float]
  /// The joints that hold a dumbbell or kettlebell.
  let propJoints: [Int]
  private(set) var now: [MovementTransform]
  private let relaxer: MovementRelaxer
  private var matrices: [simd_float3x3]
  private var real: [simd_quatf]
  private var dual: [simd_quatf]

  init(_ clip: MovementClip) {
    self.clip = clip
    rig = clip.rig
    points = [SIMD3<Float>](repeating: .zero, count: rig.count)
    normals = points
    ends = [Float](repeating: 0, count: 6 * (clip.header.parts ?? []).filter { $0.count == 4 }.count)
    places = [Float](repeating: 0, count: 7 * (clip.header.rigid?.count ?? 0))
    let names = rig.joints.map(\.name)
    propJoints = (clip.header.propJoints ?? []).compactMap { names.firstIndex(of: $0) }
    let still = MovementTransform(turn: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), place: .zero)
    now = [MovementTransform](repeating: still, count: rig.joints.count)
    matrices = [simd_float3x3](repeating: matrix_identity_float3x3, count: rig.joints.count)
    real = now.map(\.turn)
    dual = real
    relaxer = MovementRelaxer(rig)
  }

  /// Blends around the joint's own centre, so a limb keeps its length.
  private static func blend(_ a: MovementTransform, _ b: MovementTransform, _ t: Float, _ pivot: SIMD3<Float>) -> MovementTransform {
    if t <= 0 { return a }
    if t >= 1 { return b }
    let turn = simd_slerp(a.turn, b.turn, t)
    let from = a.turn.act(pivot) + a.place, to = b.turn.act(pivot) + b.place
    return MovementTransform(turn: turn, place: from + (to - from) * t - turn.act(pivot))
  }

  /// Joints, bar and machine parts at a frame. `weights` are shares of each form and add up to 1.
  func solve(_ frame: Float, _ weights: [String: Float] = ["good": 1]) {
    let joints = rig.joints.count
    bar = .zero
    for i in ends.indices { ends[i] = 0 }
    for i in places.indices { places[i] = 0 }
    var total: Float = 0
    for (mode, weight) in weights.sorted(by: { $0.key < $1.key }) where weight > 0 {
      let path = clip.paths[mode] ?? clip.paths["good"]!, curve = clip.timings[mode] ?? clip.depth
      let whole = Int(frame.rounded(.down)), f = ((whole % curve.count) + curve.count) % curve.count, g = (f + 1) % curve.count
      let depth = curve[f] + (curve[g] - curve[f]) * (frame - Float(whole))
      let x = min(max(depth, 0), 1) * Float(path.keys - 1), key = min(Int(x), path.keys - 2), t = x - Float(key)
      for j in 0..<joints {
        let pose = Self.blend(path.poses[key * joints + j], path.poses[(key + 1) * joints + j], t, rig.joints[j].pivot)
        now[j] = total == 0 ? pose : Self.blend(now[j], pose, weight / (total + weight), rig.joints[j].pivot)
      }
      total += weight
      if let b = path.bar { for c in 0..<3 { bar[c] += weight * (b[3 * key + c] + t * (b[3 * key + 3 + c] - b[3 * key + c])) } }
      func mix(_ out: inout [Float], _ source: [Float]?) {
        guard let source else { return }
        let n = out.count, z = n * key
        for c in 0..<n { out[c] += weight * (source[z + c] + t * (source[z + n + c] - source[z + c])) }
      }
      mix(&ends, path.parts)
      mix(&places, path.rigid)
    }
    for (mode, ramp) in clip.ramps {
      guard let weight = weights[mode], weight > 0 else { continue }
      let size = joints * 12, steps = ramp.count / size, at = weight * Float(steps - 1), step = min(Int(at), steps - 2), t = at - Float(step)
      for j in 0..<joints {
        func d(_ c: Int) -> Float { let a = ramp[step * size + 12 * j + c]; return a + t * (ramp[(step + 1) * size + 12 * j + c] - a) }
        var m = simd_float3x3(now[j].turn)
        for r in 0..<3 { for c in 0..<3 { m[c][r] += d(4 * r + c) } }
        let u = simd_normalize(m[0]), v = simd_normalize(m[1] - u * simd_dot(u, m[1]))
        now[j] = MovementTransform(turn: simd_quatf(simd_float3x3(u, v, simd_cross(u, v))), place: now[j].place + SIMD3(d(3), d(7), d(11)))
      }
    }
  }

  /// Moves the skin to a frame.
  func pose(_ frame: Float, _ weights: [String: Float] = ["good": 1]) {
    solve(frame, weights)
    for (j, joint) in rig.joints.enumerated() {
      matrices[j] = simd_float3x3(now[j].turn)
      let q = (now[j].turn * joint.rest.inverse).normalized, p = now[j].place - q.act(joint.origin)
      real[j] = q
      dual[j] = simd_quatf(ix: p.x / 2, iy: p.y / 2, iz: p.z / 2, r: 0) * q
    }
    let count = rig.count
    points.withUnsafeMutableBufferPointer { points in
      rig.spans.withUnsafeBufferPointer { spans in rig.bones.withUnsafeBufferPointer { bones in rig.bind.withUnsafeBufferPointer { bind in
        rig.round.withUnsafeBufferPointer { round in rig.rest.withUnsafeBufferPointer { rest in
          matrices.withUnsafeBufferPointer { m in now.withUnsafeBufferPointer { now in real.withUnsafeBufferPointer { real in dual.withUnsafeBufferPointer { dual in
            var c = 0
            for i in 0..<count {
              let end = c + Int(spans[i])
              if round[i] {
                var r = SIMD4<Float>(), d = SIMD4<Float>()
                while c < end {
                  let j = Int(bones[c]), q = real[j].vector, w = simd_dot(r, q) < 0 ? -bind[c].w : bind[c].w
                  r += q * w
                  d += dual[j].vector * w
                  c += 1
                }
                let length = max(simd_length(r), 1e-9), q = simd_quatf(vector: r / length), t = simd_quatf(vector: d / length) * q.conjugate
                points[i] = q.act(rest[i]) + 2 * t.imag
              } else {
                var p = SIMD3<Float>()
                while c < end {
                  let j = Int(bones[c]), b = bind[c]
                  p += m[j] * SIMD3(b.x, b.y, b.z) + now[j].place * b.w
                  c += 1
                }
                points[i] = p
              }
            }
          } } } }
        } }
      } } }
      relaxer.relax(points.baseAddress!)
      normals.withUnsafeMutableBufferPointer { n in rig.triangles.withUnsafeBufferPointer { triangles in
        for i in 0..<count { n[i] = .zero }
        var t = 0
        while t < triangles.count {
          let i = Int(triangles[t]), j = Int(triangles[t + 1]), k = Int(triangles[t + 2])
          let face = simd_cross(points[j] - points[i], points[k] - points[i])
          n[i] += face; n[j] += face; n[k] += face
          t += 3
        }
        for i in 0..<count { n[i] /= max(simd_length(n[i]), 1e-12) }
      } }
    }
  }

  /// Where the bar, or each hand's weight, travels over one rep.
  func trails() -> [[SIMD3<Float>]] {
    let hands = propJoints.prefix(2)
    guard clip.header.prop != nil else { return [] }
    var out = [[SIMD3<Float>]](repeating: [], count: max(hands.count, 1))
    for f in stride(from: 0, to: clip.frames, by: 2) {
      solve(Float(f))
      if hands.isEmpty { out[0].append(bar) } else { for (i, j) in hands.enumerated() { out[i].append(now[j].place) } }
    }
    return out
  }

  // MARK: Paint

  /// One value per triangle, averaged onto the skin and softened along it.
  func spread(rounds: Int, _ value: (Int) -> Float) -> [Float] {
    let triangles = rig.triangles, count = rig.count
    var weight = [Float](repeating: 0, count: count), share = weight, next = weight
    for (i, v) in triangles.enumerated() { weight[Int(v)] += value(i / 3); share[Int(v)] += 1 }
    for i in 0..<count { share[i] = 1 / max(share[i], 1); weight[i] *= share[i] }
    triangles.withUnsafeBufferPointer { t in weight.withUnsafeMutableBufferPointer { w in next.withUnsafeMutableBufferPointer { n in
      for _ in 0..<rounds {
        var i = 0
        while i < t.count {
          let a = Int(t[i]), b = Int(t[i + 1]), c = Int(t[i + 2]), mean = (w[a] + w[b] + w[c]) / 3
          n[a] += mean; n[b] += mean; n[c] += mean
          i += 3
        }
        for i in 0..<count { w[i] = n[i] * share[i]; n[i] = 0 }
      }
    } } }
    return weight
  }

  /// The exercise's own muscles by how hard they work. `only` leaves the others faint; 0 shows all.
  func heat(only: Int = 0) -> [Float] {
    let shares = [0] + clip.entry.muscles.enumerated().map { only == 0 || only == $0.offset + 1 ? $0.element.share : $0.element.share * 0.12 }
    return spread(rounds: 3) { Int(clip.groups[$0]) < shares.count ? shares[Int(clip.groups[$0])] : 0 }
  }

  /// Any of the 22 muscles, by name.
  func heat(_ levels: [String: Float], muscles: [String]) -> [Float] {
    let table = [0] + muscles.map { levels[$0] ?? 0 }
    return spread(rounds: 3) { Int(rig.atlas[$0]) < table.count ? table[Int(rig.atlas[$0])] : 0 }
  }

  /// Which parts ever leave the right form in a mistake, softened so its ghost has no hard cuts.
  func parting(_ mode: String) -> [Float] {
    var far = [Float](repeating: 0, count: rig.count)
    for k in 0..<10 {
      let frame = Float(k) / 10 * Float(clip.frames)
      pose(frame)
      let right = points
      pose(frame, [mode: 1])
      for i in far.indices { far[i] = max(far[i], simd_distance(right[i], points[i])) }
    }
    let level = far.map { d -> Float in let x = min(max((d - 0.015) / 0.05, 0), 1); return x * x * (3 - 2 * x) }
    return spread(rounds: 24) { t in (0..<3).reduce(0) { $0 + level[Int(rig.triangles[3 * t + $1])] } / 3 }
  }

  /// Nearest triangle under a ray, or nil.
  func hit(origin: SIMD3<Float>, direction: SIMD3<Float>) -> Int? {
    var best = Float.infinity, found: Int?
    for t in stride(from: 0, to: rig.triangles.count, by: 3) {
      let a = points[Int(rig.triangles[t])], e1 = points[Int(rig.triangles[t + 1])] - a, e2 = points[Int(rig.triangles[t + 2])] - a
      let p = simd_cross(direction, e2), det = simd_dot(e1, p)
      guard abs(det) > 1e-10 else { continue }
      let s = (origin - a) / det, u = simd_dot(s, p)
      guard u >= 0, u <= 1 else { continue }
      let q = simd_cross(s, e1), v = simd_dot(direction, q)
      guard v >= 0, u + v <= 1 else { continue }
      let d = simd_dot(e2, q)
      if d > 0, d < best { best = d; found = t / 3 }
    }
    return found
  }
}
