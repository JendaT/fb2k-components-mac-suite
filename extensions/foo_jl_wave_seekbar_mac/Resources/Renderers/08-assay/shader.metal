// 08 Assay. Unplayed: ore hanging in the air. Played: the same grains, fallen and sorted by density.
// State: one r32u cell per grain. bits 0-1 material (1 dust, 2 sand, 3 metal), 2 rock, 3-8 heat, 9-12 lift,
// 14 crystal, 15-31 identity hash. Row 0 of each column is a marker (valid / ore / settled / reversing), never a grain.
#define MAXH 256
#define M_ROCK 4u
#define M_VALID 0x2000u
#define M_CRYS 0x4000u
#define M_SETTLED 0x8000u
#define M_REV 0x10000u
#define M_ZONE 0x20000u
#define M_TWIN 0x2000u      // grain cells only: leaves a second grain behind when it first moves (swell)
#define HEAT(c) (((c) >> 3) & 63u)
#define LIFT(c) (((c) >> 9) & 15u)
#define REVT 0.95

struct Grid { int g, GW, GH, c; };
static inline Grid grid(constant U& u) {
    Grid G; G.g = clamp(int(round(u.p0)), 2, 4); G.g = max(G.g, int(ceil(u.h / 250.0)));
    G.GW = max(1, min(int(u.w) / G.g, int(u.w) / 2)); G.GH = min(min(int(u.h) / G.g, int(u.h) / 2), MAXH); G.c = G.GH / 2; return G;
}

struct Col { int eL, eR, np; float nw; float3 share; float tonal, J; };
// Loudest track column inside one grid cell, per channel
static float2 cellMax(texture2d<float> track, Grid G, int x) {
    int W = int(track.get_width()); x = clamp(x, 0, G.GW - 1);
    int a = clamp(int(floor(float(x) / float(G.GW) * W)), 0, W - 1), b = clamp(int(ceil(float(x + 1) / float(G.GW) * W)) - 1, a, min(a + 7, W - 1));
    float2 m = 0;
    for (int i = a; i <= b; ++i) {
        float4 l = track.read(uint2(i, 0)), r = track.read(uint2(i, 1));
        m = max(m, float2(0.3 * max(-l.x, l.y) + 1.8 * l.z, 0.3 * max(-r.x, r.y) + 1.8 * r.z));
    }
    return m;
}
static Col colInfo(texture2d<float> track, constant U& u, Grid G, int x, float p98, float3 mean) {
    Col C;
    float x0 = float(x) / float(G.GW), x1 = float(x + 1) / float(G.GW);
    float2 m[13]; for (int j = 0; j < 13; ++j) m[j] = cellMax(track, G, x + j - 6);
    float k = clamp(u.p4, 0.3, 0.8) * float(G.c);
    float et[11], wide = 0; float2 e0 = 0;
    for (int j = 1; j <= 11; ++j) {           // rock: 1-2-1 over cells
        float2 h = 0.25 * m[j - 1] + 0.5 * m[j] + 0.25 * m[j + 1];
        float2 e = pow(min(h / p98, 1.5), float2(0.75)) * k;
        if (j == 6) e0 = e;
        et[j - 1] = e.x + e.y;
        wide += (e.x + e.y) * (6.0 - abs(float(j - 6)));
    }
    C.eL = clamp(int(round(e0.x)), 0, G.c - 2);
    C.eR = clamp(int(round(e0.y)), 0, G.c - 2);
    // Pile: the rock's height smoothed over 5 cells, then an angle of repose: a peak leans on its two neighbours
    // on each side, so spikes get shoulders and one-cell notches fill up. A poured skyline, not a bar chart.
    float sum = 0;
    for (int o = -2; o <= 2; ++o) {
        float s5 = 0; for (int i = -2; i <= 2; ++i) s5 += et[5 + o + i] * (3.0 - abs(float(i)));
        sum = max(sum, s5 / 9.0 - float(G.GH) * (o == 0 ? 0.0 : abs(o) == 1 ? 0.028 : 0.07) / 1.24);
    }
    // Broken rock takes more room than solid rock (swell), so the pile reaches about as high as the ore's peaks did.
    float f = 1.24 * sum / float(G.GH), fw = 1.24 * (wide / 36.0) / float(G.GH);
    if (f > 0.78) f = 0.78 + 0.18 * (1 - exp(-(f - 0.78) / 0.18));
    if (fw > 0.78) fw = 0.78 + 0.18 * (1 - exp(-(fw - 0.78) / 0.18));
    int Nr = C.eL + C.eR;
    C.np = Nr == 0 ? 0 : clamp(int(f * float(G.GH) + hash1(uint(x) * 2654435761u + 99u)), 1, min(G.GH - 3, 2 * Nr));
    C.nw = fw * float(G.GH);      // the same over 11 cells: the strata follow this, the dust cap takes the rest
    float xm = 0.5 * (x0 + x1);
    float3 bs = 0; float cw = 1.0 / float(G.GW);
    for (int k = -8; k <= 8; ++k) bs += trackRow(track, xm + float(k) * cw, 2).xyz * (9.0 - abs(float(k)));
    float3 s = pow(max(bs / 81.0 / mean, 1e-3), float3(1.3));
    C.share = s / (s.x + s.y + s.z);
    C.tonal = saturate(trackRow(track, xm, 4).z);
    C.J = 0.12 + u.p5 * (0.8 + 1.0 * saturate(trackRow(track, xm, 3).z));
    return C;
}
static inline uint cellHash(int x, int y) { return hashu(uint(x) * 0x9E3779B1u ^ uint(y) * 0x85EBCA77u ^ 0x2545F491u); }
// Material of a rock cell: quantile of (distance from the core + jitter), so the core favours metal, the shell dust,
// and the counts per column follow the band shares closely.
static uint oreCell(Col C, Grid G, int x, int y) {
    int d = y - G.c;
    if (d < -C.eL || d >= C.eR) return 0;
    float a = d < 0 ? (float(-d) - 0.5) / float(C.eL) : (float(d) + 0.5) / float(C.eR);
    uint h = cellHash(x, y);
    float vn = saturate((noise(float2(x, y) * float2(0.21, 0.36) + float2(y) * 0.13) - 0.5) * 1.9 + 0.5);
    float s = a + C.J * mix(float(h & 0xFFFFu) / 65536.0, vn, 0.75), lo = min(1.0, C.J), hi = max(1.0, C.J);
    float q = s < lo ? s * s / (2 * lo * hi) : s < hi ? (2 * s - lo) / (2 * hi) : 1 - (lo + hi - s) * (lo + hi - s) / (2 * lo * hi);
    uint mat = q < C.share.x ? 3u : q < C.share.x + C.share.y ? 2u : 1u;
    uint h2 = hashu(h + 77u);
    uint crys = (mat == 3u && float(h2 & 0xFFu) / 255.0 < C.tonal * 0.12) ? M_CRYS : 0u;
    return mat | M_ROCK | crys | (h2 & 0xFFFF8000u);
}

// ---- once per frame: track statistics, reset detection, beam contact, eased state
kernel void bake(constant U& u [[buffer(0)]], device float* st [[buffer(8)]],
                 texture2d<float> track [[texture(0)]]) {
    Grid G = grid(u);
    int W = int(track.get_width());
    float sig = u.dur + 3.1 * track.read(uint2(W / 3, 0)).y + 7.7 * track.read(uint2(W / 2, 5)).w + 1.3 * track.read(uint2(2 * W / 3, 2)).x;
    bool newTrack = st[4] != sig || st[0] <= 0;
    if (newTrack) {
        int hist[128]; for (int i = 0; i < 128; ++i) hist[i] = 0;
        float3 m = 0; float n = 0;
        for (int i = 0; i < W; ++i) {
            float4 l = track.read(uint2(i, 0)), r = track.read(uint2(i, 1)), b = track.read(uint2(i, 2));
            float pk = max(0.3 * max(-l.x, l.y) + 1.8 * l.z, 0.3 * max(-r.x, r.y) + 1.8 * r.z);
            hist[clamp(int(pk * 63.5), 0, 127)]++;
            float wgt = b.w + 1e-4; m += b.xyz * wgt; n += wgt;
        }
        int acc = 0, bin = 127;
        for (int i = 0; i < 128; ++i) { acc += hist[i]; if (acc >= (W * 95) / 100) { bin = i; break; } }
        st[0] = max((float(bin) + 1.0) / 63.5, 0.02);
        m = max(m / n, 0.02); st[1] = m.x; st[2] = m.y; st[3] = m.z; st[4] = sig;
    }
    float cfg = float(G.g) + 10 * u.p4 + 100 * u.p5 + u.w * 0.001 + u.h * 3.0;
    st[5] = (newTrack || st[6] != cfg || u.frame < st[7]) ? 1 : 0;
    st[6] = cfg; st[7] = u.frame;
    int cut = clamp(int(floor(u.pos * u.w / float(G.g))), 0, G.GW - 1);
    Col C = colInfo(track, u, G, cut, st[0], float3(st[1], st[2], st[3]));
    st[10] = float(C.eL); st[11] = float(C.eR);
    float k = 1 - exp(-u.dt * 8);
    st[12] += (u.playing - st[12]) * k;
    st[13] += (u.bass - st[13]) * (1 - exp(-u.dt * 14));
    st[14] = fract(st[14] + u.dt * (0.04 + 1.5 * u.high) * u.playing);      // glint phase: the highs turn the facets
}

struct Strata { int n3, n2, n1, nc, N; };
// The settled column in closed form: strata thickness = band share of the pile's grain count
static Strata strata(Col C) {
    Strata S; S.N = C.np;
    S.n3 = min(int(round(C.share.x * C.nw)), S.N); S.n2 = min(int(round(C.share.y * C.nw)), S.N - S.n3); S.n1 = S.N - S.n3 - S.n2;
    S.nc = int(round(C.tonal * 0.12 * float(S.n3)));
    return S;
}
static uint settledCell(Strata S, Grid G, int x, int y) {
    int kf = G.GH - 1 - y; if (kf >= S.N) return 0u;
    uint h = cellHash(x, y + 7777), o = (kf < S.n3 ? 3u : kf < S.n3 + S.n2 ? 2u : 1u) | (h & 0xFFFF8000u);
    if (kf < S.n3 && int((h >> 4) % uint(max(S.n3, 1))) < S.nc) o |= M_CRYS;
    return o;
}
static inline float zoneCells(constant U& u, Grid G) {      // width of the falling zone behind the beam, in cells
    return clamp(80.0 * u.scale / float(G.g) * 10.0 / clamp(u.p1, 4.0, 20.0), 10.0, 0.3 * float(G.GW));
}

// ---- one thread per column: the whole column is simulated in registers
kernel void stepCols(constant U& u [[buffer(0)]], const device float* st [[buffer(8)]],
                     texture2d<float> track [[texture(0)]], texture2d<uint, access::read_write> sand [[texture(8)]],
                     uint gid [[thread_position_in_grid]]) {
    Grid G = grid(u); int x = int(gid);
    if (x >= G.GW || G.GH < 6) return;
    bool reset = st[5] > 0.5;
    float p98 = st[0]; float3 mean = float3(st[1], st[2], st[3]);
    int cut = int(floor(u.pos * u.w / float(G.g)));          // columns x < cut are played
    uint frame = uint(u.frame);
    uint m = sand.read(uint2(x, 0)).x;
    int GH = G.GH;

    if (x >= cut) {
        bool rev = u.sinceSeek < REVT && u.seekFrom > u.pos && float(x) < u.seekFrom * u.w / float(G.g);
        if (!reset && !rev && m == (M_VALID | M_ROCK)) return;
        Col C = colInfo(track, u, G, x, p98, mean);
        if (!rev) {
            for (int y = 1; y < GH; ++y) sand.write(uint4(oreCell(C, G, x, y)), uint2(x, y));
            sand.write(uint4(M_VALID | M_ROCK), uint2(x, 0));
            return;
        }
        // Backward seek: the pile drains from the top down while the rock re-forms from the core outward.
        Strata S = strata(C);
        int N = S.N, n3 = S.n3, n2 = S.n2; float s = u.sinceSeek;
        for (int y = 1; y < GH; ++y) {
            uint B = oreCell(C, G, x, y), h = cellHash(x, y + 7777);
            int kf = GH - 1 - y;
            uint A = kf < N ? ((kf < n3 ? 3u : kf < n3 + n2 ? 2u : 1u) | (h & 0xFFFF8000u)) : 0u;
            float hh = float(h & 0xFFu) / 255.0, h2 = float((h >> 8) & 0xFFu) / 255.0;
            float tA = 0.42 * (1 - (float(kf) + 0.5) / float(max(N, 1))) + 0.08 * hh;
            int d = y - G.c; float a = d < 0 ? float(-d) / float(max(C.eL, 1)) : float(d + 1) / float(max(C.eR, 1));
            float tB = 0.14 + 0.36 * a + 0.1 * h2;
            uint o = 0;
            if (B != 0 && s >= tB) o = B | (uint(63.0 * saturate(1 - (s - tB) / 0.35)) << 3);
            else if (A != 0 && s < tA) o = A;
            else if (N > 0 && y > G.c - C.eL && s < 0.6) {
                uint r = hashu(h ^ (frame * 0x9E3779B9u));
                if ((r & 0xFFu) < 10u) o = (1u + (r >> 8) % 3u) | (40u << 3) | (h & 0xFFFF8000u);   // grains on their way up
            }
            sand.write(uint4(o), uint2(x, y));
        }
        sand.write(uint4(M_VALID | M_REV), uint2(x, 0));
        return;
    }

    float dF = u.pos * u.w / float(G.g) - float(x + 1);       // cells behind the beam
    float Zc = zoneCells(u, G);
    bool seed = reset || !(m & M_VALID) || (m & M_REV);
    // after a backward seek the settled columns just behind the new position become a falling zone again
    if (!seed && (m & M_SETTLED) && u.sinceSeek < 0.12 && u.seekFrom > u.pos && dF < Zc * 0.9) seed = true;
    if (!seed && (m & M_SETTLED)) return;
    bool hasRock = seed || (m & M_ROCK);
    uint c[MAXH];
    Col C;
    if (hasRock) C = colInfo(track, u, G, x, p98, mean);
    if (seed) {
        if (dF > Zc * 1.05) {          // closed form: sorted from the floor up
            Strata S = strata(C);
            for (int y = 1; y < GH; ++y) sand.write(uint4(settledCell(S, G, x, y)), uint2(x, y));
            sand.write(uint4(M_VALID | M_SETTLED), uint2(x, 0));
            return;
        }
        for (int y = 1; y < GH; ++y) c[y] = oreCell(C, G, x, y);
    } else {
        for (int y = 1; y < GH; ++y) c[y] = sand.read(uint2(x, y)).x;
    }
    c[0] = 0;

    // The rock lets go from its underside upward as the beam moves away, so the rock thins to a wedge while the
    // pile below grows to one: both fronts are sloped, and their slope is the same on every track.
    if (hasRock) {
        int Nr = max(C.eL + C.eR, 1), extra = C.np - (C.eL + C.eR), yt = G.c - C.eL, ne = min(abs(extra), Nr);
        bool far = !seed && dF > Zc * 1.3;          // a skipped stretch comes down as embers, not as a white slab
        uint rockHeat = uint(63.0 * saturate(0.6 * exp(-dF / 5.0) + 0.4 * (1 - dF / Zc)));
        hasRock = false;
        for (int y = 1; y < GH; ++y) {
            uint o = c[y]; if (!(o & M_ROCK)) continue;
            int i = clamp(y - yt, 0, Nr - 1);
            float sN = (float(Nr - 1 - i) + 0.5) / float(Nr);
            float thr = Zc * (0.04 + 0.74 * sN + 0.22 * float((o >> 15) & 0xFFu) / 255.0);
            if (dF > thr) {
                bool pick = ((i + 1) * ne) / Nr != (i * ne) / Nr;
                if (extra < 0 && pick) { c[y] = 0; continue; }
                uint ht = far ? 10u + ((o >> 17) % 22u) : 63u;
                c[y] = (o & ~(M_ROCK | (63u << 3))) | (ht << 3) | ((extra > 0 && pick) ? M_TWIN : 0u);
            } else { c[y] = (o & ~(63u << 3)) | (rockHeat << 3); hasRock = true; }
        }
    }

    // Fall speeds in cells per second: metal drops, sand follows, dust drifts.
    int n = clamp(int(round(u.dt * 240.0)), 1, 10);      // 4 sub-steps a frame at 60 fps: the serial loop is the cost
    float sub = u.dt / float(n), speed = clamp(u.p1, 4.0, 20.0) / 10.0;
    float kS = smoothstep(1.4, 0.5, u.sinceSeek);       // avalanche after a seek
    float vd = float(GH) * speed * mix(0.75, 1.3, kS), vs = float(GH) * speed * mix(1.3, 2.0, kS), vm = float(GH) * speed * mix(2.0, 3.2, kS);
    float pd = min(vd * sub, 0.9), ps = min(vs * sub, 0.9), pm = min(vm * sub, 0.9), pUp = min(float(GH) * 2.2 * sub, 0.9);
    float pk = min(float(GH) * mix(0.5, 3.0, kS) * speed * sub, 0.9);     // sinking through lighter grains

    // Onset blast: hot grains near the beam are thrown upward (within their own column, so mass per column is kept).
    int db = cut - 1 - x;
    if (u.playing > 0.5 && u.onset > 0.25 && db < 14 && u.p2 > 0) {
        float amt = u.onset * u.p2 * (1 - float(db) / 14.0);
        for (int y = 2; y < GH; ++y) {
            uint o = c[y];
            if ((o & 3u) == 0 || (o & M_ROCK) || HEAT(o) < 12u || LIFT(o) != 0) continue;
            uint r = hashu(cellHash(x, y) ^ (frame * 0x51633E2Du));
            if (float(r & 0xFFFFu) / 65536.0 < amt * 0.5 * min(u.dt * 60, 2.0)) c[y] = o | (clamp(uint(2.0 + float((r >> 16) & 0xFFu) / 255.0 * 26.0 * amt), 1u, 15u) << 9);
        }
    }
    for (int s = 0; s < n; ++s) {
        uint sd = hashu(uint(x) * 7919u + (frame * 32u + uint(s)) * 104729u), kstep = frame * 24u + uint(s);
        for (int y = GH - 2; y >= 1; --y) {
            uint Uc = c[y], Lc = c[y + 1], mU = Uc & 3u, mL = Lc & 3u;
            if (mU == 0 && mL == 0) continue;
            bool rL = (Lc & M_ROCK) != 0;
            // nothing to do for held rock and for grains at rest in sorted order: skip before the hash
            if (((Uc & M_ROCK) || mU == 0 || (mL != 0 && mU <= mL && !(Uc & M_TWIN))) && (rL || LIFT(Lc) == 0)) continue;
            float r = hash1(sd ^ (uint(y) * 0x9E3779B9u));
            if (!rL && LIFT(Lc) != 0) {
                if (mU == 0 && y >= 2) { if (r < pUp) { c[y] = Lc - (1u << 9); c[y + 1] = 0; --y; } continue; }
                Lc &= ~(15u << 9); c[y + 1] = Lc;
            }
            if (mU == 0 || (Uc & M_ROCK) || LIFT(Uc) != 0) continue;
            uint twin = (Uc & ~M_TWIN & 0x7FFFu) | (hashu(Uc + 13u) & 0xFFFF8000u);
            float p = mU == 3u ? pm : mU == 2u ? ps : pd;
            if (mL != 0) {
                if (!rL && mU > mL && r < pk) { c[y] = Lc; c[y + 1] = Uc; }
                else if ((Uc & M_TWIN) && y >= 2 && c[y - 1] == 0) { c[y - 1] = twin; c[y] = Uc & ~M_TWIN; }
                continue;
            }
            // Free fall: every grain has its own steady rate (a phase accumulator on its identity), so the grains
            // come down as rain, not as noise.
            p *= 0.6 + 0.8 * float((Uc >> 15) & 0xFFu) / 255.0;
            uint P = uint(min(p, 0.95) * 4294967040.0);
            if ((Uc >> 15) * 0x9E3779B9u + kstep * P < P) {
                if (Uc & M_TWIN) { c[y] = twin; c[y + 1] = Uc & ~M_TWIN; } else { c[y] = Lc; c[y + 1] = Uc; }
            }
        }
    }
    // Cool down, then check whether the column is at rest.
    float dec = u.dt * 63.0 / 0.9; bool settled = !hasRock; uint below = 3u;
    for (int y = GH - 1; y >= 1; --y) {
        uint o = c[y], mat = o & 3u;
        if (mat != 0 && !(o & M_ROCK)) {
            uint h = HEAT(o);
            if (h > 0) { uint r = hashu(cellHash(x, y) ^ (frame * 0xC2B2AE35u)); uint dd = uint(dec + float(r & 0xFFu) / 256.0);
                h = h > dd ? h - dd : 0u; o = (o & ~(63u << 3)) | (h << 3); c[y] = o; }
            if (h > 0 || LIFT(o) != 0) settled = false;
        }
        if (mat > below) settled = false;
        below = mat;
        sand.write(uint4(o), uint2(x, y));
    }
    if (settled) {      // at rest: snap to the closed form (a few grains at the strata boundaries change), so the
        Col Cs = colInfo(track, u, G, x, p98, mean);      // strata are smooth and equal to what a reset would write
        Strata S = strata(Cs);
        for (int y = 1; y < GH; ++y) sand.write(uint4(settledCell(S, G, x, y)), uint2(x, y));
    }
    sand.write(uint4(M_VALID | (hasRock ? (M_ROCK | M_ZONE) : settled ? M_SETTLED : 0u)), uint2(x, 0));
}

// ---- occupancy / heat / airborne / rock at grid resolution, mip-mapped for light, shadow, bloom and haze
fragment float4 prep(VOut in [[stage_in]], constant U& u [[buffer(0)]], texture2d<uint> sand [[texture(8)]]) {
    Grid G = grid(u); int2 p = int2(in.position.xy);
    if (p.x >= G.GW || p.y >= G.GH || p.y < 1) return float4(0);
    uint o = sand.read(uint2(p)).x, mat = o & 3u;
    if (mat == 0) return float4(0);
    uint d = p.y + 1 < G.GH ? sand.read(uint2(p.x, p.y + 1)).x : 3u;
    bool rock = (o & M_ROCK) != 0;
    float air = (!rock && ((d & 3u) == 0 || LIFT(o) != 0)) ? 1.0 : 0.0;
    float h = float(HEAT(o)) / 63.0;
    return float4(1, h * h, air, rock ? 1 : 0);
}

static inline uint cellAt(texture2d<uint> sand, Grid G, int2 p) {
    if (p.x < 0 || p.y < 1 || p.x >= G.GW || p.y >= G.GH) return 0u;
    return sand.read(uint2(p)).x;
}
static inline float3 matCol(uint mat, float h, bool light) {
    if (light) {
        if (mat == 3u) return mix(float3(0.045, 0.055, 0.075), float3(0.11, 0.13, 0.17), h);
        if (mat == 2u) return mix(float3(0.44, 0.24, 0.10), float3(0.60, 0.38, 0.19), h);
        return mix(float3(0.50, 0.66, 0.74), float3(0.66, 0.78, 0.84), h);
    }
    if (mat == 3u) return mix(float3(0.058, 0.068, 0.082), float3(0.100, 0.116, 0.138), h);      // gunmetal
    if (mat == 2u) return mix(float3(0.285, 0.165, 0.082), float3(0.445, 0.285, 0.150), h);      // raw sienna
    return mix(float3(0.46, 0.58, 0.62), float3(0.68, 0.79, 0.81), h);                            // pale glass
}
// Pebbles: a jittered Voronoi over the grid, so settled grains are stones of different sizes, not squares.
struct Peb { float2 off; float edge, id; };
static Peb pebble(float2 P) {
    float2 ip = floor(P); float d1 = 1e9, d2 = 1e9; Peb R; R.off = 0; R.id = 0;
    for (int j = -1; j <= 1; ++j) for (int i = -1; i <= 1; ++i) {
        int2 cp = int2(ip) + int2(i, j);
        uint h = hashu(uint(cp.x) * 0x9E3779B1u ^ uint(cp.y) * 0x85EBCA77u ^ 0x68E31DA4u);
        float2 o = float2(cp) + 0.5 + (float2(h & 0xFFu, (h >> 8) & 0xFFu) / 255.0 - 0.5) * 0.76;
        float2 d = P - o; float dd = dot(d, d);
        if (dd < d1) { d2 = d1; d1 = dd; R.off = d; R.id = float(h >> 16) / 65535.0; } else if (dd < d2) d2 = dd;
    }
    R.edge = sqrt(d2) - sqrt(d1);
    return R;
}

fragment float4 image(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float4* fineFeat [[buffer(4)]],
                      const device float* st [[buffer(8)]], texture2d<float> track [[texture(0)]],
                      texture2d<uint> sand [[texture(8)]], texture2d<float> field [[texture(9)]]) {
    Grid G = grid(u); float g = float(G.g);
    float2 p = in.position.xy;
    bool light = u.dark < 0.5;
    float beamX = u.pos * u.w, play = st[12];
    float2 fsz = float2(field.get_width(), field.get_height());

    // Tamping wave: the onset history (kicks most) runs left through the played pile at 1.2 strip widths a second
    // and lifts the top grain rows as it passes.
    float back = (beamX - p.x) / u.w, shock = 0;
    if (back > 0) {
        float fi = clamp((u.t - back / 1.2) * u.fineRate, 0.0, u.fineCount - 2); int i0 = int(fi);
        float4 ff = mix(fineFeat[i0], fineFeat[i0 + 1], fi - float(i0));
        shock = saturate(ff.w * 2.5) * (0.45 + 0.55 * saturate(ff.x * 2.0)) * exp(-back * 1.3) * u.p7 * 1.7 * play * smoothstep(0.0, 0.004, back);
    }
    float2 q = p / g; int2 ic = int2(floor(q));
    uint C = cellAt(sand, G, ic);
    float hop = min(shock * 3.0 * u.scale / g, 1.9);          // up to about 3 px at scale 2
    if (hop > 0.05 && !((C & M_ROCK) != 0)) {
        float2 q2 = q + float2(0, hop); int2 i2 = int2(floor(q2));
        uint C2 = cellAt(sand, G, i2);
        if ((C2 & 3u) != 0 && !(C2 & M_ROCK)) {
            bool nearTop = false;
            for (int k = 1; k <= 3; ++k) if ((cellAt(sand, G, i2 - int2(0, k)) & 3u) == 0) { nearTop = true; break; }
            if (nearTop) { q = q2; ic = i2; C = C2; }
        }
    }
    float2 sub = q - float2(ic);
    uint mat = C & 3u; bool rock = (C & M_ROCK) != 0;
    uint cU = cellAt(sand, G, ic - int2(0, 1)), cD = ic.y + 1 >= G.GH ? 3u : cellAt(sand, G, ic + int2(0, 1));
    uint cL = cellAt(sand, G, ic - int2(1, 0)), cR = cellAt(sand, G, ic + int2(1, 0));

    float2 fuv = q / fsz;
    float4 fNear = field.sample(smpMip, fuv, level(1.6));
    float4 fWide = field.sample(smpMip, fuv, level(4.2));
    float4 fLit = field.sample(smpMip, (q + float2(-6.0, -8.0)) / fsz, level(3.0));     // what stands between here and the key light
    float occL = fLit.r;

    // Sections: every kind of section has a slightly different cast, and where two meet there is a slanted
    // hairline fault, not a rule.
    int TW = int(track.get_width());
    int xs = int(floor(q.x + (q.y - 0.55 * float(G.GH)) * 0.3));
    float kA = track.read(uint2(clamp(int((float(xs) + 0.5) / float(G.GW) * float(TW)), 0, TW - 1), 4)).w;
    float kB = track.read(uint2(clamp(int((float(xs) - 0.5) / float(G.GW) * float(TW)), 0, TW - 1), 4)).w;
    bool fault = kA != kB && xs > 0 && xs < G.GW;
    float cast = 0.93 + 0.14 * hash1(uint(kA * 64.0 + 0.5) * 7919u + 3u);

    float dx = p.x - beamX, adx = abs(dx);
    float beamI = mix(0.5, 1.0, play) * (0.9 + 0.25 * st[13]);
    float lamp = beamI / (1 + (adx / (22 * u.scale)) * (adx / (22 * u.scale)));       // the beam as a local light
    float3 lampCol = float3(1.0, 0.72, 0.42);
    float hId = float((C >> 15) & 0x3FFu) / 1023.0, hId2 = float((C >> 25) & 0x7Fu) / 127.0;
    float heat = float(HEAT(C)) / 63.0 * u.p3;
    float hov = u.hover * exp(-pow((p.x - u.mouseX) / (26 * u.scale), 2.0));

    float3 col;
    if (!light) {
        // back wall: almost black, catches the key light where nothing stands in the way, and the beam
        float vy = p.y / u.h;
        float3 wall = bgCol(u) * 0.6 + float3(0.0085, 0.0080, 0.0125) * (0.25 + 0.75 * vy * vy) * (1 - 0.85 * smoothstep(0.05, 0.75, occL));
        wall += lampCol * lamp * 0.022;
        col = wall;
        if (mat != 0 && rock) {
            float3 base = float3(0.060, 0.052, 0.088) * (0.88 + 0.24 * hId2) * cast;
            float mixv = saturate(u.p6 + hov * 0.65);
            base = mix(base, matCol(mat, 0.35 + 0.3 * hId, false) * (mat == 1u ? 0.42 : mat == 3u ? 1.5 : 0.8), saturate(mixv * 1.25));
            float n1 = noise(float2(ic) * float2(0.11, 0.2) + float2(ic.y) * 0.05), n2 = noise(float2(ic.x + ic.y, ic.y - ic.x) * 0.31);
            float relief = 0.75 + 0.5 * n1 + 0.25 * (n2 - 0.5);
            float seam = smoothstep(0.035, 0.0, abs(n1 - 0.5)) * 0.45;
            float key = 0.22 + 1.5 * pow(saturate(1 - occL * 1.15), 1.6);
            float rim = ((cU & 3u) == 0 ? 0.9 : 0.0) + ((cL & 3u) == 0 ? 0.45 : 0.0);
            float under = (cD & 3u) == 0 ? 0.45 : 1.0;
            col = base * (key * relief * (1 - seam) + rim * 0.9) * under * (fault ? 0.55 : 1.0);
            col += base * lampCol * lamp * 3.0 * smoothstep(0.0, 6.0 * u.scale, dx + 6 * u.scale);
            // cut rock: embers inside, and a glowing underside where it is letting go
            float drip = ((cD & 3u) == 0 ? 1.0 : (cellAt(sand, G, ic + int2(0, 2)) & 3u) == 0 ? 0.45 : 0.0) * sqrt(heat);
            col = col * (1 - 0.5 * heat) + float3(1.15, 0.36, 0.07) * (pow(heat, 1.6) * (0.55 + 0.6 * hId) * 0.9 + drip * 0.75);
        } else if (mat != 0) {
            bool top = (cU & 3u) == 0, atRest = (cD & 3u) != 0;
            bool crys = (C & M_CRYS) != 0;
            float key = 0.34 + 1.05 * pow(saturate(1 - occL * 1.1), 1.4);
            float bead = 1.0 + 0.42 * dot(float2(0.5) - sub, float2(0.9, 1.1)), gap = 1, spec = 0, pid = hId, pid2 = hId2;
            if (atRest && mat >= 2u) {                 // metal: nuggets, sand: coarse grains, dust stays fine
                float sz = mat == 3u ? 2.9 : 1.75;
                Peb P = pebble(q / sz + (mat == 3u ? float2(0) : float2(31.7, 12.3)));
                pid = P.id; pid2 = fract(P.id * 37.0);
                bead = 1.0 - 0.95 * (P.off.x * 0.6 + P.off.y * 0.8);
                gap = mix(mat == 3u ? 0.30 : 0.55, 1.0, smoothstep(0.0, mat == 3u ? 0.16 : 0.22, P.edge));
                float2 sd = P.off - float2(-0.17, -0.22); spec = exp(-dot(sd, sd) / 0.016);
            }
            float3 base = matCol(mat, pid, false) * cast;
            float rim = top ? 0.5 : 0.0;
            float3 add = 0;
            if (mat == 3u) {
                add += float3(0.34, 0.39, 0.46) * spec * (0.25 + 0.75 * key) * (0.5 + pid2);
                if (crys) add += float3(0.35, 0.75, 0.95) * (0.25 + 0.75 * pow(0.5 + 0.5 * sin(u.time * 2.3 + hId * 40.0), 6.0) + 2.5 * shock);
            } else if (mat == 2u) {
                add += float3(0.30, 0.22, 0.14) * spec * 0.35 * key;
            } else {
                // glass dust: glints whose facets turn with the highs
                float ph = fract(hId * 17.0 + hId2 * 3.1 + st[14]);
                float gl = smoothstep(0.035, 0.0, abs(ph - 0.5));
                add += float3(0.85, 1.0, 1.05) * gl * (0.22 + 2.4 * u.high * play) * (0.4 + 0.6 * key);
            }
            float settledAO = (!atRest && heat < 0.05) ? 0.45 : 1.0;      // cool dust still in the air
            col = base * (key + rim) * bead * gap * settledAO;
            if (mat == 1u) col = mix(wall + float3(0.05, 0.075, 0.085) * key, col, 0.60 + 0.25 * hId2);   // translucent
            col += add;
            col += base * lampCol * lamp * 2.2;
            col += (base * 1.6 + float3(0.10, 0.08, 0.05)) * shock * (top ? 1.8 : 1.3 * pow(saturate(1 - occL), 2.0));
            if (fault) col *= 0.66;
            // heat: orange, only the freshest grains in the air go towards white
            float3 em = mix(float3(1.0, 0.27, 0.035), float3(1.35, 0.95, 0.55), pow(heat, 6.0) * (atRest ? 0.25 : 1.0)) * (0.2 + 0.75 * heat) * heat;
            col = col * (1 - 0.6 * heat) + em;
        } else if (fNear.b + fWide.b > 0.0015) {
            // heat tails: an empty cell up to three cells above a falling grain glows behind it
            for (int k = 1; k <= 3; ++k) {
                uint t = cellAt(sand, G, ic + int2(0, k));
                if ((t & 3u) == 0) continue;
                if (!(t & M_ROCK) && LIFT(t) == 0 && (cellAt(sand, G, ic + int2(0, k + 1)) & 3u) == 0) {
                    float th = float(HEAT(t)) / 63.0 * u.p3, f = saturate(1 - (float(k) - sub.y) / 3.2);
                    col += (float3(1.0, 0.33, 0.06) * th * (0.3 + 0.7 * th) + matCol(t & 3u, 0.5, false) * 0.25 * (1 - th)) * f * f * smoothstep(0.0, 0.25, 0.5 - abs(sub.x - 0.5));
                }
                break;
            }
        }
        // haze: hot grains bloom orange, airborne dust is a pale cloud lit by the beam
        col += float3(1.0, 0.36, 0.07) * (fNear.g * 0.22 + fWide.g * 0.45) * u.p3;
        col += float3(0.50, 0.56, 0.66) * (fNear.b * 0.05 + fWide.b * 0.45) * (0.5 + 1.5 * lamp);
        // beam
        float cy = float(G.c) * g, yT = cy - st[10] * g, yB = cy + st[11] * g;
        float inRock = smoothstep(-2.0, 1.0, p.y - yT) * smoothstep(-2.0, 1.0, yB - p.y) * step(0.5, st[10] + st[11]);
        float core = smoothstep(u.scale * 0.9, u.scale * 0.35, adx);
        float glow = exp(-adx / (2.2 * u.scale)) * 0.55 + exp(-adx / (9.0 * u.scale)) * 0.16;
        float3 bc = mix(float3(0.80, 0.86, 1.0) * 0.75, float3(1.4, 1.25, 1.05), inRock);
        col += bc * glow * beamI * (0.35 + 0.45 * inRock);
        col = mix(col, bc * beamI + col * 0.2, core);
        float2 dT = float2(dx, p.y - yT) / u.scale, dB = float2(dx, p.y - yB) / u.scale;
        float spot = exp(-dot(dT, dT) / 3.0) + exp(-dot(dB, dB) / 3.0)
                   + 0.3 * (exp(-abs(dT.y) * 1.6 - abs(dT.x) / 9.0) + exp(-abs(dB.y) * 1.6 - abs(dB.x) / 9.0));
        col += float3(1.5, 1.1, 0.7) * spot * beamI * step(0.5, st[10] + st[11]) * (0.8 + 0.6 * u.onset);
        // hover probe
        col += float3(0.6, 0.7, 0.9) * u.hover * 0.35 * smoothstep(u.scale * 0.8, 0.0, abs(p.x - u.mouseX));
    } else {
        // a geological section on paper
        float3 paper = bgCol(u);
        col = paper * (1 - 0.10 * smoothstep(0.1, 0.9, fLit.r));
        bool edge = (cU & 3u) == 0 || (cD & 3u) == 0 || (cL & 3u) == 0 || (cR & 3u) == 0;
        if (mat != 0 && rock) {
            float hatch = smoothstep(0.30, 0.18, abs(fract((p.x + p.y) / (5.0 * u.scale) + 0.15 * noise(p * 0.02)) - 0.5));
            float hatch2 = smoothstep(0.26, 0.2, abs(fract((p.x - p.y * 1.7) / (9.0 * u.scale)) - 0.5)) * smoothstep(0.35, 0.8, fNear.r) * 0.6;
            float3 pencil = mix(float3(0.20, 0.19, 0.26), matCol(mat, hId, true), saturate(u.p6 + hov * 0.65));
            col = mix(paper * 0.93, pencil, max(max(hatch, hatch2) * 0.62, (edge || fault) ? 0.95 : 0.0));
            col = mix(col, hotCol(u) * 1.1, saturate(heat * heat * 1.1));
        } else if (mat != 0) {
            bool atRest = (cD & 3u) != 0;
            float pid = hId, gap = 1;
            if (atRest && mat >= 2u) {
                Peb P = pebble(q / (mat == 3u ? 2.9 : 1.75) + (mat == 3u ? float2(0) : float2(31.7, 12.3)));
                pid = P.id; gap = mix(0.72, 1.0, smoothstep(0.0, 0.2, P.edge));
            }
            float3 base = matCol(mat, pid, true) * cast;
            bool bound = (cU & 3u) != mat && (cU & 3u) != 0;
            col = base * gap * (edge ? 0.45 : bound ? 0.72 : 1.0) * (fault ? 0.6 : 1.0);
            col = mix(col, hotCol(u) * 1.1, saturate(heat * 1.2));
            col += shock * 0.2;
        }
        col = mix(col, hotCol(u), saturate(fWide.g * 0.9) * 0.35);
        col = mix(col, paper * 0.8, saturate(fWide.b * 0.5));
        float core = smoothstep(u.scale * 0.9, u.scale * 0.35, adx);
        col = mix(col, hotCol(u), exp(-adx / (3.0 * u.scale)) * 0.25 * beamI);
        col = mix(col, mix(float3(0.08), hotCol(u) * 0.8, 0.5), core * mix(0.6, 1.0, play));
        col = mix(col, accent(u), u.hover * 0.5 * smoothstep(u.scale * 0.8, 0.0, abs(p.x - u.mouseX)));
    }
    return float4(max(col, 0.0), 1);
}
