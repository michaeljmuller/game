// Real-time renderer. Joined to scene.metal when loaded, so it shares noise, sky and materials.
// No ray tracing is used here.

struct Frame {
    float4x4 viewProj, prevViewProj, invViewProj;       // unjittered, except viewProj which is jittered
    float4x4 plainViewProj;
    float4x4 shadow[4];
    float4 eye;                                         // w = time in seconds
    float4 prev;                                        // w = previous time
    float4 size;                                        // width, height, near plane, frame number
    float4 cascade;                                     // half widths of the shadow areas
    float4 patchBox, farBox, canopyBox;                 // min x, min z, 1/size, texture width
    float4 drift;                                       // how far the wind moved the clouds
};
struct Kind { float4 lodEnd; uint firstSlot, lods; float radius, midY; };
// tilt: which way it leans, and how far. butt: where a falling tree is cut, and how thick it is there. fade: 1 is solid, 0 is gone.
struct Placed { packed_float3 pos; float angle, scale, shade; uint kind, tilt, tilt0, butt; float fade; };
struct CullView { float4 plane[5]; float4 eye; uint count, firstSlot, minLod; float reach; float shadowPass, lodScale; uint fadeSlot; float pad; };
struct DrawArgs { uint indexCount; atomic_uint instanceCount; uint indexStart; int baseVertex; uint baseInstance; };

constexpr sampler linClamp(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(4));
constexpr sampler bilinear(filter::linear, address::clamp_to_edge);
constexpr sampler shadowS(filter::linear, address::clamp_to_edge, compare_func::less_equal);

constant bool FADING [[function_constant(0)]];
constant bool CUT [[function_constant(1)]];          // the mesh includes pictures of twigs, with see-through gaps
constexpr sampler leafS(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(4));
static int twigOf(float aux) { return aux >= 32 ? -1 : int(aux) - 27; }
static float2 twigUV(float3 n) { int c = int(length(n) + 0.5) - 1; return float2(c % 3, 2 - c / 3) * 0.5; }
static bool gap(texture2d_array<float> t, float2 uv, int layer, thread float4 &c) {
    float2 a = dfdx(uv), b = dfdy(uv); float size = 0.5 * log2(max(max(dot(a, a), dot(b, b)), 1e-12) * 1048576.0);
    c = t.sample(leafS, uv, layer); return !(c.a > 0.45 / (1 + 0.13 * clamp(size, 0.0, 6.0)));     // a lower bar keeps far crowns from thinning
}
static uint idOf(uint raw) { return raw & 0xFFFFFu; }
static float fadeOf(uint raw) { float f = float((raw >> 20) & 2047u) / 2047; return raw >> 31 ? -f : f; }
static bool faded(float f, float2 px, constant Frame &F) {
    float n = fract(52.9829189 * fract(dot(px + 5.588 * fmod(F.size.w, 16.0), float2(0.06711056, 0.00583715))));
    return f > 0 ? n >= f : n < -f;
}
// ---------- wind ----------
// Gusts roll across the island, so you can watch one coming through the trees.
static float gust(float2 p, float T) {
    float x = dot(p, float2(0.8, 0.6)) - T * 6.5, y = dot(p, float2(-0.6, 0.8));
    return saturate(0.46 + 0.34 * sin(x * 0.055 + 1.3 * sin(y * 0.031)) + 0.22 * sin(x * 0.131 + y * 0.02 + 2));
}
static float3 sway(float3 root, float h, float T) {         // the whole plant leans; roots stay put
    h = clamp(h, 0.0, 22.0);
    float g = gust(root.xz, T), ph = dot(root.xz, float2(0.31, 0.47));
    float a = (0.0016 * h * h + 0.007 * h) * g;
    return float3(0.8, 0, 0.6) * a * (0.62 + 0.38 * sin(T * 1.25 + ph)) + float3(-0.6, 0, 0.8) * a * 0.32 * sin(T * 0.93 + ph * 1.7);
}
static float tiltOf(uint t) { return float(as_type<short2>(t).y) * (M_PI_F / 32767); }
static float3 lean(float3 v, uint t) {
    if ((t >> 16) == 0) return v;
    float a = float(t & 65535u) * (2 * M_PI_F / 65536), r = tiltOf(t), c = cos(r), s = sin(r); float3 D = float3(cos(a), 0, sin(a)); float along = dot(v, D);
    return v + D * (along * c + v.y * s - along) + float3(0, v.y * c - along * s - v.y, 0);
}
// A falling tree turns about its cut, and has nothing below it.
static float3 stand(float3 l, Placed p, uint t) {
    float cut = 0;
    if (p.butt != 0) { float2 b = float2(as_type<half2>(p.butt)); cut = b.x * p.scale; if (l.y < b.x) { l.y = b.x; l.xz *= min(1.0, b.y / max(length(l.xz), 1e-4)); } }
    float c = cos(p.angle), s = sin(p.angle); l = float3(l.x * c + l.z * s, l.y, -l.x * s + l.z * c) * p.scale; l.y -= cut; l = lean(l, t); l.y += cut; return l;
}
static float calm(uint t) { return (t >> 16) == 0 ? 1.0 : saturate(cos(tiltOf(t))); }      // what lies on the ground does not sway
// ---------- choosing what to draw ----------
kernel void cull(device const Placed *P [[buffer(0)]], device const Kind *K [[buffer(1)]], constant CullView &C [[buffer(2)]],
                 device DrawArgs *args [[buffer(3)]], device uint *ids [[buffer(4)]], uint i [[thread_position_in_grid]]) {
    Placed p = P[i]; Kind k = K[p.kind];
    if (p.scale <= 0) return;
    float r = k.radius * p.scale;
    float3 c = float3(p.pos) + lean(float3(0, k.midY * p.scale, 0), p.tilt);
    for (int j = 0; j < 5; j++) if (dot(C.plane[j], float4(c, 1)) < -r) return;
    float d = length(c - C.eye.xyz);
    if (C.shadowPass > 0) { if (d > C.reach + r) return; }
    // Vary the switching distance per object, so detail never changes in a visible ring.
    float v = d * C.lodScale * (0.88 + 0.24 * fract(p.shade * 17.3)) / max(p.scale, 0.35);
    uint lod = 0;
    while (lod < k.lods && v > k.lodEnd[lod]) lod++;
    lod = max(lod, min(C.minLod, k.lods - 1));
    // The last level of a tree is a flat picture, which casts no shadow, so a real shape casts it instead.
    // Each shadow layer uses one shape at every distance. Otherwise a shadow jumps when its tree changes.
    if (C.shadowPass > 0 && k.lods > 1 && k.lodEnd[k.lods - 1] > 5000 && d < 260) lod = min(C.minLod, k.lods - 2);
    if (lod >= k.lods) return;
    // Close to a change of detail, both levels are drawn in complementary dots, so one melts into the other.
    // Something that is about to vanish altogether thins out over the last third of its distance.
    float end = k.lodEnd[lod], from = lod + 1 < k.lods ? 0.72 : 0.68, t = (v / end - from) / (1 - from);
    if (C.shadowPass == 0 && p.fade < 1) {
        uint a = C.fadeSlot + k.firstSlot + lod; ids[args[a].baseInstance + atomic_fetch_add_explicit(&args[a].instanceCount, 1, memory_order_relaxed)] = i | (uint(clamp(p.fade, 0.001, 0.999) * 2047) << 20); return;
    }
    if (C.shadowPass == 0 && t > 0 && end < 5000) {
        uint q = uint(clamp(1 - t, 0.001, 0.999) * 2047) << 20, a = C.fadeSlot + k.firstSlot + lod;
        ids[args[a].baseInstance + atomic_fetch_add_explicit(&args[a].instanceCount, 1, memory_order_relaxed)] = i | q;
        if (lod + 1 < k.lods) ids[args[a + 1].baseInstance + atomic_fetch_add_explicit(&args[a + 1].instanceCount, 1, memory_order_relaxed)] = i | q | 0x80000000u;
        return;
    }
    uint slot = C.firstSlot + k.firstSlot + lod;
    uint n = atomic_fetch_add_explicit(&args[slot].instanceCount, 1, memory_order_relaxed);
    ids[args[slot].baseInstance + n] = i;
}

// ---------- ground ----------
static float heightAt(texture2d<float> t, float4 box, float2 p) {
    float2 g = (p - box.xy) * box.z * (box.w - 1);
    g = clamp(g, 0.0, box.w - 1.001); uint2 i = uint2(g); float2 f = g - float2(i);
    return mix(mix(t.read(i).r, t.read(i + uint2(1, 0)).r, f.x), mix(t.read(i + uint2(0, 1)).r, t.read(i + uint2(1, 1)).r, f.x), f.y);
}
static float smoothHeight(texture2d<float> t, float4 box, float2 p) {       // smooth curve through the coarse grid
    float2 g = clamp((p - box.xy) * box.z * (box.w - 1), 1.0, box.w - 3.0), i = floor(g), f = g - i, a = 1 - f;
    float4 wx = float4(a.x*a.x*a.x, 3*f.x*f.x*f.x - 6*f.x*f.x + 4, 3*a.x*a.x*a.x - 6*a.x*a.x + 4, f.x*f.x*f.x) / 6;
    float4 wy = float4(a.y*a.y*a.y, 3*f.y*f.y*f.y - 6*f.y*f.y + 4, 3*a.y*a.y*a.y - 6*a.y*a.y + 4, f.y*f.y*f.y) / 6;
    float s = 0;
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) s += wx[x] * wy[y] * t.read(uint2(i + float2(x - 1, y - 1))).r;
    return s;
}
static bool inPatch(float2 p, float4 box) { float2 l = (p - box.xy) * box.z; return all(l > 0.001) && all(l < 0.999); }
static float ground(float2 p, constant Frame &F, texture2d<float> nearH, texture2d<float> farH) {
    return inPatch(p, F.patchBox) ? heightAt(nearH, F.patchBox, p) : smoothHeight(farH, F.farBox, p);
}
struct GroundOut { float4 pos [[position]]; float3 wp; float4 cur, old; };
vertex GroundOut groundVertex(uint vid [[vertex_id]], uint level [[instance_id]], constant Frame &F [[buffer(0)]], device const packed_float2 *grid [[buffer(1)]],
                              texture2d<float> nearH [[texture(0)]], texture2d<float> farH [[texture(1)]]) {
    // Square rings around the player. Each ring has cells twice as large as the one inside it.
    float cell = 0.125 * float(1u << level);
    float2 c = floor(F.eye.xz / (cell * 2)) * cell * 2, g = float2(grid[vid]), p = c + g * cell;
    // Near its outer edge a ring melts into the coarser grid, so there are no cracks.
    float2 a = abs(p - F.eye.xz) / (cell * 128);
    float blend = saturate((max(a.x, a.y) - 0.80) / 0.14);
    float2 odd = fract(g * 0.5) * 2;
    p -= odd * cell * blend;
    GroundOut o; o.wp = float3(p.x, ground(p, F, nearH, farH), p.y);
    o.pos = F.viewProj * float4(o.wp, 1); o.cur = F.plainViewProj * float4(o.wp, 1); o.old = F.prevViewProj * float4(o.wp, 1);
    return o;
}

constant float LEAF_LIFT = 0.35, CARD_SUN = 0.60, CARD_SHADY = 0.15, CARD_DEEP = 0.62;
// ---------- light ----------
// lift: metres to move toward the sun before testing. Zero lets each shadow area choose its own along n.
static float shadowAt(float3 p, float3 n, constant Frame &F, depth2d_array<float> S, float2 px, float lift = 0) {
    float2 d = abs(p.xz - F.eye.xz);
    for (int c = 0; c < 4; c++) {
        float3 q = p + n * (lift > 0 ? lift : F.cascade[c] * (c == 0 ? 0.0022 : 0.0016));
        float4 s = F.shadow[c] * float4(q, 1);
        if (max(abs(s.x), abs(s.y)) > 0.94) continue;
        float2 uv = s.xy * float2(0.5, -0.5) + 0.5;
        float spin = fract(52.9829189 * fract(dot(px + 5.588 * fmod(F.size.w, 16.0), float2(0.06711056, 0.00583715)))) * 6.2831853;
        float sum = 0, soft = c == 0 ? 0.0016 : c == 1 ? 0.0009 : 0.0006;
        for (int i = 0; i < 7; i++) {
            float r = sqrt((i + 0.5) / 7.0) * soft, a = spin + i * 2.39996;
            sum += S.sample_compare(shadowS, uv + r * float2(cos(a), sin(a)), c, s.z - 0.0004);
        }
        return sum / 7;
    }
    return 1;
}
static float3 skyLight(float3 n, constant Uniforms &U, texture2d<float> sky) {
    float3 up = sky.sample(skyS, uvFromDir(normalize(float3(n.x * 0.6, max(n.y, 0.0) + 0.55, n.z * 0.6))), level(6.0)).rgb;
    float3 bounce = U.keyColor.rgb * U.keyDir.y * float3(0.36, 0.30, 0.20);
    up = mix(up, float3(dot(up, float3(0.229, 0.692, 0.079))), 0.60) * 1.70;     // sunlit surroundings soften the blue
    return mix(bounce, up, saturate(0.5 + 0.55 * n.y));
}
// How shut in a point is under the forest roof.
static float underTrees(float3 p, float above, constant Frame &F, texture2d<float> canopy) {
    float2 uv = (p.xz - F.canopyBox.xy) * F.canopyBox.z;
    if (any(uv < 0) || any(uv > 1)) return 0.55 * smoothstep(9.0, 2.0, above);
    return canopy.sample(bilinear, uv).r * smoothstep(12.0, 3.0, above);
}
static float3 haze(float3 c, float3 p, constant Frame &F, texture2d<float> sky) {
    float3 v = p - F.eye.xyz; float d = length(v);
    float3 h = sky.sample(skyS, uvFromDir(normalize(float3(v.x, 0.16 * length(v.xz), v.z))), level(4.0)).rgb;
    float k = 1 - exp(-d * 0.000052);
    return c * (1 - k) + h * k * 0.8;
}
static float3 light(thread Surf &s, float3 p, float3 n, float3 view, float shade, float open, constant Uniforms &U, texture2d<float> sky) {
    float nl = dot(s.n, U.keyDir.xyz);
    float3 sun = nl > 0 ? U.keyColor.rgb * nl : U.keyColor.rgb * -nl * s.translucent * float3(1.35, 1.25, 0.6);
    float3 amb = skyLight(s.n, U, sky) * open;
    amb += U.keyColor.rgb * float3(0.255, 0.260, 0.150) * (1 - open);                    // sunlight passed around under the trees
    amb += U.milky * float3(0.022, 0.034, 0.056);                                        // never quite dark, so the forest stays a place to walk in
    if (s.translucent > 0) amb += U.keyColor.rgb * float3(0.045, 0.060, 0.012) * open;    // light passed on by other leaves
    float3 c = s.albedo * (sun * shade + amb);
    if (s.gloss > 0) {
        float3 r = reflect(view, s.n); float F0 = s.gloss * (0.04 + 0.96 * pow(1 - saturate(dot(-view, s.n)), 5.0));
        F0 = min(F0, s.translucent > 0 ? (s.mat == 26 ? 0.30 : 0.09) : 0.8);         // leaves are never mirrors
        float3 env = r.y > 0 ? sky.sample(skyS, uvFromDir(r), level(12 * s.rough)).rgb : skyLight(r, U, sky);
        float hl = pow(saturate(dot(r, U.keyDir.xyz)), 2 / (s.rough * s.rough + 0.0004)) * min(0.8 / (s.rough * s.rough + 0.01), 12.0);
        c = c * (1 - F0) + F0 * (env * open + U.keyColor.rgb * hl * shade);
    }
    return c + s.emit;
}
struct Pixel { float4 color [[color(0)]]; float2 motion [[color(1)]]; };
static float2 motionOf(float4 cur, float4 old, constant Frame &F) { return (old.xy / old.w - cur.xy / cur.w) * float2(0.5, -0.5) * F.size.xy; }

// ---------- beach sand ----------
// Soft hollows left by feet and wind. xy is the slope, z the depth 0...1.
static float3 hollows(float2 q) {
    float2 f = floor(q); float3 r = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        int3 c = int3(f.x + x, f.y + y, 5); float a = h01(c) * 6.28; float2 o = f + float2(x, y) + float2(h01(c + 11), h01(c + 23)), d = q - o, ax = float2(cos(a), sin(a));
        float2 e = float2(dot(d, ax) / 0.68, dot(d, float2(-ax.y, ax.x)) / 0.42); float k = 1 - dot(e, e); if (k <= 0) continue;
        float w = 0.35 + 0.65 * h01(c + 37); r.xy += w * k * 2 * (ax * e.x / 0.68 + float2(-ax.y, ax.x) * e.y / 0.42); r.z += w * k * k;
    }
    return r;
}
static float3 paleSand(float3 p) { return float3(0.80, 0.752, 0.650) * (1 + 0.07 * fbm(p * 0.35, 3)); }
static void beachSand(float3 p, thread Surf &s, float dist) {
    float px = max(length(dfdx(p.xz)), length(dfdy(p.xz)));
    s.albedo = paleSand(p) * (1 + 0.09 * vnoise(p * 90) * saturate(1.4 - px * 90));
    // Trodden and soft above the tide line, smooth and firm below it.
    float soft = smoothstep(0.48, 0.85, p.y + 0.18 * vnoise(float3(p.x * 0.3, 1, p.z * 0.3)));
    if (dist < 80) s.n = bump(p, s.n, 14, mix(0.025, 0.085, soft) * smoothstep(80.0, 30.0, dist), 3);
    float keep = soft * saturate(1.5 - px * 9);
    if (keep > 0) {
        float3 a = hollows(p.xz * 2.7), b = hollows(p.xz * 6.1 + 9); float amount = 0.55 + 0.45 * vnoise(float3(p.xz * 0.23, 8));
        s.n = normalize(s.n - float3(a.x * 0.36 + b.x * 0.15, 0, a.y * 0.36 + b.y * 0.15) * keep * amount); s.albedo *= 1 - 0.14 * min(a.z, 1.3) * keep * amount;
    }
    if (dist < 40) {
        // Broken shell and grit, each piece its own shape.
        float2 q = p.xz * 26, f = floor(q); int3 c = int3(f.x, f.y, 3);
        if (h01(c) > 0.978) {
            float2 d = q - f - 0.3 - 0.4 * float2(h01(c + 5), h01(c + 9)); float an = atan2(d.y, d.x), tone = h01(c + 17), R = (0.06 + 0.17 * h01(c + 13) * h01(c + 29)) * (1 + 0.38 * sin(an * 2 + tone * 40) + 0.20 * sin(an * 3 + tone * 90));
            float3 bit = tone < 0.5 ? float3(0.92, 0.88, 0.82) : tone < 0.8 ? float3(0.62, 0.47, 0.36) : float3(0.24, 0.19, 0.15);
            s.albedo = mix(s.albedo, bit, smoothstep(R, R * 0.7, length(d)) * smoothstep(40.0, 15.0, dist));
        }
        // Each wave leaves a thin wandering line of dust and scraps where it stopped.
        float v = p.y + 0.11 * vnoise(float3(p.xz * 0.33, 4)) + 0.030 * vnoise(float3(p.xz * 1.6, 6)), line = 0;
        for (int i = 0; i < 3; i++) line = max(line, smoothstep(0.0022, 0.0002, abs(v + 0.0012 * vnoise(p * 60) - 0.40 - 0.13 * i)));
        line *= smoothstep(0.0, 0.45, 0.5 * vnoise(float3(p.xz * 1.3, 7)) + 0.9 * vnoise(p * 70)) ;
        s.albedo = mix(s.albedo, float3(0.27, 0.20, 0.13), 0.60 * line * smoothstep(26.0, 8.0, dist));
    }
    float wet = smoothstep(0.34, 0.12, p.y + 0.10 * vnoise(float3(p.x * 0.5, 1, p.z * 0.5)));
    s.albedo *= mix(float3(1), float3(0.66, 0.60, 0.53), wet); s.gloss = wet * 0.8; s.rough = 0.05; s.n = normalize(mix(s.n, float3(0, 1, 0), wet * 0.6));
}

// ---------- ground color ----------
static void groundLook(float3 p, float3 n, float biome, float dist, float shut, thread Surf &s) {
    if (biome > 0.6) { redRockLook(p, n, s, dist); return; }
    if (p.y < 0) {
        s.albedo = float3(0.80, 0.745, 0.62) * (0.92 + 0.22 * fbm(p * 0.8, 3));
        float coral = smoothstep(0.10, 0.28, fbm(float3(p.x, 0, p.z) * 0.07, 4)) * smoothstep(-0.7, -1.8, p.y);
        s.albedo = mix(s.albedo, float3(0.13, 0.15, 0.10), coral * 0.85); return;
    }
    float wob = fbm(p * 0.02, 4), sand = smoothstep(3.7, 2.7, p.y - wob * 2);
    Surf a = s;
    if (sand > 0) beachSand(p, a, dist);
    if (sand < 1) {
        float green = smoothstep(0.62, 0.74, n.y + 0.25 * wob) * smoothstep(1350.0, 900.0, p.y + 200 * wob);
        float snow = smoothstep(1150.0, 1420.0, p.y + 260 * wob) * smoothstep(0.42, 0.55, n.y + 0.2 * wob);
        float3 c = 0;
        if (green < 1) { rockLook(p, s, dist, 1.0); c = s.albedo * float3(1.75, 1.6, 1.4); }
        if (green > 0) {
            float bits = fbm(p * 1.7, 4);
            float3 g = mix(float3(0.045, 0.115, 0.022), float3(0.16, 0.23, 0.05), saturate(0.5 + wob)) * (0.85 + 0.6 * bits);
            float3 litter = mix(float3(0.075, 0.045, 0.022), float3(0.24, 0.150, 0.070), saturate(0.5 + 1.3 * bits)) * (0.8 + 0.5 * vnoise(p * 21));
            g = mix(g, litter, smoothstep(0.35, 0.8, shut + 0.4 * bits) * smoothstep(420.0, 160.0, dist));
            c = mix(c, g, green); s.n = normalize(mix(s.n, dist < 60 ? bump(p, n, 3, 0.35 * saturate(2 - dist / 30), 3) : n, green));
        }
        if (dist < 30) c *= 1 + (0.55 * vnoise(p * 34) + 0.40 * vnoise(p * 90)) * smoothstep(30.0, 8.0, dist);
        c = mix(c, float3(0.88, 0.91, 0.95), snow);
        s.albedo = mix(c, a.albedo, sand); s.n = normalize(mix(s.n, a.n, sand)); s.gloss = a.gloss * sand; s.rough = a.rough;
    } else s = a;
    if (dist < 260) {
        float edge = 0.6 * fbm(p * 0.9, 3) + (dist < 60 ? 0.30 * vnoise(p * 3.1) + 0.22 * vnoise(p * 9) + 0.12 * vnoise(p * 27) : 0.0), path = 0.92 * smoothstep(1.50, 1.10, trailDist(p.xz) + edge) * smoothstep(0.6, 1.8, p.y);
        if (path > 0) s.albedo = mix(s.albedo, mix(float3(0.34, 0.23, 0.13), float3(0.60, 0.46, 0.30), saturate(0.5 + fbm(p * 1.7, 4))) * (1 + (0.35 * vnoise(p * 27) + 0.30 * vnoise(p * 75)) * smoothstep(35.0, 8.0, dist))
            * mix(1.0, 0.62, smoothstep(0.42, 0.60, vnoise(p * 11)) * smoothstep(25.0, 8.0, dist)), path);
        if (path > 0 && dist < 25) s.n = normalize(mix(s.n, bump(p, n, 16, 0.30 * saturate(2 - dist / 12.5), 3), path));
    }
}
// Metres downstream, metres to the side, and the direction of the flow. Read by hand, because older chips cannot smooth this format.
static float4 courseAt(float2 p, constant Frame &F, texture2d<float> t) {
    float2 g = (p - F.patchBox.xy) * F.patchBox.z * (t.get_width() - 1), f = fract(g); uint2 i = uint2(clamp(floor(g), 0.0, float(t.get_width() - 2)));
    return mix(mix(t.read(i), t.read(i + uint2(1, 0)), f.x), mix(t.read(i + uint2(0, 1)), t.read(i + uint2(1, 1)), f.x), f.y);
}
// Ripples drawn out along the stream and carried down it, small ones a little faster.
static float brook(float2 c, float T) {
    return vnoise(float3(c.x * 1.5 - T * 1.35, c.y * 3.4, T * 0.22)) + 0.5 * vnoise(float3(c.x * 3.4 - T * 3.4, c.y * 8.0, T * 0.35 + 9)) + 0.22 * vnoise(float3(c.x * 8.0 - T * 8.4, c.y * 17.0, T * 0.5 + 21));
}
fragment Pixel groundFragment(GroundOut in [[stage_in]], constant Frame &F [[buffer(0)]], constant Uniforms &U [[buffer(1)]],
                              texture2d<float> nearN [[texture(2)]], texture2d<float> farN [[texture(3)]], texture2d<float> sky [[texture(4)]],
                              depth2d_array<float> S [[texture(5)]], texture2d<float> canopy [[texture(6)]], texture2d<float> course [[texture(9)]], texture2d<float> contact [[texture(10)]]) {
    float3 p = in.wp, v = p - F.eye.xyz; float dist = length(v); v /= dist;
    bool close = inPatch(p.xz, F.patchBox);
    float4 t = close ? nearN.sample(linClamp, (p.xz - F.patchBox.xy) * F.patchBox.z) : farN.sample(linClamp, (p.xz - F.farBox.xy) * F.farBox.z);
    float3 n = normalize(float3(t.x, sqrt(saturate(1 - t.x * t.x - t.y * t.y)), t.y));
    float shut = underTrees(p, 0, F, canopy);
    Surf s; s.albedo = 0.5; s.n = n; s.emit = 0; s.translucent = 0; s.mat = 0; s.snowy = false; s.gloss = 0; s.rough = 0.1;
    float mark = close ? t.w : 0;
    groundLook(p, n, close ? 0.0 : t.w, dist, shut, s);
    if (mark < 0) {         // faint side path
        float3 dirt = mix(float3(0.20, 0.13, 0.07), float3(0.42, 0.31, 0.19), saturate(0.5 + fbm(p * 1.7, 4))) * (1 + 0.4 * vnoise(p * 27) * smoothstep(35.0, 8.0, dist));
        s.albedo = mix(s.albedo, dirt, saturate(-mark * 1.1)); 
    }
    float flow = smoothstep(0.35, 0.65, mark);
    if (mark > 0) {
        // Shallow running water over pebbles. The pattern lives in the stream's own coordinates, so it always runs downstream.
        float px = max(length(dfdx(p.xz)), length(dfdy(p.xz))), fine = saturate(1.3 - px * 34), T = F.eye.w; float3 q = p; float2 tilt = 0; float crest = 0;
        if (flow > 0) {
            float4 c = courseAt(p.xz, F, course); float2 down = normalize(c.zw + 1e-5), side = float2(-down.y, down.x), e = float2(0.03, 0);
            float h = brook(c.xy, T), hx = brook(c.xy + e, T) - h, hy = brook(c.xy + e.yx, T) - h; tilt = (down * hx + side * hy) / e.x * 0.050; crest = h;
            float deep = 0.26 * smoothstep(1.15, 0.35, abs(c.y)); q.xz += v.xz / max(-v.y, 0.4) * deep * 0.75 - tilt * deep * 1.4;      // look through to the bed
        }
        float c1 = vnoise(q * 7), c2 = vnoise(q * 17 + 4);
        float3 bed = mix(float3(0.16, 0.13, 0.095), float3(0.46, 0.41, 0.33), saturate(0.45 + 0.7 * c1 * fine + 0.45 * c2 * fine));
        s.albedo = mix(s.albedo * mix(1.0, 0.5, smoothstep(0.02, 0.4, mark)), bed * float3(0.62, 0.78, 0.68), flow);
        if (flow > 0) {
            s.n = normalize(mix(s.n, normalize(float3(-tilt.x * fine, 1, -tilt.y * fine)), flow));
            // Low reflections see the trees on the banks, not the sky.
            float up = reflect(v, s.n).y; s.gloss = max(s.gloss, flow * mix(0.10, 0.85, smoothstep(0.12, 0.60, up))); s.rough = mix(0.22, 0.06, fine);
            s.albedo += flow * fine * 0.16 * smoothstep(0.55, 0.95, crest);
            float2 c = courseAt(p.xz, F, course).xy; float from = length(c - float2(-2.5, 0));         // where the spring lands in the pool
            if (from < 2.6 && c.x < 1) { float ring = 0.5 + 0.5 * sin(from * 16 - T * 7), froth = vnoise(float3(p.x * 9, T * 3, p.z * 9)) + 0.5 * vnoise(float3(p.x * 23, T * 5, p.z * 23)); s.albedo = mix(s.albedo, float3(0.75, 0.83, 0.84), flow * saturate(smoothstep(1.0, 0.25, from + 0.35 * froth) * 0.9 + 0.12 * ring * smoothstep(2.6, 0.8, from))); }
        }
    }
    float touch = close && dist < 160 ? contact.sample(linClamp, (p.xz - F.patchBox.xy) * F.patchBox.z).r * smoothstep(160.0, 90.0, dist) : 0;
    s.albedo *= 1 - 0.30 * touch;       // damp soil and dead leaves collect against things
    float sh = shadowAt(p, n, F, S, in.pos.xy) * (1 - 0.35 * touch);
    if (max(abs(p.x - F.eye.x), abs(p.z - F.eye.z)) > F.cascade.w * 0.9) sh = 1 - 0.75 * shut;
    if (p.y < 0) {
        float keep = saturate(1.3 - 9 * max(length(dfdx(p.xz)), length(dfdy(p.xz)))) * smoothstep(90.0, 40.0, dist);
        if (keep > 0) sh *= mix(1.0, 0.45 + 0.55 * caustic(p.xz + 0.12 * float2(sin(F.eye.w * 0.9 + p.z), cos(F.eye.w * 0.7 + p.x)) + F.eye.w * 0.05), keep);
    }
    Pixel o; o.color = float4(haze(light(s, p, n, v, sh, (1 - 0.80 * shut) * (1 - 0.80 * touch), U, sky), p, F, sky), 1);
    o.motion = motionOf(in.cur, in.old, F); return o;
}

// ---------- plants, rocks and the wreck ----------
struct ObjOut { float4 pos [[position]]; float3 wp, n, lp; float4 cur, old; float aux [[flat]]; float shade [[flat]]; float base [[flat]]; float fade [[flat]]; float2 uv; };
static float3 turn(float3 v, float a) { float c = cos(a), s = sin(a); return float3(v.x * c + v.z * s, v.y, -v.x * s + v.z * c); }
static float3 breeze(float3 p, float3 lp, float aux, Placed o, float T, thread float3 &twist) {
    int mat = int(aux); twist = 0;
    if (!(mat == 3 || mat == 9 || mat == 10 || mat == 11 || mat == 15 || mat == 17 || mat >= 26)) return 0;
    float h = lp.y * o.scale; float3 root = float3(o.pos), d = sway(root, h, T);
    if (mat == 3 || mat == 17) return d;
    float g = 0.25 + 0.75 * gust(p.xz, T), f = fract(aux) * 97;
    if (mat == 11) { float k = 0.16 * max(h, 0.0) * g; return d + float3(0.8, -0.15, 0.6) * k * (0.6 + 0.4 * sin(T * 2.6 + dot(p.xz, float2(1.1, 0.8)))) + float3(-0.6, 0, 0.8) * k * 0.4 * sin(T * 3.4 + f); }
    // Boughs move together, and each leaf trembles on its own.
    float3 c = lp * o.scale; float size = pow(saturate(h / 7), 1.35), bough = 0.062 * size * g;      // near the ground there is little wind
    d += bough * float3(sin(T * 1.9 + dot(c, float3(0.8, 0.6, 1.0))), 0.7 * sin(T * 2.3 + dot(c, float3(1.0, 0.5, 0.7)) + 1), sin(T * 1.7 + dot(c, float3(0.6, 0.9, 0.8)) + 2));
    // A stem and the leaflets on it have different shades. Timing by position keeps them together.
    if (mat == 10 || mat == 32) f = dot(c, float3(2.3, 1.7, 2.9));
    twist = saturate(0.10 + h / 3.5) * g * float3(sin(T * 6.1 + f), sin(T * 5.0 + f * 1.7), sin(T * 6.9 + f * 0.6));
    return d + twist * (mat == 10 || mat == 32 ? 0.012 : 0.016);
}
vertex ObjOut objVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant Frame &F [[buffer(0)]], device const Vtx *V [[buffer(1)]],
                        device const Placed *P [[buffer(2)]], device const uint *ids [[buffer(3)]]) {
    Vtx v = V[vid]; Placed p = P[idOf(ids[iid])]; float3 tw, tw0;
    ObjOut o; o.fade = fadeOf(ids[iid]); o.lp = float3(v.p); o.uv = twigOf(v.aux) >= 0 ? twigUV(float3(v.n)) : 0; o.n = normalize(lean(turn(float3(v.n), p.angle), p.tilt)); o.aux = v.aux; o.shade = p.shade; o.base = p.pos.y;
    float3 w = stand(float3(v.p), p, p.tilt) + float3(p.pos), w0 = p.tilt == p.tilt0 ? w : stand(float3(v.p), p, p.tilt0) + float3(p.pos);
    o.wp = w + breeze(w, o.lp, v.aux, p, F.eye.w, tw) * calm(p.tilt); o.n += tw * 0.16;       // trembling leaves catch the light
    float3 b = w0 + breeze(w0, o.lp, v.aux, p, F.prev.w, tw0) * calm(p.tilt0);
    o.pos = F.viewProj * float4(o.wp, 1); o.cur = F.plainViewProj * float4(o.wp, 1); o.old = F.prevViewProj * float4(b, 1);
    return o;
}
// No two plants are quite the same green.
static float3 leafTint(float inst) { float a = fract(inst * 7.31), b = fract(inst * 23.7); return (0.72 + 0.6 * inst) * mix(float3(0.80, 1.0, 1.25), float3(1.38, 1.04, 0.62), a) * mix(1.0, 0.82, b); }
static void objLook(int mat, float shade, float inst, float3 lp, float3 p, float3 n, float dist, thread Surf &s) {
    switch (mat) {
    case 3: s.albedo = float3(0.15, 0.105, 0.072) * (0.7 + 0.8 * fbm(lp * float3(22, 3, 22), 3)); if (dist < 40) s.n = bump(p, n, 14, 0.5 * saturate(2 - dist / 20), 2); break;
    case 5: {
        rockLook(p + inst * 50, s, dist, 4.0); 
        float grown = smoothstep(2.6, 5.2, p.y + 1.6 * fbm(p * 0.9 + inst * 9, 3));
        s.albedo *= mix(float3(1.9, 1.75, 1.5), float3(1.05, 1.05, 0.95), grown);      // bleached on the beach, damp in the forest
        float moss = grown > 0 ? grown * smoothstep(0.0, 0.42, fbm(p * 1.6, 4) + 0.30 * n.y - 0.15 * (1 - grown)) : 0;
        float lichen = smoothstep(0.16, 0.30, fbm(p * 5.2 + inst * 31, 4)) * smoothstep(0.5, 1.3, p.y) * smoothstep(-0.2, 0.5, n.y);
        s.albedo = mix(s.albedo, float3(0.52, 0.50, 0.40), lichen * 0.45);
        s.albedo = mix(s.albedo, float3(0.10, 0.17, 0.03) * (0.8 + 0.6 * vnoise(p * 30)), moss * 0.85);
        s.albedo *= mix(0.45, 1.0, smoothstep(0.10, 0.34, p.y + 0.10 * vnoise(p * 4)));
        break; }
    case 6: {      // fresh wood. Shade is the distance from the heart, and 0 is a smooth handle.
        if (shade < 0.01) { float g = vnoise(float3(lp.x * 260, lp.y * 14, lp.z * 260)); s.albedo = float3(0.46, 0.31, 0.17) * (0.86 + 0.28 * g); s.gloss = 0.45; s.rough = 0.35; break; }
        float warp = fbm(lp * 6, 3), ring = 0.5 + 0.5 * sin((shade + 0.05 * warp) * 70);
        s.albedo = mix(float3(0.70, 0.50, 0.29), float3(0.50, 0.32, 0.165), ring * saturate(1.4 - dist / 12) * 0.8) * (0.90 + 0.2 * vnoise(lp * 90)); s.albedo = mix(s.albedo, float3(0.36, 0.20, 0.10), smoothstep(0.22, 0.05, shade) * 0.6);
        s.albedo = mix(s.albedo, float3(0.12, 0.08, 0.055), smoothstep(0.92, 0.97, shade)); if (dist < 25) s.n = bump(lp, n, 60, 0.22 * saturate(2 - dist / 12), 2); break; }
    case 8: if (shade > 0.9) { s.albedo = float3(0.56, 0.58, 0.60) * (0.85 + 0.25 * vnoise(lp * float3(500, 30, 90))); s.gloss = 3.0; s.rough = 0.16; break; } s.gloss = 0.8; s.albedo = float3(0.06, 0.055, 0.05); break;
    case 9: s.albedo = mix(float3(0.040, 0.125, 0.016), float3(0.195, 0.315, 0.040), shade) * (inst < 0 ? float3(1) : leafTint(inst)); s.translucent = 0.75; s.gloss = mix(0.0, 0.7, smoothstep(80.0, 25.0, dist)); s.rough = 0.28; break;
    case 10: s.albedo = mix(float3(0.045, 0.120, 0.016), float3(0.215, 0.285, 0.045), shade); s.translucent = 0.8; s.gloss = mix(0.0, 0.9, smoothstep(80.0, 25.0, dist)); s.rough = 0.20; break;
    case 11: s.albedo = mix(mix(float3(0.13, 0.20, 0.045), float3(0.42, 0.38, 0.15), shade), mix(float3(0.06, 0.15, 0.022), float3(0.20, 0.29, 0.06), shade), smoothstep(3.0, 4.4, p.y)); s.translucent = 0.6; break;
    case 12: { float d = smoothstep(0.05, 0.5, fbm(lp * 1.7, 5)); s.albedo = mix(float3(0.84, 0.82, 0.76), float3(0.50, 0.44, 0.36), d * 0.55); s.gloss = 1; s.rough = 0.06; break; }
    case 13: { float w = smoothstep(0.18, 0.34, fbm(lp * 4.0, 5)); s.albedo = mix(float3(0.84, 0.150, 0.045), float3(0.62, 0.55, 0.48), w * 0.7); s.gloss = 1; s.rough = 0.06; break; }
    case 14: s.albedo = float3(0.015, 0.03, 0.035); s.gloss = 2.2; s.rough = 0.01; break;
    case 15: s.albedo = mix(float3(0.88, 0.05, 0.16), float3(0.98, 0.42, 0.10), shade); s.translucent = 0.6; break;
    case 17: { float ring = 0.5 + 0.5 * vnoise(float3(0, lp.y * 9, 1)); s.albedo = float3(0.30, 0.245, 0.19) * (0.55 + 0.7 * ring) * (1 + 0.5 * fbm(lp * float3(14, 3, 14), 3)); if (dist < 40) s.n = bump(lp, n, 7, 0.25 * saturate(2 - dist / 20), 2); break; }
    case 22: {      // shells and shelf fungus
        float3 c = shade < 0.35 ? float3(0.86, 0.80, 0.70) : shade < 0.6 ? float3(0.85, 0.55, 0.42) : shade < 0.8 ? float3(0.62, 0.42, 0.34) : float3(0.80, 0.66, 0.46);
        s.albedo = shade < 0.12 ? float3(0.88, 0.835, 0.76) * (0.95 + 0.10 * vnoise(lp * 40)) : c * (0.82 + 0.35 * vnoise(lp * 160)); s.gloss = 0.6; s.rough = 0.25; break; }
    case 23: { float g = fbm(lp * 5, 3), low = smoothstep(-0.35, 0.5, n.y); s.albedo = mix(float3(0.33, 0.29, 0.25), float3(0.70, 0.67, 0.62), saturate(0.42 + 0.7 * g + 0.25 * low)); if (dist < 30) s.n = bump(lp, n, 38, 0.16 * saturate(2 - dist / 15), 2); break; }
    case 24: s.albedo = mix(float3(0.075, 0.055, 0.018), float3(0.17, 0.12, 0.030), shade); s.translucent = 0.35; s.gloss = 0.9; s.rough = 0.2; break;
    case 26: s.albedo = shade > 0.95 ? float3(0.46, 0.37, 0.045) : mix(float3(0.030, 0.105, 0.010), float3(0.190, 0.350, 0.036), shade) * (0.85 + 0.3 * fract(inst * 7.31)); s.translucent = 0.55; s.gloss = mix(0.5, 1.0, smoothstep(80.0, 25.0, dist)); s.rough = 0.26; break;
    case 32: s.albedo = shade < 0.05 ? float3(0.17, 0.115, 0.055) : shade > 0.95 ? float3(0.150, 0.165, 0.045) : mix(float3(0.030, 0.100, 0.014), float3(0.185, 0.310, 0.045), shade) * mix(float3(1), leafTint(inst), 0.6); s.translucent = 0.7; s.gloss = mix(0.0, 0.35, smoothstep(30.0, 10.0, dist)); s.rough = 0.45; break;
    case 25: {      // rotting bark under moss
        float fine = saturate(1.6 - dist / 5);
        if (shade > 0.47) {      // broken wood: shade is the distance from the heart
            float rr = saturate(shade * 2 - 1), warp = fbm(lp * 5, 3), ring = 0.5 + 0.5 * sin((rr + 0.05 * warp) * 62);
            s.albedo = mix(float3(0.235, 0.150, 0.082), float3(0.40, 0.275, 0.160), 0.45 + 0.5 * warp) * mix(1.0, 0.42 + 0.75 * ring, saturate(1.5 - dist / 8)) * (0.85 + 0.3 * vnoise(lp * 60));
            s.albedo *= mix(0.35, 1.0, smoothstep(0.04, 0.30, rr + 0.12 * warp));
            s.albedo = mix(s.albedo, float3(0.075, 0.050, 0.034), smoothstep(0.90, 0.96, rr + 0.03 * warp));
            float green = smoothstep(0.25, 0.60, fbm(lp * 3.1 + inst * 20, 4) + 0.55 * (rr - 0.6)); s.albedo = mix(s.albedo, float3(0.075, 0.140, 0.022) * (0.6 + 0.8 * vnoise(lp * 70)), green * 0.8);
            if (dist < 40) s.n = bump(lp, n, 26, 0.30 * saturate(2 - dist / 20), 2); break;
        }
        float3 b = float3(0.13, 0.085, 0.055) * (0.7 + 0.8 * fbm(lp * float3(4, 22, 22), 3)); float moss = smoothstep(-0.55, 0.75, n.y * 0.6 + 1.1 * fbm(lp * 2.6 + inst * 20, 4));
        s.albedo = mix(b, float3(0.085, 0.165, 0.022) * (0.75 + 0.7 * vnoise(lp * 34)), moss); s.albedo *= mix(1.0, 0.55 + 0.9 * vnoise(lp * 150), fine); if (dist < 40) s.n = bump(lp, n, 12, 0.5 * saturate(2 - dist / 20), 3); if (fine > 0) s.n = normalize(mix(s.n, bump(lp, s.n, 95, 0.4, 2), fine)); break; }
    default: s.albedo = 0.5;
    }
}
fragment Pixel objFragment(ObjOut in [[stage_in]], constant Frame &F [[buffer(0)]], constant Uniforms &U [[buffer(1)]],
                           texture2d<float> nearN [[texture(2)]], texture2d<float> sky [[texture(4)]], depth2d_array<float> S [[texture(5)]], texture2d<float> canopy [[texture(6)]],
                           texture2d_array<float> twigs [[texture(7)]], texture2d_array<float> twigNormals [[texture(8)]]) {
    float4 pic = 0; int twig = CUT ? twigOf(in.aux) : -1; float3 px = dfdx(in.wp), py = dfdy(in.wp); float2 ux = dfdx(in.uv), uy = dfdy(in.uv);
    // The picture must be read before anything is dropped, or its size on screen is unknown.
    bool empty = false; if (CUT) empty = gap(twigs, in.uv, max(twig, 0), pic) && twig >= 0;
    float3 q0 = CUT ? twigNormals.sample(leafS, in.uv, max(twig, 0)).xyz : float3(0);
    if (empty || (FADING && faded(in.fade, in.pos.xy, F))) { discard_fragment(); return { float4(0), float2(0) }; }
    float3 p = in.wp, v = p - F.eye.xyz; float dist = length(v); v /= dist;
    float3 n = normalize(in.n); if (dot(n, v) > 0) n = -n;
    int mat = int(in.aux);
    Surf s; s.albedo = 0.5; s.n = n; s.emit = 0; s.translucent = 0; s.mat = mat; s.snowy = false; s.gloss = 0; s.rough = 0.1;
    if (twig >= 0) {
        // Color and small-scale shape come from the picture. The broad shading follows the whole crown, not each flat piece.
        float tone = fract(in.aux) / 0.98; s.albedo = pic.rgb / max(pic.a, 0.25); s.albedo = s.albedo * s.albedo * 0.5; bool petal = s.albedo.r > s.albedo.g * 1.15;
        s.albedo *= petal ? float3(1) : mix(0.72, 1.45, tone) * leafTint(in.shade);
        float3 g = normalize(cross(px, py)); g *= dot(g, v) > 0 ? -1 : 1;
        float3 a = cross(py, g), b = cross(g, px), t = a * ux.x + b * uy.x, u = -(a * ux.y + b * uy.y); float k = 1 / sqrt(max(max(dot(t, t), dot(u, u)), 1e-20));
        float3 q = q0 / max(pic.a, 0.25) * 2 - 1;
        s.n = normalize(normalize(in.n) * 0.85 + normalize(t * k * q.x + u * k * q.y + g * max(q.z, 0.1)) * 0.75);
        s.translucent = 0.75; s.gloss = mix(0.0, 0.55, smoothstep(80.0, 25.0, dist)); s.rough = 0.42;
    } else objLook(mat, fract(in.aux) / 0.98, in.shade, in.lp, p, n, dist, s);
    if (mat == 18) {        // falling water: clear where it slides, white where it breaks
        float T = F.eye.w, fall = smoothstep(2.4, 0.2, in.lp.y), run = in.lp.y * 1.1 + in.lp.z * -0.8, a = 0.8 * vnoise(float3(in.lp.x * 13, run * 0.7 + T * 2.0, 3)) + 0.7 * vnoise(float3(in.lp.x * 34, run * 1.3 + T * 3.6, 8)) + 0.5 * vnoise(float3(in.lp.x * 80, run * 2.6 + T * 6.0, 5));
        float white = smoothstep(0.1 - 0.9 * fall, 1.35 - 0.6 * fall, a + 0.35);
        s.albedo = mix(float3(0.17, 0.235, 0.215), float3(0.82, 0.90, 0.92), white); s.translucent = 0.6; s.gloss = 0.7 * (1 - 0.7 * white); s.rough = 0.14; s.n = normalize(n + float3(0.25 * a, 0, 0.25 * a));
    }
    float seat = 1;
    float near = smoothstep(70.0, 40.0, dist);
    if (dist < 70 && (mat == 5 || mat == 22 || mat == 23 || mat == 25 || mat == 26) && inPatch(p.xz, F.patchBox)) {
        // Things on the beach sit in the sand: it drifts up against them, and little light reaches the join.
        float up = p.y - nearN.sample(linClamp, (p.xz - F.patchBox.xy) * F.patchBox.z).z; seat = mix(0.42, 1.0, smoothstep(0.0, mat == 26 ? 0.45 : 0.16, up));
        if (mat == 5 || mat == 23) {
            // Only where the ground itself is sand. In grass, damp soil and moss creep up the foot instead.
            float sandy = smoothstep(3.7, 2.7, p.y - fbm(p * 0.02, 4) * 2) * smoothstep(0.9, 1.7, trailDist(p.xz)), join = smoothstep(mix(0.13, 0.075, smoothstep(0.55, 0.9, sandy)), 0.015, up + 0.06 * vnoise(p * 6) + 0.03 * vnoise(p * 23)) * smoothstep(0.1, 0.4, p.y), drift = join * smoothstep(0.55, 0.9, sandy);
            s.albedo = mix(s.albedo, mix(float3(0.060, 0.055, 0.028), float3(0.045, 0.095, 0.018), saturate(0.5 + vnoise(p * 7))), join * (1 - smoothstep(0.55, 0.9, sandy)) * 0.75); s.albedo = mix(s.albedo, paleSand(p) * 0.95, drift); s.n = normalize(mix(s.n, float3(0, 1, 0), drift * 0.7)); seat = mix(seat, 1.0, drift); }
    }
    seat = mix(1.0, seat, near);
    if (twig < 0 && dot(s.n, -v) < 0.02) s.n = n;
    float shut = underTrees(p, p.y - in.base, F, canopy);
    // Tree leaves shade each other equally at every distance, so a tree does not darken as you walk up to it.
    float sh = twig >= 0 ? shadowAt(p, U.keyDir.xyz, F, S, in.pos.xy, mix(0.04, LEAF_LIFT, smoothstep(2.0, 8.0, dist))) : shadowAt(p, s.translucent > 0 ? U.keyDir.xyz * 0.4 : n, F, S, in.pos.xy);
    // Leaves deep inside a crown get less sky.
    float inner = mat == 26 ? 0.40 + 0.60 * smoothstep(0.0, 0.45, fract(in.aux)) : mat == 32 ? 0.50 + 0.50 * smoothstep(0.05, 0.60, fract(in.aux)) : mat == 9 || mat >= 27 ? 0.55 + 0.45 * smoothstep(-0.2, 0.9, s.n.y * 0.5 + fract(in.aux)) : 1.0;
    if (max(abs(p.x - F.eye.x), abs(p.z - F.eye.z)) > F.cascade.w * 0.9) sh = (1 - 0.8 * shut) * mix(0.35, 1.0, inner);
    Pixel o; o.color = float4(haze(light(s, p, n, v, sh, (1 - 0.80 * shut) * inner * seat, U, sky), p, F, sky), 1);
    o.motion = motionOf(in.cur, in.old, F); return o;
}
struct ShadowOut { float4 pos [[position]]; float2 uv; int twig [[flat]]; };
fragment void shadowCut(ShadowOut in [[stage_in]], texture2d_array<float> twigs [[texture(7)]]) { float4 c; bool e = gap(twigs, in.uv, max(in.twig, 0), c); if (e && in.twig >= 0) discard_fragment(); }
vertex ShadowOut shadowVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant float4x4 &M [[buffer(0)]], device const Vtx *V [[buffer(1)]],
                              device const Placed *P [[buffer(2)]], device const uint *ids [[buffer(3)]], constant float &time [[buffer(4)]]) {
    Vtx v = V[vid]; Placed p = P[idOf(ids[iid])]; float3 tw;
    float3 w = stand(float3(v.p), p, p.tilt) + float3(p.pos);
    return { M * float4(w + breeze(w, float3(v.p), v.aux, p, time, tw) * calm(p.tilt), 1), twigOf(v.aux) >= 0 ? twigUV(float3(v.n)) : 0, twigOf(v.aux) };
}

// ---------- flat stand-ins for distant trees ----------
// Each kind is photographed from 16 directions at 3 heights when the program starts.
struct BakeOut { float4 pos [[position]]; float3 n, lp; float aux [[flat]]; float2 uv; };
struct BakeView { float4x4 m; float4 info; };
vertex BakeOut bakeVertex(uint vid [[vertex_id]], constant BakeView &B [[buffer(0)]], device const Vtx *V [[buffer(1)]]) {
    Vtx v = V[vid]; return { B.m * float4(float3(v.p), 1), normalize(float3(v.n)), float3(v.p), v.aux, twigOf(v.aux) >= 0 ? twigUV(float3(v.n)) : 0 };
}
struct BakePixel { float4 color [[color(0)]]; float4 normal [[color(1)]]; };
fragment BakePixel bakeFragment(BakeOut in [[stage_in]], bool front [[front_facing]], constant BakeView &B [[buffer(0)]],
                                texture2d_array<float> twigs [[texture(7)]]) {
    float4 pic = 0; int twig = CUT ? twigOf(in.aux) : -1; bool empty = false; if (CUT) empty = gap(twigs, in.uv, max(twig, 0), pic) && twig >= 0;
    if (empty) { discard_fragment(); return { float4(0), float4(0) }; }
    Surf s; float3 n = normalize(in.n); if (dot(n, B.info.xyz) < 0) n = -n;
    s.albedo = 0.5; s.n = n; s.gloss = 0; s.translucent = 0; s.emit = 0; s.rough = 0; s.snowy = false; s.mat = 0;
    if (twig >= 0) { s.albedo = pic.rgb / max(pic.a, 0.25); s.albedo = s.albedo * s.albedo * 0.5 * mix(0.72, 1.45, fract(in.aux) / 0.98); }
    else objLook(int(in.aux), fract(in.aux) / 0.98, -1.0, in.lp, in.lp + float3(0, 5, 0), n, 100, s);
    float open = 0.45 + 0.55 * smoothstep(-0.2, 0.9, n.y * 0.5 + fract(in.aux));
    return { float4(sqrt(saturate(s.albedo * 2)), 1), float4(n * 0.5 + 0.5, open) };
}
struct CardOut { float4 pos [[position]]; float3 wp; float2 uv; float4 cur, old; uint layer [[flat]]; float shade [[flat]], angle [[flat]], base [[flat]], fade [[flat]]; float3 mid [[flat]]; float size [[flat]]; };
vertex CardOut cardVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant Frame &F [[buffer(0)]], device const Vtx *V [[buffer(1)]],
                          device const Placed *P [[buffer(2)]], device const uint *ids [[buffer(3)]], device const Kind *K [[buffer(4)]], constant uint *layers [[buffer(5)]]) {
    float2 q = V[vid].p.xy; Placed p = P[idOf(ids[iid])]; Kind k = K[p.kind];
    float3 c = float3(p.pos) + float3(0, k.midY * p.scale, 0), to = F.eye.xyz - c;
    float3 l = turn(to, -p.angle);
    float az = fract(atan2(l.z, l.x) / (2 * M_PI_F) + 1.0) * 16, el = atan2(l.y, length(l.xz)) / (M_PI_F / 6);
    float a = floor(az + fract(p.shade * 91.7)), e = clamp(floor(el + 0.5), 0.0, 2.0);       // neighbouring views mix between trees
    float ang = a / 16 * 2 * M_PI_F, up = e * M_PI_F / 6;
    float3 d = float3(cos(ang) * cos(up), sin(up), sin(ang) * cos(up)), right = float3(sin(ang), 0, -cos(ang)), top = cross(right, -d);
    top *= sign(top.y);
    float3 w = c + turn(right * q.x + top * q.y, p.angle) * k.radius * p.scale;
    CardOut o; o.wp = w; o.uv = float2((fmod(a, 16.0) + q.x * 0.5 + 0.5) / 16, (e + 0.5 - q.y * 0.5) / 3);
    o.layer = layers[p.kind]; o.shade = p.shade; o.angle = p.angle; o.base = p.pos.y; o.fade = fadeOf(ids[iid]);
    o.mid = c; o.size = k.radius * p.scale * 0.8;
    float up2 = w.y - p.pos.y; float3 w1 = w + sway(float3(p.pos), up2, F.eye.w), w0 = w + sway(float3(p.pos), up2, F.prev.w); o.wp = w1;
    o.pos = F.viewProj * float4(w1, 1); o.cur = F.plainViewProj * float4(w1, 1); o.old = F.prevViewProj * float4(w0, 1); return o;
}
fragment Pixel cardFragment(CardOut in [[stage_in]], constant Frame &F [[buffer(0)]], constant Uniforms &U [[buffer(1)]],
                            texture2d_array<float> colors [[texture(0)]], texture2d_array<float> normals [[texture(1)]], texture2d<float> sky [[texture(4)]],
                            depth2d_array<float> S [[texture(5)]], texture2d<float> canopy [[texture(6)]]) {
    constexpr sampler cs(filter::linear, mip_filter::linear, address::clamp_to_edge, lod_clamp(0, 4));
    float4 c = colors.sample(cs, in.uv, in.layer), t = normals.sample(cs, in.uv, in.layer);
    if (c.a < 0.38 || (FADING && faded(in.fade, in.pos.xy, F))) { discard_fragment(); return { float4(0), float2(0) }; }
    float3 n = normalize(turn(t.xyz / max(c.a, 0.3) * 2 - 1, in.angle)), v = normalize(in.wp - F.eye.xyz), alb = c.rgb / max(c.a, 0.3);
    alb = alb * alb * 0.5; alb *= alb.r > alb.g * 1.15 ? float3(1) : leafTint(in.shade);       // flowers keep their color
    Surf s; s.albedo = alb; s.n = n; s.emit = 0; s.translucent = 0.75; s.mat = 9; s.snowy = false; s.gloss = 0; s.rough = 0.3;
    float open = saturate(t.w / max(c.a, 0.3)), shut = underTrees(in.wp, in.wp.y - in.base, F, canopy);
    // Far trees cast no real shadows on each other, so one estimate is used for all of them. CARD_SUN is tuned with
    // walk trees, to match the real trees at the distance where they change over.
    float sh = (1 - 0.8 * shut) * mix(0.45, 1.0, open) * CARD_SUN;
    // The side of a crown that faces away from the sun lies in the shade of the rest of it.
    float3 q = in.wp - in.mid, toEye = -v; float2 flat = float2(dot(q, normalize(cross(toEye, float3(0, 1, 0)))), q.y) / in.size;
    float3 out = normalize(q / in.size + toEye * sqrt(saturate(1 - dot(flat, flat))));
    float sunny = smoothstep(-0.45, 0.45, dot(out, U.keyDir.xyz)); sh *= mix(CARD_SHADY, 1.0, sunny); s.albedo *= mix(CARD_DEEP, 1.0, sunny);        // deeper shade inside, which a flat picture cannot show
    Pixel o; o.color = float4(haze(light(s, in.wp, n, v, sh, (1 - 0.8 * shut) * open, U, sky), in.wp, F, sky), 1);
    o.motion = motionOf(in.cur, in.old, F); return o;
}

// ---------- sky, water and finishing ----------
struct Full { float4 pos [[position]]; float2 uv; };
vertex Full fullVertex(uint vid [[vertex_id]]) { float2 u = float2((vid << 1) & 2, vid & 2); return { float4(u * 2 - 1, 0, 1), float2(u.x, 1 - u.y) }; }
static float3 rayAt(float2 uv, constant Frame &F) {
    float4 h = F.invViewProj * float4(uv * float2(2, -2) + float2(-1, 1), 0.5, 1); return normalize(h.xyz / h.w - F.eye.xyz);
}
// The sky at any hour. Swift works out the places and colors, in Heavens.swift.
struct Heavens { float4 sun, moon, small, zenith, horizon, west, glow, cloudSun, cloudMoon, disc, axis, flow, shift, wind, night, station, stationOld; };
static float3 around(float3 d, float3 k, float a) { float c = cos(a), s = sin(a); return d * c + cross(k, d) * s + k * dot(k, d) * (1 - c); }
// The clouds are drawn in advance, one version every few seconds. Each point holds how much sky shows through, how much light
// of the sky it catches, and how brightly the sun and the moon light it. L: sun, moon (w is 0 for no light), how far the wind blew.
kernel void bakeClouds(texture2d_array<float, access::write> out [[texture(0)]], constant float4 *L [[buffer(0)]], constant uint2 &at [[buffer(1)]], uint2 g [[thread_position_in_grid]]) {
    g.y += at.x; float2 uv = (float2(g) + 0.5) / float2(out.get_width(), out.get_height()), drift = L[2].xy; float3 d = dirFromUV(uv); uint seed = g.x * 1973 + g.y * 9277;
    float T = 1, amb = 0; float2 lit = 0;
    if (d.y >= 0.005) {
        float t0 = 1100 / d.y, t1 = 2100 / d.y; const int N = d.y < 0.2 ? 200 : 110; float dt = (t1 - t0) / N, t = t0 + dt * rnd(seed);
        for (int i = 0; i < N && T > 0.02; i++, t += dt) {
            float3 p = d * t; float k = walkCloud(p, 7, drift); if (k < 0.01) continue;
            float a = 1 - exp(-k * 0.016 * min(dt, 90.0)), w = T * a;
            for (int m = 0; m < 2; m++) {
                if (L[m].w == 0) continue;
                float od = 0; for (int j = 1; j <= 5; j++) od += walkCloud(p + L[m].xyz * (j * j * 14.0), 4, drift) * (j * 28.0 - 14.0);
                lit[m] += w * (exp(-od * 0.011) * 0.8 + exp(-od * 0.0025) * 0.2);
            }
            amb += w * (0.80 + 0.60 * saturate((p.y - 1100) / 700)) / 1.4; T *= 1 - a;
        }
    }
    out.write(float4(T, amb, lit), g, at.y);
}
// Where a piece of cloud in direction d was before the wind moved it by so many metres. H is its height.
static float3 upwind(float3 d, float2 by, float H) { float2 p = d.xz / d.y * H - by; return normalize(float3(p.x, H, p.y)); }
static float4 cloudAt(texture2d_array<float> clouds, float3 d, uint slice, float2 by, float lod, thread float &H) {
    if (by.x == 0 && by.y == 0) return clouds.sample(skyS, uvFromDir(d), slice, level(lod));
    // The light of the sky that a cloud catches also tells how high it is.
    float4 q = clouds.sample(skyS, uvFromDir(upwind(d, by, H)), slice, level(lod + 5)); float solid = 1 - q.r;
    H = mix(1400.0, 1100 + 700 * saturate((q.g / max(solid, 0.05) * 1.4 - 0.8) / 0.6), smoothstep(0.03, 0.40, solid));
    return clouds.sample(skyS, uvFromDir(upwind(d, by, H)), slice, level(lod));
}
static float3 heavens(float3 d, constant Heavens &H, texture2d_array<float> clouds, float lod, thread float &open) {
    d.y = max(d.y, 0.0); d = normalize(d); float c = saturate(dot(d, H.sun.xyz)), m = saturate(dot(d, H.moon.xyz));
    float side = 0.5 + 0.5 * dot(normalize(d.xz + 1e-5), normalize(H.sun.xz));
    float3 air = mix(mix(H.horizon.rgb, H.west.rgb, side * side), H.zenith.rgb, pow(d.y, 0.40));
    air += H.glow.rgb * (0.16 * pow(c, 10.0) + 0.5 * pow(c, 180.0)) + H.cloudMoon.rgb * (0.10 * pow(m, 24.0) + 0.30 * pow(m, 900.0));
    open = 1; if (d.y < 0.005) return air;
    float high = 1400, other = 1400; float4 q = cloudAt(clouds, d, uint(H.flow.x), H.shift.xy, lod, high); if (H.flow.z > 0) q = mix(q, cloudAt(clouds, d, uint(H.flow.y), H.shift.zw, lod, other), H.flow.z);
    float3 col = H.cloudSun.rgb * q.b * (0.76 + 0.5 * pow(c, 6.0)) + H.cloudMoon.rgb * q.a * (0.76 + 0.9 * pow(m, 6.0))
               + (H.zenith.rgb * 0.55 + H.horizon.rgb * 0.22) * 1.4 * q.g;
    float fade = exp(-1100 / d.y * 0.000010) * smoothstep(0.005, 0.022, d.y);
    open = mix(1.0, q.r, fade); return mix(air, col + q.r * air, fade);
}
// The face of a moon. n is a point on its ball, and z points to the viewer.
static void craters(float3 n, float S, float most, float seed, thread float3 &bend, thread float &tone) {
    float3 g = n * S; int3 i = int3(floor(g));
    for (int z = -1; z <= 1; z++) for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        int3 k = i + int3(x, y, z) + int(seed) * 57; float3 c = float3(i + int3(x, y, z)) + 0.15 + 0.7 * float3(h01(k), h01(k + int3(0, 0, 311)), h01(k + int3(0, 0, 622)));
        float far = length(c); if (abs(far - S) > 0.5) continue; c /= far;
        float R = most / S * (0.30 + 0.70 * pow(h01(k + int3(0, 0, 933)), 2.2)), t = distance(n, c) / R; if (t > 1.7) continue;
        float3 out = n - c; out -= n * dot(out, n); out /= max(length(out), 1e-5);
        float rim = exp(-pow((t - 1) / 0.17, 2.0)), slope = (t < 1 ? 0.95 * t * smoothstep(0.15, 0.6, t) : 0.0) - 2 * (t - 1) / 0.17 * 0.32 * rim;
        bend -= out * slope * 0.62 * smoothstep(0.05, 0.45, n.z); tone += 0.20 * rim - 0.16 * smoothstep(1.0, 0.75, t);
    }
}
static float3 moonFace(float3 n, float3 lit, float3 tint, float seed, float fine) {
    float seas = smoothstep(0.02, 0.24, fbm(n * 1.55 + seed * 7.3, 5)), tone = mix(0.92, 0.50, seas) + 0.16 * fbm(n * 9 + seed, 4); float3 bend = 0;
    craters(n, 2.6, 0.62, seed, bend, tone); craters(n, 6, 0.60, seed + 1, bend, tone); if (fine > 0) craters(n, 14, 0.62, seed + 2, bend, tone);
    // Young craters throw bright dust over half of the face.
    for (int k = 0; k < 3; k++) {
        float3 c = normalize(k == 0 ? float3(0.12, -0.70, 0.70) : k == 1 ? float3(-0.46, 0.18, 0.87) : float3(0.55, 0.42, 0.72)); float d = distance(n, c), size = k == 0 ? 0.085 : 0.055;
        float3 x = normalize(cross(c, float3(0, 1, 0))), y = cross(c, x), o = n - c; float a = atan2(dot(o, x), dot(o, y)), t = d / size;
        float ray = smoothstep(0.12, 0.62, vnoise(float3(cos(a) * 4.5, sin(a) * 4.5, seed + k)) + 0.35 * vnoise(float3(cos(a) * 13, sin(a) * 13, d * 5)));
        tone += 0.42 * ray * exp(-d * (k == 0 ? 2.6 : 4.5)) * smoothstep(0.9, 1.5, t) + 0.30 * smoothstep(1.25, 0.9, t);
        float3 out = o - n * dot(o, n); out /= max(length(out), 1e-5); if (t < 1.6) bend -= out * ((t < 1 ? 0.8 * t : 0.0) - 2 * (t - 1) / 0.2 * 0.30 * exp(-pow((t - 1) / 0.2, 2.0))) * 0.6;
    }
    return tint * max(tone, 0.12) * (smoothstep(-0.04, 0.55, dot(normalize(n + bend), lit)) * smoothstep(-0.10, 0.06, dot(n, lit)));
}
static float3 oneMoon(float3 d, float3 at, float size, float3 tint, float seed, constant Heavens &H, thread float &cover) {
    cover = 0; if (dot(d, at) < 0.99) return 0;
    float3 x = normalize(cross(float3(0, 1, 0), at)), y = cross(at, x); float2 q = float2(dot(d, x), dot(d, y)) / size; float r2 = dot(q, q); if (r2 > 1) return 0;
    cover = smoothstep(1.0, 0.97, r2);
    return (moonFace(float3(q, sqrt(1 - r2)), float3(dot(H.sun.xyz, x), dot(H.sun.xyz, y), -dot(H.sun.xyz, at)), tint, seed, size > 0.015 ? 1 : 0) + tint * float3(0.010, 0.013, 0.018) * H.night.x) * cover;
}
// The galaxy does not change, so it is drawn once, for the whole ball of the sky.
kernel void bakeGalaxy(texture2d<float, access::write> out [[texture(0)]], uint2 g [[thread_position_in_grid]]) {
    float2 uv = (float2(g) + 0.5) / float2(out.get_width(), out.get_height()); float a = (uv.x - 0.5) * 2 * M_PI_F, b = (0.5 - uv.y) * M_PI_F;
    out.write(float4(galaxy(float3(sin(a) * cos(b), sin(b), -cos(a) * cos(b))), 1), g);
}
// A small copy of the sky, for reflections, haze and soft light.
kernel void smallSky(texture2d<float, access::write> out [[texture(0)]], texture2d_array<float> clouds [[texture(1)]], constant Heavens &H [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
    float open; out.write(float4(heavens(dirFromUV((float2(g) + 0.5) / float2(out.get_width(), out.get_height())), H, clouds, 2, open), 1), g);
}
fragment Pixel skyFragment(Full in [[stage_in]], constant Frame &F [[buffer(0)]], constant Heavens &H [[buffer(2)]], texture2d_array<float> clouds [[texture(0)]], texture2d<float> stream [[texture(1)]]) {
    float3 d = rayAt(in.uv, F), old = d; float open; float3 c = heavens(d, H, clouds, 0, open);
    if (d.y > 0) {
        float seen = smoothstep(0.25, 0.95, open) * smoothstep(0.0, 0.02, d.y), dark = H.night.x, hide, both;
        float3 m = oneMoon(d, H.moon.xyz, 0.0230, float3(1.0, 0.95, 0.86), 1, H, hide) * mix(0.26, 0.42, dark); both = hide;
        m += oneMoon(d, H.small.xyz, 0.0095, float3(0.78, 0.89, 1.0), 5, H, hide) * mix(0.24, 0.60, dark) * (1 - both); both = max(both, hide);
        // Clouds and stars move. By day the plain sky moves with the clouds, because a border between the two shows at the edges.
        if (dark > 0.3 && open > 0.9) old = around(d, H.axis.xyz, -H.night.z); else if (d.y > 0.01) old = upwind(d, H.wind.xy, 1400);
        if (H.night.y > 0) {
            // A bright moon hides the galaxy and the faint stars.
            float3 e = around(d, H.axis.xyz, -H.axis.w); float deep = H.night.w; float3 far = starField(e, deep > 0.02) * mix(0.55, 1.0, deep);
            if (deep > 0.02) far += stream.sample(skyS, float2(atan2(e.x, -e.z) / (2 * M_PI_F) + 0.5, 0.5 - asin(clamp(e.y, -1.0, 1.0)) / M_PI_F), level(0)).rgb * 0.72 * deep;
            m += far * H.night.y * (1 - both) * smoothstep(0.0, 0.14, d.y);
        }
        if (H.station.w > 0) {
            float4 s = station(d, H.station.xyz, 0.032); float a = s.a * H.station.w; if (a > 0.3) old = normalize(d + H.stationOld.xyz - H.station.xyz);
            m = mix(m + min(s.rgb, 1.2) * a * 0.17 * (1 - dark), s.rgb * 0.62, a * dark);
        }
        c += m * seen + H.disc.rgb * smoothstep(0.99955, 0.99985, dot(d, H.sun.xyz)) * smoothstep(0.1, 0.8, open);
    }
    Pixel o; o.color = float4(c, 1);
    o.motion = motionOf(F.plainViewProj * float4(F.eye.xyz + d * 50000, 1), F.prevViewProj * float4(F.eye.xyz + old * 50000, 1), F); return o;
}
kernel void contact(depth2d<float> depth [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], constant Frame &F [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
    // Soft darkening where surfaces meet.
    float2 full = F.size.xy; uint2 px = min(g * 2, uint2(full) - 1); float d = depth.read(px), z = F.size.z / max(d, 1e-9);
    if (z > 120) { out.write(1, g); return; }
    float spin = fract(52.9829189 * fract(dot(float2(g) + 5.588 * fmod(F.size.w, 16.0), float2(0.06711056, 0.00583715)))) * 6.2831853, occ = 0;
    float R = clamp(0.55 / z * full.y * 1.15, 4.0, 150.0);
    for (int i = 0; i < 10; i++) {
        float r = R * ((i + 0.6) / 10), a = spin + i * 2.39996; float2 o = r * float2(cos(a), sin(a));
        float za = F.size.z / max(depth.read(uint2(clamp(float2(px) + o, 0.0, full - 1))), 1e-9), zb = F.size.z / max(depth.read(uint2(clamp(float2(px) - o, 0.0, full - 1))), 1e-9);
        float dip = z - 0.5 * (za + zb);                        // how far this point lies behind the line joining its neighbours
        occ += saturate(dip / (0.12 + 0.02 * z)) * saturate(1.6 - max(z - za, z - zb) / 1.2);
    }
    out.write(1 - 0.62 * occ / 10, g);
}
kernel void applyContact(texture2d<float> src [[texture(0)]], texture2d<float> ao [[texture(1)]], texture2d<float, access::write> out [[texture(2)]], uint2 g [[thread_position_in_grid]]) {
    float2 uv = (float2(g) + 0.5) / float2(out.get_width(), out.get_height()), t = 1.0 / float2(ao.get_width(), ao.get_height());
    float a = (ao.sample(bilinear, uv + t * float2(-0.7, -0.7)).r + ao.sample(bilinear, uv + t * float2(0.7, -0.7)).r + ao.sample(bilinear, uv + t * float2(-0.7, 0.7)).r + ao.sample(bilinear, uv + t * float2(0.7, 0.7)).r) / 4;
    out.write(float4(src.read(g).rgb * a, 1), g);
}

struct SeaOut { float4 pos [[position]]; float3 wp; float4 cur, old; };
vertex SeaOut seaVertex(uint vid [[vertex_id]], constant Frame &F [[buffer(0)]]) {
    // A fan from under the player to the horizon. The whole lagoon breathes by a few centimetres.
    float2 c = float2(vid & 1, (vid >> 1) & 1) * 2 - 1;
    float3 p = float3(F.eye.x + c.x * 40000, 0.035 * sin(F.eye.w * 0.62) - 0.01, F.eye.z + c.y * 40000);
    SeaOut o; o.wp = p; o.pos = F.viewProj * float4(p, 1); o.cur = F.plainViewProj * float4(p, 1); o.old = F.prevViewProj * float4(p, 1); return o;
}
fragment Pixel seaFragment(SeaOut in [[stage_in]], constant Frame &F [[buffer(0)]], constant Uniforms &U [[buffer(1)]], depth2d<float> depth [[texture(0)]],
                           texture2d<float> scene [[texture(1)]], texture2d<float> nearN [[texture(2)]], texture2d<float> farN [[texture(3)]], texture2d<float> sky [[texture(4)]],
                           depth2d_array<float> S [[texture(5)]]) {
    float footprint = max(length(dfdx(in.wp.xz)), length(dfdy(in.wp.xz)));       // metres of sea covered by one pixel
    float2 uv = in.pos.xy / F.size.xy; float zHere = in.pos.z, zScene = depth.read(uint2(in.pos.xy));
    if (zScene > zHere) { discard_fragment(); return { float4(0), float2(0) }; }     // without the return, hidden water still costs time
    float3 p = in.wp, v = p - F.eye.xyz; float dist = length(v); v /= dist; float T = F.eye.w; bool above = v.y < 0;
    float4 bed4 = inPatch(p.xz, F.patchBox) ? nearN.sample(bilinear, (p.xz - F.patchBox.xy) * F.patchBox.z, level(0)) : float4(0);
    float creek = smoothstep(0.02, 0.35, bed4.w);        // the stream runs out here
    float h = inPatch(p.xz, F.patchBox) ? bed4.z : farN.sample(bilinear, (p.xz - F.farBox.xy) * F.farBox.z, level(0)).z;
    float deep = max(p.y - h, 0.0), calm = mix(0.35, 1.0, smoothstep(0.3, 5.0, deep));
    float2 w = p.xz, q = w + 0.5 * vnoise(float3(w * 0.21, 9 + T * 0.10)), sl = 0; float lost = 0;
    for (int i = 0; i < 6; i++) {
        // Waves too small for a pixel would flicker, so they become roughness instead.
        float f = 0.42 * pow(1.93, float(i)), fade = saturate(1.35 - footprint * f * 3.0); lost += (1 - fade) / 6;
        if (fade <= 0) continue;
        float an = 0.5 + 1.7 * sin(i * 2.4), go = T * sqrt(9.8 / (f * 6.28)) * 0.5; float2 d = float2(cos(an), sin(an)), e = float2(-d.y, d.x);
        float v0 = vnoise(float3((dot(q, d) - go) * f, dot(q, e) * 0.35 * f, i * 5.0 + T * 0.18)), v1 = vnoise(float3((dot(q, d) - go) * f + 0.08, dot(q, e) * 0.35 * f, i * 5.0 + T * 0.18));
        sl += d * (v1 - v0) / 0.08 * 0.040 * fade;
    }
    float3 n = normalize(float3(sl.x * calm, 1, sl.y * calm));
    float cosi = saturate(abs(dot(v, n)));
    // What lies under the surface, bent by the waves.
    float2 bent = uv + n.xz * float2(1, 1) * min(deep, 2.0) * 0.55 / max(dist, 1.0);
    float zb = depth.read(uint2(clamp(bent, 0.0, 0.9999) * F.size.xy)); if (zb > zHere) { bent = uv; zb = zScene; }
    float path = max(F.size.z / max(zb, 1e-7) - F.size.z / zHere, 0.0) * dist / max(F.size.z / zHere, 0.01);
    path = min(path, deep / max(cosi, 0.12) * 1.2 + 0.05);
    float3 under = scene.sample(bilinear, bent, level(0)).rgb;
    float3 clear = exp(-path * float3(0.36, 0.055, 0.075));
    // Color follows depth: clear over sand, pale green, turquoise, then deep blue, broken by bars of sand and beds of grass.
    float bars = vnoise(float3(deep * 1.6 + 0.9 * vnoise(float3(w * 0.011, 3)), w * 0.007)) + 0.4 * vnoise(float3(w.x * 0.030, w.y * 0.012, 5));
    float at = max(deep * (1 + 0.42 * bars), 0.0) + 11 * smoothstep(85.0, 260.0, dist * (1 + 0.30 * bars)) * smoothstep(1.5, 3.0, deep);
    float3 body = mix(float3(0.34, 0.56, 0.44), float3(0.17, 0.52, 0.42), smoothstep(0.2, 1.0, at));
    body = mix(body, float3(0.050, 0.445, 0.445), smoothstep(0.9, 2.3, at)); body = mix(body, float3(0.018, 0.300, 0.420), smoothstep(2.4, 4.6, at)); body = mix(body, float3(0.005, 0.120, 0.300), smoothstep(5.0, 14.0, at));
    body *= U.lampColor.rgb;        // less light goes into the water in the evening and at night
    float beds = smoothstep(0.10, 0.34, fbm(float3(w.x * 0.020, 2, w.y * 0.011), 4)) * smoothstep(1.0, 2.0, deep) * smoothstep(9.0, 5.0, deep);
    body *= mix(float3(1), float3(0.50, 0.56, 0.62), beds);
    float sh = shadowAt(p, float3(0, 1, 0), F, S, in.pos.xy);
    float off = smoothstep(90.0, 450.0, dist);
    if (off > 0) { float3 up = p + U.keyDir.xyz * (1450 / max(U.keyDir.y, 0.2)); body *= mix(float3(1), float3(0.60, 0.64, 0.72), off * walkCloud(up, 3, F.drift.xy)); }     // shadows of the clouds overhead
    float3 c = under * clear + (1 - clear) * body * mix(0.62, 1.0, sh);
    if (!above) { Pixel o; o.color = float4(c * 0.9 + 0.1 * sky.sample(skyS, uvFromDir(float3(v.x, abs(v.y), v.z)), level(3.0)).rgb, 1); o.motion = motionOf(in.cur, in.old, F); return o; }
    // Reflections: search the picture first, then use the sky.
    float3 r = reflect(v, n); r.y = abs(r.y) + 0.002; r = normalize(r);
    float spread = saturate(max(dist / 260, lost));
    float3 rc = sky.sample(skyS, uvFromDir(normalize(r + float3(0, 0.10 * spread, 0))), level(max(0.0, 4 * spread - 1))).rgb;
    float t = 0.4 + dist * 0.012, jit = fract(52.9829189 * fract(dot(in.pos.xy + 5.588 * fmod(F.size.w, 16.0) * (lost > 0.3 ? 0.0 : 1.0), float2(0.06711056, 0.00583715))));
    t *= 0.7 + 0.6 * jit;
    for (int i = 0; i < 22; i++) {
        float4 s = F.viewProj * float4(p + r * t, 1); if (s.w <= 0) break;
        float2 su = s.xy / s.w * float2(0.5, -0.5) + 0.5; if (any(su < 0) || any(su > 1)) break;
        float zs = F.size.z / max(depth.read(uint2(su * F.size.xy)), 1e-9), gap = s.w - zs;
        if (gap > 0 && gap < t * 0.38 + 0.4) { float2 e = min(su, 1 - su); rc = mix(rc, scene.sample(bilinear, su, level(0)).rgb, saturate(min(e.x, e.y) * 14) * (1 - 0.55 * spread)); break; }
        t *= 1.30;
    }
    float glint = pow(saturate(dot(r, U.keyDir.xyz)), mix(1400.0, 240.0, spread)) * mix(24.0, 6.0, spread) * mix(0.10, 1.0, smoothstep(0.05, 0.50, U.keyDir.y));     // a low sun would turn half of the sea white
    float fr = (0.02 + 0.98 * pow(1 - cosi, 5.0)) * mix(0.62, 0.30, smoothstep(40.0, 200.0, dist));
    c = mix(c, rc, fr) + U.keyColor.rgb * glint * fr * 6 * sh;
    // Foam slides up and back with each small wave.
    float swash = 0.055 * sin(T * 0.62 + 0.9 * vnoise(float3(w * 0.05, 2))) + 0.03 * sin(T * 1.13 + w.y * 0.12);
    float edge = deep + swash * smoothstep(0.7, 0.1, deep) + 0.10 * vnoise(float3(w * 0.45, 3 + T * 0.05)) + 0.03 * vnoise(float3(w * 2.3, 4));
    float line = max(smoothstep(0.060, 0.02, edge), 0.42 * smoothstep(0.035, 0.0, abs(edge - 0.19)));
    float2 fw = w + float2(0.10 * sin(T * 0.62), 0); float lace = 1 - abs(vnoise(float3(fw * 4.5 + 0.6 * vnoise(float3(fw * 3, 2)), 6 + T * 0.12)));
    float foam = line * mix(0.35, smoothstep(0.74, 1.02, lace + 0.45 * line - 0.12), saturate(1.6 - footprint * 8));
    // Up close, foam is a net of small bubbles that lets the water show through. Running water carries most of it away.
    float froth = saturate(1.4 - footprint * 45);
    if (foam > 0 && froth > 0) foam *= mix(1.0, 0.25 + 0.75 * smoothstep(-0.25, 0.40, vnoise(float3(fw * 17, 3 + T * 0.35)) + 0.7 * vnoise(float3(fw * 43, 8 + T * 0.5))), froth);
    foam *= 1 - 0.85 * creek;
    c = mix(c, float3(0.90, 0.93, 0.94) * (U.keyColor.rgb * U.keyDir.y * sh + skyLight(float3(0, 1, 0), U, sky)), foam);
    if (U.milky > 0) {       // tiny living things light up where the water breaks
        float spark = 0.55 + 0.9 * smoothstep(0.1, 0.6, vnoise(float3(w * 2.6, 20 + T * 0.35)));
        float stir = foam + 0.30 * smoothstep(0.55, 0.10, deep) * smoothstep(0.80, 1.0, lace) * froth * (1 - creek);
        c += float3(0.010, 0.17, 0.30) * stir * spark * U.milky * smoothstep(320.0, 60.0, dist);
    }
    c = mix(under, c, smoothstep(0.0, mix(0.025, 0.16, creek), deep));            // no hard line where the water ends
    Pixel o; o.color = float4(haze(c, p, F, sky), 1); o.motion = motionOf(in.cur, in.old, F); return o;
}
kernel void shrink(texture2d<float> src [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], uint2 g [[thread_position_in_grid]]) {
    float2 t = 1.0 / float2(out.get_width(), out.get_height()), uv = (float2(g) + 0.5) * t;
    float3 c = 0; for (int y = 0; y < 2; y++) for (int x = 0; x < 2; x++) c += min(src.sample(bilinear, uv + t * (float2(x, y) - 0.5) * 0.5).rgb, 30.0);
    out.write(float4(c / 4, 1), g);
}
fragment float4 finishFragment(Full in [[stage_in]], texture2d<float> src [[texture(0)]], texture2d<float> b0 [[texture(1)]], texture2d<float> b1 [[texture(2)]], constant Uniforms &U [[buffer(0)]]) {
    float3 c = src.sample(bilinear, in.uv).rgb;
    c = mix(c, b0.sample(bilinear, in.uv).rgb * 0.6 + b1.sample(bilinear, in.uv).rgb * 0.4, U.bloom) * U.exposure;
    // Same finishing curve as the concept images.
    float l = max(dot(c, float3(0.229, 0.692, 0.079)), 1e-5); c *= pow(l / 0.18, U.contrast);
    l = dot(c, float3(0.229, 0.692, 0.079)); c = max(l + (c - l) * 1.14, 0.0);
    if (U.milky > 0) c = mix(c, l * float3(0.80, 0.97, 1.28), 0.18 * U.milky);       // eyes see less color at night
    float m = max3(c.r, c.g, c.b) + 1e-6, t = U.peak * (1 - exp(-m / U.peak));
    return float4(mix(c / m, float3(1), 0.55 * smoothstep(0.9, 5.0, m / U.peak)) * t, 1);
}

// ---------- animals ----------
struct Beast { float4 pos, rot, look, oldPos, oldRot; };        // pos.w size; rot yaw, pitch, roll, phase; look sort, shade, active
struct BeastOut { float4 pos [[position]]; float3 wp, n, lp; float4 cur, old; int part [[flat]]; float tone [[flat]]; int sort [[flat]]; float shade [[flat]]; };
static float3 pose(float3 p, float3 n, int part, float tone, float4 rot, float4 look, thread float3 &nn) {
    int sort = int(look.x); float ph = rot.w, z = abs(p.z), sg = p.z < 0 ? -1.0 : 1.0;
    if (sort == 0) p.z += 0.10 * sin(ph - p.x * 4.5) * smoothstep(0.35, -0.7, p.x);
    else if (sort <= 3 && part == 1) {
        float fold = sort == 3 ? 1 - look.z : 0;               // a bird on the ground tucks its wings in
        float a = mix(0.10, 0.62 * sin(ph), look.z) * z + mix(0.0, 0.42 * sin(ph - 1.0), look.z) * z * z;
        p.y += a * 0.85; p.z = sg * z * (1 - 0.16 * abs(a)); n = normalize(n + float3(0, 0, -sg * a * 0.8));
        if (fold > 0.5) { p = float3(0.16 - z * 0.62 + p.x * 0.18, 0.03 + 0.10 * p.x, sg * (0.105 + 0.02 * z)); n = float3(0, 0.5, sg); }
    } else if (sort == 3 && part == 3) { p.y += 0; if (look.z > 0.5) p = float3(-0.25 + p.y * 0.4, -0.05, p.z); else p.x += 0.20 * smoothstep(-0.06, -0.5, p.y) * sin(ph + (sg > 0 ? 3.14 : 0.0)) * step(0.1, abs(rot.w)); }
    else if (sort == 4 && part == 1) { float a = 0.55 + 0.80 * sin(ph); p.y += z * sin(a); p.z = sg * z * cos(a); n = normalize(float3(0, cos(a), -sg * sin(a))); }
    else if (sort == 5 && part == 1) { p.y += z * 0.28 * sin(ph + (p.x > 0.1 ? 0.0 : 2.0)); }
    else if (sort == 6 && part == 3 && tone > 0.05) { float k = smoothstep(0.45, 1.1, z), s = sin(ph * 1.0 + tone * 11 + (sg > 0 ? 0.0 : 2.0)); p.y += 0.16 * k * max(s, 0.0) * look.z; p.z += 0.13 * k * cos(ph + tone * 11 + (sg > 0 ? 0.0 : 2.0)) * look.z; }
    float c = cos(rot.z), s = sin(rot.z); p = float3(p.x, p.y * c - p.z * s, p.y * s + p.z * c); n = float3(n.x, n.y * c - n.z * s, n.y * s + n.z * c);
    c = cos(rot.y); s = sin(rot.y); p = float3(p.x * c - p.y * s, p.x * s + p.y * c, p.z); n = float3(n.x * c - n.y * s, n.x * s + n.y * c, n.z);
    nn = turn(n, rot.x); return turn(p, rot.x);
}
static float lift(int sort) { return sort == 3 ? 0.5 : 0.0; }
vertex BeastOut beastVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant Frame &F [[buffer(0)]], device const Vtx *V [[buffer(1)]], device const Beast *B [[buffer(2)]]) {
    Vtx v = V[vid]; Beast b = B[iid]; BeastOut o; float3 nn, n0; o.part = int(v.aux); o.tone = fract(v.aux) / 0.98; o.sort = int(b.look.x); o.shade = b.look.y; o.lp = float3(v.p);
    float up = lift(o.sort);
    o.wp = b.pos.xyz + (pose(o.lp, float3(v.n), o.part, o.tone, b.rot, b.look, nn) + float3(0, up, 0)) * b.pos.w; o.n = nn;
    float3 w = b.oldPos.xyz + (pose(o.lp, float3(v.n), o.part, o.tone, b.oldRot, b.look, n0) + float3(0, up, 0)) * b.pos.w;
    o.pos = F.viewProj * float4(o.wp, 1); o.cur = F.plainViewProj * float4(o.wp, 1); o.old = F.prevViewProj * float4(w, 1); return o;
}
vertex ShadowOut beastShadow(uint vid [[vertex_id]], uint iid [[instance_id]], constant float4x4 &M [[buffer(0)]], device const Vtx *V [[buffer(1)]], device const Beast *B [[buffer(2)]]) {
    Vtx v = V[vid]; Beast b = B[iid]; float3 nn;
    return { M * float4(b.pos.xyz + (pose(float3(v.p), float3(v.n), int(v.aux), fract(v.aux) / 0.98, b.rot, b.look, nn) + float3(0, lift(int(b.look.x)), 0)) * b.pos.w, 1), 0, -1 };
}
fragment Pixel beastFragment(BeastOut in [[stage_in]], constant Frame &F [[buffer(0)]], constant Uniforms &U [[buffer(1)]],
                             texture2d<float> sky [[texture(4)]], depth2d_array<float> S [[texture(5)]], texture2d<float> canopy [[texture(6)]]) {
    float3 p = in.wp, v = normalize(p - F.eye.xyz), n = normalize(in.n), l = in.lp; if (dot(n, v) > 0) n = -n;
    Surf s; s.n = n; s.emit = 0; s.translucent = 0; s.mat = 0; s.snowy = false; s.gloss = 0.4; s.rough = 0.35; s.albedo = 0.5;
    float z = abs(l.z), h = in.shade; int k = int(h * 3);
    if (in.part == 2) { s.albedo = in.tone > 0.5 ? (in.sort == 1 ? float3(0.90, 0.42, 0.05) : float3(0.09, 0.07, 0.06)) : float3(0.012); s.gloss = 1.5; s.rough = 0.05; }
    else switch (in.sort) {
    case 0: {
        float back = smoothstep(-0.08, 0.12, l.y), bar = smoothstep(0.25, 0.45, sin(l.x * 17 + 0.6));
        float3 c = k == 0 ? mix(float3(0.72, 0.80, 0.84), float3(0.10, 0.30, 0.50), back) : k == 1 ? mix(float3(0.98, 0.76, 0.06), float3(0.05, 0.05, 0.10), bar * 0.95) : mix(float3(0.15, 0.68, 0.66), float3(0.05, 0.20, 0.48), back);
        if (k == 2) c = mix(c, float3(0.95, 0.40, 0.42), smoothstep(0.03, 0.0, abs(l.y - 0.02)) * 0.8);
        s.albedo = in.part == 1 ? (k == 1 ? float3(0.95, 0.72, 0.10) : c * 0.8) : c; s.gloss = 1.6; s.rough = 0.15; break; }
    case 1: s.albedo = in.part == 1 ? mix(float3(0.62, 0.66, 0.70), float3(0.045), smoothstep(0.86, 0.96, z)) : float3(0.88, 0.89, 0.90); if (in.part == 1 && in.n.y < 0) s.albedo = mix(float3(0.85), float3(0.06), smoothstep(0.92, 1.0, z)); s.translucent = in.part == 1 ? 0.35 : 0; break;
    case 2: {
        float3 a = k == 0 ? float3(0.86, 0.055, 0.035) : k == 1 ? float3(0.02, 0.28, 0.78) : float3(0.06, 0.52, 0.10), b = k == 1 ? float3(0.98, 0.66, 0.03) : float3(0.98, 0.72, 0.04), c = k == 2 ? float3(0.90, 0.10, 0.06) : float3(0.03, 0.20, 0.72);
        s.albedo = in.part == 1 ? mix(mix(a, b, smoothstep(0.22, 0.34, z)), c, smoothstep(0.46, 0.60, z)) : l.x < -0.45 ? mix(a, c, smoothstep(-0.6, -1.0, l.x)) : (k == 1 && l.y < 0) ? b : a; s.translucent = in.part == 1 ? 0.3 : 0; break; }
    case 3: { float sp = 0.75 + 0.5 * vnoise(l * 26); s.albedo = in.part == 3 ? float3(0.12, 0.10, 0.08) : mix(float3(0.86, 0.85, 0.82), float3(0.36, 0.26, 0.17) * sp, smoothstep(-0.03, 0.05, l.y + (in.part == 1 ? 0.1 : 0.0))); if (in.part == 1) s.albedo = mix(s.albedo, float3(0.85), smoothstep(0.02, 0.0, abs(l.x + 0.10)) * 0.8); break; }
    case 4: {
        float2 q = float2(l.x, z); float r = length(q), edge = smoothstep(0.50, 0.66, r), spot = smoothstep(0.05, 0.035, length(q - float2(0.30, 0.46))) + smoothstep(0.04, 0.03, length(q - float2(0.38, 0.32)));
        float3 a = h < 0.35 ? float3(0.02, 0.30, 0.95) : h < 0.6 ? float3(0.98, 0.40, 0.03) : h < 0.8 ? float3(0.97, 0.88, 0.16) : float3(0.93, 0.95, 0.90), dark = h < 0.8 ? float3(0.025, 0.018, 0.02) : float3(0.55, 0.62, 0.45);
        float vein = smoothstep(0.93, 1.0, abs(sin(atan2(l.x, z + 0.01) * 5))) * 0.35;
        s.albedo = in.part == 1 ? mix(mix(a, dark, saturate(edge + vein)), float3(0.95), saturate(spot) * edge) : float3(0.03); s.translucent = 0.65; s.gloss = h < 0.35 ? 0.6 : 0.2; s.rough = 0.3; break; }
    case 5: s.albedo = in.part == 1 ? float3(0.55, 0.68, 0.72) : h < 0.5 ? float3(0.02, 0.42, 0.46) : float3(0.82, 0.10, 0.04); s.gloss = 2; s.rough = 0.12; s.translucent = in.part == 1 ? 0.8 : 0; break;
    default: { float3 a = h < 0.55 ? float3(0.80, 0.19, 0.045) : h < 0.8 ? float3(0.74, 0.55, 0.36) : float3(0.12, 0.26, 0.42); s.albedo = a * (0.8 + 0.4 * vnoise(l * 13)) * (in.part == 3 ? 0.85 : 1.0); if (in.tone > 0.8 && in.part == 0) s.albedo = mix(s.albedo, float3(0.95, 0.72, 0.50), smoothstep(0.86, 1.02, l.x)); s.gloss = 0.9; s.rough = 0.22; }
    }
    float shut = underTrees(p, p.y > 14 ? 99 : 0, F, canopy), sh = shadowAt(p, n * 0.4, F, S, in.pos.xy);
    if (max(abs(p.x - F.eye.x), abs(p.z - F.eye.z)) > F.cascade.w * 0.9) sh = 1;
    Pixel o; o.color = float4(haze(light(s, p, n, v, sh, 1 - 0.80 * shut, U, sky), p, F, sky), 1); o.motion = motionOf(in.cur, in.old, F); return o;
}

// ---------- the tool in your hand, and small loose pieces ----------
vertex ObjOut heldVertex(uint vid [[vertex_id]], constant Frame &F [[buffer(0)]], device const Vtx *V [[buffer(1)]], constant float4x4 *M [[buffer(2)]]) {
    Vtx v = V[vid]; ObjOut o; float4 p = float4(float3(v.p), 1); o.fade = 1; o.uv = 0; o.lp = p.xyz; o.aux = v.aux; o.shade = 0.5; o.base = -100; o.n = normalize((M[0] * float4(float3(v.n), 0)).xyz);
    float4 w = M[0] * p; o.wp = w.xyz; o.pos = F.viewProj * w; o.cur = F.plainViewProj * w; o.old = F.prevViewProj * (M[1] * p); return o;
}
struct Bit { float4 at, old, turn, color; };           // at.w is the size, turn.xyz the axis and turn.w the angle, color.w how long it is
struct BitOut { float4 pos [[position]]; float3 wp, n; float4 cur, old; float3 color [[flat]]; };
vertex BitOut bitVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant Frame &F [[buffer(0)]], device const Bit *B [[buffer(1)]]) {
    Bit b = B[iid]; float2 q = vid == 0 ? float2(-0.5, 0) : vid == 1 ? float2(-0.05, 0.5) : vid == 2 ? float2(-0.05, -0.5) : float2(0.5, 0);
    float3 k = b.turn.xyz, u = normalize(cross(k, abs(k.y) > 0.9 ? float3(1, 0, 0) : float3(0, 1, 0))), v = cross(k, u); float c = cos(b.turn.w), s = sin(b.turn.w);
    float3 x = u * c + v * s, y = normalize(v * c - u * s + k * 0.6), d = (x * q.x * b.color.w + y * q.y) * b.at.w;
    BitOut o; o.wp = b.at.xyz + d; o.n = normalize(cross(x, y)); o.color = b.color.rgb; o.pos = F.viewProj * float4(o.wp, 1); o.cur = F.plainViewProj * float4(o.wp, 1); o.old = F.prevViewProj * float4(b.old.xyz + d, 1); return o;
}
fragment Pixel bitFragment(BitOut in [[stage_in]], constant Frame &F [[buffer(0)]], constant Uniforms &U [[buffer(1)]],
                           texture2d<float> sky [[texture(4)]], depth2d_array<float> S [[texture(5)]], texture2d<float> canopy [[texture(6)]]) {
    float3 p = in.wp, v = normalize(p - F.eye.xyz), n = in.n; if (dot(n, v) > 0) n = -n;
    Surf s; s.n = n; s.emit = 0; s.translucent = 0.5; s.mat = 0; s.snowy = false; s.gloss = 0.2; s.rough = 0.4; s.albedo = in.color;
    float shut = underTrees(p, 0, F, canopy), sh = shadowAt(p, n * 0.4, F, S, in.pos.xy);
    Pixel o; o.color = float4(haze(light(s, p, n, v, sh, 1 - 0.80 * shut, U, sky), p, F, sky), 1); o.motion = motionOf(in.cur, in.old, F); return o;
}

// ---------- people ----------
struct PersonVtx { packed_float3 p, n; float aux; uchar4 bones; };
struct PersonOut { float4 pos [[position]]; float3 wp, n, lp; float4 cur, old; float aux, open; float3 look [[flat]]; };
constant int BONES = 17;
vertex PersonOut personVertex(uint vid [[vertex_id]], constant Frame &F [[buffer(0)]], device const PersonVtx *V [[buffer(1)]], device const float4x4 *B [[buffer(2)]]) {
    PersonVtx v = V[vid]; float w = v.bones.z / 255.0; float4 p = float4(float3(v.p), 1); PersonOut o;
    float4x4 a = B[v.bones.x], b = B[v.bones.y];
    o.wp = (a * p).xyz * w + (b * p).xyz * (1 - w); o.n = (a * float4(float3(v.n), 0)).xyz * w + (b * float4(float3(v.n), 0)).xyz * (1 - w);
    float3 q = (B[v.bones.x + BONES] * p).xyz * w + (B[v.bones.y + BONES] * p).xyz * (1 - w);
    o.pos = F.viewProj * float4(o.wp, 1); o.cur = F.plainViewProj * float4(o.wp, 1); o.old = F.prevViewProj * float4(q, 1); o.lp = float3(v.p); o.aux = v.aux; o.open = v.bones.w / 255.0; o.look = B[BONES * 2][0].xyz; return o;
}
vertex ShadowOut personShadow(uint vid [[vertex_id]], constant float4x4 &M [[buffer(0)]], device const PersonVtx *V [[buffer(1)]], device const float4x4 *B [[buffer(2)]]) {
    PersonVtx v = V[vid]; float w = v.bones.z / 255.0; float4 p = float4(float3(v.p), 1);
    return { M * float4((B[v.bones.x] * p).xyz * w + (B[v.bones.y] * p).xyz * (1 - w), 1), 0, -1 };
}
static float near(float3 p, float3 c, float3 r) { return smoothstep(1.0, 0.35, length((p - c) / r)); }
fragment Pixel personFragment(PersonOut in [[stage_in]], constant Frame &F [[buffer(0)]], constant Uniforms &U [[buffer(1)]],
                              texture2d<float> sky [[texture(4)]], depth2d_array<float> S [[texture(5)]], texture2d<float> canopy [[texture(6)]]) {
    float3 p = in.wp, v = normalize(p - F.eye.xyz), n = normalize(in.n), l = in.lp; if (dot(n, v) > 0) n = -n;
    // The hand of the player is close, so its skin is calmer. From 11 to 11.9 it turns into a nail.
    int k = int(in.aux + 0.001); bool own = k == 11; float nail = own ? smoothstep(0.35, 0.60, (in.aux - 11) / 0.9) : 0; if (own) k = 0;
    float dist = length(p - F.eye.xyz), fine = smoothstep(6.0, 1.5, dist), side = l.z < 0 ? -1.0 : 1.0;
    float3 h = l - float3(0.016, 1.686, 0), m = float3(h.xy, abs(h.z)); float hollow = in.open, blood = 0;
    float yarn = smoothstep(0.0006, 0.0002, length(fwidth(l)));            // threads fade before they get smaller than a pixel
    Surf s; s.n = n; s.emit = 0; s.translucent = 0; s.mat = 0; s.snowy = false; s.gloss = 0.3; s.rough = 0.5; s.albedo = 0.5;
    switch (k) {
    case 0: {
        // Skin is never one color: blood under it, sun on it, freckles and pores.
        float px = length(fwidth(l)), pore = smoothstep(0.0007, 0.0002, px), patchy = fbm(l * 26 + 3, 3), red = fbm(l * 60 + 11, 3), spots = 0; if (own) { red = 0.7 * fbm(l * 24 + 11, 2); patchy = 0.6 * fbm(l * 15 + 3, 2); }
        float3 cell = floor(l * 170); for (int j = 0; j < 8; j++) { float3 q = cell + float3(j & 1, j >> 1 & 1, j >> 2 & 1); float3 at = 0.5 + 0.5 * float3(vnoise(q * 7.31 + 0.5), vnoise(q * 5.77 + 9.5), vnoise(q * 6.13 + 4.5)); spots = max(spots, smoothstep(0.17, 0.05, length(l * 170 - q - at + 0.5)) * smoothstep(0.15, 0.6, vnoise(q * 3.7 + 1.3))); }
       
        float3 c = float3(0.76, 0.515, 0.400) * (1 + 0.16 * patchy); c *= mix(float3(1), float3(1.10, 0.90, 0.86), saturate(0.5 + 1.3 * red));
        c = mix(c, float3(0.36, 0.17, 0.095), (own ? 0.10 : 0.30) * spots * smoothstep(0.0016, 0.0005, px));
        c *= 1 - (own ? 0.03 : 0.13) * pore * smoothstep(0.10, 0.55, vnoise(l * (own ? 2300 : 1100)));
        blood = 1; s.gloss = 0.42 * (0.75 + 0.6 * patchy); s.rough = 0.52 + 0.12 * red;
        if (own) { c = mix(c, float3(0.80, 0.56, 0.47), 0.8 * nail); blood = 1 - 0.5 * nail; s.gloss = mix(s.gloss, 0.55, nail); s.rough = mix(s.rough, 0.36, nail); }
        if (l.y > 1.50) {
            // The face is open to the bright sand, so the shade beside the nose stays light. Under the chin it stays dark.
            hollow = mix(hollow, 1.0, 0.62 * smoothstep(-0.105, -0.080, h.y) * smoothstep(0.035, 0.060, h.x));
            c = mix(c, float3(0.58, 0.235, 0.165), 0.20 * near(m, float3(0.062, -0.030, 0.040), float3(0.030, 0.024, 0.026)) + 0.45 * near(m, float3(0.105, -0.034, 0), float3(0.016, 0.018, 0.018)) + 0.45 * near(m, float3(-0.012, -0.012, 0.078), float3(0.030, 0.040, 0.014)));
            float along = saturate(1 - m.z / 0.0235), top = -0.0672 + 0.0078 * smoothstep(0.0, 0.62, along) - 0.0014 * smoothstep(0.0035, 0.0, m.z), low = -0.0672 - 0.0092 * sqrt(along), lip = smoothstep(0.0007, -0.0007, m.y - top) * smoothstep(-0.0009, 0.0007, m.y - low) * step(0.066, m.x) * smoothstep(0.0, 0.05, along);
            c = mix(c, float3(0.50, 0.195, 0.160), lip * 0.72); s.rough = mix(s.rough, 0.30, lip);
            hollow *= 1 - 0.65 * smoothstep(0.0016, 0.0002, abs(m.y + 0.0670)) * smoothstep(0.0232, 0.020, m.z) * step(0.066, m.x);
            // Eyebrows, drawn as short hairs
            float bx = (m.z - 0.012) / 0.036, by = m.y - (0.0205 + 0.0055 * sin(bx * 2.3) - 0.004 * bx), brow = smoothstep(0.0, 0.10, bx) * smoothstep(1.02, 0.75, bx) * smoothstep(0.0054, 0.0028, abs(by) * (1 + 0.8 * bx)) * step(0.03, m.x);
            c = mix(c, float3(0.070, 0.040, 0.022), brow * mix(0.80, saturate(0.82 + 0.28 * vnoise(float3(m.z * 700 + by * 900, by * 260, 3))), fine));
            // Lashes and the shade in the corners of the eyes
            float2 e = float2((m.z - 0.0312) / 0.0146, m.y + 0.0006); e.y -= 0.0010 * e.x; float edge = e.y - 0.0046 * max(0.0, 1 - e.x * e.x);
            float around = smoothstep(1.25, 0.95, abs(e.x)) * step(0.052, m.x);
            c = mix(c, float3(0.030, 0.018, 0.014), around * smoothstep(0.0016, 0.0003, abs(edge)) * 0.85); c *= 1 - 0.12 * near(m, float3(0.068, 0.000, 0.031), float3(0.02, 0.015, 0.022));
            c = mix(c, c * float3(0.86, 0.84, 0.86), 0.95 * smoothstep(-0.045, -0.075, m.y) * step(0.0, m.x) * smoothstep(-0.13, -0.10, m.y) * (0.8 + 0.4 * vnoise(l * 900) * fine));       // where a beard would grow
            { float hole = near(m, float3(0.0920, -0.0452, 0.0068), float3(0.0075, 0.0040, 0.0040)); hollow *= 1 - 0.75 * hole; c *= 1 - 0.65 * hole; }
            // Under the jaw: an even, soft shade. A dark spot there looks like a lump.
            float under = smoothstep(-0.100, -0.125, h.y) * smoothstep(-0.184, -0.150, h.y); hollow = mix(hollow, 0.62 + 0.30 * smoothstep(-0.125, -0.185, h.y), 0.75 * under);
        } else if (l.y < 0.20) {
            float2 t[5] = { float2(0.186, -0.032), float2(0.184, -0.008), float2(0.175, 0.0105), float2(0.164, 0.0275), float2(0.149, 0.0425) };
            for (int i = 0; i < 5; i++) { float2 q = float2(l.x - t[i].x + 0.004, abs(l.z) - 0.100 - t[i].y); float nail = smoothstep(1.0, 0.85, length(q / float2(0.0070, i == 0 ? 0.0085 : 0.0050))) * step(0.4, in.n.y) * step(0.010, l.y); c = mix(c, float3(0.68, 0.43, 0.34), nail * 0.8); s.rough = mix(s.rough, 0.22, nail); }
            c = mix(c, float3(0.70, 0.62, 0.50), 0.35 * smoothstep(0.030, 0.0, l.y) * (0.6 + 0.6 * vnoise(l * 90)));                                          // a little sand
        } else if (l.y < 0.92 && l.y > 0.66 && abs(l.z) > 0.15) {
            c = mix(c, float3(0.58, 0.26, 0.19), 0.25 * smoothstep(0.80, 0.74, l.y));
        } else if (l.y < 0.60) { c = mix(c, c * float3(0.70, 0.66, 0.62), fine * 0.26 * smoothstep(0.55, 0.85, vnoise(float3(l.x * 260 + l.y * 30, l.y * 34, l.z * 260)) * 0.5 + 0.5)); }   // hair on the legs
        s.albedo = c; s.n = own ? bump(l, n, 1900, 0.025 * pore * (1 - nail), 2) : bump(l, n, 820, 0.10 * pore, 2); break; }
    case 1: {
        float weave = sin(l.y * 2600) * sin((l.x + l.z * side) * 2600), slub = vnoise(float3(l.x * 60, l.y * 900, l.z * 60));
        s.albedo = float3(0.30, 0.47, 0.62) * (0.96 + 0.05 * vnoise(l * 12) + 0.05 * yarn * weave + 0.06 * fine * slub); s.gloss = 0.15; s.rough = 0.75; s.translucent = 0;
        float front = step(0.02, l.x), seam = 0, gap = 0.36 * max(0.0, l.y - 1.337);      // the open shirt, as in PersonShape
        if (l.y < 1.445) { seam = max(seam, smoothstep(0.0011, 0.0004, abs(abs(l.z) - 0.0165 - gap)) * front); hollow *= 1 - 0.45 * smoothstep(0.0022, 0.0004, abs(l.z - 0.0190 - gap)) * front; }
        float2 q = float2(l.z + 0.092, l.y - 1.315); float2 a = abs(q) - float2(0.052, 0.060); float pocket = max(a.x, a.y + 0.35 * max(0.0, abs(q.x) - 0.02) * step(q.y, 0.0));
        seam = max(seam, front * step(0.06, l.x) * smoothstep(0.0013, 0.0004, abs(pocket))); hollow *= 1 - 0.30 * front * step(0.06, l.x) * smoothstep(0.0025, 0.0, abs(pocket - 0.0012)) * step(-0.05, q.y);
        float t = dot(float3(l.x, l.y, abs(l.z)) - float3(-0.008, 1.450, 0.178), normalize(float3(-0.014, -0.300, 0.054)));
        if (abs(l.z) > 0.13) { seam = max(seam, smoothstep(0.0012, 0.0004, abs(t - 0.203)) * step(0.165, abs(l.z))); hollow *= 1 - 0.35 * smoothstep(0.003, 0.0, abs(abs(l.z) - 0.158 + 0.014 * sin(M_PI_F * saturate((l.y - 1.335) / 0.150)))) * step(1.345, l.y); }
        seam = max(seam, smoothstep(0.0012, 0.0004, abs(l.y - 0.884))); s.albedo *= 1 - 0.28 * seam; break; }
    case 2: {
        float twill = sin((l.y + abs(l.z) * 0.8 + l.x * 0.8) * 2200);
        s.albedo = float3(0.42, 0.34, 0.215) * (0.94 + 0.08 * vnoise(l * 14) + yarn * 0.07 * twill); s.gloss = 0.12; s.rough = 0.8;
        float seam = smoothstep(0.0013, 0.0005, abs(l.y - 0.556)); float3 q = float3(l.x + 0.004, l.y - 0.690, abs(l.z));
        if (q.z > 0.15) {
            // Stitches of the cargo pocket and its flap, measured around the leg
            float u = atan2(l.x - 0.003, q.z - 0.095) * 0.088, v = l.y - 0.688, low = 0.0335 + 1.5 * u * u; float2 a = abs(float2(u, v)) - float2(0.0555, 0.0675);
            if (v < low) { seam = max(seam, smoothstep(0.0013, 0.0004, abs(max(a.x, a.y)))); hollow *= 1 - 0.40 * smoothstep(0.006, 0.0, low - v) * step(abs(u), 0.066); }
            else { float2 b = float2(abs(u) - 0.061, abs(v - 0.0570 - 1.5 * u * u) - 0.0175); seam = max(seam, smoothstep(0.0013, 0.0004, abs(max(b.x, b.y)))); }
        }
        // Behind: the middle seam and two flat pockets
        if (l.x < -0.03 && l.y > 0.76) {
            seam = max(seam, smoothstep(0.0013, 0.0004, abs(l.z))); hollow *= 1 - 0.25 * smoothstep(0.0040, 0.0, abs(l.z));
            float2 a = abs(float2(abs(l.z) - 0.084, l.y - 0.850)) - float2(0.047, 0.063); float b = max(a.x, a.y + 0.30 * max(0.0, abs(abs(l.z) - 0.084) - 0.012) * step(l.y, 0.850));
            seam = max(seam, max(smoothstep(0.0013, 0.0004, abs(b)), 0.7 * smoothstep(0.0011, 0.0004, abs(b + 0.005)))); hollow *= 1 - 0.22 * smoothstep(0.004, 0.0, abs(b - 0.002));
        }
        // The seam between the legs, and the stitched flap in front
        if (l.y > 0.76 && l.x > 0) { seam = max(seam, smoothstep(0.0013, 0.0004, abs(l.z))); hollow *= 1 - 0.35 * smoothstep(0.0040, 0.0, abs(l.z)); float j = l.y > 0.86 ? abs(l.z - 0.030) : abs(length(float2(l.z, (l.y - 0.86) * 0.8)) - 0.030) + step(l.z, 0.0); seam = max(seam, smoothstep(0.0013, 0.0004, j)); }
        s.albedo *= 1 - 0.25 * seam; break; }
    case 3: s.albedo = float3(0.145, 0.070, 0.032) * (0.85 + 0.3 * vnoise(l * 60)); s.gloss = 0.7; s.rough = 0.38; if (l.y > 0.05 && abs(l.z) > 0.137 && abs(l.x - 0.036) < 0.0105) { s.albedo = float3(0.45, 0.40, 0.30); s.gloss = 3; s.rough = 0.25; } break;
    case 4: s.albedo = l.y > -0.003 ? float3(0.20, 0.115, 0.060) * (0.9 + 0.2 * vnoise(l * 80)) : float3(0.055, 0.045, 0.038); s.gloss = 0.3; s.rough = 0.6; break;
    case 5: {
        float3 q = h - float3(-0.014, 0.052, 0); float a = atan2(q.z, q.x), r = length(q.xz), run = q.y + 0.10 * q.x < 0.012 ? r * 520 : q.y * 520;
        float braid = 0.70 * abs(sin(run * 0.5)) + 0.30 * abs(sin(a * 190 + run));
        s.albedo = float3(0.70, 0.55, 0.32) * mix(0.92, 0.70 + 0.42 * braid, smoothstep(0.0030, 0.0008, length(fwidth(l)))) * (0.97 + 0.06 * vnoise(q * 30)); s.gloss = 0.35; s.rough = 0.55; s.translucent = 0.12; s.mat = 26;
        // Wear: bleached and dirty patches, sweat above the band, a salt line, loose straws and a tear in the brim
        float patchy = fbm(q * 22 + 4, 4), dirt = saturate(0.5 + 1.5 * fbm(q * 34 + 21, 4)), high = q.y + 0.10 * q.x, wet = 0.062 + 0.012 * vnoise(float3(a * 2.2, 1, 7)) + 0.004 * vnoise(float3(a * 9, 4, 7));
        s.albedo *= 1 + 0.26 * patchy; s.albedo = mix(s.albedo, float3(0.25, 0.165, 0.085), 0.50 * dirt * dirt); s.albedo = mix(s.albedo, float3(dot(s.albedo, float3(0.33))) * float3(1.12, 1.02, 0.86), 0.25);
        if (high > 0.012) { s.albedo *= mix(1.0, 0.66, smoothstep(wet, wet - 0.010, high)); s.albedo = mix(s.albedo, float3(0.80, 0.77, 0.70), 0.55 * smoothstep(0.0022, 0.0004, abs(high - wet)) * saturate(0.6 + vnoise(q * 160))); }
        float rim = length(float2(q.x / 0.1935, q.z / 0.174)), straw = vnoise(float3(a * 46, r * 30, 2)), broke = vnoise(float3(a * 150, r * 60, 8));
        s.albedo *= 1 - 0.35 * smoothstep(0.42, 0.6, broke) * smoothstep(0.004, 0.001, length(fwidth(l)));
        if (high < 0.012) {
            s.albedo *= 1 - 0.30 * smoothstep(0.84, 0.99, rim);
            float tear = abs(a - 0.62 - 0.05 * vnoise(float3(r * 90, 3, 1))) - 0.10 * saturate((rim - 0.74) / 0.26) * (0.8 + 0.5 * straw);
            if (rim > 0.74 && tear < 0) discard_fragment();
            if (rim > 0.955 + 0.10 * straw + 0.03 * broke) discard_fragment();
            s.albedo *= 1 - 0.35 * smoothstep(0.03, 0.0, tear) * step(0.70, rim);
        }
        break; }
    case 6: { float worn = saturate(0.5 + 1.4 * fbm(l * 45, 4)), salt = smoothstep(0.25, 0.6, fbm(l * float3(30, 90, 30) + 6, 4)); s.albedo = mix(float3(0.050, 0.060, 0.085), float3(0.150, 0.155, 0.165), worn * 0.75); s.albedo = mix(s.albedo, float3(0.42, 0.40, 0.36), salt * 0.45) * (0.9 + 0.15 * yarn * sin(l.y * 3000)); s.gloss = 0.15; s.rough = 0.7; break; }
    case 7: { float a = vnoise(float3(l.x * 90, l.y * 60, l.z * 420)), b = vnoise(float3(l.x * 200, l.y * 90, l.z * 1100)); s.albedo = float3(0.105, 0.058, 0.030) * (0.8 + 0.5 * a + 0.3 * b * fine); s.gloss = 0.25; s.rough = 0.45; s.n = normalize(n + 0.30 * fine * float3(0, a, b)); break; }
    case 8: {
        float s0 = fract(in.aux) > 0.5 ? 1.0 : -1.0; float3 e = normalize(l - float3(0.016 + 0.0655, 1.686, 0.0312 * s0)), g = normalize(float3(1, in.look.y, -in.look.x + 0.02 * -s0)); float a = length(cross(e, g)) * (dot(e, g) > 0 ? 1.0 : 9.0);
        float ang = atan2(dot(e, float3(0, 1, 0)) - g.y, e.z - g.z); float3 iris = mix(float3(0.17, 0.095, 0.040), float3(0.055, 0.030, 0.014), smoothstep(0.36, 0.48, a)) * (0.8 + 0.5 * vnoise(float3(ang * 9, a * 6, 2)));
        s.albedo = mix(mix(float3(0.006), iris, smoothstep(0.17, 0.20, a)), float3(0.66, 0.60, 0.56), smoothstep(0.455, 0.505, a)); s.gloss = 1.3; s.rough = 0.05;
        float up = (l.y - 1.686 + 0.0006) / 0.0046; hollow *= mix(0.50, 1.0, smoothstep(0.85, 0.0, up)) * smoothstep(1.15, 0.6, abs(abs(l.z) - 0.0312) / 0.0146);
        if (up > 1 - 2.2 * in.look.z) { s.albedo = float3(0.50, 0.27, 0.19); s.gloss = 0.4; s.rough = 0.4; }
        break; }
    default: s.albedo = float3(0.72, 0.70, 0.64); s.gloss = 1.2; s.rough = 0.2;
    }
    float shut = underTrees(p, 0, F, canopy), sh = shadowAt(p, n * 0.012, F, S, in.pos.xy); if (max(abs(p.x - F.eye.x), abs(p.z - F.eye.z)) > F.cascade.w * 0.9) sh = 1;
    // Cloth and skin near each other shade each other a little: under the hat, the arms and the hem.
    float3 c = light(s, p, n, v, sh, 1 - 0.80 * shut, U, sky) * mix(pow(hollow, 0.85), 1.0, 0.30 * sh * saturate(dot(n, U.keyDir.xyz)));
    // Bright sand lights a person from below.
    c += s.albedo * U.keyColor.rgb * float3(0.13, 0.115, 0.09) * saturate(0.5 - 0.5 * n.y) * hollow * hollow * (1 - shut) * (l.y > 1.46 && k == 0 ? 0.65 : 1.0);      // his own chest hides most of the sand from his chin
    // Light that does get into a crease of skin comes out redder.
    if (blood > 0) c *= mix(float3(1.12, 0.97, 0.92), float3(1), smoothstep(0.25, 0.95, hollow));
    if (blood > 0) { float nl = dot(n, U.keyDir.xyz); c += s.albedo * U.keyColor.rgb * float3(0.30, 0.075, 0.035) * (saturate((nl + 0.35) / 1.35) - saturate(nl)) * mix(0.35, 1.0, sh) * hollow; }
    Pixel o; o.color = float4(haze(c, p, F, sky), 1); o.motion = motionOf(in.cur, in.old, F); return o;
}
