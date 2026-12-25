// Draft: a sheet of sea ice in section. Lengths are points; y = 0 at the waterline, positive down.
// "Rest space" is the unbroken sheet. A block is a piece of rest space moved by a rigid pose.

struct State { float4 a;          // signature, draft norm, column count, calm (0 paused .. 1 playing)
               float4 on[8]; };   // latest onsets: age s, strength, seed, -
struct Col { float4 a;            // left crack x at the waterline, crack slope, rows, deepest draft
             float4 b; };         // row height, elongation 0..1, seed, freeboard

inline float ptW(constant U& u) { return u.w / u.scale; }
inline float ptH(constant U& u) { return u.h / u.scale; }
inline float unit(constant U& u) { return clamp(ptH(u) / 130, 0.5, 1.6); }     // 1 at the usual strip height
inline float waterY(constant U& u) { return 0.235 * ptH(u); }

// ---------------------------------------------------------------- setup
// How percussive the music is around x: jumps of the peak envelope between neighbouring columns, relative to its level
inline float percussive(texture2d<float> track, float x) {
    int c = clamp(int(x * 4096), 16, 4079); float d = 0, m = 0, p = 0;
    for (int i = -16; i < 16; ++i) { float a = track.read(uint2(c + i, 0)).y; if (i > -16) d += abs(a - p); p = a; m += a; }
    return smoothstep(0.10, 0.42, d / max(m, 0.02));
}
kernel void prepare(constant U& u [[buffer(0)]], const device float4* feat [[buffer(4)]], device State& s [[buffer(8)]],
                    texture2d<float> track [[texture(0)]], uint i [[thread_position_in_grid]]) {
    if (i) return;
    float sig = u.w * 1.37 + u.h * 7.1 + u.dur * 3.3 + u.p0 * 91 + u.p7 * 23 + u.scale;
    s.a.x = (sig != abs(s.a.x) || u.frame < 2) ? sig : -sig;                  // negative means "clean"
    bool dirty = s.a.x > 0;
    if (dirty) {
        uint hist[64]; for (int k = 0; k < 64; ++k) hist[k] = 0;
        uint n = 0;
        for (uint x = 0; x < 4096; x += 4) {
            float m = 0;
            for (uint j = 0; j < 4; ++j) { float4 l = track.read(uint2(x + j, 0)), r = track.read(uint2(x + j, 1)); m = max(m, max(max(-l.x, l.y), max(-r.x, r.y))); }
            if (m > 0.004) { hist[min(63u, uint(m * 64))]++; n++; }
        }
        uint c = 0; int k = 0; for (; k < 63; ++k) { c += hist[k]; if (c >= n * 95 / 100) break; }
        s.a.y = 1 / max(0.03, (k + 1) / 64.0);
    }
    s.a.w = u.frame < 1 ? u.playing : mix(s.a.w, u.playing, 1 - exp(-u.dt * 2.5));
    // The last eight onsets, read back from the analysis: closed form, nothing accumulates
    int f1 = int(u.t * u.fineRate), found = 0; float hard = mix(0.18, 1.0, percussive(track, u.pos));
    for (int k = 0; k < 8; ++k) s.on[k] = float4(1e3, 0, 0, 0);
    int near = fineFrames(u, 2);
    for (int k = 0; k < fineFrames(u, 170) && found < 8; ++k) {
        int f = f1 - k; if (f < 2 || f >= int(u.fineCount) - 2) continue;
        float o = feat[f].w;
        if (o < 0.22 || o < feat[f - 1].w || o <= feat[f + 1].w || o < feat[f - near].w || o < feat[f + near].w) continue;
        float age = u.t - f / u.fineRate; if (age > u.sinceSeek || age < 0) continue;
        s.on[found++] = float4(age, saturate(o * (0.5 + 0.8 * feat[f].x)) * hard, hash1(uint(f)), 0);
    }
}
inline bool isDirty(const device State& s) { return s.a.x > 0; }

inline float ampAt(texture2d<float> t, float x0, float x1, thread float& right, thread float& on) {   // x in track fractions
    int a = clamp(int(x0 * 4096), 0, 4095), b = clamp(int(x1 * 4096), a, min(4095, a + 40)); float m = 0; right = 0; on = 0;
    for (int i = a; i <= b; ++i) { float4 l = t.read(uint2(i, 0)), r = t.read(uint2(i, 1)); float R = max(-r.x, r.y);
        right = max(right, R); m = max(m, max(R, max(-l.x, l.y))); on = max(on, t.read(uint2(i, 3)).x); }
    return m;
}
inline float draftOf(constant U& u, float amp, float norm) {
    float v = amp * norm; v = v < 0.9 ? v : 0.9 + 0.22 * (1 - exp(-(v - 0.9) / 0.22));
    return ptH(u) * (0.024 + 0.60 * v);
}
// prof: draft, freeboard, draft of the ice further back, draft smoothed. The keel is made of facets.
kernel void profile(constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], texture2d<float> track [[texture(0)]],
                    texture2d<float, access::write> prof [[texture(8)]], uint2 id [[thread_position_in_grid]]) {
    if (!isDirty(s)) return;
    float W = ptW(u), x = (id.x + 0.5) / 4096 * W, fc = 4.6 * unit(u), k = floor(x / fc), r, on;
    float px[3], pv[3], ps[3];
    for (int j = 0; j < 3; ++j) {
        float c = k + j - 1; float jx = (c + 0.5 + 0.7 * (hash1(uint(c + 9)) - 0.5)) * fc;
        px[j] = jx; pv[j] = draftOf(u, ampAt(track, (jx - fc * 0.55) / W, (jx + fc * 0.55) / W, r, on), s.a.y);
        ps[j] = pow(on, 3.0) * step(0.35, hash1(uint(c + 77))) * (3 + 7 * hash1(uint(c + 31)));
    }
    int j = x < px[1] ? 0 : 1; float f = saturate((x - px[j]) / (px[j + 1] - px[j]));
    float D = mix(pv[j], pv[j + 1], f), sail = mix(ps[j], ps[j + 1], f) * u.p7 * unit(u);
    float sm = 0, back = 0, ws = 0;
    int sc = int(id.x), R = clamp(int(20 * unit(u) / W * 4096), 8, 160);
    for (int q = -R; q <= R; ++q) { float w = R + 1 - abs(q); uint c = uint(clamp(sc + q, 0, 4095)); float4 l = track.read(uint2(c, 0)), m = track.read(uint2(c, 1));
        float ar = max(-m.x, m.y); sm += w * draftOf(u, max(ar, max(-l.x, l.y)), s.a.y); back += w * draftOf(u, ar, s.a.y); ws += w; }
    sm /= ws; back /= ws;
    prof.write(float4(D, 0.8 + sm / 9 + sail, back, sm), id);
}
// Walk along the track once and decide where the sheet will break: short blocks where it is percussive, long slabs where it is sustained
kernel void fracture(constant U& u [[buffer(0)]], device State& s [[buffer(8)]], device Col* cols [[buffer(9)]], device float* cidx [[buffer(10)]],
                     device uint* count [[buffer(11)]], texture2d<float> track [[texture(0)]], texture2d<float> prof [[texture(8)]]) {
    if (!isDirty(s)) return;
    float W = ptW(u), k = unit(u), x = -3, big = u.p0 * mix(1.4, 1.0, smoothstep(0.5, 0.9, k)); int n = 0, w0 = 0;   // low strips get relatively larger blocks
    while (x < W + 60 && n < 1022) {
                float loud = trackRow(track, x / W, 5).y, h = hash1(uint(n * 3 + 1));
        float perc = percussive(track, (x + 12 * k) / W), w = mix(40.0, 15.0, perc) * mix(0.8, 1.15, saturate(loud)) * (0.65 + 0.75 * h) * k * big;
        w = max(w, 7 * k);
        float D = 0, fb = 0; for (int j = 0; j <= 8; ++j) { float4 p = prof.sample(smp, float2((x + w * j / 8) / W, 0.5)); D = max(D, p.x); fb = max(fb, p.y); }
        float rh = mix(13.0, 17.0, hash1(uint(n * 3 + 2))) * k * mix(1.0, big, 0.7);
        float rows = clamp(round((D + fb) / rh), 1.0, 5.0); rh = (D + fb) / rows;
        cols[n].a = float4(x, (hash1(uint(n * 3 + 3)) - 0.5) * 0.75 * saturate(w / (20 * k)), rows, D);
        cols[n].b = float4(rh, 1 - perc, h, fb);
        int e = clamp(int((x + w) / W * 4096), 0, 4096); for (; w0 < e; ++w0) cidx[w0] = n;
        x += w; ++n;
    }
    for (; w0 < 4096; ++w0) cidx[w0] = max(0, n - 1);
    cols[n].a = float4(x, 0, 1, 0); cols[n].b = float4(1, 0, 0, 0);
    s.a.z = n; count[0] = 4; count[1] = n * 5;
}
kernel void layers(constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], texture2d<float> spec [[texture(1)]],
                   texture2d<float, access::write> o [[texture(8)]], uint2 id [[thread_position_in_grid]]) {
    if (!isDirty(s)) return;
    float v = 0, w = 0; float2 c = (float2(id) + 0.5) / float2(1024, 128);
    for (int j = -1; j <= 1; ++j) for (int i = -18; i <= 18; ++i) { float g = (1 - abs(i) / 19.0) * (1 - abs(j) * 0.5); v += g * spec.sample(smp, c + float2(i * 1.5 / 4096, j / 128.0)).x; w += g; }
    o.write(float4(v / w), id);
}

// ---------------------------------------------------------------- geometry shared by sheet and blocks
inline float tri(float x) { return abs(fract(x) - 0.5) * 4 - 1; }
inline float crackX(const device Col& c, float y, float k) {
    float s = c.b.z * 37;
    return c.a.x + c.a.y * (y - 0.3 * c.a.w) + (1.9 * tri(y / (27 * k) + s) + 0.35 * tri(y / (6.3 * k) + s * 1.7)) * k * saturate(c.a.w / (20 * k));
}
inline float splitY(const device Col& c, int j, float xr, float k) {   // boundary above row j
    if (j <= 0) return -1e4; if (j >= int(c.a.z)) return 1e4;
    float h = hash1(uint(j * 57 + 11) + uint(c.b.z * 65536)), h2 = fract(h * 7.31);
    return -c.b.w + c.b.x * (j + 0.45 * (h - 0.5)) + (h2 - 0.5) * 0.95 * xr + 0.9 * k * tri(xr / (23 * k) + h);
}
struct Piece { float d; float2 n; };          // inside distance, outward normal of the nearest face
inline Piece slab(constant U& u, texture2d<float> prof, float2 q, float k) {
    float W = ptW(u), e = 0.5;
    float4 p = prof.sample(smp, float2(q.x / W, 0.5)), a = prof.sample(smp, float2((q.x - e) / W, 0.5)), b = prof.sample(smp, float2((q.x + e) / W, 0.5));
    float gd = clamp((b.x - a.x) / (2 * e), -4.0, 4.0), gf = clamp((b.y - a.y) / (2 * e), -4.0, 4.0);
    float db = (p.x - q.y) / sqrt(1 + gd * gd), dt = (q.y + p.y) / sqrt(1 + gf * gf);
    Piece r; if (db < dt) { r.d = db; r.n = normalize(float2(-gd, 1)); } else { r.d = dt; r.n = normalize(float2(-gf, -1)); }
    return r;
}
// How milky the ice is at a point of rest space: this column's spectrum read upwards, plus growth lamination and bubbles
inline float milk(constant U& u, texture2d<float> prof, texture2d<float> strata, texture2d<float> track, float2 q, float k) {
    float W = ptW(u); float4 p = prof.sample(smp, float2(q.x / W, 0.5));
    float fb = 0.8 + p.w / 9, v = saturate(1 - (q.y + fb) / (p.w * 1.3 + fb));
    float s = strata.sample(smp, float2(q.x / W, (5 + 116 * v) / 128)).x;
    float ph = q.y / (5.2 * k) + s * 4.5, l1 = fract(ph), l2 = fract(ph * 2.7 + 0.3);   // growth layers bend with the spectrum
    float lam = l1 * l1 * smoothstep(1.0, 0.86, l1) * 0.8 + l2 * l2 * smoothstep(1.0, 0.75, l2) * 0.35 - 0.3;                                  // each fades in, then stops short
    float m = 1.25 * smoothstep(0.10, 0.95, s) + lam * (0.12 + 0.35 * s);
    float on = trackRow(track, q.x / W, 3).x;                               // bubbles rise in chains where something struck
    float2 g = float2(q.x / (3.1 * k), q.y / (3.4 * k)), c = floor(g), f = fract(g) - 0.5; float h = hash1(c);
    float rad = 0.12 + 0.22 * fract(h * 9.7);
    m += step(1 - 0.35 * smoothstep(0.25, 0.7, on), h) * smoothstep(rad, rad - 0.14, length(f)) * 0.55;
    m = mix(0.42, m, u.p3);
    return m + 0.9 * smoothstep(3.4 * k, 1.2 * k, q.y + p.y + 0.8 * k * tri(q.x / (7 * k)));   // snow
}
inline float slantAt(constant U& u, float dx) { return 0.62 * tanh(dx / (260 * unit(u))); }     // sun above the cut: rays fan away from it

// Two wave trains leave the cut on each onset. dist = points from the cut.
inline float2 swell(constant U& u, const device State& s, float dist) {        // open water: height, slope
    float2 r = 0; float k = unit(u), c = 0.9 * ptW(u), lam = 74 * k;
    for (int i = 0; i < 8; ++i) { float a = s.on[i].x; if (a > 2.5) break;
        float d = dist - c * a, g = d / (95 * k); if (abs(g) > 3) continue;
        float e = s.on[i].y * exp(-a * 0.9 - g * g) * smoothstep(0.0, 0.04, a), ph = d * 6.2832 / lam;
        r += e * float2(cos(ph), -sin(ph) * 6.2832 / lam); }
    return r * 5.0 * k * u.p2 * s.a.w;
}
inline float2 flex(constant U& u, const device State& s, float dist) {         // through the sheet: height, crest intensity
    float2 r = 0; float k = unit(u), c = 2.0 * ptW(u);
    for (int i = 0; i < 8; ++i) { float a = s.on[i].x; if (a > 1.2) break;
        float d = dist - c * a, g = d / (170 * k); if (abs(g) > 3) continue;
        float e = s.on[i].y * exp(-a * 1.4 - g * g) * smoothstep(0.0, 0.03, a);
        r += e * float2(cos(d * 6.2832 / (300 * k)) * 2.2 * k, 1); }
    return r * u.p2 * s.a.w;
}
// Where the sheet ends: the cursor, or the fracture front after a forward seek, or the old edge while it freezes over
inline bool forwardSeek(constant U& u) { return u.seekFrom < u.pos; }
inline float sheetEdge(constant U& u) {
    float W = ptW(u);
    if (forwardSeek(u)) return u.sinceSeek < 0.45 ? mix(u.seekFrom, u.pos, u.sinceSeek / 0.45) * W : u.pos * W;
    return (u.sinceSeek < 0.8 ? u.seekFrom : u.pos) * W;
}
// 1 over the open channel, 0 over the unbroken sheet; follows the front, and fades out where the sheet freezes over again
inline float daylight(constant U& u, float x) {
    float P = u.pos * ptW(u), F = u.seekFrom * ptW(u), s = u.sinceSeek, E = sheetEdge(u), soft = 0;
    if (s < 0.6) soft = 45 * unit(u) * smoothstep(0.6, 0.45, s) * smoothstep(0.0, 0.05, s);
    if (P < F && s < 0.8 && x > P) return smoothstep(1.0, -1.0, (x - F) / (1 + 60 * unit(u) * smoothstep(0.0, 0.2, s))) * (1 - smoothstep(0.0, 1.0, (s - 0.3 * saturate((x - P) / max(1.0, F - P))) / 0.45));
    return smoothstep(1.0, -1.0 - 2 * soft, x - E) * smoothstep(1.0, -1.0, x - P);
}
inline float byDistance(float d) { d = max(0.0, d); return 1 - exp(-d * d * 1.7) * cos(d * 2.6); }
// How far a block with right edge xr has gone from rest (0) to settled (1); y: frost flash while refreezing; z: agitation 0..1
inline float3 release(constant U& u, float xr) {
    float W = ptW(u), k = unit(u), P = u.pos * W, F = u.seekFrom * W, s = u.sinceSeek, L = 42 * k;
    float m = byDistance((P - xr) / L), flash = 0, wild = exp(-max(0.0, P - xr) / (60 * k));
    if (s < 4) {
        if (xr > min(P, F)) {
            if (P > F) { float age = s - 0.45 * saturate((xr - F) / max(1.0, P - F));
                float t = age <= 0 ? 0 : 1 - exp(-3.2 * age) * cos(8.0 * age); m *= t; wild = max(wild, age > 0 ? exp(-2.0 * age) : 0); flash = age > 0 ? exp(-age * 7) : 0; }
            else if (s < 0.8) { float a = saturate((s - 0.3 * saturate((xr - P) / max(1.0, F - P))) / 0.45);
                m = byDistance((F - xr) / L) * (1 - smoothstep(0.0, 1.0, a)); flash = 4 * a * (1 - a) * smoothstep(0.2, 0.8, a) * 1.5; wild = 0; }
        } else m = mix(byDistance((F - xr) / L), m, smoothstep(0.0, 0.7, s));
    }
    return float3(m, flash, wild);
}

// The ice as a thin section between crossed polarisers. Every grain has its own optical axis; how much light gets through depends on the
// angle between that axis and the polariser, so a grain changes as its block rocks. The colour is the interference colour of its
// retardation (nm), which follows the brightness of the sound here: dark = greys and straw, bright = magenta, blue, green.
inline float3 crystal(constant U& u, texture2d<float> track, float2 q, float ang, float k) {
    float gx = q.x / (13 * k) + 0.34 * sin(q.x / (17 * k) + q.y / (11 * k)) + 0.26 * sin(q.x / (7.3 * k) - q.y / (15 * k)) + 0.05 * tri(q.y / (7 * k) + q.x / (31 * k)), i = floor(gx), fx = gx - i;
    float h = hash1(uint(int(i) + 4096)), gy = q.y / (30 * k) + 7 * h + 0.35 * (fx - 0.5) * (h > 0.5 ? 1 : -1), j = floor(gy), fy = gy - j;
    float3 g = hash3(uint(int(i) + 4096) * 64u + uint(int(j) + 16));
    float gc = (i + 0.5) * 13 * k / ptW(u), cen = 0; for (int e = -1; e <= 1; ++e) cen += trackRow(track, gc + e * 3 * k / ptW(u), 3).y / 3;
    float ret = 240 + 1000 * saturate(cen * 1.3) + 420 * g.y + 130 * (fx - 0.5) + 90 * (fy - 0.5);
    float amp = sin(2 * (g.x * M_PI_F + ang + u.t * 0.22)); amp *= amp;
    float3 c = sin(M_PI_F * ret / float3(615, 540, 450)); c *= c;
    float seam = min(min(fx, 1 - fx) * 12, min(fy, 1 - fy) * 30) * k;
    return max(float3(0), mix(float3(dot(c, float3(0.33))), c, 1.25)) * (0.10 + 0.90 * amp) * mix(0.55, 1.0, smoothstep(0.1, 0.9, seam));
}

// ---------------------------------------------------------------- ice layer: premultiplied milk, lit (0.5 = flat), spark, coverage
inline float4 pack(float m, float lit, float spark, float a) { return float4(m * a, (0.5 + 0.5 * lit) * a, spark * a, a); }

fragment float4 sheet(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], const device Col* cols [[buffer(9)]],
                      const device float* cidx [[buffer(10)]], texture2d<float> track [[texture(0)]], texture2d<float> prof [[texture(8)]], texture2d<float> strata [[texture(9)]]) {
    float2 p = in.position.xy / u.scale; float k = unit(u), W = ptW(u), E = sheetEdge(u), P = u.pos * W;
    if (p.x < E - 1) return 0;
    p.y -= waterY(u); float2 fx = flex(u, s, p.x - P); p.y -= fx.x * smoothstep(0.0, 60.0, p.x - P);
    if (p.y > 0.8 * ptH(u) || p.y < -0.25 * ptH(u)) return 0;
    Piece b = slab(u, prof, p, k);
    float a = saturate(b.d * u.scale + 0.5) * saturate((p.x - E) * u.scale + 0.5);
    if (a <= 0) return 0;
    float bev = 1 - smoothstep(0.0, 1.5 * k, b.d); bev *= bev;
    // The cracks that will open later, visible for an instant when the flexural crest bends the thin places
    int c = int(cidx[clamp(int(p.x / W * 4096), 0, 4095)]); float dc = 1e3;
    for (int j = max(0, c - 1); j <= c + 2; ++j) dc = min(dc, abs(p.x - crackX(cols[j], p.y, k)));
    float mid = 0.5 * (cols[c].a.x + cols[c + 1].a.x); int nr = int(cols[c].a.z);
    for (int j = 1; j < nr; ++j) dc = min(dc, abs(p.y - splitY(cols[c], j, p.x - mid, k)));
    float hair = saturate(0.95 - dc * u.scale * 0.9), thin = exp(-cols[c].a.w / (30 * k));
    float near = exp(-max(0.0, p.x - P) / (70 * k));
    float sp = hair * (u.p6 * (0.7 * fx.y * (0.05 + 1.3 * thin) * step(0.45, cols[c].b.z) + near * 0.30 * (0.3 + u.onset)) + 0.010);
    return pack(milk(u, prof, strata, track, p, k), bev * dot(b.n, normalize(float2(-slantAt(u, p.x - P), -1))), sp, a);
}

struct BV { float4 position [[position]]; float2 q; float2 rot [[flat]]; float3 rel [[flat]]; int id [[flat]]; };
vertex BV blockV(constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], const device Col* cols [[buffer(9)]],
                 uint vi [[vertex_id]], uint ii [[instance_id]]) {
    BV o; o.position = float4(-3, -3, 0, 1); o.q = 0; o.rot = float2(1, 0); o.rel = 0; o.id = int(ii);
    int row = int(ii) % 5, c = int(ii) / 5; float W = ptW(u), k = unit(u);
    const device Col& A = cols[c]; const device Col& B = cols[c + 1];
    if (row >= int(A.a.z) || A.a.x - 9 * k > sheetEdge(u)) return o;
    float P = u.pos * W, w = B.a.x - A.a.x, mid = 0.5 * (A.a.x + B.a.x), rh = A.b.x;
    float3 rel = release(u, B.a.x); float m = rel.x;
    uint seed = hashu(uint(c * 8 + row)); float3 h = hash3(seed); float h4 = hash1(seed ^ 991u);
    float2 ctr = float2(mid, -A.b.w + rh * (row + 0.5));
    float2 ext = float2(w * 0.5 + 0.30 * A.a.w * abs(A.a.y) + 0.35 * A.a.w * abs(B.a.y) + 4 * k, rh * 0.5 + 0.18 * w + rh * 0.25 + 3 * k);
    if (row == 0) ext.y += 5 * k;
    // Settled pose: tilted, a little adrift, kept inside the old keel so the waveform still reads
    float ang = (h.x - 0.5) * 0.98 * u.p1 * (1 - 0.55 * A.b.y) * (0.6 + 0.4 * saturate(20 * k / w)) * (row == 0 ? 0.6 : 1.0);
    float2 off = float2((h.y - 0.5) * 7, (h.z - 0.62) * 6 - 0.02 * A.a.w) * k;
    ang *= m; off *= m;
    // Fresh blocks are thrown about by every hit, all of them ride the swell
    float shake = 0, kick = 0;
    for (int i = 0; i < 4; ++i) { float a = s.on[i].x; if (a > 1.6) break; float e = s.on[i].y * exp(-3.4 * a) * smoothstep(0.0, 0.07, a);
        shake += e * sin(a * (11 + 6 * h4) + h.x * 6.28); kick += e * cos(a * 10 + h.y * 2); }
    float ag = rel.z * s.a.w * saturate(m * 2 + 0.12) * u.p2;
    ang += shake * 0.24 * ag; off.y += kick * 3.4 * k * ag;
    float2 sw = swell(u, s, P - mid) * saturate(m);
    off.y += sw.x * exp(-ctr.y / (90 * k)); ang += sw.y * (0.45 + 0.4 * h4);
    float idle = s.a.w * saturate(m); ang += idle * 0.018 * sin(u.time * (0.7 + h4) + h.y * 40); off.y += idle * 0.5 * k * sin(u.time * 0.9 + mid * 0.03);
    float2 corner = float2(vi & 1, vi >> 1) * 2 - 1, d = corner * ext; float cs = cos(ang), sn = sin(ang);
    float2 p = ctr + off + float2(cs * d.x - sn * d.y, sn * d.x + cs * d.y); p.y += waterY(u);
    o.q = ctr + d; o.rot = float2(cs, sn); o.rel = rel;
    o.position = float4(p / float2(W, ptH(u)) * float2(2, -2) + float2(-1, 1), 0, 1);
    return o;
}
// A block's outline in rest space: coverage and the normal of the nearest face
inline float shapeOf(BV in, constant U& u, const device Col* cols, texture2d<float> prof, thread float2& n, thread float& d) {
    int row = in.id % 5, c = in.id / 5; const device Col& A = cols[c]; const device Col& B = cols[c + 1];
    float2 q = in.q; float k = unit(u), m = saturate(in.rel.x), h = hash1(hashu(uint(in.id)) ^ 5u), xm = q.x - 0.5 * (A.a.x + B.a.x);
    Piece b = slab(u, prof, q, k);
    float er = m * (0.35 + 1.1 * h * h) * k;
    float dl = (q.x - crackX(A, q.y, k)) / sqrt(1 + A.a.y * A.a.y), dr = (crackX(B, q.y, k) - q.x) / sqrt(1 + B.a.y * B.a.y);
    float dt = q.y - splitY(A, row, xm, k), db = splitY(A, row + 1, xm, k) - q.y;
    float dx = min(dl, dr), dy = min(min(dt, db), b.d), ch = (dx + dy) * 0.7071 - (0.8 + 0.20 * min(18.0 * k, min(B.a.x - A.a.x, A.b.x)) / k * fract(h * 5.7)) * k * m;     // broken corners
    n = b.n; d = b.d;
    if (dt < d) { d = dt; n = float2(0, -1); } if (db < d) { d = db; n = float2(0, 1); }
    if (dl < d) { d = dl; n = float2(-1, 0); } if (dr < d) { d = dr; n = float2(1, 0); }
    if (ch < d) { d = ch; n = normalize(float2(dl < dr ? -1 : 1, dt < min(db, b.d) ? -1 : 1)); }
    d -= er;
    return saturate(d * u.scale + 0.5) * saturate((sheetEdge(u) - q.x) * u.scale + 0.5);
}
fragment float4 crystalF(BV in [[stage_in]], constant U& u [[buffer(0)]], const device Col* cols [[buffer(9)]],
                         texture2d<float> track [[texture(0)]], texture2d<float> prof [[texture(8)]]) {
    float2 n; float d, a = shapeOf(in, u, cols, prof, n, d); if (a <= 0) discard_fragment();
    return float4(crystal(u, track, in.q, atan2(in.rot.y, in.rot.x), unit(u)) * a, a);
}
fragment float4 blockF(BV in [[stage_in]], constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], const device Col* cols [[buffer(9)]],
                       texture2d<float> track [[texture(0)]], texture2d<float> prof [[texture(8)]], texture2d<float> strata [[texture(9)]]) {
    int row = in.id % 5, c = in.id / 5; const device Col& A = cols[c]; const device Col& B = cols[c + 1];
    float2 q = in.q; float k = unit(u), m = saturate(in.rel.x), h = hash1(hashu(uint(in.id)) ^ 5u);
    float2 n; float d, a = shapeOf(in, u, cols, prof, n, d);
    if (a <= 0) discard_fragment();
    n = float2(in.rot.x * n.x - in.rot.y * n.y, in.rot.y * n.x + in.rot.x * n.y);
    float2 L = normalize(float2(-slantAt(u, q.x - u.pos * ptW(u)), -1));
    float bev = 1 - smoothstep(0.0, 1.7 * k, d); bev *= bev;
    // the broken face is not flat: two planes meet in a ridge, each catches the sun differently
    float2 fd = float2(cos(h * 40), sin(h * 40)); float ridge = dot(q - float2(0.5 * (A.a.x + B.a.x), -A.b.w + A.b.x * (row + 0.5)), fd) + (h - 0.5) * 5 * k;
    float2 fr = float2(in.rot.x * fd.x - in.rot.y * fd.y, in.rot.y * fd.x + in.rot.x * fd.y);
    float face = m * 0.42 * dot(fr, L) * clamp(ridge * u.scale * 1.3, -1.0, 1.0) + m * 0.5 * saturate(1 - abs(ridge) * 1.6 / k) * 0.5;
    float mk = milk(u, prof, strata, track, q, k) * (0.86 + 0.3 * h) + 0.05;
    float spark = in.rel.y * (0.12 + 0.9 * (1 - smoothstep(0.0, 1.0 * k, d)));
    return pack(mk, clamp(bev * dot(n, L) + face * (1 - bev), -1.0, 1.0), spark, a);
}

// ---------------------------------------------------------------- sunlight: march towards the sun through the ice that is really there
fragment float4 sunlight(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], texture2d<float> ice [[texture(8)]], texture2d<float> grain [[texture(9)]]) {
    float2 res = float2(u.w, u.h) / u.scale, p = in.uv * res; float k = unit(u), wy = waterY(u), P = u.pos * res.x, top = wy - 0.16 * res.y;
    if (p.y < top) return float4(1);
    float sl = slantAt(u, p.x - P); const int N = 22; float dy = (p.y - top) / N, ds = dy * sqrt(1 + sl * sl), od = 0; float4 stain = float4(0.33, 0.33, 0.33, 1) * 0.25;
    const bool stained = p.x - max(sl, 0.0) * (p.y - top) < sheetEdge(u) + 40 * k;     // no crystals under the unbroken sheet, only near the cut
    for (int i = 0; i < N; ++i) { float yy = (i + 0.6) * dy, w = smoothstep(0.0, 5 * k, yy); float2 at = (p - float2(sl, 1) * yy) / res;
        od += ice.sample(smpMip, at, level(1.2)).a * w; if (stained) stain += grain.sample(smp, at) * w; }     // light keeps the colour of the crystals it came through
    od *= ds / k; const float day = daylight(u, p.x); od += 46 * (1 - day) * smoothstep(-2.0, 8.0, abs(p.x - P)) * smoothstep(0.0, 9 * k, p.y - wy + 4 * k);   // snow on the unbroken sheet keeps light out
    float xs = p.x - sl * (p.y - wy);                                               // where this ray crossed the surface
    float ca = 2.6 * (noise(float2(xs * 0.16 / k, u.time * 0.55)) + 0.7 * noise(float2(xs * 0.41 / k + 40, u.time * 0.9)) - 0.85);
    float3 col = stain.rgb / stain.a; col /= max(0.12, dot(col, float3(0.30, 0.45, 0.25)));
    float T = exp(-od / mix(13.0, 24.0, day * smoothstep(2.0, -30.0, p.x - P))), caus = max(0.25, 1 + 0.6 * ca);
    return float4(T, caus, col.r, col.b);                                            // green follows: the weights above sum to 1
}

// ---------------------------------------------------------------- picture
fragment float4 compose(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device State& s [[buffer(8)]],
                        texture2d<float> ice [[texture(8)]], texture2d<float> light [[texture(9)]], texture2d<float> prof [[texture(10)]],
                        texture2d<float> grain [[texture(11)]], texture2d<float> track [[texture(0)]]) {
    float2 res = float2(u.w, u.h) / u.scale, p = in.position.xy / u.scale; float k = unit(u), P = u.pos * res.x, dx = p.x - P, y = p.y - waterY(u);
    float played = daylight(u, p.x), ad = abs(dx);
    float4 g = ice.sample(smp, in.uv); float a = saturate(g.a); float3 v = g.rgb / max(g.a, 1e-3); float lit = (v.y - 0.5) * 2;
    float4 lt = light.sample(smp, in.uv); float T = lt.x;
    float3 stain = max(float3(0), float3(lt.z, (1 - 0.30 * lt.z - 0.25 * lt.w) / 0.45, lt.w));
    // Polarised light: strongest at the cut, on both sides, and a trace of it over the whole played part
    // During a seek the light also runs along with the fracture front
    float front = u.sinceSeek < 0.8 && forwardSeek(u) ? p.x - sheetEdge(u) : 1e4, run = smoothstep(0.8, 0.45, u.sinceSeek) * exp(-abs(front) / ((front < 0 ? 230 : 55) * k));
    float4 gr = grain.sample(smp, in.uv); float pol = u.p5 * max(run, dx < 0 ? 0.15 * played + 0.95 * exp(-ad / (230 * k)) * mix(smoothstep(0.35, 0.8, u.sinceSeek), 1.0, played) : 0.85 * exp(-ad / (55 * k)));
    float3 cr = gr.a > 0.01 ? gr.rgb / gr.a : (pol > 0.01 && a > 0 ? crystal(u, track, float2(p.x, y), 0, k) : float3(0.4));
    // The keel as it was before it broke: distance to the original outline
    float4 k0 = prof.sample(smp, float2(p.x / res.x, 0.5)); float kd = prof.sample(smp, float2((p.x + 0.5) / res.x, 0.5)).x - prof.sample(smp, float2((p.x - 0.5) / res.x, 0.5)).x;
    float keel = (k0.x - y) / sqrt(1 + min(16.0, kd * kd)), ghost = smoothstep(0.75, 0.2, abs(keel)) * mix(0.55, 1.0, smoothstep(0.5, 0.9, k)) * played * smoothstep(0.0, 3 * k, y), inside = smoothstep(-0.5, 0.5, keel) * played;
    float eta = played * swell(u, s, -dx).x, ys = y - eta;
    float focus = dx < 0 ? clamp(1 - 0.42 * eta / k, 0.35, 2.2) : 1 + 1.4 * flex(u, s, dx).y;     // a crest focuses the light under it; bending ice glows
    float sunX = mix(0.30 + 1.1 * exp(-ad / (70 * k)), 0.85 + 0.9 * exp(-ad / (150 * k)), played) * focus;
    float hit = 0; for (int i = 0; i < 3; ++i) hit += s.on[i].y * exp(-s.on[i].x * 7); hit = saturate(hit) * s.a.w;
    float dn = u.hover * smoothstep(1.2, 0.3, abs(p.x - u.mouseX / u.scale));

    if (u.dark > 0.5) {
        float3 sun = mix(float3(0.80, 0.93, 1.0), float3(1.0, 0.86, 0.66), exp(-ad / (110 * k)));
        // water
        float dep = max(0.0, ys) / (100 * k);
        float3 wat = float3(0.0015, 0.004, 0.017) * exp(-dep * 1.2) + float3(0.0006, 0.001, 0.005);
        float shaft = T * mix(1.0, lt.y, 0.8) * sunX * u.p4; float3 dye = mix(float3(1), stain, saturate(pol * 0.68));
        wat += shaft * (float3(0.016, 0.15, 0.62) * exp(-dep * 0.9) + float3(0.14, 0.46, 0.62) * exp(-dep * 2.6)) * 1.5 * dye;
        wat += shaft * max(dye - 1, 0.0) * exp(-dep * 0.7) * float3(0.22, 0.16, 0.20);
        // ice further off, behind the section
        float4 q = prof.sample(smp, float2((p.x + 11 * k) / res.x, 0.5)); float far = smoothstep(1.5, -1.5, ys - q.z * 0.86 - 5 * k);
        wat = mix(wat, wat * 0.62 + float3(0.004, 0.016, 0.034) * (0.4 + T * sunX), far * 0.8);
        wat = mix(wat, wat * 0.75 + float3(0.010, 0.060, 0.110) * (0.55 + 0.6 * T), 0.22 * inside) + ghost * float3(0.05, 0.20, 0.29) * (0.6 + 0.5 * T);     // brash ice fills the old outline
        // sky: dusk over the sheet, day over the open channel
        float hgt = saturate(-ys / waterY(u));
        float3 sky = mix(mix(float3(0.020, 0.036, 0.075), float3(0.005, 0.010, 0.028), hgt), mix(float3(0.10, 0.19, 0.30), float3(0.018, 0.050, 0.115), hgt), played);
        sky += float3(0.95, 0.36, 0.34) * 0.45 * exp(-ad / (70 * k)) * exp(-hgt * 2.4) + float3(1.0, 0.76, 0.70) * exp(-ad / (11 * k)) * (0.7 + 0.6 * hit) * exp(-hgt * 0.8);
        float over = saturate(-ys * u.scale + 0.5);
        float3 c = mix(wat, sky, over);
        c += played * (1 - a) * smoothstep(1.1, 0.2, abs(ys)) * float3(0.55, 0.75, 0.9) * (0.5 + 0.4 * lt.y) * sunX * 0.7;
        // ice
        float mk = v.x, d2 = max(0.0, y) / (88 * k), inT = mix(T, 1.0, 0.0);
        float3 alb = mix(float3(0.012, 0.115, 0.26), float3(0.86, 0.95, 0.98), pow(saturate(mk), 1.35));
        float3 amb = mix(float3(0.045, 0.105, 0.190), float3(0.05, 0.12, 0.20), played) * (1.25 - 0.6 * saturate(d2));
        float loose = played * (1 - exp(-ad / (24 * k)));
        float3 li = amb + sun * sunX * (0.95 * inT + 0.05);
        li += loose * (float3(0.16, 0.42, 0.62) * exp(-d2 * 1.1) * (0.35 + 0.65 * sqrt(T)) + sun * 0.55 * T);            // light coming round and through a loose block
        li += (sun * exp(-ad / (22 * k)) * 1.1 + float3(0.10, 0.45, 0.60) * exp(-ad / (75 * k)) * 0.8) * (0.55 + 0.7 * hit) * (dx > 0 ? 1.0 : 0.5);       // the cut lights the ice from inside
        li += (1 - played) * float3(0.030, 0.085, 0.125) * (1 + 1.5 * mk) * exp(-d2 * 0.3);
        float3 ic = alb * li;
        // thin section: the crystal's own colour takes over from the milky white, snow stays snow
        float thinSec = saturate(pol * (dx < 0 ? 0.92 : 0.75)) * smoothstep(2.0, 1.1, mk + 0.8 * smoothstep(5 * k, 0.0, y));
        float3 glass = cr * (0.30 + 0.80 * saturate(mk)) * (li * 0.75 + float3(0.10, 0.12, 0.16)) * (dx < 0 ? 1.45 : 1.7);
        ic = mix(ic, glass, thinSec); ic += cr * thinSec * (exp(-ad / (60 * k)) * 0.35 * hit + run * 0.55);
        ic += max(lit, 0.0) * sun * sunX * (0.05 + 0.75 * T + 0.30 * loose * exp(-d2)) * 0.9 + (max(-lit, 0.0)) * float3(0.03, 0.17, 0.26) * (0.55 + sunX * 0.5);
        ic *= 1 - 0.55 * max(-lit, 0.0);
        ic += v.z * float3(0.75, 0.95, 1.0) * 1.1;
        c = mix(c, ic, a * (y > 0 ? 0.95 : 1.0));
        // the cut
        float wd = (0.9 + 5.5 * dep) * k, beam = exp(-ad * ad / (wd * wd)), low = exp(-dep * 1.6);
        c += sun * (beam * 0.55 * low + exp(-ad / (9 * k)) * 0.10 * low * (y > 0 ? float3(0.35, 0.85, 1.25) : float3(0.9, 0.85, 1.0))) * (0.8 + 0.6 * hit) * (y > 0 ? 1.0 : 0.6);
        float ln = saturate((1.0 - ad) * u.scale * 0.5 + 0.5);
        c = mix(c, float3(1.5, 1.42, 1.28) * (0.75 + 0.45 * exp(-abs(y) / (12 * k)) + 0.3 * hit), ln * mix(0.55, 1.0, exp(-max(0.0, y) / (70 * k))));
        c += dn * 0.12 * float3(0.7, 0.9, 1.0);
        float hi = max(c.r, max(c.g, c.b));
        c = aces(c * 0.95) + max(0.0, hi - 1.3) * 0.35;
        return float4(c, 1);
    }
    // Light: a section drawing. Paper sky, washes of blue, ink where ice meets water.
    float2 px = 1 / float2(u.w, u.h) * max(1.0, u.scale * 0.5);
    float gx = ice.sample(smp, in.uv + float2(px.x, 0)).a - ice.sample(smp, in.uv - float2(px.x, 0)).a, gy = ice.sample(smp, in.uv + float2(0, px.y)).a - ice.sample(smp, in.uv - float2(0, px.y)).a;
    float ink = saturate(length(float2(gx, gy)) * 0.9), dep = max(0.0, ys) / (100 * k), shaft = saturate(T * mix(1.0, lt.y, 0.7) * u.p4 * mix(0.55, 1.0, played)) * exp(-dep * 0.9);
    float3 inkc = float3(0.015, 0.055, 0.12), paper = bgCol(u) * float3(1.03, 1.02, 0.99);
    float3 wat = mix(mix(float3(0.20, 0.33, 0.46), float3(0.075, 0.215, 0.40), played), float3(0.62, 0.82, 0.96) * mix(float3(1), stain, 0.45 * saturate(pol)), min(1.0, shaft * 0.85)) * (1 - 0.35 * saturate(dep));
    wat = mix(wat, float3(0.30, 0.52, 0.66), 0.32 * inside); wat = mix(wat, float3(0.75, 0.9, 0.97), ghost * 0.45);
    float3 c = mix(wat, paper, saturate(-ys * u.scale + 0.5));
    c = mix(c, inkc, (1 - a) * played * smoothstep(1.0, 0.3, abs(ys)) * 0.55);
    float3 ic = mix(float3(0.34, 0.62, 0.74), float3(0.96, 0.98, 0.99), smoothstep(0.0, 0.95, v.x)) * mix(mix(0.74, 0.88, played), 1.0, T);
    ic = mix(ic, float3(1), 0.35 * played); ic *= mix(float3(1), 0.55 + 0.95 * cr, 0.6 * saturate(pol));
    ic *= 1 + 0.22 * lit; ic = mix(ic, inkc, saturate(v.z) * 0.8);
    c = mix(c, ic, a);
    c = mix(c, inkc, ink * mix(0.55, 0.60, played));
    float ln = saturate((1.0 - ad) * u.scale * 0.5 + 0.5);
    c = mix(c, float3(1), exp(-ad * ad / (20 * k * k)) * 0.8);
    c = mix(c, hotCol(u) * 0.9, ln); c = mix(c, inkc, dn * 0.5);
    return float4(saturate(c), 1);
}

// ---------------------------------------------------------------- ice chips and spray thrown up by the hits
struct CV { float4 position [[position]]; float2 q; float br [[flat]]; };
vertex CV chipV(constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], uint vi [[vertex_id]], uint ii [[instance_id]]) {
    CV o; o.position = float4(-3, -3, 0, 1); o.q = 0; o.br = 0;
    float4 e = s.on[ii / 40]; uint seed = hashu(ii % 40 + uint(e.z * 65536) * 40u); float3 h = hash3(seed); float k = unit(u), a = e.x;
    if (a > 1.0 || e.y < 0.15 || h.z > e.y * 1.6) return o;
    float2 v = float2((h.x - 0.5) * 170, -(30 + 90 * h.y * h.y)) * k * (0.6 + 0.5 * e.y);
    float2 p = float2(u.pos * ptW(u), waterY(u) - 6 * k) + v * a + float2(0, 130 * k) * a * a;
    if (p.y > waterY(u) + 1) return o;
    float2 c = float2(vi & 1, vi >> 1) * 2 - 1; float r = (0.35 + 0.75 * h.z * h.z) * k + 0.35;
    o.q = c; o.br = (1 - a) * s.a.w * u.dark; if (u.dark < 0.5) return o; o.position = float4((p + c * r) / float2(ptW(u), ptH(u)) * float2(2, -2) + float2(-1, 1), 0, 1);
    return o;
}
fragment float4 chipF(CV in [[stage_in]]) { float d = length(in.q); return float4(float3(1.0, 0.92, 0.8) * in.br * smoothstep(1.0, 0.3, d) * 0.9, 0); }
