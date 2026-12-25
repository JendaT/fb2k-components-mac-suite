// Rhyme Vault. The self-similarity matrix is re-sheared into (moment, lag) space, where a repeat is a horizontal
// ridge. Ridges become arches, painted once into "vault"; only the cursor's own arches are redrawn every frame.
constant float CELL = 1.0 / 512;
constant uint BATCH = 512, MAXARCS = 16384, FANMAX = 128;

struct State { uint stage, print, count, cells; float thr, top, play, peak; atomic_uint n, fan0, fan1, fan2; };
struct StateR { uint stage, print, count, cells; float thr, top, play, peak; uint n, fan0, fan1, fan2; };
struct Arc { float a, lag, s, hue; };

// ---- analysis, runs once per track, size or setting ----

kernel void control(constant U& u [[buffer(0)]], constant float4* segs [[buffer(5)]], device StateR& st [[buffer(8)]],
                    texture2d<float> track [[texture(0)]], texture2d<float> ssm [[texture(2)]]) {
    uint h = hashu(as_type<uint>(u.dur) ^ uint(u.segCount) * 977u);
    for (uint i = 0; i < 8; ++i) h = hashu(h ^ as_type<uint>(ssm.read(uint2(37 + 53 * i, 11 + 61 * i)).r));
    h = hashu(h ^ as_type<uint>(u.p1)); h = hashu(h ^ as_type<uint>(u.p2)); h = hashu(h ^ as_type<uint>(u.p3)); h = hashu(h ^ as_type<uint>(u.p6));
    h |= 1u;
    if (st.print != h) { st.print = h; st.stage = 0; st.n = 0; st.count = 0;
        // loudness reference: mean of the 64 highest block peaks, so one click does not flatten the skyline
        float sum = 0; for (uint b = 0; b < 64; ++b) { float m = 0; for (uint i = 0; i < 64; ++i) { float4 l = track.read(uint2(b * 64 + i, 0)), q = track.read(uint2(b * 64 + i, 1)); m = max(m, max(max(l.y, -l.x), max(q.y, -q.x))); } sum += m * m * m * m; }
        st.peak = max(0.02, pow(sum / 64, 0.25)); } else st.stage = min(st.stage + 1, 100000u);
    st.play += (u.playing - st.play) * (1 - exp(-u.dt * 5));
    st.fan0 = st.fan1 = st.fan2 = 0;
}
inline float like(texture2d<float> s, float a, float b) { return s.sample(smp, float2(a, b)).r; }

kernel void contrastPass(const device StateR& st [[buffer(8)]], texture2d<float> ssm [[texture(2)]],
                         texture2d<float, access::write> o [[texture(8)]], uint2 g [[thread_position_in_grid]]) {
    if (st.stage != 0) return;
    float a = (g.x + 0.5) * CELL, l = g.y * CELL; if (a + l > 1) { o.write(float4(0), g); return; }
    float n = 0; for (int j = 2; j <= 4; ++j) n += like(ssm, a, a + l + j * CELL) + like(ssm, a, a + l - j * CELL);
    o.write(float4(like(ssm, a, a + l) - n / 6), g);
}
kernel void rhymePass(const device StateR& st [[buffer(8)]], texture2d<float> c [[texture(8)]],
                      texture2d<float, access::write> o [[texture(9)]], uint2 g [[thread_position_in_grid]]) {
    if (st.stage != 0) return;
    float m = 0, w = 0;
    for (int k = -28; k <= 28; ++k) {
        int x = int(g.x) + k; if (x < 0 || x + int(g.y) > 511) continue;
        float e = exp(-k * k / 220.0); m += e * c.read(uint2(x, g.y)).r; w += e;
    }
    o.write(float4(w > 0 ? max(0.0, m / max(w, 12.0)) : 0), g);
}
inline bool ridge(texture2d<float> r, uint2 g, float minSpan, thread float3& v) {
    if (g.y < 2 || g.y > 510 || g.x + g.y > 511 || g.y * CELL < minSpan) return false;
    v = float3(r.read(g - uint2(0, 1)).r, r.read(g).r, r.read(g + uint2(0, 1)).r);
    return v.y > v.x && v.y >= v.z && v.y > 0.008;
}
kernel void histClear(const device StateR& st [[buffer(8)]], device uint* h [[buffer(9)]], uint i [[thread_position_in_grid]]) { if (st.stage == 0) h[i] = 0; }
kernel void histFill(constant U& u [[buffer(0)]], const device StateR& st [[buffer(8)]], device atomic_uint* h [[buffer(9)]],
                     texture2d<float> r [[texture(8)]], uint2 g [[thread_position_in_grid]]) {
    if (st.stage != 0) return; float3 v;
    if (ridge(r, g, u.p2 * 0.01, v)) atomic_fetch_add_explicit(&h[min(255u, uint(v.y * 1000))], 1, memory_order_relaxed);
}
// The threshold keeps the strongest rhymes: about the same number on any track, their brightness stays absolute
kernel void pickThreshold(constant U& u [[buffer(0)]], device StateR& st [[buffer(8)]], device uint* h [[buffer(9)]]) {
    if (st.stage != 0) return;
    uint want = uint(4200 * u.p1), c = 0; int i = 255; for (; i > 8; --i) { c += h[i]; if (c > want) break; }
    // a track that hardly repeats lowers the bar until its nearest relatives make a small vault
    if (i < 26) { c = 0; for (i = 255; i > 9; --i) { c += h[i]; if (i <= 26 && c > uint(1500 * u.p1)) break; } }
    st.thr = i / 1000.0; c = 0; i = 255; for (; i > 9; --i) { c += h[i]; if (c > want / 20) break; } st.top = max(i / 1000.0, st.thr + 0.01);
}
kernel void collect(constant U& u [[buffer(0)]], device State& st [[buffer(8)]], device Arc* arcs [[buffer(9)]],
                    texture2d<float> track [[texture(0)]], texture2d<float> r [[texture(8)]], uint2 g [[thread_position_in_grid]]) {
    if (st.stage != 0) return; float3 v;
    if (!ridge(r, g, u.p2 * 0.01, v) || v.y < st.thr) return;
    float off = clamp(0.5 * (v.x - v.z) / min(v.x - 2 * v.y + v.z, -1e-5), -0.5, 0.5);
    for (int k = 0; k < 2; ++k) {
        float a = (g.x + 0.25 + 0.5 * k) * CELL, lag = (g.y + off) * CELL; if (a + lag > 0.999) continue;
        float la = trackRow(track, a, 5).x, lb = trackRow(track, a + lag, 5).x;
        // colour: the tonal centre averaged around each foot, plus a turn per section kind, so relatives share a colour
        float2 ka = 0, kb = 0; for (int q = -4; q <= 4; ++q) { ka += trackRow(track, a + q * CELL, 4).xy; kb += trackRow(track, a + lag + q * CELL, 4).xy; }
        float qa = track.read(uint2(a * 4096, 4)).w * 64 * 0.19 * 2 * M_PI_F, qb = track.read(uint2((a + lag) * 4096, 4)).w * 64 * 0.19 * 2 * M_PI_F;
        ka = float2x2(cos(qa), sin(qa), -sin(qa), cos(qa)) * ka; kb = float2x2(cos(qb), sin(qb), -sin(qb), cos(qb)) * kb;
        uint i = atomic_fetch_add_explicit(&st.n, 1, memory_order_relaxed); if (i >= MAXARCS) return;
        float far = mix(1.0, 0.10, smoothstep(0.26, 0.5, lag)), s = far * (v.y - st.thr * 0.85) / (st.top - st.thr * 0.85);
        arcs[i] = { a, lag, saturate(s) * sqrt(sqrt(la * lb)) * (0.35 + 0.65 * smoothstep(0.02, 0.1, v.y)), atan2(ka.y + kb.y, ka.x + kb.x) / (2 * M_PI_F) };
    }
}

// ---- geometry shared by ribs, fan and candles ----

struct Hall { float h, base, rise; };     // pixel y of the springing line, height of a track-long arch
inline Hall hall(constant U& u) { Hall v; v.h = u.h; v.base = u.h * (1 - u.p3 * 0.62); v.rise = v.base - 0.07 * u.h; return v; }
// Point j of 0..82 on a pointed arch from x a to b (track units): legs go down to the ground, a Gothic profile between.
// Each half is a circle arc centred OFF beyond the crown, so crowns have a ridge and nested arches cross as a net.
constant float OFF = 0.8;
inline float2 archPoint(constant U& u, Hall hl, float a, float b, uint j, thread float2& n) {
    float half_ = 0.5 * abs(b - a) * u.w, dir = b > a ? 1 : -1, top = hl.rise * min(1.0, 1.24 * pow(abs(b - a), u.p6));
    if (j == 0) { n = float2(-dir, 0); return float2(a * u.w, u.h); }
    if (j == 82) { n = float2(dir, 0); return float2(b * u.w, u.h); }
    float q = 1 - abs(float(j) - 41) / 40, side = j < 41 ? -1 : 1, k = q * q, R = 1 + OFF, norm = sqrt(1 + 2 * OFF);      // points gather at the foot, where it bends
    float2 t = float2(half_ * 2 * q, top * (2 * R - 2 * k) / (sqrt(2 * R - k) * norm));
    n = j == 41 ? float2(0, -1) : normalize(float2(side * dir * t.y, -t.x));
    return float2(0.5 * (a + b) * u.w + side * (1 - k) * half_ * dir, hl.base - top * q * sqrt(2 * R - k) / norm);
}
inline float4 toClip(constant U& u, float2 p) { return float4(p.x / u.w * 2 - 1, 1 - p.y / u.h * 2, 0, 1); }

// Glass colours, one turn: ember, amber, gold, amber, crimson, garnet
inline float3 glass(float h) {
    const float3 g[6] = { float3(1.0, 0.20, 0.02), float3(1.0, 0.40, 0.045), float3(1.0, 0.62, 0.13), float3(0.10, 0.50, 0.42), float3(0.62, 0.05, 0.20), float3(0.95, 0.08, 0.06) };
    float x = fract(h) * 6; int i = int(x); return mix(g[i], g[(i + 1) % 6], smoothstep(0.0, 1.0, x - i));
}

struct WV { float4 position [[position]]; };
vertex WV wipeV(const device StateR& st [[buffer(8)]], uint i [[vertex_id]]) {
    WV o; o.position = st.stage == 0 ? float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1) : float4(2, 2, 0, 1); return o; }
fragment float4 wipeF(WV in [[stage_in]]) { return float4(0, 0, 0, 1); }

struct RV { float4 position [[position]]; float3 c [[flat]]; float e, y; float hw [[flat]]; };
vertex RV ribV(constant U& u [[buffer(0)]], const device StateR& st [[buffer(8)]], const device Arc* arcs [[buffer(9)]], uint v [[vertex_id]], uint inst [[instance_id]]) {
    RV o = {}; o.position = float4(2, 2, 0, 1);
    uint i = st.stage * BATCH + inst; if (st.stage > MAXARCS / BATCH || i >= min(st.n, MAXARCS)) return o;
    Arc A = arcs[i]; Hall hl = hall(u); float2 n; float2 p = archPoint(u, hl, A.a, A.a + A.lag, v >> 1, n);
    float hw = 0.32 * u.scale, r = hw + 0.75; o.e = (v & 1) ? r : -r; o.hw = hw; o.position = toClip(u, p + n * o.e); o.y = p.y;
    float vary = 0.22 + 4.2 * pow(hash1(i * 31u + 7u), 7.0);
    o.c = glass(A.hue) * A.s * vary; return o;
}
fragment float4 ribF(RV in [[stage_in]], constant U& u [[buffer(0)]]) {
    float cov = saturate(in.hw + 0.5 - abs(in.e)); float hb = hall(u).base, leg = in.y > hb ? 0.05 + 0.95 * exp(-(in.y - hb) / (0.035 * u.h)) : 1;
    return float4(in.c, dot(in.c, float3(0.4, 0.4, 0.2))) * cov * leg;
}

// ---- the cursor's own arches: group 0 now, 1 the place a seek left, 2 the mouse ----

kernel void fanPass(constant U& u [[buffer(0)]], device State& st [[buffer(8)]], device Arc* fan [[buffer(9)]],
                    texture2d<float> r [[texture(8)]], uint id [[thread_position_in_grid]]) {
    for (uint grp = 0; grp < 3; ++grp) {
        if (grp == 1 && u.sinceSeek > 0.1) continue; if (grp == 2 && (u.hover < 0.02 || u.mouseX < 0)) continue;
        uint l = id & 511u; float dir = id & 512u ? -1 : 1; if (l < 3 || l * CELL < u.p2 * 0.01) continue;
        float pos = grp == 0 ? u.pos : grp == 1 ? u.seekFrom : u.mouseX / u.w, foot = pos + dir * l * CELL;
        if (foot < 0 || foot > 1) continue; float a = min(pos, foot);
        float3 v; for (int k = 0; k < 3; ++k) v[k] = r.sample(smp, float2(dir > 0 ? a : pos - (float(l) + k - 1) * CELL, (l + k - 0.5) * CELL)).r;
        if (v.y <= v.x || v.y < v.z) continue;
        float s = smoothstep(st.thr * 0.7, mix(st.thr, st.top, 0.6), v.y); if (st.thr < 0.0255) s = max(s, 0.3 * smoothstep(0.007, 0.018, v.y));   // little repetition: still hint at the nearest relatives
        if (s < 0.02) continue;
        float off = clamp(0.5 * (v.x - v.z) / min(v.x - 2 * v.y + v.z, -1e-5), -0.5, 0.5);
        device atomic_uint* c = grp == 0 ? &st.fan0 : grp == 1 ? &st.fan1 : &st.fan2;
        uint i = atomic_fetch_add_explicit(c, 1, memory_order_relaxed); if (i < FANMAX) fan[grp * FANMAX + i] = { pos, dir * (l + off) * CELL, s, 0 };
    }
}
inline uint fanCount(const device StateR& st, uint g) { return min(FANMAX, g == 0 ? st.fan0 : g == 1 ? st.fan1 : st.fan2); }

struct FV { float4 position [[position]]; float e, s, y; float str [[flat]]; float hw [[flat]]; float grp [[flat]]; float len [[flat]]; };
vertex FV fanV(constant U& u [[buffer(0)]], const device StateR& st [[buffer(8)]], const device Arc* fan [[buffer(9)]], uint v [[vertex_id]], uint inst [[instance_id]]) {
    FV o = {}; o.position = float4(2, 2, 0, 1); Arc A; uint g = inst / FANMAX;
    if (inst == 384) { if (u.sinceSeek > 0.9 || abs(u.pos - u.seekFrom) < 0.002) return o; A = { u.seekFrom, u.pos - u.seekFrom, 1, 0 }; }
    else { if (inst % FANMAX >= fanCount(st, g)) return o; A = fan[inst]; }
    Hall hl = hall(u); float2 n; float2 p = archPoint(u, hl, A.a, A.a + A.lag, v >> 1, n);
    float hw = (g == 3 ? 1.1 : 0.3 + 0.5 * A.s) * u.scale * clamp(u.h / (120 * u.scale), 0.5, 1.0), r = hw + 4 * u.scale;
    o.e = (v & 1) ? r : -r; o.position = toClip(u, p + n * o.e); o.s = clamp((float(v >> 1) - 1) / 80, 0.0, 1.0); o.y = p.y; o.str = A.s; o.hw = hw; o.grp = g; o.len = abs(A.lag) * u.w; return o;
}
constant float TRAVEL = 0.7;    // seconds a beat needs from the cursor to the far foot
inline float beatAt(constant U& u, constant float4* fine, float ago) {
    float f = clamp((u.t - ago) * u.fineRate, 0.0, u.fineCount - 2); uint i = uint(f);
    float4 q = mix(fine[i], fine[i + 1], fract(f)); return max(q.w, 0.55 * q.x * q.x * q.x);
}
fragment float4 fanF(FV in [[stage_in]], constant U& u [[buffer(0)]], constant float4* fine [[buffer(4)]], const device StateR& st [[buffer(8)]]) {
    float d = abs(in.e), core = saturate(in.hw + 0.5 - d), halo = exp(-d * d / (2.5 * u.scale * u.scale)) * 0.16;
    float3 hot = float3(1.0, 0.86, 0.62), amber = float3(1.0, 0.52, 0.16);
    if (in.grp > 2.5) {
        float head = smoothstep(0.0, 0.45, u.sinceSeek) * 1.08, behind = head - in.s;
        float tail = behind < 0 ? 0 : exp(-behind * 3.5); float f = 1 - smoothstep(0.45, 0.9, u.sinceSeek);
        float bead = exp(-behind * behind * in.len * in.len / (60 * u.scale * u.scale));
        return float4((hot * 1.6 * tail * (core + halo) + float3(3) * bead * (core + halo * 2)) * f, 0);
    }
    if (in.grp > 1.5) return float4(float3(0.45, 0.72, 1.0) * (core + halo) * in.str * 0.17 * u.hover, 0);
    float b = beatAt(u, fine, in.s * TRAVEL) * st.play, a = in.str * u.p4;
    a *= mix(1.0, mix(0.22, 1.0, smoothstep(0.02, 0.42, in.s)), saturate(float(fanCount(st, 0)) / 14));   // many arches share the root: keep it a bundle of lines, not a beam
    float I = 0.34 + 0.18 * u.loud + 1.5 * b * b; float3 c = mix(amber, hot, saturate(0.25 + b));
    if (in.grp > 0.5) I = 0.5 * saturate(1 - u.sinceSeek / 0.1);
    else { float grow = u.sinceSeek > 3 ? 2 : (1 - pow(1 - saturate(u.sinceSeek / 0.5), 2.0)) * 1.1; I *= smoothstep(0.0, 0.08, grow - in.s); }
    return float4(c * (core + halo) * a * I, 0);
}

inline float2 skyline(constant U& u, texture2d<float> track, float x, float ref) {    // pixel heights of peak and body
    float3 e = envelopeAt(track, x, 1 / u.w); float H = u.h * u.p3;
    float pk = max(e.y, -e.x) / ref; pk = pk / pow(1 + pow(pk, 6.0), 1.0 / 6) * 1.12;      // soft limit
    return float2(pk, min(e.z / ref * 1.5, pk * 0.86)) * H * 0.92 + 0.02 * u.h;
}
struct CV { float4 position [[position]]; float2 q; float str [[flat]]; float seed [[flat]]; };
vertex CV candleV(constant U& u [[buffer(0)]], constant float4* fine [[buffer(4)]], const device StateR& st [[buffer(8)]], const device Arc* fan [[buffer(9)]],
                  texture2d<float> track [[texture(0)]], uint v [[vertex_id]], uint inst [[instance_id]]) {
    CV o = {}; o.position = float4(2, 2, 0, 1); bool ray = inst >= FANMAX; inst &= FANMAX - 1; if (inst >= fanCount(st, 0)) return o;
    Arc A = fan[inst]; float x = A.a + A.lag; float b = beatAt(u, fine, TRAVEL) * st.play;
    float H = 0; for (int k = -2; k <= 2; ++k) H = max(H, skyline(u, track, x + k / u.w, st.peak).x);
    float size = (12 + 15 * A.s) * u.scale * (0.75 + 0.45 * b) * clamp(u.h / (120 * u.scale), 0.55, 1.2); float2 q = float2((v & 1) ? 1 : -1, (v & 2) ? 1 : 0);
    o.q = q; o.str = A.s * (0.7 + 0.9 * b) * (u.sinceSeek > 3 ? 1 : smoothstep(0.3, 0.6, u.sinceSeek)); o.seed = ray ? -1 : float(inst);
    if (ray) { o.position = toClip(u, float2(x * u.w + q.x * 7 * u.scale, u.h - q.y * H)); return o; }
    o.position = toClip(u, float2(x * u.w + q.x * size * 0.42, u.h - H + size * 0.08 - q.y * size)); return o;
}
fragment float4 candleF(CV in [[stage_in]], constant U& u [[buffer(0)]]) {
    if (in.seed < 0) { float d = abs(in.q.x) * 7; return float4(0, 0, 0, (exp(-d * d * 1.6) + 0.22 * exp(-d * d * 0.12)) * (0.25 + 0.75 * in.q.y) * in.str * u.p4); }
    float y = in.q.y, sway = (noise(float2(u.time * 5 + in.seed * 9, y * 1.5)) - 0.5) * y * 0.6;
    float w = 0.62 * sqrt(max(0.0, y)) * (1 - y) * 1.5; float d = abs(in.q.x - sway) - w;
    float f = smoothstep(0.12, -0.18, d) * smoothstep(1.0, 0.85, y);
    return float4(mix(float3(1.0, 0.42, 0.08), float3(1.0, 0.85, 0.55), smoothstep(0.0, -0.3, d)) * f * in.str * 1.6 * u.p4, 0);
}

// ---- picture ----

inline float4 soft(texture2d<float> t, float2 uv, float want) {   // smooth wide tap: four bilinear taps, cubic weights, one whole mip
    uint lod = min(uint(max(want + 0.5, 0.0)), t.get_num_mip_levels() - 1); float2 sz = float2(t.get_width(lod), t.get_height(lod)), p = uv * sz - 0.5, i = floor(p), f = p - i;
    float2 w0 = (1 - f) * (1 - f) * (1 - f) / 6, w1 = (4 - 6 * f * f + 3 * f * f * f) / 6, w3 = f * f * f / 6, w2 = 1 - w0 - w1 - w3;
    float2 g0 = w0 + w1, g1 = w2 + w3, a = (i - 0.5 + w1 / g0) / sz, b = (i + 1.5 + w3 / g1) / sz;
    #define T(q) t.sample(smpMip, q, level(lod))
    return g0.y * (g0.x * T(float2(a.x, a.y)) + g1.x * T(float2(b.x, a.y))) + g1.y * (g0.x * T(float2(a.x, b.y)) + g1.x * T(float2(b.x, b.y)));
}
inline float4 dens(float4 c) { return float4(c.rgb, dot(c.rgb, float3(0.4, 0.4, 0.2))); }
fragment float4 compose(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device StateR& st [[buffer(8)]],
                        texture2d<float> track [[texture(0)]], texture2d<float> vault [[texture(8)]], texture2d<float> light [[texture(9)]]) {
    float2 px = in.position.xy, uv = in.uv; float S = u.scale, cx = u.pos * u.w, dx = px.x - cx, ad = abs(dx);
    // light front: eases from the old place to the new one after a seek
    float hd = min(1.0, smoothstep(0.0, 0.45, u.sinceSeek) * 1.08), hq = 1 - abs(2 * hd - 1),
          k = hd < 0.5 ? 0.5 * hq * hq : 1 - 0.5 * hq * hq,                               // archPoint's spacing: stays under the bead
          front = mix(u.seekFrom, u.pos, k) * u.w;
    float played = smoothstep(0.7, -0.7, px.x - front);
    float2 sky = skyline(u, track, uv.x, st.peak); float yb = u.h - px.y;                        // height above the ground
    float stone = saturate(sky.x - yb + 0.5), body = saturate(sky.y - yb + 0.5);
    float lod = log2(max(u.h / 260, 0.25));
    float near = exp(-ad / (26 * S)), wide = 1 / (1 + ad * ad / (90 * 90 * S * S));

    float4 rib = dens(vault.sample(smp, uv)), haze = dens(soft(vault, uv, 3.2 + lod)), fog = dens(soft(vault, uv, 5.0 + lod));
    float4 beam = light.sample(smp, uv); beam.rgb /= 1 + 0.28 * max(beam.r, beam.b); float4 bloom = soft(light, uv, 2.5 + lod), bloom2 = soft(light, uv, 3.9 + lod);
    float up = saturate(1 - uv.y);

    // the eye adapts locally: a crowded part of the vault shows its ribs, not a white-out
    float adapt = mix(0.42, 0.34, played) / (0.22 + 0.9 * fog.a + 0.35 * haze.a), wash = 0.34 / (0.5 + fog.a);
    rib *= adapt; haze *= wash; fog *= wash;
    if (u.dark > 0.5) {
        float G = u.p7, R = u.p0;
        float3 cool = float3(0.16, 0.30, 0.62);
        float3 ribP = rib.rgb * rib.a * rib.a * 1.1 / (0.12 + rib.a * rib.a) * 0.8 + rib.rgb * 0.10 + haze.rgb * 0.07 * G + fog.rgb * 0.05 * G, ribU = (cool * rib.a * (0.45 + rib.a) + 0.07 * rib.rgb + cool * (haze.a * 0.16 + fog.a * 0.12) * G) * u.p5;
        float3 c = mix(float3(0.004, 0.007, 0.018), float3(0.020, 0.010, 0.007), played) * (0.5 + 0.9 * uv.y);
        c += mix(ribU, ribP, played) * R * (1 + 1.2 * near);
        c += (bloom.rgb * 0.75 + bloom2.rgb * 0.6) * G + beam.rgb;
        c *= 1 - 0.45 * exp(-max(yb - sky.x, 0.0) / (2.2 * S));                                 // the skyline stands clear of the ribs behind it
        if (stone > 0) {
            float2 muv = float2(uv.x, 1 - (2 * sky.x - yb) / u.h);                       // mirror in the polished stone
            float4 mir = dens(soft(vault, muv, 2.0 + lod)), mirL = soft(light, muv, 2.0 + lod), over = dens(soft(vault, float2(uv.x, 1 - sky.x / u.h - 0.06), 4.0 + lod));
            mir *= 0.34 / (0.5 + mir.a); over *= 0.34 / (0.5 + over.a);
            // stone: dark glassy peaks in front of the vault, a lighter body, an edge that catches what hangs above it
            float3 lit = mix(cool * (over.a * 0.5) * u.p5 * 1.5, mix(float3(dot(over.rgb, float3(0.45, 0.45, 0.1))), over.rgb, 0.35) * 0.9, played) * R + bloom2.rgb * 0.7 * G;
            float depth = saturate(yb / max(sky.x, 1.0));
            float3 mat = mix(float3(0.016, 0.026, 0.052), float3(0.062, 0.054, 0.044), played);
            float3 st0 = mat * (0.35 + 1.9 * depth) + mix(cool * mir.a * u.p5, mir.rgb, played) * R * 0.16 * depth + mirL.rgb * 0.22 * depth;
            float3 st1 = mat * (0.45 + 7.5 * depth * depth) + lit * (0.03 + 0.42 * depth * depth) * (0.5 + mat * 6);
            float3 s = mix(st0, st1, body);
            // relief: the cursor is the lamp, so faces turned towards it are lit and the others fall into shade
            float slope = skyline(u, track, uv.x + 2.0 * S / u.w, st.peak).x - skyline(u, track, uv.x - 2.0 * S / u.w, st.peak).x;
            float face = slope / (abs(slope) + 9 * S) * dx / (ad + 12 * S);
            s *= 1 + (0.45 + 0.35 * wide) * face * (0.4 + 0.6 * depth);
            s += float3(1.0, 0.86, 0.66) * (0.30 * near + 0.05 * wide) * (0.3 + 0.7 * body) * depth;
            float edge = saturate(1 - abs(sky.x - yb - 0.5 * S) / (0.6 * S)); s += (mat * 3.5 + lit * 0.8) * edge;
            c = mix(c, s, stone);
        }
        c += bloom.rgb * stone * 0.10 + float3(1.0, 0.66, 0.30) * beam.a * stone * 0.7;
        // shaft
        float pulse = 0.8 + 0.5 * u.bass * st.play;
        float halo = exp(-ad / (3.0 * S)) * 0.35 + exp(-ad / (14 * S)) * 0.10 * pulse;
        c += float3(1.0, 0.88, 0.70) * halo * (0.6 + 0.6 * uv.y);
        c = aces(c * 1.15);
        c = mix(c, float3(1.15), saturate(0.75 * S + 0.5 - ad));
        c += (hash1(px + fract(u.time) * 61) - 0.5) / 400;
        return float4(max(c, 0.0), 1);
    }
    // light mode: an engraving. Hairlines are ink, the played side is inked in colour, the fan in the accent colours
    float3 paper = mix(bgCol(u), float3(0.93, 0.91, 0.86), 0.5) * (1 + 0.05 * (1 - uv.y));
    float line = saturate(rib.a * rib.a * 1.6 / (0.10 + rib.a * rib.a)) * u.p0; float3 hue = rib.rgb / max(rib.a, 1e-3);
    float3 absorbP = float3(1.05, 1.75, 2.5) + (1 - saturate(hue)) * float3(0.5, 0.6, 0.4), absorbU = float3(1.5, 1.2, 0.8);
    float3 ink = mix(absorbU * (line * 1.15 * u.p5 + 0.08 * fog.a * u.p7), absorbP * (line * 0.75 + 0.05 * fog.a * u.p7), played);
    float3 c = paper * exp(-ink);
    float3 stoneU = mix(float3(0.22, 0.29, 0.44), float3(0.10, 0.145, 0.26), body), stoneP = mix(float3(0.16, 0.095, 0.055), float3(0.045, 0.024, 0.014), body);
    float3 s = mix(stoneU, stoneP, played); s *= 0.85 + 0.35 * saturate(yb / max(sky.x, 1.0));
    c = mix(c, s, stone * 0.96);
    float3 fanInk = 1.15 - accent(u); float be = dot(beam.rgb, float3(0.333)), gl = dot(bloom.rgb, float3(0.333));
    float3 inked = c * exp(-fanInk * (min(be * 5, 3.5) + gl * 0.5 * u.p7) * (1 - 0.8 * stone));
    c = mix(inked, max(inked, accent(u)), saturate(be * 1.2) * 0.4);
    c = mix(c, c * float3(0.80, 0.84, 0.95), near * 0.8);
    c = mix(c, float3(0.02, 0.03, 0.06), saturate(0.75 * S + 0.5 - ad));
    return float4(saturate(c), 1);
}
