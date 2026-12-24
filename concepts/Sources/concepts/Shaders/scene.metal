#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal;
using namespace metal::raytracing;

// All colors are linear Display P3.

struct Uniforms {
    float4 eye, right, up, fwd;      // fwd.w = tan(half vertical field of view), right.w = aspect
    float4 keyDir, keyColor;         // main moonlight, from behind the camera
    float4 lampPos, lampColor, lampDir;
    float4 low, mid, high;           // aurora colors by altitude
    float4 zenith, horizon, groundTint;  // groundTint biases aurora light on the ground
    uint width, height, sampleBase, sampleCount;
    float exposure, peak, bloom, aurora;
    float contrast, day, burn, valley;
    float desert, milky, pad0, pad1;
};
struct Vtx { packed_float3 p, n; float aux; };
struct Inst { uint indexBase, vertexBase; float shade, angle; };

// ---------- random numbers and noise ----------
static uint pcg(thread uint &s) { s = s * 747796405u + 2891336453u; uint w = ((s >> ((s >> 28) + 4)) ^ s) * 277803737u; return (w >> 22) ^ w; }
static float rnd(thread uint &s) { return float(pcg(s) >> 8) / 16777216.0; }
static uint hashi(int3 p) { uint h = uint(p.x) * 0x8da6b343u ^ uint(p.y) * 0xd8163841u ^ uint(p.z) * 0xcb1ab31fu; h ^= h >> 13; h *= 0x5bd1e995u; h ^= h >> 15; return h; }
static float h01(int3 p) { return float(hashi(p) & 0xffffff) / 16777215.0; }
static float vnoise(float3 p) {
    float3 f = floor(p), t = p - f; int3 i = int3(f);
    t = t * t * t * (t * (t * 6 - 15) + 10);
    float a = mix(mix(h01(i), h01(i + int3(1,0,0)), t.x), mix(h01(i + int3(0,1,0)), h01(i + int3(1,1,0)), t.x), t.y);
    float b = mix(mix(h01(i + int3(0,0,1)), h01(i + int3(1,0,1)), t.x), mix(h01(i + int3(0,1,1)), h01(i + int3(1,1,1)), t.x), t.y);
    return mix(a, b, t.z) * 2 - 1;
}
static float fbm(float3 p, int o) { float a = 0.5, s = 0; for (int i = 0; i < o; i++) { s += a * vnoise(p); p = p.zxy * 2.03 + 11.7; a *= 0.5; } return s; }

// ---------- sky ----------
static float3 dirFromUV(float2 uv) { float ph = (uv.x - 0.5) * 2 * M_PI_F, el = uv.y * M_PI_2_F; return float3(sin(ph) * cos(el), sin(el), -cos(ph) * cos(el)); }
static float2 uvFromDir(float3 d) { return float2(atan2(d.x, -d.z) / (2 * M_PI_F) + 0.5, asin(clamp(d.y, 0.0, 1.0)) / M_PI_2_F); }

// One folded curtain. Returns brightness at ground position p (units of 100 km).
static float curtain(float2 p, float angle, float offset, float phase, float width, float alt, float rays) {
    float c = cos(angle), s = sin(angle);
    float u = p.x * c + p.y * s, v = -p.x * s + p.y * c;
    float fold = 0.42 * sin(u * 0.9 + phase) + 0.20 * vnoise(float3(u * 1.7, phase, 0)) + 0.07 * vnoise(float3(u * 5.5, phase, 4));
    float d = v - offset - fold;
    float w = width * (1 + alt * 1.6);
    float sheet = d > 0 ? exp(-d / (w * 2.8)) : exp(d / (w * 0.7));
    float ray = 0.5 + 0.5 * vnoise(float3(u * rays, phase, 1));
    ray = saturate(ray * (0.75 + 0.7 * vnoise(float3(u * rays * 3.3, phase, 2))));
    ray = ray * ray * 1.9;
    float patchy = smoothstep(-0.55, 0.5, vnoise(float3(u * 0.8, phase, 7)));
    return sheet * mix(0.22, 1.0, ray) * mix(0.12, 1.0, patchy) * (0.7 + 0.6 * ray * alt);
}

static float cloudDensity(float3 p, int oct) {
    float a = (p.y - 1100) / 1000;
    if (a < 0 || a > 1) return 0;
    float cover = vnoise(float3(p.x * 0.00022 + 3.7, 2, p.z * 0.00022)) * 0.34 - 0.40;
    float shape = fbm(p * float3(0.00125, 0.0017, 0.00125), oct);
    return saturate((shape + cover - 0.10 - 0.42 * a * a) * 7) * smoothstep(0.0, 0.07, a);
}
// Cloud for the walk: torn, wispy edges, and a low bank along the horizon.
// The wind moves it, and it slowly changes shape on the way. drift is how far the wind blew so far, in metres.
static float walkCloud(float3 p, int oct, float2 drift = 0) {
    float a = (p.y - 1100) / 1000;
    if (a < 0 || a > 1) return 0;
    float far = smoothstep(9000.0, 24000.0, length(p.xz)), age = length(drift); p.xz -= drift;
    float cover = vnoise(float3(p.x * 0.00022 + 3.7, 2, p.z * 0.00022)) * mix(0.36, 0.10, far) + 0.34 * far * vnoise(float3(p.x * 0.00006, 9, p.z * 0.00006)) - mix(0.39, 0.265, far);
    float shape = fbm((p + float3(0, age * 0.025, 0)) * float3(0.00125, 0.0017, 0.00125), min(oct, 5));
    if (far > 0) shape = mix(shape, fbm(p * float3(0.00042, 0.0012, 0.00042) + 3, min(oct, 6)), far);
    float k = shape + cover - 0.10 - 0.42 * a * a;
    if (oct > 5) { float q = fbm((p + float3(0, age * 0.06, 0)) * 0.0062 + 7, 4); k -= (0.045 + 0.10 * a) * (0.35 + abs(q) * 2.2); }
    return saturate(k * 6.5) * smoothstep(0.0, 0.07, a);
}
static float3 daySky(float3 d, constant Uniforms &U, uint seed) {
    float3 sun = U.keyDir.xyz;
    float c = saturate(dot(d, sun));
    float3 sky = mix(U.horizon.rgb, U.zenith.rgb, pow(saturate(d.y), 0.40));
    sky += float3(1.0, 0.85, 0.62) * (0.16 * pow(c, 10.0) + 0.5 * pow(c, 180.0));
    if (U.burn > 0) {                                           // smoke sky, with a copper sun
        float n = fbm(float3(d.x, d.y * 2.2, d.z) * 3.1 + 5, 5);
        return sky * (0.92 + 0.42 * n) + U.keyColor.rgb * (0.55 * pow(c, 60.0) + 0.9 * pow(c, 900.0));
    }
    bool walk = U.pad1 > 0;
    if (d.y < (walk ? 0.005 : 0.018)) return sky;
    float t0 = 1100 / d.y, t1 = 2100 / d.y, T = 1; float3 sum = 0;
    const int N = walk ? (d.y < 0.2 ? 200 : 110) : 72; float dt = (t1 - t0) / N, t = t0 + dt * rnd(seed);
    for (int i = 0; i < N && T > 0.02; i++, t += dt) {
        float3 p = d * t;
        float k = walk ? walkCloud(p, 7) : cloudDensity(p, 6);
        if (k < 0.01) continue;
        float od = 0;
        for (int j = 1; j <= 5; j++) od += (walk ? walkCloud(p + sun * (j * j * 14.0), 4) : cloudDensity(p + sun * (j * j * 14.0), 4)) * (j * 28.0 - 14.0);
        float lit = exp(-od * 0.011) * 0.8 + exp(-od * 0.0025) * 0.2;
        float3 light = U.keyColor.rgb * lit * ((walk ? 0.76 : 0.62) + 0.5 * pow(c, 6.0)) + (U.zenith.rgb * 0.55 + U.horizon.rgb * 0.22) * (walk ? 0.80 + 0.60 * saturate((p.y - 1100) / 700) : 1.0);
        float a = 1 - exp(-k * 0.016 * min(dt, 90.0));
        sum += T * a * light; T *= 1 - a;
    }
    if (walk) return mix(sky, sum + T * sky, exp(-t0 * 0.000010) * smoothstep(0.005, 0.022, d.y));
    return mix(sky, sum + T * sky, exp(-t0 * 0.000035) * smoothstep(0.018, 0.05, d.y));
}

// The galaxy: a bright band with a warm core, dark dust lanes and a few pink clouds.
constant float3 galaxyCore = float3(0.105, 0.300, -0.948);
constant float3 galaxyPole = float3(0.830, 0.500, 0.250);
static float galaxyBand(float3 d, thread float &along) {
    float3 pole = normalize(galaxyPole - galaxyCore * dot(galaxyPole, galaxyCore) / dot(galaxyCore, galaxyCore));
    float lat = asin(clamp(dot(d, pole), -1.0, 1.0));
    along = acos(clamp(dot(normalize(d - pole * dot(d, pole)), normalize(galaxyCore)), -1.0, 1.0));
    lat += 0.035 * fbm(d * 5, 4);
    float w = 0.085 + 0.075 * exp(-along * along * 9);
    return exp(-lat * lat / (w * w));
}
static float3 galaxy(float3 d) {
    float along, b = galaxyBand(d, along);
    float3 pole = normalize(galaxyPole - galaxyCore * dot(galaxyPole, galaxyCore) / dot(galaxyCore, galaxyCore));
    // Coordinates that run along the band, so dust stretches into filaments.
    float side = dot(d, cross(pole, normalize(galaxyCore)));
    float lat = dot(d, pole) + 0.022 * fbm(d * 6 + 20, 4), core = exp(-along * along * 6);
    float3 q = float3(side * 6, lat * 20, 1.7);
    float cloud = 0.80 + 0.55 * fbm(q * 0.9 + 3, 6) + 0.30 * fbm(d * 60, 3);
    float ridge = 1 - abs(fbm(q * 0.75 + 9, 6)) * 3.2;
    float middle = exp(-pow((lat - 0.012) / 0.030, 2.0)), around = exp(-pow(lat / 0.085, 2.0));
    float dust = saturate(middle * (0.62 + 1.0 * fbm(q * 1.3 + 7, 6)) + around * 0.55 * smoothstep(0.45, 1.0, ridge));
    float inner = exp(-pow(lat / 0.075, 2.0));
    float3 hue = mix(float3(0.36, 0.50, 1.0), mix(float3(0.80, 0.52, 0.86), float3(1.0, 0.74, 0.46), inner), saturate(core * 1.5));
    float3 col = hue * (0.45 * b + 0.75 * b * inner) * cloud * (0.42 + 2.1 * core);
    col *= mix(float3(1), float3(0.16, 0.085, 0.070), dust * 0.92);
    float pink = smoothstep(0.26, 0.55, fbm(d * 26 + 50, 5)) * around;
    col += float3(1.0, 0.13, 0.36) * pink * 0.55;
    return max(col, 0.0) * 0.105;
}
static float3 milkyWay(float3 d) { return galaxy(d) * smoothstep(0.0, 0.16, d.y); }

kernel void bakeSky(texture2d<float, access::write> out [[texture(0)]], constant Uniforms &U [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
    g.y += U.sampleBase;                                        // baked in strips, to keep each GPU job short
    float2 uv = (float2(g) + 0.5) / float2(out.get_width(), out.get_height());
    if (U.day > 0) { out.write(float4(daySky(dirFromUV(uv), U, g.x * 1973 + g.y * 9277), 1), g); return; }
    float3 d = dirFromUV(uv);
    float3 sky = mix(U.horizon.rgb, U.zenith.rgb, pow(saturate(d.y), 0.45));
    float3 sum = 0;
    if (d.y > 0.015) {
        const float R = 6371;
        uint seed = g.x * 1973 + g.y * 9277;
        const int N = 220;
        float jitter = rnd(seed), last = 0;
        for (int i = 0; i < N; i++) {
            float k = (i + jitter) / N;
            float alt = 96 + 230 * k * k;                       // finer steps near the sharp lower edge
            float b = R * d.y, t = -b + sqrt(b * b + 2 * R * alt + alt * alt);
            float dt = i == 0 ? 0 : t - last; last = t;
            float2 p = d.xz * t / 100;
            float a01 = (alt - 96) / 230;
            float edge = smoothstep(96.0, 104.0, alt);
            float3 c = U.low.rgb * exp(-pow((alt - 108) / 26, 2.0)) * 1.15
                     + U.mid.rgb * 0.42 * exp(-pow((alt - 150) / 42, 2.0))
                     + U.high.rgb * 0.36 * exp(-pow((alt - 215) / 62, 2.0));
            float e = 0;
            e += 1.00 * curtain(p, 0.42, -2.35, 1.3, 0.024, a01, 17);
            e += 0.75 * curtain(p, 0.20, -3.9, 4.1, 0.040, a01, 12);
            e += 0.55 * curtain(p, 0.75, -1.25, 7.7, 0.026, a01, 20);
            sum += c * edge * e * min(dt, 40.0);
        }
        sum *= 0.052 * U.aurora * smoothstep(0.015, 0.12, d.y);
    }
    // Faint overall glow, so the sky between curtains is not black.
    sky += U.low.rgb * 0.010 * U.aurora * exp(-abs(d.y - 0.3) * 3) * (d.z < 0 ? 1.0 : 0.5);
    if (U.milky > 0) {
        float al; sky += milkyWay(d) + float3(0.020, 0.030, 0.016) * exp(-d.y * 9);
        sky += float3(0.5, 0.6, 1.0) * 0.004 * galaxyBand(d, al);
    }
    out.write(float4(sky + sum, 1), g);
}

static float3 starField(float3 d, bool galaxy) {
    float3 a = abs(d); float2 uv; int face;
    if (a.x > a.y && a.x > a.z) { uv = d.yz / a.x; face = d.x > 0 ? 0 : 1; }
    else if (a.y > a.z) { uv = d.xz / a.y; face = d.y > 0 ? 2 : 3; }
    else { uv = d.xy / a.z; face = d.z > 0 ? 4 : 5; }
    float3 c = 0;
    float al = 0, band = galaxy ? galaxyBand(d, al) : 0;
    for (int layer = 0; layer < (galaxy ? 4 : 2); layer++) {
        float S = layer == 0 ? 26 : layer == 1 ? 95 : layer == 2 ? 210 : 430;
        float2 g = uv * S; int2 i = int2(floor(g));
        int3 k = int3(i, face * 7 + layer * 91);
        float2 o = 0.12 + 0.76 * float2(h01(k + int3(0, 0, 300)), h01(k + int3(0, 0, 600)));
        float r = length(g - float2(i) - o) / S;
        float m = h01(k + int3(0, 0, 900));
        float mag = layer == 0 ? pow(m, 14.0) * 14 : layer == 1 ? pow(m, 9.0) * 1.1 : pow(m, 5.0) * (0.07 + 1.0 * band) * (layer == 2 ? 0.95 : 0.60);
        float t = h01(k + int3(0, 0, 1200));
        float3 tint = t < 0.3 ? float3(1.0, 0.78, 0.55) : t < 0.6 ? float3(1.0, 0.96, 0.9) : float3(0.68, 0.82, 1.0);
        c += tint * mag * exp(-r * r / (2 * 0.00030 * 0.00030));
    }
    return c;
}
static float3 stars(float3 d, bool galaxy) { return starField(d, galaxy) * smoothstep(0.0, 0.12, d.y); }
// A cratered moon lit from one side. Returns color and coverage.
static float4 moon(float3 d, float3 c, float rad, float3 lit, float3 tint) {
    float3 x = normalize(cross(float3(0, 1, 0), c)), y = cross(c, x);
    float2 q = float2(dot(d, x), dot(d, y)) / rad;
    float r2 = dot(q, q);
    if (dot(d, c) < 0 || r2 > 1) return 0;
    float3 n = float3(q, sqrt(1 - r2));
    float l = smoothstep(-0.03, 0.35, dot(n, normalize(lit)));
    float alb = 0.75 + 0.35 * fbm(n * 2.6 + rad * 900, 5) + 0.12 * fbm(n * 11, 3);
    return float4(tint * alb * (l * 3.0), smoothstep(1.0, 0.98, r2));
}
// The old station: a long spindle, one broken hoop, one small whole hoop and two ragged sails.
static float seg(float2 p, float2 a, float2 b) { float2 d = b - a; return length(p - a - d * saturate(dot(p - a, d) / dot(d, d))); }
static float4 station(float3 d, float3 c, float rad) {
    if (dot(d, c) < 0.99) return 0;
    float3 x = normalize(cross(float3(0, 1, 0), c)), y = cross(c, x);
    float2 q = float2(dot(d, x), dot(d, y)) / rad;
    q = float2(q.x * 0.90 - q.y * 0.44, q.x * 0.44 + q.y * 0.90);
    if (dot(q, q) > 2.2) return 0;
    float aa = 0.00022 / rad;
    float hull = seg(q, float2(0, -1.15), float2(0, 1.0)) - mix(0.012, 0.045, smoothstep(1.2, 0.0, abs(q.y)));
    hull = min(hull, length(q * float2(1, 0.55) - float2(0, 0.06)) - 0.095);
    // Hoops seen at an angle. The large one has a piece missing.
    float2 e = float2(q.x, (q.y - 0.12) / 0.30);
    float ang = atan2(e.y, e.x);
    float hoop = abs(length(e) - 0.72) * mix(1.0, 0.36, abs(sin(ang))) - 0.026;
    if (ang > 0.35 && ang < 1.25 + 0.08 * sin(q.x * 60)) hoop = 1;
    float2 f = float2(q.x, (q.y + 0.62) / 0.30);
    float small = abs(length(f) - 0.30) * mix(1.0, 0.36, abs(sin(atan2(f.y, f.x)))) - 0.018;
    float spoke = min(seg(q, float2(-0.72, 0.12), float2(0.72, 0.12)), seg(q, float2(-0.30, -0.62), float2(0.30, -0.62))) - 0.007;
    float sail = 1;
    for (int k = -1; k <= 1; k += 2) {
        float2 s = float2(q.x * k, q.y - 0.72);
        float edge = 0.50 - 0.10 * step(0.5, fract(s.y * 9 + k * 0.3)) * step(0.0, float(k));
        sail = min(sail, max(max(0.07 - s.x, s.x - edge), abs(s.y + s.x * 0.25) - 0.13));
    }
    float body = min(min(hull, hoop), min(small, spoke));
    float cover = smoothstep(aa, -aa, min(body, sail));
    float light = 0.35 + 0.65 * smoothstep(0.7, -0.7, q.x + 0.5 * q.y);
    float panel = 0.75 + 0.35 * step(0.35, fract(q.y * 14)) * step(0.2, fract(q.x * 11));
    float3 col = (sail < body ? float3(0.30, 0.42, 0.85) : float3(1.0, 0.90, 0.76)) * light * panel * 1.25;
    // A few windows are still lit.
    if (hoop < 0 || hull < 0) {
        float2 cell = floor(q * 34);
        if (h01(int3(int2(cell), 77)) > 0.90) col += float3(1.0, 0.55, 0.18) * 5 * smoothstep(0.45, 0.15, length(fract(q * 34) - 0.5));
    }
    return float4(col, cover);
}
constexpr sampler skyS(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge);
static float3 skyColor(float3 d, texture2d<float> sky, bool sharp, constant Uniforms &U) {
    float3 tint = U.groundTint.rgb;
    if (U.day > 0) {
        d = normalize(float3(d.x, max(d.y, 0.0), d.z));
        float3 a = sky.sample(skyS, uvFromDir(d), level(sharp ? 0.0 : 5.0)).rgb;
        if (!sharp) return a * tint;
        // Moons and station by day: pale shapes, slightly brighter than the blue behind them.
        float clear = smoothstep(0.62, 0.34, a.r) * (1 - U.burn);
        float4 m = moon(d, normalize(float3(0.30, 0.375, -1)), 0.0185, U.keyDir.xyz, float3(0.30, 0.29, 0.27));
        a += m.rgb * m.a * 0.30 * clear;
        m = moon(d, normalize(float3(0.425, 0.315, -1)), 0.0080, U.keyDir.xyz, float3(0.28, 0.29, 0.30));
        a += m.rgb * m.a * 0.30 * clear;
        m = station(d, normalize(float3(-0.17, 0.40, -1)), 0.030);
        a += min(m.rgb, 1.2) * m.a * 0.17 * clear * (U.valley > 0 || U.desert > 0 || U.pad0 > 0 ? 0 : 1);
        float s = dot(d, U.keyDir.xyz);
        return a + U.keyColor.rgb * 26 * smoothstep(0.99955, 0.99985, s);
    }
    d.y = max(d.y, 0.0);
    float3 a = sky.sample(skyS, uvFromDir(normalize(d)), level(sharp ? 0.0 : 5.0)).rgb;
    // Artistic choice: the aurora lights the ground more strongly than it really would.
    if (!sharp) a *= tint;
    if (sharp) {
        a += stars(d, U.milky > 0) / (1 + 5 * dot(a, float3(0.25, 0.6, 0.15)));
        if (U.milky > 0) return a;                              // a moonless night
        float4 m = moon(d, normalize(float3(-0.60, 0.40, -1)), 0.0165, float3(-0.35, -0.45, -0.25), float3(1.0, 0.93, 0.82));
        a = mix(a, m.rgb + a, m.a);
        m = moon(d, normalize(float3(-0.71, 0.345, -1)), 0.0070, float3(-0.35, -0.45, -0.25), float3(0.75, 0.88, 1.0));
        a = mix(a, m.rgb + a, m.a);
        m = station(d, normalize(float3(0.27, 0.350, -0.98)), 0.034);
        a = mix(a, m.rgb + a * 0.15, m.a);
    }
    return a;
}

// ---------- surfaces ----------
static float3 bump(float3 p, float3 n, float scale, float amount, int oct) {
    float e = 0.02 / scale; float3 q = p * scale; float es = e * scale;
    float b = fbm(q, oct);
    float3 g = float3(fbm(q + float3(es, 0, 0), oct), fbm(q + float3(0, es, 0), oct), fbm(q + float3(0, 0, es), oct)) - b;
    g /= es; g -= n * dot(g, n);
    return normalize(n - g * amount);
}
struct Surf { float3 albedo, n, emit; float translucent; int mat; bool snowy; float gloss, rough; };

static void rockLook(float3 p, thread Surf &s, float dist, float scale) {
    float3 q = p * scale;
    float strata = vnoise(float3(q.x * 0.05, q.y * 0.35 + 2.2 * fbm(q * 0.04, 3), q.z * 0.05));
    float grain = fbm(q * 1.7, 5);
    float3 c = mix(float3(0.075, 0.08, 0.095), float3(0.20, 0.175, 0.16), saturate(0.5 + 0.55 * strata));
    c *= 0.8 + 0.7 * grain;
    s.albedo = clamp(c, 0.02, 0.5);
    s.n = bump(p, s.n, 0.16 * scale, 0.75, 5);
    if (dist < 400) s.n = bump(p, s.n, 3.0 * scale, 0.35, 4);
}
static void snowLook(float3 p, thread Surf &s, float dist) {
    s.albedo = float3(0.86, 0.90, 0.95); s.snowy = true;
    if (dist < 60) s.n = bump(p, s.n, 22, 0.10, 3);
    if (dist < 400) s.n = bump(p, s.n, 1.6, 0.05, 3);
}

static void sandLook(float3 p, thread Surf &s, float dist) {
    float tone = fbm(p * 0.35, 4), fine = vnoise(p * 90);
    s.albedo = float3(0.80, 0.685, 0.50) * (1 + 0.10 * tone + 0.10 * fine);
    float speck = h01(int3(floor(p * 55)));
    if (dist < 40 && speck > 0.996) s.albedo = mix(float3(0.9, 0.86, 0.8), float3(0.35, 0.24, 0.18), h01(int3(floor(p * 55)) + 9));
    if (dist < 70) s.n = bump(p, s.n, 14, 0.10, 3);
    float wet = smoothstep(0.34, 0.12, p.y + 0.10 * vnoise(float3(p.x * 0.5, 1, p.z * 0.5)));
    s.albedo *= mix(float3(1), float3(0.50, 0.46, 0.42), wet);
    s.gloss = wet * 0.8; s.rough = 0.05;
    s.n = normalize(mix(s.n, float3(0, 1, 0), wet * 0.6));
}
// The old trail. Must match Beach.trail in BeachScene.swift.
static float trailDist(float2 p) {
    float t = -p.y;
    if (t < 16 || t > 190) return 1000;
    float b = max(0.0, t - 132), e = (t - 16) / 22;
    return min(abs(p.x - (0.300 * t + 1.5 * sin(t * 0.055) + 0.010 * b * b - 7 * exp(-e * e))) / sqrt(1 + pow(0.3 + 0.02 * b, 2.0)), max(0.0, length(p - float2(38, -128)) - 9) * 0.35 + 0.7);
}
// Ground for the daytime island. biome 1 is mesa rock, 0 is everything else.
static void islandLook(float3 p, float3 n, float biome, thread Surf &s, float dist, thread uint &seed) {
    float wob = fbm(p * 0.02, 4);
    if (biome > 0.6) {
        float band = vnoise(float3(p.x * 0.0015, p.y * 0.055 + wob * 0.8, p.z * 0.0015));
        float3 c = mix(float3(0.50, 0.150, 0.062), float3(0.78, 0.36, 0.17), saturate(0.5 + 0.7 * band));
        s.albedo = c * (0.9 + 0.5 * fbm(p * 0.09, 4)); s.n = bump(p, n, 0.035, 1.1, 5); return;
    }
    float tr = trailDist(p.xz) + 0.5 * fbm(p * 0.9, 3);
    if (tr < 1.25 * smoothstep(0.5, 1.6, p.y) && p.y > 0.6) {
        s.albedo = mix(float3(0.34, 0.23, 0.13), float3(0.60, 0.46, 0.30), saturate(0.5 + fbm(p * 1.7, 4))); s.n = bump(p, n, 5, 0.25, 3); return;
    }
    if (p.y < 3.0 + wob * 2 && n.y > 0.6) { sandLook(p, s, dist); return; }
    float snow = smoothstep(1150.0, 1420.0, p.y + 260 * wob) * smoothstep(0.42, 0.55, n.y + 0.2 * wob);
    if (rnd(seed) < snow) { s.albedo = float3(0.88, 0.91, 0.95); s.n = bump(p, n, 0.03, 0.25, 4); return; }
    float green = smoothstep(0.62, 0.74, n.y + 0.25 * wob) * smoothstep(1350.0, 900.0, p.y + 200 * wob);
    if (rnd(seed) < green) { s.albedo = mix(float3(0.045, 0.115, 0.022), float3(0.16, 0.23, 0.05), saturate(0.5 + wob)) * (0.85 + 0.5 * vnoise(p * 1.3)); s.n = bump(p, n, 0.5, 0.4, 3); }
    else { rockLook(p, s, dist, 1.0); s.albedo *= float3(1.75, 1.6, 1.4); }
}
// Must match the functions in ValleyScene.swift.
static float valleyCenter(float t) { return 10 * sin(t / 70) + 14 * sin(t / 190 + 1); }
static float valleyFloor(float t) { return 60 - 0.018 * min(t, 1900.0); }
static void valleyLook(float3 p, float3 n, float biome, thread Surf &s, float dist, float burn, thread uint &seed) {
    float t = -p.z, up = p.y - valleyFloor(t), wob = fbm(p * 0.03, 4);
    if (biome + 0.35 * wob > 0.5) { islandLook(p, n, 1.0, s, dist, seed); return; }
    float trail = abs(p.x - valleyCenter(t) - 7 - 3.5 * sin(t / 31 + 0.5)) + 0.7 * fbm(p * 1.1, 4);
    bool scorched = burn > 0 && up + 30 * vnoise(float3(p.x / 60, 9, p.z / 60)) < 178 + 14 * wob && t < 1300;
    float soil = fbm(p * 1.9, 5);
    if (up < -0.30) {                                           // stream bed
        float peb = h01(int3(floor(p * 9 + 0.4 * vnoise(p * 7))));
        s.albedo = mix(float3(0.17, 0.145, 0.11), float3(0.42, 0.38, 0.31), peb) * (0.85 + 0.5 * soil); s.n = bump(p, n, 7, 0.5, 3);
        if (burn > 0) s.albedo = mix(s.albedo, float3(0.30, 0.25, 0.20), 0.6) * 0.8;
        return;
    }
    if (rnd(seed) > smoothstep(0.58, 0.72, n.y + 0.22 * wob)) { // cliffs
        rockLook(p, s, dist, 1.0); s.albedo *= float3(1.75, 1.62, 1.42);
        float moss = scorched ? 0 : smoothstep(0.0, 0.4, fbm(p * 0.35, 5) + 0.5 * n.y - 0.05);
        s.albedo = mix(s.albedo, float3(0.075, 0.150, 0.025), moss * 0.85);
        if (scorched) s.albedo *= mix(0.30, 0.85, smoothstep(-0.2, 0.4, fbm(p * float3(0.2, 0.05, 0.2), 4)));
        return;
    }
    if (trail < 0.95 && t < 700) { s.albedo = mix(float3(0.20, 0.13, 0.075), float3(0.46, 0.34, 0.21), saturate(0.5 + soil)) * (scorched ? 0.62 : 1.0); s.n = bump(p, n, 5, 0.3, 3); return; }
    if (scorched) {
        float ash = smoothstep(-0.10, 0.35, fbm(p * 0.8 + 3, 5));
        s.albedo = mix(float3(0.022, 0.019, 0.017), float3(0.27, 0.255, 0.24), ash) * (0.85 + 0.6 * soil); s.n = bump(p, n, 4, 0.45, 4);
        float ember = smoothstep(0.16, 0.42, fbm(p * 11.0, 4)) * smoothstep(0.16, 0.50, fbm(p * 0.55 + 9, 4)) * (1 - ash);
        s.emit = float3(1.0, 0.24, 0.025) * 5 * ember;
        return;
    }
    s.albedo = mix(float3(0.050, 0.095, 0.018), float3(0.145, 0.205, 0.042), saturate(0.5 + wob)) * (0.75 + 0.7 * soil);
    s.albedo = mix(s.albedo, float3(0.12, 0.085, 0.045), 0.6 * smoothstep(0.1, 0.4, fbm(p * 0.9 + 4, 4)));
    s.n = bump(p, n, 3, 0.35, 3);
}
static void redRockLook(float3 p, float3 n, thread Surf &s, float dist) {
    float wob = fbm(p * float3(0.012, 0.02, 0.012), 4);
    float y = p.y + 9 * wob;
    float broad = vnoise(float3(3, y * 0.075, 1)), thin = vnoise(float3(p.x * 0.01, y * 0.62, p.z * 0.01)), fine = vnoise(float3(p.x * 0.05, y * 3.1, p.z * 0.05));
    float3 c = mix(float3(0.46, 0.125, 0.050), float3(0.80, 0.355, 0.150), saturate(0.5 + 0.75 * broad + 0.35 * thin));
    c = mix(c, float3(0.86, 0.66, 0.46), smoothstep(0.42, 0.72, thin + 0.35 * broad) * 0.75);
    c = mix(c, float3(0.27, 0.070, 0.040), smoothstep(0.38, 0.70, -thin + 0.2 * fine) * 0.7);
    // Dark mineral streaks running down the steep faces.
    float streak = fbm(float3(p.x * 0.42, p.y * 0.022, p.z * 0.42), 5) * smoothstep(0.75, 0.3, n.y);
    c *= mix(float3(1), float3(0.36, 0.30, 0.31), smoothstep(0.10, 0.42, streak) * 0.75);
    s.albedo = c * (0.92 + 0.35 * fbm(p * 0.8, 4) + 0.10 * fine);
    // Grooves follow the layers.
    float e = 0.05 + dist * 0.0004;
    float g = vnoise(float3(p.x * 0.05, (y + e) * 1.5, p.z * 0.05)) - vnoise(float3(p.x * 0.05, (y - e) * 1.5, p.z * 0.05));
    float3 up = float3(0, 1, 0) - n * n.y;
    s.n = normalize(n - up * clamp(g / (2 * e) * 0.30, -0.9, 0.9));
    s.n = bump(p, s.n, dist < 150 ? 1.6 : 0.22, 0.35, 5);
}
static void desertLook(float3 p, float3 n, thread Surf &s, float dist, thread uint &seed) {
    if (p.z < -5200 && p.y > 90) { islandLook(p, n, 0.0, s, dist, seed); return; }
    if (rnd(seed) > smoothstep(0.76, 0.86, n.y + 0.10 * fbm(p * 0.5, 3))) { redRockLook(p, n, s, dist); return; }
    float tone = fbm(p * 0.10, 4), near = smoothstep(90.0, 20.0, dist);
    s.albedo = mix(float3(0.62, 0.285, 0.130), float3(0.86, 0.52, 0.29), saturate(0.55 + 0.7 * tone)) * (1 + 0.10 * vnoise(p * 80) * near);
    // Wind ripples.
    float2 w = p.xz + 0.8 * float2(vnoise(float3(p.xz * 0.22, 1)), vnoise(float3(p.xz * 0.22, 2)));
    float ph = (w.x * 0.45 + w.y) * 21;
    s.n = normalize(n + float3(0.45, 0, 1) * cos(ph) * 0.17 * near * smoothstep(-0.25, 0.25, vnoise(float3(p.xz * 0.12, 5))));
    s.n = bump(p, s.n, 12, 0.08, 3);
    float wet = smoothstep(0.42, 0.05, p.y + 0.10 * vnoise(float3(p.xz * 0.7, 1))) * smoothstep(75.0, 55.0, length(p.xz - float2(-7, -27)));
    s.albedo *= mix(float3(1), float3(0.42, 0.40, 0.38), wet); s.gloss = wet * 0.7; s.rough = 0.08;
}
static float caustic(float2 p) {
    float2 w = p + 0.35 * float2(vnoise(float3(p * 1.1, 3)), vnoise(float3(p * 1.1, 8)));
    float a = 1 - abs(vnoise(float3(w * 1.5, 1))), b = 1 - abs(vnoise(float3(w * 2.3 + 7, 2)));
    return 0.62 + 2.4 * pow(a * b, 5.0);
}

static float3 cosineDir(float3 n, thread uint &s) {
    float z = rnd(s) * 2 - 1, a = rnd(s) * 2 * M_PI_F, r = sqrt(1 - z * z);
    return normalize(n + float3(r * cos(a), r * sin(a), z) * 0.9995);
}

kernel void trace(texture2d<float, access::read_write> acc [[texture(0)]],
                  texture2d<float> sky [[texture(1)]],
                  constant Uniforms &U [[buffer(0)]],
                  device const Vtx *V [[buffer(1)]], device const uint *I [[buffer(2)]], device const Inst *N [[buffer(3)]],
                  instance_acceleration_structure as [[buffer(4)]],
                  uint2 g [[thread_position_in_grid]]) {
    intersector<triangle_data, instancing> isect, shadow;
    isect.assume_geometry_type(geometry_type::triangle); isect.force_opacity(forced_opacity::opaque);
    shadow.assume_geometry_type(geometry_type::triangle); shadow.force_opacity(forced_opacity::opaque);
    shadow.accept_any_intersection(true);
    float3 total = 0;
    for (uint k = 0; k < U.sampleCount; k++) {
        uint seed = (g.x + g.y * U.width) * 9781u + (U.sampleBase + k) * 26699u + 7u; pcg(seed); pcg(seed);
        // Slightly wider than a pixel, for a clean edge without blur.
        float2 jit = (float2(rnd(seed), rnd(seed)) + float2(rnd(seed), rnd(seed)) - 1) * 0.75 + 0.5;
        float2 ndc = ((float2(g) + jit) / float2(U.width, U.height) * 2 - 1) * float2(U.right.w, -1) * U.fwd.w;
        ray r; r.origin = U.eye.xyz; r.direction = normalize(U.fwd.xyz + U.right.xyz * ndc.x + U.up.xyz * ndc.y);
        r.min_distance = 0.01; r.max_distance = 30000;
        float3 thr = 1, col = 0; bool sharp = true; float travelled = 0; bool under = false; int passes = 0;
        for (int bounce = 0; bounce < 5; bounce++) {
            auto h = isect.intersect(r, as, 3);
            if (U.valley > 0 && sharp && !under) {
                float far = h.type == intersection_type::none ? 6000 : h.distance;
                float toSun = saturate(dot(r.direction, U.keyDir.xyz));
                // Sunbeams: one shadow test at a random point along the view, averaged over many samples.
                float L = min(far, 260.0), bt = rnd(seed) * L;
                ray br(r.origin + r.direction * bt, U.keyDir.xyz, 0.01, 12000);
                if (shadow.intersect(br, as, 1).type == intersection_type::none)
                    col += thr * U.keyColor.rgb * L * (U.burn > 0 ? 0.00045 : 0.00042) * (0.35 + 2.2 * pow(toSun, 5.0));
                if (U.burn > 0) {
                    float reach = min(far, 2600.0), T = 1; float3 glow = 0;
                    for (int i = 0; i < 6; i++) {
                        float a0 = i / 6.0, a1 = (i + 1) / 6.0, s0 = reach * a0 * a0, s1 = reach * a1 * a1;
                        float3 q = r.origin + r.direction * mix(s0, s1, rnd(seed));
                        float w = 0.6 + 1.5 * vnoise(q * float3(0.006, 0.010, 0.006)) + 0.8 * vnoise(q * float3(0.019, 0.03, 0.019) + 4);
                        float k = max(0.05, w) * 0.00105 * exp(-max(0.0, q.y - 60) / 260);
                        float a = 1 - exp(-k * (s1 - s0));
                        glow += T * a * (mix(float3(0.34, 0.165, 0.085), U.horizon.rgb, 0.40) + U.keyColor.rgb * 0.55 * pow(toSun, 8.0)); T *= 1 - a;
                    }
                    col += thr * glow; thr *= T;
                }
            }
            if (h.type == intersection_type::none) { col += thr * skyColor(r.direction, sky, sharp, U); break; }
            float3 p = r.origin + r.direction * h.distance;
            if (under) {
                float3 T = exp(-h.distance * (U.day > 0 ? float3(0.42, 0.040, 0.030) : float3(0.55, 0.16, 0.12)));
                if (U.day > 0) col += thr * (1 - T) * (U.desert > 0 ? 0.30 : 1.0) * mix(float3(0.01, 0.66, 0.66), float3(0.004, 0.20, 0.44), smoothstep(40.0, 420.0, travelled));
                thr *= T;
            }
            Inst in = N[h.instance_id];
            uint3 ix = uint3(I[in.indexBase + h.primitive_id * 3], I[in.indexBase + h.primitive_id * 3 + 1], I[in.indexBase + h.primitive_id * 3 + 2]) + in.vertexBase;
            Vtx a = V[ix.x], b = V[ix.y], c = V[ix.z];
            float2 bc = h.triangle_barycentric_coord;
            float3 ln = float3(a.n) * (1 - bc.x - bc.y) + float3(b.n) * bc.x + float3(c.n) * bc.y;
            float3 lp = float3(a.p) * (1 - bc.x - bc.y) + float3(b.p) * bc.x + float3(c.p) * bc.y;
            // Instances only use rotation about the vertical axis and uniform scale.
            float ca = cos(in.angle), sa = sin(in.angle);
            float3 n = normalize(float3(ln.x * ca + ln.z * sa, ln.y, -ln.x * sa + ln.z * ca));
            if (dot(n, r.direction) > 0) n = -n;
            int mat = int(a.aux); float shade = fract(a.aux) / 0.98;
            travelled += h.distance;

            // Thin air lit by the sky. Keeps far ridges separate from near ones.
            if (sharp && !under) {
                float dens = 1 - exp(-h.distance * (U.day > 0 ? 0.000052 : 0.00004));
                float3 hz = sky.sample(skyS, uvFromDir(normalize(float3(r.direction.x, 0.16, r.direction.z))), level(6.0)).rgb;
                col += thr * hz * dens * (U.day > 0 ? 0.80 : 0.6); thr *= 1 - dens;
            }

            if (mat == 18) {                                    // falling water: thin streaks over gaps
                float st = fbm(float3(lp.x * 2.6 + lp.z * 1.4, lp.y * 0.16, shade * 9), 5) + 0.35 * vnoise(float3(lp.x * 9, lp.y * 0.7, lp.z * 9));
                if (rnd(seed) > smoothstep(-0.28, 0.30, st) * 0.92) { r.origin = p; r.min_distance = 0.003; if (++passes < 40) bounce--; continue; }
            }
            if (mat == 19) {                                    // fire adds light and lets the view through
                float v = lp.y * 0.5;
                float2 sway = float2(vnoise(float3(lp.y * 1.6, in.shade * 40, 1)), vnoise(float3(lp.y * 1.6, in.shade * 40, 7))) * 0.28 * v;
                float rr = length(lp.xz + sway) / (0.52 * (1.04 - pow(v, 0.8)));
                float f = saturate(1.05 - rr * 0.95 - v * 0.45 + 1.1 * fbm(float3(lp.x * 5.1 + lp.z * 2.3, lp.y * 2.1 + in.shade * 40, lp.z * 5.1 - lp.x * 2.3), 5));
                f = f * f * smoothstep(1.0, 0.75, v);
                col += thr * mix(float3(1.0, 0.16, 0.012), float3(1.0, 0.56, 0.14), saturate(f * 1.1)) * f * (sharp ? 1.5 : 6.0);
                r.origin = p; r.min_distance = 0.003; if (++passes < 40) bounce--; continue;
            }
            if (mat == 1) {                                     // lake
                float fade = 1 / (1 + h.distance * 0.012);
                float2 w = p.xz;
                float amp = (0.0045 * fade + 0.0007) * (U.desert > 0 ? 0.45 : 1.0);
                float breeze = 0.35 + 0.9 * smoothstep(-0.1, 0.4, vnoise(float3(w * float2(0.012, 0.03), 5)));
                float2 gr = float2(vnoise(float3(w * float2(0.9, 1.9), 1)), vnoise(float3(w * float2(0.8, 2.3), 2)))
                          + 0.5 * float2(vnoise(float3(w * float2(3.1, 5.3), 3)), vnoise(float3(w * float2(2.7, 6.1), 4)));
                float3 wn = normalize(float3(gr.x * amp * breeze * 0.6, 1, gr.y * amp * breeze));
                bool below = r.direction.y > 0;
                if (below) { r.origin = p; under = false; r.min_distance = 0.002; continue; }
                if (U.day > 0) {
                    // Small wind waves on a calm lagoon, livelier over deep water.
                    ray dr(p - float3(0, 0.001, 0), float3(0, -1, 0), 0.0, 60);
                    auto dh = isect.intersect(dr, as, 1);
                    float deep = dh.type == intersection_type::none ? 60 : dh.distance;
                    float calm = U.desert > 0 ? 0.045 : mix(0.35, 1.0, smoothstep(0.3, 5.0, deep));
                    float2 q = w + 0.5 * vnoise(float3(w * 0.21, 9));
                    float2 sl = 0;
                    for (int i = 0; i < 6; i++) {
                        float f = 0.42 * pow(1.93, float(i)), an = 0.5 + 1.7 * sin(i * 2.4);
                        float2 dd = float2(cos(an), sin(an));
                        float v0 = vnoise(float3(float2(dot(q, dd), dot(q, float2(-dd.y, dd.x)) * 0.35) * f, i * 5.0));
                        float v1 = vnoise(float3(float2(dot(q, dd) + 0.08 / f, dot(q, float2(-dd.y, dd.x)) * 0.35) * f, i * 5.0));
                        sl += dd * (v1 - v0) / 0.08 * 0.040;
                    }
                    wn = normalize(float3(sl.x * calm, 1, sl.y * calm));
                    // Lacy foam where the water thins out over sand and reef.
                    float edge = deep + 0.10 * vnoise(float3(w * 0.45, 3)) + 0.03 * vnoise(float3(w * 2.3, 4));
                    float line = max(smoothstep(0.075, 0.02, edge), 0.85 * smoothstep(0.055, 0.0, abs(edge - 0.21)));
                    line = max(line, 0.55 * smoothstep(0.05, 0.0, abs(edge - 0.42)));
                    float lace = 1 - abs(vnoise(float3(w * 4.5 + 0.6 * vnoise(float3(w * 3, 2)), 6)));
                    float foam = (U.desert > 0 ? 0 : 1) * line * smoothstep(0.74, 1.02, lace + 0.45 * line - 0.12);
                    if (sharp && rnd(seed) < foam) { mat = 16; n = float3(0, 1, 0); }
                }
                if (mat != 16) {
                float cosi = saturate(dot(-r.direction, wn));
                float F = 0.02 + 0.98 * pow(1 - cosi, 5.0);
                if (U.day > 0 && U.desert == 0) F *= 0.62;                       // artistic choice: show more of the water's own color
                r.origin = p; r.min_distance = 0.002;
                if (rnd(seed) < F) { r.direction = reflect(r.direction, wn); r.direction.y = abs(r.direction.y); }
                else { r.direction = refract(r.direction, wn, 1 / 1.333); under = true; }
                r.direction = normalize(r.direction);
                continue;
                }
            }

            Surf s; s.albedo = 0.5; s.n = n; s.emit = 0; s.translucent = 0; s.mat = mat; s.snowy = false; s.gloss = 0; s.rough = 0.1;
            switch (mat) {
            case 0: {
                if (U.desert > 0) { desertLook(p, n, s, travelled, seed); if (p.y < 0) s.gloss = 0; break; }
                if (U.valley > 0) { valleyLook(p, n, shade, s, travelled, U.burn, seed); if (sharp) col += thr * s.emit; break; }
                if (U.day > 0) {
                    islandLook(p, n, shade, s, travelled, seed);
                    if (p.y < 0) { s.albedo = float3(0.80, 0.72, 0.56) * (0.9 + 0.3 * fbm(p * 0.8, 3)); s.gloss = 0;
                        float coral = smoothstep(0.10, 0.28, fbm(float3(p.x, 0, p.z) * 0.07, 4)) * smoothstep(-0.7, -1.8, p.y);
                        s.albedo = mix(s.albedo, float3(0.13, 0.15, 0.10), coral * 0.85); }
                    break;
                }
                float wob = fbm(p * 0.012, 4) * 0.22 + fbm(p * 0.11, 3) * 0.12;
                float cover = smoothstep(0.50, 0.57, n.y + wob + smoothstep(500.0, 1300.0, p.y) * 0.06);
                bool wet = p.y < 0.12 + 0.12 * vnoise(p * 1.4);
                if (!wet && (cover > rnd(seed) || h.distance < 300)) snowLook(p, s, travelled);
                else { rockLook(p, s, travelled, wet ? 4.0 : 1.0); if (wet) s.albedo *= 0.45; }
                break; }
            case 2: s.albedo = mix(float3(0.016, 0.050, 0.034), float3(0.075, 0.135, 0.040), shade) * (0.8 + 0.5 * in.shade); s.translucent = 0.3; break;
            case 3: s.albedo = float3(0.10, 0.07, 0.05) * (0.7 + 0.8 * fbm(lp * float3(22, 3, 22), 3)); s.n = bump(p, n, 14, 0.5, 3); break;
            case 4: snowLook(p, s, travelled); break;
            case 5: {
                if (U.desert > 0) { redRockLook(p + in.shade * 90, n, s, travelled); if (p.y < 0.1) s.albedo *= 0.5; break; }
                float up = n.y + 0.28 * fbm(p * 2.3, 4);
                if (U.day > 0) {
                    rockLook(p + in.shade * 50, s, travelled, 4.0); s.albedo = s.albedo * float3(1.9, 1.75, 1.5);
                    float moss = p.y > 1.5 && U.burn == 0 ? smoothstep(-0.05, 0.35, fbm(p * 1.6, 4) + 0.35 * n.y) : 0;
                    s.albedo = mix(s.albedo, float3(0.10, 0.17, 0.03) * (0.8 + 0.6 * vnoise(p * 30)), moss * 0.85);
                    if (p.y < 0.2) s.albedo *= 0.45;
                }
                else if (up > 0.62 && p.y > 0.12) snowLook(p, s, travelled);
                else { rockLook(p + in.shade * 50, s, travelled, 4.0); if (p.y < 0.10) s.albedo *= 0.4; }
                break; }
            case 6: {
                float g1 = fbm(lp * float3(1.2, 26, 26), 4), g2 = vnoise(lp * float3(3, 90, 90));
                s.albedo = mix(float3(0.075, 0.05, 0.036), float3(0.24, 0.17, 0.12), shade) * (1 + 0.8 * g1 + 0.25 * g2);
                s.n = bump(lp, n, 9, 0.18, 3); s.n = dot(s.n, n) > 0 ? normalize(mix(n, s.n, 0.5)) : n;
                break; }
            case 7: { float fl = 0.75 + 0.35 * vnoise(lp * 3.0); s.emit = U.lampColor.rgb * U.lampColor.w * fl; s.albedo = 0; break; }
            case 9: s.albedo = mix(float3(0.040, 0.125, 0.016), float3(0.195, 0.315, 0.040), shade) * (0.72 + 0.6 * in.shade); s.translucent = 0.75; s.gloss = 0.7; s.rough = 0.28; break;
            case 10: s.albedo = mix(float3(0.045, 0.120, 0.016), float3(0.215, 0.285, 0.045), shade); s.translucent = 0.8; s.gloss = 0.9; s.rough = 0.20; break;
            case 11: s.albedo = mix(float3(0.13, 0.20, 0.045), float3(0.42, 0.38, 0.15), shade); s.translucent = 0.6; break;
            case 12: { float dirt = smoothstep(0.05, 0.5, fbm(lp * 1.7, 5)); s.albedo = mix(float3(0.84, 0.82, 0.76), float3(0.50, 0.44, 0.36), dirt * 0.55); s.gloss = 1.0; s.rough = 0.06; break; }
            case 13: { float worn = smoothstep(0.18, 0.34, fbm(lp * 4.0, 5)); s.albedo = mix(float3(0.84, 0.150, 0.045), float3(0.62, 0.55, 0.48), worn * 0.7); s.gloss = 1.0; s.rough = 0.06; break; }
            case 14: s.albedo = float3(0.015, 0.03, 0.035); s.gloss = 2.2; s.rough = 0.01; break;
            case 15: s.albedo = mix(float3(0.88, 0.05, 0.16), float3(0.98, 0.42, 0.10), shade); s.translucent = 0.6; break;
            case 18: s.albedo = float3(0.88, 0.93, 0.95); s.translucent = 0.6; break;
            case 20: { float cr = fbm(lp * float3(7, 2.5, 7), 4); s.albedo = mix(float3(0.012, 0.011, 0.011), float3(0.10, 0.092, 0.085), smoothstep(0.05, 0.45, cr)); s.n = bump(lp, n, 6, 0.4, 3); s.n = dot(s.n, n) > 0 ? s.n : n;
                float em = smoothstep(0.20, 0.45, fbm(lp * 9.0, 4)) * smoothstep(0.1, 0.45, fbm(p * 0.5, 3)) * smoothstep(3.5, 0.3, lp.y); if (sharp) col += thr * float3(1.0, 0.22, 0.02) * 6 * em; break; }
            case 21: redRockLook(p, n, s, travelled); break;
            case 16: s.albedo = float3(0.90, 0.93, 0.94); break;
            case 17: { float ring = 0.5 + 0.5 * vnoise(float3(0, lp.y * 9, 1)); s.albedo = float3(0.30, 0.245, 0.19) * (0.55 + 0.7 * ring) * (1 + 0.5 * fbm(lp * float3(14, 3, 14), 3)); s.n = bump(lp, n, 7, 0.25, 3); s.n = dot(s.n, n) > 0 ? s.n : n; break; }
            case 8: s.gloss = 0.8; s.albedo = float3(0.06, 0.055, 0.05); break;
            }
            if (mat == 7) { if (sharp) col += thr * s.emit; break; }  // its light on other things is sampled directly
            if (dot(s.n, -r.direction) < 0.02) s.n = normalize(s.n - r.direction * (0.03 + abs(dot(s.n, r.direction))));

            // Sparse ice glints that catch the sky, only close to the camera.
            if (s.snowy && sharp && travelled < 45) {
                int3 cell = int3(floor(p * 150));
                float q = h01(cell);
                if (q > 0.9975) {
                    float3 m = normalize(n + 0.9 * (float3(h01(cell + 11), h01(cell + 23), h01(cell + 37)) * 2 - 1));
                    float3 rd = reflect(r.direction, m);
                    if (rd.y > 0) col += thr * skyColor(rd, sky, false, U) * 1.3;
                }
            }
            float3 org = p + n * (0.0015 + travelled * 2e-5);
            if (s.gloss > 0 && U.day > 0) {                      // a clear or wet coat over the base color
                float F = s.gloss * (0.04 + 0.96 * pow(1 - saturate(dot(-r.direction, s.n)), 5.0));
                if (rnd(seed) < min(F, 0.9)) {
                    float3 m = normalize(s.n + s.rough * (float3(rnd(seed), rnd(seed), rnd(seed)) * 2 - 1));
                    float3 rd = reflect(r.direction, m);
                    if (dot(rd, n) < 0) rd = reflect(rd, n);
                    float hl = pow(saturate(dot(rd, U.keyDir.xyz)), 2 / (s.rough * s.rough + 0.0004));
                    if (hl > 0.01) {
                        ray sr(org, U.keyDir.xyz, 0.001, 12000);
                        if (shadow.intersect(sr, as, 1).type == intersection_type::none) col += thr * U.keyColor.rgb * hl * min(0.8 / (s.rough * s.rough + 0.01), 12.0);
                    }
                    r.origin = org; r.direction = rd; r.min_distance = 0.001; sharp = false; continue;
                }
            }
            thr *= s.albedo;

            // Moonlight.
            {
                float3 L = normalize(U.keyDir.xyz + 0.012 * (float3(rnd(seed), rnd(seed), rnd(seed)) * 2 - 1));
                float nl = dot(s.n, L);
                float lit = nl > 0 ? nl : -nl * s.translucent;
                if (lit > 0) {
                    ray sr(org + (nl < 0 ? -n * 0.004 : 0), L, 0.001, 12000);
                    if (shadow.intersect(sr, as, 1).type == intersection_type::none)
                        col += thr * U.keyColor.rgb * lit * (nl < 0 ? float3(1.35, 1.25, 0.6) : float3(1)) * (U.day > 0 && (p.y < 0 || under) ? caustic(p.xz) : 1.0);
                }
            }
            // Lamp in the window, sampled as a small area light.
            if (U.lampPos.w > 0) {
                float3 lp2 = U.lampPos.xyz + float3(U.lampDir.z, 0, -U.lampDir.x) * ((rnd(seed) - 0.5) * 1.2) + float3(0, (rnd(seed) - 0.5) * 1.1, 0);
                float3 to = lp2 - p; float d2 = dot(to, to);
                if (d2 < 120 * 120) {
                    float dl = sqrt(d2); float3 L = to / dl;
                    float facing = saturate(dot(-L, U.lampDir.xyz) + (U.desert > 0 ? 1.0 : 0.12));
                    float nl = saturate(dot(s.n, L));
                    if (nl * facing > 0) {
                        ray sr(org, L, 0.001, dl - 0.05);
                        if (shadow.intersect(sr, as, 1).type == intersection_type::none)
                            col += thr * U.lampColor.rgb * U.lampPos.w * nl * facing / (d2 + 0.4);
                    }
                }
            }
            sharp = false; under = under && p.y < 0;
            r.origin = org; r.direction = cosineDir(s.n, seed); r.min_distance = 0.001;
            if (dot(r.direction, n) < 0) { if (s.translucent > 0) r.origin = p - n * 0.003; else r.direction = reflect(r.direction, n); }
            if (bounce >= 2) { float q = clamp(max3(thr.x, thr.y, thr.z), 0.05, 0.95); if (rnd(seed) > q) break; thr /= q; }
        }
        total += min(col, 40.0);
    }
    float4 prev = U.sampleBase == 0 ? 0 : acc.read(g);
    acc.write(prev + float4(total, U.sampleCount), g);
}

// ---------- finishing ----------
kernel void resolve(texture2d<float> acc [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], uint2 g [[thread_position_in_grid]]) {
    float4 a = acc.read(g); out.write(float4(a.rgb / a.a, 1), g);
}
kernel void grade(texture2d<float> src [[texture(0)]], texture2d<float> b0 [[texture(1)]], texture2d<float> b1 [[texture(2)]], texture2d<float> b2 [[texture(3)]],
                  texture2d<float, access::write> out [[texture(4)]], constant Uniforms &U [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
    float3 c = src.read(g).rgb;
    float3 glow = b0.read(g).rgb * 0.5 + b1.read(g).rgb * 0.3 + b2.read(g).rgb * 0.2;
    c = mix(c, glow, U.bloom) * U.exposure;
    // Contrast around middle grey, on brightness only so colors stay clean.
    float l = max(dot(c, float3(0.229, 0.692, 0.079)), 1e-5);
    c *= pow(l / 0.18, U.contrast);
    l = dot(c, float3(0.229, 0.692, 0.079));
    c = max(l + (c - l) * 1.14, 0.0);
    // Roll off towards the display's peak. Very bright tones lose a little color.
    float m = max3(c.r, c.g, c.b) + 1e-6;
    float t = U.peak * (1 - exp(-m / U.peak));
    float3 hue = c / m;
    c = mix(hue, float3(1), 0.55 * smoothstep(0.9, 5.0, m / U.peak)) * t;
    out.write(float4(c, 1), g);
}
