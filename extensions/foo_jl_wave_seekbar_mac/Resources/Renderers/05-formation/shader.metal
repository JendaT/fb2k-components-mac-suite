// Formation. No simulation: every position is a function of the playback time.
// Units are device pixels; S = pixels per layout unit, smaller on low strips.
struct State { float fly, lit, a, b; float2 rec[4]; };       // rec: age and power of the latest hits
struct Volley { float4 a, b; };                              // a: launch time, power, calm, cell; b: x 0..1, kind, minor, loudness
constant int ROWS = 12;          // streamlines above (and below) the centre line
constant int COLS = 640;
constant int VOLLEYS = 56;       // half-beat cells looked at
constant int WINDOWS = 16384;    // of 4 s, in which the regularity of the hits is known: 18 hours
constant int PER = 96;           // bullets per volley
constant int COMET = 420;        // bullets of the seek comet
constant float Q = 0.90;         // each streamline is thinner than the one inside it
constant float SPREAD = 0.22;    // a volley leaves as a stream, not as a lump (s)

inline float unitS(constant U& u) { return u.scale * clamp(u.h / u.scale / 130.0, 0.6, 1.5); }

// ---------------------------------------------------------------- fire control
inline float onsetNear(constant U& u, const device float4* fine, float t) {
    int i = int(t * u.fineRate), n = int(u.fineCount) - 1;
    return fine[clamp(i - 1, 0, n)].w * 0.6 + fine[clamp(i, 0, n)].w + fine[clamp(i + 1, 0, n)].w * 0.6;
}
// How regular the hits are around the middle of a window: normalised autocorrelation of the onsets at one and two bars
inline float regularity(constant U& u, const device float4* fine, int window) {
    float P = 60 / max(u.bpm, 30.0), t = (float(window) + 0.5) * 4;
    float m = 0, mm = 0, c1 = 0, c2 = 0; const int N = 480;
    for (int i = 0; i < N; ++i) {
        float x = t + (i - N / 2) / 30.0;
        float a = onsetNear(u, fine, x);
        m += a; mm += a * a; c1 += a * onsetNear(u, fine, x + 4 * P); c2 += a * onsetNear(u, fine, x + 8 * P);
    }
    m /= N; mm = mm / N - m * m;
    return (max(c1, c2) / N - m * m) / max(mm, 0.02);
}
// Once per track and tempo: the regularity in each window, and behind the last one how noisy the whole track is
kernel void stepRegular(constant U& u [[buffer(0)]], const device float4* fine [[buffer(4)]], device float* reg [[buffer(8)]],
                        texture2d<float> track [[texture(0)]], uint id [[thread_position_in_grid]]) {
    if (int(id) < WINDOWS) { if (float(id) * 4 <= u.dur) reg[id] = regularity(u, fine, int(id)); return; }
    float flat_ = 0, fw = 1e-4;
    for (int i = 0; i < 48; ++i) { float x = (i + 0.5) / 48, w = trackRow(track, x, 5).x; flat_ += w * trackRow(track, x, 3).z; fw += w; }
    reg[WINDOWS] = flat_ / fw;
}
// Strongest hit in a half-beat cell: time and strength
inline float2 cellPeak(constant U& u, const device float4* fine, float cell) {
    float P2 = 30 / max(u.bpm, 30.0), t0 = u.t - (u.beat * 2 - cell) * P2; float2 best = float2(t0, 0);
    int a = int(ceil(t0 * u.fineRate)), n = max(1, int(P2 * u.fineRate));
    if (u.fineRate < 59.0) n = max(1, int(ceil((t0 + P2) * u.fineRate)) - a);      // a cell is only a few frames then: miss none
    for (int i = 0; i < n; ++i) {
        float4 f = fine[clamp(a + i, 0, int(u.fineCount) - 1)]; float e = f.w + 0.35 * f.w * f.x;
        if (e > best.y) best = float2((a + i) / u.fineRate, e);
    }
    return best;
}
kernel void stepVolleys(constant U& u [[buffer(0)]], const device float4* fine [[buffer(4)]], device Volley* out [[buffer(8)]],
                        const device float* regular [[buffer(9)]], texture2d<float> track [[texture(0)]], uint id [[thread_position_in_grid]]) {
    float P2 = 30 / max(u.bpm, 30.0), cell = floor(u.beat * 2) - float(id);
    Volley v; v.a = float4(-1, 0, 0, cell); v.b = 0;
    float t0 = u.t - (u.beat * 2 - cell) * P2;
    if (t0 < 0) { out[id] = v; return; }
    // drums are regular and noisy, pulsing pads are only regular: weigh the regularity by how noisy the whole track is
    float reg = regular[min(int(t0 / 4), WINDOWS - 1)] * smoothstep(0.07, 0.13, regular[WINDOWS]), calm = 1 - smoothstep(0.26, 0.34, reg);
    float2 p = cellPeak(u, fine, cell); bool fire, minor = false;
    if (calm < 0.5) {                    // regular music: a main volley per beat, needles between
        float side = max(cellPeak(u, fine, cell - 1).y, cellPeak(u, fine, cell + 1).y);
        minor = p.y < side; fire = p.y > (minor ? 0.40 : 0.12);
    } else {                             // free music: one petal per group of cells, on its strongest onset
        float len = max(2.0, round(mix(3.8, 1.5, smoothstep(0.05, 0.18, reg)) / P2)), g = floor(cell / len) * len;
        fire = true;
        for (int k = 0; k < int(len) && fire; ++k) {
            float c = g + float(k); if (c == cell) continue;
            float o = cellPeak(u, fine, c).y; fire = o < p.y || (o == p.y && c > cell);
        }
    }
    if (fire && p.x <= u.t) {
        float X = p.x / u.dur; int col = clamp(int(X * u.cols), 0, int(u.cols) - 1);
        float4 band = track.read(uint2(col, 2));
        float loud = smoothstep(0.02, 0.5, trackRow(track, X, 5).y);
        float power = saturate((0.30 * saturate(p.y) + 0.35 * band.x + 0.45 * band.w) * (0.4 + 0.8 * loud));
        v.a = float4(p.x, max(power, 0.10), calm, cell);
        v.b = float4(X, track.read(uint2(col, 4)).w * 64, minor ? 1 : 0, loud);
        if (minor && power < 0.45) v.a.x = -1;
    }
    out[id] = v;
}
kernel void stepState(constant U& u [[buffer(0)]], device State* s [[buffer(8)]], const device Volley* vol [[buffer(9)]]) {
    s->fly += (u.playing - s->fly) * (1 - exp(-u.dt / 0.35));
    int k = 0; float hit = 0;
    for (int i = 0; i < 12 && k < 4; ++i) if (vol[i].a.x >= 0) {
        float age = u.t - vol[i].a.x, p = vol[i].a.y * (1 - 0.6 * vol[i].a.z) * (1 - 0.5 * vol[i].b.z);
        s->rec[k++] = float2(age, p); hit += p * exp(-age * 5) * saturate(age * 40);
    }
    for (; k < 4; ++k) s->rec[k] = float2(9, 0);
    s->lit = min(1.2, hit) * s->fly;
}

// ---------------------------------------------------------------- the track, once per frame
// Seek: the boundary between played and unplayed runs from the old to the new position in 0.6 s.
inline float runEase(float x) { x = saturate(x); return x * x * (3 - 2 * x); }
inline float frontPos(constant U& u) {
    return u.sinceSeek > 0.6 ? u.pos : mix(u.seekFrom, u.pos, runEase(u.sinceSeek / 0.6));
}
// Circle of fifths to a ring of warm jewel colours: related keys get neighbouring colours. No blue: that is the unplayed fleet.
inline float3 jewel(float h) {
    const float3 c[6] = { float3(1.0, 0.50, 0.05), float3(1.0, 0.24, 0.05), float3(1.0, 0.10, 0.16),
                          float3(0.90, 0.09, 0.42), float3(0.56, 0.14, 0.86), float3(0.98, 0.22, 0.30) };
    h = fract(h) * 6; int i = int(h) % 6; return mix(c[i], c[(i + 1) % 6], smoothstep(0.0, 1.0, fract(h)));
}
// tint: colour from the pitch classes over 2 s (at least 40 px), w = its place on the ring. hull: smooth height above, below; peak above, below (0..1)
kernel void stepTrack(constant U& u [[buffer(0)]], device float4* tint [[buffer(8)]], device float4* hull [[buffer(9)]],
                      texture2d<float> track [[texture(0)]], uint id [[thread_position_in_grid]]) {
    float X = (float(id) + 0.5) / 2048, w = max(1.5 / max(u.dur, 1.0), 40 / u.w); float2 k = 0; float cen = 0, sum = 0; float3 c = 0; float cw = 0;
    float drift = 0.12 + 0.30 * (0.7 - trackRow(track, X, 5).z);             // calmer passages drift towards violet
    for (int i = -12; i <= 12; ++i) {
        float x = X + i / 12.0 * w * 1.5, g = exp(-i * i / 72.0); float4 a = trackRow(track, x, 4); float l = 0.05 + trackRow(track, x, 2).w;
        k += a.xy * g * l; c += jewel(atan2(a.y, a.x) / (2 * M_PI_F) + drift) * g * l; cw += g * l; cen += trackRow(track, x, 3).y * g; sum += g;
    }
    float h = atan2(k.y, k.x) / (2 * M_PI_F) + drift; cen /= sum; c /= cw;
    c = mix(c, jewel(h), 0.4); c /= max(0.7, max(c.r, c.b)); c.g *= c.g < 0.3 ? 0.8 : 1.0;    // colours are averaged, not angles: no hard borders
    c = mix(c, float3(1.0, 0.62, 0.30), 0.35 * smoothstep(0.45, 0.8, cen));   // bright timbre: towards gold
    tint[id] = float4(c, fract(h));
    float S = unitS(u), px = 1 / u.w; float2 a = 0; float sw = 0;
    for (int i = -4; i <= 4; ++i) {
        float3 e = envelopeAt(track, X + i * 2.0 * S * px, 2 * S * px); float g = exp(-i * i / 9.0);
        a += mix(float2(e.y, -e.x), float2(e.z), 0.25) * g; sw += g;
    }
    float3 e = envelopeAt(track, X, 4 * S * px);
    hull[id] = pow(saturate(float4(a / sw, e.y, -e.x)), 0.72);
}
inline float4 tintAt(const device float4* tint, float x) { return tint[clamp(int(x * 2048), 0, 2047)]; }
inline float4 hullAt(const device float4* hull, float x) {
    x = clamp(x * 2048 - 0.5, 0.0, 2047.0); int i = int(x); return mix(hull[i], hull[min(i + 1, 2047)], x - i);
}

// ---------------------------------------------------------------- docks: streamlines that follow the envelope, thick inside, fine outside
struct Slot { float2 pos; float slope, half_, len, f, fill; };
inline float rowPitch(constant U& u, float S, int k) { return max(u.p3 * S * (1.75 - 0.72 * k / float(ROWS - 1)), u.w / float(COLS - 2)); }
inline float streamline(float k, float Rn) { return (1 - pow(Q, min(k, Rn))) / (1 - pow(Q, Rn)); }
inline float hullY(constant U& u, float S, float4 h, float side, float f, float k) {
    float s = side < 0 ? h.x : h.y, p = side < 0 ? h.z : h.w;
    return max(mix(s, p, f * f * f), 0.016 + 0.004 * k) * u.h * 0.485;
}
inline float rowsAt(float S, float H) { return clamp(H / (3.1 * S), 1.6, float(ROWS)); }
inline uint slotId(int c, int k, int up) { return uint((c * ROWS + k) * 2 + up); }
inline Slot slotAt(constant U& u, const device float4* hull, float S, int c, int k, int dn) {
    Slot s; float px = rowPitch(u, S, k), side = dn ? 1 : -1; uint id = slotId(c, k, dn);
    float x = (c + fract(k * 0.618 + dn * 0.31) + 0.34 * (hash1(id) - 0.5)) * px;
    float4 h = hullAt(hull, x / u.w), hb = hullAt(hull, (x + px) / u.w), ha = hullAt(hull, (x - px) / u.w);
    float Rn = rowsAt(S, hullY(u, S, h, side, 0, 0));
    float f0 = streamline(k, Rn), f1 = streamline(k + 1, Rn), f = 0.5 * (f0 + f1);
    float y = f * hullY(u, S, h, side, f, k);
    float ya = f * hullY(u, S, ha, side, f, k), yb = f * hullY(u, S, hb, side, f, k);
    s.pos = float2(x, u.h * 0.5 + side * y);
    s.slope = clamp(side * (yb - ya) / (2 * px), -0.85, 0.85);
    s.half_ = clamp((f1 - f0) * hullY(u, S, h, side, f, k) * 0.47, 0.5 * S, 3.4 * S);
    s.len = min(px * 0.485, s.half_ * 3.2);
    s.f = f; s.fill = saturate(Rn - k); return s;
}
// Where bullet i of a volley lands: a dock just behind the cursor of that moment
inline int3 homeSlot(constant U& u, const device float4* hull, float S, float4 va, int i, float T) {
    // squadrons of six land in line astern, each on its own streamline
    int dn = i & 1, e = i / 2, sq = e / 6, n = int(va.w) + 4096; float2 r = hash2(uint(n * 64 + sq * 2 + dn));
    float x = (va.x + T) / u.dur * u.w - 2 * S;
    float4 h = hullAt(hull, x / u.w); float Rn = rowsAt(S, hullY(u, S, h, dn ? 1 : -1, 0, 0));
    int k = clamp(int(fract((sq + 0.5) / 8.0 + n * 0.382) * (Rn - 0.3)), 0, ROWS - 1);
    float px = rowPitch(u, S, k);
    return int3(clamp(int(round(x / px - fract(k * 0.618 + dn * 0.31))) - e % 6 - int(r.x * r.x * 5), 0, COLS - 1), k, dn);
}
inline float flightTime(constant U& u, float calm) { return u.p1 * (1 + 1.1 * calm); }
inline int bulletsOf(float4 a, float4 b) { return b.z > 0.5 ? 48 : a.z > 0.5 ? (a.y < 0.2 ? 64 : 80) : a.y < 0.3 ? 64 : PER; }

kernel void clearHeat(device uint* heat [[buffer(8)]], uint id [[thread_position_in_grid]]) { heat[id] = 0; }
// A landed bullet heats the dock it dropped into
kernel void stepHeat(constant U& u [[buffer(0)]], device atomic_uint* heat [[buffer(8)]], const device Volley* vol [[buffer(9)]],
                     const device float4* hull [[buffer(10)]], uint2 g [[thread_position_in_grid]]) {
    int v = int(g.x) / PER, i = int(g.x) % PER; float4 a = vol[v].a;
    if (a.x < 0 || i >= bulletsOf(a, vol[v].b)) return;
    float T = flightTime(u, a.z), lag = u.t - a.x - T - SPREAD * (i / 2) / float(PER / 2);
    if (lag < 0 || lag > 2.5) return;
    int3 s = homeSlot(u, hull, unitS(u), a, i, T);
    atomic_fetch_max_explicit(&heat[slotId(s.x, s.y, s.z)], uint(4096 * exp(-lag * 3.4) * (0.35 + 0.55 * a.y) * (1 - 0.45 * a.z)), memory_order_relaxed);
}

struct DockV { float4 position [[position]]; float2 p; float2 half_ [[flat]]; float3 col [[flat]]; float3 rim [[flat]];
               float3 L [[flat]]; float lum [[flat]]; float hollow [[flat]]; float hot [[flat]]; };

vertex DockV dockV(uint vid [[vertex_id]], uint id [[instance_id]], constant U& u [[buffer(0)]],
                   const device State* st [[buffer(8)]], const device float4* tint [[buffer(9)]], const device float4* hull [[buffer(10)]],
                   const device uint* heat [[buffer(11)]], texture2d<float> track [[texture(0)]], texture2d<float> spec [[texture(1)]]) {
    DockV o; o.position = float4(2, 2, 0, 1);
    float S = unitS(u); int dn = id & 1, k = (int(id) >> 1) % ROWS, c = (int(id) >> 1) / ROWS;
    if ((c - 1) * rowPitch(u, S, k) > u.w) return o;
    Slot s = slotAt(u, hull, S, c, k, dn);
    float X = s.pos.x / u.w, side = dn ? 1 : -1;
    if (X > 1 || s.fill < 0.02) return o;

    float cx = u.pos * u.w, fly = st->fly, fresh = smoothstep(0.5, 1.0, u.sinceSeek);
    float front = (frontPos(u) - X) * u.w, turn = smoothstep(-2.0 * S, 7.0 * S, front);
    // behind the cursor the docks stand open until a bullet drops in
    float age = u.t - X * u.dur, hot = heat[id] / 4096.0 * fly * fresh;
    float filled = max(smoothstep(0.0, 0.6, age - u.p1 * (0.7 + 0.8 * hash1(id * 3u))), saturate(hot * 4));
    float away = age > 0 ? (1 - filled) * fly * fresh : 0;
    // the docking front of a seek: a hot bow wave that opens the streamlines
    float bow = 0;
    if (u.sinceSeek < 1.0) {
        float dir = u.pos > u.seekFrom ? 1 : -1, q = -front * dir;     // > 0 ahead of the front
        bow = (q > 0 ? exp(-q / (9 * S)) : exp(q / (46 * S))) * (1 - smoothstep(0.45, 0.8, u.sinceSeek)) * saturate(abs(u.pos - u.seekFrom) * u.w / (60 * S));
        hot = max(hot, bow);
    }
    // the band this streamline stands for: bass inside, treble outside
    float e = spec.sample(smp, float2(X, 0.02 + 0.90 * s.f)).x, band = smoothstep(0.12, 0.85, e);

    float2 pos = s.pos;
    pos.y += side * bow * (4 + 9 * s.f) * S;
    float2 md = pos - float2(u.mouseX, u.mouseY); float ml = length(md) + 1e-3, mw = u.hover * exp(-ml * ml / (900 * S * S));
    pos += md / ml * mw * 7 * S;
    float dx = pos.x - cx, wave = 0;                                    // every volley kicks the fleet
    for (int i = 0; i < 4; ++i) {
        float2 r = st->rec[i]; float q = (abs(dx) - r.x * 420 * S) / (28 * S);
        wave += exp(-q * q) * r.y * exp(-r.x * 1.5);
    }
    wave *= fly * fresh; pos.x += sign(dx) * wave * 2.0 * S; pos.y += side * wave * s.f * 2.6 * S;

    float4 tn = tintAt(tint, X);
    float3 j = mix(tn.rgb, tn.rgb * float3(0.95, 0.42, 1.15) + float3(0, 0, 0.22), smoothstep(0.35, 1.0, s.f) * 0.75), cream = float3(1.0, 0.84, 0.60);
    float3 played = mix(j, cream, 0.42 * (1 - smoothstep(0.0, 0.35, s.f)) * band) * (0.46 + 0.80 * band);
    float3 wait = mix(float3(0.052, 0.085, 0.165), float3(0.10, 0.17, 0.27), band * (1 - 0.6 * s.f)) * (0.55 + 0.75 * band);
    if (u.dark < 0.5) {
        wait = mix(float3(0.34, 0.39, 0.48), float3(0.12, 0.17, 0.27), band);
        played = pow(max(j, 0.02), 1.25) * mix(float3(1.0, 0.80, 0.90), float3(0.82, 0.46, 0.60), band);
    }
    o.col = mix(wait, played, turn);
    o.rim = mix(wait * 2.4 + 0.05, mix(j, float3(1), 0.6), turn);
    o.hollow = away; o.hot = hot;
    float3 toL = float3(cx - pos.x, u.h * 0.5 - pos.y, 40 * S); float dist = length(toL);
    o.lum = u.p7 * ((0.25 + 1.0 * st->lit) * fly / (1 + pow(dist / (80 * S), 2.0)) * 1.4 + wave * 0.6);
    if (u.dark < 0.5) o.lum *= 0.25;
    float ang = atan(s.slope) + turn * M_PI_F * side;
    float2 ax = float2(cos(ang), sin(ang)), ay = float2(-ax.y, ax.x);
    o.L = float3(dot(toL.xy, ax), dot(toL.xy, ay), toL.z) / dist;

    float2 h = float2(s.len, s.half_) * (0.80 + 0.20 * band) * s.fill * u.p2 * (1 + 0.35 * hot + 0.3 * mw);
    h.y = max(h.y, 0.42 * S); h.x = max(h.x, h.y);
    o.half_ = h;
    float2 q = (float2(vid & 1, vid >> 1) * 2 - 1) * (h + 1.0);
    o.p = q; pos += ax * q.x + ay * q.y;
    o.position = float4(pos / float2(u.w, u.h) * float2(2, -2) + float2(-1, 1), 0, 1);
    return o;
}

// Bullet: a capsule, blunt tail at -x, slimmer nose at +x
inline float bullet(float2 p, float2 h, thread float2& n) {
    float r1 = h.y, r2 = h.y * 0.42, a = h.x - r1, b = h.x - r2;
    float t = saturate((p.x + a) / max(a + b, 1e-3)), r = mix(r1, r2, t);
    float2 d = float2(p.x - mix(-a, b, t), p.y); float l = length(d);
    n = d / max(r, 0.3); return l - r;
}
fragment float4 dockF(DockV in [[stage_in]], constant U& u [[buffer(0)]]) {
    float2 n2; float d = bullet(in.p, in.half_, n2), cov = saturate(0.5 - d);
    if (cov <= 0) discard_fragment();
    float3 n = normalize(float3(n2, sqrt(max(0.06, 1 - dot(n2, n2)))));
    float diff = saturate(dot(n, in.L)), spec = pow(saturate(dot(n, normalize(in.L + float3(0, 0, 1)))), 24.0);
    float3 c = in.col * (0.45 + 0.65 * n.z * n.z);
    c += (in.col * 1.6 + 0.02) * diff * in.lum + in.rim * spec * (in.lum * 0.7 + 0.10);
    float3 blaze = u.dark > 0.5 ? mix(in.col * 1.5, float3(1.0, 0.86, 0.62), 0.75 * n.z * n.z) * 1.15 : in.col * float3(0.80, 0.55, 0.60);
    c = mix(c, blaze, saturate(in.hot));
    float ring = saturate(1.0 - abs(d + 0.9) * 1.1);                  // an empty dock: only its outline
    float a = cov * mix(1.0, 0.38 * ring + 0.05, in.hollow);
    return float4(c * a, a);
}

// ---------------------------------------------------------------- volleys in flight
struct FlyV { float4 position [[position]]; float2 p; float r [[flat]]; float tail [[flat]]; float nose [[flat]];
              float soft [[flat]]; float3 core [[flat]]; float3 rim [[flat]]; float a [[flat]]; };
struct Shot { float2 p; float z; };
struct Fig { int fam, m; float n, side, q, lane, Rx, y0, y1, open; };

inline float easeOut(float x) { x = 1 - saturate(x); return 1 - x * x * x; }
// s = 0 at the muzzle, 1 in the dock. The figures turn about the hairline and stand above and below the wave.
inline Shot shotAt(constant U& u, float S, thread const Fig& g, float s, float2 ship, float2 home, float fly) {
    float dir = (int(g.n) & 2) ? 1 : -1, spin = g.n * 0.11 + dir * s * 1.5; float3 p; float yy, tilt = 0.10;
    if (g.fam == 0) {                    // hoop: a petalled ring standing around the wave
        float a = M_PI_F * g.q, r = 0.84 + 0.16 * cos(2 * a * g.m), l = spin;
        p = float3(cos(a) * cos(l), 0, cos(a) * sin(l)) * r; yy = sin(a) * r;
    } else if (g.fam == 1) {             // horns: a cone spiral climbing away from the wave, one up, one down
        float a = g.q * M_PI_F * 2.3 + spin * 1.3, r = 0.12 + 0.88 * g.q;
        p = float3(cos(a), 0, sin(a)) * r; yy = 0.10 + 0.88 * g.q;
    } else if (g.fam == 2) {             // wings: a butterfly loop, folding about the hairline
        float a = M_PI_F * g.q;
        p = float3(sin(2 * a), 0, 0) * (0.80 + 0.20 * cos(2 * a * g.m)); p = float3(p.x * cos(spin * 0.7), 0, p.x * sin(spin * 0.7)); yy = 0.96 * pow(sin(a), 1.4);
    } else if (g.fam == 3) {             // crown: a wavy ring above, its mirror image below
        float a = 2 * M_PI_F * g.q;
        p = float3(cos(a + spin), 0, sin(a + spin)); yy = 0.66 + 0.15 * cos(a * g.m); tilt = 0.42;
    } else if (g.fam == 5) {             // needles: a small fan of straight rays
        float ray = floor(g.q * 4) / 3 * 2 - 1, l = fract(g.q * 4), b = ray * 1.15 + dir * 0.12, r = 0.35 + 0.75 * l;
        p = float3(sin(b), 0, 0.3 * dir) * r; yy = cos(b) * r;
    } else {                             // calm: one petal, opening slowly, closing slowly
        float a = g.q, w = sin(2 * M_PI_F * a), h = sin(M_PI_F * a), l = spin * 0.45;
        p = float3(w * 0.62 * cos(l) + h * h * 0.25 * sin(l), 0, w * 0.62 * sin(l)); yy = pow(h, 1.2);
    }
    float gx = smoothstep(-0.05, 0.56, s), gy = 0.45 * easeOut(s / 0.30) + 0.55 * smoothstep(0.0, 0.60, s);
                               // up and down first, then out
    float y = mix(g.y0 * smoothstep(0.0, 0.3, yy), g.y1, yy) + p.z * tilt * 30 * S;
    y = min(y, u.h * 0.5 - 6 * S);
    float hx = smoothstep(0.52, 0.93, s), hy = smoothstep(0.58, 1.0, s); hy *= hy;    // glide over the dock, then drop in
    hx = mix(1.0, hx, fly); hy = mix(1.0, hy, fly);
    float z = p.z * g.Rx * (1 - hx) * gx, persp = 330 * S / (330 * S - z);
    float2 fig = ship + float2(p.x * g.Rx * gx * persp, g.side * y * gy) * g.open;
    float2 o = float2(mix(fig.x, home.x, hx), mix(fig.y, home.y, hy));
    float2 d = o - ship; float l = length(d) + 1e-3, cr = u.p5 * S;
    o += d / l * cr * exp(-l * l / (cr * cr * 1.4 + 1e-3)) * fly * (1 - hx);
    return { o, z };
}
inline FlyV emit(FlyV o, uint vid, constant U& u, float S, float2 p, float2 ax, float r, float tail, float nose) {
    o.r = r; o.tail = tail; o.nose = nose;
    float pad = 2 + o.soft + 1.2 * S; float2 c = float2(vid & 1, vid >> 1), ay = float2(-ax.y, ax.x);
    float2 q = float2(mix(-tail - r - pad, nose + pad, c.x), (c.y * 2 - 1) * (r + pad));
    o.p = q; float2 pos = p + ax * q.x + ay * q.y;
    o.position = float4(pos / float2(u.w, u.h) * float2(2, -2) + float2(-1, 1), 0, 1);
    return o;
}

// Seek: a tapered comet of separate bullets, wound around the wave, right behind the docking front
inline FlyV comet(uint vid, int i, bool frontPass, constant U& u, const device float4* tint) {
    FlyV o; o.position = float4(2, 2, 0, 1);
    if (u.sinceSeek > 1.3) return o;
    float S = unitS(u), k = (i + 0.5) / float(COMET), lag = 0.03 + 0.42 * pow(k, 1.3), g = (u.sinceSeek - lag) / 0.6;
    float run = (u.pos - u.seekFrom) * u.w;
    if (g <= 0 || g >= 1 || abs(run) < 12 * S) return o;
    float x = mix(u.seekFrom, u.pos, runEase(g)) * u.w, dir = sign(run), taper = pow(1 - k, 0.7);
    int st = i % 4; float ph = st * M_PI_F * 0.5 + x * dir / (34 * S) * (st & 1 ? 1 : -1) - u.sinceSeek * 5;
    float amp = min(abs(run) / (6 * S), 0.40 * u.h / S) * S * (0.25 + 0.75 * taper) * sin(M_PI_F * saturate(g * 1.02)) * (0.75 + 0.25 * hash1(uint(i)));
    float z = cos(ph);
    if ((z >= 0) != frontPass) return o;
    float2 p = float2(x, u.h * 0.5 + sin(ph) * amp);
    float r = (0.9 + 2.0 * taper) * S * u.p2 * (0.85 + 0.25 * z) * smoothstep(0.0, 0.12, g) * (1 - smoothstep(0.9, 1.0, g));
    float sp = abs(run) / 0.6 * 6 * g * (1 - g) / 60;                  // pixels in 1/60 s
    float3 j = (st & 1) ? (u.dark > 0.5 ? float3(0.12, 0.55, 1.0) : float3(0.0, 0.22, 0.75)) : tintAt(tint, x / u.w).rgb;
    float hot = taper * taper;
    j = mix(j, float3(1, 0.9, 0.75), 0.4 * hot);
    o.rim = j * (0.8 + 0.8 * hot); o.core = mix(j, float3(1, 0.97, 0.92), 0.75) * (0.9 + 0.6 * hot);
    if (u.dark < 0.5) { o.rim = pow(j, 1.2) * 0.85; o.core = mix(j, float3(1), 0.7); }
    o.soft = 1; o.a = saturate(r);
    return emit(o, vid, u, S, p, float2(dir, 0), r, min(sp, 4 * r), r);   // at most three times as long as wide
}

inline FlyV flight(uint vid, uint id, bool frontPass, constant U& u, const device float* live, const device State* st,
                   const device float4* tint, const device float4* hull, const device Volley* vol) {
    if (int(id) >= VOLLEYS * PER) return comet(vid, int(id) - VOLLEYS * PER, frontPass, u, tint);
    FlyV o; o.position = float4(2, 2, 0, 1);
    float S = unitS(u), fly = st->fly;
    int v = VOLLEYS - 1 - int(id) / PER, i = int(id) % PER;            // oldest first
    float4 a = vol[v].a, b = vol[v].b;
    int cnt = bulletsOf(a, b);
    if (a.x < 0 || i >= cnt || fly < 0.01) return o;
    float T = flightTime(u, a.z), age = u.t - a.x - SPREAD * (i / 2) / float(PER / 2);
    if (age <= 0 || age >= T) return o;
    float power = a.y, s = age / T; bool minor = b.z > 0.5, calm = a.z > 0.5;
    int kd = int(b.y + 0.5), n = int(a.w);

    float2 ship = float2(u.pos * u.w, u.h * 0.5);
    int3 hs = homeSlot(u, hull, S, a, i, T); Slot dock = slotAt(u, hull, S, hs.x, hs.y, hs.z);
    Fig g; g.side = (i & 1) ? 1 : -1; g.n = a.w - 1024 * floor(a.w / 1024);
    int half_ = cnt / 2, e = i / 2;
    int lanes = 1, per = half_ / lanes;
    g.lane = float(e / per); g.q = (e % per + 0.5) / float(per);
    g.m = u.p6 >= 1.5 ? int(round(u.p6)) : 2 + (kd * 3 + 1) % 3;
    g.fam = calm ? 4 : minor ? 5 : (kd + (n >> 5)) & 3;                // the figure changes every two bars
    g.Rx = min(0.055 * u.w, 125 * S) * u.p0 * (0.55 + 0.45 * b.w) * (minor ? 0.72 : 1.0);
    float4 h = hullAt(hull, u.pos); float H = (g.side < 0 ? h.x : h.y) * u.h * 0.485;
    g.y0 = H * 0.55; g.y1 = mix(min(H + 12 * S, u.h * 0.47), u.h * 0.47, calm ? 0.55 : 0.35 + 0.65 * b.w) * (minor ? 0.86 : 1.0) * min(u.p0, 1.0);
    g.open = u.sinceSeek < 1.6 ? smoothstep(0.55, 1.25, u.sinceSeek) : 1;
    float vis = u.sinceSeek < 1.6 ? smoothstep(0.55, 0.8, u.sinceSeek) : 1;
    Shot p = shotAt(u, S, g, s, ship, dock.pos, fly), p0 = shotAt(u, S, g, max(s - 0.03 / T, 0.0), ship, dock.pos, fly);
    if ((p.z >= 0) != frontPass) return o;

    float2 vv = p.p - p0.p; float sp = length(vv);
    float2 ax = sp > 0.05 ? vv / sp : float2(-1, 0);
    float depth = p.z / (g.Rx + 1e-3), persp = 330 * S / (330 * S - p.z);
    float back = smoothstep(0.52, 0.90, s);
    bool orb = !minor;
    float r = (orb ? 2.0 : 1.0) * S * (0.75 + 0.40 * power) * (0.8 + 0.3 * depth) * smoothstep(0.0, 0.06, s);
    r = mix(r, dock.half_ * 0.9, back) * u.p2 * persp * mix(1.0, fly, 0.8) * vis;
    float tail = min(sp * (orb ? 1.6 : 3.5), (orb ? 5.0 : 12.0) * r) + (orb ? 0 : r * 2);
    float tw = 0.75 + 0.8 * live[clamp(int(g.q * 400) + 20, 0, 511)];

    float3 j = minor ? (u.dark > 0.5 ? float3(0.10, 0.52, 1.0) : float3(0.0, 0.22, 0.75)) : (n & 2) ? jewel(tintAt(tint, b.x).w + 0.30) : tintAt(tint, b.x).rgb;   // two beats in the wave's colour, two in its neighbour's
    if (calm) j = mix(j, u.dark > 0.5 ? float3(0.35, 0.62, 1.0) : float3(0.1, 0.25, 0.6), 0.25);
    j = mix(j, tintAt(tint, dock.pos.x / u.w).rgb, back);
    float hot = exp(-s * 6.0) * (0.4 + power) + 0.5 * smoothstep(0.8, 1.0, s);
    float fade = mix(0.16, 1.0, smoothstep(-0.8, 0.6, depth)) * mix(1.0, 0.75, smoothstep(0.2, 0.6, s)) * (1 + 0.8 * hot) * (calm ? 0.8 : 1.0);
    j = mix(j, float3(1.0, 0.9, 0.75), 0.45 * saturate(hot));
    o.rim = j * j * 1.15 * fade * tw + j * 0.12 * fade; o.core = mix(j, float3(1, 0.95, 0.85), 0.42) * 1.45 * fade * tw;
    if (u.dark < 0.5) { o.rim = pow(j, 1.2) * 0.85; o.core = mix(j, float3(1), 0.7); }
    o.soft = 1 + max(0.0, -depth) * 0.8 * S;
    o.a = saturate(r / 0.8) * smoothstep(0.02, 0.3, fly);              // paused: the docked bullet takes over
    return emit(o, vid, u, S, p.p, ax, r, tail, orb ? r : r * 1.6);
}
#define FLY_ARGS uint vid [[vertex_id]], uint id [[instance_id]], constant U& u [[buffer(0)]], const device float* live [[buffer(1)]], \
    const device State* st [[buffer(8)]], const device float4* tint [[buffer(9)]], const device float4* hull [[buffer(10)]], const device Volley* vol [[buffer(11)]]
vertex FlyV flightBackV(FLY_ARGS) { return flight(vid, id, false, u, live, st, tint, hull, vol); }
vertex FlyV flightFrontV(FLY_ARGS) { return flight(vid, id, true, u, live, st, tint, hull, vol); }

fragment float4 flightF(FlyV in [[stage_in]], constant U& u [[buffer(0)]]) {
    float S = unitS(u);
    float2 p = in.p; p.x *= p.x > 0 ? in.r / in.nose : 1;
    float d = length(p) - in.r;                                   // head
    float head = saturate(0.5 - d / in.soft);
    float edge = saturate(0.5 - (d - 1.1 * S) / in.soft) * 0.75;  // dark outline, keeps it readable over the fleet
    float inner = saturate(0.5 - (d + in.r * 0.55) / max(in.soft, in.r * 0.7));
    float t = saturate(-in.p.x / max(in.tail, 1.0));              // tail
    float w = in.r * (1 - t) * 0.8;
    float tail = in.p.x < 0 ? saturate((w - abs(in.p.y)) / in.soft + 0.5) * pow(1 - t, 2.0) * 0.55 * step(0.001, 1 - t) : 0;
    float3 hc = mix(in.rim, in.core, inner);
    float a = max(max(head, edge), tail * 0.5);
    float3 c = hc * head + in.rim * tail * (1 - head);
    if (u.dark < 0.5) c += in.rim * 0.35 * max(0.0, a - head);
    return float4(c, a) * in.a;
}

// ---------------------------------------------------------------- picture
// Cubic B-spline lookup in one mip level: no visible texels in the glow
inline float4 soft(texture2d<float> t, float2 uv, int l) {
    float2 sz = float2(t.get_width(l), t.get_height(l)), p = uv * sz - 0.5, i = floor(p), f = p - i, f2 = f * f, f3 = f2 * f;
    float2 w0 = (1 - f) * (1 - f) * (1 - f) / 6, w1 = (4 - 6 * f2 + 3 * f3) / 6, w3 = f3 / 6, w2 = 1 - w0 - w1 - w3;
    float2 a = w0 + w1, b = w2 + w3, pa = (i - 0.5 + w1 / a) / sz, pb = (i + 1.5 + w3 / b) / sz;
    float L = l;
    return (t.sample(smpMip, float2(pa.x, pa.y), level(L)) * a.x + t.sample(smpMip, float2(pb.x, pa.y), level(L)) * b.x) * a.y
         + (t.sample(smpMip, float2(pa.x, pb.y), level(L)) * a.x + t.sample(smpMip, float2(pb.x, pb.y), level(L)) * b.x) * b.y;
}
fragment float4 compose(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device State* st [[buffer(8)]], const device float4* tint [[buffer(9)]],
                        texture2d<float> track [[texture(0)]], texture2d<float> fleet [[texture(8)]]) {
    float S = unitS(u);
    float2 px = in.position.xy, sz = float2(u.w, u.h);
    float cx = u.pos * u.w, cy = u.h * 0.5;
    float2 d = px - float2(cx, cy);
    float3 c = bgCol(u);
    float3 j = tintAt(tint, u.pos).rgb;
    float4 f = fleet.sample(smp, in.uv, level(0));
    float4 g1 = soft(fleet, in.uv, 2), g2 = soft(fleet, in.uv, 4);
    float lit = (0.25 + 0.75 * st->lit) * st->fly;
    if (u.dark > 0.5) {
        c += j * 0.03 * lit * exp(-dot(d, d) / (2 * 190 * 190 * S * S)) * u.p7;
        c = c * (1 - f.a) + f.rgb;
        c += (g1.rgb * 0.28 + g2.rgb * 0.45) * u.p4 * 2 * (1 - 0.5 * f.a);
    } else {
        float sh = fleet.sample(smpMip, in.uv - float2(1.5, 3) * S / sz, level(2)).a;
        c *= 1 - 0.28 * sh;
        c = c * (1 - f.a) + f.rgb;
    }
    // ship: exact hairline, open around the dot
    float r = length(d), line = saturate(0.5 * u.scale + 0.5 - abs(d.x)) * smoothstep(7 * S, 12 * S, abs(d.y));
    float dot_ = saturate(2.2 * S - r + 0.5);
    float ring = saturate(1.0 - abs(r - 7 * S) / (0.5 * u.scale)) * 0.6;
    float3 ink = u.dark > 0.5 ? float3(1.25) : float3(0.03, 0.04, 0.07);
    float halo = saturate((9 * S - r) / (3 * S));
    c = mix(c, bgCol(u), halo * 0.75);
    c = mix(c, ink, max(max(line * 0.9, ring), dot_));
    if (u.hover > 0.01) c = mix(c, ink, 0.35 * u.hover * saturate(1.0 - abs(px.x - u.mouseX)));
    // soft shoulder, keeps hue
    float mx = max(c.r, max(c.g, c.b));
    if (mx > 0.75) c *= (0.75 + 0.75 * (1 - exp(-(mx - 0.75) / 0.75))) / mx;
    return float4(c, 1);
}
