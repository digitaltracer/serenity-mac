/// Compiled when the first movement shows, so the same file works in Xcode and SwiftPM builds.
let movementShaders = """
#include <metal_stdlib>
using namespace metal;

struct Frame {
  float4x4 camera, light;
  float4 eye, key, rimA, rimB;
  float4 middle, edge;      // backdrop
  float4 ghost, ghostTint;  // fill, rim strength, power, _ ; colour
  float4 look;              // light theme, exposure, dusk, _
};
struct Model { float4x4 place, turn; float4 color, surface; };  // surface: metal, rough, alpha, glow
struct Skin { float4 base, tint, mark, amount; };                // amount: heat, glow, mark, _

// MARK: light

static float softbox(float3 d, float3 c, float3 u, float3 v, float2 size, float soft) {
  float reach = length(c), t = dot(d, c / reach);
  if (t < 0.03) return 0;
  float3 p = d * (reach / t);
  float2 q = abs(float2(dot(p, u), dot(p, v))) / size;
  float2 s = 1 - smoothstep(float2(1 - soft), float2(1 + soft * 1.8), q);
  return s.x * s.y;
}

// A dark studio: one box above, a tall strip on each side.
static float3 studio(float3 d, float rough) {
  float soft = 0.08 + 2.6 * rough * rough + 0.5 * rough, dim = 1 / (1 + 5.5 * rough * rough);
  float a = 5.0 * softbox(d, float3(0, 7, 0), float3(1, 0, 0), float3(0, 0, 1), float2(2.5), soft);
  float b = 3.5 * softbox(d, float3(-7, 1, 2), normalize(float3(2, 0, 7)), float3(0, 1, 0), float2(1.2, 3.5), soft);
  float c = 6.0 * softbox(d, float3(7, 1, -3), normalize(float3(3, 0, 7)), float3(0, 1, 0), float2(0.8, 3.5), soft);
  return (a + b + c) * dim * float3(1, 1, 1.03) + 0.05 + 0.03 * rough;
}

static float3 brdf(float3 n, float3 v, float3 l, float3 light, float3 albedo, float metal, float rough) {
  float nl = saturate(dot(n, l));
  if (nl <= 0) return 0;
  float3 h = normalize(l + v), f0 = mix(float3(0.04), albedo, metal);
  float nh = saturate(dot(n, h)), nv = max(dot(n, v), 1e-3), vh = saturate(dot(v, h));
  float a = rough * rough, a2 = a * a, q = nh * nh * (a2 - 1) + 1, d = a2 / (M_PI_F * q * q);
  float g = 0.5 / max(nl * sqrt(nv * nv * (1 - a2) + a2) + nv * sqrt(nl * nl * (1 - a2) + a2), 1e-5);
  float3 f = f0 + (1 - f0) * pow(1 - vh, 5);
  return light * nl * (albedo * (1 - metal) / M_PI_F * (1 - f) + d * g * f);
}

static float3 lit(constant Frame &frame, float3 p, float3 n, float3 albedo, float metal, float rough, float shade) {
  float3 v = normalize(frame.eye.xyz - p);
  if (dot(n, v) < 0) n = -n;
  float3 c = brdf(n, v, frame.key.xyz, float3(1.0, 0.91, 0.82) * 2.6 * shade, albedo, metal, rough);
  c += brdf(n, v, frame.rimA.xyz, mix(float3(0.65, 0.75, 0.94), float3(0.77, 0.75, 0.72), frame.look.z) * 3.4, albedo, metal, rough);
  c += brdf(n, v, frame.rimB.xyz, float3(1.5), albedo, metal, rough);
  float up = n.y * 0.5 + 0.5, fill = mix(0.35, 1.5, frame.look.x);
  c += albedo * (1 - metal) / M_PI_F * fill * mix(float3(0.01), mix(float3(0.74, 0.8, 1.0), float3(0.8), frame.look.z), up);
  c += albedo * (1 - metal) * 0.7 * (0.09 + 0.3 * max(0.0, n.y) + 0.12 * abs(n.x));
  float3 f0 = mix(float3(0.04), albedo, metal), f = f0 + (max(float3(1 - rough), f0) - f0) * pow(1 - saturate(dot(n, v)), 5);
  // Rough surfaces hide part of the studio behind their own grain.
  return c + studio(reflect(-v, n), rough) * f * mix(0.85, 0.5, rough);
}

static float shadowed(depth2d<float> map, float4 p) {
  constexpr sampler s(coord::normalized, filter::linear, address::clamp_to_edge, compare_func::less_equal);
  float2 uv = p.xy * float2(0.5, -0.5) + 0.5;
  if (any(uv < 0) || any(uv > 1) || p.z > 1) return 1;
  float sum = 0;
  for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) sum += map.sample_compare(s, uv + float2(x, y) * 1.6 / 1024, p.z - 0.0016);
  return sum / 9;
}

// Khronos neutral tone mapping: keeps hues, so red stays red when bright.
static float4 finish(constant Frame &frame, float3 c, float alpha) {
  c *= frame.look.y;
  float x = min(c.r, min(c.g, c.b)), offset = x < 0.08 ? x - 6.25 * x * x : 0.04;
  c -= offset;
  float peak = max(c.r, max(c.g, c.b)), start = 0.76;
  if (peak >= start) {
    float d = 1 - start, top = 1 - d * d / (peak + d - start);
    c = mix(c * (top / peak), float3(top), 1 - 1 / (0.15 * (peak - top) + 1));
  }
  c = saturate(c);
  return float4(select(1.055 * pow(c, 1 / 2.4) - 0.055, c * 12.92, c <= 0.0031308), alpha);
}

// MARK: backdrop and floor

struct Screen { float4 position [[position]]; float2 at; };
vertex Screen backdropVertex(uint i [[vertex_id]]) {
  float2 p = float2((i << 1) & 2, i & 2);
  return { float4(p * 2 - 1, 1, 1), float2(p.x, 1 - p.y) };
}
fragment float4 backdropFragment(Screen in [[stage_in]], constant Frame &frame [[buffer(0)]]) {
  float d = length((in.at - float2(0.5, 0.38)) / float2(0.75, 0.62));
  return float4(mix(frame.middle.rgb, frame.edge.rgb, smoothstep(0.0, 1.0, d)), 1);
}

struct Ground { float4 position [[position]]; float3 world; float4 light; };
vertex Ground floorVertex(uint i [[vertex_id]], constant Frame &frame [[buffer(0)]], constant float &size [[buffer(1)]]) {
  float2 p = float2(i & 1, i >> 1) * 2 - 1;
  float3 w = float3(p.x * size, -0.002, p.y * size);
  return { frame.camera * float4(w, 1), w, frame.light * float4(w, 1) };
}
fragment float4 floorFragment(Ground in [[stage_in]], constant Frame &frame [[buffer(0)]], constant float &size [[buffer(1)]], depth2d<float> map [[texture(0)]]) {
  float d = length(in.world.xz) / size, shade = shadowed(map, in.light);
  float pool = d < 0.55 ? mix(0.95, 0.4, saturate((d - 0.08) / 0.47)) : mix(0.4, 0.0, saturate((d - 0.55) / 0.45));
  if (frame.look.x > 0.5) return float4(float3(0.08, 0.1, 0.16), pool * (1 - shade) * 0.34);
  float3 c = lit(frame, in.world, float3(0, 1, 0), float3(0.0176, 0.0194, 0.0232), 0, 0.8, shade);
  return finish(frame, c, pool);
}

// MARK: body

struct BodyOut { float4 position [[position]]; float3 world, normal; float2 uv; float heat, mark; float4 light; };
vertex BodyOut bodyVertex(uint i [[vertex_id]], constant Frame &frame [[buffer(0)]], device const float3 *points [[buffer(1)]], device const float3 *normals [[buffer(2)]],
                          device const ushort *weld [[buffer(3)]], device const ushort2 *uv [[buffer(4)]], device const float *heat [[buffer(5)]], device const float *mark [[buffer(6)]]) {
  uint k = weld[i];
  float3 p = points[k], n = normals[k];
  return { frame.camera * float4(p, 1), p, n, float2(uv[i]) / 65535, heat[k], mark[k], frame.light * float4(p + n * 0.012, 1) };
}
fragment float4 bodyFragment(BodyOut in [[stage_in]], constant Frame &frame [[buffer(0)]], constant Skin &skin [[buffer(1)]], texture2d<float> map [[texture(1)]], depth2d<float> shadow [[texture(0)]]) {
  constexpr sampler s(filter::linear, mip_filter::linear, max_anisotropy(4));
  float detail = map.sample(s, in.uv).r;
  float hot = saturate(pow(max(in.heat, 0.0), 1.15) * 1.05), mark = smoothstep(0.05, 0.8, in.mark) * skin.amount.z;
  float3 albedo = mix(skin.base.rgb * detail, skin.tint.rgb * (0.55 + 0.45 * detail), hot * skin.amount.x);
  albedo = mix(albedo, skin.mark.rgb, mark);
  float3 c = lit(frame, in.world, normalize(in.normal), albedo, 0.1, 0.6, shadowed(shadow, in.light));
  return finish(frame, c + skin.tint.rgb * hot * skin.amount.y * 0.55 + skin.mark.rgb * mark * 0.3, 1);
}

// The mistake: one faint shape, front surface only, always behind the real body.
fragment float4 ghostFragment(BodyOut in [[stage_in]], constant Frame &frame [[buffer(0)]]) {
  float f = 1 - abs(dot(normalize(in.normal), normalize(frame.eye.xyz - in.world)));
  return float4(frame.ghostTint.rgb, in.heat * (frame.ghost.x + pow(f, frame.ghost.z) * frame.ghost.y));
}

// MARK: gear

struct GearIn { packed_float3 position, normal; };
struct GearOut { float4 position [[position]]; float3 world, normal; float4 light; };
vertex GearOut gearVertex(uint i [[vertex_id]], constant Frame &frame [[buffer(0)]], device const GearIn *in [[buffer(1)]], constant Model &model [[buffer(2)]]) {
  float4 w = model.place * float4(float3(in[i].position), 1);
  float3 n = normalize((model.turn * float4(float3(in[i].normal), 0)).xyz);
  return { frame.camera * w, w.xyz, n, frame.light * float4(w.xyz + n * 0.012, 1) };
}
fragment float4 gearFragment(GearOut in [[stage_in]], constant Frame &frame [[buffer(0)]], constant Model &model [[buffer(2)]], depth2d<float> shadow [[texture(0)]]) {
  float3 paint = model.color.rgb;
  // In the landscape only warm paint keeps its colour.
  if (frame.look.z > 0.5) paint = mix(float3(dot(paint, float3(0.3, 0.59, 0.11))), paint, paint.r >= max(paint.g, paint.b) ? 0.86 : 0.08);
  float3 c = lit(frame, in.world, normalize(in.normal), paint, model.surface.x, model.surface.y, shadowed(shadow, in.light));
  return finish(frame, c + paint * model.surface.w, model.surface.z);
}

// MARK: shadow, and lines on top

vertex float4 bodyShadow(uint i [[vertex_id]], constant Frame &frame [[buffer(0)]], device const float3 *points [[buffer(1)]], device const ushort *weld [[buffer(3)]]) {
  return frame.light * float4(points[weld[i]], 1);
}
vertex float4 gearShadow(uint i [[vertex_id]], constant Frame &frame [[buffer(0)]], device const GearIn *in [[buffer(1)]], constant Model &model [[buffer(2)]]) {
  return frame.light * model.place * float4(float3(in[i].position), 1);
}
struct Flat { float4 position [[position]]; float4 color; };
vertex Flat flatVertex(uint i [[vertex_id]], device const float2 *points [[buffer(1)]], constant float4 &color [[buffer(2)]]) { return { float4(points[i], 0, 1), color }; }
fragment float4 flatFragment(Flat in [[stage_in]]) { return in.color; }
"""
