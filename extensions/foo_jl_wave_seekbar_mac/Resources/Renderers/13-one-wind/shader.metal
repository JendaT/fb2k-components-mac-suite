// One Wind. A meadow: every blade is one moment of the track. Units are device pixels.
// state[0] = (height norm, sim threshold, sim top, activity), state[1] = (height exponent, full loudness, busy, -),
// state[2..13] = gusts (pos 0..1, track time, strength, seed), state[14] = gale, state[15].x = 1 once the track's own scale is known
constant uint NROW = 6144;       // blades per depth row, 4 rows
constant int GUSTS = 12;
constant float CRLO = 0.36, CRHI = 0.5;
constant float FURROW = 0.4;     // seconds a seek furrow runs

inline float4 trow(texture2d<float> track, float x, int row) {
    return track.sample(smp, float2(x, (float(row) + 0.5) / float(track.get_height())), level(0));
}
inline float ease(float x) { x = saturate(x); return x * x * (3 - 2 * x); }
// Border between played and unplayed: runs from the old to the new position after a seek
inline float edgeAt(constant U& u, float since) { return since >= FURROW ? u.pos : mix(u.seekFrom, u.pos, ease(since / FURROW)); }
inline float unitS(constant U& u) { return u.scale * clamp(u.h / u.scale / 130.0, 0.55, 1.4); }
inline float simAt(texture2d<float> ssm, float x, float y) {
    float d = 1.5 / 512.0;
    return (ssm.sample(smp, float2(x - d, y), level(0)).x + ssm.sample(smp, float2(x, y), level(0)).x * 2 + ssm.sample(smp, float2(x + d, y), level(0)).x) * 0.25;
}

// A drop: the 1 s loudness jumps by a good part of the track's range, and this is the steepest moment within 2 s either side.
// Tested on a fixed time grid so the answer is the same on every frame. Returns the jump (0 = no drop).
constant float DQ = 0.25, DROPMIN = 0.62;
inline float jumpAt(texture2d<float> track, float T, float dur) { return trow(track, (T + 1.0) / dur, 5).x - trow(track, (T - 1.0) / dur, 5).x; }
static float dropAt(texture2d<float> track, float T, float dur, float hiL) {
    float j = jumpAt(track, T, dur) / hiL; if (j < DROPMIN) return 0;
    for (int m = -12; m <= 12; ++m) { if (m == 0) continue; float o = jumpAt(track, T + float(m) * DQ, dur) / hiL; if (o > j || (m < 0 && o == j)) return 0; }
    return j;
}

// ---------------------------------------------------------------- state: one thread
kernel void stepState(constant U& u [[buffer(0)]], const device float4* fine [[buffer(4)]], const device float4* segs [[buffer(5)]], device float4* st [[buffer(8)]],
                      texture2d<float> track [[texture(0)]], texture2d<float> ssm [[texture(2)]]) {
    // The track's own scale never changes: read it once
    float norm = st[0].x, gam = st[1].x, hiL = st[1].y;
    if (st[15].x < 0.5) {
        // 95th percentile of the peaks sets the meadow's height
        int cnt[32]; for (int i = 0; i < 32; ++i) cnt[i] = 0;
        for (int i = 0; i < 512; ++i) {
            float4 l = track.read(uint2(i * 8 + 3, 0)), r = track.read(uint2(i * 8 + 3, 1));
            float pk = max(max(abs(l.x), abs(l.y)), max(abs(r.x), abs(r.y)));
            cnt[clamp(int(pk * 32), 0, 31)]++;
        }
        int acc = 0, bin = 31; for (; bin > 0; --bin) { acc += cnt[bin]; if (acc >= 26) break; }
        norm = 1.0 / max((float(bin) + 0.5) / 32.0, 0.04);
        // 95th percentile of the loudness: the height of a full-grown stretch
        for (int i = 0; i < 32; ++i) cnt[i] = 0;
        for (int i = 0; i < 512; ++i) cnt[clamp(int(track.read(uint2(i * 8 + 3, 5)).x * 32), 0, 31)]++;
        int hb = 31; acc = 0; for (; hb > 0; --hb) { acc += cnt[hb]; if (acc >= 26) break; }
        hiL = max((float(hb) + 0.5) / 32.0, 0.05);
        int mb = 0; acc = 0; for (; mb < 31; ++mb) { acc += cnt[mb]; if (acc >= 256) break; }
        // contrast: the exponent that puts the median loudness at half height (flat, loud tracks get expanded)
        gam = clamp(log(0.5) / log(clamp((float(mb) + 0.5) / (float(hb) + 0.5), 0.05, 0.95)), 0.7, 1.9);
        st[15].x = 1;
    }
    // similarity of now to the whole track: only the best third may bow
    float m = 0, m2 = 0;
    for (int i = 0; i < 128; ++i) { float s = ssm.sample(smp, float2((float(i) + 0.5) / 128, u.pos), level(0)).x; m += s; m2 += s * s; }
    m /= 128; float sd = sqrt(max(m2 / 128 - m * m, 0.0));
    float thr = max(u.p2, m + 0.4 * sd), top = thr + max(0.03, 0.8 * sd);
    float act = st[0].w + (u.playing - st[0].w) * (1 - exp(-u.dt * 5));
    st[0] = float4(norm, thr, top, act);
    // the latest onsets before now, each a gust. Stateless: a scan of the fine frames.
    float shsum = 0; int n = 0, f0 = min(int(u.t * u.fineRate), int(u.fineCount) - 2);
    float landed = u.t - (u.sinceSeek - FURROW);        // gusts from before a seek are gone
    int near = fineFrames(u, 3), side = fineFrames(u, 5);
    for (int f = f0 - 1; f > max(f0 - fineFrames(u, 130), 4) && n < GUSTS - 1; --f) {
        float o = fine[f].w; if (o < 0.22) continue;
        bool peak = true; for (int k = 1; k <= near; ++k) if (fine[f - k].w > o || fine[f + min(k, f0 - f)].w > o) peak = false;
        if (!peak) continue;
        float tt = float(f) / u.fineRate; if (tt < landed) break;
        shsum += 1 - (fine[max(f - side, 0)].w + fine[min(f + side, f0)].w) / (2 * o);    // percussive onsets stand alone; swells do not
        float ld = trow(track, tt / u.dur, 2).w;                 // quiet music raises only a light air
        st[2 + n] = float4(tt / u.dur, tt, saturate(o * 1.3) * (0.3 + 0.7 * smoothstep(0.05, 0.6, ld)), float(f)); ++n;
    }
    // how busy the music is: few onsets = calm air (matching passages bow half as far, and slowly)
    float busy = st[1].z + (smoothstep(0.62, 0.92, shsum / max(float(n), 1.0)) - st[1].z) * (1 - exp(-u.dt * 1.5));
    if (!(busy >= 0 && busy <= 1)) busy = 0;
    st[1] = float4(gam, hiL, busy, 0);
    for (; n < GUSTS - 1; ++n) st[2 + n] = float4(0);
    // a drop (a section boundary where the loudness jumps) is a gale over the whole meadow
    float4 gale = float4(0);
    int k0 = int(floor(u.t / DQ));
    for (int k = k0; k > k0 - 15; --k) {
        float T = float(k) * DQ, jmp = dropAt(track, T, u.dur, st[1].y);
        if (T < 2 || jmp <= 0) continue;
        int fc = int(T * u.fineRate), fb = fc; float ob = -1;       // the exact moment: the strongest onset nearby
        for (int f = max(fc - fineFrames(u, 30), 4); f < min(fc + fineFrames(u, 40), int(u.fineCount) - 2); ++f) if (fine[f].w > ob) { ob = fine[f].w; fb = f; }
        float tt = float(fb) / u.fineRate; if (tt > u.t || u.t - tt > 3.4 || tt < landed) continue;
        gale = float4(tt / u.dur, tt, saturate(0.5 + jmp), float(fb)); break;
    }
    st[14] = gale;
    // the landing of a seek is a gust too
    st[2 + GUSTS - 1] = (u.sinceSeek >= FURROW && u.sinceSeek < FURROW + 1.4) ? float4(u.pos, landed, 1, 9999 + floor(landed * 7)) : float4(0);
}

// ---------------------------------------------------------------- wind: damped springs, exact step
kernel void spring(constant U& u [[buffer(0)]], const device float4* st [[buffer(8)]],
                   texture2d<float> track [[texture(0)]], texture2d<float> ssm [[texture(2)]],
                   texture2d<float> prev [[texture(8)]], texture2d<float, access::write> next [[texture(9)]], uint2 g [[thread_position_in_grid]]) {
    float x = (float(g.x) + 0.5) / 2048.0, xp = x * u.w, row = float(g.y), S = unitS(u);
    float4 b = trow(track, x, 2); float bs = b.x / (b.x + b.y + b.z + 1e-4);
    float stiff = mix(0.6, 2.5, saturate(bs * 1.6)) * u.p6;
    float act = st[0].w, tgt = 0;
    for (int k = 0; k < GUSTS; ++k) {
        float4 G = st[2 + k]; if (G.z <= 0) continue;
        float d = x - G.x, tau = u.t - G.y - abs(d) / 1.5 - row * 0.03;
        if (tau < 0 || tau > 1.5) continue;
        float busy = st[1].z;
        float gate = smoothstep(st[0].y, st[0].z, simAt(ssm, x, G.x)) * mix(0.5, 1.0, busy);
        float near = exp(-abs(d) * u.w / (70 * S));
        float att = mix(mix(0.24, 0.06, busy), 0.06, near);
        float pulse = smoothstep(0.0, att, tau) * exp(-tau / 0.24);
        tgt += (d >= 0 ? 1.0 : -1.0) * G.z * mix(0.05, 1.0, max(gate, near)) * pulse;
    }
    float cap = mix(0.28, 0.62, st[1].z);                      // calm music: the meadow only sways
    tgt = clamp(tgt * 0.95 * u.p1 * act / sqrt(stiff), -cap, cap);
    {   // the gale: everything bows away from the cursor, then flutters in its wake
        float4 G = st[14]; float d = x - G.x, tau = u.t - G.y - abs(d) / 1.2 - row * 0.03;
        if (G.z > 0 && tau > 0 && tau < 3.0)
            tgt += (d >= 0 ? 1.0 : -1.0) * G.z * 0.85 * u.p1 * act * smoothstep(0.0, 0.07, tau) * exp(-tau / 0.65) * (0.78 + 0.22 * sin(tau * 21 + x * 140));
    }
    // ambient breeze, half strength when paused
    tgt += 0.07 * (fbm(float2(xp / S * 0.004 - u.time * 0.22, row * 3.7 + u.time * 0.06), 3) - 0.44) * 2 * (0.5 + 0.5 * act);
    // seek furrow: the stretch the furrow crossed in this step is pressed flat in its direction
    if (u.sinceSeek < FURROW + 0.02) {
        float a = edgeAt(u, max(u.sinceSeek - u.dt, 0.0)) * u.w, c = edgeAt(u, u.sinceSeek) * u.w;
        float ds = max(max(min(a, c) - xp, xp - max(a, c)), 0.0) / (16 * S);
        tgt += (u.pos >= u.seekFrom ? 1.0 : -1.0) * 1.25 * exp(-ds * ds);
    }
    float2 s = prev.read(g).xy;
    float w = 6.2832 * mix(1.15, 2.3, saturate(bs * 1.6)) * u.p6 * (1 + 0.08 * row), z = 0.2, dt = min(u.dt, 0.1);
    float wd = w * sqrt(1 - z * z), e = exp(-z * w * dt), c = cos(wd * dt), sn = sin(wd * dt);
    float y = s.x - tgt, v = s.y;
    float y1 = e * (y * c + (v + z * w * y) / wd * sn);
    float v1 = e * (v * c - (z * w * v + w * w * y) / wd * sn);
    float th = clamp(y1 + tgt, -1.2, 1.2);
    if (!(abs(th) < 2) || !(abs(v1) < 1e4)) { th = 0; v1 = 0; }
    // how much this place sounds like now: eased, used as light on the blades
    float like = smoothstep(st[0].y, st[0].z, simAt(ssm, x, u.pos));
    float lk = prev.read(g).z; lk += (like - lk) * (1 - exp(-u.dt * 4));
    next.write(float4(th, v1, lk, 0), g);
}

// ---------------------------------------------------------------- blades
inline float3 bladeHash(uint id) { return hash3(id * 2654435761u + 17u); }
inline bool grows(constant U& u, uint id) { return bladeHash(id).z < u.p0 * clamp(u.w / 4000.0, 0.2, 1.0); }
// Which blades grow at this density and width, in the order they are drawn: back row first
kernel void choose(constant U& u [[buffer(0)]], device ushort* order [[buffer(8)]], device uint* count [[buffer(9)]]) {
    uint n = 0;
    for (uint row = 4; row-- > 0;) for (uint j = 0; j < NROW; ++j) { uint id = row * NROW + j; if (grows(u, id)) order[n++] = ushort(id); }
    count[0] = 14; count[1] = n;
}
struct Blade { float2 root; float L, phi0, kappa, hw0, x01, played, theta, bass, cen, h1, h2, lamp, loud, part, like, kind; };

static Blade mkBlade(constant U& u, const device float4* st, texture2d<float> track, texture2d<float> bend, uint row, uint j) {
    Blade b; uint id = row * NROW + j; float S = unitS(u);
    float3 hs = bladeHash(id);
    b.h1 = hs.x; b.h2 = hs.y;
    b.x01 = (float(j) + 0.5 + (hash1(id ^ 0xABCD1234u) - 0.5) * 1.8) / float(NROW);
    float xp = b.x01 * u.w;
    float4 r0 = trow(track, b.x01, 0), r1 = trow(track, b.x01, 1), r2 = trow(track, b.x01, 2), r3 = trow(track, b.x01, 3), r5 = trow(track, b.x01, 5);
    float pkL = max(abs(r0.x), abs(r0.y)), pkR = max(abs(r1.x), abs(r1.y)), norm = st[0].x;
    float pk = (row == 0 ? pkL : row == 1 ? pkR : max(pkL, pkR)) * norm;
    // loudness shapes the height as well as the peaks: on a brick-walled track the peaks alone give a level hedge
    float gam = st[1].x, hiL = st[1].y;
    float3 shp = pow(saturate(float3(mix(r2.w, r5.x, 0.85), r5.y, r5.z) / hiL), float3(gam));
    pk = shp.x * (0.72 + 0.28 * min(pk, 1.0));
    float env = row < 2 ? pk : row == 2 ? mix(pk, shp.y, 0.45) : mix(pk, max(shp.y, 0.6 * shp.z), 0.75);
    env = min(env, 1.0);
    b.kind = trow(track, b.x01, 4).w * 64;
    b.bass = saturate(r2.x / (r2.x + r2.y + r2.z + 1e-4) * 1.6); b.cen = r3.y; b.loud = r2.w;
    float ground = u.h + 2.5 * u.scale - float(row) * 0.028 * u.h;
    const float tops[4] = { 0.82, 0.87, 0.90, 0.93 };
    b.L = max(u.h * tops[row] * env * (0.70 + 0.30 * sqrt(hs.x)) - (u.h - ground), 0.0) + u.h * (0.05 + 0.03 * hs.y) + 2.5 * u.scale;
    // transients (high crest) send up single tall stalks above the skyline
    float stalk = (row < 2 && hash1(id * 97u + 11u) > 0.95) ? max(smoothstep(CRLO, CRHI, r0.w), smoothstep(0.2, 0.45, r2.w - r5.x)) : 0.0;
    b.L *= 1 + 0.45 * stalk;
    b.hw0 = 0.5 * (1.5 + 3.5 * b.bass) * S * (0.75 + 0.5 * hs.y) * (1 - 0.1 * float(row));
    float bal = (r0.z - r1.z) / (r0.z + r1.z + 1e-4);
    float4 bd = bend.sample(smp, float2(b.x01 + (hs.y - 0.5) * 0.002, (float(row) + 0.5) / 4.0), level(0));
    float th = bd.x * (0.75 + 0.5 * hs.x); b.like = bd.z;
    // the parting at the cursor is exact and immediate, not sprung
    float dx = xp - u.pos * u.w, pw = u.p4 * S;
    float q = exp(-dx * dx / (pw * pw));
    th += (dx >= 0 ? 1.0 : -1.0) * 0.95 * q * (1 - 0.12 * float(row));
    b.part = q;
    float mx = xp - u.mouseX, mq = exp(-mx * mx / (26 * 26 * S * S)) * u.hover;
    th += (mx >= 0 ? 1.0 : -1.0) * 0.7 * mq;
    b.L *= 1 - 0.55 * exp(-dx * dx / (0.12 * pw * pw)) - 0.2 * mq;
    b.theta = th;
    float lean = -bal * 0.26 + (hs.y - 0.5) * 0.22;
    b.phi0 = lean + th * 0.35;
    b.kappa = (hs.x - 0.5) * 0.9 + lean + th * 1.15;
    b.root = float2(xp, ground);
    b.played = smoothstep(-3 * S, 3 * S, edgeAt(u, u.sinceSeek) * u.w - xp);
    b.lamp = exp(-abs(dx) / (38 * S));
    return b;
}
inline float sinc(float a) { return abs(a) < 1e-3 ? 1 : sin(a) / a; }
// point on the blade: a circular arc, so the length never changes
inline float2 bladeAt(Blade b, float s) {
    float a = b.kappa * s * 0.5, m = b.phi0 + a;
    return b.root + b.L * s * sinc(a) * float2(sin(m), -cos(m));
}
static float3 bladeCol(constant U& u, Blade b, uint row, float s) {
    float fresh = smoothstep(0.25, 0.7, b.cen);
    float bent = smoothstep(0.1, 0.55, abs(b.theta)) * (1 - b.part);
    float fogs = float(row) * (0.12 + 0.2 * u.p5);
    if (u.dark > 0.5) {
        float3 root = float3(0.004, 0.018, 0.007), mid = float3(0.030, 0.135, 0.022);
        float3 tip = mix(float3(0.50, 0.38, 0.10), float3(0.20, 0.46, 0.06), fresh) * (0.75 + 0.5 * b.h2);
        float3 c = mix(mix(root, mid, smoothstep(0.0, 0.6, s)), tip, smoothstep(0.45, 1.0, s) * smoothstep(0.45, 1.0, s));
        c = mix(c, float3(0.34, 0.56, 0.28) * (0.35 + 0.65 * s), bent * 0.62 * smoothstep(0.15, 0.6, s));   // pale undersides
        float lum = dot(c, float3(0.25, 0.6, 0.15));
        // unplayed: moonlit. Each section kind has its own slight hue (teal to blue-violet); the tips catch a cold rim light
        float3 tint = hsv(0.47 + 0.24 * hash1(uint(b.kind + 0.5) * 2246822519u + 3u), 0.42, 1.0);
        float3 un = mix(float3(lum), c, 0.18) * tint * 0.50 + float3(0.002, 0.004, 0.006) * s;
        un += mix(float3(0.34, 0.46, 0.66), tint, 0.35) * (0.05 + 0.20 * b.h2) * pow(s, 3.0);
        un += float3(0.10, 0.14, 0.15) * bent * 0.18 * s;
        c = mix(un, c, b.played);
        c *= 0.78 + 0.75 * b.like * (0.3 + 0.7 * s);          // light falls where the song sounds like now
        c = mix(c, float3(0.045, 0.062, 0.070) * (0.6 + 0.4 * b.played) * (0.8 + 0.5 * b.like) + c * 0.25, saturate(fogs));
        c += float3(1.0, 0.55, 0.18) * b.lamp * b.lamp * (0.07 + 0.22 * (1 - s)) * (0.3 + 0.7 * s);        // the light in the gap
        return c;
    }
    float3 root = float3(0.010, 0.030, 0.016), mid = float3(0.075, 0.20, 0.06);
    float3 tip = mix(float3(0.50, 0.40, 0.12), float3(0.22, 0.42, 0.10), fresh) * (0.8 + 0.4 * b.h2);
    float3 c = mix(mix(root, mid, smoothstep(0.0, 0.6, s)), tip, smoothstep(0.5, 1.0, s));
    c = mix(c, float3(0.50, 0.60, 0.42), bent * 0.6 * s * b.played);
    float lum = dot(c, float3(0.25, 0.6, 0.15));
    float3 tintL = hsv(0.47 + 0.24 * hash1(uint(b.kind + 0.5) * 2246822519u + 3u), 0.30, 1.0);
    float3 un = mix(float3(lum * 1.05 + 0.07) * tintL, c, 0.10);
    c = mix(un, c, b.played);
    return mix(c, bgCol(u) * 0.90, saturate(fogs * 0.6));
}

struct BV { float4 position [[position]]; float3 col; float c; float hw; float s; float side [[flat]]; };
vertex BV bladeV(uint vid [[vertex_id]], uint iid [[instance_id]], constant U& u [[buffer(0)]], const device float4* st [[buffer(8)]], const device ushort* order [[buffer(9)]],
                 texture2d<float> track [[texture(0)]], texture2d<float> bend [[texture(8)]]) {
    BV o; uint id = order[iid], row = id / NROW; Blade b = mkBlade(u, st, track, bend, row, id % NROW);
    float s = float(vid >> 1) / 6.0, sd = (vid & 1) ? 1.0 : -1.0;
    float phi = b.phi0 + b.kappa * s;
    float2 p = bladeAt(b, s), n = float2(cos(phi), sin(phi));
    float hw = b.hw0 * (1 - s * s * s) * (0.55 + 0.45 * smoothstep(0.0, 0.25, s));
    p += n * sd * (hw + 0.75);
    o.position = float4(p / float2(u.w, u.h) * float2(2, -2) + float2(-1, 1), 0, 1);
    o.col = bladeCol(u, b, row, s) * (1 + 0.35 * sin(phi) * (u.dark > 0.5 ? 1.0 : 0.3));   // leaning away from the light shows the lit face
    o.c = sd * (hw + 0.75); o.hw = hw; o.s = s; o.side = float(row);
    return o;
}
fragment float4 bladeF(BV in [[stage_in]], constant U& u [[buffer(0)]]) {
    float a = saturate(in.hw + 0.5 - abs(in.c)) * saturate(0.3 + in.hw * 1.4);
    float fold = smoothstep(-0.25, 0.25, in.c / max(in.hw, 0.6));     // a blade is folded along its midrib: left half faces the light
    float3 c = in.col * mix(1.28, 0.70, fold);
    if (u.dark < 0.5) a *= 0.95;
    return float4(c * a, a);
}

// ---------------------------------------------------------------- flowers at the tips
// twelve meadow pigments round the circle of fifths: neighbours in harmony are neighbours in colour
inline float3 petal(int k) {
    const float3 c[12] = { float3(0.80, 0.07, 0.04), float3(0.90, 0.30, 0.03), float3(0.95, 0.68, 0.05), float3(0.90, 0.84, 0.36),
                           float3(0.84, 0.88, 0.76), float3(0.32, 0.60, 0.90), float3(0.10, 0.22, 0.85), float3(0.30, 0.12, 0.70),
                           float3(0.55, 0.10, 0.55), float3(0.80, 0.10, 0.40), float3(0.90, 0.36, 0.50), float3(0.85, 0.30, 0.20) };
    return c[k];
}
// strongest (or second strongest) pitch class at x, as an index round the circle of fifths
static int noteAt(texture2d<float> chroma, float x, bool second2) {
    float best = -1, second = -1; int pc = 0, pc2 = 0;
    for (int k = 0; k < 12; ++k) {
        float y = (float(k) + 0.5) / 12.0;
        float v = chroma.sample(smp, float2(x - 0.003, y), level(0)).x + chroma.sample(smp, float2(x, y), level(0)).x + chroma.sample(smp, float2(x + 0.003, y), level(0)).x;
        if (v > best) { second = best; pc2 = pc; best = v; pc = k; } else if (v > second) { second = v; pc2 = k; }
    }
    if (second2) pc = pc2;
    return (((pc + 9) % 12) * 7) % 12;                       // row 0 is A
}
struct FV { float4 position [[position]]; float2 q; float3 col [[flat]]; float3 eye [[flat]]; float kind [[flat]]; float px [[flat]]; float rot [[flat]]; };
vertex FV flowerV(uint vid [[vertex_id]], uint iid [[instance_id]], constant U& u [[buffer(0)]], const device float4* st [[buffer(8)]],
                  texture2d<float> track [[texture(0)]], texture2d<float> chroma [[texture(3)]], texture2d<float> bend [[texture(8)]]) {
    FV o; o.position = float4(2, 2, 0, 1); o.q = 0; o.col = 0; o.eye = 0; o.kind = 0; o.px = 1; o.rot = 0;
    float S = unitS(u);
    float3 hs = hash3(iid * 747796405u + 5u);
    uint row = iid % 3; float x01 = (float(iid) + hs.x) / 4096.0;
    uint j = min(uint(x01 * float(NROW)), NROW - 1);
    uint id = row * NROW + j;
    if (!grows(u, id)) return o;
    Blade b = mkBlade(u, st, track, bend, row, j); if (b.part > 0.3) return o;
    float4 r4 = trow(track, b.x01, 4), r3 = trow(track, b.x01, 3);
    float tonal = r4.z;
    bool flower = tonal > 0.35 && hs.y < tonal * u.p3 * 0.62;
    bool awn = !flower && tonal <= 0.35 && hs.y < (0.25 + 0.5 * r3.z) * u.p3;
    if (!flower && !awn) return o;
    float2 tipP = bladeAt(b, 0.97);
    float open = smoothstep(0.0, 30 * S, edgeAt(u, u.sinceSeek) * u.w - b.x01 * u.w);
    float3 col; float size, kind;
    if (flower) {
        int pc = noteAt(chroma, b.x01, hash1(iid * 31u + 7u) < 0.25);          // a quarter carry the second strongest note
        col = petal(pc) * (u.dark > 0.5 ? 0.62 : 0.8);
        size = (1.25 + 1.0 * b.loud + 0.5 * hs.z) * S; kind = hs.z < 0.38 ? 1 : 0;      // 0 petals, 1 umbel
        float3 bud = u.dark > 0.5 ? float3(0.085, 0.115, 0.11) : float3(0.40, 0.44, 0.40);
        col = mix(bud, col, open); size *= mix(0.42, 1.0, open);
    } else {
        col = u.dark > 0.5 ? float3(0.62, 0.52, 0.30) : float3(0.55, 0.45, 0.25); size = (1.3 + 0.8 * hs.z) * S; kind = 2;
        col = mix(u.dark > 0.5 ? float3(0.075, 0.10, 0.10) : float3(0.5), col, open); size *= mix(0.6, 1.0, open);
    }
    float fog = float(row) * (0.10 + 0.15 * u.p5);
    col = mix(col, u.dark > 0.5 ? float3(0.03, 0.045, 0.05) : bgCol(u), fog);
    col += (u.dark > 0.5 ? float3(1.0, 0.62, 0.25) * b.lamp * b.lamp * 0.25 : float3(0));
    float2 q = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0);
    float ext = size * (kind == 2 ? 2.2 : 1.0) + 1;
    float2 p = tipP + q * ext;
    o.position = float4(p / float2(u.w, u.h) * float2(2, -2) + float2(-1, 1), 0, 1);
    o.q = q * ext; o.col = col; o.kind = kind; o.px = size; o.rot = b.phi0 + b.kappa + hs.z * 6.28 * (kind < 1.5 ? 1.0 : 0.0);
    o.eye = mix(col, u.dark > 0.5 ? float3(0.9, 0.62, 0.12) : float3(0.75, 0.5, 0.1), open);
    return o;
}
fragment float4 flowerF(FV in [[stage_in]], constant U& u [[buffer(0)]]) {
    float cs = cos(in.rot), sn = sin(in.rot);
    float2 q = float2(cs * in.q.x + sn * in.q.y, -sn * in.q.x + cs * in.q.y);
    float r = length(q), a; float3 c = in.col;
    if (in.kind < 0.5) {            // five petals and an eye
        float ang = atan2(q.y, q.x);
        float rad = in.px * (0.62 + 0.38 * abs(cos(2.5 * ang)));
        a = saturate(rad - r + 0.5);
        c = mix(in.eye, c * (0.75 + 0.35 * saturate(r / in.px)), smoothstep(in.px * 0.22, in.px * 0.36, r));
    } else if (in.kind < 1.5) {     // umbel: a ring of florets
        float ang = atan2(q.y, q.x), k = 6.2832 / 6.0;
        float aa = (floor(ang / k) + 0.5) * k;
        float2 cpt = float2(cos(aa), sin(aa)) * in.px * 0.62;
        float fr = in.px * 0.34;
        a = max(saturate(fr - length(q - cpt) + 0.5), saturate(fr - r + 0.5));
        c = mix(c, float3(dot(c, float3(0.33))), 0.25) * 1.1;
    } else {                        // awn: a pale spikelet along the blade
        float2 e = q / float2(in.px * 0.55, in.px * 2.0);
        a = saturate((1 - length(e)) * in.px * 0.8);
    }
    c *= 1.0 + 0.25 * (-q.x - q.y) / max(in.px, 1.0);     // lit from the upper left
    return float4(c * a, a);
}

// ---------------------------------------------------------------- seeds thrown by each onset
struct SV { float4 position [[position]]; float2 q; float3 col [[flat]]; float px [[flat]]; };
vertex SV seedV(uint vid [[vertex_id]], uint iid [[instance_id]], constant U& u [[buffer(0)]], const device float4* st [[buffer(8)]]) {
    SV o; o.position = float4(2, 2, 0, 1); o.q = 0; o.col = 0; o.px = 1;
    float S = unitS(u);
    uint k = iid % 13, n = iid / 13;                           // 8 per gust slot
    float4 G = k < 12 ? st[2 + k] : float4(0);
    if (G.z <= 0) return o;
    float age = u.t - G.y, life = 0.8;
    float cnt = (k == 11 ? 8.0 : 3.0 + 5.0 * G.z) * u.p7 * 2 * clamp(u.h / u.scale / 130.0, 0.4, 1.0);
    if (age < 0 || age > life || float(n) >= cnt) return o;
    float3 hs = hash3(uint(G.w) * 7919u + n * 104729u + 3u);
    float dir = hs.x < 0.5 ? -1.0 : 1.0;
    float2 v = float2(dir * (15 + 70 * hs.y), -(150 + 230 * hs.z) * (0.6 + 0.4 * G.z)) * S * (u.h / S / 130.0);
    float kd = 2.2, e = (1 - exp(-kd * age)) / kd;
    float2 p = float2(G.x * u.w + dir * 3 * S, u.h * 0.8) + v * e + float2(sin(age * 9 + hs.x * 20) * 3 * S, 260 * S * age * age * 0.5 * (u.h / S / 130.0));
    float fade = smoothstep(0.0, 0.04, age) * smoothstep(life, life * 0.55, age) * st[0].w;
    float size = (0.6 + 0.5 * hs.y) * S;
    float2 q = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0) * (size + 1);
    o.position = float4((p + q) / float2(u.w, u.h) * float2(2, -2) + float2(-1, 1), 0, 1);
    o.q = q; o.px = size;
    o.col = (u.dark > 0.5 ? float3(1.25, 1.0, 0.62) : float3(0.30, 0.22, 0.10)) * fade;
    return o;
}
fragment float4 seedF(SV in [[stage_in]], constant U& u [[buffer(0)]]) {
    float a = saturate(in.px - length(in.q) + 0.5);
    float f = u.dark > 0.5 ? min(1.0, dot(in.col, float3(0.33))) : dot(in.col, float3(1.5));
    return float4(in.col * a, a * saturate(f));
}

// ---------------------------------------------------------------- the gale at a drop: petals and fluff torn off and blown along the strip
struct PV { float4 position [[position]]; float2 q; float3 col [[flat]]; float2 ax [[flat]]; float rot [[flat]]; float al [[flat]]; };
vertex PV petalV(uint vid [[vertex_id]], uint iid [[instance_id]], constant U& u [[buffer(0)]], const device float4* st [[buffer(8)]],
                 texture2d<float> track [[texture(0)]], texture2d<float> chroma [[texture(3)]]) {
    PV o; o.position = float4(2, 2, 0, 1); o.q = 0; o.col = 0; o.ax = 1; o.rot = 0; o.al = 0;
    float4 G = st[14]; if (G.z <= 0) return o;
    float S = unitS(u), H = u.h / S / 130.0;
    if (float(iid) >= 640.0 * G.z * min(u.p7 * 2, 1.5) * clamp(u.w / 4000.0, 0.3, 1.0)) return o;
    float3 hs = hash3(uint(G.w) * 2654435761u + iid * 7919u + 1u), h2 = hash3(iid * 104729u + 77u);
    float x0 = hs.x, d = x0 - G.x, dir = d >= 0 ? 1.0 : -1.0;
    float life = 1.1 + 0.9 * hs.z, age = u.t - G.y - abs(d) / 1.2 - hs.y * 0.35;       // torn off as the front arrives
    if (age < 0 || age > life) return o;
    float4 r5 = trow(track, x0, 5), r4 = trow(track, x0, 4);
    float top = u.h * (1 - 0.8 * saturate(r5.x / st[1].y) * (0.45 + 0.55 * h2.x));     // starts in the grass at its own place
    float kd = 1.5, e = (1 - exp(-kd * age)) / kd;
    float2 v = float2(dir * (520 + 900 * h2.y), -(40 + 150 * h2.z) * H) * S;
    float2 p = float2(x0 * u.w, top) + v * e;
    p.y += (sin(age * (5 + 6 * h2.x) + hs.x * 40) * 7 * H + 55 * H * age * age) * S;   // tumbling, then sinking
    float played = step(x0, edgeAt(u, u.sinceSeek));
    float3 col;
    if (played > 0.5 && r4.z > 0.35 && h2.x < 0.75) col = petal(noteAt(chroma, x0, h2.z < 0.25)) * (u.dark > 0.5 ? 0.85 : 0.8);
    else col = u.dark > 0.5 ? mix(float3(0.26, 0.33, 0.42), float3(0.95, 0.82, 0.55), played) * 0.8 : mix(float3(0.45, 0.47, 0.5), float3(0.42, 0.33, 0.15), played);
    float size = (1.3 + 1.5 * h2.y) * S;
    float flip = abs(cos(age * (9 + 14 * h2.z) + hs.y * 30));                          // a petal turning shows its edge
    o.ax = float2(size, size * (0.22 + 0.55 * flip)); o.rot = age * (4 + 9 * h2.x) * dir + hs.z * 6.28;
    o.al = smoothstep(0.0, 0.05, age) * smoothstep(life, life * 0.5, age) * st[0].w;
    o.col = col * (0.75 + 0.5 * flip);
    float2 q = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0) * (size + 1);
    o.position = float4((p + q) / float2(u.w, u.h) * float2(2, -2) + float2(-1, 1), 0, 1);
    o.q = q;
    return o;
}
fragment float4 petalF(PV in [[stage_in]]) {
    float cs = cos(in.rot), sn = sin(in.rot);
    float2 q = float2(cs * in.q.x + sn * in.q.y, -sn * in.q.x + cs * in.q.y) / in.ax;
    float a = saturate((1 - length(q)) * min(in.ax.x, in.ax.y) + 0.5) * in.al;
    return float4(in.col * a, a);
}

// ---------------------------------------------------------------- compose
fragment float4 compose(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float4* st [[buffer(8)]],
                        texture2d<float> grass [[texture(8)]]) {
    float2 px = in.position.xy; float S = unitS(u);
    float4 g = grass.sample(smp, in.uv);
    float4 soft = grass.sample(smpMip, in.uv, level(4.5));
    float3 bg = bgCol(u);
    float d = abs(px.x - u.pos * u.w);
    float3 c;
    if (u.dark > 0.5) {
        bg += float3(0.010, 0.017, 0.022) * pow(in.uv.y, 1.6);                 // horizon haze
        bg += soft.rgb * 0.30;                                                // light held by the mist over the grass
        bg += float3(1.0, 0.6, 0.25) * 0.05 * exp(-d / (30 * S)) * (0.3 + 0.7 * in.uv.y);
        c = bg * (1 - g.a) + g.rgb;
        c = min(c, 0.55) + 0.45 * (1 - exp(-max(c - 0.55, 0.0) / 0.45));      // shoulder only: the theme background stays itself
        float line = saturate(0.75 * u.scale + 0.5 - d);
        float3 lc = float3(1.0, 0.93, 0.78) * mix(0.55, 1.4, pow(in.uv.y, 1.5));
        c = mix(c, lc, line);
        c += float3(1.0, 0.75, 0.45) * 0.22 * exp(-d / (2.5 * S)) * (0.3 + 0.7 * in.uv.y) * (1 - line);
    } else {
        bg *= 1 - 0.035 * pow(in.uv.y, 2.0);
        bg -= float3(0.02, 0.018, 0.012) * soft.a;                             // a wash of shadow under the strokes
        c = bg * (1 - g.a) + g.rgb;
        float line = saturate(0.75 * u.scale + 0.5 - d);
        c = mix(c, hotCol(u), line * 0.92);
    }
    {   // the ground: a thin band of soil, so no background shows between sparse roots
        float soil = smoothstep(u.h - 2.5 * u.scale, u.h - 0.5 * u.scale, px.y) * (1 - saturate(0.75 * u.scale + 0.5 - d));
        c = mix(c, u.dark > 0.5 ? float3(0.006, 0.014, 0.008) : float3(0.05, 0.09, 0.055), soil * 0.9);
    }
    if (u.hover > 0.01) { float m = saturate(0.5 * u.scale + 0.5 - abs(px.x - u.mouseX)); c = mix(c, u.dark > 0.5 ? float3(0.5, 0.55, 0.6) : float3(0.3), m * 0.5 * u.hover); }
    c += (hash1(px + 0.37) - 0.5) / 255.0;
    return float4(max(c, 0.0), 1);
}
