// Shipyard. The track is a megastructure: a long hull, a deck and towers whose heights are the envelope, carved by a folded,
// generalised Menger sponge. It is marched once into "light responses" (how much of each lamp reaches a pixel), then lit
// every frame. Lengths are in modules: M pixels, about the strip's height. y up from the centre line, z to the viewer.

struct State {
    uint sig, stage, done, total;      // signature, frames since it changed, 16 px tiles baked, tiles in the picture
    float norm, m, colw, cols;         // level scale, pixels a module, column width in modules, number of columns
    float play, hold, from, was;       // eased playing, seconds paused, playback time of the last start, playing last frame
    float spp, kick, r0, r1;
    float gate[8];                     // places of the dock's clamps, 0..1, -9 for none
};
struct Block { float4 a, y, s; };      // x0 x1, back and front z | bottom at x0 and x1, top at x0 and x1 | section kind, seed, corner cut at x0 and x1
constant int MAXC = 4096;
constant float LEAN = 1.0, PIVOT = 0.10;                // the camera, see ray()
constant float3 KEY = float3(-0.6202, 0.7238, 0.3024);
constant float RIB = 0.013;                             // how far ribs stand out of the hull

// A ray has no x component. It is level on the centre line and leans in from above over it, from below under it, so that the
// ship shows its upper faces in one half and its lower faces in the other. Screen height v is y = v * depthScale(z) at depth z.
inline float depthScale(float z) { return 1 - (PIVOT - z) * LEAN; }
inline uint2 tilesOf(constant U& u) { return uint2((uint(u.w) + 15) / 16, (uint(u.h) + 15) / 16); }
inline uint tilesAFrame(const device State& s) { return s.spp > 3 ? 72 : s.spp > 1 ? 144 : 360; }

// ---------------------------------------------------------------- once per track, size or setting
kernel void control(constant U& u [[buffer(0)]], device State& s [[buffer(8)]], constant float4* segs [[buffer(5)]], texture2d<float> track [[texture(0)]]) {
    uint h = hashu(as_type<uint>(u.dur) ^ 0x5817u);
    for (uint i = 0; i < 48; ++i) h = hashu(h ^ as_type<uint>(track.read(uint2(41 + 84 * i, i & 1)).y));
    h = hashu(h ^ as_type<uint>(u.w)); h = hashu(h ^ (as_type<uint>(u.h) * 3u)); h = hashu(h ^ as_type<uint>(u.scale));
    h = hashu(h ^ uint(u.segCount)); h = hashu(h ^ as_type<uint>(u.p0)); h = hashu(h ^ as_type<uint>(u.p1)); h |= 1u;
    uint2 nt = tilesOf(u);
    if (s.sig != h) {
        s.sig = h; s.stage = 0; s.done = 0; s.total = nt.x * nt.y;
        uint hist[64]; for (int k = 0; k < 64; ++k) hist[k] = 0; uint n = 0;
        for (uint x = 0; x < 4096; x += 4) {
            float m = 0; for (uint j = 0; j < 4; ++j) { float4 l = track.read(uint2(x + j, 0)), r = track.read(uint2(x + j, 1)); m = max(m, max(max(-l.x, l.y), max(-r.x, r.y))); }
            if (m > 0.004) { hist[min(63u, uint(m * 64))]++; n++; }
        }
        uint c = 0; int k = 0; for (; k < 63; ++k) { c += hist[k]; if (c * 100 >= n * 96) break; }
        s.norm = 1 / max(0.25, (k + 1) / 64.0);
        s.m = max(24.0, min(u.h, 0.55 * u.w));
        float cw = max(max(0.036 * s.m * u.p0, 2.2 * u.scale), u.w / 4000);
        s.colw = cw / s.m; s.cols = clamp(ceil(u.w / cw), 1.0, 4096.0);
        s.spp = u.w * u.h > 2.4e6 ? 1 : u.w * u.h > 1.1e6 ? 2 : 4;
        // the dock holds the ship where the music changes most, at places well apart
        float gap = 1.6 * s.m / u.w; int ns = clamp(int(u.segCount), 0, 64);
        for (int g = 0; g < 8; ++g) {
            float best = 0, at = -9;
            for (int q = 1; q < ns; ++q) {
                float x = segs[q].x; bool ok = x > 0.35 * gap && x < 1 - 0.35 * gap; for (int e = 0; e < g; ++e) ok = ok && abs(s.gate[e] - x) > gap;
                float v = abs(segs[q].w - segs[q - 1].w) + 0.5 * track.read(uint2(clamp(int(x * 4096), 0, 4095), 3)).w + 0.01; if (ok && v > best) { best = v; at = x; }
            }
            s.gate[g] = at;
        }
    } else { if (s.stage > 0) s.done = min(s.done + tilesAFrame(s), s.total); s.stage = min(s.stage + 1, 100000u); }
    bool fresh = u.frame < 1;
    if (u.playing > 0.5 && (s.was < 0.5 || fresh)) s.from = fresh ? -10 : u.t;
    s.hold = u.playing > 0.5 ? 0 : min(s.hold + u.dt, 60.0);
    s.play = fresh ? u.playing : s.play + (u.playing - s.play) * (1 - exp(-u.dt * 4));
    s.was = u.playing;
    s.kick = max(s.kick * exp(-u.dt * 7), max(u.onset, 0.8 * u.bass * u.bass) * u.playing);
}
// Peaks of left and right, the nearest start of a section, and the section's kind, of each column of blocks, as pixels / M
kernel void envelope(constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], device float4* env [[buffer(9)]],
                     texture2d<float> track [[texture(0)]], uint i [[thread_position_in_grid]]) {
    if (s.stage != 0) return;
    float f = s.colw * s.m / u.w; int a = clamp(int(float(i) * f * 4096), 0, 4095), b = clamp(int(ceil((float(i) + 1) * f * 4096)) - 1, a, min(4095, a + 512));
    float l = 0, r = 0; for (int k = a; k <= b; ++k) { float4 p = track.read(uint2(k, 0)), q = track.read(uint2(k, 1)); l = max(l, max(-p.x, p.y)); r = max(r, max(-q.x, q.y)); }
    float2 v = float2(l, r) * s.norm; v = select(0.88 + 0.12 * (1 - exp(-(v - 0.88) / 0.12)), v, v < 0.88);
    float x = (float(i) + 0.5) * f, gate = -9; for (int k = 0; k < 8; ++k) if (abs(s.gate[k] - x) < abs(gate - x)) gate = s.gate[k];
    env[i] = float4((0.016 + 0.464 * v) * u.h / s.m, gate, track.read(uint2((a + b) / 2, 4)).w * 64);
}
inline float max2(float2 v) { return max(v.x, v.y); }
// The envelope a row follows: the peaks themselves, or their mean over a few columns
inline float2 meanAt(const device float4* env, int n, int i, int r) {
    float2 v = 0; float w = 0; for (int k = -r; k <= r; ++k) { float g = float(r + 1 - abs(k)); v += g * env[clamp(i + k, 0, n - 1)].xy; w += g; }
    return v / w;
}
// Three rows, back to front: towers at the exact peaks, a middle deck, and the hull, whose long sections meet at shared
// knots. A piece grows while a straight line still follows the envelope, so swells become slanted shoulders, not stairs.
kernel void layout(constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], const device float4* env [[buffer(9)]], device Block* blk [[buffer(10)]]) {
    if (s.stage != 0) return;
    int n = clamp(int(s.cols), 1, MAXC); float fine = clamp(0.036 / s.colw, 0.1, 1.0);          // low strips have wide columns: fewer to a piece
    for (int k = 0; k < 3; ++k) {
        int i = 0, r = k == 0 ? 4 : k == 1 ? 1 : 0; uint id = uint(k) * 5003u; float2 left = meanAt(env, n, 0, r);
        for (int guard = 0; guard < MAXC && i < n; ++guard) {
            float h = hash1(id * 3u + 1u), h2 = hash1(id * 3u + 2u), h3 = hash1(id * 3u + 7u); ++id;
            int most = k == 0 ? 26 + int(h2 * 36) : k == 1 ? 4 + int(h2 * 9) : 1 + int(h2 * h2 * 6), least = k == 0 ? 7 : k == 1 ? 2 : 1;
            most = max(1, int(most * fine)); least = max(1, int(least * fine));
            float tol = k == 2 ? 0.022 : k == 1 ? 0.075 : 0.05; int j = i + 1; float2 e0 = k == 0 ? left : meanAt(env, n, i, r), e1 = meanAt(env, n, j, r);
            // may the piece take column j as well? Every column passed bounds the slopes that still come within tol of it
            bool off = max2(abs(meanAt(env, n, i, r) - e0)) > tol; float2 flat = -1e9, steep = 1e9;
            for (; j < min(n, i + most); ++j) {
                float2 b = meanAt(env, n, j, r), slope = (b - e0) / float(j - i);
                if (j - i >= least && (off || any(slope < flat) || any(slope > steep))) break; e1 = b;
                flat = max(flat, slope - tol / float(j - i)); steep = min(steep, slope + tol / float(j - i));
            }
            if (j == i + 1) e1 = k == 0 ? meanAt(env, n, j, r) : e0;
            float2 over = 0; for (int q = i; q < j; ++q) { float f = j - i > 1 ? float(q - i) / float(j - i - 1) : 0; over = max(over, meanAt(env, n, q, r) - mix(e0, e1, f)); }
            float2 lo = 1; for (int q = i; q < j; ++q) lo = min(lo, meanAt(env, n, q, 1));
            float share = k == 2 ? 1.0 : k == 1 ? 0.70 + 0.14 * h2 : 0.60; float2 t0 = e0 * share, t1 = e1 * share; if (k == 2) { t0 += over; t1 += over; }
            left = e1; float e = clamp(0.25 * (e0.x + e0.y + e1.x + e1.y), 0.012, 0.46), v = 0.85 + 0.3 * h2;
            float zb = -0.62 * e, zf = (k == 2 ? -0.22 : k == 1 ? 0.06 : 0.40) * e * v, g = depthScale(k == 2 ? zb : zf);
            Block b; b.a = float4(i * s.colw, j * s.colw, zb, zf); b.y = float4(-t0.y, -t1.y, t0.x, t1.x) * g; b.y.zw = max(b.y.zw, b.y.xy + 0.008);
            float cw = k == 0 ? 0 : min(0.30 * (b.a.y - b.a.x), 0.30 * e); b.s = float4(env[(i + j) / 2].w, h, h3 < 0.55 ? cw : 0, h3 > 0.3 ? cw * (0.5 + h2) : 0);
            for (int q = i; q < j; ++q) blk[k * MAXC + q] = b;
            i = j;
        }
    }
}

// ---------------------------------------------------------------- the fractal
inline float max3(float3 v) { return max(v.x, max(v.y, v.z)); }
inline float min3(float3 v) { return min(v.x, min(v.y, v.z)); }
struct Site { Block b[3]; float x0, x1; };              // the blocks above one place on the x axis, and how far they hold
inline Site siteAt(const device State& s, const device Block* blk, float x) {
    int i = clamp(int(x / s.colw), 0, int(s.cols) - 1); Site r; r.x0 = -1e3; r.x1 = 1e3;
    for (int k = 0; k < 3; ++k) { r.b[k] = blk[k * MAXC + i]; r.x0 = max(r.x0, r.b[k].a.x); r.x1 = min(r.x1, r.b[k].a.y); }
    return r;
}
struct Box { float3 q, hb; float hl, slope, along; };   // the point in the block with its slanted top and bottom straightened, half size, half height here
inline Box boxAt(thread const Block& B, float3 p) {
    Box r; float w = max(B.a.y - B.a.x, 1e-4), f = clamp((p.x - B.a.x) / w, -0.1, 1.1), lo = mix(B.y.x, B.y.y, f), hi = mix(B.y.z, B.y.w, f);
    r.along = p.x - B.a.x; r.hl = max(0.5 * (hi - lo), 0.002); r.hb = float3(0.5 * w, max(0.25 * (B.y.z + B.y.w - B.y.x - B.y.y), 0.002), max(0.5 * (B.a.w - B.a.z), 0.002));
    r.slope = max(abs(B.y.w - B.y.z), abs(B.y.y - B.y.x)) / w;
    r.q = float3(p.x - B.a.x - r.hb.x, (p.y - 0.5 * (lo + hi)) * r.hb.y / r.hl, p.z - 0.5 * (B.a.z + B.a.w)); return r;
}
inline float3 cellOf(int k, float3 hb, float seed, float mod_) {   // cells of a third of the blocks are much larger or smaller
    float v = fract(seed * 7.31), z = v < 0.33 ? 0.72 : v < 0.7 ? 1.0 : 1.4; float3 s = (k == 0 ? float3(0.21, 0.155, 0.16) : k == 1 ? float3(0.115) : float3(0.078)) * mod_ * z;
    return 2 * hb / max(round(2 * hb / s), 1.0);
}
inline float bar(float2 s, float2 c, uint type) {       // braces of a face c wide, s from its middle: distance to the axis
    float l = 1 / length(c), a = abs(s.x * c.y - s.y * c.x) * l, b = abs(s.x * c.y + s.y * c.x) * l;
    if (type == 0) return a; if (type == 1) return b; if (type == 2) return min(a, b);
    return abs(abs(s.y) - (s.x / c.x + 0.5) * 0.5 * c.y) * c.x / length(float2(c.x, 0.5 * c.y));
}
// One block. Each fold maps the point into a cell and drives shafts through it along the three axes, about three fifths of
// the cell wide; the frame that is left is one layer of smaller cells, which the next fold treats the same. A hash per block
// sets the shafts' corners, size and bracing, a hash per cell folds it in five, into slots, or leaves it open.
// plated: the shafts end at a shallow floor, so the same frames stand on a closed hull.
// best: the nearest block so far. Carving only takes away, so a block whose box is further off need not be carved.
inline float block(int k, thread const Block& B, float3 p, bool plated, float px, float mod_, float open, float best) {
    Box X = boxAt(B, p); float3 q = X.q, hb = X.hb; float flat = 1 / sqrt(1 + X.slope * X.slope), squeeze = min(1.0, X.hl / hb.y) * flat, seed = B.s.y;
    float3 o = float3(abs(q.x) - hb.x, (abs(q.y) - hb.y) * X.hl / hb.y * flat, abs(q.z) - hb.z);
    bool mast = k == 2 && seed > 0.62;
    if (mast) { float w = max(hb.x * 0.34, 1.1 * px); o.x = min(max(o.x, (abs(q.y) - hb.y * (0.62 + 0.3 * seed)) * squeeze), abs(q.x + hb.x * (seed - 0.8) * 2) - w); }   // carries the peak above the tower's shoulder
    float cutx = q.x < 0 ? B.s.z : B.s.w, d0 = max3(o); if (cutx > 0 && !mast) d0 = max(d0, (o.x + o.y + cutx) * 0.7071);
    float rib = 1e3;
    if (k == 0) {
        float skin = max(max(o.y, o.z), (o.y + o.z + 0.42 * min(hb.y, hb.z)) * 0.7071); d0 = max(o.x, skin);                // chamfered hull
        if (d0 - RIB > 0.03 || d0 - RIB >= best) return d0 - RIB;
        float w = 2 * hb.x, bay = w / max(round(w / 0.42), 1.0), x = X.along, e = min(x, w - x), a = abs(x - bay * round(x / bay));  // bulkheads at the knots, frames between, two longerons
        rib = min(max(e - 0.014, skin - RIB), max(a - max(0.005, 0.8 * px), skin - 0.6 * RIB));
        rib = min(rib, max((abs(abs(q.y) - 0.60 * hb.y)) * squeeze - max(0.0045, 0.7 * px), skin - 0.5 * RIB));
    }
    if (d0 > 0.03 || d0 >= best) return min(d0, rib);
    float3 c = cellOf(k, hb, seed, mod_), g = q + hb; float d = d0, m = min3(c), rec = 0.085 * m, base = 0, v = fract(seed * 23.7);
    uint style = uint(v * 8); float cut = v < 0.4 ? 0.62 : v < 0.75 ? 0.46 : 0.37; open *= (0.88 + 0.26 * fract(seed * 51.3)) * (k == 0 && !plated ? 1.2 : 1.0);
    float3 id = floor(g / c); uint cell = hashu(uint(seed * 16777216) ^ (uint(max(id.x, 0.0)) * 73u + uint(max(id.y, 0.0)) * 179u)), w = cell & 15u;
    if (plated && w > 10) return min(d, rib);                                                  // a third of the plates stay plain
    for (int l = 0; l < 3; ++l) {
        m = min3(c); if (l > 0 && 0.2 * m < 0.62 * px) break;
        float3 f = fract(g / c) - 0.5, a = abs(f) * c, h = a - 0.3 * min(open, 1.4) * c;
        float zz = max(h.x, h.y); if (l == 0) zz = max(zz, (abs(f.x) + abs(f.y) - cut * open) * m * 0.7071);
        float cr = min3(float3(max(h.y, h.z), max(h.z, h.x), zz)) * squeeze;
        d = max(d, plated ? -max(cr, -d0 - base - rec) : -cr);
        if (l == 0) {
            if (plated) { base = zz < 0 ? rec : 0; if (zz < 0 && w > 7) break; }
            else {                                                                          // bracing: zigzag through the whole block, or cell by cell, or none
                uint type = style < 3 ? (uint(max(id.x, 0.0)) & 1u) : style < 5 ? 9u : (cell >> 5) % 7u;
                if (type < 4) { float t = max(0.036 * m, 0.55 * px), xz = max(0.5 * c.z - a.z - t, bar(f.xy * c.xy, c.xy, type) - t), xy = max(0.5 * c.y - a.y - t, bar(f.xz * c.xz, c.xz, type) - t);
                    d = min(d, max(min(xz, xy) * squeeze, d0)); }
                if (w > 11) break;                                                          // plain beams, open to what is behind
            }
            c *= w < 2 ? float3(0.1, 0.6, 0.2) : w < 5 ? float3(0.5, 0.1, 0.2) : float3(0.2);
        } else c *= 0.2;
        rec *= 0.5;
    }
    d = min(d, rib); if (k == 0) d = max(d, min(0.0085 - abs(p.y), d0 + 0.035));  // the conduit's trench along the centre line
    return d;
}
inline float field(thread const Site& s, float3 p, bool plated, float px, float mod_, float open) {
    float d = 1e3; for (int k = 0; k < 3; ++k) d = min(d, block(k, s.b[k], p, plated, px, mod_, open, d));
    return d;
}
struct Ctx { float px, mod_, open; };
// Light that gets from p along d: marched through neighbouring blocks, a step never passes a border by more than a hair
inline float visible(const device State& s, const device Block* blk, float3 p, float3 d, bool plated, Ctx c, float reach, int steps) {
    float t = 1.5 * c.px, v = 1; Site st = siteAt(s, blk, p.x + d.x * t);
    for (int i = 0; i < steps; ++i) {
        float3 q = p + d * t; if (q.x < st.x0 || q.x >= st.x1) st = siteAt(s, blk, q.x);
        float r = field(st, q, plated, c.px * 2, c.mod_, c.open);
        v = min(v, 0.5 + 0.5 * r / (0.05 * t + 0.4 * c.px)); if (v <= 0 || t > reach) break;
        float edge = d.x > 0 ? (st.x1 - q.x) / d.x : d.x < 0 ? (st.x0 - q.x) / d.x : 1e3;
        t += clamp(min(r, edge + 0.3 * c.px), 0.8 * c.px, 0.12);
    }
    return saturate(v);
}
struct Hit { float4 a, b; };
struct Shade { float3 p, n; float key, weld; bool ok; };     // shadows of the last sample: every other one takes them over if it lies on the same face
// One sample: pix in pixels. plated: a = key light, sky, weld lamp steep and grazing; b = seam, paint, port, coverage.
// truss: a = key light, weld lamp, sky, coverage.
inline Hit trace(constant U& u, const device State& s, const device Block* blk, float2 pix, bool plated, float px, int steps, bool quick, thread Shade& last) {
    Hit r; r.a = r.b = 0; Ctx c; c.px = px; c.mod_ = u.p0; c.open = u.p1;
    float x = pix.x / s.m, ys = (0.5 * u.h - pix.y) / s.m, up = ys < 0 ? -1.0 : 1.0; Site st = siteAt(s, blk, x);
    float3 o = float3(x, ys * depthScale(0), 0), d = normalize(float3(0, -ys * LEAN, -1)); float t0 = 1e3, t1 = -1e3;
    for (int k = 0; k < 3; ++k) {                                                        // exact interval of the ray in each block
        Block b = st.b[k]; float f = saturate((x - b.a.x) / max(b.a.y - b.a.x, 1e-4)), g = k == 0 ? 1.3 * RIB : 0.0, lo = mix(b.y.x, b.y.y, f) - g, hi = mix(b.y.z, b.y.w, f) + g;
        float2 tz = (float2(b.a.w + g, b.a.z) - o.z) / d.z; float a = tz.x, e = tz.y;
        if (abs(d.y) > 1e-5) { float2 ty = (float2(lo, hi) - o.y) / d.y; a = max(a, min(ty.x, ty.y)); e = min(e, max(ty.x, ty.y)); } else if (o.y < lo || o.y > hi) continue;
        if (a < e) { t0 = min(t0, a); t1 = max(t1, e); }
    }
    if (t0 >= t1) return r;
    float t = t0; bool hit = false;
    for (int i = 0; i < steps; ++i) { float f = field(st, o + d * t, plated, px, c.mod_, c.open); if (f < 0.3 * px) { hit = true; break; } t += max(f, 0.35 * px); if (t > t1) break; }
    if (!hit) return r;
    float3 p = o + d * t; float h = 0.5 * px; float2 e = float2(1, -1);
    float3 n = e.xyy * field(st, p + e.xyy * h, plated, px, c.mod_, c.open) + e.yyx * field(st, p + e.yyx * h, plated, px, c.mod_, c.open)
             + e.yxy * field(st, p + e.yxy * h, plated, px, c.mod_, c.open) + e.xxx * field(st, p + e.xxx * h, plated, px, c.mod_, c.open);
    n = dot(n, n) > 1e-16 ? normalize(n) : float3(0, 0, 1);
    float ao = 0; for (int i = 1; i <= 4; ++i) { float l = 0.007 * i * i; ao += saturate(field(st, p + n * l, plated, px, c.mod_, c.open) / l) * 0.25; }
    // the dock lights both halves alike: a key lamp above the ship and its twin below
    float3 key = float3(KEY.x, KEY.y * up, KEY.z), q = p + n * 1.2 * px; float kd = saturate(dot(n, key));
    bool same = last.ok && dot(n, last.n) > 0.97 && length(p - last.p) < 3 * px; Shade now; now.p = p; now.n = n; now.ok = !same;
    now.key = same ? last.key : kd > 0 ? visible(s, blk, q, key, plated, c, 0.7, quick ? 10 : steps * 2 / 5) : 0.0; kd *= now.key;
    float sky = saturate(ao * (0.45 + 0.35 * n.y * up + 0.2 * n.z)) * mix(0.35, 1.0, smoothstep(st.b[0].a.z, st.b[0].a.w, p.z)), sg = plated ? 1 : -1;
    float3 l1 = float3(sg * 0.64, 0, 0.768), l2 = float3(sg * 0.94, 0, 0.342);
    float w1 = saturate(dot(n, l1)), w2 = saturate(dot(n, l2));
    w1 *= 0.25 + 0.75 * ao;
    now.weld = same ? last.weld : w2 <= 0 ? 0.0 : quick ? ao : visible(s, blk, q, l2, plated, c, 0.6, steps / 4); w2 *= now.weld; last = now;
    if (!plated) { r.a = float4(kd, 0.5 * (w1 + w2), sky, 1); return r; }
    r.a = float4(kd, sky, w1, w2);
    // paint, seam and ports: found again from the block the point lies on
    int k = 0; float best = 1e3; for (int j = 0; j < 3; ++j) { Box X = boxAt(st.b[j], p); float v = abs(max3(float3(abs(X.q.x) - X.hb.x, (abs(X.q.y) - X.hb.y) * X.hl / X.hb.y, abs(X.q.z) - X.hb.z))); if (v < best) { best = v; k = j; } }
    Block b = st.b[k]; Box X = boxAt(b, p); float3 cell = cellOf(k, X.hb, b.s.y, c.mod_), g = (X.q + X.hb) / cell, id = floor(g), a = abs(fract(g) - 0.5);
    uint own = uint(b.s.y * 16777216), seed = own ^ (uint(max(id.x, 0.0) + 1) * 73u + uint(max(id.y, 0.0) + 1) * 179u + (abs(n.y) > 0.7 ? 977u : 0u));
    float side = n.z > 0.7 ? max(a.x, a.y) : abs(n.y) > 0.7 ? max(a.x, a.z) : 0.5, seam = smoothstep(max(0.03, 0.8 * px / min(cell.x, cell.y)), 0.0, abs(side - 0.48));
    float paint = 0.93 * hash1(seed), level = X.q.y / X.hb.y;
    if (k == 0 && hash1(own ^ 91u) < 0.5 && abs(abs(level) - 0.78) < 0.08) paint = 0.97;      // a painted band along the whole section
    float port = 0; if (n.z > 0.8 && k < 2) {                                                  // windows stand in decks, lit in long runs with dark gaps
        float2 pitch = max(float2(0.0175, 0.0290), float2(5.0, 6.6) * px), w = float2(p.x, X.q.y) / pitch, f = abs(fract(w) - 0.5), row = floor(w);
        bool on = hash1(own ^ uint(int(row.y) + 64)) < 0.66 && hash1(float2(floor(row.x / 7), row.y + 0.37 * k)) < 0.74 && hash1(row) < 0.9;
        port = on && f.x < 0.29 && f.y < 0.24 ? 1 : 0;
    }
    r.b = float4(seam, paint, port, 1); return r;
}
inline float4 enc(float4 v) { return sqrt(saturate(v)); }
kernel void rough(constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], const device Block* blk [[buffer(9)]],
                  texture2d<float, access::write> A [[texture(8)]], texture2d<float, access::write> B [[texture(9)]], texture2d<float, access::write> T [[texture(10)]],
                  uint2 g [[thread_position_in_grid]]) {
    if (s.stage != 0) return;
    float2 k = float2(u.w, u.h) / float2(A.get_width(), A.get_height()); float2 pix = (float2(g) + 0.5) * k;
    Shade s0 = {}, s1 = {}; Hit h = trace(u, s, blk, pix, true, 2.5 / s.m, 28, true, s0), t = trace(u, s, blk, pix, false, 2.5 / s.m, 28, true, s1);
    A.write(enc(h.a), g); B.write(enc(h.b), g); T.write(enc(t.a), g);
}
kernel void bake(constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], const device Block* blk [[buffer(9)]],
                 texture2d<float, access::write> A [[texture(8)]], texture2d<float, access::write> B [[texture(9)]], texture2d<float, access::write> T [[texture(10)]],
                 uint2 g [[thread_position_in_grid]]) {
    uint slot = (g.y / 16) * 32 + g.x / 16, tile = s.done + slot; uint2 nt = tilesOf(u);
    if (s.stage == 0 || tile >= s.total || slot >= tilesAFrame(s)) return;
    uint2 p = uint2(tile / nt.y, tile % nt.y) * 16 + g % 16; if (p.x >= A.get_width() || p.y >= A.get_height()) return;
    int n = clamp(int(s.spp), 1, 4); Hit h, t; h.a = h.b = t.a = 0; float cov = 0, tcov = 0; Shade s0 = {}, s1 = {};
    const float2 o[4] = { float2(-0.125, -0.375), float2(0.375, -0.125), float2(-0.375, 0.125), float2(0.125, 0.375) };
    for (int i = 0; i < n; ++i) {
        float2 q = float2(p) + 0.5 + (n > 2 ? o[i] : n > 1 ? o[i * 3] : float2(0));
        Hit a = trace(u, s, blk, q, true, 1 / s.m, 64, false, s0), b = trace(u, s, blk, q, false, 1 / s.m, 68, false, s1);
        h.a += a.a; h.b += a.b; cov += a.b.w; t.a += b.a; tcov += b.a.w;
    }
    h.a /= max(cov, 1.0); h.b.xyz /= max(cov, 1.0); h.b.w = cov / n; t.a.xyz /= max(tcov, 1.0); t.a.w = tcov / n;
    A.write(enc(h.a), p); B.write(enc(h.b), p); T.write(enc(t.a), p);
}
inline bool refined(constant U& u, const device State& s, uint2 p) {
    if (s.done >= s.total) return true; return p.x / 16 * tilesOf(u).y + p.y / 16 < s.done;
}

// ---------------------------------------------------------------- every frame
// Where plating ends: at the cursor, or on its way there after a seek
inline float frontX(constant U& u) { float k = saturate(u.sinceSeek / 0.5); k = k * k * (3 - 2 * k); return mix(u.seekFrom, u.pos, u.sinceSeek > 0.5 ? 1.0 : k) * u.w; }
inline Block blockAt(const device State& s, const device Block* blk, int k, float px) { return blk[k * MAXC + clamp(int(px / s.m / s.colw), 0, int(s.cols) - 1)]; }
inline float unitOf(const device State& s) { return s.m / 260; }
// What a window shows: the spectrum of its place, lows at the keel, highs under the deck; near the cursor also the spectrum now
inline float3 portLight(constant U& u, const device State& s, const device Block* blk, texture2d<float> spec, constant float* live, float2 px, float d) {
    Block b = blockAt(s, blk, 0, px.x); float ys = (0.5 * u.h - px.y) / s.m;
    float f = saturate((px.x / s.m - b.a.x) / max(b.a.y - b.a.x, 1e-4)), g = depthScale(b.a.w) / 1.15, lo = mix(b.y.x, b.y.y, f) / g, hi = mix(b.y.z, b.y.w, f) / g, v = saturate((ys - lo) / max(hi - lo, 1e-3));
    float e = spec.sample(smp, float2(px.x / u.w, (4 + 118 * v) / 128)).x;
    float lit = smoothstep(0.18, 0.72, e), l = live[clamp(int(v * 500), 0, 511)] * exp(-d / (1.1 * s.m)) * s.play;
    float3 c = mix(mix(float3(1.0, 0.30, 0.05), float3(1.0, 0.70, 0.34), smoothstep(0.0, 0.45, v)), float3(0.35, 0.80, 1.0), smoothstep(0.5, 0.95, v));
    return c * (0.05 + 3.4 * lit * lit + 2.6 * l * l) * u.p2;
}
// The conduit on the centre line: powered where played, and every hit runs back along it
inline float conduit(constant U& u, const device State& s, constant float4* fine, float d) {
    float f = clamp((u.t - d / (1.6 * s.m)) * u.fineRate, 0.0, max(u.fineCount - 1, 0.0)); float4 q = fine[uint(f)];
    float hit = max(q.w, q.x * q.x) * exp(-d / (5 * s.m)) * s.play; return 0.35 + 1.8 * hit * hit;
}
// Two welding heads ride the gantry, one above and one below the centre line. A function of playback time, so sparks can ask where they were
inline float headY(constant U& u, const device State& s, const device Block* blk, float t, int side) {
    float x = saturate(t / max(u.dur, 0.01)) * u.w; Block b = blockAt(s, blk, 1, x);
    float e = 0.5 * (side == 0 ? b.y.z + b.y.w : b.y.x + b.y.y) / depthScale(b.a.w);
    float k = 0.15 + 0.85 * noise(float2(t * 0.9 + 40 * side, 7.5)); return 0.5 * u.h - e * k * s.m;
}
fragment float4 glowF(VOut in [[stage_in]], constant U& u [[buffer(0)]], constant float* live [[buffer(1)]], constant float4* fine [[buffer(4)]], const device State& s [[buffer(8)]], const device Block* blk [[buffer(9)]],
                      texture2d<float> spec [[texture(1)]], texture2d<float> B [[texture(8)]], texture2d<float> cB [[texture(9)]]) {
    float2 px = in.uv * float2(u.w, u.h); float d = frontX(u) - px.x; if (d < 0) return float4(0);
    float port = 0; int2 hi = int2(B.get_width(), B.get_height()) - 1;
    if (refined(u, s, uint2(px))) { for (int j = 0; j < 4; ++j) for (int i = 0; i < 2; ++i) { float v = B.read(uint2(clamp(int2(px) + int2(i * 2 - 1 , j - 2), int2(0), hi))).z; port += v * v / 8; } }
    else { float v = cB.sample(smp, in.uv).z; port = v * v; }
    float line = saturate(1.5 - abs(px.y - 0.5 * u.h) / 2);
    return float4(portLight(u, s, blk, spec, live, px, d) * port + float3(0.15, 0.55, 1.0) * line * conduit(u, s, fine, d) * 0.5 * min(unitOf(s), 1.0), 1);
}
inline float4 soft(texture2d<float> t, float2 uv, float want) {   // smooth wide tap: four bilinear taps, cubic weights
    uint lod = min(uint(max(want + 0.5, 0.0)), t.get_num_mip_levels() - 1); float2 sz = float2(t.get_width(lod), t.get_height(lod)), p = uv * sz - 0.5, i = floor(p), f = p - i;
    float2 w0 = (1 - f) * (1 - f) * (1 - f) / 6, w1 = (4 - 6 * f * f + 3 * f * f * f) / 6, w3 = f * f * f / 6, w2 = 1 - w0 - w1 - w3;
    float2 g0 = w0 + w1, g1 = w2 + w3, a = (i - 0.5 + w1 / g0) / sz, b = (i + 1.5 + w3 / g1) / sz; float l = lod;
    return g0.y * (g0.x * t.sample(smpMip, a, level(l)) + g1.x * t.sample(smpMip, float2(b.x, a.y), level(l)))
         + g1.y * (g0.x * t.sample(smpMip, float2(a.x, b.y), level(l)) + g1.x * t.sample(smpMip, b, level(l)));
}
inline float edge(float d) { return saturate(0.5 - d); }           // coverage from a distance in pixels
// A lattice girder along a: a and b in pixels along and across, w its half width, t half a beam
inline float girder(float a, float b, float w, float t) {
    float c = fract(a / (2 * w)) * 2 * w - w, x = abs(abs(c) - abs(b)) * 0.7071;
    return max(edge(abs(abs(b) - w) - 1.6 * t), edge(max(min(x, w - abs(c)) - t, abs(b) - w)));
}
// The dock's clamps: where the music changes most, an arm from either edge reaches for the ship. x: beam, y: lamp
inline float2 clampArm(constant U& u, const device State& s, const device float4* env, float2 px, float show) {
    int n = int(s.cols); float gate = env[clamp(int(px.x / s.m / s.colw), 0, n - 1)].z * u.w, dx = px.x - gate, M = s.m, w = 0.034 * M; if (gate < 1 || abs(dx) > 0.16 * M || show <= 0) return 0;
    bool low = px.y > 0.5 * u.h; float far = 0; int gc = int(gate / M / s.colw); for (int i = -3; i <= 3; ++i) { float4 e = env[clamp(gc + i, 0, n - 1)]; far = max(far, low ? e.y : e.x); }
    float y = abs(px.y - 0.5 * u.h), y0 = (far + 0.045) * M, t = max(0.0045 * M, 0.6); if (y0 > 0.47 * u.h) return 0;
    float shaft = girder(y - y0, dx, w, t) * step(y0 + w, y), foot = edge(max(abs(y - y0 - 0.5 * w) - 0.5 * w, abs(dx) - 2.3 * w));
    float jaw = edge(max(abs(abs(dx) - 2.0 * w) - 0.3 * w, abs(y - y0) - 0.8 * w));
    return float2(max(shaft, max(foot, jaw)), saturate(1.6 - length(float2(abs(dx) - 2.0 * w, y - y0 + 0.3 * w)) / max(0.008 * M, 1.0))) * show;
}
inline float3 livery(float kind) {
    const float3 g[5] = { float3(0.34, 0.060, 0.024), float3(0.035, 0.125, 0.145), float3(0.36, 0.17, 0.03), float3(0.045, 0.075, 0.17), float3(0.22, 0.075, 0.04) };
    return g[uint(max(kind, 0.0)) % 5u];
}
fragment float4 compose(VOut in [[stage_in]], constant U& u [[buffer(0)]], constant float* live [[buffer(1)]], constant float4* fine [[buffer(4)]], const device State& s [[buffer(8)]], const device Block* blk [[buffer(9)]], const device float4* env [[buffer(10)]],
                        texture2d<float> track [[texture(0)]], texture2d<float> spec [[texture(1)]],
                        texture2d<float> A [[texture(8)]], texture2d<float> B [[texture(9)]], texture2d<float> T [[texture(10)]],
                        texture2d<float> cA [[texture(11)]], texture2d<float> cB [[texture(12)]], texture2d<float> cT [[texture(13)]], texture2d<float> glow [[texture(14)]]) {
    float2 px = in.position.xy; uint2 ip = uint2(px); float S = u.scale, M = s.m, cx = u.pos * u.w, fx = frontX(u), dx = px.x - fx, d = abs(dx) / M;
    bool full = refined(u, s, ip); float ys = (0.5 * u.h - px.y) / M;
    float flick = s.play * (noise(float2(u.time * 23, 3)) - 0.5);
    float weld = u.p3 * (0.45 + 0.55 * s.play) * (0.7 + 1.1 * s.kick + 0.3 * flick);
    float fall = weld / (1 + d * d * 26), graze = smoothstep(0.05, 0.6, d);
    float3 arc = float3(0.55, 0.77, 1.0);
    float played = saturate(0.5 - dx);

    // behind: space, a planet's edge in its own thin air, and one far girder of the yard, passing by slowly
    float k = max(unitOf(s), 0.45), roomy = smoothstep(44.0, 70.0, u.h / S) * smoothstep(1.5, 3.0, u.w / u.h) * min(u.p7, 1.5), xv = in.uv.x - 0.60 + 0.10 * u.pos;
    float limb = (ys + 0.13 + 1.15 * xv * xv) * M / sqrt(1 + 5.3 * xv * xv * M * M / (u.w * u.w)) / M;                     // height above the edge, over its slope
    float along = px.x + 0.35 * M * u.pos, off = px.y - 0.5 * u.h - 0.40 * M + 0.80 * M * along / u.w;                       // from the lower left to the upper right
    float far = roomy * girder(along, off, 0.055 * M, max(0.0035 * M, 0.5)), cool = 1 - 0.55 * played;
    float2 clampv = clampArm(u, s, env, px, roomy); float arm = clampv.x, lamp = clampv.y;
    if (u.dark < 0.5) {
        // light mode: a drawing. Unplayed is blue line work on squared paper, played is washed in, its ports in the hot colour
        float2 gr = fract(px / (0.05 * M)) * 0.05 * M, g5 = fract(px / (0.25 * M)) * 0.25 * M; float3 ink = float3(0.012, 0.075, 0.24);
        float3 paper = mix(bgCol(u), float3(0.86, 0.915, 0.95), 0.6); paper *= 1 - 0.035 * step(min(gr.x, gr.y), 1.0) - 0.08 * step(min(g5.x, g5.y), 1.0);
        float3 c = mix(paper, paper * 0.72, played * 0.25); c = mix(c, ink, max(0.10 * far, 0.16 * roomy * edge(abs(limb * M) - 0.5 * S)));
        c = mix(c, ink, arm * 0.42);
        float4 t = full ? T.read(ip) : cT.sample(smp, in.uv); t *= t; float bare = 0;
        if (played > 0) {
            float4 a = full ? A.read(ip) : cA.sample(smp, in.uv), b = full ? B.read(ip) : cB.sample(smp, in.uv); a *= a; b *= b;
            float tone = saturate(a.x * 0.75 + a.y * 0.30 + 0.10 * mix(a.z, a.w, graze) * fall), h2 = fract(b.y * 17.31);
            float3 w = mix(float3(0.010, 0.045, 0.15), mix(float3(0.42, 0.62, 0.80), float3(0.80, 0.89, 0.94), h2), tone);
            w = mix(w, livery(blockAt(s, blk, 0, px.x).s.x) * (0.5 + 1.6 * tone), step(0.89, b.y) * 0.8 * min(u.p6, 1.0));
            float pl = min(dot(portLight(u, s, blk, spec, live, px, d * M), float3(0.6)), 1.0); w = mix(w, float3(1.0, 0.52, 0.10), b.z * pl);
            w = mix(w, hotCol(u), b.x * exp(-d * 8) * 0.8); bare = step(d, b.y * 0.30 - 0.02) * (1 - smoothstep(0.24, 0.28, d));
            c = mix(c, w, b.w * played * (1 - bare)); c = mix(c, mix(hotCol(u), float3(1), 0.1), played * (1 - bare) * saturate(1.1 - abs(ys) * M / (1.3 * k)) * 0.8);
        }
        c = mix(c, mix(mix(ink, paper, 0.18), mix(float3(0.26, 0.46, 0.68), paper, 0.50), saturate(t.x * 1.05 + 0.20 * t.z)), t.w * max(1 - played, bare) * mix(0.55, 1.0, saturate(1.2 - t.z)) * min(u.p5, 1.0));
        float gx = px.x - cx, ga = abs(gx), gw = 11 * k; c = mix(c, ink, saturate(0.7 * k + 0.5 - abs(ga - gw)) * 0.8);
        for (int i = 0; i < 2; ++i) { float2 q = float2(gx, px.y - headY(u, s, blk, u.t, i)) / k; c = mix(c, hotCol(u), exp(-dot(q, q) * 0.018) * 0.85); }
        c = mix(c, c * mix(float3(1), hotCol(u), 0.35), exp(-ga / (7 * S)));
        c = mix(c, float3(0.012, 0.02, 0.05), saturate(0.75 * S + 0.5 - ga));
        if (u.hover > 0.01) c = mix(c, accent(u), 0.6 * u.hover * saturate(0.5 * S + 0.5 - abs(px.x - u.mouseX)));
        return float4(saturate(c), 1);
    }
    float3 bg = mix(float3(0.0016, 0.0034, 0.0080), float3(0.0036, 0.0036, 0.0050), played);
    for (int i = 0; i < 2; ++i) {                                                               // stars: many faint, few bright, none in front of the planet
        float cs = (i == 0 ? 5.0 : 17.0) * S; float2 sc = floor(px / cs); uint sh = hashu(uint(sc.x) * 7919u + uint(sc.y) * 104729u + uint(i));
        if (hash1(sh) > (i == 0 ? 0.965 : 0.95)) { float2 at = (0.25 + 0.5 * hash2(sh ^ 0x51u)) * cs; float r = length(px - sc * cs - at) / S;
            bg += mix(float3(0.55, 0.70, 1.0), float3(1.0, 0.82, 0.62), hash1(sh ^ 9u)) * (i == 0 ? 0.10 * saturate(1.0 - r) : 0.55 * saturate(1.15 - r)) * smoothstep(0.0, 0.05, limb) * u.p7; }
    }
    float air = limb > 0 ? 0.60 * exp(-limb * 30) + 0.09 * exp(-limb * 7) : exp(limb * 11) * (0.75 + 0.5 * (noise(float2(px.x / M * 3.1, limb * 34)) - 0.5));
    bg += float3(0.022, 0.066, 0.130) * air * cool * u.p7; bg = mix(bg, float3(0.013, 0.023, 0.038) * (0.45 + 0.55 * cool), far * 0.8);
    float3 c = bg;
    float4 t = full ? T.read(ip) : cT.sample(smp, in.uv); t *= t;
    // truss: cold steel under a work light, and the arc through its bars
    float3 steel = float3(0.30, 0.50, 0.68), tl = (steel * t.x * t.x * (0.35 + t.x) * 1.35 + float3(0.020, 0.062, 0.13) * t.z * (0.4 + t.z)) * 1.08 * u.p5 + arc * t.y * min(fall, 0.7 * weld) * 1.1;
    c = mix(c, tl, t.w * (1 - played));
    if (played > 0) {
        float4 a = full ? A.read(ip) : cA.sample(smp, in.uv), b = full ? B.read(ip) : cB.sample(smp, in.uv); a *= a; b *= b;
        Block body = blockAt(s, blk, 0, px.x); float h = b.y, h2 = fract(h * 17.31);
        float3 alb = mix(float3(0.085, 0.09, 0.105), float3(0.37, 0.345, 0.31), smoothstep(0.1, 0.9, h2)) * mix(0.42, 1.25, fract(body.s.y * 91.7));
        alb = mix(alb, livery(body.s.x), step(0.89, h) * u.p6);
        float3 lit = alb * ((ys < 0 ? float3(1.06, 0.76, 0.56) : float3(1.0, 0.80, 0.56)) * a.x * (0.12 + a.x) * 2.6 + float3(0.14, 0.20, 0.34) * a.y * 0.5) * 1.08 + (alb * 0.8 + 0.04) * arc * mix(a.z, a.w, graze) * min(fall, 0.34 * weld) * 1.35;
        lit += float3(0.05, 0.15, 0.27) * a.w * (alb + 0.10) * 1.5;                                 // cold light from the open end of the dock keeps the dark sides in sight
        lit += portLight(u, s, blk, spec, live, px, d * M) * b.z;
        lit += float3(1.0, 0.27, 0.035) * b.x * (exp(-d * 10) * 2.4 + exp(-d * 3.5) * 0.25);        // seams just welded
        // the last plates are still on their way: until they come, the truss shows, glowing
        float bare = step(d, h * 0.30 - 0.02) * (1 - smoothstep(0.24, 0.28, d)), cov = b.w;
        lit = mix(lit, mix(bg, tl * 0.8 + float3(1.0, 0.36, 0.08) * t.z * 0.35 * exp(-d * 7), t.w), bare);
        c = mix(c, mix(bg, lit, cov), played);
        float line = saturate(1.1 - abs(ys) * M / (1.3 * max(unitOf(s), 0.6)));
        c += float3(0.15, 0.55, 1.0) * line * conduit(u, s, fine, d * M) * 1.2 * played;
    }
    c = mix(c, mix(float3(0.018, 0.036, 0.062), float3(0.075, 0.056, 0.044), played) * (0.7 + 0.6 * abs(ys)) + arc * fall * 0.06, arm); c += lamp * mix(float3(0.04, 0.12, 0.24), float3(1.5, 0.42, 0.08), played) * 0.7;
    c += soft(glow, in.uv, 0.6).rgb * 0.45 + soft(glow, in.uv, 2.4).rgb * 0.8;
    c += arc * weld * (0.035 * exp(-d * 18) + 0.014 * exp(-d * 4.5));
    // gantry: two slim lattice posts either side of the line, dark, their inner edges lit by the arc
    float gx = px.x - cx, gw = 11 * k, ga = abs(gx), gy = abs(ys);
    float post = saturate(1.3 * k + 0.5 - abs(ga - gw)), cell = 26 * k, yy = fract(px.y / cell) * cell;
    float rung = saturate(0.8 * k + 0.5 - min(yy, cell - yy)) * step(ga, gw), brace = saturate(0.6 * k + 0.5 - abs(abs(yy - 0.5 * cell) / (0.5 * cell) * gw - ga) * 0.75) * step(ga, gw);
    float near_ = mix(0.35, 1.0, smoothstep(44.0, 80.0, u.h / S)), gan = max(post, max(rung, brace) * 0.85);
    c = mix(c, float3(0.010, 0.012, 0.016) + arc * weld * (post > 0.5 ? (ga < gw ? 0.30 : 0.02) : 0.05), gan * near_);
    for (int i = 0; i < 2; ++i) { float2 r = float2(gx, px.y - headY(u, s, blk, u.t, i)) / k; float q = dot(r, r);
        c += (arc * 6 / (1 + q * 0.10) + float3(1.0, 0.45, 0.15) * 0.28 / (1 + q * 0.0035)) * weld * exp(-q * 0.0025) * 0.45 * near_; }
    c += arc * (0.15 * exp(-ga / (2.5 * S)) + 0.04 * exp(-ga / (9 * S)));
    c = aces(c * 1.15);
    c = mix(c, float3(1.2), saturate(0.75 * S + 0.5 - ga));
    if (u.hover > 0.01) c += accent(u) * 0.35 * u.hover * saturate(0.5 * S + 0.5 - abs(px.x - u.mouseX));
    c += (hash1(px) - 0.5) / 900;
    return float4(max(c, 0.0), 1);
}

// ---------------------------------------------------------------- sparks
struct SV { float4 position [[position]]; float2 q; float3 c [[flat]]; float a [[flat]]; };
constant float RATE = 900;
constant int SPARKS = 1000;
// Spark i is the i-th youngest slot of a clock that ticks RATE times a second of playback. All it needs is its birth time
vertex SV sparkV(constant U& u [[buffer(0)]], constant float4* fine [[buffer(4)]], const device State& s [[buffer(8)]], const device Block* blk [[buffer(9)]], uint v [[vertex_id]], uint i [[instance_id]]) {
    SV o = {}; o.position = float4(2, 2, 0, 1); o.q = float2((v & 1) ? 1 : -1, (v & 2) ? 1 : -1); float k = clamp(unitOf(s), 0.45, 2.0);
    if (int(i) < SPARKS) {
        float slot = floor(u.t * RATE) - float(i), born = slot / RATE, life = 0; if (slot < 0 || born < s.from || u.t - born > u.sinceSeek) return o;
        uint h = hashu(uint(slot)); float3 r = hash3(h); float2 r2 = hash2(h ^ 0x77u); life = 0.3 + 0.8 * r2.x;
        float4 f = fine[uint(clamp(born * u.fineRate, 0.0, max(u.fineCount - 1, 0.0)))]; float hit = max(f.w, f.x * f.x), on = 0.03 + 0.15 * f.y + 0.82 * smoothstep(0.12, 0.6, hit);
        if (r.x > on * u.p4) return o; float age = u.t - born + s.hold; if (age > life) return o;
        int side = int(h >> 3) & 1; float2 p0 = float2(born / max(u.dur, 0.01) * u.w, headY(u, s, blk, born, side));
        float an = r.y * 6.2832, sp = (0.35 + 2.1 * r.z * r.z) * s.m * (0.45 + 0.75 * hit); float2 v0 = float2(cos(an), sin(an) * 0.8 - 0.25) * sp;
        const float drag = 2.6; float g = 0.9 * s.m, e = exp(-drag * age);
        float2 pos = p0 + v0 * (1 - e) / drag + float2(0, 0.5 * g * age * age), vel = v0 * e + float2(0, g * age);
        float sl = max(length(vel), 1.0); float2 dir = vel / sl, nn = float2(-dir.y, dir.x); float len = min(sl * 0.03, 0.16 * s.m) + 0.8 * u.scale, w = 1.7 * k;
        float q = age / life, heat = 1 - q; o.c = mix(float3(0.9, 0.13, 0.015), float3(1.35, 0.62, 0.20), heat * heat); o.a = smoothstep(1.0, 0.7, q) * min(u.p3 + 0.3, 1.0); if (u.dark < 0.5) o.c = mix(o.c, hotCol(u), 0.5);
        float2 at = pos - dir * len * 0.5 + dir * o.q.y * len * 0.5 + nn * o.q.x * w; o.position = float4(at.x / u.w * 2 - 1, 1 - at.y / u.h * 2, 0, 1); return o;
    }
    return o;
}
fragment float4 sparkF(SV in [[stage_in]]) { float a = saturate(1 - in.q.x * in.q.x) * saturate(0.5 + 0.5 * in.q.y); a *= in.a; return float4(in.c * a, a); }
