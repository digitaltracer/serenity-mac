import CoreGraphics
import Metal
import simd

/// Draws the landscape on the graphics chip. One triangle, worked out for each pixel, so nothing is redrawn on the processor.
final class LandscapeGPU: @unchecked Sendable {
  static let shared: LandscapeGPU? = {
    do { return try LandscapeGPU() } catch {
      AppLogger.error("The landscape can't draw: \(error)")
      return nil
    }
  }()

  static let color = MTLPixelFormat.bgra8Unorm

  /// A body stands between the back and the front, so each can be drawn alone.
  enum Part: Int32 {
    case whole, back, front
  }

  let device: MTLDevice
  private let queue: MTLCommandQueue
  private let pipeline: MTLRenderPipelineState
  private let grain: MTLTexture

  private init() throws {
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw MovementError.missing("Metal") }
    self.device = device
    self.queue = queue
    let library = try device.makeLibrary(source: landscapeShader, options: nil), d = MTLRenderPipelineDescriptor()
    d.vertexFunction = library.makeFunction(name: "landVertex")
    d.fragmentFunction = library.makeFunction(name: "landFragment")
    d.colorAttachments[0].pixelFormat = Self.color
    pipeline = try device.makeRenderPipelineState(descriptor: d)

    let size = 160, t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: size, height: size, mipmapped: false)
    var seed: UInt32 = 0x5E4E17
    let noise = (0..<size * size).map { _ -> UInt8 in
      seed ^= seed << 13
      seed ^= seed >> 17
      seed ^= seed << 5
      return UInt8(truncatingIfNeeded: seed >> 8)
    }
    guard let texture = device.makeTexture(descriptor: t) else { throw MovementError.missing("grain") }
    texture.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0, withBytes: noise, bytesPerRow: size)
    grain = texture
  }

  @discardableResult
  func draw(_ uniforms: LandscapeUniforms, ridges: [SIMD4<Float>], part: Part, pass: MTLRenderPassDescriptor, then: (MTLCommandBuffer) -> Void = { _ in }) -> MTLCommandBuffer? {
    var uniforms = uniforms
    uniforms.part = part.rawValue
    guard !ridges.isEmpty, let commands = queue.makeCommandBuffer(),
          let edges = ridges.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }),
          let target = pass.colorAttachments[0].texture
    else { return nil }
    // The list covers all under the horizon except at its round corners, so only a strip is worked out there. Focus has no list.
    let flat = SIMD3<Double>(uniforms.frontLow.x.double, uniforms.frontLow.y.double, uniforms.frontLow.z.double) * (246.0 / 255) + 4.5 / 255
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].clearColor = MTLClearColor(red: flat.x, green: flat.y, blue: flat.z, alpha: 1)
    guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
    let rows = uniforms.barLook.x < 1 ? target.height : min(target.height, max(1, Int(((uniforms.base + 32) * uniforms.pixels).rounded(.up))))
    encoder.setScissorRect(MTLScissorRect(x: 0, y: 0, width: target.width, height: rows))
    encoder.setRenderPipelineState(pipeline)
    encoder.setFragmentBytes(&uniforms, length: MemoryLayout<LandscapeUniforms>.stride, index: 0)
    encoder.setFragmentBuffer(edges, offset: 0, index: 1)
    encoder.setFragmentTexture(grain, index: 0)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.endEncoding()
    then(commands)
    commands.commit()
    return commands
  }

  /// A finished picture, for tests and previews.
  func image(_ state: LandscapeState, layout: LandscapeLayout, theme: LandscapeTheme, pixels: Double, part: Part = .whole) -> CGImage? {
    let width = Int((layout.width * pixels).rounded()), height = Int((layout.height * pixels).rounded())
    let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.color, width: width, height: height, mipmapped: false)
    t.usage = [.renderTarget]
    t.storageMode = .shared
    guard let texture = device.makeTexture(descriptor: t) else { return nil }
    let ridges = LandscapeLight.ridges(state, layout, edges: LandscapeLight.edges(layout))
    guard let done = draw(LandscapeLight.uniforms(state, layout, theme, ridges: ridges, pixels: pixels), ridges: ridges, part: part, pass: Self.pass(texture)) else { return nil }
    done.waitUntilCompleted()
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    return CGDataProvider(data: Data(bytes) as CFData).flatMap {
      CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: info), provider: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
  }

  static func pass(_ texture: MTLTexture) -> MTLRenderPassDescriptor {
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture
    pass.colorAttachments[0].storeAction = .store
    return pass
  }
}

private extension Float {
  var double: Double { Double(self) }
}

/// All colours are display values, mixed as the browser mixes them, so the picture matches the prototype.
private let landscapeShader = """
#include <metal_stdlib>
using namespace metal;

struct Scene {
  float2 size; float pixels; float base;
  float4 skyTop, skyLow, warm;
  float4 hillTop[3], hillLow[3], hillFade[3];
  float4 frontTop, frontLow, sunLow;
  float4 sun, glow, dot, bars, lit, barLook;
  int part, count; int2 spare;
};

struct Corner { float4 place [[position]]; };

vertex Corner landVertex(uint i [[vertex_id]]) {
  return { float4(i == 1 ? 3.0 : -1.0, i == 2 ? 3.0 : -1.0, 0, 1) };
}

static float cover(float inside, float pixels) { return saturate(inside * pixels + 0.5); }

fragment float4 landFragment(Corner in [[stage_in]], constant Scene& s [[buffer(0)]], constant float4* edges [[buffer(1)]], texture2d<float> noise [[texture(0)]]) {
  constexpr sampler soft(filter::linear, address::repeat);
  float2 p = in.place.xy / s.pixels;
  float at = clamp(p.x / 2.0, 0.0, float(s.count - 1));
  int i = min(int(at), max(s.count - 2, 0));
  float4 edge = mix(edges[i], edges[i + 1], at - float(i));
  float4 step = (edges[i + 1] - edges[i]) * 0.5, lean = sqrt(1.0 + step * step);

  // Colour already multiplied by how much of it covers, so the front can be laid over a body.
  float3 c = 0;
  float a = 0;

  if (s.part != 2) {
    a = 1;
    c = mix(s.skyTop.rgb, s.skyLow.rgb, saturate(p.y / (s.base * 0.86)));
    float d = distance(p, s.sun.xy);
    float3 reach = float3(210, 96, 44) * s.sun.w, glow = s.glow.xyz * saturate(1.0 - d / reach);
    c = mix(c, s.warm.rgb, glow.x);
    c = mix(c, s.warm.rgb, glow.y);
    c = mix(c, s.warm.rgb, glow.z);
    float3 disc = mix(float3(1.0, 0.953, 0.886), s.sunLow.rgb, saturate((p.y - s.sun.y + 15.0) / 30.0));
    c = mix(c, disc, cover(14.5 - d, s.pixels) * s.sun.z);
    for (int h = 0; h < 3; h++) {
      float3 hill = mix(s.hillTop[h].rgb, s.hillLow[h].rgb, saturate((p.y - s.hillFade[h].x) / s.hillFade[h].y));
      c = mix(c, hill, cover((p.y - edge[h]) / lean[h], s.pixels));
    }
  }

  if (s.part != 1) {
    float hill = cover((p.y - edge.w) / lean.w, s.pixels);
    float3 front = mix(s.frontTop.rgb, s.frontLow.rgb, saturate((p.y - s.base + s.barLook.w) / s.barLook.w));
    c = mix(c, front, hill);
    a = a + hill * (1.0 - a);

    float left = s.bars.x + floor((p.x - s.bars.x) / 4.0) * 4.0;
    if (s.barLook.x > 0.02 && left >= s.bars.x && left <= s.bars.y) {
      float place = clamp(left / 2.0, 0.0, float(s.count - 1));
      int n = min(int(place), max(s.count - 2, 0));
      float top = mix(edges[n].w, edges[n + 1].w, place - float(n)), tall = (s.base - s.barLook.z - top) * s.barLook.y;
      float isLit = s.lit.w > 0 && left >= s.lit.x && left <= s.lit.y ? s.lit.z : 0;
      float dimmed = s.lit.w > 0 && isLit == 0 ? 1.0 - s.lit.z * 0.55 : 1.0;
      bool isWarm = left <= s.bars.z && left >= s.bars.w;
      float3 paint = mix(isWarm ? float3(0.941, 0.573, 0.361) : float3(1.0, 0.98, 0.941), float3(1.0, 0.965, 0.91), isLit);
      float start = ((isWarm ? 0.92 : 0.34) * dimmed + isLit * 0.6) * s.barLook.x, end = isLit * 0.25 * s.barLook.x;
      float wide = 0.5 + isLit * 0.35;
      float along = cover(wide - abs(p.x - left - 0.5), s.pixels) * cover(p.y - top - 4.0, s.pixels) * cover(top + tall - p.y, s.pixels);
      float k = saturate(mix(start, end, saturate((p.y - top) / max(tall, 1.0)))) * along;
      c = mix(c, paint, k);
      a = a + k * (1.0 - a);
    }

    float line = cover(0.6 - abs(p.y - edge.w) / lean.w, s.pixels) * mix(0.95, 0.12, saturate(abs(p.x - s.sun.x) / 170.0));
    c = mix(c, s.warm.rgb, line);
    a = a + line * (1.0 - a);
    float away = distance(p, s.dot.xy);
    float ring = cover(4.8 - away, s.pixels) * s.dot.z, heart = cover(2.9 - away, s.pixels) * s.dot.z;
    c = mix(mix(c, float3(1.0), ring), float3(0.898, 0.463, 0.247), heart);
    a = a + ring * (1.0 - a);
  }

  if (s.part == 1) return float4(c, 1);
  float speck = noise.sample(soft, p / 160.0).r, veil = 9.0 / 255.0;
  return float4(c * (1.0 - veil) + speck * veil, a + veil * (1.0 - a));
}
"""
