#include <metal_stdlib>
using namespace metal;

struct Vertex { float4 position, normal, coordinates; };
struct Scene { float4x4 camera, light; float4 eye, sun, settings; };
struct Material { float4 color, parameters, optics; };
struct Surface {
    float4 position [[position]];
    float3 world, normal;
    float4 coordinates;
    float3 light;
};

vertex float4 shadowVertex(uint id [[vertex_id]], const device Vertex *vertices [[buffer(0)]],
                           constant Scene &scene [[buffer(1)]]) {
    return scene.light * vertices[id].position;
}

vertex Surface bookVertex(uint id [[vertex_id]], const device Vertex *vertices [[buffer(0)]],
                          constant Scene &scene [[buffer(1)]]) {
    const device Vertex &v = vertices[id];
    return {scene.camera * v.position, v.position.xyz, v.normal.xyz, v.coordinates,
            (scene.light * v.position).xyz};
}

// Use a stable disk in light space so stepping, reversing and repeating a pose agree.
constant float2 disk[] = {
    float2(0, 0), float2(-0.39, 0.30), float2(0.24, -0.39), float2(0.45, 0.20),
    float2(-0.25, -0.47), float2(-0.77, -0.12), float2(0.12, 0.78), float2(0.66, -0.54),
    float2(-0.61, 0.66), float2(-0.18, -0.93), float2(0.88, 0.47), float2(0.44, 0.68),
    float2(-0.99, 0.15), float2(0.91, -0.10), float2(-0.42, -0.77), float2(0.11, -0.65),
    float2(0.31, 0.54), float2(-0.34, 0.87), float2(0.72, 0.06), float2(-0.64, -0.43),
    float2(0.43, -0.81), float2(-0.14, -0.22), float2(0.16, 0.24), float2(-0.65, 0.32),
    float2(0.04, 0.98), float2(0.53, -0.14), float2(-0.21, 0.54), float2(-0.49, 0.02),
    float2(0.65, 0.71), float2(-0.86, -0.41), float2(0.74, -0.29), float2(-0.05, 0.36)
};

float2 visibility(Surface in, float3 n, constant Scene &scene, depth2d<float> shadow) {
    constexpr sampler nearestDepth(coord::normalized, filter::nearest, address::clamp_to_edge);
    constexpr sampler compareDepth(coord::normalized, filter::linear, address::clamp_to_edge,
                                    compare_func::less_equal);
    float2 uv = in.light.xy * float2(0.5, -0.5) + 0.5;
    float facing = saturate(dot(n, scene.sun.xyz));
    float2 dx = dfdx(in.light.xy), dy = dfdy(in.light.xy);
    float2 dz = float2(dfdx(in.light.z), dfdy(in.light.z));
    float det = dx.x * dy.y - dx.y * dy.x;
    float2 slope = abs(det) > 1e-9 ? float2(dy.y * dz.x - dx.y * dz.y, dx.x * dz.y - dy.x * dz.x) / det : float2(0);
    float slopeLimit = mix(0.65, 2.8, scene.settings.z);
    slope = clamp(slope, float2(-slopeLimit), float2(slopeLimit)) * float2(2, -2);
    if (any(uv <= 0.01) || any(uv >= 0.99) || in.light.z <= 0.0 || in.light.z >= 1.0) return float2(1);
    float texel = scene.settings.x;
    float radius = scene.settings.y;
    float bias = mix(0.00057, 0.00020, facing);
    // Include the receiver's depth change across a texel at raking light angles.
    // This suppresses self-shadow stripes on smooth, almost flat coated stock.
    float receiverBias = texel * (abs(slope.x) + abs(slope.y)) * 0.78 + 0.00009;
    float z = in.light.z - mix(bias, max(bias, receiverBias), scene.settings.z);
    float blocker = 0.0, weight = 0.0;
    for (uint i = 0; i < 12; ++i) {
        float2 offset = disk[i] * texel * (3.0 + 0.65 * radius);
        float gap = z + dot(slope, offset) - shadow.sample(nearestDepth, uv + offset);
        float w = smoothstep(0.00010, 0.0014, gap);
        blocker += w * max(0.0, gap);
        weight += w;
    }
    float depthGap = blocker / max(0.7, weight);
    float penumbra = 1.4 + radius * smoothstep(0.0, 0.30, depthGap);
    float lit = 0.0;
    for (uint i = 0; i < 32; ++i) {
        float2 offset = disk[i] * texel * penumbra;
        lit += shadow.sample_compare(compareDepth, uv + offset, z + dot(slope, offset));
    }
    lit *= 0.03125;
    float contact = (1.0 - lit) * (1.0 - smoothstep(0.002, 0.027, depthGap));
    // Keep the fixed-size shadow map boundary outside the lit book and fade at its far margin.
    float fade = smoothstep(0.01, 0.044, 0.5 - max(abs(uv.x - 0.5), abs(uv.y - 0.5)));
    return float2(mix(1.0, lit, fade), 1.0 - contact * fade);
}

float hash(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }

float noise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f *= f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + float2(1, 0)), f.x),
               mix(hash(i + float2(0, 1)), hash(i + 1), f.x), f.y);
}

struct TextureDetail { float gain, roughness, anisotropy, grazes; float2 slope; };

float resolved(float sampleSpan) { return 1.0 - smoothstep(0.20, 0.63, sampleSpan); }
float layer(float distanceFromCenter, float width) { return exp(-pow(distanceFromCenter / width, 2.0)); }

TextureDetail linen(float2 p, float2 footprint, float4 optics) {
    float2 spacing = optics.xy;
    float2 q = p / spacing;
    float2 coverage = float2(resolved(footprint.x / spacing.x), resolved(footprint.y / spacing.y));
    float2 warpJitter = float2(noise(p * float2(4.6, 0.31)), noise(p * float2(0.38, 4.9))) - 0.5;
    float2 pitch = q + warpJitter * 0.31;
    float2 crossYarn = fract(pitch) - 0.5;
    float2 identity = floor(pitch);
    float2 width = float2(0.288, 0.31) + 0.085 * (float2(noise(p * float2(3, 0.70)),
                                                               noise(p * float2(0.66, 3.7))) - 0.5);
    float2 yarn = exp(-pow(crossYarn / width, float2(2.0)));
    // An alternating over-under weave, with strand color carried along each uncut yarn.
    float crossing = cos((pitch.x - 0.5) * 3.14159265) * cos((pitch.y - 0.5) * 3.14159265);
    float above = 0.5 + 0.5 * crossing;
    float2 top = float2(mix(0.31, 0.98, above), mix(0.98, 0.31, above));
    float2 dye = float2(hash(float2(identity.x, 11)), hash(float2(29, identity.y))) - 0.5;
    float2 yarnSignal = (yarn - 0.47) * top * coverage;
    float lengthVariation = (noise(p * float2(0.16, 0.22)) - 0.5) * 0.086;
    float fuzz = (noise(p * float2(18, 22)) - 0.5) * 0.15 * resolved(max(footprint.x, footprint.y) * 22.0);
    float lint = smoothstep(0.73, 0.95, noise(p * float2(10.0, 1.7))) * resolved(footprint.x * 10.0);
    float2 ridgeSlope = -2.0 * crossYarn * yarn / (width * width) * top * coverage;
    TextureDetail m = {1.0, optics.z, 0.72, optics.w, float2(0)};
    m.gain += dot(yarnSignal, 0.53 + dye * 0.17) + lengthVariation + fuzz + lint * 0.032;
    m.roughness = clamp(optics.z - dot(yarnSignal, float2(0.17)) + fuzz * 0.45, 0.48, 0.83);
    m.slope = ridgeSlope * 0.24;
    return m;
}

// A value plus its local gradient avoids estimating normals from the screen-space color texture.
float3 grain(float2 p) {
    float2 i = floor(p), f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f), du = 6.0 * f * (1.0 - f);
    float a = hash(i), b = hash(i + float2(1, 0)), c = hash(i + float2(0, 1)), d = hash(i + 1.0);
    return float3(mix(mix(a, b, u.x), mix(c, d, u.x), u.y),
                  du.x * mix(b - a, d - c, u.y), du.y * mix(c - a, d - b, u.x));
}

TextureDetail paperSurface(int kind, float2 p, float2 footprint, float4 optics) {
    float2 q = p / optics.xy;
    float scale = max(footprint.x / optics.x, footprint.y / optics.y);
    float visible = resolved(scale);
    float3 speck = grain(q);
    TextureDetail m = {1, optics.z, 0, optics.w, float2(0)};
    if (kind == 3) {
        // Loose cellulose follows the wire direction with a second, weaker cross direction.
        float3 fibers = grain(float2(q.x + 0.35 * q.y, q.y * 0.83));
        float3 transverse = grain(float2(p.y * 6.7 - p.x * 1.15, p.x * 2.8));
        float showLong = resolved(max(footprint.x / optics.x, footprint.y * 2.3));
        float showCross = resolved(max(footprint.y * 6.7, footprint.x * 2.8));
        float linenPulp = smoothstep(0.48, 0.91, fibers.x) - 0.32;
        m.gain += linenPulp * 0.17 * showLong + (transverse.x - 0.5) * 0.10 * showCross;
        m.slope = fibers.yz * showLong * float2(0.37, 0.18) + transverse.zy * showCross * 0.15;
        m.roughness += (fibers.x - 0.5) * showLong * 0.12;
        m.anisotropy = 0.10;
    } else if (kind == 4) {
        // Calendered emulsion: soft pearl microrelief and a broad, nearly neutral coating reflection.
        float3 pebbles = grain(p * float2(5.0, 5.8));
        float pebbleVisibility = resolved(max(footprint.x, footprint.y) * 5.8);
        m.gain += (pebbles.x - 0.5) * 0.031 * pebbleVisibility + (speck.x - 0.5) * 0.028 * visible;
        m.slope = pebbles.yz * 0.085 * pebbleVisibility + speck.yz * 0.043 * visible;
        m.roughness += (pebbles.x - 0.5) * pebbleVisibility * 0.12;
    } else if (kind == 5) {
        // Uniform, toothy matte skin over the laminated core. The support appears at the cut edge.
        float3 tooth = grain(p * 4.6);
        float toothVisibility = resolved(max(footprint.x, footprint.y) * 4.6);
        m.gain += (tooth.x - 0.5) * 0.081 * toothVisibility + (speck.x - 0.5) * 0.10 * visible;
        m.slope = tooth.yz * 0.15 * toothVisibility + speck.yz * 0.16 * visible;
        m.roughness += (speck.x - 0.5) * visible * 0.10;
    } else {
        // Dyed, compressed paperboard has granular pores with occasional longer pulp flecks.
        float3 pressed = grain(p * float2(2.4, 4.1));
        float coarse = resolved(max(footprint.x, footprint.y) * 4.1);
        float pit = smoothstep(0.53, 0.92, speck.x);
        m.gain += (pressed.x - 0.5) * coarse * 0.126 - (pit - 0.24) * visible * 0.18;
        m.slope = speck.yz * visible * 0.23 + pressed.yz * coarse * 0.12;
        m.roughness += (pit - 0.25) * visible * 0.14;
    }
    return m;
}

float3 cutTint(float2 p, float2 footprint, float caliper, int stock) {
    if (caliper <= 0.0) return float3(1.0);
    float seen = resolved(footprint.y / caliper);
    float z = fract(p.y / caliper + 0.0002);
    float fibers = noise(p * float2(7.5, 17.0));
    float grainView = resolved(max(footprint.x * 7.5, footprint.y * 17.0));
    float edge = abs(z - 0.5) * 2.0;
    if (stock == 2) {
        float coat = smoothstep(0.48, 0.80, edge) * seen;
        float seam = (layer(z - 0.12, 0.036) + layer(z - 0.88, 0.036)) * seen;
        float3 core = float3(0.84, 0.807, 0.745) + (fibers - 0.5) * 0.12 * grainView;
        return mix(mix(float3(0.93), core, seen), float3(1.05, 1.045, 1.02), coat) - seam * 0.115;
    }
    float parting = smoothstep(0.72, 1.0, edge) * seen;
    if (stock == 1) return float3(1.02, 1.03, 1.045) - parting * 0.16 + (fibers - 0.5) * 0.032 * grainView;
    return float3(1.0, 0.984, 0.947) - parting * 0.11 + (fibers - 0.5) * 0.10 * grainView;
}

float sheenLobe(float3 h, float3 n, float3 t, float3 b, TextureDetail m) {
    float axis = max(0.06, m.roughness * m.roughness);
    float ax = axis * (1.0 - 0.53 * m.anisotropy);
    float ay = axis * (1.0 + 0.70 * m.anisotropy);
    float3 local = float3(dot(t, h) / ax, dot(b, h) / ay, max(0.0, dot(n, h)));
    float d = max(0.04, dot(local, local));
    return 1.0 / (d * d * max(0.08, ax * ay * 3.14159265));
}

fragment float4 bookFragment(Surface in [[stage_in]], constant Scene &scene [[buffer(1)]],
                             constant Material &material [[buffer(2)]], texture2d<float> art [[texture(0)]],
                             depth2d<float> depth [[texture(1)]], sampler artworkSampler [[sampler(0)]]) {
    float3 n = normalize(in.normal);
    float2 p = in.coordinates.xy;
    float2 dx = dfdx(p), dy = dfdy(p);
    float2 footprint = abs(dx) + abs(dy);
    float3 wx = dfdx(in.world), wy = dfdy(in.world);
    float det = dx.x * dy.y - dx.y * dy.x;
    float3 rawT = abs(det) > 1e-9 ? (wx * dy.y - wy * dx.y) / det : float3(1, 0, 0);
    float3 rawB = abs(det) > 1e-9 ? (wy * dx.x - wx * dy.x) / det : float3(0, 0, 1);
    rawT -= n * dot(n, rawT);
    float3 tangentFallback = cross(abs(n.y) > 0.95 ? float3(0, 0, 1) : float3(0, 1, 0), n);
    float3 t = normalize(dot(rawT, rawT) > 1e-10 ? rawT : tangentFallback);
    float3 b = cross(n, t);
    b *= dot(b, rawB) < 0.0 ? -1.0 : 1.0;
    int kind = int(material.parameters.x);
    TextureDetail m = {1.0, material.optics.z, 0.0, material.optics.w, float2(0)};
    if (kind == 1) m = linen(p, footprint, material.optics);
    else if (kind >= 2 && kind <= 5) m = paperSurface(kind, p, footprint, material.optics);
    float3 v = normalize(scene.eye.xyz - in.world);
    float3 l = scene.sun.xyz;
    float3 h = normalize(v + l);
    float2 shadow = visibility(in, n, scene, depth);
    float3 base = material.color.xyz * m.gain;
    float ink = 0.0;
    if (material.parameters.z > 0.5) {
        float4 image = art.sample(artworkSampler, in.coordinates.zw);
        ink = image.a;
        float carrier = (kind == 1 || kind == 2) ? 0.39 : kind == 4 ? 0.015 : 0.095;
        base = mix(base, image.rgb * (1.0 + (m.gain - 1.0) * carrier), ink);
    }
    if (kind == 6) base *= cutTint(p, footprint, material.parameters.y, int(material.parameters.w));
    if (kind == 0) {
        float broad = exp(-dot(in.world.xz / 385.0, in.world.xz / 385.0));
        base *= 0.70 + 0.32 * broad + (noise(p * 0.077) - 0.5) * 0.018;
    }
    float textureRelief = 1.0 - ink * (kind == 4 ? 0.91 : kind >= 3 ? 0.80 : 0.38);
    float3 ns = normalize(n - (t * m.slope.x + b * m.slope.y) * textureRelief);
    float facing = saturate(dot(ns, l));
    float ambient = 0.48 + 0.19 * saturate(0.52 + n.y * 0.48);
    float edgeOcclusion = kind >= 1 && kind <= 6 ? 1.0 - 0.19 * exp(-abs(in.world.x) / 6.0) : 1.0;
    float rake = scene.settings.z;
    ambient *= 1.0 - rake * (kind == 0 ? 0.08 : 0.16);
    float direct = (0.07 + mix(0.35, 0.64, rake) * facing) * shadow.x;
    float exposure = (ambient * mix(0.58, 1.0, shadow.y) + direct) * edgeOcclusion;
    exposure = mix(exposure, mix(0.91, 1.0, min(1.0, exposure)), ink * shadow.x * 0.64);
    if (kind == 0) return float4(base * exposure, 1.0);

    float glancing = pow(1.0 - saturate(dot(v, ns)), 3.3);
    float spec = sheenLobe(h, ns, t, b, m) * (0.15 + glancing * 0.85) * max(0.08, facing);
    spec = spec / (1.0 + 0.9 * spec);
    float warpGrazing = kind == 1 ? pow(saturate(1.0 - abs(dot(h, t))), 6.0) * glancing * 0.21 : 0.0;
    float reflectance = (spec + warpGrazing) * m.grazes * shadow.x;
    float colorProtection = kind == 4 ? 0.58 : 0.26;
    reflectance *= 1.0 - ink * colorProtection;
    return float4(base * exposure + reflectance, 1.0);
}
