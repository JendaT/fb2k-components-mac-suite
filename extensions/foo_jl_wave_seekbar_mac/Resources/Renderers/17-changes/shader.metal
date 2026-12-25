// 17 Ringing the Changes. Twelve pitch classes as twelve silk strands that may only swap with a neighbour.
// Buffer `rope` (float4): NC columns x CS entries (12 strands: centre y, half width, depth, twist phase; 2 column infos),
// then a header, the twelve bead levels and the travelling-wave table.
#define NC 1024
#define NS 12
#define CS 14
#define HDR (NC * CS)
#define BEAD (HDR + 1)
#define WAVE (HDR + 4)
#define NWAVE 256
#define KICK (WAVE + NWAVE / 4)
#define NKICK 128           // kick table: amplitude and pitch class per entry, two entries per float4
#define QUIET 28            // bake columns without a swap before a plain-hunt change is rung
#define HOLD 16             // columns a rung change stands before the sort may undo it
#define WAVESPAN 1.6        // seconds of onsets kept in the wave table
#define XLEN 9              // columns one crossing takes
#define ROPEH 1.0           // rope width (already normalised to the track's p95 loudness in the bake)
#define PLYRATIO 2.3        // ply pitch / strand width

static float onsetAt(const device float4* ff, float f, float n) {   // cubic B-spline through the 60 Hz onset envelope
    f = clamp(f, 1.0, n - 3.0);
    float i = floor(f), t = f - i; int k = int(i);
    float t2 = t * t, t3 = t2 * t;
    float w0 = (1 - 3 * t + 3 * t2 - t3) / 6, w1 = (4 - 6 * t2 + 3 * t3) / 6, w2 = (1 + 3 * t + 3 * t2 - 3 * t3) / 6, w3 = t3 / 6;
    return w0 * ff[k - 1].w + w1 * ff[k].w + w2 * ff[k + 1].w + w3 * ff[k + 2].w;
}

static float bakeSig(constant U& u, texture2d<float> track) {
    return 1 + u.dur * 1.37 + u.fineCount * 0.001 + track.read(uint2(1000, 5)).w * 91 + track.read(uint2(3000, 2)).x * 57 + u.p0 * 13.1 + u.p1 * 7.7;
}
// Once per track, one thread per bake column: chroma averaged to the column, squared, Gaussian over time. Kept in .w for prep.
kernel void smooth(constant U& u [[buffer(0)]], device float4* rope [[buffer(8)]],
                   texture2d<float> track [[texture(0)]], texture2d<float> chroma [[texture(3)]], uint2 gid [[thread_position_in_grid]]) {
    if (rope[HDR].x == bakeSig(u, track)) return;
    int j = int(gid.x); if (j >= NC) return;
    float sigma = max(u.p0 / max(u.dur, 1.0) * float(NC), 0.5);
    int rad = min(int(ceil(sigma * 2.6)), 80);
    float a[NS]; for (int i = 0; i < NS; ++i) a[i] = 0;
    float ws = 0;
    for (int k = -rad; k <= rad; ++k) {
        float g = exp(-0.5 * float(k * k) / (sigma * sigma)); ws += g;
        int c = clamp(j + k, 0, NC - 1) * 4;
        for (int i = 0; i < NS; ++i) {
            float v = chroma.read(uint2(c, i)).r + chroma.read(uint2(c + 1, i)).r + chroma.read(uint2(c + 2, i)).r + chroma.read(uint2(c + 3, i)).r;
            a[i] += g * v * v / 16.0;
        }
    }
    for (int i = 0; i < NS; ++i) { float4 o = rope[j * CS + i]; o.w = a[i] / ws; rope[j * CS + i] = o; }
}

kernel void prep(constant U& u [[buffer(0)]], const device float* liveSpec [[buffer(1)]],
                 const device float4* segs [[buffer(5)]], device float4* rope [[buffer(8)]],
                 texture2d<float> track [[texture(0)]]) {
    // ---------------- every frame: play ease, beads
    float4 hd = rope[HDR];
    float pe = hd.z + (u.playing - hd.z) * (1 - exp(-u.dt / 0.3));
    float acc[NS], cnt[NS];
    for (int i = 0; i < NS; ++i) { acc[i] = 0; cnt[i] = 0; }
    for (int b = 62; b < 350; ++b) {
        float st = 12 * (-3.874469 + float(b) * (9.058893 / 511.0)), r = floor(st + 0.5);   // the band's note, from log2(30/440) and log2(533.333)
        float wgt = saturate(1 - 2.4 * abs(st - r)); int pc = int(r) % 12; pc = pc < 0 ? pc + 12 : pc;
        float v = liveSpec[b]; acc[pc] += v * v * wgt; cnt[pc] += wgt;
    }
    float mean = 0, mx = 0;
    for (int i = 0; i < NS; ++i) { acc[i] = sqrt(acc[i] / max(cnt[i], 1e-3)); mean += acc[i] / 12.0; mx = max(mx, acc[i]); }
    for (int i = 0; i < NS; ++i) {
        float v = pow(saturate((acc[i] - mean) / (mx - mean + 1e-3)), 1.6) * saturate(mx * 5) * pe;
        int q = BEAD + i / 4; float4 o = rope[q]; o[i % 4] = v; rope[q] = o;
    }
    // ---------------- once per track: the rope
    float sig = bakeSig(u, track);
    rope[HDR] = float4(hd.x, hd.y, pe, 0);
    if (hd.x == sig) return;

    float e[NS], w[NS], zbv[NS], lead[NS]; int perm[NS], sst[NS], sln[NS], hold[NS];
    for (int i = 0; i < NS; ++i) { lead[i] = 0; sst[i] = -1000; sln[i] = XLEN; hold[i] = -1000; perm[i] = i; }
    // rope height: the track's 95th percentile loudness fills 88% of the strip
    float hn = 1;
    { int hist[64]; for (int i = 0; i < 64; ++i) hist[i] = 0;
      for (int j = 0; j < NC; ++j) { float v = 0.08 + 0.92 * pow(saturate(trackRow(track, (float(j) + 0.5) / float(NC), 5).x), 0.8); hist[min(int(v * 64.0), 63)]++; }
      int c = 0, b = 63; for (; b > 0; --b) { c += hist[b]; if (c >= NC / 20) break; }
      hn = 0.88 / clamp((float(b) + 0.5) / 64.0, 0.25, 1.0); }
    float turn = 0, prevHue = 0, onEma = 0; int lastTrig = 0, par = 0;
    int seg = 0, nseg = int(u.segCount);
    for (int j = 0; j < NC; ++j) {
        float x = (float(j) + 0.5) / float(NC);
        // harmony, Gaussian over time
        float sum = 0, mn = 1e9, big = 0; int top = 0;
        for (int i = 0; i < NS; ++i) {
            float a = rope[j * CS + i].w; e[i] = a; sum += a; zbv[i] = 0;
        }
        for (int i = 0; i < NS; ++i) { e[i] /= max(sum, 1e-6); mn = min(mn, e[i]); if (e[i] > big) { big = e[i]; top = i; } }
        float flat = 0, tonal = 0, pk = 0, rm = 0, ld = 0, on = 0;
        for (int k = -2; k <= 2; ++k) { float xx = x + float(k) / 4096.0;
            flat += trackRow(track, xx, 3).z; tonal += trackRow(track, xx, 4).z;
            float4 l = trackRow(track, xx, 0), r = trackRow(track, xx, 1);
            pk += max(max(l.y, -l.x), max(r.y, -r.x)); rm += max(l.z, r.z); ld += trackRow(track, xx, 2).w; on += trackRow(track, xx, 3).x; }
        flat /= 5; tonal /= 5; pk /= 5; rm /= 5; ld /= 5; on /= 5;
        float l1 = 0; for (int k = -3; k <= 3; ++k) l1 += trackRow(track, x + float(k) * 0.0007, 5).x * (1 - abs(float(k)) / 4.0) / 4.0;
        float Wr = (0.08 + 0.92 * pow(saturate(l1), 0.8)) * hn;
        if (Wr > 0.86) Wr = 0.86 + 0.10 * (1 - exp(-(Wr - 0.86) / 0.10));
        while (seg < nseg - 1 && segs[seg].y <= x) ++seg;
        float4 sg = segs[seg]; float ts = saturate((x - sg.x) / max(sg.y - sg.x, 1e-5));
        float bd = -9;
        if (seg > 0) bd = sg.x;
        if (seg < nseg - 1 && abs(sg.y - x) < abs(bd - x)) bd = sg.y;
        lead[top] += l1 + 0.05;
        // widths: floor removed, sharpened, with a minimum thread
        float ws = 0;
        for (int i = 0; i < NS; ++i) { w[i] = pow(max(e[i] - 0.75 * mn, 0.0), 0.95) + 1e-5; ws += w[i]; }
        float ws2 = 0;
        for (int i = 0; i < NS; ++i) { float v = w[i] / ws; w[i] = max(v / (1 + 3.0 * v), 0.012); ws2 += w[i]; }
        for (int i = 0; i < NS; ++i) w[i] /= ws2;
        // order
        if (j == 0) {
            int ord[NS]; for (int i = 0; i < NS; ++i) ord[i] = i;
            for (int a = 0; a < NS; ++a) for (int b = a + 1; b < NS; ++b) if (e[ord[b]] > e[ord[a]]) { int t = ord[a]; ord[a] = ord[b]; ord[b] = t; }
            for (int r = 0; r < NS; ++r) { int slot = (r & 1) ? 6 + r / 2 : 5 - r / 2; perm[slot] = ord[r]; }
        } else {
            // static harmony: after QUIET columns without a swap, ring one plain-hunt change (every other pair
            // changes places) on the next strong onset or section border. It stands for HOLD columns, then the sort may undo it.
            bool border = abs(bd - x) < 0.6 / float(NC);
            if (j - lastTrig >= QUIET && Wr > 0.22 && (border || on > onEma * 1.1 || j - lastTrig >= QUIET * 3 / 2)) {
                lastTrig = j; par ^= 1;
                for (int k = par; k < NS - 1; k += 2) {
                    bool busy = false;
                    for (int q = max(k - 1, 0); q <= min(k + 1, NS - 2); ++q) if (j - sst[q] < sln[q] + QUIET) busy = true;
                    int a = perm[k], b = perm[k + 1];
                    if (busy || max(w[a], w[b]) * Wr < 0.03) continue;
                    perm[k] = b; perm[k + 1] = a; sst[k] = j; sln[k] = int(clamp(130.0 * max(w[a], w[b]) * Wr, 8.0, 30.0)); hold[k] = j + sln[k] + HOLD;
                }
            }
            onEma += (on - onEma) * 0.06;
            for (int k = 0; k < NS - 1; ++k) {
                if (((k + j) & 1) != 0 || k == 5 || j < hold[k]) continue;
                if (j - sst[k] < sln[k] + 2 || (k > 0 && j - sst[k - 1] < sln[k - 1] + 2) || (k < NS - 2 && j - sst[k + 1] < sln[k + 1] + 2)) continue;
                int a = perm[k], b = perm[k + 1];
                bool sw = k < 5 ? e[a] > e[b] * (1 + u.p1) + 0.002 : e[b] > e[a] * (1 + u.p1) + 0.002;
                if (sw) { perm[k] = b; perm[k + 1] = a; sst[k] = j; sln[k] = int(clamp(130.0 * max(w[a], w[b]) * Wr, 7.0, 30.0)); }
            }
        }
        // layout
        float a0 = 0;
        for (int k = 0; k < NS; ++k) {
            int s = perm[k]; float yc = a0 + 0.5 * w[s], zb = 0;
            if (k < NS - 1 && j - sst[k] < sln[k]) { float t = float(j - sst[k]) / float(sln[k]), sm = t * t * (3 - 2 * t); int o = perm[k + 1];
                yc = mix(a0 + w[o] + 0.5 * w[s], a0 + 0.5 * w[s], sm); zb = (k < 5 ? -1.0 : 1.0) * sin(3.14159 * t); }
            if (k > 0 && j - sst[k - 1] < sln[k - 1]) { float t = float(j - sst[k - 1]) / float(sln[k - 1]), sm = t * t * (3 - 2 * t); int o = perm[k - 1];
                float ap = a0 - w[o]; yc = mix(ap + 0.5 * w[s], ap + w[o] + 0.5 * w[s], sm); zb = (k - 1 < 5 ? 1.0 : -1.0) * sin(3.14159 * t); }
            a0 += w[s];
            rope[j * CS + s] = float4(yc - 0.5, 0.5 * w[s], w[s] + 0.25 * zb, zb);
        }
        float fray = smoothstep(0.35, 0.8, flat) * (1 - tonal);
        float4 kh = trackRow(track, x, 4); float hue = atan2(kh.y, kh.x);
        if (j > 0) { float d = hue - prevHue; d -= 6.28318 * floor(d / 6.28318 + 0.5); turn += d * kh.z; }
        prevHue = hue;
        rope[j * CS + 12] = float4(Wr, fray, max(pk - rm, 0.0), 4 * ts * (1 - ts) * saturate((sg.y - sg.x) * 12));
        rope[j * CS + 13] = float4(bd, turn, tonal, flat);
    }
    int tonic = 0; for (int i = 1; i < NS; ++i) if (lead[i] > lead[tonic]) tonic = i;
    rope[HDR] = float4(sig, float(tonic), pe, 0);
}

// The wave and the kick table, every frame: one thread per entry, four and two moments each
kernel void tables(constant U& u [[buffer(0)]], const device float4* fineFeat [[buffer(4)]], device float4* rope [[buffer(8)]],
                   texture2d<float> chroma [[texture(3)]], uint i [[thread_position_in_grid]]) {
    float pe = rope[HDR].z;
    {
        float4 o; int k = int(i) * 4;
        for (int c = 0; c < 4; ++c) {
            float tau = float(k + c) / float(NWAVE - 1) * WAVESPAN, f = (u.t - tau) * u.fineRate;
            o[c] = (onsetAt(fineFeat, f, u.fineCount) - onsetAt(fineFeat, f - 0.075 * u.fineRate, u.fineCount)) * pe;
        }
        rope[WAVE + k / 4] = o;
    }
    // kicks: amplitude, and the pitch class that stands out over its usual share at that moment
    {
        float4 o; int k = int(i) * 2;
        for (int c = 0; c < 2; ++c) {
            float tau = float(k + c) / float(NKICK - 1) * WAVESPAN, tt = u.t - tau, f = tt * u.fineRate;
            float on = onsetAt(fineFeat, f, u.fineCount), bs = fineFeat[int(clamp(f, 0.0, u.fineCount - 1))].x;
            float x = saturate(tt / max(u.dur, 1.0)); int cxi = min(int(x * 4096.0), 4095), jb = min(int(x * float(NC)), NC - 1);
            float v[NS], sum = 1e-6; for (int n = 0; n < NS; ++n) { float q = chroma.read(uint2(cxi, n)).r; v[n] = q * q; sum += v[n]; }
            int best = 0; float bsc = -9;
            for (int n = 0; n < NS; ++n) { float sc = v[n] / sum - 1.2 * rope[jb * CS + n].y; if (sc > bsc) { bsc = sc; best = n; } }
            o[c * 2] = (tt > 0 ? (1 - exp(-3.2 * max(on - 0.05, 0.0))) * smoothstep(0.12, 0.45, bs) : 0.0) * pe; o[c * 2 + 1] = float(best);
        }
        rope[KICK + k / 2] = o;
    }
}

// ------------------------------------------------------------------------------------------------ image
static float3 dye(int i, float sat) {
    const float3 t[12] = { float3(0.66, 0.20, 0.20), float3(0.84, 0.42, 0.33), float3(0.88, 0.62, 0.17), float3(0.83, 0.77, 0.32),
                           float3(0.48, 0.67, 0.28), float3(0.22, 0.60, 0.46), float3(0.17, 0.54, 0.59), float3(0.23, 0.42, 0.67),
                           float3(0.23, 0.28, 0.60), float3(0.42, 0.29, 0.64), float3(0.61, 0.35, 0.62), float3(0.79, 0.34, 0.51) };
    float3 c = pow(t[(i * 7) % 12], float3(2.2));
    float l = dot(c, float3(0.2126, 0.7152, 0.0722));
    return max(mix(float3(l), c, sat / 0.7), 0.0);
}
struct Hit { float z, cov, s, sl, hw, ph, zb, kick; int id; };

static float ropeWave(const device float4* rope, float tau) {
    float f = saturate(tau / WAVESPAN) * float(NWAVE - 1); int k = min(int(f), NWAVE - 2); float t = f - float(k);
    return mix(rope[WAVE + k / 4][k % 4], rope[WAVE + (k + 1) / 4][(k + 1) % 4], t);
}

// What a pixel column shares: the ring, the rope's half height, the bed of the strands, the kicks
struct Column { float cx, sl, dxr, tight, colpx, fc, fr, bdpx, small, Hpx, dxc, tau, wv, kampA, kampB, fan, spread, gap; int j0, kpcA, kpcB; float4 iA, iB; };
static Column columnAt(constant U& u, const device float4* rope, float x) {
    Column c; float S = u.scale, mid = 0.5 * u.h; c.cx = u.pos * u.w;
    // the ring slides after a seek; what it has passed is tight
    c.sl = saturate(u.sinceSeek / 0.35); float sle = 1 - pow(1 - c.sl, 3.0);
    c.dxr = x - mix(u.seekFrom * u.w, c.cx, sle);
    c.tight = 1 - smoothstep(0.0, 46 * S, c.dxr);
    c.colpx = u.w / float(NC);
    c.fc = clamp(x / c.colpx - 0.5, 0.0, float(NC) - 1.001); int j0 = int(c.fc); c.j0 = j0; c.fr = c.fc - float(j0);
    c.iA = mix(rope[j0 * CS + 12], rope[(j0 + 1) * CS + 12], c.fr); c.iB = mix(rope[j0 * CS + 13], rope[(j0 + 1) * CS + 13], c.fr);
    c.bdpx = rope[min(int(c.fc + 0.5), NC - 1) * CS + 13].x * u.w - x;
    float pinch = 1 - 0.10 * exp(-c.bdpx * c.bdpx / (60 * S * S));
    c.small = saturate((u.h / S - 60) / 60);                       // 0 at 60 pt, 1 at 120 pt
    float Hpx = 0.5 * c.iA.x * ROPEH * u.p2 * u.h * pinch;
    c.Hpx = clamp(Hpx, 1.5 * S, mid - 1.5 * S);
    c.dxc = (x - c.cx) / u.w; c.tau = abs(c.dxc) / mix(1.0, 0.7, step(0.0, c.dxc));
    c.wv = ropeWave(rope, c.tau) * smoothstep(0.0, 24 * S, abs(x - c.cx)) * exp(-1.6 * abs(c.dxc)) * (c.tau < WAVESPAN ? 1.0 : 0.0);
    // a kick travels along the strand of the pitch class that stood out when it hit
    c.kampA = c.kampB = 0; c.kpcA = c.kpcB = -1;
    if (c.tau < WAVESPAN) {
        float f = c.tau / WAVESPAN * float(NKICK - 1); int k = min(int(f), NKICK - 2); float t = f - float(k);
        float2 ka = k % 2 == 0 ? rope[KICK + k / 2].xy : rope[KICK + k / 2].zw, kb = (k + 1) % 2 == 0 ? rope[KICK + (k + 1) / 2].xy : rope[KICK + (k + 1) / 2].zw;
        float kg = smoothstep(6 * S, 30 * S, abs(x - c.cx)) * exp(-2.2 * abs(c.dxc)) * min(u.p5 * 0.25, 1.5);
        c.kampA = ka.x * (1 - t) * kg; c.kampB = kb.x * t * kg;
        c.kpcA = int(ka.y + 0.5); c.kpcB = int(kb.y + 0.5);
    }
    // just ahead of the ring the strands fan apart and weave on the beat: the ring is where the braid is made
    float fanx = max(c.dxr, 0.0) / (15 * S); c.fan = fanx * exp(1 - fanx);
    c.spread = 1 + c.fan * clamp(min((mid - 3 * S) / c.Hpx - 1, 9 * S / c.Hpx), 0.0, 0.45);
    c.gap = u.p6 * (1 - c.tight) * (1.7 + 2.5 * abs(c.wv)) * S * mix(0.5, 1.0, c.small) * mix(0.55, 1.0, u.dark);
    return c;
}
inline float kickOf(Column c, int i) { return (i == c.kpcA ? c.kampA : 0.0) + (i == c.kpcB ? c.kampB : 0.0); }
// The twelve strands of every pixel column, once a frame: centre y, half width, depth, cosine of the slope. Without the weave ahead of the
// ring: strands of one width lie equally deep there, and the last bit of its cosine says which one is in front, so the picture adds it itself.
kernel void strands(constant U& u [[buffer(0)]], const device float4* rope [[buffer(8)]], texture2d<float, access::write> lay [[texture(8)]],
                    uint2 gid [[thread_position_in_grid]]) {
    if (gid.y >= NS) return;
    float S = u.scale, x = float(gid.x) + 0.5; int i = int(gid.y); Column c = columnAt(u, rope, x);
    float4 d0 = rope[c.j0 * CS + i], d1 = rope[(c.j0 + 1) * CS + i], d = mix(d0, d1, c.fr);
    float wob = (1 - c.tight) * 1.3 * S * c.small * sin(x / (53.0 * S) + float(i) * 2.4 + 0.6 * sin(x / (131.0 * S) + float(i)));
    float hw0 = d.y * 2 * c.Hpx, kk = kickOf(c, i);
    float yc = d.x * 2 * c.Hpx * c.spread + wob;
    float hw = max(hw0 * (1 - 0.42 * c.fan) * (1 + 0.14 * max(d.w, 0.0)) - c.gap * 0.5, min(hw0, 0.55 * S));
    yc += d.x / (abs(d.x) + 0.06) * kk * 5.5 * S * mix(0.6, 1.0, c.small); hw *= 1 + 0.35 * kk;
    float slope = (d1.x - d0.x) * 2 * c.Hpx / c.colpx;
    lay.write(float4(yc, hw, d.z, 1 / sqrt(1 + slope * slope)), gid);
}

fragment float4 image(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float4* rope [[buffer(8)]], texture2d<float> lay [[texture(8)]]) {
    float S = u.scale; float2 px = in.position.xy;
    float4 hd = rope[HDR]; int tonic = int(hd.y); float pe = hd.z;
    Column c0 = columnAt(u, rope, px.x);
    float cx = c0.cx, mid = 0.5 * u.h, sl = c0.sl, dxr = c0.dxr, tight = c0.tight, colpx = c0.colpx, fr = c0.fr, bdpx = c0.bdpx, small = c0.small, Hpx = c0.Hpx;
    float wv = c0.wv, fan = c0.fan, spread = c0.spread, kamp = c0.kampA + c0.kampB, wph = u.beat * 3.14159; int j0 = c0.j0; float4 iA = c0.iA, iB = c0.iB;
    // ---- the rope is a string: travelling plucks, sag, sway, twang
    float amp = u.p5 * S * mix(0.4, 1.0, step(0.0, c0.dxc)) * mix(0.55, 1.0, small);
    float room = max(mid - Hpx - 5 * S, 0.0);
    float dy = -wv * amp * 1.7;
    float sag = iA.w * (1 - tight) * min(0.075 * u.h, room * 0.8);
    dy += sag + iA.w * (1 - tight) * sin(u.time * 1.7 + px.x / u.w * 5) * (0.4 + 2.2 * u.bass) * S * pe * 0.8;
    if (u.sinceSeek < 0.9) {
        float a = min(u.seekFrom, u.pos) * u.w, b = max(u.seekFrom, u.pos) * u.w, xi = saturate((px.x - a) / max(b - a, 1.0)), tq = u.sinceSeek;
        float tw = 0;
        for (int n = 1; n <= 3; ++n) tw += sin(3.14159 * float(n) * xi) * cos(6.28318 * 4.2 * float(n) * tq) * exp(-tq * (3.5 + 1.5 * float(n))) / float(n);
        dy += tw * min(10 * S, room + 3 * S) * mix(0.5, 1.0, small);
    }
    dy = clamp(dy, -room - 2 * S, room + 2 * S);
    float yr = px.y - mid - dy, qg = yr / Hpx;
    float fray = saturate(iA.y * u.p3);

    float3 bg = bgCol(u), col = bg;
    float lum = dot(bg, float3(0.2126, 0.7152, 0.0722));
    // drop shadow (paper) / soft occlusion (dark)
    { float so = 3.5 * S, sy = abs(yr - so) - Hpx, sh = (1 - smoothstep(-2 * S, 6 * S, sy)) * mix(0.55, 0.85, tight);
      col *= 1 - sh * mix(0.30, 0.55, u.dark); }

    // ---- strands
    float3 L = normalize(float3(-0.35, -0.62, 0.70)), V = float3(0, 0, 1), Hv = normalize(L + V);
    float rcov = 0;
    if (abs(yr) < Hpx * spread + (3 + 7 * fan + 6 * kamp) * S) {
        Hit h1, h2; h1.z = -1e9; h1.cov = 0; h2.z = -1e9; h2.cov = 0;
        float sdv[NS], zv[NS];
        for (int i = 0; i < NS; ++i) {
            float4 d = lay.read(uint2(uint(px.x), i));
            float hw0 = mix(rope[j0 * CS + i].y, rope[(j0 + 1) * CS + i].y, fr) * 2 * Hpx, wang = wph + float(i) * 3.14159 - dxr / (11 * S);
            d.x += fan * (1.2 * S + 0.45 * hw0) * sin(wang) * mix(0.6, 1.0, small); d.z += 0.3 * fan * cos(wang) + kickOf(c0, i);
            float hw = d.y;
            float dist = (yr - d.x) * d.w, sd = abs(dist) - hw;
            sdv[i] = sd; zv[i] = d.z;
            float cov = saturate(0.5 - sd) * saturate(hw * 2 + 0.15);
            if (cov <= 0) continue;
            Hit h; h.z = d.z; h.cov = cov; h.s = clamp(dist / max(hw, 0.5), -1.0, 1.0); h.sl = 0; h.zb = 0; h.kick = 0; h.hw = hw; h.ph = hash1(uint(i) * 77u + 5u); h.id = i;
            if (h.z > h1.z) { h2 = h1; h1 = h; } else if (h.z > h2.z) h2 = h;
        }
        float hb = 0.45 * sin(iB.y * 1.0 + 0.6);          // the rope's own highlight band turns with the key
        float3 racc = float3(0); float ra = 0;
        for (int pass = 0; pass < 2; ++pass) {
            Hit h = pass == 0 ? h1 : h2;
            if (h.cov <= 0 || ra > 0.995) continue;
            { float4 d0 = rope[j0 * CS + h.id], d1 = rope[(j0 + 1) * CS + h.id]; h.sl = (d1.x - d0.x) * 2 * Hpx / colpx; h.zb = mix(d0.w, d1.w, fr); h.kick = kickOf(c0, h.id); }
            float3 base = dye(h.id, u.p7);
            float r = max(h.hw, 0.5), s = h.s, nz = sqrt(max(1 - s * s, 0.0)), phi = asin(s);
            float cs = 1 / sqrt(1 + h.sl * h.sl);
            float3 t = float3(cs, h.sl * cs, 0), p = float3(-h.sl * cs, cs, 0);
            float3 across = p * nz - float3(0, 0, 1) * s, N = p * s + float3(0, 0, 1) * nz;
            // two plies twisted: diagonal stripes on the cylinder
            float pitch = 9.0 * S * mix(0.7, 1.0, small), qv = (px.x + r * phi * 1.3) / pitch + h.ph;
            float tamp = (1 - 0.85 * fray) * smoothstep(1.2 * S, 3.5 * S, r) * mix(0.6, 1.0, tight);
            float2 g = normalize(float2(1.0, 1.3));
            float sn = sin(3.14159 * qv), hgt = abs(sn), dh = cos(3.14159 * qv) * (sn < 0 ? -1.0 : 1.0);
            float3 gd = g.x * t + g.y * across;
            N = normalize(N - gd * (0.75 * tamp * dh));
            float3 Tf = normalize(mix(t, g.y * t - g.x * across, tamp));
            // fine fibres along the plies
            float fcoord = qv * pitch / 1.64;
            float fib = noise(float2(fcoord / (1.1 * S) + float(h.id) * 31.0, px.x / (26.0 * S)));
            float fib2 = noise(float2(fcoord / (2.6 * S) + float(h.id) * 17.0, px.x / (70.0 * S) + 9.0));
            // light
            float ndl = dot(N, L), dif = pow(saturate(ndl * 0.55 + 0.45), 1.4);
            float groove = mix(1.0, 0.45 + 0.55 * pow(hgt, 0.5), tamp);
            float edge = 0.35 + 0.65 * pow(nz, 0.7);
            float bodyr = sqrt(saturate(1 - 0.8 * qg * qg));
            float th = dot(Tf, Hv), kk = sqrt(max(1 - th * th, 0.0));
            float gl = u.p4 * mix(0.10, 1.0, tight) * (1 - 0.7 * fray);
            float band = exp(-(qg - hb) * (qg - hb) / 0.10);
            float spec = (pow(kk, 90.0) * 0.9 + pow(kk, 14.0) * 0.16) * saturate(ndl * 2 + 0.6) * (0.35 + 0.9 * fib) * (0.45 + 1.1 * band);
            float sheen = pow(1 - nz, 2.0) * 0.18;
            float3 tow = float3(0.80, 0.74, 0.62);
            base = mix(base, tow * (0.5 + 0.5 * dot(base, float3(0.33))), 0.75 * fray);
            base *= 0.86 + 0.28 * fib2;
            float3 c = base * (0.10 + 1.15 * dif * groove * edge) * (0.45 + 0.55 * bodyr);
            c += (mix(float3(1.0, 0.96, 0.9), base * 2.2, 0.35) * spec + base * sheen) * gl * 1.5;
            // contact shadow from any strand in front
            float cs_ = 0;
            for (int k = 0; k < NS; ++k) if (k != h.id && zv[k] > h.z) cs_ = max(cs_, exp(-max(sdv[k], 0.0) / (3.8 * S)) * saturate((zv[k] - h.z) * 30 + 0.25));
            c *= 1 - 0.74 * cs_;
            // over and under: the strand passing in front is lifted into the light, the one behind sinks
            c *= 1 + 0.30 * max(h.zb, 0.0) - 0.45 * max(-h.zb, 0.0);
            c = mix(c, 0.72 + 0.28 * (1 - exp(-(c - 0.72) / 0.28)), step(0.72, c));      // soft shoulder
            // gold thread plied into the tonic
            if (h.id == tonic) {
                float ga = 6.28318 * px.x / (pitch * 3.5), gy = s * r - 0.62 * r * sin(ga);
                float gline = saturate(0.9 * S - abs(gy) + 0.5) * smoothstep(-0.35, 0.1, cos(ga)) * saturate(r / (2.0 * S) - 0.4);
                float glint = 0.6 + 1.5 * pow(saturate(cos(ga - 0.5)), 8.0) * mix(0.25, 1.0, tight);
                c = mix(c * (1 - 0.5 * saturate(0.9 * S - abs(gy - 1.2 * S) + 1.0) * smoothstep(-0.35, 0.1, cos(ga))), float3(1.0, 0.74, 0.26) * glint * (0.5 + 0.8 * dif), gline * 0.95);
            }
            // played / unplayed
            float l = dot(c, float3(0.2126, 0.7152, 0.0722));
            float3 un = mix(float3(l), c, mix(0.62, 0.50, u.dark)) * mix(0.80, 0.50, u.dark);
            un = mix(un, bg, mix(0.06, 0.10, u.dark));
            c = mix(un, c, tight);
            c += (base * 1.3 + float3(0.3, 0.28, 0.24)) * h.kick * (0.6 + 0.8 * fib) * (0.35 + 0.65 * pow(nz, 3.0)) * mix(0.5, 1.0, u.dark);   // the pluck's HDR glint
            // fray: fibres come loose at the strand's edges
            float a = h.cov;
            float fn = noise(float2(px.x / (9.0 * S) + float(h.id) * 5.0, (yr + 400.0) / (0.9 * S)));
            a *= 1 - fray * smoothstep(0.35, 1.0, abs(s)) * smoothstep(0.35, 0.75, fn) * 0.85;
            racc += c * a * (1 - ra); ra += a * (1 - ra);
        }
        col = mix(col, racc / max(ra, 1e-4), ra); rcov = ra;
    }
    // ---- stray fibres outside the outline (peak above rms)
    float halo = min(iA.z * 0.5 * ROPEH * u.h * 0.9 + 1.5 * S * fray, 5.5 * S) * small, so = abs(yr) - Hpx;
    if (so > -1.5 * S && so < halo + 2 * S && halo > 0.8 * S) {
        float sgn = yr < 0 ? 0.0 : 50.0, f = 0;
        for (int k = 0; k < 3; ++k) {
            float cw = (17.0 + 12.0 * float(k)) * S, xc = px.x / cw + float(k) * 0.37, cell = floor(xc), t = xc - cell;
            float3 rn = hash3(uint(cell) * 3u + uint(k) * 7919u + uint(sgn) * 131u);
            if (rn.z > 0.3 + 0.5 * fray) continue;
            float tt = pow(t, 0.55 + 0.9 * rn.y), hk = halo * (0.35 + 0.75 * rn.x) * 4 * tt * (1 - tt) - 0.5 * S;
            f = max(f, saturate(1 - abs(so - hk) / (0.55 * S)) * saturate(hk / S + 0.5));
        }
        float3 fc3 = mix(float3(0.80, 0.74, 0.62), bg, 0.25) * mix(0.45, 1.0, tight) * mix(0.6, 1.0, u.dark);
        col = mix(col, fc3, f * 0.15 * (1 - rcov));
    }
    // ---- whippings at section boundaries: three fine wraps of gold (dark wax on paper), half transparent
    if (abs(bdpx) < 1.9 * S && abs(yr) < Hpx + 1.5 * S) {
        float wsp = 0.8 * S, bx = bdpx + yr * 0.03, k = clamp(floor(bx / wsp + 0.5), -1.0, 1.0), q = (bx - k * wsp) / (0.5 * wsp);
        float cov = saturate((1 - abs(q)) * 0.5 * wsp + 0.35) * saturate(Hpx + 0.8 * S - abs(yr) + 0.5);
        float lit = pow(saturate(0.55 - 0.55 * qg), 1.5), bodyr = sqrt(saturate(1 - 0.75 * qg * qg));
        float3 wc = mix(float3(0.10, 0.07, 0.04), float3(1.0, 0.72, 0.26) * (0.25 + 1.0 * lit) * (0.4 + 0.6 * bodyr), u.dark);
        col = mix(col, wc, cov * mix(0.7, 0.5, u.dark) * mix(0.6, 1.0, tight));
    }
    // ---- hover: a thin second ring where the pointer is
    if (u.hover > 0.01) {
        float dxm = px.x - u.mouseX;
        float line = saturate(1 - abs(dxm) / (0.5 * S)) * 0.5;
        float3 hc = mix(accent(u), float3(lum > 0.4 ? 0.0 : 1.0), 0.5);
        col = mix(col, hc, line * u.hover * (0.35 + 0.65 * (1 - rcov)));
    }
    // ---- the ring, the hairline and the beads
    float dx = px.x - cx;
    if (abs(dx) < 14 * S || (sl < 1 && abs(dxr) < 40 * S)) {
        float fcc = clamp(cx / colpx - 0.5, 0.0, float(NC) - 1.001); int jc = int(fcc); float frc = fcc - float(jc);
        float Hc = max(0.5 * mix(rope[jc * CS + 12].x, rope[(jc + 1) * CS + 12].x, frc) * ROPEH * u.p2 * u.h, 1.5 * S);
        float ry = min(Hc + 7 * S, mid - 1.5 * S), rx = 7.0 * S * mix(0.7, 1.0, small), yy = px.y - mid;
        float3 steel = mix(float3(0.80, 0.84, 0.90), float3(0.30, 0.33, 0.38), 1 - u.dark);
        // hairline to both strip edges
        float hl = saturate(S - abs(dx) + 0.5) * step(ry, abs(yy));
        col = mix(col, mix(float3(0.03, 0.035, 0.05), mix(steel, hotCol(u), 0.35) * 1.3, u.dark), hl * 0.95);
        // ghost ring while sliding
        if (sl < 1) {
            float st = 1 + 5 * (1 - sl), e2 = abs(length(float2(dxr / (rx * st), yy / ry)) - 1);
            col = mix(col, steel, saturate(1 - e2 * rx * st / (1.6 * S)) * 0.6 * (1 - sl * sl));
        }
        // ring: ellipse seen nearly edge-on, far half behind the rope, near half in front
        float2 q = float2(dx / rx, yy / ry); float el = length(q), ed = (el - 1) / max(length(float2(q.x / rx, q.y / ry)) / max(el, 1e-4), 1e-5);
        float tw = 2.1 * S * mix(0.75, 1.0, small), rc = saturate(tw - abs(ed) + 0.5);
        float front = step(0.0, dx);
        float ang = atan2(q.y, q.x);
        float shade = (0.16 + 0.5 * saturate(0.5 - 0.5 * q.y) + (1.9 * pow(saturate(cos(ang + 1.95)), 14.0) + 0.5 * pow(saturate(cos(ang - 1.1)), 10.0)) * pow(saturate(1 - abs(ed) / tw), 1.5)) * mix(0.55, 1.0, front);
        float3 rcol = steel * shade * mix(1.0, 1.25, u.dark) + hotCol(u) * 0.10 * u.onset * pe;
        col = mix(col, rcol, rc * mix(1 - rcov, 1.0, front));
        // beads
        if (abs(dx) < 13 * S) {
            for (int i = 0; i < NS; ++i) {
                float4 d = mix(rope[jc * CS + i], rope[(jc + 1) * CS + i], frc);
                float lv = rope[BEAD + i / 4][i % 4];
                float hw = d.y * 2 * Hc, br = min((2.4 + 2.2 * lv) * S, max(hw + 1.6 * S, 1.8 * S)) * mix(0.75, 1.0, small);
                float2 bp = float2(dx, yy - d.x * 2 * Hc); float bl = length(bp);
                float bc = saturate(br - bl + 0.5);
                float3 fl = dye(i, 1.0) * 1.5 + 0.15;                                 // flare on the live chroma
                col += fl * lv * lv * exp(-bl * bl / (br * br * 5.0)) * mix(0.35, 0.9, u.dark) * (1 - bc);
                if (bc <= 0) continue;
                float3 n = float3(bp / br, sqrt(saturate(1 - bl * bl / (br * br))));
                float3 dc = dye(i, 1.0);
                float di = saturate(dot(n, L) * 0.6 + 0.4), sp = pow(saturate(dot(n, Hv)), 40.0);
                float3 c = mix(dc * 0.9 + 0.12, float3(1.0, 0.97, 0.9), 0.15) * (0.25 + 0.9 * di) * mix(0.4, 1.0, pe) + sp * 0.9;
                c += (dc * 1.3 + 0.2) * lv * lv * 1.1;
                col = mix(col, c, bc);
            }
        }
    }
    return float4(max(col, 0.0), 1);
}
