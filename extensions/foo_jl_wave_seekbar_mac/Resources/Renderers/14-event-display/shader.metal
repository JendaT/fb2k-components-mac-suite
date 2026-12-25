// Event Display: hits are collisions in a bubble chamber, every track is a closed-form logarithmic spiral.
struct Cell { float x, strength, reach, bal, loud, rank, frame, valid; };
struct Trk { float x0, y0, kap, th0, L, n, band, z, amp, hash, rest, kind; };   // rest: kap without the field; kind 0 hit, 1 section pair, 2 neutral line
// state: 0 envelope gain, 1 play ease, 2 event count, 8.. events (frame, strength, loud, balance) x 12
constant float LOSS = 0.85;          // share of the momentum lost along a track
constant int BANDS = 7;

inline float2 cmul(float2 a, float2 b) { return float2(a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x); }
// Point at share f of a track whose radius shrinks linearly with arc length. Heading = th0 + kap * ln(1 / z), z = 1 - LOSS f.
inline float2 spiral(float L, float th0, float kap, float f) {
    float z = 1 - LOSS * f, a = -kap * log(z);
    float2 e = float2(1, 0) - z * float2(cos(a), sin(a));
    e = cmul(e, float2(1, kap)) / (1 + kap * kap);
    return cmul(e, float2(cos(th0), sin(th0))) * (L / LOSS);
}
inline float env(texture2d<float> track, float x, float px, float gain) {
    float3 e = envelopeAt(track, x, px);
    float v = max(-e.x, e.y) * gain; v *= v; return sqrt(v / sqrt(1 + v * v));   // soft knee, so one spike does not flatten the rest
}
// Small strips get fewer, larger collisions
inline float tiny(constant U& u) { return saturate((130 - u.h / u.scale) / 70); }
// Light and field changes leave the cursor at finite speed: x px away you see the music as it was d/speed ago.
inline float feat(const device float4* ff, constant U& u, float t, int k) {
    float x = clamp(t * u.fineRate, 0.0, u.fineCount - 2); int f = int(x); return mix(ff[f][k], ff[f + 1][k], x - f);
}
// Developed (1) or latent (0) at pixel x, with the recompression wave after a seek. y: size factor, z: flash
inline float3 develop(constant U& u, float x) {
    float now = smoothstep(0.75, -0.75, x - u.pos * u.w), was = x < u.seekFrom * u.w ? 1.0 : 0.0;
    if (u.sinceSeek > 1.5) return float3(now, 1, 0);
    float a = u.sinceSeek - 0.10 - abs(x - u.pos * u.w) / (3.2 * u.w);
    float squeeze = 1 - 0.7 * smoothstep(0.0, 0.10, u.sinceSeek);
    if (a < 0) return float3(was, squeeze, 0);
    float grow = 1 - 0.7 * exp(-a * 14) + 0.5 * exp(-a * 9) * sin(min(a * 16, 3.14159));
    return float3(mix(was, now, smoothstep(0.0, 0.02, a)), grow, smoothstep(0.0, 0.035, a) * exp(-a * 17));
}

kernel void peakBins(texture2d<float> track [[texture(0)]], device float* bins [[buffer(8)]], uint i [[thread_position_in_grid]]) {
    float m = 0;
    for (uint c = 0; c < 64; ++c) { float4 l = track.read(uint2(i * 64 + c, 0)), r = track.read(uint2(i * 64 + c, 1)); m = max(m, max(max(-l.x, l.y), max(-r.x, r.y))); }
    bins[i] = m;
}
// Half heights (0..1 of the strip's half) of the vapour body: x rms left, y rms right, z peak, w brightness.
// Every track column under a bell about 5 pt wide counts, so nothing shimmers or combs at any strip width.
kernel void condense(constant U& u [[buffer(0)]], device float4* body [[buffer(8)]], const device float* st [[buffer(9)]],
                     texture2d<float> track [[texture(0)]], uint i [[thread_position_in_grid]]) {
    float sig = max(1.0, 2.0 * u.scale / u.w * 4096), ws = 0; int R = min(int(sig * 2.2 + 1), 40); float4 s = 0;
    for (int k = -R; k <= R; ++k) {
        uint c = uint(clamp(int(i) + k, 0, 4095)); float w = exp(-0.5 * k * k / (sig * sig)); ws += w;
        float4 l = track.read(uint2(c, 0)), r = track.read(uint2(c, 1));
        s += w * float4(l.z, r.z, 0.5 * max(max(-l.x, l.y), max(-r.x, r.y)), track.read(uint2(c, 3)).y);
    }
    s /= ws; float3 v = s.xyz * 2.1 * st[0]; v *= v; body[i] = float4(pow(sqrt(v / sqrt(1 + v * v)), 1.3), s.w);
}
kernel void follow(constant U& u [[buffer(0)]], const device float4* ff [[buffer(4)]], const device float* bins [[buffer(8)]], device float* st [[buffer(9)]], device uint* showers [[buffer(10)]],
                   texture2d<float> track [[texture(0)]], uint i [[thread_position_in_grid]]) {
    float s = 0; for (int k = 0; k < 64; ++k) s += pow(bins[k], 3.0);
    st[0] = 1.0 / max(pow(s / 64, 1 / 3.0), 0.02);
    st[1] += (u.playing - st[1]) * (1 - exp(-u.dt * 5));
    int n = 0, now = int(u.t * u.fineRate);
    for (int f = now; f > max(1, now - fineFrames(u, 110)) && n < 12; --f) {
        float o = ff[f].w;
        if (o < 0.12 || o < ff[f - 1].w || o <= ff[min(f + 1, int(u.fineCount) - 1)].w) continue;
        float x = float(f) / u.fineRate / u.dur;
        float l = trackRow(track, x, 0).z, r = trackRow(track, x, 1).z;
        st[8 + n * 4] = f; st[9 + n * 4] = o; st[10 + n * 4] = env(track, x, 6 / u.w, st[0]); st[11 + n * 4] = (l - r) / (l + r + 1e-4);
        ++n;
    }
    st[2] = n; showers[0] = 128; showers[1] = n * 16;
}
kernel void findHits(constant U& u [[buffer(0)]], const device float4* ff [[buffer(4)]], device Cell* cells [[buffer(8)]], const device float* st [[buffer(9)]],
                     texture2d<float> track [[texture(0)]], uint i [[thread_position_in_grid]]) {
    float n = min(512.0, floor(u.w / (7 * (1 + 0.7 * tiny(u)) * u.scale)));
    Cell c = {}; 
    if (i < n) {
        int a = int(i / n * u.fineCount), b = min(int((i + 1) / n * u.fineCount), int(u.fineCount)), best = a; float m = -1;
        for (int f = a; f < b; ++f) if (ff[f].w > m) { m = ff[f].w; best = f; }
        c.x = (best + 0.5) / u.fineCount; c.frame = best;
        c.reach = env(track, c.x, 12 / u.w, st[0]);
        c.loud = trackRow(track, c.x, 2).w;
        c.strength = m; c.valid = m > u.p2 && c.reach > 0.02;
        float l = trackRow(track, c.x, 0).z, r = trackRow(track, c.x, 1).z;
        c.bal = (l - r) / (l + r + 1e-4);
    }
    cells[i] = c;
}
// The tracks as they lie without the field: once per change
kernel void shapeTracks(constant U& u [[buffer(0)]], const device uchar* fs [[buffer(3)]], constant float4* segs [[buffer(5)]],
                        const device Cell* cells [[buffer(8)]], const device float* st [[buffer(9)]], device Trk* out [[buffer(10)]],
                        texture2d<float> track [[texture(0)]], uint i [[thread_position_in_grid]]) {
    Trk t = {}; float H = u.h * 0.5, reach = 0;
    if (i < 512u * BANDS) {
        int ci = i / BANDS, b = i % BANDS; Cell c = cells[ci];
        if (c.valid > 0 && b < int(u.p3 + 0.5)) {
            // rank among neighbours: one large event per 50 pt at most, a few middling ones, few small
            float me = c.strength * (0.3 + c.reach) + 0.02 * hash1(uint(ci)); int over3 = 0, over1 = 0, over2 = 0, span = tiny(u) > 0.5 ? 4 : 7;                    // about 50 pt either way
            for (int k = -span; k <= span; ++k) { int j = ci + k; if (k == 0 || j < 0 || j > 511) continue; float o = cells[j].strength * (0.3 + cells[j].reach) + 0.02 * hash1(uint(j)); if (o > me) { ++over3; if (abs(k) < 2) ++over1; if (abs(k) < 4) ++over2; } }
            float rank = over3 == 0 ? 1.0 : over2 == 0 ? 0.5 : 0.0; bool drop = rank == 0 && (over1 > 0 || b % 2 == 0);
            float e = 0; int f = min(int(c.frame) + 1, int(u.fineCount) - 1); for (int k = 0; k < 9; ++k) e = max(e, float(fs[f * 64 + b * 9 + k]) * (1.0 / 255.0));
            float3 h = hash3(i * 31u + 7u); float h4 = hash1(i * 77u + 5u), g = b / float(BANDS - 1);
            float size = mix(1.0, 0.24, pow(g, 0.7)) * mix(mix(0.25, 0.75, h.x), 1.1, rank) * (0.55 + 0.6 * e);
            reach = drop ? 0.0 : pow(c.reach, 1.3) * min(size * (1 + 0.45 * tiny(u)), 1.0) * H * 1.18 * u.p4;
            t.x0 = c.x * u.w; t.y0 = 0; t.band = g; t.hash = h4; t.kind = 0;
            float turns = mix(1.3, 9.0, g * g) * mix(0.75, 1.35, h.y);
            float q = (c.bal * 6 + (h.z * 2 - 1)) > 0 ? -1.0 : 1.0;           // left: curls up
            t.kap = q * turns;
            t.th0 = (h4 < 0.7 ? -q : q) * 0.01745329 * (18 + 55 * hash1(i * 13u + 3u));  // most leave against their curl and arch over
            t.z = (hash1(i * 5u + 1u) * 2 - 1); t.z = t.z * abs(t.z);
            t.amp = (0.3 + 0.7 * e) * mix(0.15, 1.0, rank) * mix(1.0, 0.75, g);
        }
    } else {                                                                  // section changes: a neutral decays off the beam
        int k = i - 512 * BANDS, sg = k / 2 + 1, side = k & 1;
        if (sg < int(u.segCount) && sg < 64) {
            // a heavy, nearly straight partner and a light one that curls. Louder section: upwards; bigger change: wider and longer.
            float x = segs[sg].x, jump = segs[sg].w - segs[sg - 1].w; float3 h = hash3(uint(sg) * 57u + 5u), h2 = hash3(uint(sg) * 131u + 9u);
            float nov = saturate(trackRow(track, x, 3).w), big = saturate(0.7 * nov * nov + 1.8 * abs(jump)) * (0.35 + 0.65 * h2.x), up = jump >= 0 ? -1.0 : 1.0;
            bool light = side == (h.x < 0.5 ? 0 : 1); float sgn = side ? -1.0 : 1.0;
            t.x0 = x * u.w + mix(6.0, 34.0, h2.y) * u.scale; t.y0 = up * H * mix(0.30, 0.62, h.y);
            t.th0 = up * mix(-0.15, 0.75, h.z) + sgn * mix(0.10, 0.42, big) * (light ? 1.3 : 0.5);
            t.kap = sgn * (light ? mix(0.7, 5.0, h2.z * h2.z) : mix(0.1, 0.9, h.z));
            t.kind = 1; t.amp = ((light ? 0.42 : 0.52) + 0.2 * big) * (1 - 0.45 * tiny(u)); t.hash = h.x; t.band = light ? 0.8 : 0.4; reach = H * mix(0.12, 0.62, big) * (light ? 0.7 : 1.0);
        }
    }
    if (reach > 0.4) {
        float k0 = t.kap * u.p0, ym = 1e-3, xm = 1e-3;
        for (int s = 1; s <= 24; ++s) { float2 p = spiral(1, t.th0, k0, s / 24.0); ym = max(ym, abs(p.y)); xm = max(xm, abs(p.x)); }
        t.L = min(reach / ym, max(reach, 14 * u.scale) * (t.kind > 0 ? 1.7 : 2.3) / xm);
        t.rest = k0;
        float sp = mix(4.6, 2.9, t.band) * u.scale / 2 * (t.kind > 0 ? 1.0 : mix(1.35, 0.9, t.amp));
        t.n = clamp(t.L / max(sp, 1.0), 5.0, 128.0);
    }
    out[i] = t;
}

// The tracks that can be drawn, in their order, and the longest one's bubbles
kernel void listTracks(const device Trk* trk [[buffer(8)]], device ushort* live [[buffer(9)]], device uint* count [[buffer(10)]]) {
    uint n = 0; float most = 0;
    for (uint i = 0; i < 512u * BANDS + 128u; ++i) if (trk[i].n > 0) { live[n++] = ushort(i); most = max(most, trk[i].n); }
    count[0] = uint(ceil(most)); count[1] = n;
}
// The field: a follower of the bass, arriving from the cursor at 1400 pt/s
kernel void bendTracks(constant U& u [[buffer(0)]], const device float4* ff [[buffer(4)]], const device float* st [[buffer(8)]], device Trk* trk [[buffer(9)]], uint i [[thread_position_in_grid]]) {
    if (!(trk[i].n > 0)) return;
    float te = u.t - abs(trk[i].x0 - u.pos * u.w) / (1400 * u.scale), acc = 0, ws = 0;
    for (int s = 0; s < 24; ++s) { float w = exp(-s * 0.13) * (1 - exp(-(s + 1) * 0.5)); acc += w * feat(ff, u, te - s / 60.0, 0); ws += w; }
    trk[i].kap = trk[i].rest * (1 + u.p1 * (acc / ws) * st[1]);
}

struct Bub { float4 position [[position]]; float size [[point_size]]; float span [[flat]]; float3 col [[flat]]; float soft [[flat]]; };
inline Bub cull() { Bub b; b.position = float4(-9, -9, 0, 1); b.size = 0; b.span = 0; b.col = 0; b.soft = 0; return b; }
inline Bub bub(constant U& u, float2 p, float diam, float3 col, float soft) {
    Bub b; b.position = float4(p / float2(u.w, u.h) * float2(2, -2) + float2(-1, 1), 0, 1);
    float d = max(diam, 1.3); col *= saturate(diam / 1.3);                     // never thinner than the pixel grid
    b.size = b.span = d + 1.5 + soft; b.col = col; b.soft = soft; return b;
}
fragment float4 bubbleF(Bub in [[stage_in]], float2 pc [[point_coord]]) {
    float r = length(pc - 0.5) * in.span, R = (in.span - 1.5 - in.soft) * 0.5;
    float a = smoothstep(R + 0.75 + in.soft * 0.5, R - 0.75 - in.soft * 0.5, r);
    float glass = R > 2.2 ? mix(0.55, 1.35, smoothstep(R * 0.35, R * 0.9, r)) + 1.2 * smoothstep(R * 0.35, 0.0, length((pc - 0.5) * in.span + R * 0.32)) : 1.0;
    float k = R * R / ((R + in.soft * 0.4) * (R + in.soft * 0.4));
    return float4(in.col * (a * glass * k), a * k);
}
// Bubble colour: light scattered (dark) or light absorbed (light mode)
inline float3 charge(constant U& u, float q, float amt) {
    float3 s = u.dark > 0.5 ? float3(0.80, 0.90, 1.0) : float3(1.0, 0.94, 0.90);
    float3 w = u.dark > 0.5 ? float3(1.0, 0.66, 0.36) : float3(0.62, 1.0, 1.15), c = u.dark > 0.5 ? float3(0.36, 0.72, 1.0) : float3(1.2, 0.85, 0.55);
    return mix(s, q < 0 ? w : c, amt);
}
inline float lampLight(constant U& u, const device float4* ff, float x, float ease) {   // kick flash rolling out over the plate
    float d = abs(x - u.pos * u.w) / u.scale, te = u.t - d / 1400, k = 0;
    for (int s = 0; s < 6; ++s) k = max(k, feat(ff, u, te - s / 60.0, 0) * exp(-s * 0.35));
    return 1.1 * exp(-d / 70) + k * k * ease * 1.1 * exp(-d / 420);
}

vertex Bub beamV(constant U& u [[buffer(0)]], const device float4* ff [[buffer(4)]], const device float* st [[buffer(8)]], texture2d<float> track [[texture(0)]], uint i [[vertex_id]]) {
    float3 h = hash3(i * 3u + 11u); bool core = i % 8 == 0;
    if (!core && hash1(i * 29u + 3u) > u.w * u.h / (u.scale * u.scale) / 210000.0) return cull();         // same density on a small strip
    float n = core ? 4096 : 32768, x = ((core ? i / 8 : i) + h.x) / n * u.w;
    if (core) { float sp = 2.2 * u.scale; x = (i / 8 + 0.5) * sp; if (x > u.w) return cull(); }
    float e = env(track, x / u.w, 1.5 / u.w, st[0]);
    float g = (h.y + hash1(i * 7u + 1u) + hash1(i * 13u + 2u) - 1.5) / 1.5;    // -1..1, bell
    e = pow(e, 1.3) * u.h * 0.5; bool rim = !core && i % 3 == 0;                  // rim: stray bubbles that settle on the peak envelope
    float y = core ? 0 : rim ? (h.z < 0.5 ? -1 : 1) * e * (0.86 - 0.30 * h.y * h.y) : g * abs(g) * e * 0.8;
    float3 dv = develop(u, x);
    float3 c = charge(u, 1, 0.25);
    float pale = u.dark > 0.5 ? 1.0 : 1.7;
    float a = core ? mix(0.34 * pale, 0.48, dv.x) * saturate(0.35 + u.h / u.scale / 200) : mix(0.16 * pale, rim ? 0.15 : 0.07, dv.x) * (rim ? 1.0 : 0.25 + 0.75 * h.z);
    float light = 1 + lampLight(u, ff, x, st[1]) * dv.x;
    return bub(u, float2(x, u.h * 0.5 + y), (core ? 1.5 : 0.8 + 0.5 * h.z) * u.scale * u.p5 * dv.y, c * a * light * (1 + dv.z * 1.5), 0);
}
vertex Bub trackV(constant U& u [[buffer(0)]], const device float4* ff [[buffer(4)]], const device Trk* trk [[buffer(8)]], const device float* st [[buffer(9)]],
                  const device ushort* live [[buffer(10)]], uint i [[vertex_id]], uint j [[instance_id]]) {
    Trk t = trk[live[j]]; if (i >= t.n) return cull();
    float s = (i + 0.5) / t.n; if (s > 1) return cull();
    float f = 1 - pow(1 - s, 1.3);                                             // slower particles boil denser
    float2 p = spiral(t.L, t.th0, t.kap, f); p.x += t.x0; p.y += u.h * 0.5 + t.y0;
    p += t.z * u.hover * (float2(u.mouseX / u.w, u.mouseY / u.h) - 0.5) * float2(-14, -7) * u.scale;   // depth: two eyes on the plate
    if (p.x < -20 || p.x > u.w + 20 || p.y < -20 || p.y > u.h + 20) return cull();
    float3 dv = develop(u, p.x); float md = (p.x - u.mouseX) / (60 * u.scale), hov = u.hover * exp(-md * md);
    float latent = u.p6 * (u.dark > 0.5 ? 1.0 : 1.4) * (t.kind > 0 ? 1.0 : t.amp > 0.55 ? 1.0 : 0.25) + hov * 0.4 * t.amp;
    float dev = dv.x; if (dev < 0.5 && (latent < 0.01 || (i % 2 == 1 && hov < 0.1))) return cull();
    float a = mix(t.kind > 0 ? latent * t.amp * 1.6 : latent, t.amp, dev);
    float amt = t.kind > 0 ? 0.0 : dev * smoothstep(0.1, 0.8, t.amp);
    float3 c = t.kind > 0 ? (u.dark > 0.5 ? float3(0.62, 1.0, 0.78) : float3(1.5, 0.45, 0.85)) : charge(u, t.kap, amt);
    float light = 1 + lampLight(u, ff, p.x, st[1]) * dev;
    float depth = abs(t.z), soft = depth > 0.45 && t.kind < 0.5 ? (depth - 0.45) * 5 * u.scale : 0;
    float d = mix(0.85, 1.5, saturate(t.amp)) * (1 + 0.35 * s) * u.scale * u.p5 * mix(0.8, 1.0, dev) * dv.y;
    if (i + 1.5 > t.n) { d *= 1.7; a *= 1.4; }                                 // the stopping point
    return bub(u, p, d, c * a * light * (1 + dv.z * 1.5), soft);
}
// The collisions of the last 1.8 s: born at the beam, drawn in real time, ahead of the cursor too
vertex Bub showerV(constant U& u [[buffer(0)]], const device float4* ff [[buffer(4)]], const device float* st [[buffer(8)]], uint i [[vertex_id]], uint j [[instance_id]]) {
    int e = j / 16, b = j % 16; if (e >= int(st[2])) return cull();
    float fr = st[8 + e * 4], str = st[9 + e * 4], loud = st[10 + e * 4], bal = st[11 + e * 4], age = u.t - fr / u.fineRate;
    if (age < 0 || age > 1.8 || b > 3 + str * 12 * (0.3 + 0.7 * loud)) return cull();
    uint seed = uint(fr) * 16u + b; float3 h = hash3(seed * 19u + 3u), h2 = hash3(seed * 23u + 9u);
    float g = b / 15.0, q = (bal * 5 + h.x * 2 - 1) > 0 ? -1.0 : 1.0;
    float kap = q * mix(1.0, 8.0, g * g) * (0.7 + 0.7 * h.y) * u.p0 * (1 + u.p1 * u.bass);
    float th = (h.z < 0.6 ? -q : q) * 0.01745329 * (12 + 70 * h2.x); if (h2.y < 0.3) th = M_PI_F - th;
    float L = u.h * (0.20 + 0.85 * loud * sqrt(loud)) * (0.4 + 0.6 * str) * mix(1.5, 0.7, g) * (0.6 + 0.7 * h2.z) * u.p4;
    float n = min(128.0, L / (1.55 * u.scale)); if (i >= n) return cull();
    float s = (i + 0.5) / n, grown = 1 - exp(-age * 7), since = age - (-log(max(1 - s, 0.004)) / 7);
    if (s > grown) return cull();
    float2 p = spiral(L, th, kap, 1 - pow(1 - s, 1.2)); p.x += fr / u.fineRate / u.dur * u.w; p.y += u.h * 0.5;
    float fade = exp(-age * 2.0) * smoothstep(1.8, 1.2, age) * st[1] * smoothstep(0.0, 0.25, u.sinceSeek);
    float head = exp(-since * 14);
    float3 hot = u.dark > 0.5 ? mix(float3(1.0, 0.30, 0.07), float3(1.0, 0.80, 0.50), head) : float3(0.10, 1.0, 1.5);
    return bub(u, p, (1.25 + 0.9 * head) * u.scale * u.p5, hot * fade * (0.9 + 2.2 * head) * (0.5 + 0.6 * str), 0);
}

fragment float4 compose(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float4* ff [[buffer(4)]], const device float* st [[buffer(8)]],
                        const device float4* body [[buffer(9)]], texture2d<float> plate [[texture(8)]]) {
    float2 px = in.position.xy; float S = u.scale, cx = u.pos * u.w, dx = px.x - cx, y = (px.y - u.h * 0.5) / (u.h * 0.5);
    float3 b = plate.read(uint2(px)).rgb;
    float ml = clamp(log2(260 / u.h), -1.0, 2.0);
    float3 halo = plate.sample(smpMip, in.uv, level(max(2.5 - ml, 0.0))).rgb * 0.55 + plate.sample(smpMip, in.uv, level(4.5 - ml)).rgb * 0.45;
    float3 dv = develop(u, px.x);
    float lamp = lampLight(u, ff, px.x, st[1]);
    float grain = hash1(px) - 0.5;
    // vapour: a continuous body to the rms envelope (left up, right down), a thinner haze to the peaks
    float bx = clamp(px.x / u.w * 4096 - 0.5, 0.0, 4094.99); float4 bd = mix(body[int(bx)], body[int(bx) + 1], fract(bx)); float ay = abs(y), rm = y < 0 ? bd.x : bd.y, soft = 1.6 * S / (u.h * 0.5);
    float2 q = px / S; float wisp = 0.62 + 0.76 * fbm(float2(q.x * 0.045 - u.time * 0.10, q.y * 0.085 + u.time * 0.03), 3);
    float fill = smoothstep(rm + soft, rm - soft, ay) * (0.62 + 0.38 * pow(saturate(ay / max(rm, 0.02)), 2.0));
    float haze = smoothstep(bd.z + soft, bd.z - soft * 3, ay) * 0.30;
    float vap = (fill + haze) * wisp * smoothstep(0.0, 0.05, bd.z);
    float fresh = dv.x * exp(-max(-dx, 0.0) / (90 * S));                       // still condensing just behind the particle
    // fiducials: a cross a minute on two glass planes, a tick every ten seconds at the rim
    float sec = px.x / u.w * u.dur, pps = u.w / u.dur, m = (sec - 60 * round(sec / 60)) * pps, tick = abs(sec - 10 * round(sec / 10)) * pps;
    float fid = 0;
    if (round(sec / 60) > 0) for (int k = 0; k < 2; ++k) {
        float2 d = abs(float2(m, abs(px.y - u.h * 0.5) - u.h * 0.36) + (k ? float2(2.5, 1.5) * S : 0) + (k ? 1.0 : 0.3) * u.hover * (float2(u.mouseX / u.w, 0.5) - 0.5) * 8 * S);
        fid += (min(d.x, d.y) < 0.5 * S && max(d.x, d.y) < 5 * S ? 1.0 : 0.0) * (k ? 0.35 : 1.0);
    }
    fid += tick < 0.5 && u.h * 0.5 - abs(px.y - u.h * 0.5) < 3 * S ? 0.6 : 0.0;
    fid *= u.p7;
    float onset = u.onset * st[1];
    float line = smoothstep(0.9 * S, 0.35 * S, abs(dx)), dot = length(float2(dx, px.y - u.h * 0.5)) / S;
    float hovl = u.hover * smoothstep(0.75, 0.25, abs(px.x - u.mouseX) / S) * 0.4;
    float3 c;
    if (u.dark > 0.5) {
        float3 deep = mix(float3(0.0035, 0.0050, 0.0062), float3(0.0085, 0.0150, 0.0175), dv.x);
        c = deep * (1.25 - 0.75 * y * y) * (1 + 0.12 * grain);
        c += float3(0.055, 0.030, 0.014) * lamp * exp(-y * y * 2.5) * mix(0.35, 1.0, dv.x);
        c += mix(float3(0.030, 0.050, 0.082), float3(0.034, 0.078, 0.080), bd.w) * 1.35 * vap * mix(0.32, 1.0 + 0.5 * lamp, dv.x);
        c += float3(0.085, 0.045, 0.022) * vap * fresh * (0.5 + u.bass * st[1]);
        c += halo * 0.25 + b * 0.66;
        c += float3(0.16, 0.20, 0.21) * fid * mix(0.4, 1.0, dv.x);
        c = c / (1 + 0.42 * max(c.r, max(c.g, c.b)));                          // film shoulder, hue kept
        c = mix(c, float3(1.0, 0.86, 0.70) * (0.95 + 0.9 * onset), line * (0.85 - 0.35 * y * y));
        c += float3(1.0, 0.55, 0.25) * (exp(-abs(dx) / (3 * S)) * 0.10 * (1 + 2 * onset));
        c += float3(1.0, 0.9, 0.8) * (1.6 * smoothstep(3.2, 1.6, dot) + 0.5 * exp(-dot / 5) * (0.5 + onset));
        c += float3(0.6, 0.7, 0.8) * hovl + dv.z * float3(0.05, 0.035, 0.02);
    } else {
        float3 paper = mix(float3(0.80, 0.83, 0.80), float3(0.66, 0.71, 0.66), dv.x) * (1.03 - 0.13 * y * y) * (1 + 0.05 * grain);
        paper *= 1 + 0.12 * saturate(lamp) * exp(-y * y * 2) + 0.15 * dv.z;
        c = paper * exp(-(b + halo * 0.33) * mix(2.6, 1.6, dv.x) - float3(1.15, 0.80, 0.62) * vap * mix(0.30, 0.55, dv.x) - float3(0.0, 0.35, 0.5) * vap * fresh) * (1 - 0.45 * fid);
        c = mix(c, float3(0.55, 0.03, 0.01), line * 0.95);
        c = mix(c, float3(0.70, 0.04, 0.01), smoothstep(3.6, 2.4, dot)); c = mix(c, float3(1.0, 0.9, 0.8), smoothstep(1.9, 1.0, dot));
        c = mix(c, float3(0.1, 0.15, 0.15), hovl);
    }
    return float4(max(c, 0), 1);
}
