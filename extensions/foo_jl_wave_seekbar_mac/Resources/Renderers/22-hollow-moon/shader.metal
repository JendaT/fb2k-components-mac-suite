// Hollow Moon: the hollow is the envelope. Behind it lies space, around it ribbed vaults with tracery cut from a pseudo-Kleinian set.
// Lengths are units of `unitPx`; the picture's middle is y = 0. A ray keeps its x: y = py * (1 + PERSP * z), z = 0 at the cut.
#define PERSP 1.0
#define ROWS 5.0                                                                  // of prof
#define BLK 16

constexpr sampler smpGas(filter::linear, mip_filter::linear, s_address::repeat, t_address::mirrored_repeat);
inline float unitPx(constant U& u) { return max(min(u.h * 0.5, u.w * 0.3), 1.0); }
inline float halfH(constant U& u) { return u.h * 0.5 / unitPx(u); }

// ---------------------------------------------------------------- setup
// job: 0 signature, 1 dirty, 2 first block of this frame, 3 end of it, 4 blocks finished, 5 1/peak level, 6 samples a pixel
kernel void plan(constant U& u [[buffer(0)]], device float* job [[buffer(8)]], texture2d<float> track [[texture(0)]], uint i [[thread_position_in_grid]]) {
    if (i) return;
    float sig = 1 + u.w * 1.37 + u.h * 7.1 + u.scale * 0.77 + u.p0 * 91.3 + u.p1 * 23.9;
    bool dirty = job[0] != sig;
    job[1] = dirty ? 1 : 0;
    int total = int(ceil(u.w / BLK)) * int(ceil(u.h / BLK));
    if (dirty) {
        job[0] = sig; job[4] = 0; job[6] = u.w * u.h <= 1.9e6 ? 4 : 1;
        uint hist[64]; for (int k = 0; k < 64; ++k) hist[k] = 0;
        uint n = 0;
        for (uint x = 0; x < 4096; x += 4) {
            float m = 0;
            for (uint j = 0; j < 4; ++j) { float4 l = track.read(uint2(x + j, 0)), r = track.read(uint2(x + j, 1)); m = max(m, max(max(-l.x, l.y), max(-r.x, r.y))); }
            if (m > 0.004) { hist[min(63u, uint(m * 64))]++; n++; }
        }
        uint c = 0; int k = 0; for (; k < 63; ++k) { c += hist[k]; if (c >= n * 95 / 100) break; }
        job[5] = 1 / max(0.06, (k + 1) / 64.0);
    }
    job[2] = job[4];
    if (!dirty) job[4] = min(float(total), job[4] + (job[6] > 1 ? 192 : 512));    // the first frame has the tables and the coarse picture to do
    job[3] = job[4];
}

inline float broad(constant U& u) { return mix(2.8, 1.0, smoothstep(30.0, 110.0, unitPx(u) * 2 / u.scale)); }   // low strips get fewer, wider forms
inline float bayUnits(constant U& u) { return 1.25 * u.p0 * broad(u) * mix(1.0, 1.5, saturate((halfH(u) - 1) / 1.5)); }
inline float peakAt(texture2d<float> track, float col, int side) {
    float4 l = track.read(uint2(clamp(int(col), 0, 4095), side)); return max(-l.x, l.y);
}
inline float4 radii(constant U& u) {                                              // of the four smoothings, in track columns
    float un = unitPx(u), k = 4096 / u.w; return float4(max(2.0 * u.scale * clamp(3 * u.h / u.w, 1.0, 2.5) * k, 1.5), max(float3(0.06, 0.13, 0.30) * un * k * broad(u), 2.0));
}
// The peak level, and its maximum over three widths around each column
kernel void widen(constant U& u [[buffer(0)]], const device float* job [[buffer(8)]], texture2d<float> track [[texture(0)]], texture2d<float, access::write> wide [[texture(8)]], uint2 id [[thread_position_in_grid]]) {
    if (job[1] < 0.5) return;
    float4 R = radii(u), o = 0; o.x = peakAt(track, id.x, id.y);
    for (int k = 1; k < 4; ++k) { int n = clamp(int(ceil(R[k])), 1, 96); float m = 0; for (int i = -n; i <= n; ++i) m = max(m, peakAt(track, id.x + i * R[k] / n, id.y)); o[k] = m; }
    wide.write(o, id);
}
inline float reach(float v, float hh) { v = v < 0.85 ? v : 0.85 + 0.3 * (1 - exp(-(v - 0.85) / 0.3)); return hh * (0.016 + 0.66 * v); }
// Ribs stand at the section borders, but for those that would leave a bay too narrow; between them at uneven distances.
// Returns middle and half-width in units, seed, energy of the section
inline float4 bayAt(constant U& u, const device float4* segs, float X) {
    float all = u.w / unitPx(u), want = min(bayUnits(u), all), a = 0, b = all, en = 0.5; int n = clamp(int(u.segCount), 0, 64); uint at = 0;
    for (int i = 0; i < n; ++i) {
        float s = segs[i].y * all; if (s - a < want * 0.7 || all - s < want * 0.7) continue;
        if (s <= X) { a = s; at = i + 1; } else { b = s; break; }
    }
    float cnt = clamp(round((b - a) / want), 1.0, 4096.0), bw = max((b - a) / cnt, 1e-3), g = (X - a) / bw; int c = clamp(int(g), 0, int(cnt) - 1);
    float e0 = 0, e1 = 0;
    for (int t = 0; t < 3; ++t) {                                                    // the ribs left and right of X, each moved by up to a sixth of a bay
        int k = clamp(c - 1 + t, 0, int(cnt) - 1);
        e0 = k > 0 ? k + 0.34 * (hash1(uint(k) * 31u + at * 977u) - 0.5) : 0.0; e1 = k + 1 < int(cnt) ? k + 1 + 0.34 * (hash1(uint(k + 1) * 31u + at * 977u) - 0.5) : cnt;
        if (g < e1) { c = k; break; }
    }
    float mid = a + (e0 + e1) * 0.5 * bw;
    for (int i = 0; i < n; ++i) if (mid >= segs[i].x * all && mid < segs[i].y * all) en = segs[i].w;
    return float4(mid, max((e1 - e0) * 0.5 * bw, 1e-3), hash1(uint(c) * 131u + at * 577u + 5u), en);
}
// prof rows 0, 1 (L up, R down): half-height of the hollow, the envelope itself and three soft ones that never lie below it.
// Row 2: the bay a column stands in, see bayAt. Row 3: harmony colour angle as cos, sin, its strength, loudness. Row 4: height of the bay's vault, up and down.
kernel void profile(constant U& u [[buffer(0)]], const device float* job [[buffer(8)]], const device float4* segs [[buffer(5)]], texture2d<float> track [[texture(0)]],
                    texture2d<float, access::write> prof [[texture(8)]], texture2d<float> wide [[texture(9)]], uint2 id [[thread_position_in_grid]]) {
    if (job[1] < 0.5) return;
    float un = unitPx(u), perPx = 4096 / u.w, hh = halfH(u);
    if (id.y < 2) {
        float4 R = radii(u), o = 0;
        for (int k = 0; k < 4; ++k) {
            float s = 0, w = 0, m = 0; int n = clamp(int(ceil(R[k])), 2, 96);
            for (int j = -n; j <= n; ++j) {
                float a = float(j) / n, g = 1 - a * a, v = wide.read(uint2(clamp(int(id.x + a * R[k]), 0, 4095), id.y))[k];
                m = max(m, v * g); g *= g; s += g * v; w += g;
            }
            o[k] = reach((k == 0 ? mix(s / w, m, 0.6) : s / w) * job[5], hh);
        }
        prof.write(o, id); return;
    }
    if (id.y == 2 || id.y == 4) {
        float4 b = bayAt(u, segs, (id.x + 0.5) / 4096 * u.w / un);
        if (id.y == 2) { prof.write(b, id); return; }
        float2 m = 0;                                                                // a vault rises with the loudest place under it
        for (int i = 0; i < 64; ++i) { float x = b.x + b.y * ((i + 0.5) / 32 - 1) * 0.85; uint c = uint(clamp(int(x * un * perPx), 0, 4095)); m = max(m, float2(wide.read(uint2(c, 0)).y, wide.read(uint2(c, 1)).y)); }
        m = float2(reach(m.x * job[5], hh), reach(m.y * job[5], hh));
        prof.write(float4(clamp(m + 0.75 * hh, 0.86 * hh, 1.32 * hh), 0, 0), id); return;
    }
    float4 s = 0; float w = 0, R = 0.6 * un * perPx; int n = clamp(int(R), 4, 160);
    for (int j = -n; j <= n; ++j) {
        float g = 1 - abs(j) / (n + 1.0); uint c = uint(clamp(int(id.x + float(j) / n * R), 0, 4095));
        float4 q = track.read(uint2(c, 4)); s += g * float4(q.xy * (0.1 + q.z), q.z, track.read(uint2(c, 2)).w); w += g;
    }
    prof.write(s / w, id);
}

// ---------------------------------------------------------------- the architecture
// A hall of many aisles, one a bay. Rays keep their x, so an aisle is a vault H(x) that runs straight away from the viewer: on a ray at v (distance from
// the picture's middle) it is met at 1 + PERSP * z = H / v. Shafts, arches and ribs have exact formulas; only the tracery is marched.
struct Vault { float b, spring, squash, R, shaft, rib, seed, seed2, dz, screen; };
inline Vault vaultOf(constant U& u, float4 bay, float A, bool top) {
    Vault q; q.b = bay.y; q.seed = fract(bay.z * 7.31 + (top ? 0.37 : 0.0)); q.seed2 = fract(q.seed * 23.7);
    float wide = min(broad(u), 1.8);
    q.R = 1.35 + 0.7 * fract(bay.z * 5.9 + bay.w * 1.7);                             // 1 is round, more is more pointed
    q.shaft = min(0.040 * wide, q.b * 0.12); q.rib = min(0.105 * wide, q.b * 0.22);
    float r = q.b * sqrt(2 * q.R - 1), most = max(A * 0.52, 0.2); q.squash = max(r / most, 1.0); q.spring = A - r / q.squash;
    q.dz = 1.0 / PERSP * mix(1.0, 1.3, saturate(wide - 1)); float loud = 0.15 + 0.5 * saturate(bay.w); q.screen = q.seed2 < loud ? 1 : (q.seed2 < loud + 0.3 ? 2 : 0); return q;
}
// A vault's cross-section: two circles about centres on the springing line, upright below it. d: distance inwards, s: way along it from the crown, g: where d grows
struct Arc { float d, s; float2 g; };
inline Arc arcAt(Vault q, float bx, float y) {
    float x = abs(bx), sg = bx < 0 ? -1.0 : 1.0, c = (q.R - 1) * q.b, top = acos(clamp((q.R - 1) / q.R, 0.0, 1.0)); y = (y - q.spring) * q.squash; Arc a;
    if (y <= 0) { a.d = q.b - x; a.s = sg * (q.R * q.b * top - y); a.g = float2(-sg, 0); }
    else { float2 p = float2(x + c, y); float l = max(length(p), 1e-5); a.d = q.R * q.b - l; a.s = sg * q.R * q.b * (top - atan2(p.y, p.x)); a.g = -float2(sg * p.x, p.y) / l; }
    return a;
}
inline float vaultH(Vault q, float bx, float in) {                                   // its height above bx, `in` further inwards
    float w = abs(bx) + (q.R - 1) * q.b, r = q.R * q.b - in; return abs(bx) >= q.b - in ? 0.0 : q.spring + sqrt(max(r * r - w * w, 0.0)) / q.squash;
}

// Pseudo-Kleinian: box fold, then scaling by a sphere, iterated; closed by a plane. Lace of rosettes on a square grid, 2 * c apart
struct Hit { float d, trap, trap2; };
struct Fold { float3 c; float size, sc, most; float2 rot; int n; };
inline Hit kleinian(float3 p, thread const Fold& F) {                                // p in the fractal's units, distance in the picture's
    p.xy = float2(F.rot.x * p.x - F.rot.y * p.y, F.rot.y * p.x + F.rot.x * p.y);
    float2 per = 2 * F.c.yz; p.yz = abs(p.yz - per * round(p.yz / per));             // mirrored cells
    float dr = 1, t1 = 9, t2 = 9;
    for (int i = 0; i < F.n && dr < F.most; ++i) {                                  // `most`: finer than the pixel is only noise
        p = 2 * clamp(p, -F.c, F.c) - p;
        float r2 = max(dot(p, p), 1e-5), k = max(F.size / r2, 1.0);
        p *= k; dr *= k; t1 = min(t1, r2); t2 = min(t2, abs(p.x) + 0.3 * abs(p.y));
    }
    Hit h; h.d = 0.5 * abs(p.z) / dr / F.sc; h.trap = t1; h.trap2 = t2; return h;
}

struct Srf { float deep, ao, t1, t2, rib, lamp; float3 n; };                         // deep: 1 - 1 / (1 + PERSP * z)
#define FAR 0.84
// Tracery that faces the viewer, `high` thick. p: across, along, 0 in the picture's units; false where the ray goes through
inline bool lace(thread Srf& s, thread const Fold& F, float2 at, float2 gx, float2 gy, float high, float foot) {
    float3 p = float3(at * F.sc, 0.27); float t = 0; Hit h; bool hit = false;
    for (int i = 0; i < 48; ++i) {
        h = kleinian(p + float3(0, 0, t * F.sc), F); if (h.d < foot * 0.4) { hit = true; break; }
        t += max(h.d * 0.7, foot * 0.3); if (t >= high) break;
    }
    if (!hit) return false;
    float3 o = p + float3(0, 0, t * F.sc); float ex = max(foot, 0.002) * F.sc; float2 E = float2(ex, 0);
    float3 g = float3(kleinian(o + E.xyy, F).d - kleinian(o - E.xyy, F).d, kleinian(o + E.yxy, F).d - kleinian(o - E.yxy, F).d, kleinian(o + E.yyx, F).d - kleinian(o - E.yyx, F).d);
    if (t <= 0) g = float3(0, 0, -1);
    float l = length(g); g = l > 1e-9 ? g / l : float3(0, 0, -1); if (g.z > 0) g.z = -g.z;
    float oc = 0, w = 1; for (int i = 1; i <= 3; ++i) { float r = 0.012 * i * i + foot; oc += w * max(0.0, r - max(kleinian(o + g * r * F.sc, F).d, 0.0)) / r; w *= 0.7; }
    s.ao = (0.30 + 0.70 * saturate(1 - oc * 0.30)) * (1 - 0.30 * saturate(t / max(high, 1e-3))); s.t1 = 0.45 + 0.55 * saturate(sqrt(h.trap)); s.t2 = saturate(h.trap2); s.rib = 0.75;
    s.n = normalize(float3(gx * g.x + gy * g.y, g.z - 0.15)); return true;
}
inline Srf stone(constant U& u, Vault q, float edge, float slope, float bx, float v, float foot) {
    Srf s; s.deep = 0; s.t1 = 0.8; s.t2 = 0.6; s.rib = 0; s.lamp = 0; s.ao = 1; s.n = float3(0, 0, -1);
    v = max(v, 1e-3); float side = q.b - abs(bx), sg = bx < 0 ? -1.0 : 1.0, frame = v - edge, wd = 0.035 * min(broad(u), 1.6);
    if (side < q.shaft) {                                                            // a shaft from the picture's edge to the window, with a capital where the arch springs
        float f = side / q.shaft, c = sqrt(max(1 - f * f, 0.0)), ring = (v - q.spring) / 0.03; float cap = abs(ring) < 1.6 ? 1.0 : 0.0;
        s.n = normalize(float3(-sg * f, cap * 0.8 * sin(ring * 3.9), -max(c, 0.02))); s.rib = 1; s.ao = (0.45 + 0.55 * c) * (1 - 0.35 * cap * (0.5 + 0.5 * cos(ring * 3.9))); return s;
    }
    float bi = q.b - q.shaft, hin = abs(bx) > bi - q.rib ? 0.0 : vaultH(q, bx, q.rib + q.shaft), H = vaultH(q, bx, q.shaft);
    float k = max(ceil((hin / v - 1) / (PERSP * q.dz)), 0.0), dk = 1 / (1 + PERSP * q.dz * k);       // the first arch across the aisle that this ray does not pass below
    Arc a = arcAt(q, bx, v / dk); a.d -= q.shaft;
    float cell = max(H * PERSP * q.dz / foot, 1.0), far = min(FAR, 1 - sqrt(5 / cell)), dv = min(v / H, 1.0);      // an aisle is dv * dv * cell pixels long here: below five it is lost in haze
    Fold F; F.c = float3(0.92, 0.92, 0.80 + 0.18 * q.seed2); F.size = 1.06 + 0.30 * u.p1 + 0.16 * (fract(q.seed * 41.3) - 0.5); F.n = unitPx(u) * 2 < 100 * u.scale ? 5 : 8; F.rot = fract(q.seed * 17.3) < 0.3 ? float2(0.70710678) : float2(1, 0);
    if (k > 0 && q.screen > 0.5) {                                                   // a pierced screen in the first arch, with the aisle behind it
        F.sc = q.screen > 1.5 ? 1.84 / (bi - q.rib) : max(0.92 / (bi - q.rib) * 0.8, 1.7 / min(halfH(u), 1.6)); F.most = 0.9 / (foot * F.sc);
        if (q.screen > 1.5) F.rot = float2(1, 0);
        float2 at = float2(bx - (q.screen > 1.5 ? 0.92 / F.sc : 0.0), v - 0.66 * halfH(u)); Srf l = s;
        if (lace(l, F, at, float2(1, 0), float2(0, 1), 0.5 / F.sc, foot)) { l.deep = 0.30; return l; }
    }
    if (a.d >= 0 && 1 - dk < far) {
        float f = 1 - a.d / q.rib; s.deep = 1 - dk;                                  // 1 at the vault, 0 at the free edge
        if (f < 0.42) { float g = f / 0.21 - 1, c = sqrt(max(1 - g * g, 0.0)); s.n = normalize(float3(-a.g * g, -max(c, 0.05))); s.rib = 1; s.ao = 0.45 + 0.55 * c; return s; }
        if (f > 0.86) { float g = (f - 0.93) / 0.07, c = sqrt(max(1 - g * g, 0.0)); s.n = normalize(float3(-a.g * g, -max(c, 0.05))); s.rib = 0.8; s.ao = 0.35 + 0.5 * c; return s; }
        float pitch = max(q.rib * 0.62, 5 * foot / dk), c = a.s / pitch, i = round(c); float2 m = float2(abs(c - i) * pitch / (q.rib * 0.13), abs(f - 0.64) / 0.13);   // small lit openings in the arch
        float soft = clamp(foot / dk * 0.7 / (q.rib * 0.13), 0.15, 1.0), on = 1 - smoothstep(1 - soft, 1 + soft, max(m.x, m.y));
        s.lamp = on * (0.25 + 0.75 * step(0.3, hash1(uint(int(i) + 4096) * 71u + uint(k) * 977u + uint(q.seed * 65536)))); s.t1 = 0.5; s.t2 = 0.45; s.rib = 0.3;
        s.ao = 0.75 * smoothstep(0.40, 0.52, f) * (1 - 0.5 * smoothstep(1.8, 1.0, max(m.x, m.y)) * (1 - on)); return s;
    }
    if (v >= H) {                                                                    // the front of the hall, between two arches
        F.sc = 2.4 / q.b; F.most = 0.7 / (foot * F.sc); float base = 0.25 + 0.75 * smoothstep(0.0, 0.05, -a.d) * smoothstep(0.0, 0.04, side - q.shaft);
        if (lace(s, F, float2(side - 0.13 * q.b, v - q.spring - 0.55 * (H - q.spring) - 0.3 * q.b), float2(-sg, 0), float2(0, 1), 0.5 / F.sc, foot)) { s.ao *= 0.4 + 0.6 * base; return s; }
        s.ao = base * 0.6; s.t1 = 0.35; s.t2 = 0.3; return s;
    }
    if (frame < wd) {                                                                // a moulding around the window
        float g = clamp(frame / wd * 2 - 1, -1.0, 1.0), c = sqrt(max(1 - g * g, 0.0)); s.deep = clamp(1 - v / H, 0.0, FAR); s.rib = 0.8; s.n = normalize(float3(-clamp(slope, -2.5, 2.5) * g, g, -max(c, 0.1) * 1.2)); s.ao = 0.5 + 0.5 * c; return s;
    }
    if (1 - v / H >= far) { s.deep = FAR; s.t1 = 0.4; s.t2 = 0.3; s.ao = 0.7; return s; }
    // the web of the vault, with cross ribs from corner to corner and a ridge along the crown
    float c = (H / v - 1) / PERSP / q.dz; c -= floor(c); s.deep = 1 - v / H;
    float hx = clamp((vaultH(q, bx + 0.004, q.shaft) - vaultH(q, bx - 0.004, q.shaft)) / 0.008, -5.0, 5.0), l = 1 / sqrt(1 + hx * hx); float3 up = float3(-hx * l, l, 0);
    s.n = -up; s.ao = 0.35 + 0.65 * smoothstep(0.0, 0.16, c) * smoothstep(1.0, 0.8, c);
    float wide = min(broad(u), 1.5), tall = dv * dv * cell, r1 = (abs(bx) / bi - abs(2 * c - 1)) / max(0.034 * wide / q.b, 2.2 / tall), r2 = bx / (0.018 * wide);
    if (tall < 16) r1 = 9;
    if (abs(r1) < 1 || abs(r2) < 1) {
        bool cross_ = abs(r1) < 1; float g = cross_ ? r1 * sg : r2, c1 = sqrt(max(1 - g * g, 0.0));
        s.n = normalize(-up * max(c1, 0.05) + float3(g * 0.8, 0, (cross_ ? -sign(c - 0.5) * r1 : 0.0) * 0.6 - 0.35)); s.rib = 0.9; s.ao *= 0.5 + 0.5 * c1; return s;
    }
    s.ao *= 0.45 + 0.55 * smoothstep(1.0, 2.6, min(abs(r1), abs(r2))); s.t1 = 0.22; s.t2 = 0.3;
    // stars painted on it, in rows that shift by half
    float2 g = float2(bx / 0.115, c * 6), id; g.x += 0.5 * fmod(floor(g.y), 2.0); id = floor(g); g = (g - id - 0.5) * float2(0.115, tall * foot / 6); float dot_ = max(0.012, foot * 0.8);
    s.lamp = unitPx(u) * 2 < 90 * u.scale ? 0.0 : 0.55 * (1 - smoothstep(0.5, 1.3, length(g) / dot_)) * smoothstep(0.62, 0.30, s.deep) * step(0.25, hash1(uint(int(id.x) + 512) * 37u + uint(int(id.y)) * 7919u + uint(q.seed * 65536))); return s;
}

// a: mean normal, occlusion. b: orbit traps, coverage, lit openings. c: horizons towards -x and +x, -, rib
struct Mat { float z; float4 a, b, c; };
inline float4 rowAt(texture2d<float> prof, float x, int row) { return prof.read(uint2(clamp(int(x * 4096), 0, 4095), row)); }
inline float horizon(constant U& u, texture2d<float> prof, float x, float y, bool top, float dir) {
    float m = 0, dx = 0.04, un = unitPx(u) / u.w;
    for (int i = 0; i < 10; ++i) {
        float X = (x + dir * dx) * un; float4 b = rowAt(prof, X, 2), h = rowAt(prof, X, 4); Vault q = vaultOf(u, b, top ? h.x : h.y, top);
        m = max(m, (y - max(vaultH(q, x + dir * dx - b.x, 0), q.spring * 0.8) - 0.04) / dx); dx *= 1.5;
    }
    return m / (1 + m);
}
inline Mat trace(constant U& u, texture2d<float> prof, float2 px, int samples, float foot, bool all) {                 // all: stone behind the window too, for the coarse picture
    float un = unitPx(u), k = un / u.w, cov = 0, z = 0, ao = 0; float3 N = 0; float4 b = 0; float rib = 0; bool top = px.y < u.h * 0.5; float2 mid = px / un - float2(0, halfH(u));
    for (int s = 0; s < samples; ++s) {
        float2 o = samples == 1 ? float2(0) : float2(((s * 2 + 1) % 4 + (s >> 1)) % 4, s) * 0.25 - 0.375;
        float2 p = (px + o) / un - float2(0, halfH(u)); float v = abs(p.y), row = (top ? 0.5 : 1.5) / ROWS, edge = prof.sample(smp, float2(p.x * k, row)).x;
        if (v < edge) { if (!all) continue; v = edge + 0.02; }
        float ex = 1.5 * foot, slope = (prof.sample(smp, float2((p.x + ex) * k, row)).x - prof.sample(smp, float2((p.x - ex) * k, row)).x) / (2 * ex);
        float4 bay = rowAt(prof, p.x * k, 2), h = rowAt(prof, p.x * k, 4); Vault q = vaultOf(u, bay, top ? h.x : h.y, top);
        Srf f = stone(u, q, edge, slope, p.x - bay.x, v, foot);
        f.n.y *= top ? -1 : 1; cov += 1; z += f.deep; ao += f.ao; N += f.n; b.x += f.t1; b.y += f.t2; b.w += f.lamp; rib += f.rib;
    }
    Mat m; m.z = 1; m.a = float4(0.5, 0.5, 0, 1); m.b = 0; m.c = 0;
    if (cov > 0) {
        float g = 1 / cov; m.z = z * g; m.a = float4(N * g * 0.5 + 0.5, ao * g); m.b = float4(b.x * g, b.y * g, cov / samples, b.w * g);
        float y = abs(mid.y) / max(1 - m.z, 0.1); m.c = float4(horizon(u, prof, mid.x, y, top, -1), horizon(u, prof, mid.x, y, top, 1), 0, rib * g);
    }
    return m;
}
kernel void coarse(constant U& u [[buffer(0)]], const device float* job [[buffer(8)]], texture2d<float> prof [[texture(8)]], texture2d<float, access::write> oz [[texture(9)]],
                   texture2d<float, access::write> o0 [[texture(10)]], texture2d<float, access::write> o1 [[texture(11)]], texture2d<float, access::write> o2 [[texture(12)]], uint2 id [[thread_position_in_grid]]) {
    if (job[1] < 0.5) return;
    float2 cell = float2(u.w, u.h) / float2(512, 256);
    Mat m = trace(u, prof, (float2(id) + 0.5) * cell, 1, max(1.0, max(cell.x, cell.y) * 0.5) / unitPx(u), true);
    oz.write(float4(m.z), id); o0.write(m.a, id); o1.write(m.b, id); o2.write(m.c, id);
}
// Blocks of 16 x 16 pixels, column by column from the left. The light pass takes a block once its number is below job[4].
kernel void fine(constant U& u [[buffer(0)]], const device float* job [[buffer(8)]], texture2d<float> prof [[texture(8)]], texture2d<float, access::write> oz [[texture(9)]],
                 texture2d<float, access::write> o0 [[texture(10)]], texture2d<float, access::write> o1 [[texture(11)]], texture2d<float, access::write> o2 [[texture(12)]], uint2 id [[thread_position_in_grid]]) {
    int b = int(id.y / BLK) * 32 + int(id.x / BLK) + int(job[2]); if (b >= int(job[3])) return;
    int rows = max(1, int(ceil(u.h / BLK)));
    uint2 g = uint2(b / rows, b % rows) * BLK + id % BLK; if (g.x >= uint(u.w) || g.y >= uint(u.h)) return;
    Mat m = trace(u, prof, float2(g) + 0.5, int(job[6]), 1 / unitPx(u), false);
    oz.write(float4(m.z), g); o0.write(m.a, g); o1.write(m.b, g); o2.write(m.c, g);
}

// ---------------------------------------------------------------- space
inline float pnoise(float2 p, int per) {                                         // repeats every `per` cells in x
    float2 i = floor(p), f = p - i; f = f * f * f * (f * (f * 6 - 15) + 10); int x0 = ((int(i.x) % per) + per) % per, x1 = (x0 + 1) % per; int y = int(i.y) + 512;
    float a = hash1(uint(x0 + y * 4099)), b = hash1(uint(x1 + y * 4099)), c = hash1(uint(x0 + (y + 1) * 4099)), d = hash1(uint(x1 + (y + 1) * 4099));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}
inline float pfbm(float2 p, int per, int oct) { float a = 0.5, s = 0; for (int i = 0; i < oct; ++i) { s += a * pnoise(p, per); p = p * 2 + float2(0, 17.3); per *= 2; a *= 0.5; } return s; }
// gas: glow, filaments, dust, fine knots. 8 x 1 tiles, periodic in x
kernel void gasBake(texture2d<float, access::write> o [[texture(8)]], uint2 id [[thread_position_in_grid]]) {
    float2 p = (float2(id) + 0.5) / 256.0 * 2;                                   // 16 x 2 cells
    float2 w = float2(pfbm(p + float2(0, 3), 16, 5), pfbm(p + float2(0, 41), 16, 5)) - 0.48;
    float2 q = p + 1.9 * w; float2 w2 = float2(pfbm(q * 2 + float2(0, 9), 32, 5), pfbm(q * 2 + float2(0, 77), 32, 5)) - 0.48; q += 0.8 * w2;
    float a = pfbm(q, 16, 7), r = 0, am = 0.55; float2 s = q * 2; int per = 32;
    for (int i = 0; i < 6; ++i) { float n = 1 - abs(2 * pnoise(s, per) - 1); r += am * n * n * n; s = s * 2 + float2(0, 7.7); per *= 2; am *= 0.55; }
    float dust = pfbm(q * 2 + float2(0, 130), 32, 7), knots = pfbm(q * 8 + float2(0, 210), 128, 4);
    o.write(float4(smoothstep(0.22, 0.78, a), saturate(r * 0.95), smoothstep(0.42, 0.66, dust), smoothstep(0.35, 0.8, knots)), id);
}

// The spectrogram, softened to clouds: bass in the middle of the window, treble at its edge
kernel void toneBake(constant U& u [[buffer(0)]], const device float* job [[buffer(8)]], texture2d<float> spec [[texture(1)]], texture2d<float, access::write> o [[texture(8)]], uint2 id [[thread_position_in_grid]]) {
    if (job[1] < 0.5) return;
    float2 c = (float2(id) + 0.5) / float2(1024, 32), r = float2(0.22 * unitPx(u) / u.w, 0.08); float s = 0, w = 0;
    for (int j = -3; j <= 3; ++j) for (int i = -12; i <= 12; ++i) { float2 a = float2(i / 13.0, j / 4.0); float g = (1 - a.x * a.x) * (1 - a.y * a.y); s += g * spec.sample(smp, c + a * r).x; w += g; }
    o.write(float4(s / w), id);
}

// live[0]: eased playing, eased bass, eased level, -. live[1..8]: latest hits: age, strength. live[9]: harmony now
kernel void pulse(constant U& u [[buffer(0)]], const device float4* feat [[buffer(4)]], texture2d<float> track [[texture(0)]], device float4* live [[buffer(8)]], uint i [[thread_position_in_grid]]) {
    if (i) return;
    float4 s = live[0]; bool first = s.w < 0.5; float k = 1 - exp(-u.dt * 3), kb = 1 - exp(-u.dt * 9);
    s.x = first ? u.playing : mix(s.x, u.playing, k); s.y = first ? 0 : mix(s.y, u.bass * u.playing, kb); s.z = first ? u.loud : mix(s.z, u.loud, k); s.w = 1; live[0] = s;
    for (int j = 1; j <= 8; ++j) live[j] = float4(1e3, 0, 0, 0);
    // hits are scaled per track in the analysis, so ambient has them too: how much the peaks really jump here decides their strength
    int c = clamp(int(u.pos * 4096), 16, 4079); float jump = 0, sum = 0, last = 0;
    for (int j = -16; j < 16; ++j) { float v = peakAt(track, c + j, 0); if (j > -16) jump += abs(v - last); last = v; sum += v; }
    float hard = mix(0.15, 1.0, smoothstep(0.08, 0.36, jump / max(sum, 0.05))) * smoothstep(0.0, 0.25, u.loud + 0.05);
    int f1 = int(u.t * u.fineRate), found = 0, near = fineFrames(u, 3);
    for (int j = 0; j < fineFrames(u, 110) && found < 8; ++j) {
        int f = f1 - j; if (f < near || f >= int(u.fineCount) - near) continue;
        float o = feat[f].w; if (o < 0.2 || o < feat[f - 1].w || o <= feat[f + 1].w || o < feat[f - near].w || o < feat[f + near].w) continue;
        float age = u.t - f / max(u.fineRate, 1.0); if (age < 0) continue;
        live[++found] = float4(age, saturate(o * (0.35 + 0.9 * feat[f].x)) * hard, 0, 0);
    }
}

// Colours of the gas for a harmony angle: neighbours on the circle of fifths stay neighbours in colour, plain green is passed
// quickly. The filaments glow in the other of the two colours real nebulae have, hydrogen red and oxygen teal.
struct Gas { float3 main, fil; };
inline Gas gasTint(float4 h) {
    float2 v = h.xy + float2(-0.045, -0.06); float a = atan2(v.y, v.x + 1e-5) * 0.15915494; Gas g;
    a += 0.11 * sin(6.2831853 * (a - 0.31));
    float gr = (fract(a) - 0.32) / 0.12; g.main = hsv(a, 0.84 - 0.30 * exp(-gr * gr), 1); g.fil = mix(float3(1.0, 0.13, 0.30), float3(0.08, 0.72, 0.95), smoothstep(-0.3, 0.4, cos(6.2831853 * (a - 0.96))));
    const float3 lum = float3(0.25, 0.6, 0.15);
    g.main *= 0.42 / (0.14 + dot(g.main, lum)); g.fil *= 0.42 / (0.16 + dot(g.fil, lum)); return g;
}
inline float3 starField(float2 p, float t, float amt) {                          // p in points
    float3 s = 0;
    for (int l = 0; l < 2; ++l) {
        float cs = l ? 15.0 : 5.5; float2 g = p / cs, i = floor(g), f = g - i; uint h = hashu(uint(int(i.x) + 4096)) ^ hashu(uint(int(i.y) + 911 * (l + 1)) * 7919u);
        float3 r = hash3(h); float2 c = 0.2 + 0.6 * r.xy; float d = length((f - c) * cs), m = pow(r.z, l ? 5.0 : 7.0);
        float tw = 0.8 + 0.2 * sin(t * (0.6 + 2 * r.x) + 40 * r.y);
        float core = exp(-d * d * (l ? 2.2 : 4.5)) + (l ? 0.05 / (0.5 + d * d) * smoothstep(5, 1, d) : 0);
        s += m * tw * core * (l ? 2.4 : 1.1) * mix(float3(1, 0.78, 0.55), float3(0.62, 0.78, 1), hash1(h ^ 77u));
    }
    return s * amt;
}

fragment float4 light(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float* job [[buffer(8)]], const device float4* live [[buffer(9)]],
                      texture2d<float> prof [[texture(8)]], texture2d<float> gas [[texture(9)]], texture2d<float> cz [[texture(10)]], texture2d<float> c0 [[texture(11)]], texture2d<float> c1 [[texture(12)]], texture2d<float> c2 [[texture(13)]],
                      texture2d<float> gz [[texture(14)]], texture2d<float> g0 [[texture(15)]], texture2d<float> g1 [[texture(16)]], texture2d<float> g2 [[texture(17)]], texture2d<float> tone [[texture(18)]]) {
    uint2 id = uint2(in.position.xy); int rows = max(1, int(ceil(u.h / BLK)));
    float z; float4 a, b, c;
    if (int(id.x / BLK) * rows + int(id.y / BLK) < int(job[4])) { z = gz.read(id).x; a = g0.read(id); b = g1.read(id); c = g2.read(id); }
    else { z = cz.sample(smp, in.uv).x; a = c0.sample(smp, in.uv); b = c1.sample(smp, in.uv); c = c2.sample(smp, in.uv); b.z = -1; }
    float un = unitPx(u), hh = halfH(u), px = 1 / un; float2 p = in.position.xy / un - float2(0, hh); float x = in.uv.x;
    float cx = u.pos * u.w / un, sx = u.seekFrom * u.w / un;
    float fx = mix(sx, cx, u.sinceSeek < 1 ? smoothstep(0.0, 0.45, u.sinceSeek) : 1.0);   // the ignition front runs there after a seek
    float dx = p.x - cx, df = p.x - fx, played = saturate(0.5 - df / px);
    bool top = p.y < 0; float4 e = prof.sample(smp, float2(x, (top ? 0.5 : 1.5) / ROWS)); float edge = e.x - abs(p.y); if (b.z < 0) b.z = saturate(0.5 - edge * un);
    float4 har = prof.sample(smp, float2(x, 3.5 / ROWS)); Gas g = gasTint(har);
    float play = live[0].x, bass = live[0].y, near = exp(-abs(dx) * 0.9);

    // ---- space in the window
    float3 sky = 0; float cover = b.z;
    float3 burn = g.main * 0.7 + g.fil * 0.45, glow = mix(burn, float3(dot(burn, float3(0.25, 0.6, 0.15))), 0.55);                                     // average light of the gas here
    if (cover < 0.999) {
        float2 pt = in.position.xy / u.scale; float tt = u.time * 0.012 * u.p7;
        float3 st = starField(pt + float2(tt * 40, 0), u.time, u.p3);
        float2 q = float2(p.x, p.y / hh * 0.9) * float2(0.0625, 0.5) + float2(fract(u.dur * 0.0731), fract(u.dur * 0.137)) + float2(0, 0.11) * p.x;   // slanted: the tile never repeats itself
        float2 swirl = 0.012 * float2(0.12, 1) * float2(sin(p.y * 3 + u.time * 0.21), cos(p.x * 2 + u.time * 0.17)) * u.p7;
        float lod = max(log2(130 * px), 0.0);                                        // explicit: neighbours may not come here, so there are no derivatives
        float4 n1 = gas.sample(smpGas, q + float2(tt * 0.12, 0.5) + swirl, level(lod)), n2 = gas.sample(smpGas, q * float2(1.7, 1.55) + float2(0.37 - tt * 0.2, 0.31) - swirl * 1.4, level(lod + 0.7));
        float v = saturate(abs(p.y) / max(e.z, 0.02)), sp = tone.sample(smp, float2(x, 0.06 + 0.8 * v)).x;
        float dens = saturate(n1.x * (0.35 + 0.95 * sp) + 0.30 * n2.x), fil = n1.y * n1.y * (0.3 + dens) + 0.6 * n2.y * n2.y * n1.x;
        float dust = 1 - 0.9 * smoothstep(0.10, 0.85, n1.z * (0.45 + n2.x)), body = dens * dens * dens;
        float ign = exp(min(df, 0.0) * 1.3), beat = 1 + near * bass * 0.8;
        float3 neb = g.main * (0.07 + 1.0 * body) + g.fil * (0.9 * fil * fil * (0.5 + har.w) + 0.30 * n2.x * n2.x * (1 - dens));
        neb = neb * dust + float3(1, 0.86, 0.72) * fil * fil * body * 1.6 * (0.3 + ign) + burn * 0.035;
        neb *= u.p2 * beat * (0.80 + 1.7 * ign + (u.sinceSeek < 1.2 ? 2.5 * ign * ign * smoothstep(1.2, 0.4, u.sinceSeek) : 0)); neb += st * 0.6;
        float3 cold = st + float3(0.003, 0.005, 0.012) + float3(0.012, 0.020, 0.045) * (dens + fil) * dust;
        cold += g.main * 0.5 * exp(-max(df, 0.0) * 4) * (0.1 + fil + body) * dust;
        sky = mix(cold, neb, played);
    }
    // ---- the vaults
    float deep = saturate(z), ao = a.w * a.w, wave = 0; float3 n = a.xyz * 2 - 1; float nl = length(n); n = nl > 1e-3 ? n / nl : float3(0, 0, -1); float rough = saturate((1 - nl) * 1.5);
    for (int k = 1; k <= 8; ++k) { float ag = live[k].x; if (ag > 1.6) break; float d = (z - 1 + exp(-max(ag - abs(dx) * 0.08, 0.0) * 1.9)) / 0.075; wave += live[k].y * exp(-d * d - abs(dx) * 0.42 - ag * 0.7); }   // hits run away from the viewer
    wave *= u.p5 * play;
    float brass = max(smoothstep(0.40, 0.75, b.y), c.w), pale = smoothstep(0.1, 0.8, b.x);
    float3 rock = 0;
    if (cover > 0.001) {
        float y = p.y / max(1 - deep, 0.1), sy = top ? -1 : 1; float3 V = normalize(float3(0, -p.y * PERSP, -1));
        float3 alb = mix(mix(float3(0.022, 0.165, 0.20), float3(0.52, 0.29, 0.10), brass), float3(0.80, 0.50, 0.19), c.w) * (0.35 + 0.8 * pale);
        float3 albC = mix(float3(0.17, 0.22, 0.31), float3(0.36, 0.42, 0.52), c.w) * (0.35 + 0.8 * pale) * u.p6;
        float3 al = mix(albC, alb, played);
        // light that comes in through the window: the nearest orders stay close to silhouettes
        float3 Lw = normalize(float3(0, -sy * 0.62, 0.45)); float win = saturate(0.30 + 0.70 * dot(n, Lw)) * (0.25 + 1.5 * deep) / (0.45 + max(-edge, 0.0) * 1.4);
        float3 E = mix(float3(0.10, 0.15, 0.26) * 0.75, glow * float3(2.9, 2.6, 2.3) * (0.8 + 0.5 * bass * near), played) * win;
        // the cursor is a line of light along the depth of the hollow
        float3 L = float3(cx - p.x, -y, -0.12); float r = length(L); L /= max(r, 1e-3);
        float slope = abs(y) / max(abs(dx), 1e-3), hz = dx > 0 ? c.x : c.y; hz = hz / max(1 - hz, 0.02);
        float vis = mix(0.30, 1.0, smoothstep(hz * 0.55 - 0.05, hz * 1.35 + 0.15, slope)), lam = saturate(0.12 + 0.88 * dot(n, L));
        float3 H = L + V; H /= max(length(H), 1e-3); float sm = mix(40.0, 8.0, rough), spc = pow(max(dot(n, H), 0.0), sm) * (0.2 + 0.05 * sm);
        float hot = u.sinceSeek < 1.2 ? exp(-abs(df) * 2.5) * smoothstep(1.2, 0.4, u.sinceSeek) : 0;    // the front that runs after a seek
        float3 lamp = float3(1.0, 0.83, 0.62) * u.p4 * (0.8 + 0.7 * bass) / (0.10 + r * r * 0.9) * vis;
        float3 key = normalize(float3(-0.62, -0.50, -0.60)); float kd = max(0.0, dot(n, key)), ks = pow(max(dot(n, normalize(key + V)), 0.0), 24.0) * (1 - rough);
        float3 fill = mix(float3(0.12, 0.18, 0.31), glow * 0.26 + 0.05, played) * (0.22 + 0.95 * kd) * mix(0.42, 1.0, deep) * 1.5;
        rock = al * (E + fill + lamp * lam) * ao + lamp * spc * ao * 0.10 * (0.4 + al) + al * ks * c.w * mix(float3(0.16, 0.24, 0.42), glow * 0.45 + 0.10, played) * mix(0.4, 1.0, deep);
        rock += (al + 0.03) * wave * ao * mix(float3(0.5, 0.7, 1.0), float3(1.0, 0.74, 0.46) + glow * 0.4, played) * (0.6 + 1.6 * c.w + 0.8 * a.w * saturate(-n.z)) * 3.2;
        rock += al * hot * (burn + 0.3) * 1.6 * ao;
        rock += mix(float3(0.006, 0.010, 0.020), glow * 0.05, played) * deep * deep * deep + mix(float3(0.010, 0.018, 0.040), glow * 0.16, played) * smoothstep(0.62, 0.84, deep) * (0.35 + 1.5 * exp(min(edge, 0.0) * 14));          // haze in the depth
        rock += b.w * mix(float3(0.085, 0.080, 0.075), float3(1.0, 0.62, 0.26) * (0.75 + 1.2 * near + 3 * wave), played);   // small lit openings
    }
    float re = edge / (0.85 * u.scale * px), ln = exp(-re * re), open = 0.3 + 0.7 * smoothstep(0.02, 0.22, e.y / hh);   // a quiet place has a quiet rim
    float ap = abs(in.position.x - u.pos * u.w) / u.scale, line = saturate(1.35 - ap);
    float hov = u.hover * 0.45 * saturate(1.0 - abs(in.position.x - u.mouseX) / u.scale);
    if (u.dark < 0.5) {                                                          // light: a section drawing, washes on paper, space in ink
        float3 paper = bgCol(u) * float3(1.04, 1.03, 1.0);
        float lit = max(0.0, dot(n, normalize(float3(-0.55, -0.60, -0.58)))), tn = (0.22 + 0.78 * lit) * mix(0.10, 1.0, a.w) * mix(0.85, 1.0, max(c.w, deep));
        tn = mix(tn, 1.0, mix(0.06, 0.10, played));
        float3 wash = mix(float3(0.78, 0.85, 0.98), mix(mix(float3(0.40, 0.70, 0.74), float3(0.98, 0.74, 0.42), brass), float3(1.0, 0.86, 0.60), c.w), played);
        float3 ink = mix(float3(0.10, 0.14, 0.24), mix(float3(0.02, 0.12, 0.15), float3(0.22, 0.08, 0.02), brass), played);
        float3 st = paper * mix(ink, wash, saturate(tn + 0.25 * exp(-abs(dx) * 1.4) * u.p4)); st = mix(st, hotCol(u), saturate(wave * 0.45)); st = mix(st, paper * mix(ink, hotCol(u), played * 0.6), b.w * 0.8);
        float3 night = aces(sky * 1.25 + float3(0.012, 0.014, 0.035)), void_ = paper * float3(0.045, 0.070, 0.145) + 0.9 * saturate(sky), space = mix(void_, night, played);
        float3 col = mix(space, st, cover);
        col = mix(col, mix(float3(0.05, 0.07, 0.14), float3(0.03, 0.02, 0.05), played), ln * (0.55 + 0.35 * open));
        return float4(mix(mix(col, hotCol(u), hov), hotCol(u), max(line, 0.45 * exp(-ap * 0.35))), 1);
    }
    float3 col = mix(sky, rock, cover);
    // rim of the window
    col += ln * open * mix(float3(0.16, 0.22, 0.34), burn * 1.5 + 0.05, played) * (1 + 3 * exp(-abs(dx) * 3));
    // cursor
    col += float3(1, 0.9, 0.74) * (0.35 * exp(-ap * 0.45) + 0.10 * exp(-ap * 0.07)) * (edge > 0 ? 1.0 : 0.5);
    col = aces(col * 1.1 + float3(0.5, 0.55, 0.65) * hov);
    col = mix(col, float3(1.5, 1.42, 1.28), line);
    return float4(col, 1);
}
