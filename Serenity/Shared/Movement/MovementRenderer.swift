import CoreGraphics
import ImageIO
import Metal
import simd

/// Pipelines and the skin picture, made once.
final class MovementGPU: @unchecked Sendable {
  static let shared: MovementGPU? = {
    do { return try MovementGPU() } catch {
      AppLogger.error("3D movements can't draw: \(error)")
      return nil
    }
  }()

  static let color = MTLPixelFormat.bgra8Unorm
  static let depth = MTLPixelFormat.depth32Float
  static let samples = 4
  static let shadowSize = 1024

  let device: MTLDevice
  let queue: MTLCommandQueue
  let skin: MTLTexture
  let backdrop, floor, body, ghostDepth, ghost, gear, bodyShadow, gearShadow, flat: MTLRenderPipelineState
  let writes, reads, none: MTLDepthStencilState

  private init() throws {
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw MovementError.missing("Metal") }
    self.device = device
    self.queue = queue
    let library = try device.makeLibrary(source: movementShaders, options: nil)

    func pipeline(_ vertex: String, _ fragment: String?, blends: Bool = false, shadow: Bool = false, paints: Bool = true) throws -> MTLRenderPipelineState {
      let d = MTLRenderPipelineDescriptor()
      d.vertexFunction = library.makeFunction(name: vertex)
      d.fragmentFunction = fragment.flatMap(library.makeFunction(name:))
      d.depthAttachmentPixelFormat = Self.depth
      if !shadow {
        d.rasterSampleCount = Self.samples
        let c = d.colorAttachments[0]!
        c.pixelFormat = Self.color
        c.writeMask = paints ? .all : []
        c.isBlendingEnabled = blends
        c.sourceRGBBlendFactor = .sourceAlpha
        c.destinationRGBBlendFactor = .oneMinusSourceAlpha
        c.sourceAlphaBlendFactor = .one
        c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
      }
      return try device.makeRenderPipelineState(descriptor: d)
    }
    backdrop = try pipeline("backdropVertex", "backdropFragment")
    floor = try pipeline("floorVertex", "floorFragment", blends: true)
    body = try pipeline("bodyVertex", "bodyFragment")
    ghostDepth = try pipeline("bodyVertex", "ghostFragment", paints: false)
    ghost = try pipeline("bodyVertex", "ghostFragment", blends: true)
    gear = try pipeline("gearVertex", "gearFragment", blends: true)
    flat = try pipeline("flatVertex", "flatFragment", blends: true)
    bodyShadow = try pipeline("bodyShadow", nil, shadow: true)
    gearShadow = try pipeline("gearShadow", nil, shadow: true)

    func state(_ compare: MTLCompareFunction, _ write: Bool) throws -> MTLDepthStencilState {
      let d = MTLDepthStencilDescriptor()
      d.depthCompareFunction = compare
      d.isDepthWriteEnabled = write
      guard let made = device.makeDepthStencilState(descriptor: d) else { throw MovementError.missing("depth state") }
      return made
    }
    writes = try state(.lessEqual, true)
    reads = try state(.lessEqual, false)
    none = try state(.always, false)
    skin = try Self.picture(MovementLibrary.shared.skinImage(), device: device, queue: queue)
  }

  /// The skin's muscle lines, as linear brightness.
  private static func picture(_ data: Data?, device: MTLDevice, queue: MTLCommandQueue) throws -> MTLTexture {
    guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw MovementError.missing("skin") }
    let size = 1024
    var pixels = [UInt8](repeating: 0, count: size * size)
    let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
      guard let context = CGContext(data: bytes.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
      context.interpolationQuality = .high
      context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
      return true
    }
    let table = (0..<256).map { UInt8((pow(Float($0) / 255, 2.2) * 255).rounded()) }
    pixels = pixels.map { table[Int($0)] }
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: size, height: size, mipmapped: true)
    guard drawn, let texture = device.makeTexture(descriptor: d), let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else { throw MovementError.missing("skin texture") }
    texture.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0, withBytes: pixels, bytesPerRow: size)
    blit.generateMipmaps(for: texture)
    blit.endEncoding()
    commands.commit()
    return texture
  }

  func buffer<T>(_ values: [T]) -> MTLBuffer? {
    values.isEmpty ? nil : values.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
  }
}

/// Colours of the stage for one theme.
struct MovementLook: Equatable {
  var light = false
  var middle = SIMD3<Float>(0.090, 0.094, 0.106)
  var edge = SIMD3<Float>(0.051, 0.051, 0.051)
  /// Nothing behind the body, for standing in the landscape.
  var clear = false

  /// The landscape's light: a warm grey body, muscles in the one warm colour, no blue in the rim.
  static let dusk = MovementLook(clear: true)
}

struct MovementMaterial {
  var color: SIMD3<Float>
  var metal: Float
  var rough: Float
  var alpha: Float = 1
  var glow: Float = 0

  static func linear(_ hex: UInt32) -> SIMD3<Float> {
    func c(_ shift: UInt32) -> Float { let v = Float(hex >> shift & 255) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    return SIMD3(c(16), c(8), c(0))
  }

  static let steel = MovementMaterial(color: SIMD3(0.42, 0.42, 0.44), metal: 0.85, rough: 0.3)
  static let rubber = MovementMaterial(color: SIMD3(0.05, 0.05, 0.052), metal: 0.2, rough: 0.58)
  static let paint = MovementMaterial(color: linear(0xC9CCD1), metal: 0, rough: 0.7)

  /// Every machine in the app's own greys: bright parts read as steel, the rest as dark frame or pad.
  static func gear(_ hex: UInt32) -> MovementMaterial {
    let c = linear(hex), l = 0.3 * c.x + 0.59 * c.y + 0.11 * c.z, steel = l > 0.35, k = steel ? 0.2 : 0.05 + l * 0.18
    return MovementMaterial(color: SIMD3(k, k, k * 1.03), metal: steel ? 0.45 : 0.25, rough: steel ? 0.48 : 0.62)
  }
}

/// One piece of gear to draw.
struct MovementDraw {
  var mesh: MovementMeshData
  var place: simd_float4x4
  /// Nil leaves a group out.
  var material: (MovementGear.Group) -> MovementMaterial?
  var castsShadow = true
}

/// Everything in one picture.
struct MovementScene {
  var look = MovementLook()
  var body: MovementBody
  var heat: [Float]
  var mark: [Float]?
  var gear: [MovementDraw] = []
  var ghost: (body: MovementBody, parts: [Float])?
  var lines: [[SIMD3<Float>]] = []
  var beads: [SIMD3<Float>] = []
  var floor: Float = 2.3
  var eye = SIMD3<Float>(0, 1, 10)
  var target = SIMD3<Float>(0, 1, 0)
  /// Camera angle around the body, which the rim lights follow.
  var yaw: Float = 0
  /// Where the picture lies in its view; nil fills it.
  var place: simd_float4x4?
}

/// Draws scenes. One per view, so each keeps its own buffers in flight.
final class MovementRenderer {
  static let fieldOfView: Float = 12 * .pi / 180

  private struct Frame {
    var camera, light: simd_float4x4
    var eye, key, rimA, rimB, middle, edge, ghost, ghostTint, look: SIMD4<Float>
  }
  private struct Model { var place, turn: simd_float4x4; var color, surface: SIMD4<Float> }
  private struct Skin { var base, tint, mark, amount: SIMD4<Float> }
  private final class MeshBuffers { let vertices, indices: MTLBuffer; init(_ v: MTLBuffer, _ i: MTLBuffer) { (vertices, indices) = (v, i) } }
  private final class RigBuffers { let weld, uv, drawn: MTLBuffer; init(_ w: MTLBuffer, _ u: MTLBuffer, _ d: MTLBuffer) { (weld, uv, drawn) = (w, u, d) } }

  private let gpu: MovementGPU
  private let shadow: MTLTexture
  private let gate = DispatchSemaphore(value: 3)
  private var ring: [[String: MTLBuffer]] = [[:], [:], [:]]
  private var turn = 0
  private static let tint = SIMD4<Float>(0.86, 0.1, 0.07, 1), duskTint = SIMD4<Float>(MovementMaterial.linear(0xE8672C), 1), marked = SIMD4<Float>(MovementMaterial.linear(0x3F78F0), 1)

  init?() {
    guard let gpu = MovementGPU.shared else { return nil }
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: MovementGPU.depth, width: MovementGPU.shadowSize, height: MovementGPU.shadowSize, mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]
    d.storageMode = .private
    guard let shadow = gpu.device.makeTexture(descriptor: d) else { return nil }
    self.gpu = gpu
    self.shadow = shadow
  }

  // MARK: Matrices

  static func perspective(aspect: Float) -> simd_float4x4 {
    let y = 1 / tan(fieldOfView / 2), near: Float = 0.5, far: Float = 120, z = far / (near - far)
    return simd_float4x4(SIMD4(y / aspect, 0, 0, 0), SIMD4(0, y, 0, 0), SIMD4(0, 0, z, -1), SIMD4(0, 0, z * near, 0))
  }

  static func look(from eye: SIMD3<Float>, at target: SIMD3<Float>) -> simd_float4x4 {
    let z = simd_normalize(eye - target), side = simd_cross(SIMD3(0, 1, 0), z)
    let x = simd_length(side) < 1e-4 ? SIMD3<Float>(1, 0, 0) : simd_normalize(side), y = simd_cross(z, x)
    return simd_float4x4(SIMD4(x.x, y.x, z.x, 0), SIMD4(x.y, y.y, z.y, 0), SIMD4(x.z, y.z, z.z, 0), SIMD4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1))
  }

  private static let key = SIMD3<Float>(-2.2, 4.6, 3)
  private static let light: simd_float4x4 = {
    let r: Float = 1.9, t: Float = 2.3, b: Float = -1.9, n: Float = 1, f: Float = 10
    let box = simd_float4x4(SIMD4(1 / r, 0, 0, 0), SIMD4(0, 2 / (t - b), 0, 0), SIMD4(0, 0, 1 / (n - f), 0), SIMD4(0, -(t + b) / (t - b), n / (n - f), 1))
    return box * look(from: key, at: .zero)
  }()

  // MARK: Buffers

  private func write<T>(_ name: String, _ values: [T]) -> MTLBuffer? {
    values.withUnsafeBytes { bytes in
      guard bytes.count > 0 else { return nil }
      if ring[turn][name].map({ $0.length < bytes.count }) ?? true { ring[turn][name] = gpu.device.makeBuffer(length: bytes.count, options: .storageModeShared) }
      guard let buffer = ring[turn][name] else { return nil }
      buffer.contents().copyMemory(from: bytes.baseAddress!, byteCount: bytes.count)
      return buffer
    }
  }

  private func buffers(_ mesh: MovementMeshData) -> MeshBuffers? {
    if let made = mesh.gpu as? MeshBuffers { return made }
    guard let v = gpu.buffer(mesh.vertices), let i = gpu.buffer(mesh.indices) else { return nil }
    let made = MeshBuffers(v, i)
    mesh.gpu = made
    return made
  }

  private func buffers(_ rig: MovementRig) -> RigBuffers? {
    if let made = rig.gpu as? RigBuffers { return made }
    guard let w = gpu.buffer(rig.weld), let u = gpu.buffer(rig.uv), let d = gpu.buffer(rig.drawn) else { return nil }
    let made = RigBuffers(w, u, d)
    rig.gpu = made
    return made
  }

  // MARK: Drawing

  /// Draws into `pass`, which must have a 4× colour target that resolves and a 4× depth target.
  func draw(_ scene: MovementScene, pass: MTLRenderPassDescriptor, size: CGSize, finish: (MTLCommandBuffer) -> Void) {
    guard size.width > 0, size.height > 0, let rig = buffers(scene.body.rig), let commands = gpu.queue.makeCommandBuffer() else { return }
    gate.wait()
    turn = (turn + 1) % ring.count
    commands.addCompletedHandler { [gate] _ in gate.signal() }
    defer { finish(commands); commands.commit() }

    let light: Float = scene.look.light ? 1 : 0, y = scene.yaw, dusk = scene.look.clear, lens = scene.place.map { $0 * Self.perspective(aspect: 1) } ?? Self.perspective(aspect: Float(size.width / size.height)), view = lens * Self.look(from: scene.eye, at: scene.target)
    var frame = Frame(
      camera: view, light: Self.light, eye: SIMD4(scene.eye, 1), key: SIMD4(simd_normalize(Self.key), 0),
      rimA: SIMD4(simd_normalize(SIMD3(sin(y + 2.5) * 4, 2.6, cos(y + 2.5) * 4)), 0), rimB: SIMD4(simd_normalize(SIMD3(sin(y - 2.3) * 4, 1.6, cos(y - 2.3) * 4)), 0),
      middle: SIMD4(scene.look.middle, 1), edge: SIMD4(scene.look.edge, 1),
      // Without a ground of its own it may stand on dark or light: a middle grey shows on both.
      ghost: dusk ? SIMD4(0.12, 0.5, 1.8, 0) : light > 0 ? SIMD4(0.06, 0.24, 2, 0) : SIMD4(0.03, 0.2, 2.2, 0), ghostTint: dusk ? SIMD4(0.36, 0.35, 0.34, 1) : light > 0 ? SIMD4(0.16, 0.2, 0.28, 1) : SIMD4(0.93, 0.9, 0.88, 1),
      look: SIMD4(light, 0.92, dusk ? 1 : 0, 0)
    )
    guard let points = write("points", scene.body.points), let normals = write("normals", scene.body.normals), let heat = write("heat", scene.heat),
          let mark = write("mark", scene.mark ?? [Float](repeating: 0, count: scene.heat.count)) else { return }
    let drawn = scene.body.rig.drawn.count, bytes = MemoryLayout<Frame>.stride

    let shadowPass = MTLRenderPassDescriptor()
    shadowPass.depthAttachment.texture = shadow
    shadowPass.depthAttachment.loadAction = .clear
    shadowPass.depthAttachment.storeAction = .store
    if let e = commands.makeRenderCommandEncoder(descriptor: shadowPass) {
      e.setDepthStencilState(gpu.writes)
      e.setVertexBytes(&frame, length: bytes, index: 0)
      e.setRenderPipelineState(gpu.bodyShadow)
      e.setVertexBuffer(points, offset: 0, index: 1)
      e.setVertexBuffer(rig.weld, offset: 0, index: 3)
      e.drawIndexedPrimitives(type: .triangle, indexCount: drawn, indexType: .uint16, indexBuffer: rig.drawn, indexBufferOffset: 0)
      e.setRenderPipelineState(gpu.gearShadow)
      for item in scene.gear where item.castsShadow { encode(item, e, fragment: false) }
      e.endEncoding()
    }

    guard let e = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
    e.setVertexBytes(&frame, length: bytes, index: 0)
    e.setFragmentBytes(&frame, length: bytes, index: 0)
    e.setFragmentTexture(shadow, index: 0)
    e.setFragmentTexture(gpu.skin, index: 1)
    if !dusk {
      e.setDepthStencilState(gpu.none)
      e.setRenderPipelineState(gpu.backdrop)
      e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    e.setDepthStencilState(gpu.writes)
    e.setRenderPipelineState(gpu.body)
    var skin = Skin(base: SIMD4(MovementMaterial.linear(dusk ? 0x8B8782 : 0x7D828A), 1), tint: dusk ? Self.duskTint : Self.tint, mark: Self.marked, amount: SIMD4(0.97, dusk ? 0.22 : 0.3, scene.mark == nil ? 0 : 0.9, 0))
    e.setFragmentBytes(&skin, length: MemoryLayout<Skin>.stride, index: 1)
    func bodyBuffers(_ p: MTLBuffer, _ n: MTLBuffer, _ h: MTLBuffer) {
      for (i, b) in [p, n, rig.weld, rig.uv, h, mark].enumerated() { e.setVertexBuffer(b, offset: 0, index: i + 1) }
    }
    bodyBuffers(points, normals, heat)
    e.drawIndexedPrimitives(type: .triangle, indexCount: drawn, indexType: .uint16, indexBuffer: rig.drawn, indexBufferOffset: 0)
    e.setRenderPipelineState(gpu.gear)
    for item in scene.gear { encode(item, e, fragment: true) }

    if scene.floor > 0 {
      var size = scene.floor
      e.setRenderPipelineState(gpu.floor)
      e.setDepthStencilState(gpu.reads)
      e.setVertexBytes(&size, length: 4, index: 1)
      e.setFragmentBytes(&size, length: 4, index: 1)
      e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    if let ghost = scene.ghost, let p = write("ghostPoints", ghost.body.points), let n = write("ghostNormals", ghost.body.normals), let parts = write("ghostParts", ghost.parts) {
      bodyBuffers(p, n, parts)
      // Pushed back, so it never flickers through the skin it shares with the real body.
      e.setDepthBias(60, slopeScale: 2, clamp: 0.002)
      e.setDepthStencilState(gpu.writes)
      e.setRenderPipelineState(gpu.ghostDepth)
      e.drawIndexedPrimitives(type: .triangle, indexCount: drawn, indexType: .uint16, indexBuffer: rig.drawn, indexBufferOffset: 0)
      e.setDepthStencilState(gpu.reads)
      e.setRenderPipelineState(gpu.ghost)
      e.drawIndexedPrimitives(type: .triangle, indexCount: drawn, indexType: .uint16, indexBuffer: rig.drawn, indexBufferOffset: 0)
      e.setDepthBias(0, slopeScale: 0, clamp: 0)
    }

    if !scene.lines.isEmpty { overlay(scene, view, size, e) }
    e.endEncoding()
  }

  private func encode(_ item: MovementDraw, _ e: MTLRenderCommandEncoder, fragment: Bool) {
    guard let mesh = buffers(item.mesh) else { return }
    e.setVertexBuffer(mesh.vertices, offset: 0, index: 1)
    let turn = item.place.inverse.transpose
    for group in item.mesh.groups {
      guard let m = item.material(group) else { continue }
      var model = Model(place: item.place, turn: turn, color: SIMD4(m.color, 1), surface: SIMD4(m.metal, m.rough, m.alpha, m.glow))
      e.setVertexBytes(&model, length: MemoryLayout<Model>.stride, index: 2)
      if fragment { e.setFragmentBytes(&model, length: MemoryLayout<Model>.stride, index: 2) }
      e.drawIndexedPrimitives(type: .triangle, indexCount: group.range.count, indexType: .uint32, indexBuffer: mesh.indices, indexBufferOffset: group.range.lowerBound * 4)
    }
  }

  /// The path of the weight, drawn flat over everything so the body never hides it.
  private func overlay(_ scene: MovementScene, _ view: simd_float4x4, _ size: CGSize, _ e: MTLRenderCommandEncoder) {
    let pixels = SIMD2<Float>(Float(size.width), Float(size.height)) / 2, width = max(2.6, pixels.y / 130), dot = max(4, pixels.y / 72)
    func at(_ p: SIMD3<Float>) -> SIMD2<Float> { let q = view * SIMD4(p, 1); return SIMD2(q.x, q.y) / q.w * pixels }
    var strokes: [SIMD2<Float>] = [], dots: [SIMD2<Float>] = []
    for line in scene.lines where line.count > 2 {
      let p = line.map(at), n = p.count
      let offsets = (0..<n).map { i -> SIMD2<Float> in
        let d = p[(i + 1) % n] - p[(i + n - 1) % n], l = simd_length(d)
        return l < 1e-3 ? .zero : SIMD2(-d.y, d.x) / l * width / 2
      }
      for i in 0..<n { let j = (i + 1) % n; strokes += [p[i] + offsets[i], p[i] - offsets[i], p[j] + offsets[j], p[j] + offsets[j], p[i] - offsets[i], p[j] - offsets[j]] }
    }
    for bead in scene.beads {
      let c = at(bead)
      for i in 0..<20 { let t = [Float(i), Float(i + 1)].map { $0 / 20 * 2 * .pi }; dots += [c, c + SIMD2(cos(t[0]), sin(t[0])) * dot, c + SIMD2(cos(t[1]), sin(t[1])) * dot] }
    }
    e.setDepthStencilState(gpu.none)
    e.setRenderPipelineState(gpu.flat)
    let blue: SIMD4<Float> = scene.look.light ? SIMD4(0.2, 0.42, 0.88, 0.95) : SIMD4(0.553, 0.706, 1, 0.95), bead: SIMD4<Float> = scene.look.light ? SIMD4(0.1, 0.2, 0.4, 1) : SIMD4(1, 1, 1, 1)
    for (name, points, color) in [("strokes", strokes, blue), ("dots", dots, bead)] {
      var color = color
      guard let buffer = write(name, points.map { $0 / pixels }) else { continue }
      e.setVertexBuffer(buffer, offset: 0, index: 1)
      e.setVertexBytes(&color, length: 16, index: 2)
      e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: points.count)
    }
  }

  // MARK: Stills

  /// Draws one picture off screen.
  func image(_ scene: MovementScene, width: Int, height: Int) -> CGImage? {
    func texture(_ format: MTLPixelFormat, samples: Int, _ usage: MTLTextureUsage, _ storage: MTLStorageMode) -> MTLTexture? {
      let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
      d.textureType = samples > 1 ? .type2DMultisample : .type2D
      d.sampleCount = samples
      d.usage = usage
      d.storageMode = storage
      return gpu.device.makeTexture(descriptor: d)
    }
    guard let color = texture(MovementGPU.color, samples: MovementGPU.samples, .renderTarget, .private),
          let depth = texture(MovementGPU.depth, samples: MovementGPU.samples, .renderTarget, .private),
          let out = texture(MovementGPU.color, samples: 1, .renderTarget, .private),
          let bytes = gpu.device.makeBuffer(length: width * height * 4, options: .storageModeShared) else { return nil }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = color
    pass.colorAttachments[0].resolveTexture = out
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].clearColor = MTLClearColor()
    pass.colorAttachments[0].storeAction = .multisampleResolve
    pass.depthAttachment.texture = depth
    pass.depthAttachment.loadAction = .clear
    pass.depthAttachment.storeAction = .dontCare
    var sent: MTLCommandBuffer?
    draw(scene, pass: pass, size: CGSize(width: width, height: height)) { commands in
      if let blit = commands.makeBlitCommandEncoder() {
        blit.copy(from: out, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: width, height: height, depth: 1), to: bytes, destinationOffset: 0, destinationBytesPerRow: width * 4, destinationBytesPerImage: width * height * 4)
        blit.endEncoding()
      }
      sent = commands
    }
    guard let sent else { return nil }
    sent.waitUntilCompleted()
    guard sent.status == .completed, let provider = CGDataProvider(data: Data(bytes: bytes.contents(), count: width * height * 4) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                   bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | (scene.look.clear ? CGImageAlphaInfo.premultipliedFirst : .noneSkipFirst).rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
  }
}
