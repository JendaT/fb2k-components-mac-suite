// Branched Flow. A sheet of rays leaves a slit at the cursor and runs through a weak random medium made of the
// coming music; it folds into caustic branches (kick-and-drift ray map). See NOTES.md.

#define NR 1024          // live rays at 4000 px wide (fewer on a smaller target, see nRays)
#define NS 448           // live steps, likewise
#define PR 384           // plate rays per station
#define PS 384           // plate steps per station
#define SLOTS 2          // stations baked per frame
#define NST 92           // stations over the track (PRE of them before x = 0)
#define PRE 8
#define GROW 2.2f        // live step grows from 1 to 1 + GROW
#define QMAX 0.94f       // launch hw-width in envelope units
#define EPS0 0.5f
#define WALL 160.0f      // kick strength at branch = 1
#define SCRG 4.0f        // phase screen: waveform gain at whip = 1
#define RIPG 5.0f        // phase screen: spectrum ripple gain

// state buffer (floats)
#define S_SIG 0
#define S_DONE 1
#define S_KC 2
#define S_ENV 3
#define S_TILT 4
#define S_PLAY 5
#define S_BAKE 6
#define S_BAND 16        // 128 floats: mean of spec^0.8 per band

static inline float nRays(constant U& u) { return clamp(floor(u.w * 0.256), 512.0, float(NR)); }
static inline float nSteps(constant U& u) { return clamp(floor(u.w * 0.112), 320.0, float(NS)); }
static inline float stepX(constant U& u, float s) { float n = nSteps(u); return u.p1 * u.w / (n * (1 + 0.5 * GROW)) * (s + GROW * s * s / (2.0 * n)); }      // px from the slit
static inline float4 envAt(texture2d<float> envT, float x, float k) {   // xy fine L R, zw smooth L R (the waveguide)
    float4 e = envT.sample(smp, float2(x, 0.5), level(0)) * k;
    e = min(e, 0.7 + 0.26 * (1 - exp(-max(e - 0.7, 0.0) / 0.26)));      // soft knee: peaks keep their shape, 4% headroom
    return max(e, 0.03);
}
static inline float accel(texture2d<float> pot, texture2d<float> envT, float k, float x, float q, float eps) {
    float a = -eps * pot.sample(smp, float2(x, q * 0.5 + 0.5), level(0)).y;
    float4 e = envAt(envT, x, k);
    float o = abs(q) - (q > 0 ? e.z : e.w) * QMAX; if (o > 0) a -= sign(q) * WALL * o;
    return a;
}
static inline float stationX(constant U& u, float j, float kc) {      // nearest to the cursor first, leftwards
    float k = j <= kc ? kc - j : j;
    return (k - PRE) * u.w / float(NST - PRE);
}
// launch height 0 (centre, bass) .. 1 (edge, highs) -> colour; the ramp sums to white over the sheet
static inline float3 ramp(float a, float amount) {
    float3 k0 = float3(1.0, 0.16, 0.03), k1 = float3(1.0, 0.62, 0.16), k2 = float3(0.30, 0.85, 1.0), k3 = float3(0.22, 0.20, 1.0);
    float3 c = a < 0.33 ? mix(k0, k1, a / 0.33) : a < 0.66 ? mix(k1, k2, (a - 0.33) / 0.33) : mix(k2, k3, (a - 0.66) / 0.34);
    return mix(float3(0.62), c * float3(0.95, 1.05, 1.1), amount);
}
static inline float strand(uint i) { float h = hash1(i * 2654435761u); return 0.3 + 1.9 * h * h * h + 0.4 * hash1((i >> 3) * 40503u + 7u); }

// ---------------------------------------------------------------- state, once a frame
kernel void stateStep(constant U& u [[buffer(0)]], const device float2* wave [[buffer(2)]], device float* st [[buffer(8)]], device uint* beamCount [[buffer(9)]],
                      texture2d<float> track [[texture(0)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x != 0 || gid.y != 0) return;
    uint W = track.get_width();
    float sig = 1 + u.dur * 1.37 + u.bpm * 0.11 + u.p0 * 17 + u.p5 * 31 + u.w * 0.01 + u.h * 0.07;
    for (uint k = 1; k <= 4; ++k) sig += float(k) * 3.1 * track.read(uint2(W * k / 5, 5)).w;
    if (st[S_SIG] != sig) {
        st[S_SIG] = sig; st[S_DONE] = 0; st[S_BAKE] = 1;
        st[S_KC] = clamp(floor(u.pos * float(NST - PRE)) + PRE, 0.0, float(NST - 1));
        int hist[64]; for (int k = 0; k < 64; ++k) hist[k] = 0;
        for (uint c = 0; c < 1024; ++c) {
            float4 l = track.read(uint2(c * W / 1024, 0)), r = track.read(uint2(c * W / 1024, 1));
            hist[min(63, int(max(abs(l.x), abs(l.y)) * 64))] += 1; hist[min(63, int(max(abs(r.x), abs(r.y)) * 64))] += 1;
        }
        int acc = 0, b = 0; for (; b < 64; ++b) { acc += hist[b]; if (acc >= 1946) break; }
        st[S_ENV] = 0.9 / max(float(b + 1) / 64.0, 0.03);
    } else { st[S_BAKE] = 0; st[S_DONE] = min(st[S_DONE] + SLOTS, float(NST)); }
    // launch tilt: the slowest part of the live waveform plus the stereo balance, eased
    float m = 0, wl = 0, wr = 0, ws = 0;
    for (int k = 0; k < 2048; k += 2) {
        float h = 0.5 - 0.5 * cos(float(k) * (6.2831853 / 2047.0)); float2 s = wave[k];
        m += h * (s.x + s.y) * 0.5; ws += h; wl += s.x * s.x; wr += s.y * s.y;
    }
    float target = clamp(m / ws * 5 + (wl - wr) / (wl + wr + 1e-4) * 0.6, -1.0, 1.0) * u.playing;
    float tl = st[S_TILT] + (target - st[S_TILT]) * (1 - exp(-u.dt * 30));
    st[S_TILT] = isfinite(tl) ? tl : 0;
    float pl = st[S_PLAY] + (u.playing - st[S_PLAY]) * (1 - exp(-u.dt * 6));
    st[S_PLAY] = isfinite(pl) ? saturate(pl) : 0;
    // the beam: two vertices a step, up to the first step past the end of the track, where it is dark
    float ns = nSteps(u), far = (u.w - u.pos * u.w) / max(stepX(u, 1) - stepX(u, 0), 1e-6);     // later steps are longer than the first
    beamCount[0] = 2 * uint(min(ns, floor(far) + 3)); beamCount[1] = uint(nRays(u)) - 1;
}

// the slit is a phase screen: each ray leaves with a small sideways push taken from the live waveform (L above, R below),
// low-passed and eased, so the sheet folds right at the cursor and the folds move with the sound
kernel void screenStep(constant U& u [[buffer(0)]], const device float* liveSpec [[buffer(1)]], const device float2* wave [[buffer(2)]], const device float* st [[buffer(8)]],
                       device float* scr [[buffer(9)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= NR || gid.y > 0) return;
    float n = nRays(u), a = (float(gid.x) + 0.5) / n;
    if (a >= 1) { scr[gid.x] = 0; return; }
    int c = int(a * 1791.0) + 128; float m = 0, ws = 0, mw = 0, ww = 0;      // band-pass: narrow mean minus wide mean
    for (int k = -128; k <= 128; ++k) {
        float2 s = wave[clamp(c + k, 0, 2047)]; float sv = a > 0.5 ? s.x : s.y;
        float hw = 0.5 + 0.5 * cos(float(k) * (3.14159265 / 129.0)); mw += hw * sv; ww += hw;
        if (abs(k) <= 28) { float h = 0.5 + 0.5 * cos(float(k) * (3.14159265 / 29.0)); m += h * sv; ws += h; }
    }
    float d = (m / ws - mw / ww) * SCRG;
    // plus six ripples across the slit, one per spectrum band (bass = long, highs = fine), drifting slowly: these are
    // steady from frame to frame, so the folds they make right at the slit hold still enough to be seen
    float qs = a * 2 - 1, tm = fmod(u.time, 3600.0);
    for (int b = 0; b < 6; ++b) {
        float sb = 0; for (int k = 0; k < 8; ++k) sb += liveSpec[b * 85 + k * 10 + 5];
        float kb = 5.0 * pow(1.62, float(b)), w = (0.5 + 0.23 * float(b)) * ((b & 1) ? -1.0 : 1.0);
        d += RIPG * (sb / 8) * pow(kb, -0.6) * sin(kb * qs + w * tm + float(b) * 1.7);
    }
    float target = 0.2 * d / (0.2 + abs(d)) * u.playing;                    // soft limit, 0.2 at most
    float v = scr[gid.x] + (target - scr[gid.x]) * (1 - exp(-u.dt * 16));
    scr[gid.x] = isfinite(v) ? v : 0;
}

// ---------------------------------------------------------------- the medium, baked once per track
kernel void bandMean(device float* st [[buffer(8)]], texture2d<float> spec [[texture(1)]], uint2 gid [[thread_position_in_grid]]) {
    if (st[S_BAKE] < 0.5 || gid.x >= 128) return;
    float s = 0; uint W = spec.get_width();
    for (uint c = 0; c < 512; ++c) s += pow(max(spec.read(uint2(c * W / 512, gid.x)).x, 0.0), 0.8);
    st[S_BAND + gid.x] = s / 512;
}
kernel void potH(constant U& u [[buffer(0)]], const device float* st [[buffer(8)]], texture2d<float> track [[texture(0)]],
                 texture2d<float> spec [[texture(1)]], texture2d<float, access::write> potA [[texture(8)]], uint2 gid [[thread_position_in_grid]]) {
    if (st[S_BAKE] < 0.5) return;
    float q = (float(gid.y) + 0.5) / 128 - 1, a = abs(q), x0 = (float(gid.x) + 0.5) / 2048;
    float band = a * 127; int b0 = clamp(int(band), 0, 126);
    float mean = mix(st[S_BAND + b0], st[S_BAND + b0 + 1], band - float(b0));
    float sg = 3.0 * u.p5, s = 0, ws = 0;
    for (int j = -9; j <= 9; ++j) {
        float x = x0 + float(j) / 2048, g = exp(-float(j * j) / (2 * sg * sg));
        float v = pow(max(spec.sample(smp, float2(x, (band + 0.5) / 128), level(0)).x, 0.0), 0.8) - 0.85 * mean;
        float rl = track.sample(smp, float2(x, 0.5 / 8), level(0)).z, rr = track.sample(smp, float2(x, 1.5 / 8), level(0)).z;
        float ld = track.sample(smp, float2(x, 2.5 / 8), level(0)).w;
        float side = mix(rr, rl, smoothstep(-0.15, 0.15, q)) / (0.5 * (rl + rr) + 1e-4);
        s += g * v * mix(1.0, side, 0.7) * (0.3 + ld); ws += g;
    }
    potA.write(float4(s / ws), gid);
}
kernel void envBake(const device float* st [[buffer(8)]], texture2d<float> track [[texture(0)]],
                    texture2d<float, access::write> envT [[texture(8)]], uint2 gid [[thread_position_in_grid]]) {
    if (st[S_BAKE] < 0.5) return;
    int W = int(track.get_width()); float2 s = 0, m = 0, m2 = 0; float ws = 0, wm = 0;
    for (int j = -90; j <= 90; ++j) {
        uint c = uint(clamp(int(gid.x) * W / 4096 + j, 0, W - 1));
        float4 l = track.read(uint2(c, 0)), r = track.read(uint2(c, 1));
        float2 pk = float2(max(abs(l.x), abs(l.y)), max(abs(r.x), abs(r.y)));
        float g = exp(-float(j * j) / 2.0), G = exp(-float(j * j) / (2 * 30.0 * 30.0));
        s += g * pk; ws += g; float2 p2 = pk * pk; m += G * p2 * p2 * p2; wm += G;
    }
    envT.write(float4(s / ws, pow(m / wm, float2(1.0 / 6.0))), gid);        // fine envelope, and a smooth peak-hold one
}
kernel void potV(constant U& u [[buffer(0)]], const device float* st [[buffer(8)]], texture2d<float> track [[texture(0)]],
                 texture2d<float> potA [[texture(8)]], texture2d<float, access::write> pot [[texture(9)]], uint2 gid [[thread_position_in_grid]]) {
    if (st[S_BAKE] < 0.5) return;
    float cen = track.sample(smp, float2((float(gid.x) + 0.5) / 2048, 3.5 / 8), level(0)).y;
    float sg = mix(10.0, 4.0, saturate(cen)) * 0.5 * u.p5, s = 0, d = 0, ws = 0;
    for (int j = -16; j <= 16; ++j) {
        float g = exp(-float(j * j) / (2 * sg * sg)), v = potA.read(uint2(gid.x, uint(clamp(int(gid.y) + j, 0, 255)))).x;
        s += g * v; d += g * v * float(j) / (sg * sg); ws += g;
    }
    pot.write(float4(s / ws, d / ws * 128, 0, 0), gid);
}

// ---------------------------------------------------------------- the plate: every station's beam, summed once
vertex float4 plateClearV(const device float* st [[buffer(8)]], uint i [[vertex_id]]) {
    float2 p = float2((i << 1) & 2, i & 2);
    return st[S_BAKE] > 0.5 ? float4(p * float2(2, -2) + float2(-1, 1), 0, 1) : float4(0, 0, 0, 1);
}
fragment float4 plateClearF() { return float4(0, 0, 0, 1); }

kernel void plateRays(constant U& u [[buffer(0)]], const device float* st [[buffer(8)]], texture2d<float> pot [[texture(8)]],
                      texture2d<float, access::write> ppath [[texture(9)]], texture2d<float> envT [[texture(10)]], uint2 gid [[thread_position_in_grid]]) {
    float j = st[S_DONE] + float(gid.y);
    if (j >= float(NST) || gid.x >= PR || gid.y >= SLOTS) return;
    float H = u.h * 0.5, dx = 3.0 * u.w / 4000, dX = dx / H, eps = EPS0 * u.p0;
    float x = stationX(u, j, st[S_KC]), p = 0; float4 e0 = envAt(envT, x / u.w, st[S_ENV]);
    float q = ((float(gid.x) + 0.5) / PR * 2 - 1) * QMAX; q *= q > 0 ? e0.z : e0.w;
    uint row = gid.y * PR + gid.x;
    for (uint s = 0; s < PS; ++s) {
        ppath.write(float4(q), uint2(s, row));
        p += accel(pot, envT, st[S_ENV], x / u.w, q, eps) * dX; p *= exp(-0.12 * dX); q = clamp(q + p * dX, -1.0, 1.0); x += dx;
    }
}
struct RV { float4 position [[position]]; float4 col; float c; float hw; };
static inline RV ribbon(constant U& u, float x, float ya, float yb, float c0, float4 col, uint side) {
    float mid = 0.5 * (ya + yb), w = abs(ya - yb), hw = 0.5 * w + 0.5;
    float inv = w < 1 ? 4 / ((w + 1) * (w + 1)) : 1 / w;           // energy-conserving for sub-pixel ribbons
    float c = side == 0 ? -hw : hw;
    RV o; o.position = float4(x / u.w * 2 - 1, 1 - (mid + c) / u.h * 2, 0, 1); o.col = col * inv; o.c = c; o.hw = hw; return o;
}
fragment float4 ribbonF(RV in [[stage_in]]) { return in.col * saturate(in.hw - abs(in.c)); }

vertex RV plateV(constant U& u [[buffer(0)]], const device float* st [[buffer(8)]], texture2d<float> track [[texture(0)]],
                 texture2d<float> spec [[texture(1)]], texture2d<float> ppath [[texture(8)]], texture2d<float> envT [[texture(9)]],
                 uint vid [[vertex_id]], uint iid [[instance_id]]) {
    uint slot = iid / (PR - 1), ray = iid % (PR - 1), row = slot * PR + ray, s = vid >> 1;
    float j = st[S_DONE] + float(slot);
    RV o; o.position = float4(0, 0, 0, 1); o.col = 0; o.c = 0; o.hw = 0;
    if (j >= float(NST)) return o;
    float H = u.h * 0.5, dx = 3.0 * u.w / 4000, xs = stationX(u, j, st[S_KC]), d = float(s) * dx, x = xs + d, L = 0.1 * u.w;
    float qa = ppath.read(uint2(s, row)).x, qb = ppath.read(uint2(s, row + 1)).x;
    float4 e0 = envAt(envT, xs / u.w, st[S_ENV]);
    float q0 = ((float(ray) + 1.0) / PR * 2 - 1) * QMAX, es = q0 > 0 ? e0.z : e0.w;
    float P = (0.35 + 0.65 * sqrt(max(spec.sample(smp, float2(xs / u.w, (abs(q0) * 127 + 0.5) / 128), level(0)).x, 0.0))) * strand(ray * 3u + uint(j) * 977u);
    float ld = track.sample(smp, float2(x / u.w, 5.5 / 8), level(0)).x;
    float wgt = smoothstep(0.0, 0.3 * L, d) * exp(-d / L) * (1 - smoothstep(float(PS - 70), float(PS - 1), float(s)))
              * (u.w / float(NST - PRE)) / (0.78 * L) * (0.2 + ld);
    float I = P * wgt * (2 * QMAX / PR) * es * H;                  // flux in pixels
    return ribbon(u, x, H - qa * H, H - qb * H, 0, float4(I, I * abs(q0), 0, 0), vid & 1);
}

// ---------------------------------------------------------------- the live beam
vertex float4 ghostV(constant U& u [[buffer(0)]], uint i [[vertex_id]]) {
    float2 p = float2((i << 1) & 2, i & 2);
    return u.sinceSeek <= u.dt * 1.5 ? float4(p * float2(2, -2) + float2(-1, 1), 0, 1) : float4(0, 0, 0, 1);
}
fragment float4 ghostF(float4 pos [[position]], constant U& u [[buffer(0)]], texture2d<float> live [[texture(8)]]) {
    return live.sample(smp, pos.xy * 2 / float2(u.w, u.h), level(1));
}

// Along the beam all but the height is the same for every ribbon, so it is worked out once per step:
// x, light left there, strength of the onset packet passing. The rays themselves don't use it: they fold,
// and a rounding made differently in one step grows into another picture.
kernel void beamSteps(constant U& u [[buffer(0)]], const device float4* fineFeat [[buffer(4)]], const device float* st [[buffer(8)]],
                      device float4* steps [[buffer(9)]], texture2d<float> track [[texture(0)]], uint i [[thread_position_in_grid]]) {
    float s = float(i), ns = nSteps(u); if (s >= ns) return;
    float x0 = u.pos * u.w, d = stepX(u, s), x = x0 + d, reach = u.p1 * u.w;
    float grow = smoothstep(0.0, 0.45, u.sinceSeek), smax = grow * (ns - 1);
    // onsets ride outwards: the brightness at distance d is the onset strength d / speed seconds ago
    float ft = max((u.t - d / (0.6 * u.w)) * u.fineRate, 0.0); int fi = min(int(ft), int(u.fineCount) - 2);
    float on = mix(fineFeat[fi].w, fineFeat[fi + 1].w, saturate(ft - float(fi)));
    float pk = u.p6 * 0.45 * smoothstep(0.05, 0.7, on) * st[S_PLAY];
    float fall = exp(-d / (0.75 * reach)) * sqrt(1 - smoothstep(reach * 0.5, reach, d)) * (1 - smoothstep(smax - ns / 15, smax, s)) * (0.25 + 0.75 * grow);
    // no light where there is no music: the beam dies in silence and at the end of the track
    fall *= smoothstep(0.004, 0.07, track.sample(smp, float2(x / u.w, 5.5 / 8), level(0)).x) * step(x, u.w);
    steps[i] = float4(x, fall, pk, 0);
}
kernel void rays(constant U& u [[buffer(0)]], const device float* liveSpec [[buffer(1)]], const device float* st [[buffer(8)]], texture2d<float> pot [[texture(8)]],
                 texture2d<float, access::write> path [[texture(9)]], texture2d<float> envT [[texture(10)]],
                 const device float* scr [[buffer(9)]], device float4* sheet [[buffer(10)]], uint2 gid [[thread_position_in_grid]]) {
    float nr = nRays(u); uint ns = uint(nSteps(u));
    if (float(gid.x) >= nr || gid.y > 0) return;
    float H = u.h * 0.5, eps = EPS0 * u.p0, x0 = u.pos * u.w;
    float4 e0 = envAt(envT, u.pos, st[S_ENV]);
    // the ribbon between this ray and the next: its colour and light where it leaves the slit
    float q0 = ((float(gid.x) + 1.0) / nr * 2 - 1) * QMAX, a0 = abs(q0) / QMAX;
    float P = mix(0.4, max(liveSpec[min(511, int(a0 * 511))] * 1.3, 0.25), st[S_PLAY]) * strand(gid.x);
    sheet[gid.x] = float4(ramp(a0, u.p3), P * (2 * QMAX / nr) * H * (q0 > 0 ? e0.z : e0.w));

    float q = ((float(gid.x) + 0.5) / nr * 2 - 1) * QMAX, p = (st[S_TILT] * 0.09 + scr[gid.x]) * u.p2; q *= q > 0 ? e0.z : e0.w;
    for (uint s = 0; s < ns; ++s) {
        path.write(float4(q), uint2(s, gid.x));
        float xa = stepX(u, float(s)), dX = (stepX(u, float(s + 1)) - xa) / H;
        p += accel(pot, envT, st[S_ENV], (x0 + xa) / u.w, q, eps) * dX; p *= exp(-0.12 * dX); q = clamp(q + p * dX, -1.0, 1.0);
    }
}
vertex RV beamV(constant U& u [[buffer(0)]], const device float4* steps [[buffer(8)]], const device float4* sheet [[buffer(9)]],
                texture2d<float> path [[texture(8)]], uint vid [[vertex_id]], uint iid [[instance_id]]) {
    float smax = smoothstep(0.0, 0.45, u.sinceSeek) * (nSteps(u) - 1);
    uint s = min(vid >> 1, uint(smax)); float H = u.h * 0.5;
    float qa = path.read(uint2(s, iid)).x, qb = path.read(uint2(s, iid + 1)).x;
    float4 l = steps[s], c = sheet[iid]; float I = c.a * l.y;
    // the packet travels in alpha, so that compose can light the folds with it and leave the unfolded sheet alone
    return ribbon(u, l.x, H - qa * H, H - qb * H, 0, float4(c.rgb * I, I * l.z), vid & 1);
}

// ---------------------------------------------------------------- the picture
fragment float4 compose(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float* st [[buffer(8)]],
                        texture2d<float> track [[texture(0)]], texture2d<float> pot [[texture(8)]], texture2d<float> envT [[texture(9)]],
                        texture2d<float> plate [[texture(10)]], texture2d<float> live [[texture(11)]], texture2d<float> ghost [[texture(12)]]) {
    float2 P = in.position.xy; float H = u.h * 0.5, x = P.x / u.w, x0 = u.pos * u.w, sc = u.scale;
    float2 uv = P / float2(u.w, u.h);
    float4 ev = envAt(envT, x, st[S_ENV]);
    float Yn = (H - P.y) / H, e = Yn > 0 ? ev.x : ev.y, q = Yn;
    float edge = (e - abs(Yn)) * H, ins = saturate(edge + 0.5);
    float grain = hash1(uint(P.x) * 1973u + uint(P.y) * 9277u);

    // where the plate is developed: left of a front that runs from the old position to the new one
    float front = u.pos;
    if (u.sinceSeek < 2) front = u.pos > u.seekFrom ? min(u.pos, u.seekFrom + 3 * u.sinceSeek) : max(u.pos, u.seekFrom - 3 * u.sinceSeek);
    float played = saturate((front * u.w - P.x) + 0.5);
    float latent = (u.sinceSeek < 2 && u.pos > u.seekFrom) ? saturate(x0 - P.x) * (1 - played) : 0;   // seeked over, not developed yet

    // frosted relief of the medium
    float2 pv = pot.sample(smp, float2(x, clamp(q, -1.0, 1.0) * 0.5 + 0.5)).xy;
    float gx = pot.sample(smp, float2(x + 1.0 / 2048, q * 0.5 + 0.5)).x - pot.sample(smp, float2(x - 1.0 / 2048, q * 0.5 + 0.5)).x;
    float3 n = normalize(float3(-gx * 9, pv.y * 0.22, 1));
    float lit = saturate(dot(n, normalize(float3(-0.45, 0.6, 0.66))));
    float relief = (0.35 + 1.6 * saturate(pv.x + 0.25)) * (0.25 + 1.1 * lit * lit) * (0.92 + 0.16 * grain);
    float rim = saturate(1 - abs(edge - 0.5 * sc) / sc);

    // plate
    float2 pl = plate.sample(smp, uv).rg * (0.06 + 0.94 * ins);
    float dens = pl.x * u.p4, tone = pl.y / max(pl.x, 1e-4);
    float d15 = dens * sqrt(dens), v = d15 / (d15 + 1.3) * 1.35; v *= 0.78 + 0.44 * grain;

    // live beam with two glow octaves, and the last tree fading after a seek
    float4 bm = live.sample(smp, uv, level(0)); float3 beam = bm.rgb;
    float pkr = bm.a / max(dot(beam, float3(0.3333)), 1e-3);         // packet strength here, 0 .. 0.45 * p6
    float3 glow = live.sample(smpMip, uv, level(2.5)).rgb * 0.32 + live.sample(smpMip, uv, level(5)).rgb * 0.22;
    float3 old = u.sinceSeek < 0.6 ? ghost.sample(smp, uv).rgb * exp(-u.sinceSeek / 0.05) : float3(0);
    float3 L = (beam + old) * (0.22 + 0.78 * ins);
    float lum = dot(L, float3(0.3, 0.5, 0.2)); L *= 2.2 * lum / (0.7 + lum);       // the even sheet stays dim, the folds carry the light
    L = max(mix(float3(dot(L, float3(0.3, 0.5, 0.2))), L, 1.5), 0.0);
    L *= 1 + 1.7 * pkr * smoothstep(0.12, 0.8, dot(L, float3(0.3, 0.5, 0.2)));   // packets ride the filaments only
    float mx = max(L.r, max(L.g, L.b)); L *= min(1.0, (1.15 + 0.2 * (mx - 1.15)) / max(mx, 1e-4));   // a bright packet keeps its hue
    L += glow * (u.dark > 0.5 ? 0.5 : 0.12);

    // slit
    float dxs = abs(P.x - x0);
    float line = saturate(0.85 * sc + 0.5 - dxs);                    // 1.7 pt, full height
    float core = line * (0.45 + 0.55 * ins), hair = saturate(1 - dxs / (0.5 * sc + 0.5)), halo = exp(-dxs / (3 * sc)) * ins;

    // hover: a second, dim slit and a lens that shows the print that is waiting there
    float dm = abs(P.x - u.mouseX), lens = u.hover * exp(-dm * dm / (2 * 45 * 45 * sc * sc)) * (1 - played);
    float mhair = u.hover * saturate(1 - dm / (0.5 * sc + 0.5));

    float3 c;
    if (u.dark > 0.5) {
        float3 glass = float3(0.62, 0.74, 1.0) * u.p7 * 0.55 * relief * ins + float3(0.7, 0.85, 1.0) * rim * (0.02 + u.p7 * 0.6);
        float3 silver = mix(float3(0.80, 0.60, 0.44), float3(1.0, 0.95, 0.87), saturate(v * 1.3)) * mix(float3(1.06, 1, 0.92), float3(0.92, 1, 1.1), tone);
        float ldp = trackRow(track, x, 5).x;
        float3 print = silver * v * 1.25 + float3(0.50, 0.40, 0.31) * ins * (0.06 + 0.16 * ldp) * (0.7 + 0.6 * grain) + float3(0.9, 0.75, 0.6) * rim * 0.10;
        c = mix(glass * (1 - 0.6 * latent), print, played);
        c += mix(float3(0.45, 0.75, 1.0), float3(1), 0.3) * v * lens * 0.8;
        c += L * 1.15;
        c += float3(1.0, 0.97, 0.9) * (core * 1.6 + hair * 0.3 + halo * 0.22) + float3(0.6, 0.8, 1) * mhair * 0.5;
        c = bgCol(u) + aces(c);
    } else {
        float3 paper = bgCol(u) * (0.97 + 0.05 * grain);
        float ldp = trackRow(track, x, 5).x;
        float3 emb = paper * (1 - ins * (0.07 + u.p7 * 1.6 * relief)) * (1 - 0.4 * rim);
        float D = saturate(v * 1.1) * 1.5 + ins * (0.10 + 0.3 * ldp) * (0.8 + 0.4 * grain) + 0.35 * rim;
        float3 cyan = paper * exp(-D * float3(3.0, 1.75, 0.62));          // prussian blue, thicker where more light fell
        c = mix(emb * (1 - 0.1 * latent), cyan, played);
        c *= exp(-saturate(v * 1.2) * lens * float3(2.0, 1.2, 0.45));
        L /= 1 + 0.8 * dot(L, float3(0.3, 0.5, 0.2));
        float s3 = (L.r + L.g + L.b) * 0.5;
        c *= exp(-mix(10.5, 7.5, smoothstep(1800.0, 4000.0, u.w)) * max(float3(s3) - L, 0.0));   // inks: each ray absorbs what it is not
        c = mix(c, float3(0.015, 0.03, 0.09), line * (0.9 + 0.1 * ins));  // dark core
        c *= 1 - 0.3 * mhair;
    }
    return float4(c, 1);
}
