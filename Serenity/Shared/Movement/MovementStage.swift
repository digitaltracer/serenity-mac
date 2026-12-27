import Foundation
import simd

/// Plays one movement: time, camera, the mistake's ghost, and plates going on and off.
/// Knows nothing about views, so stills and tests use it too.
final class MovementStage {
  struct Angle {
    var yaw: Float = 0
    var pitch: Float = 0
    var zoom: Float = 1
    var center = SIMD3<Float>()
  }

  static let views: [(name: String, yaw: Float, pitch: Float)] = [("Front", 0, 0.08), ("Side", .pi / 2, 0.05), ("Back", .pi, 0.08)]

  let clip: MovementClip
  let body: MovementBody
  var look = MovementLook()
  var playing = true
  var still = false
  /// Turns slowly until someone takes hold of it.
  var turning = true
  private(set) var clock: Float = 0
  private(set) var angle = Angle()
  private(set) var mistake: MovementMistake?
  private(set) var only = 0
  private(set) var loader: MovementLoader?
  /// Leaves out gear, floor and paths: the plain body of the week map.
  let bare: Bool
  /// Stands in the landscape: a fixed angle, no floor, no paths, and a place of its own in a larger view.
  let standing: Bool
  /// Waits at the start of the movement, between sets.
  var resting = false { didSet { if resting != oldValue, resting, !still { held = held ?? (clock, 0) } } }
  /// What the whole loop covers in the camera's square picture, -1 to 1 each way: left, bottom, right, top.
  private(set) var covers = SIMD4<Float>(-1, -1, 1, 1)
  var padding: Float = 1.02
  /// Where the clip of the week's body has its arms a little out.
  static let standingFrame: Float = 12
  var onPlateLanded: (() -> Void)?

  private var home = Angle()
  private var move: (from: Angle, to: Angle, time: Float)?
  private var ghost: (body: MovementBody, parts: [String: [Float]])?
  private var forms: [String: Float] = ["good": 1]
  private var change: (from: [String: Float], to: String, time: Float)?
  private var held: (from: Float, time: Float)?
  private var push: Float = 0
  private var heat: [Float]
  private var mark: [Float]?
  private var paths: [[SIMD3<Float>]] = []
  private var dirty = true
  private let stackHome = "gym-lat-pulldown"

  init(_ clip: MovementClip, kg: Double? = nil, bare: Bool = false, standing: Bool = false) {
    self.clip = clip
    self.bare = bare
    self.standing = standing
    body = MovementBody(clip)
    heat = body.heat()
    let camera = clip.header.camera
    home = Angle(yaw: camera.yaw, pitch: camera.pitch, zoom: 1, center: camera.target)
    if bare { home.center = SIMD3(0, 0.92, 0) }
    if standing {
      (home.yaw, home.pitch) = Self.pose(clip.entry, camera)
      turning = false
      look = .dusk
    }
    angle = home
    guard !bare else {
      if standing { covers = measure() }
      return
    }
    let names = [clip.header.prop].compactMap { $0 } + (clip.header.rigid ?? [])
    if let name = names.first(where: { clip.gear[$0]?.mount != nil }), let mount = clip.gear[name]?.mount {
      // Deadlifts start on the floor, so their plates must reach it.
      let floor = clip.entry.id.hasSuffix("deadlift") && !clip.entry.id.contains("romanian")
      loader = MovementLoader(mount: mount, gearName: name, kg: Self.shown(kg, mount), bumpers: floor)
    }
    // A barbell's path is drawn at the end of the sleeve, clear of the body.
    let reach = clip.header.prop.flatMap { clip.gear[$0]?.mount }.map { $0.kind == .bar ? min($0.end - 0.03, 1.07) : 0 } ?? 0
    paths = body.trails().flatMap { line -> [[SIMD3<Float>]] in
      guard line.count > 2, simd_distance(line[0], line[line.count / 2]) > 0.02 else { return [] }
      return reach > 0 ? [-reach, reach].map { x in line.map { $0 + SIMD3(x, 0, 0) } } : [line]
    }
    self.reach = reach
    if standing { covers = measure() }
  }
  private var reach: Float = 0

  /// The angle a movement stands at: its own, turned a little more to the front, or from behind where the back works.
  private static func pose(_ entry: MovementEntry, _ camera: MovementCamera) -> (yaw: Float, pitch: Float) {
    let chosen: [String: Float] = ["barbell-romanian-deadlift": 1.05, "machine-leg-press": 0.8, "barbell-bench-press": 0.9, "underhand-barbell-row": 0.8, "dumbbell-lateral-raise": 0.35]
    let lying = camera.target.y < 0.7
    if let yaw = chosen[entry.id] { return (yaw, lying ? 0.25 : 0.05) }
    if entry.id.contains("pulldown") { return (2.5, 0.05) }
    return (camera.yaw * 0.72, lying ? camera.pitch : 0.05)
  }

  private func measure() -> SIMD4<Float> {
    var low = SIMD2<Float>(repeating: .infinity), high = -low
    let step = max(1, Float(clip.frames) / 10), all = Array(stride(from: Float(0), to: Float(clip.frames), by: step))
    for frame in bare ? [Self.standingFrame] : all {
      body.pose(frame)
      let scene = lens(MovementScene(body: body, heat: [])), view = MovementRenderer.perspective(aspect: 1) * MovementRenderer.look(from: scene.eye, at: scene.target)
      func take(_ p: SIMD3<Float>, _ m: simd_float4x4) {
        let q = m * SIMD4(p, 1), at = SIMD2(q.x, q.y) / q.w
        low = simd_min(low, at)
        high = simd_max(high, at)
      }
      for i in Swift.stride(from: 0, to: body.points.count, by: 3) { take(body.points[i], view) }
      for item in bare ? [] : gear() where item.castsShadow {
        let place = view * item.place, vertices = item.mesh.vertices
        for i in Swift.stride(from: 0, to: vertices.count, by: max(1, vertices.count / 900)) { take(SIMD3(vertices[i].x, vertices[i].y, vertices[i].z), place) }
      }
    }
    return SIMD4(lowHalf: low, highHalf: high)
  }

  /// Puts the movement in a view: feet on `spot.foot`, as large as its box and a person's size allow.
  static func place(_ covers: SIMD4<Float>, tall: Float, bar: Bool, in spot: MovementSpot, size: CGSize) -> simd_float4x4 {
    let w = Float(size.width) / 2, h = Float(size.height) / 2
    let scale = min(Float(spot.width) / (covers.z - covers.x), Float(spot.height) / (covers.w - covers.y), Float(spot.perMetre) * tall / 2)
    // Only the end of a bar may leave the picture.
    let half = (covers.z - covers.x) / 2 * scale, centre = bar ? Float(spot.x) : max(min(Float(spot.x), 2 * w - half - 8), half + 8)
    let x = centre - (covers.x + covers.z) / 2 * scale, y = Float(spot.foot) + covers.y * scale
    return simd_float4x4(SIMD4(scale / w, 0, 0, 0), SIMD4(0, scale / h, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(x / w - 1, 1 - y / h, 0, 1))
  }

  /// With no weight known, gear shows a plain working load. A weight of 0 is an empty bar.
  private static func shown(_ kg: Double?, _ mount: MovementMount) -> Double {
    if let kg { return max(kg, 0) }
    switch mount.kind {
    case .bar: return mount.own + 40
    case .bell: return 16
    case .press: return 80
    case .stack: return 50
    }
  }

  var mount: MovementMount? { loader?.mount }
  var frame: Float {
    get { clock }
    set { clock = min(max(newValue, 0), Float(clip.frames) - 0.01); dirty = true }
  }
  func setAngle(yaw: Float, pitch: Float, zoom: Float = 1) { move = nil; angle.yaw = yaw; angle.pitch = pitch; angle.zoom = zoom; dirty = true }
  func redraw() { dirty = true }

  // MARK: Controls

  func drag(_ x: Float, _ y: Float) {
    move = nil
    turning = false
    angle.yaw -= x * 0.01
    angle.pitch = min(max(angle.pitch + y * 0.008, -0.35), 1.35)
    dirty = true
  }

  func view(_ index: Int) {
    turning = false
    go(Angle(yaw: Self.views[index].yaw, pitch: Self.views[index].pitch, zoom: angle.zoom, center: angle.center))
  }

  /// Turns a standing body to another side of itself.
  func turn(to yaw: Float) { go(Angle(yaw: yaw, pitch: angle.pitch, zoom: angle.zoom, center: angle.center)) }

  private func go(_ to: Angle) {
    var to = to
    to.yaw = angle.yaw + atan2(sin(to.yaw - angle.yaw), cos(to.yaw - angle.yaw))
    if still { move = nil; angle = to } else { move = (angle, to, 0) }
    dirty = true
  }

  /// The body always does the right form; a mistake is a faint ghost that parts from it.
  func show(_ mistake: MovementMistake?) {
    guard mistake != self.mistake else { return }
    self.mistake = mistake
    if let mistake {
      if ghost == nil { ghost = (MovementBody(clip), [:]) }
      if ghost?.parts[mistake.id] == nil, let g = ghost?.body { ghost?.parts[mistake.id] = g.parting(mistake.id) }
    }
    let to = mistake?.id ?? "good"
    if still { change = nil; forms = [to: 1] } else { change = (forms, to, 0) }
    var target = home
    if let mistake {
      if let guide = clip.header.guides?[mistake.id] {
        target = Angle(yaw: guide.yaw, pitch: guide.pitch, zoom: 1.06, center: home.center + (guide.target - home.center) * 0.2 - SIMD3(0, 0.09, 0))
      }
      if let view = mistake.view, view.count == 2 { target.yaw = view[0]; target.pitch = view[1] }
    }
    turning = false
    go(target)
  }

  /// Shows one muscle and leaves the others faint; 0 shows all.
  func solo(_ index: Int) {
    only = index == only ? 0 : index
    heat = body.heat(only: only)
    dirty = true
  }

  /// Puts plates on or takes them off. The lifter settles at the start of the rep meanwhile.
  func setWeight(_ kg: Double?) {
    guard let loader else { return }
    let shown = Self.shown(kg, loader.mount)
    guard shown != loader.kg else { return }
    loader.set(shown, animated: !still)
    if playing, !still, loader.busy, held == nil { held = (clock, 0) }
    dirty = true
  }

  /// Colours the body by any of the 22 muscles instead of the clip's own.
  func setLevels(_ levels: [String: Float]) { heat = body.heat(levels, muscles: MovementLibrary.shared.muscles); dirty = true }

  func setMark(_ muscle: String?) {
    mark = muscle.flatMap { MovementLibrary.shared.muscles.firstIndex(of: $0) }.map { index in body.spread(rounds: 2) { body.rig.atlas[$0] == UInt8(index + 1) ? 1 : 0 } }
    dirty = true
  }

  // MARK: Time

  /// Moves on by `dt` seconds. False when nothing changed, so nothing needs drawing.
  func advance(_ dt: Float) -> Bool {
    if var c = change {
      c.time = min(1, c.time + dt / 0.6)
      let e = c.time * c.time * (3 - 2 * c.time)
      forms = c.from.mapValues { $0 * (1 - e) }
      forms[c.to, default: 0] += e
      if c.time == 1 { forms = [c.to: 1]; change = nil } else { change = c }
      dirty = true
    }
    if var m = move {
      m.time = min(1, m.time + dt / 0.55)
      let e = m.time * m.time * (3 - 2 * m.time)
      func mix(_ a: Float, _ b: Float) -> Float { a + (b - a) * e }
      angle = Angle(yaw: mix(m.from.yaw, m.to.yaw), pitch: mix(m.from.pitch, m.to.pitch), zoom: mix(m.from.zoom, m.to.zoom), center: m.from.center + (m.to.center - m.from.center) * e)
      move = m.time == 1 ? nil : m
      dirty = true
    }
    if let loader {
      if loader.advance(dt, landed: { self.onPlateLanded?() }) { dirty = true }
      let before = push
      push += ((loader.busy && !standing ? 1 : 0) - push) * min(1, dt * (loader.busy ? 5.5 : 3.6))
      if abs(push - before) > 0.0005 { dirty = true } else if !loader.busy, push < 0.002 { push = 0 }
    }
    let count = Float(clip.frames)
    if var h = held {
      // The shorter way back to the first frame, then wait for the plates.
      let way = h.from > count / 2 ? count - h.from : -h.from
      h.time = min(1, h.time + dt / 0.42)
      let e = h.time * h.time * (3 - 2 * h.time)
      clock = h.time == 1 ? 0 : (h.from + way * e + count).truncatingRemainder(dividingBy: count)
      held = h.time == 1 && !resting && !(loader?.busy ?? false) && push < 0.45 ? nil : h
      dirty = true
    } else if playing, !still {
      clock = (clock + dt * clip.fps).truncatingRemainder(dividingBy: count)
      if turning, move == nil { angle.yaw += dt * 0.1 }
      dirty = true
    }
    defer { dirty = false }
    return dirty
  }

  // MARK: Picture

  /// Lying or on all fours, where a hill in front would hide the head and hands.
  var isLow: Bool { standing && (covers.w - covers.y) * tall / 2 < 1.15 }

  func scene(in spot: MovementSpot, size: CGSize) -> MovementScene {
    var scene = scene(aspect: 1)
    scene.place = Self.place(covers, tall: tall, bar: mount?.kind == .bar, in: spot, size: size)
    return scene
  }

  /// The height in metres that the square picture shows.
  private var tall: Float { (bare ? 1.98 : max(clip.header.camera.height, clip.header.camera.width)) * padding / angle.zoom }

  func scene(aspect: Float) -> MovementScene {
    body.pose(clock)
    var scene = MovementScene(look: look, body: body, heat: heat, mark: mark)
    let props = bare ? [] : gear()
    scene.gear = props
    if let ghost, let parts = ghost.parts[mistake?.id ?? change?.from.keys.first { $0 != "good" } ?? ""], mistake != nil || change != nil {
      ghost.body.pose(clock, forms)
      scene.ghost = (ghost.body, parts)
    }
    if !bare {
      scene.lines = standing ? [] : paths
      if !scene.lines.isEmpty { scene.beads = body.propJoints.isEmpty ? (reach > 0 ? [body.bar - SIMD3(reach, 0, 0), body.bar + SIMD3(reach, 0, 0)] : [body.bar]) : body.propJoints.prefix(paths.count).map { body.now[$0].place } }
    }
    scene.floor = standing ? 0 : bare ? 0.97 : 2.3
    return lens(scene, aspect: aspect)
  }

  private func lens(_ scene: MovementScene, aspect: Float = 1) -> MovementScene {
    var scene = scene
    let close = closeUp(), camera = clip.header.camera
    // The clip's camera leaves room for its gear; a plain body fills the height.
    let tall = (bare ? max(1.98, 0.98 / aspect) : max(camera.height, camera.width / aspect)) * padding / angle.zoom / (1 + close.zoom * close.amount)
    let yaw = angle.yaw + close.turn * close.amount, distance = tall / (2 * tan(MovementRenderer.fieldOfView / 2))
    scene.target = angle.center + (close.at - angle.center) * close.amount * close.pull
    scene.eye = scene.target + SIMD3(sin(yaw) * cos(angle.pitch), sin(angle.pitch), cos(yaw) * cos(angle.pitch)) * distance
    scene.yaw = yaw
    return scene
  }

  private var stackLift: Float { loader?.mount.kind == .stack ? -0.065 * (loader?.drop ?? 0) + 0.004 * (loader?.shake ?? 0) : 0 }

  /// Position of every prop and moving machine part, by gear name.
  private func placement(prop index: Int) -> simd_float4x4 {
    let shake = SIMD3<Float>(0, 0.006 * (loader?.shake ?? 0), 0)
    guard !body.propJoints.isEmpty else { return simd_float4x4(translation: body.bar + shake) }
    let pose = body.now[body.propJoints[index]]
    return simd_float4x4(translation: pose.place + shake) * simd_float4x4(pose.turn)
  }

  private func rigidPlace(_ i: Int) -> simd_float4x4 {
    let p = body.places[7 * i..<7 * i + 7], o = p.startIndex
    let lift = clip.header.rigid?[i] == loader?.gearName ? stackLift : 0
    return simd_float4x4(translation: SIMD3(p[o], p[o + 1] + lift, p[o + 2])) * simd_float4x4(simd_quatf(ix: p[o + 3], iy: p[o + 4], iz: p[o + 5], r: p[o + 6]).normalized)
  }

  private func gear() -> [MovementDraw] {
    var out: [MovementDraw] = []
    let header = clip.header, stack = loader?.mount.kind == .stack ? loader : nil, hanging = stack.map { 20 - $0.hanging } ?? 0
    // A clip that never touches its stack still shows it whole.
    func paint(_ group: MovementGear.Group) -> MovementMaterial? {
      if group.tag == "pin" { return nil }
      if let slot = Int(group.tag.dropFirst()), group.tag.hasPrefix("p"), stack != nil {
        return slot >= hanging ? nil : MovementMaterial(color: SIMD3(repeating: 0.035), metal: 0.25, rough: 0.62)
      }
      return .gear(group.color)
    }
    func add(_ name: String?, _ place: simd_float4x4) {
      guard let name, let gear = clip.gear[name] else { return }
      out.append(MovementDraw(mesh: gear.mesh, place: place, material: paint))
    }
    add(header.stationary, matrix_identity_float4x4)
    for piece in header.pieces ?? [] { add(piece.name, simd_float4x4(translation: piece.place.place) * simd_float4x4(piece.place.turn)) }
    var hosts: [simd_float4x4] = []
    for i in 0..<(header.prop == nil ? 0 : max(body.propJoints.count, 1)) {
      let place = placement(prop: i)
      add(header.prop, place)
      if loader?.gearName == header.prop { hosts.append(place) }
    }
    for (i, name) in (header.rigid ?? []).enumerated() {
      let place = rigidPlace(i)
      add(name, place)
      if loader?.gearName == name { hosts.append(place) }
    }
    if let loader { for host in hosts { load(loader, on: host, into: &out) } }

    var moving = 0
    for part in header.parts ?? [] {
      let ends = part.count == 4 ? Array(body.ends[6 * moving..<6 * moving + 6]) : Array(part[4..<10])
      if part.count == 4 { moving += 1 }
      let a = SIMD3(ends[0], ends[1], ends[2]), b = SIMD3(ends[3], ends[4], ends[5]), length = simd_distance(a, b)
      guard length > 1e-4, let mesh = MeshBuilder.shapes[safe: Int(part[0])] else { continue }
      let turn = simd_quatf(from: SIMD3(0, 1, 0), to: (b - a) / length), size = simd_float4x4(diagonal: SIMD4(part[1], length, part[2], 1))
      out.append(MovementDraw(mesh: mesh, place: simd_float4x4(translation: (a + b) / 2) * simd_float4x4(turn) * size, material: { _ in .gear(UInt32(part[3])) }))
    }
    if let height = header.water {
      let slab = simd_float4x4(translation: SIMD3(0, height, 0)) * simd_float4x4(diagonal: SIMD4(1.6, 0.004, 3.3, 1))
      out.append(MovementDraw(mesh: MeshBuilder.shapes[1], place: slab, material: { _ in MovementMaterial(color: MovementMaterial.linear(0x4AA3D8), metal: 0, rough: 0.15, alpha: 0.32) }, castsShadow: false))
    }
    return out
  }

  private func load(_ loader: MovementLoader, on host: simd_float4x4, into out: inout [MovementDraw]) {
    if loader.mount.kind == .stack {
      let first = 20 - loader.hanging
      if let home = clip.gear[stackHome] {
        out.append(MovementDraw(mesh: home.mesh, place: host, material: { group in
          guard group.tag.hasPrefix("p"), let slot = Int(group.tag.dropFirst()), slot >= first else { return nil }
          return MovementMaterial(color: SIMD3(repeating: 0.2), metal: 0.3, rough: 0.55)
        }))
      }
      if let gear = clip.gear[loader.gearName] {
        let place = host * simd_float4x4(translation: SIMD3(loader.pinOut * 0.09, (loader.pinSlot - 9) * 0.02845, 0))
        out.append(MovementDraw(mesh: gear.mesh, place: place, material: { $0.tag == "pin" ? MovementMaterial(color: MovementMaterial.linear(0xF0A92E), metal: 0.3, rough: 0.4) : nil }))
      }
      return
    }
    let bell = loader.mount.kind == .bell
    for (a, axis) in loader.mount.axes.enumerated() {
      let sleeve = host * simd_float4x4(translation: SIMD3(0, axis[0], axis[1]))
      for plate in loader.plates where plate.slot % loader.mount.axes.count == a {
        let (x, size) = loader.pose(plate)
        guard size > 0.01 else { continue }
        for s in [Float(-1), 1] {
          let turn = simd_quatf(angle: Float(plate.slot) * 1.9 + s, axis: SIMD3(1, 0, 0))
          let place = sleeve * simd_float4x4(translation: SIMD3(s * x, 0, 0)) * simd_float4x4(turn) * simd_float4x4(diagonal: SIMD4(size, size * plate.swell, size * plate.swell, 1))
          let stripe = MovementMaterial(color: MovementMaterial.linear(plate.disc.stripe) * (1 + plate.glow * 1.4), metal: 0.1, rough: 0.5, glow: plate.glow * 0.35)
          out.append(MovementDraw(mesh: plate.mesh, place: place, material: { group in
            switch group.tag { case "stripe": stripe; case "steel": .steel; case "paint": .paint; default: .rubber }
          }))
        }
      }
      // A collar closes the plates in. An empty peg on a leg press has none.
      guard loader.mount.kind != .press || loader.filled[a] > 0 || loader.collar > 0.01 else { continue }
      let collar = MovementPlates.tube(-0.011, 0.011, radius: bell ? 0.024 : 0.04), at = loader.mount.start + loader.filled[a] + 0.012 + loader.collar * (bell ? 0.06 : 0.16)
      for s in [Float(-1), 1] {
        out.append(MovementDraw(mesh: collar, place: sleeve * simd_float4x4(translation: SIMD3(s * at, 0, 0)), material: { _ in .steel }))
        if bell { out.append(MovementDraw(mesh: MovementPlates.tube(0.076, 0.172, radius: 0.0125), place: sleeve * simd_float4x4(diagonal: SIMD4(s, 1, 1, 1)), material: { _ in .steel })) }
      }
    }
  }

  /// While plates move, the camera comes in to the end of the bar, or to the pin.
  private func closeUp() -> (amount: Float, at: SIMD3<Float>, zoom: Float, pull: Float, turn: Float) {
    guard let loader, push > 0.001 else { return (0, angle.center, 0, 0, 0) }
    let amount = push * push * (3 - 2 * push)
    func point(_ m: simd_float4x4, _ p: SIMD3<Float>) -> SIMD3<Float> { let q = m * SIMD4(p, 1); return SIMD3(q.x, q.y, q.z) }
    func turn(to yaw: Float) -> Float { atan2(sin(yaw - angle.yaw), cos(yaw - angle.yaw)) }
    let rigid = clip.header.rigid?.firstIndex(of: loader.gearName).map(rigidPlace)
    if loader.mount.kind == .stack {
      return (amount, point(rigid ?? matrix_identity_float4x4, SIMD3(0.05, 0.366 + (loader.pinSlot - 9) * 0.02845, -0.275)), 1.3, 0.8, turn(to: -1.05))
    }
    let hosts = rigid.map { [$0] } ?? (0..<max(body.propJoints.count, 1)).map(placement(prop:)), bell = loader.mount.kind == .bell
    let reach = bell ? 0.13 : loader.mount.start + 0.155, toward = SIMD3(sin(angle.yaw), 0, cos(angle.yaw))
    let ends = hosts.flatMap { host in loader.mount.axes.flatMap { axis in [Float(-1), 1].map { point(host, SIMD3($0 * reach, axis[0], axis[1])) } } }
    let at = ends.max { simd_dot($0, toward) < simd_dot($1, toward) } ?? angle.center
    var way: Float = 0
    if abs(sin(angle.yaw)) < 0.72 { let side: Float = at.x < 0 ? -1 : 1; way = turn(to: cos(angle.yaw) >= 0 ? side * 0.85 : side * (.pi - 0.85)) }
    return (amount, at, bell ? 1.5 : 1.05, bell ? 0.8 : 0.62, way)
  }

  /// The muscle group under a point of the picture, from -1 to 1 each way: the clip's own, and the map's.
  func muscle(at point: SIMD2<Float>, in spot: MovementSpot, size: CGSize) -> (group: Int, name: String?)? {
    let place = Self.place(covers, tall: tall, bar: mount?.kind == .bar, in: spot, size: size)
    return muscle(at: SIMD2((point.x - place.columns.3.x) / place.columns.0.x, (point.y - place.columns.3.y) / place.columns.1.y), aspect: 1)
  }

  func muscle(at point: SIMD2<Float>, aspect: Float) -> (group: Int, name: String?)? {
    let scene = scene(aspect: aspect), z = simd_normalize(scene.eye - scene.target), x = simd_normalize(simd_cross(SIMD3(0, 1, 0), z)), y = simd_cross(z, x), h = tan(MovementRenderer.fieldOfView / 2)
    guard let face = body.hit(origin: scene.eye, direction: simd_normalize(x * point.x * h * aspect + y * point.y * h - z)) else { return nil }
    let muscles = MovementLibrary.shared.muscles, index = Int(body.rig.atlas[face]) - 1
    return (Int(clip.groups[face]), muscles.indices.contains(index) ? muscles[index] : nil)
  }
}

/// Where a movement stands in a larger view, in the view's points.
struct MovementSpot: Equatable {
  /// The middle of it, and the line it stands on.
  var x: Double
  var foot: Double
  /// The most room it may take.
  var width: Double
  var height: Double
  /// Keeps people the same size from one exercise to the next.
  var perMetre: Double = 130

  func mixed(_ to: MovementSpot, _ k: Double) -> MovementSpot {
    func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * k }
    return MovementSpot(x: mix(x, to.x), foot: mix(foot, to.foot), width: mix(width, to.width), height: mix(height, to.height), perMetre: mix(perMetre, to.perMetre))
  }
}

extension simd_float4x4 {
  init(translation t: SIMD3<Float>) { self.init(SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(t, 1)) }
}

private extension Array {
  subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
