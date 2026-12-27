#include <metal_stdlib>
using namespace metal;

vertex float4 signVertex(uint vertexID [[vertex_id]]) {
    return float4(vertexID == 1 ? 3.0 : -1.0, vertexID == 2 ? 3.0 : -1.0, 0, 1);
}

namespace LightSign {
struct Frame {
    float4 screen;      // drawable pixels, then viewport in letter heights
    float4 ink;         // width, height, texture density, display density
    float4 marquee;     // offset, then period along each scrolling axis
    float4 appearance;  // material, time, hue
};

struct Ink {
    texture2d<half> texture;
    float2 size;
    float density;
    float pixel;

    // Coarser mip levels diffuse the ink for luminous edges, with no blur
    // pass in the animation loop. The sampler sees black outside the sign.
    float4 read(float2 p, float spread = 0) const {
        constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_zero);
        float lod = log2(max(1.0, max(spread, pixel) * density));
        return float4(texture.sample(s, p / size + 0.5, level(lod)));
    }
    float alpha(float2 p, float spread = 0) const { return read(p, spread).a; }
};

float3 wheel(float hue) {
    float3 phase = fract(hue + float3(0, 2.0/3, 1.0/3));
    return 0.06 + 0.94 * saturate(abs(phase * 6 - 3) - 1);
}

float hash(float2 p) {
    float3 q = fract(p.xyx * float3(0.1031, 0.1137, 0.1379));
    q += dot(q, q.yzx + 19.19);
    return fract((q.x + q.y) * q.z);
}

float noise(float2 p) {
    float2 i = floor(p), f = smoothstep(0.0, 1.0, fract(p));
    return mix(mix(hash(i), hash(i + float2(1, 0)), f.x),
               mix(hash(i + float2(0, 1)), hash(i + 1), f.x), f.y);
}

// Rising sparks, drifting flakes or hollow air bubbles in staggered columns.
float particles(float2 p, float t, float scale, bool snow, bool bubble = false) {
    p = p * scale;
    p.x += 0.16 * sin(1.1 * p.y + t);
    p.y += hash(float2(floor(p.x), 11)) * (2 + 0.25 * t) + t;
    float2 cell = floor(p);
    float seed = hash(cell);
    float2 offset = 0.2 + 0.6 * float2(seed, hash(cell + 17));
    float2 d = fract(p) - offset;
    float r = length(d);
    if (bubble) return 1 - smoothstep(0.01, 0.034, abs(r - (0.04 + seed * 0.06)));
    float radius = mix(0.022, 0.095, seed * seed);
    if (snow && seed > 0.68 && r < 0.15) {
        float axis = atan2(d.y, d.x) + seed * t * 0.34;
        radius *= 0.55 + 0.9 * pow(abs(cos(axis * 3)), 4.0);
    }
    return (1 - smoothstep(radius * 0.46, radius, r)) + 0.2 * exp(-r * 14);
}

float3 neon(Ink ink, float2 p, float t) {
    float4 face = ink.read(p);
    float3 wide = ink.read(p, 0.15).rgb;
    float3 near = ink.read(p, 0.038).rgb;
    float beam = pow(saturate(cos(2.1 * p.x - 3 * t + 0.7 * p.y)), 14.0);
    float energy = 0.84 + 0.09 * sin(t * 2.3) + 0.28 * beam;
    return (wide * 0.59 + near * 0.51) * energy * (1 - 0.85 * face.a)
         + face.rgb * 0.84 + (0.24 + 0.33 * beam) * face.a;
}

float3 led(Ink ink, float2 p, float t) {
    float pitch = max(0.034, 2.8 * ink.pixel);
    float2 dotCenter = round(p / pitch) * pitch;
    float4 lamp = ink.read(dotCenter, pitch * 0.75);
    float2 d = (p - dotCenter) / pitch;
    float r = length(d);
    float rim = min(0.18, ink.pixel / pitch);
    float disc = 1 - smoothstep(0.37 - rim, 0.37 + rim, r);
    float highlight = 1 - smoothstep(0.025, 0.24, length(d + 0.1));
    float band = 0.83 + 0.17 * cos(dotCenter.y * 10 + t * 3);
    float3 lampLight = 1.36 * lamp.rgb + 0.52 * highlight * lamp.a;
    return disc * (0.029 + lampLight * band) + lamp.rgb * 0.19 * exp(-r * 2)
         + ink.read(p, 0.11).rgb * 0.12;
}

float3 fire(Ink ink, float2 p, float t, float y) {
    float2 q = p * float2(8, 4) + float2(0, t * 2.2);
    float turbulence = 0.56 * noise(q) + 0.30 * noise(q * 2.1 + t) + 0.14 * noise(q * 4.3);
    float2 lift = float2((noise(q + 8) - 0.5) * 0.12, 0.024 + 0.31 * turbulence * turbulence);
    float body = ink.alpha(p);
    float heat = ink.alpha(p + 0.35 * lift, 0.038) * 0.62
               + ink.alpha(p + lift, 0.066) * 0.42
               + ink.alpha(p + 1.6 * lift, 0.12) * 0.16;
    float flame = smoothstep(0.18, 0.94, heat + turbulence * 0.29) * min(1.0, 3 * heat);
    float3 plume = float3(1.8 * flame, 0.85 * flame * flame, 0.04 * flame);
    float core = saturate(y * 0.86 + turbulence * 0.83 - 0.18);
    float3 metal = float3(1.0, 0.29 + 0.71 * core, 0.02 + 0.66 * pow(core, 3.0));
    float glow = ink.alpha(p, 0.18) * 0.53;
    float sparks = particles(p, t * 1.6, 5, false) * smoothstep(0.05, 0.3, heat + glow);
    return mix(plume + float3(1, 0.23, 0.025) * glow, metal, body)
         + float3(1, 0.54, 0.12) * sparks;
}

float3 snow(Ink ink, float2 p, float t, float y, float2 sky) {
    float body = ink.alpha(p);
    float frost = ink.alpha(p + float2(0, 0.045 + 0.015 * noise(p * 30)), 0.024);
    float rim = frost * (1 - ink.alpha(p - float2(0, 0.034), 0.013));
    float facets = noise(p * float2(27, 5)) * 0.26;
    float3 glacier = mix(float3(0.71, 0.98, 1), float3(0.13, 0.46, 1), saturate(y - facets));
    float flake = particles(sky, -t * 0.8, 3.4, true) + 0.48 * particles(sky + 12, -t * 0.5, 6, true);
    float glint = pow(saturate(cos(9 * p.x + 14 * p.y - t * 3)), 28.0);
    return glacier * body + float3(0.20, 0.55, 1) * ink.alpha(p, 0.13) * 0.44
         + rim * 0.93 + body * glint * 0.41 + float3(0.78, 0.92, 1) * flake;
}

float3 water(Ink ink, float2 p, float t, float y) {
    float wave = 0.47 + 0.069 * sin(p.x * 5.3 + 2.9 * t) + 0.039 * sin(p.x * 11.4 - 1.8 * t);
    float depth = y - wave;
    float submerged = smoothstep(-0.018, 0.018, depth);
    float2 refraction = float2(sin(p.y * 28 + t * 4), cos(p.x * 9.1 - t * 2)) * 0.009;
    float body = ink.alpha(p + refraction * submerged);
    float lace = sin(18 * p.x + 7 * p.y - t * 3) + sin(32 * p.y - 8 * p.x + t * 2);
    float caustic = exp(-6.5 * abs(lace));
    float bubbles = particles(p, t, 5.0, false, true);
    float3 liquid = mix(float3(0.02, 0.97, 1), float3(0.02, 0.24, 0.99), saturate(depth * 1.8));
    liquid += (0.33 * caustic + bubbles * 0.6) * float3(0.7, 1, 1);
    float3 glass = mix(float3(0.72, 0.98, 1), float3(0.13, 0.58, 0.94), y);
    float foam = exp(-abs(depth) * 64);
    return (mix(glass, liquid, submerged) + foam) * body
         + float3(0.01, 0.32, 0.48) * ink.alpha(p, 0.11);
}

float3 rainbow(Ink ink, float2 p, float t, float hue) {
    float phase = hue + 0.217 * p.x + 0.11 * p.y - 0.19 * t;
    float3 tint = wheel(phase);
    float shine = pow(saturate(sin(19 * phase + 4.3 * t)), 16.0);
    return (tint + 0.38 * shine) * ink.alpha(p) + tint * 0.49 * ink.alpha(p, 0.13);
}

// Orthographic ray intersection with a solid extrusion of the shaped ink.
// Invert Ry(yaw) * Rx(pitch) at each local z. The first opaque sample
// along the ray is either the cap or the wall of a letter or brushstroke.
float3 solid(Ink ink, float2 p, float t, bool orbit, float hue) {
    float pitch = (orbit ? 0.31 : 0.23) * cos(1.27 * t + 0.36);
    float yaw = (orbit ? 0.67 : 0.38) * sin(1.05 * t + 0.62) * min(1.0, 7.0 / ink.size.x);
    pitch *= min(1.0, 1.0 / ink.size.y);
    float2 cs = cos(float2(yaw, pitch)), sn = sin(float2(yaw, pitch));
    float2 q;
    q.y = p.y / cs.y;
    q.x = (p.x - sn.x * sn.y * q.y) / cs.x;
    float2 slope = float2(-sn.x / (cs.x * cs.y), sn.y / cs.y);
    float thickness = orbit ? 0.19 : 0.15;
    float2 front = q + slope * (0.5 * thickness);
    float4 cap = ink.read(front);
    float4 hit = cap;
    float2 surface = front;
    float reach = 0;
    float4 aura = ink.read(q, 0.17);
    if (cap.a < 0.98 && aura.a > 0.001) {
        for (int i = 1; i <= 28; ++i) {
            float z = float(i) / 28.0;
            float2 point = front - slope * (thickness * z);
            float4 sample = ink.read(point);
            if (sample.a > hit.a) { hit = sample; surface = point; reach = z; }
            if (hit.a > 0.98) break;
        }
    }
    float2 dx = float2(0.009, 0), dy = dx.yx;
    float2 normal = float2(ink.alpha(surface - dx, 0.016) - ink.alpha(surface + dx, 0.016),
                           ink.alpha(surface - dy, 0.016) - ink.alpha(surface + dy, 0.016));
    float edge = saturate(length(normal));
    float spec = saturate(dot(normal, float2(-0.6, -0.8)) / max(0.001, edge));
    float y = fract((front.y + 0.5 * ink.size.y + 0.1) / 1.22);
    float sweep = pow(saturate(cos(3 * front.x + 1.7 * front.y - 3.9 * t)), 31.0);
    float3 tint = hit.rgb / max(0.01, hit.a);
    float3 walls = (0.12 + 0.43 * (1 - reach) + 0.36 * spec) * tint + 0.12 * spec;
    float3 face;
    if (orbit) {
        float3 violet = wheel(hue + 0.23);
        face = mix(tint + 0.15, violet, smoothstep(0.12, 0.89, y)) + 0.54 * sweep;
    } else {
        float horizon = y + 0.11 * pitch + 0.034 * sin(2.7 * front.x + t);
        float3 sky = mix(float3(0.14, 0.24, 0.52), float3(1), smoothstep(0.08, 0.45, horizon));
        float3 ground = mix(float3(0.04, 0.06, 0.17), float3(0.89, 0.94, 1), smoothstep(0.50, 0.92, horizon));
        face = mix(sky, ground, smoothstep(0.47, 0.51, horizon)) + 0.78 * sweep + 0.17 * tint;
    }
    face = mix(face, float3(0.13, 0.18, 0.27) + 0.28 * tint + 1.2 * spec, edge);
    float3 light = mix(walls, face, cap.a) * hit.a + aura.rgb * 0.24;
    if (orbit) {
        // Tilt a luminous orbital path around the solid. The far semicircle
        // disappears behind the extrusion, the near one passes in front.
        float2 radius = float2(ink.size.x * 0.5 + 0.17, 0.43 + 0.15 * cos(t));
        float2 plane = float2(p.x, p.y - 0.18 * sin(t * 0.92) * p.x / radius.x);
        float ring = abs(length(plane / radius) - 1) * radius.y;
        float phase = 1.9 * t;
        float star = length(plane - radius * float2(cos(phase), sin(phase)));
        float visibility = plane.y < 0 ? 1 - hit.a : 1;
        float3 trail = wheel(hue + 0.17) * (0.6 * exp(-ring * 85) + 0.12 * exp(-ring * 14));
        light += visibility * (trail + float3(1.8, 1.85, 2) * exp(-star * 28));
    }
    return light;
}
} // namespace LightSign

fragment half4 signFragment(float4 position [[position]], constant LightSign::Frame &frame [[buffer(0)]],
                            texture2d<half> texture [[texture(0)]]) {
    using namespace LightSign;
    float2 screen = (position.xy / frame.screen.xy - 0.5) * frame.screen.zw;
    float2 p = screen + frame.marquee.xy;
    float2 period = frame.marquee.zw;
    p -= round(p / max(period, 0.001)) * period;
    Ink ink = {texture, frame.ink.xy, frame.ink.z, 1 / frame.ink.w};
    int effect = int(frame.appearance.x);
    float t = frame.appearance.y;
    float hue = frame.appearance.z;
    if (effect == 2) p.y -= 0.12; // Leave room for the flame tips.
    float2 sky = screen * (4.4 / max(frame.screen.z, frame.screen.w));
    // Repeating vertical coordinates keep the waterline and flame palette
    // coherent on each wrapped text line.
    float y = saturate(fract((p.y + 0.5 * ink.size.y + 0.1) / 1.22) * 1.22 - 0.1);
    if (effect != 3 && any(abs(p) > ink.size * 0.5 + 0.42)) return half4(0, 0, 0, 1);
    float3 color;
    switch (effect) {
        case 0: color = neon(ink, p, t); break;
        case 1: color = led(ink, p, t); break;
        case 2: color = fire(ink, p, t, y); break;
        case 3: color = snow(ink, p, t, y, sky); break;
        case 4: color = water(ink, p, t, y); break;
        case 5: color = rainbow(ink, p, t, hue); break;
        default: color = solid(ink, p, t, effect == 7, hue); break;
    }
    return half4(half3(saturate(color)), 1);
}
