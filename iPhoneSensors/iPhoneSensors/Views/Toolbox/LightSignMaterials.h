// Included inside namespace LightSign in LightSignEffects.metal.
// Keep the silhouette at full resolution. Use a softer copy only for light
// and shadow so small counters, combining marks and fine pen lines survive.
float2 bevelSlope(Ink ink, float2 p, float radius) {
    float2 x = float2(radius, 0), y = x.yx;
    return float2(ink.alpha(p - x, radius) - ink.alpha(p + x, radius),
                  ink.alpha(p - y, radius) - ink.alpha(p + y, radius));
}

// A second, rotated stencil softens the corners of broad, round bevels.
float2 domeSlope(Ink ink, float2 p) {
    float radius = 0.069;
    float2 a = float2(radius, radius) * 0.7071, b = float2(-a.x, a.y);
    float u = ink.alpha(p - a, radius) - ink.alpha(p + a, radius);
    float v = ink.alpha(p - b, radius) - ink.alpha(p + b, radius);
    float2 broad = bevelSlope(ink, p, radius) + 0.7071 * float2(u - v, u + v);
    return 0.33 * broad + 0.34 * bevelSlope(ink, p, 0.023);
}

float3 glassSky(float2 q, float t, float blur) {
    q.y += 0.41 * sin(2.6 * q.x + 0.49 * t) + 0.24 * cos(3.1 * q.x - 0.38 * t);
    q.x += 0.46 * cos(3.2 * q.y + 0.29 * t);
    float ribbon = sin(q.y * 2.7 + q.x + 0.32 * t);
    float3 indigo = mix(float3(0.075, 0.06, 0.32), float3(0.34, 0.09, 0.73),
                        smoothstep(-1.0, 1.0, ribbon));
    float3 silk = mix(float3(0.0, 0.75, 0.89), float3(0.98, 0.19, 0.48),
                      smoothstep(-0.9, 0.9, sin(q.x * 1.7 - t * 0.42)));
    float width = 0.40 + blur;
    float band = smoothstep(0.08 - width, 0.08 + width, ribbon);
    return mix(indigo, silk, band * (0.74 - 0.24 * ribbon))
         + 0.12 * exp(-abs(ribbon - 0.28) * 3.0) * (1.0 - blur);
}

float3 frostedGlass(Ink ink, float2 p, float2 sky, float t, float3 dye, float alpha) {
    float3 background = glassSky(sky, t, 0);
    float cast = ink.alpha(p - float2(0.012, 0.032), 0.053);
    background *= 1.0 - 0.5 * cast;
    if (alpha <= 0) return background;
    float2 bevel = bevelSlope(ink, p, 0.017);
    float2 rim = bevelSlope(ink, p, 0.0045);
    float shine = dot(bevel, float2(-0.54, -0.84));
    float3 transmitted = glassSky(sky - 0.24 * bevel, t, 0.78);
    float3 face = mix(transmitted, float3(0.94, 0.97, 1.0), 0.50) + dye * 0.10;
    float frost = noise(p / ink.pixel) - 0.5;
    face += 0.046 * frost - 0.27 * saturate(-shine);
    face += 0.37 * saturate(shine) + length(rim) * (0.31 + 0.31 * abs(shine));
    return mix(background, face, alpha);
}

// Reflections of a light tent. Fold the horizon around the local contour,
// then ripple it in the face to keep wide stems from turning into flat bars.
float3 liquidMetal(Ink ink, float2 p, float2 sky, float t, float3 dye, float alpha,
                   float hue, float y, bool iridescent) {
    float3 back = iridescent ? float3(0.068, 0.034, 0.14) : float3(0.024, 0.036, 0.066);
    float3 background = back * (1.45 - 0.15 * dot(sky, sky)) + 0.055 * ink.read(p, 0.085).rgb;
    if (alpha <= 0) return background;
    float2 slope = domeSlope(ink, p);
    float edge = length(bevelSlope(ink, p, 0.006));
    float2 swirl = float2(sin(5.3 * p.y + 2.7 * p.x + 1.03 * t),
                          cos(4.1 * p.x - 2.4 * p.y - 0.83 * t));
    float3 n = normalize(float3(1.45 * slope + 0.19 * swirl, 1.0));
    float2 r = 2.0 * n.z * n.xy;
    float h = r.y + 0.21 * r.x + 0.33 * (y - 0.5) + 0.18 * sin(3.4 * r.x + 2.9 * p.x + 0.67 * t);
    float ribbon = exp(-6.0 * abs(r.x + 0.48 * r.y + 0.77));
    float strip = exp(-16.0 * abs(r.x + r.y * 0.24 - 0.66));
    float gleam = exp(-26.0 * abs(h + 0.06)) + 0.72 * exp(-32.0 * abs(h - 0.81));
    float3 metal;
    if (iridescent) {
        float optical = 1.25 * h + r.x + 0.42 * sin(3.5 * p.x + 0.68 * t) + 0.68 * y;
        float3 interference = cos(3.9 * optical + hue * 6.283 + float3(0, 2.09, 4.19));
        float3 film = float3(0.68, 0.60, 0.79) + float3(0.35, 0.32, 0.24) * interference;
        float luster = smoothstep(-0.90, 0.85, sin(4.7 * h - r.x * 0.72 + t * 0.59));
        metal = film * (0.54 + 0.56 * luster) + 0.14 * luster + 0.08 * dye;
        metal += 0.50 * gleam + 0.39 * strip + 0.17 * ribbon;
    } else {
        float3 ceiling = mix(float3(0.16, 0.20, 0.28), float3(0.84, 0.91, 0.97),
                             smoothstep(-1.04, -0.09, h));
        float3 floorLight = mix(float3(0.053, 0.069, 0.108), float3(0.75, 0.83, 0.93),
                                smoothstep(0.09, 0.83, h));
        metal = mix(ceiling, floorLight, smoothstep(-0.055, 0.036, h));
        metal += 0.09 * dye + 0.56 * gleam + 0.54 * strip + 0.25 * ribbon;
        metal *= 1.0 - 0.52 * smoothstep(0.73, 1.23, h);
    }
    metal = mix(metal, float3(0.91, 0.99, 1), saturate(0.74 * edge));
    return mix(background, metal, alpha);
}

// Keep fibres fixed to the sheet when the letters scroll across it.
float paperGrain(float2 sky) {
    float2 q = sky / max(0.003, dfdx(sky.x));
    float pulp = noise(q * float2(0.27, 0.61)) - 0.5;
    return hash(floor(q)) - 0.5 + pulp * 0.65;
}

float3 reliefPrint(Ink ink, float2 p, float2 sky, float t, float3 dye, float alpha,
                   float hue, bool inset) {
    float2 light = normalize(float2(-0.66 + 0.42 * sin(t * 0.54), -0.82));
    float3 stock = inset ? float3(0.97, 0.88, 0.74) : 0.61 + 0.14 * wheel(hue);
    stock *= 0.97 + 0.055 * dot(sky, light);
    float grain = paperGrain(sky);
    float sharp = ink.alpha(p + 0.012 * light, 0.012);
    float face = ink.alpha(p - 0.012 * light, 0.012);
    float diffuse = ink.alpha(p + 0.025 * light, 0.038);
    float edge = face - sharp;
    float3 color;
    if (inset) {
        // The near wall shadows the floor of the impression. Light catches
        // the far wall and the narrow ridge of uncompressed paper beyond it.
        float3 pigment = float3(0.067, 0.073, 0.14) + dye * 0.39;
        pigment *= 0.11 + 0.55 * sharp + 0.34 * diffuse;
        pigment += saturate(-edge) * (0.20 + 0.16 * dye) + 0.072 * grain;
        color = mix(stock + 0.25 * (sharp - face) + 0.079 * grain, pigment, alpha);
    } else {
        float3 raised = 0.84 + 0.14 * dye;
        raised += 0.05 * dot(sky, light) + 0.38 * edge;
        float cast = 0.36 * diffuse + 0.15 * sharp;
        color = mix(stock * (1.0 - cast) + 0.17 * saturate(edge), raised, alpha);
        color += 0.065 * grain;
    }
    return color;
}

float3 paperCut(Ink ink, float2 p, float2 sky, float t, float3 dye, float alpha, float y) {
    float grain = paperGrain(sky);
    float2 delta = float2(0.022 + 0.004 * sin(t * 0.74), 0.024);
    float3 base = mix(float3(0.055, 0.067, 0.25), float3(0.28, 0.125, 0.40),
                      saturate(0.50 - 0.22 * sky.y - 0.13 * sky.x));
    // Three coloured backing sheets. Reduce their coverage on hairlines so
    // that tiny details keep one clean silhouette without detached copies.
    float cast = ink.alpha(p - 4.0 * delta, 0.045);
    base *= 1.0 - 0.73 * cast * smoothstep(0.06, 0.34, cast);
    const float3 sheets[3] = {float3(1.0, 0.78, 0.21), float3(1.0, 0.26, 0.28),
                              float3(0.78, 0.12, 0.45)};
    for (int i = 2; i >= 0; --i) {
        float2 q = p - float(i + 1) * delta;
        float coverage = ink.alpha(q) * smoothstep(0.29, 0.49, ink.alpha(q, 0.038));
        float shade = ink.alpha(q + delta * 0.69, 0.021);
        base = mix(base, sheets[i] * (1.0 - 0.46 * shade), coverage);
    }
    float3 face = mix(0.66 + 0.38 * dye, 0.12 + 0.79 * dye, smoothstep(0.0, 1.0, y));
    float lip = ink.alpha(p + delta * 0.16) - ink.alpha(p - delta * 0.16);
    return mix(base, face + 0.18 * lip, alpha) + 0.040 * grain;
}

// Two rotated dot screens vary independently in coverage. Anti-alias the
// dots with the display pixel size so thin brush lines keep some solid ink.
float printDots(float2 p, float2 axis, float pitch, float radius, float pixel) {
    float2 grid = float2(dot(p, axis), dot(p, float2(-axis.y, axis.x))) / pitch;
    float dist = length(fract(grid) - 0.5);
    float aa = 0.6 * pixel / pitch;
    return 1.0 - smoothstep(radius - aa, radius + aa, dist);
}

float3 risograph(Ink ink, float2 p, float2 sky, float t, float3 dye, float alpha, float hue, float y) {
    float grain = paperGrain(sky);
    float3 paper = float3(1.00, 0.94, 0.80) - 0.009 * dot(sky, sky);
    float pitch = max(0.031, ink.pixel * 3.8);
    float weight = 0.5 + 0.39 * sin(2.1 * p.x + 3.3 * y + 0.58 * t);
    float2 offset = float2(0.042, 0.031) + 0.004 * grain;
    float second = ink.alpha(p - offset);
    second *= smoothstep(0.29, 0.49, ink.alpha(p - offset, 0.041));
    float blue = printDots(p, float2(0.966, 0.259), pitch, 0.26 + 0.27 * weight, ink.pixel);
    float red = printDots(p - offset, float2(0.259, 0.966), pitch, 0.52 - 0.24 * weight, ink.pixel);
    float3 cool = 0.025 + dye * float3(0.60, 0.16, 0.69);
    float3 warm = 0.095 + 0.90 * wheel(hue + 0.46);
    float a = saturate(alpha * (0.41 + 0.54 * blue + 0.14 * grain));
    float b = saturate(second * (0.26 + 0.74 * red - 0.11 * grain));
    float3 color = paper * mix(float3(1), cool, a) * mix(float3(1), warm, b);
    return color + grain * 0.095;
}

float3 plush(Ink ink, float2 p, float2 sky, float t, float3 dye, float alpha, float hue) {
    float3 ground = float3(0.077, 0.041, 0.15) + wheel(hue + 0.18) * 0.10;
    ground *= 1.4 - 0.09 * dot(sky, sky);
    ground *= 1.0 - 0.76 * ink.alpha(p - float2(0.014, 0.034), 0.067);
    if (alpha <= 0) return ground;
    float2 slope = domeSlope(ink, p);
    float falloff = length(slope);
    float2 outwards = slope / max(falloff, 0.001);
    float crease = noise(45.0 * p);
    float3 n = normalize(float3(1.38 * slope, 1.04 - 0.63 * falloff));
    float3 key = normalize(float3(-0.52 + 0.35 * sin(0.61 * t), -0.68, 0.63));
    float light = saturate(0.54 + 0.46 * dot(n, key));
    float highlight = pow(saturate(dot(n, normalize(key + float3(0, 0, 1)))), 16.0);
    float3 base = 0.20 + 0.79 * dye;
    float3 fabric = mix(base * float3(0.36, 0.24, 0.46), base, light);
    fabric += 0.29 * highlight + 0.16 * pow(saturate(1.0 - n.z), 2.0);
    // Measure the inside of the hem along the local normal. A dashed
    // thread follows it on both vertical and horizontal runs of fabric.
    float hem = ink.alpha(p + 0.012 * outwards, 0.005)
              - ink.alpha(p + 0.019 * outwards, 0.005);
    float2 weave = cos(p * 140.0);
    float stitch = mix(weave.y, weave.x, smoothstep(0.3, 0.9, abs(outwards.y)));
    float detail = 1.0 - smoothstep(0.007, 0.018, ink.pixel);
    fabric += hem * detail * (0.50 * smoothstep(-0.6, 0.1, stitch) - 0.20);
    fabric += 0.074 * (noise(p / ink.pixel) - 0.5) + (crease - 0.5) * 0.23 * falloff;
    return mix(ground, fabric, alpha);
}

float3 goldFoil(Ink ink, float2 p, float2 sky, float t, float alpha) {
    float3 velvet = mix(float3(0.13, 0.043, 0.064), float3(0.022, 0.008, 0.029),
                        saturate(0.39 + 0.13 * dot(sky, sky) + 0.15 * sky.y));
    velvet += 0.011 * paperGrain(sky);
    velvet *= 1.0 - 0.80 * ink.alpha(p - float2(0.008, 0.016), 0.029);
    if (alpha <= 0) return velvet;
    float2 bevel = bevelSlope(ink, p, 0.014);
    float relief = dot(bevel, float2(-0.57, -0.82));
    float2 q = float2(p.x + 0.58 * p.y, p.y - 0.58 * p.x);
    float mottling = noise(q * 18.0) + 0.40 * noise(q * 57.0) - 0.70;
    float brush = noise(q * float2(12.0, min(410.0, 0.80 / ink.pixel))) - 0.5;
    float shift = q.x * 4.9 + 0.95 * t + 0.71 * sin(4.7 * q.y + t * 0.49);
    float ray = 0.49 + 0.27 * cos(shift) + 0.16 * cos(shift * 2.7 + 0.64 * q.x);
    ray += 0.19 * mottling + 0.18 * brush + 0.34 * relief;
    float3 leaf = mix(float3(0.38, 0.16, 0.04), float3(1, 0.71, 0.21),
                      smoothstep(-0.14, 0.57, ray));
    leaf = mix(leaf, float3(1, 1, 0.88), smoothstep(0.53, 0.95, ray));
    float glint = pow(saturate(cos(1.8 * shift + 0.56 * q.y)), 22.0);
    leaf += glint * 0.32 + 0.35 * saturate(relief);
    return mix(velvet, leaf, alpha);
}

float3 materialStyle(int effect, Ink ink, float2 p, float2 sky, float t, float hue, float y) {
    float4 face = ink.read(p);
    float3 dye = face.rgb / max(face.a, 0.001);
    switch (effect) {
        case 8: return frostedGlass(ink, p, sky, t, dye, face.a);
        case 9:
        case 10: return liquidMetal(ink, p, sky, t, dye, face.a, hue, y, effect == 10);
        case 13:
        case 14: return reliefPrint(ink, p, sky, t, dye, face.a, hue, effect == 14);
        case 16: return paperCut(ink, p, sky, t, dye, face.a, y);
        case 17: return risograph(ink, p, sky, t, dye, face.a, hue, y);
        case 18: return plush(ink, p, sky, t, dye, face.a, hue);
        case 19: return goldFoil(ink, p, sky, t, face.a);
        default: return face.rgb;
    }
}
