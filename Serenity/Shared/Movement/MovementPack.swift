import Foundation
import simd

// The 3D movements, packed by scripts/movements/build.py into one file: a header, a JSON index and
// one deflated blob per clip, body and piece of gear. The file is mapped, so only what plays is read.

struct MovementMuscle: Decodable, Hashable {
  var name: String
  /// How hard it works next to the hardest working muscle, which has 1.
  var share: Float
}

struct MovementMistake: Decodable, Hashable, Identifiable {
  var id: String
  var label: String
  /// Yaw and pitch that show this mistake best, where the clip's own angle hides it.
  var view: [Float]?
  /// The body's shape doesn't show it (rushing, a stiff neck), so it is only written out.
  var spoken: Bool?

  var hasGhost: Bool { spoken != true }
}

/// What the app shows about a movement without loading it.
struct MovementEntry: Hashable, Identifiable {
  var id: String
  var muscles: [MovementMuscle]
  var mistakes: [MovementMistake]
}

/// Where plates go on a piece of gear.
struct MovementMount: Decodable, Hashable {
  enum Kind: String, Decodable { case bar, bell, press, stack }
  var kind: Kind
  /// Weight of the bar or handle itself.
  var own: Double
  /// (y, z) of each sleeve; both ends of it carry plates.
  var axes: [[Float]]
  /// Distance from the middle where the first plate sits, and where the sleeve ends.
  var start: Float
  var end: Float
}

enum MovementError: Error { case damaged(String), missing(String) }

final class MovementLibrary: @unchecked Sendable {
  static let shared = MovementLibrary()

  static let credit = "3D movements by TalktoFit 3D Exercises and gym3d, MIT licence."
  static let sourceURL = URL(string: "https://github.com/cihataykas/talktofit-3d-exercises")!

  /// The 22 muscles of the body map.
  let muscles: [String]
  private let entries: [String: MovementEntry]
  private let links: [String: String]
  private let index: Index
  private let file: Data
  private let start: Int
  private let lock = NSLock()
  private var rigs: [String: MovementRig] = [:]
  private let gear = NSCache<NSString, MovementGear>()

  private struct Index: Decodable {
    struct Clip: Decodable { var at: [Int]; var loads: String?; var muscles: [MovementMuscle]; var mistakes: [MovementMistake] }
    struct Part: Decodable { var at: [Int]; var mount: MovementMount? }
    var muscles: [String] = []
    var links: [String: String] = [:]
    var clips: [String: Clip] = [:]
    var gear: [String: Part] = [:]
    var rigs: [String: Part] = [:]
    var skin: Part?
  }

  init(url: URL? = MovementLibrary.bundledURL) {
    var data = Data(), offset = 0, index = Index()
    if let url {
      do {
        data = try Data(contentsOf: url, options: .alwaysMapped)
        guard data.count > 8, data.prefix(4) == Data("SMV1".utf8) else { throw MovementError.damaged("header") }
        let length = data.subdata(in: 4..<8).withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
        guard 8 + length <= data.count else { throw MovementError.damaged("index") }
        index = try JSONDecoder().decode(Index.self, from: MovementBlob.inflate(data.subdata(in: 8..<8 + length)))
        offset = 8 + length
      } catch {
        AppLogger.error("3D movements unreadable: \(error)")
      }
    } else {
      AppLogger.error("3D movements missing from the bundle")
    }
    gear.totalCostLimit = 24_000_000
    file = data
    start = offset
    self.index = index
    muscles = index.muscles
    links = index.links
    entries = index.clips.reduce(into: [:]) { $0[$1.key] = MovementEntry(id: $1.key, muscles: $1.value.muscles, mistakes: $1.value.mistakes) }
  }

  static var bundledURL: URL? {
    #if SWIFT_PACKAGE
    Bundle.module.url(forResource: "Movements", withExtension: "pack")
    #else
    Bundle.main.url(forResource: "Movements", withExtension: "pack")
    #endif
  }

  var clipIds: [String] { entries.keys.sorted() }
  var linkedExerciseIds: [String] { links.keys.sorted() }

  func entry(clip id: String) -> MovementEntry? { entries[id] }

  /// The movement for a library exercise. Merged ids read their exercise's movement.
  func entry(libraryId: String?) -> MovementEntry? {
    guard let libraryId else { return nil }
    let id = ExerciseLibrary.shared.exercise(id: libraryId)?.id ?? libraryId
    return links[id].flatMap { entries[$0] }
  }

  /// How this movement's gear carries plates; nil when it has none.
  func mount(clip id: String) -> MovementMount? { index.clips[id]?.loads.flatMap { index.gear[$0]?.mount } }

  // MARK: Loading, off the main thread

  func load(_ id: String) throws -> MovementClip {
    guard let entry = index.clips[id], let info = entries[id] else { throw MovementError.missing(id) }
    let blob = try MovementBlob(bytes(entry.at))
    let header = try blob.header(MovementClip.Header.self)
    var parts: [String: MovementGear] = [:]
    for name in header.gearNames { parts[name] = try gearPiece(name) }
    return try MovementClip(entry: info, header: header, blob: blob, rig: rig(header.rig), gear: parts)
  }

  func skinImage() -> Data? { index.skin.map { bytes($0.at) } }

  private func rig(_ name: String) throws -> MovementRig {
    if let found = lock.withLock({ rigs[name] }) { return found }
    guard let part = index.rigs[name] else { throw MovementError.missing(name) }
    let made = try MovementRig(MovementBlob(bytes(part.at)))
    return lock.withLock {
      if let found = rigs[name] { return found }
      rigs[name] = made
      return made
    }
  }

  private func gearPiece(_ name: String) throws -> MovementGear {
    if let found = gear.object(forKey: name as NSString) { return found }
    guard let part = index.gear[name] else { throw MovementError.missing(name) }
    let made = try MovementGear(name: name, mount: part.mount, MovementBlob(bytes(part.at)))
    gear.setObject(made, forKey: name as NSString, cost: made.mesh.vertices.count * 48 + made.mesh.indices.count * 8)
    return made
  }

  private func bytes(_ at: [Int]) -> Data {
    guard at.count == 2, at[0] >= 0, at[1] >= 0, start + at[0] + at[1] <= file.count else { return Data() }
    return file.subdata(in: start + at[0]..<start + at[0] + at[1])
  }
}

// MARK: - Blobs

/// A deflated JSON header and named arrays. Numbers are int16, stored as differences with low and high bytes apart.
struct MovementBlob {
  private struct Layout: Decodable { var s: [String: [Int]] }
  private let raw: [UInt8]
  private let body: Int
  private let layout: [String: [Int]]

  static func inflate(_ data: Data) throws -> Data {
    do { return try (data as NSData).decompressed(using: .zlib) as Data } catch { throw MovementError.damaged("blob") }
  }

  init(_ data: Data) throws {
    raw = [UInt8](try Self.inflate(data))
    guard raw.count >= 4 else { throw MovementError.damaged("blob") }
    let length = Int(raw[0]) | Int(raw[1]) << 8 | Int(raw[2]) << 16 | Int(raw[3]) << 24
    guard length > 0, 4 + length <= raw.count else { throw MovementError.damaged("blob header") }
    body = 4 + length
    layout = try JSONDecoder().decode(Layout.self, from: Data(raw[4..<body])).s
  }

  func header<T: Decodable>(_ type: T.Type) throws -> T { try JSONDecoder().decode(type, from: Data(raw[4..<body])) }
  func has(_ key: String) -> Bool { layout[key] != nil }

  /// The array's shape, without its byte range.
  func shape(_ key: String) throws -> [Int] {
    guard let at = layout[key], at.count > 2 else { throw MovementError.missing(key) }
    return Array(at.dropFirst(2))
  }

  func bytes(_ key: String) throws -> ArraySlice<UInt8> {
    guard let at = layout[key], at.count >= 2, at[0] >= 0, at[1] >= 0, body + at[0] + at[1] <= raw.count else { throw MovementError.missing(key) }
    return raw[body + at[0]..<body + at[0] + at[1]]
  }

  func ints(_ key: String) throws -> [Int16] {
    try bytes(key).withUnsafeBufferPointer { p in
      let half = p.count / 2
      return [Int16](unsafeUninitializedCapacity: half) { out, count in
        for i in 0..<half { out[i] = Int16(bitPattern: UInt16(p[i]) | UInt16(p[half + i]) << 8) }
        count = half
      }
    }
  }

  /// Running sum, wrapped to 16 bits.
  func summed(_ key: String) throws -> [UInt16] {
    var sum: UInt16 = 0
    return try ints(key).map { sum &+= UInt16(bitPattern: $0); return sum }
  }

  /// Rows of `width` numbers, stored column by column as differences.
  func table(_ key: String, scale: Float) throws -> [Float] {
    let shape = try shape(key), rows = shape[0], width = shape.count > 1 ? shape[1] : 1, source = try ints(key)
    guard source.count == rows * width else { throw MovementError.damaged(key) }
    var out = [Float](repeating: 0, count: rows * width)
    for c in 0..<width {
      var sum: Int16 = 0
      for r in 0..<rows { sum &+= source[c * rows + r]; out[r * width + c] = Float(sum) / scale }
    }
    return out
  }
}

// MARK: - Clip

struct MovementCamera: Decodable {
  var center: [Float]
  var from: [Float]
  var height: Float
  var width: Float

  var yaw: Float { atan2(from[0], from[2]) }
  var pitch: Float { atan2(from[1], hypot(from[0], from[2])) }
  var target: SIMD3<Float> { SIMD3(center[0], center[1], center[2]) }
}

struct MovementTransform {
  var turn: simd_quatf
  var place: SIMD3<Float>
}

/// One exercise's motion: the right form and its common mistakes.
final class MovementClip: @unchecked Sendable {
  struct Header: Decodable {
    var rig: String
    var fps: Float?
    var paths: [String: String]
    var offsets: [String]?
    var timings: [String: String]?
    var overheadSwitch: String?
    var prop: String?
    var propJoints: [String]?
    var stationary: String?
    var pieces: [Piece]?
    var rigid: [String]?
    var parts: [[Float]]?
    var water: Float?
    var counts: [Int]
    var camera: MovementCamera
    var guides: [String: MovementCamera]?

    /// `[name, x, y, z, qx, qy, qz, qw]`
    struct Piece: Decodable {
      var name: String
      var place: MovementTransform
      init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        name = try c.decode(String.self)
        let n = try (0..<7).map { _ in try c.decode(Float.self) }
        place = MovementTransform(turn: simd_quatf(ix: n[3], iy: n[4], iz: n[5], r: n[6]).normalized, place: SIMD3(n[0], n[1], n[2]))
      }
    }

    var gearNames: Set<String> { Set([prop, stationary].compactMap { $0 } + (pieces ?? []).map(\.name) + (rigid ?? [])) }
  }

  /// One form's poses, in order along the movement.
  struct Path {
    var poses: [MovementTransform]
    var keys: Int
    var bar: [Float]?
    var parts: [Float]?
    var rigid: [Float]?
  }

  let entry: MovementEntry
  let header: Header
  let rig: MovementRig
  let gear: [String: MovementGear]
  /// Where on the path each frame is, from 0 to 1.
  let depth: [Float]
  let timings: [String: [Float]]
  let paths: [String: Path]
  /// Forms that add an offset to the right one: rows of joints × 12, from no offset to all of it.
  let ramps: [String: [Float]]
  /// Muscle group of every triangle; 0 is the rest of the body.
  let groups: [UInt8]

  var frames: Int { depth.count }
  var fps: Float { header.fps ?? 30 }

  init(entry: MovementEntry, header: Header, blob: MovementBlob, rig: MovementRig, gear: [String: MovementGear]) throws {
    self.entry = entry
    self.header = header
    self.rig = rig
    self.gear = gear
    let joints = rig.joints.count
    func curve(_ key: String) throws -> [Float] { try blob.summed(key).map { Float($0) / 65535 } }
    depth = try curve("depth")
    guard depth.count > 1, header.paths["good"] != nil else { throw MovementError.damaged("depth") }
    timings = try (header.timings ?? [:]).mapValues(curve)
    let moving = (header.parts ?? []).contains { $0.count == 4 }
    paths = try header.paths.mapValues { key in
      let shape = try blob.shape(key)
      guard shape.count == 3, shape[0] >= 2, shape[1] == joints, shape[2] == 9 else { throw MovementError.damaged(key) }
      return Path(
        poses: Self.poses(try blob.ints(key), keys: shape[0], joints: joints),
        keys: shape[0],
        bar: header.prop != nil && header.propJoints == nil ? try blob.table(key + "Bar", scale: 8000) : nil,
        parts: moving ? try blob.table(key + "Parts", scale: 8000) : nil,
        rigid: header.rigid != nil ? try blob.table(key + "Rigid", scale: 8000) : nil
      )
    }
    ramps = try (header.offsets ?? []).reduce(into: [:]) { result, mode in
      func rows(_ key: String) throws -> [Float] {
        let count = try blob.shape(key)[0], width = joints * 12, source = try blob.ints(key)
        var out = [Float](repeating: 0, count: count * width)
        for c in 0..<width { for r in 0..<count { out[r * width + c] = Float(source[c * count + r]) / 8000 } }
        return out
      }
      let end = try rows(mode)
      result[mode] = [Float](repeating: 0, count: end.count) + (blob.has(mode + "Ramp") ? try rows(mode + "Ramp") : []) + end
    }
    var owner = [UInt8](repeating: 0, count: rig.triangles.count / 3)
    var at = 0
    let faces = try blob.summed("faces")
    for (group, count) in header.counts.dropFirst().enumerated() {
      for face in faces[at..<min(at + count / 3, faces.count)] where Int(face) < owner.count { owner[Int(face)] = UInt8(group + 1) }
      at = min(at + count / 3, faces.count)
    }
    groups = owner
  }

  /// Two columns of each rotation and a position, stored as second differences along the movement.
  private static func poses(_ source: [Int16], keys: Int, joints: Int) -> [MovementTransform] {
    var table = [Float](repeating: 0, count: keys * joints * 9)
    for c in 0..<joints * 9 {
      var sum: Int16 = 0, step: Int16 = 0
      for k in 0..<keys {
        let value = source[c * keys + k]
        if k == 0 { sum = value } else { step = k == 1 ? value : step &+ value; sum &+= step }
        table[k * joints * 9 + c] = Float(sum)
      }
    }
    return (0..<keys * joints).map { i in
      let v = table[9 * i..<9 * i + 9], o = v.startIndex
      let x = simd_normalize(SIMD3(v[o], v[o + 2], v[o + 4]))
      var y = SIMD3(v[o + 1], v[o + 3], v[o + 5])
      y = simd_normalize(y - x * simd_dot(x, y))
      return MovementTransform(turn: simd_quatf(simd_float3x3(x, y, simd_cross(x, y))), place: SIMD3(v[o + 6], v[o + 7], v[o + 8]) / 8000)
    }
  }
}

// MARK: - Gear

/// A bench, machine, bar or dumbbell. Groups share one vertex list; tagged ones are parts of a weight stack.
final class MovementGear: @unchecked Sendable {
  struct Group { var tag: String; var range: Range<Int>; var color: UInt32 }
  private struct Header: Decodable {
    struct Entry: Decodable {
      var tag: String, count: Int, color: UInt32
      init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        tag = try c.decode(String.self); count = try c.decode(Int.self); color = try c.decode(UInt32.self)
      }
    }
    var groups: [Entry]
    var scale: Float
  }

  let name: String
  let mount: MovementMount?
  let mesh: MovementMeshData

  init(name: String, mount: MovementMount?, _ blob: MovementBlob) throws {
    self.name = name
    self.mount = mount
    let header = try blob.header(Header.self), count = try blob.shape("p")[0]
    let points = try blob.table("p", scale: header.scale), normals = try blob.bytes("n"), first = normals.startIndex
    guard normals.count == count * 3 else { throw MovementError.damaged(name) }
    var vertices: [MovementVertex] = []
    vertices.reserveCapacity(count)
    for i in 0..<count {
      let n = SIMD3<Float>((0..<3).map { Float(Int8(bitPattern: normals[first + $0 * count + i])) })
      vertices.append(MovementVertex(SIMD3(points[3 * i], points[3 * i + 1], points[3 * i + 2]), n))
    }
    var at = 0
    let groups = header.groups.map { g -> Group in
      defer { at += g.count }
      return Group(tag: g.tag, range: at..<at + g.count, color: g.color)
    }
    let indices = try blob.summed("i").map(UInt32.init)
    guard at == indices.count else { throw MovementError.damaged(name) }
    mesh = MovementMeshData(vertices: vertices, indices: indices, groups: groups)
  }
}

struct MovementVertex {
  var x, y, z, nx, ny, nz: Float
  init(_ p: SIMD3<Float>, _ n: SIMD3<Float>) { (x, y, z, nx, ny, nz) = (p.x, p.y, p.z, n.x, n.y, n.z) }
}

final class MovementMeshData: @unchecked Sendable {
  let vertices: [MovementVertex]
  let indices: [UInt32]
  let groups: [MovementGear.Group]
  /// The renderer's copy, made on first use and freed with the mesh.
  var gpu: AnyObject?
  init(vertices: [MovementVertex], indices: [UInt32], groups: [MovementGear.Group]) {
    self.vertices = vertices
    self.indices = indices
    self.groups = groups
  }
}
