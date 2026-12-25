// Towfish: side-scan sonar survey of the track.
// survey (4096 x 256, two sides of 128 ground-range rows): r echo, g lit (1) / acoustic shadow (0), b rock cone (chart symbol), a built flag.
// chart (1024 x 64): r blurred terrain for the depth contours, b / a smoothed rms of the left / right channel.
// rocks (4096): the boulders, one per column at most: x strength, y ground range, z side mask (1 top, 2 bottom, 3 both), w range on the bottom side.
// All are built once per track / parameter set.
// state: 0 signature, 1 rebuild flag, 2 ping count, 8.. ping time (s), 16.. ping strength.

#define NR 128
#define NPING 8
#define RWIN 18

// ---- shared geometry -------------------------------------------------------------------------------------
// rms -> half-width of the black water column as a fraction of the half-height
inline float wcOf(float rms, float k) { return min(k * (0.035 + 0.60 * (1 - exp(-7.0 * rms))), 0.5); }
// fish altitude over the seabed (ground-range units): loud = high fish = short shadows
inline float altOf(float rms) { return 0.13 * (0.55 + 1.6 * (1 - exp(-6.0 * rms))); }

inline float terrainRaw(texture2d<float> spec, float x, float g) {
    return spec.sample(smp, float2(x, (2.0 + g * 124.0 + 0.5) / 128.0), level(0)).r;
}
inline float terrain(texture2d<float> spec, texture2d<float> track, float x, float g, float sm) {
    float dx = 1.0 / 4096.0, dg = 1.0 / 124.0, sig = 0.5 + 2.2 * sm;
    float s = 0, w = 0;
    for (int i = -3; i <= 3; ++i) {                            // along the track: sediment, not one stripe per column
        float k = exp(-float(i * i) / (2.0 * sig * sig));
        float xx = x + float(i) * dx;
        s += k * (0.5 * terrainRaw(spec, xx, g) + 0.25 * terrainRaw(spec, xx, g - 1.3 * dg) + 0.25 * terrainRaw(spec, xx, g + 1.3 * dg)); w += k;
    }
    float on = trackRow(track, x, 3).x;
    return 0.8 * pow(saturate(s / w), 0.8) + 0.2 * on * on;
}

// broad shapes only: what casts the long shadows
inline float terrainBroad(texture2d<float> spec, float x, float g) {
    float s = 0, w = 0;
    for (int j = -2; j <= 2; ++j) for (int i = -2; i <= 2; ++i) {
        float k = exp(-float(i * i) / 3.0 - float(j * j) / 3.0);
        s += k * terrainRaw(spec, x + float(i) * 2.5 / 4096.0, saturate(g + float(j) * 3.5 / 124.0)); w += k;
    }
    return pow(saturate(s / w), 0.8);
}

// ---- control: rebuild decision and the recent pings (stateless: read back from fineFeat) -------------------
kernel void control(constant U& u [[buffer(0)]], const device float4* fineFeat [[buffer(4)]], device float* st [[buffer(8)]],
                    texture2d<float> track [[texture(0)]], texture2d<float> survey [[texture(8)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x != 0 || gid.y != 0) return;
    float sig = 1 + track.read(uint2(517, 5)).w * 100 + track.read(uint2(2011, 2)).w * 10 + track.read(uint2(3301, 0)).y + u.dur
              + u.p0 * 3.1 + u.p1 * 7.3 + u.p6 * 13.7;
    // the survey is rebuilt 512 columns a frame: st[3] is the next column, 4096 = finished
    if (st[0] != sig || (survey.read(uint2(0, 0)).a < 0.5 && st[3] > 0.5)) st[3] = 0; else st[3] = min(st[3] + 512.0, 4096.0);
    st[1] = st[3] < 4096.0 ? 1 : 0;
    st[0] = sig;

    int n = 0, N = int(u.fineCount), i0 = min(int(u.t * u.fineRate), N - 1);
    float lastT = 1e9;
    int reach = fineFrames(u, 420), near = fineFrames(u, 2);
    for (int j = 0; j < reach && n < NPING - 1; ++j) {
        int i = i0 - j; if (i < 3) break;
        float age = float(j) / u.fineRate;
        if (age > u.sinceSeek) break;                         // what was before the seek was never heard
        float o = fineFeat[i].w;
        if (o < 0.28) continue;
        float nb = max(max(fineFeat[i - 1].w, fineFeat[i - near].w), max(fineFeat[min(i + 1, N - 1)].w, fineFeat[min(i + near, N - 1)].w));
        if (o < nb) continue;
        float tk = float(i) / u.fineRate;
        if (lastT - tk < 0.14) continue;
        st[8 + n] = tk; st[16 + n] = saturate(o * 1.2); lastT = tk; ++n;
    }
    if (u.sinceSeek < 4.0) { st[8 + n] = u.t - u.sinceSeek * u.playing; st[16 + n] = 2.2; ++n; }   // the re-survey ping
    st[2] = float(n);
}

// ---- rocks: the onsets that stand out of their surroundings become boulders -------------------------------
kernel void rocksK(constant U& u [[buffer(0)]], const device float* st [[buffer(8)]], device float4* rocks [[buffer(9)]],
                   texture2d<float> track [[texture(0)]], uint2 gid [[thread_position_in_grid]]) {
    if (st[1] < 0.5 || st[3] > 0.5) return;                    // only on the first frame of a rebuild
    int i = int(gid.x);
    float4 f = track.read(uint2(i, 3));
    float o = f.x, m = 0, n = 0; bool peak = true;
    for (int j = -40; j <= 40; ++j) {
        int k = i + j; if (k < 0 || k > 4095) continue;
        float oj = track.read(uint2(k, 3)).x;
        m += oj; n += 1;
        if (abs(j) <= RWIN && j != 0 && (oj > o || (oj == o && j < 0))) peak = false;
    }
    m /= max(n, 1.0);
    float s = pow(saturate((o - m - 0.04) / 0.5), 1.1) * smoothstep(0.1, 0.3, o);
    float4 r = float4(0);
    if (peak && s > 0.04 && i > 8 && i < 4088) {
        float h = hash1(uint(i) * 2246822519u + 77u), h2 = hash1(uint(i) * 3266489917u + 5u);
        float lr = track.read(uint2(i, 0)).z - track.read(uint2(i, 1)).z;      // the louder channel gets it
        float pick = h + clamp(lr * 6.0, -0.3, 0.3);
        float mask = abs(pick - 0.5) < 0.06 ? 3.0 : (pick > 0.5 ? 1.0 : 2.0);
        float h3 = hash1(uint(i) * 668265263u + 9u);
        r = float4(s, clamp(0.10 + 0.50 * f.y + (h2 - 0.5) * 0.36, 0.08, 0.62), mask, clamp(0.10 + 0.50 * f.y + (h3 - 0.5) * 0.36, 0.08, 0.62));
    }
    rocks[i] = r;
}

// ---- scan: one thread per column and side marches outward from the fish, keeps the horizon slope ----------
kernel void scan(constant U& u [[buffer(0)]], const device float* st [[buffer(8)]], const device float4* rocks [[buffer(9)]],
                 texture2d<float> track [[texture(0)]], texture2d<float> spec [[texture(1)]],
                 texture2d<float, access::write> survey [[texture(8)]], uint2 gid [[thread_position_in_grid]]) {
    if (st[1] < 0.5 || float(gid.x) < st[3] || float(gid.x) >= st[3] + 512.0) return;
    float x = (float(gid.x) + 0.5) / 4096.0;
    float rms = track.read(uint2(gid.x, gid.y)).z;
    float alt = altOf(rms) * mix(0.8, 1.2, saturate(u.p0 - 0.5));
    float hs = 0.13 * u.p1;
    float rough = track.read(uint2(gid.x, 3)).z;
    // boulders that reach this column (at most 3): x offset in columns, range, strength
    float3 rk[3]; int nr = 0;
    for (int j = -RWIN; j <= RWIN && nr < 3; ++j) {
        int k = int(gid.x) + j; if (k < 0 || k > 4095) continue;
        float4 r = rocks[k];
        int m = int(r.z + 0.5);
        if (r.x <= 0 || (m & (1 << gid.y)) == 0) continue;
        if (abs(float(j)) < 2.0 + 6.5 * r.x) { rk[nr] = float3(float(j), gid.y == 0 ? r.y : r.w, r.x); ++nr; }
    }
    float horizon = -1e9, prev = 0;
    for (int i = 0; i < NR; ++i) {
        float g = (float(i) + 0.5) / NR;
        float T = terrain(spec, track, x, g, u.p6);
        float P = saturate((T - terrainBroad(spec, x, g)) * 5.0 + 0.08 * T);   // prominence over the local ground: the objects
        float rockH = 0, cone = 0;
        for (int q = 0; q < nr; ++q) {
            float rc = 2.0 + 6.5 * rk[q].z;                    // radius in columns; a row is about 0.7 of a column on screen
            float2 d = float2(rk[q].x, (g - rk[q].y) * NR * 0.7) / rc;
            float dd = dot(d, d);
            rockH = max(rockH, (0.34 + 0.40 * rk[q].z) * sqrt(saturate(1.0 - dd)));
            cone = max(cone, 1.0 - length(float2(rk[q].x, (g - rk[q].y) * NR * 0.7)) / 7.0);
        }
        T = max(T, 0.85 * step(1e-4, rockH));
        float H = min(hs * P * (1.0 - 0.6 * step(1e-4, rockH)) + rockH * alt, 0.85 * alt);
        float slope = (H - alt) / g;                           // elevation of this point seen from the fish
        float lit = smoothstep(-0.03, 0.0, slope - horizon);  // below the horizon of nearer ground: acoustic shadow
        horizon = max(horizon, slope);
        float dH = hs * (H / hs - prev) * NR; prev = H / hs;              // across-track slope
        float2 nrm = normalize(float2(-dH, 1)), toFish = normalize(float2(-g, alt - H));
        float flat = alt / sqrt(g * g + alt * alt);            // what flat ground returns: divided out = range gain
        float relief = clamp(saturate(dot(nrm, toFish)) / max(flat, 1e-3), 0.0, 6.0);
        float echo = (0.05 + 0.95 * pow(T, 1.5)) * mix(1.0, relief, 0.85) * (0.6 + 0.4 * rough);
        survey.write(float4(echo, lit, saturate(cone), 1), uint2(gid.x, gid.y * NR + i));
    }
}

// ---- chart: terrain blurred with sigma 14 columns and 4 rows ----------------------------------------------
kernel void chartK(constant U& u [[buffer(0)]], const device float* st [[buffer(8)]],
                   texture2d<float> track [[texture(0)]], texture2d<float> spec [[texture(1)]],
                   texture2d<float, access::write> chart [[texture(8)]], uint2 gid [[thread_position_in_grid]]) {
    if (st[1] < 0.5 || float(gid.x) * 4.0 < st[3] || float(gid.x) * 4.0 >= st[3] + 512.0) return;
    float x = (float(gid.x) + 0.5) / 1024.0, g = (float(gid.y) + 0.5) / 64.0;
    float s = 0, w = 0;
    // taps two columns apart, each a bilinear average of two columns: no column is skipped, so the beat does not alias into the contours
    for (int j = -4; j <= 4; ++j) for (int i = -24; i <= 24; ++i) {
        float k = exp(-float(i * i) / 98.0 - float(j * j) / 8.0);
        s += k * terrainRaw(spec, x + float(i) * 2.0 / 4096.0, saturate(g + float(j) * 2.0 / 124.0)); w += k;
    }
    float2 rs = 0; float rw = 0;
    for (int i = -24; i <= 24; ++i) {
        float k = exp(-float(i * i) / 200.0);
        int c = clamp(int(gid.x) * 4 + 2 + i, 0, 4095);
        rs += k * float2(track.read(uint2(c, 0)).z, track.read(uint2(c, 1)).z); rw += k;
    }
    chart.write(float4(pow(saturate(s / w), 0.8), 0, rs.x / rw, rs.y / rw), gid);
}

// cubic B-spline lookup from 4 bilinear taps: contours of a bilinear field have kinks at every texel
inline float chartAt(texture2d<float> chart, float2 uv) {
    float2 sz = float2(chart.get_width(), chart.get_height());
    float2 p = uv * sz - 0.5, i = floor(p), f = p - i;
    float2 w0 = (1 - f) * (1 - f) * (1 - f) / 6.0, w1 = (4 - 6 * f * f + 3 * f * f * f) / 6.0, w3 = f * f * f / 6.0, w2 = 1 - w0 - w1 - w3;
    float2 g0 = w0 + w1, g1 = w2 + w3, h0 = (i - 0.5 + w1 / g0) / sz, h1 = (i + 1.5 + w3 / g1) / sz;
    return mix(mix(chart.sample(smp, float2(h1.x, h1.y)).r, chart.sample(smp, float2(h0.x, h1.y)).r, g0.x),
               mix(chart.sample(smp, float2(h1.x, h0.y)).r, chart.sample(smp, float2(h0.x, h0.y)).r, g0.x), g0.y);
}

// ---- image ------------------------------------------------------------------------------------------------
struct Env { float rms, peak; };
inline Env envSide(texture2d<float> track, float x, float px, int side) {
    int W = int(track.get_width());
    int a = clamp(int(floor((x - px * 0.5) * W)), 0, W - 1), b = clamp(int(ceil((x + px * 0.5) * W)) - 1, a, min(a + 3, W - 1));
    Env e = {0, 0};
    for (int i = a; i <= b; ++i) { float4 q = track.read(uint2(i, side)); e.rms = max(e.rms, q.z); e.peak = max(e.peak, max(-q.x, q.y)); }
    return e;
}
inline float simAt(texture2d<float> ssm, float x, float p) {      // blurred over 3 cells of the matrix
    float d = 1.0 / 512.0;
    float v = 0.30 * ssm.sample(smp, float2(x, p)).r + 0.22 * (ssm.sample(smp, float2(x - d, p)).r + ssm.sample(smp, float2(x + d, p)).r)
            + 0.13 * (ssm.sample(smp, float2(x - 2.0 * d, p)).r + ssm.sample(smp, float2(x + 2.0 * d, p)).r);
    return smoothstep(0.62, 0.92, v);
}
// how much column x sounds like position p, with the local average taken out
inline float matchAt(texture2d<float> ssm, float x, float p) {
    float c = (simAt(ssm, x - 0.002, p) + simAt(ssm, x + 0.002, p)) * 0.5;
    float m = (simAt(ssm, x - 0.03, p) + simAt(ssm, x + 0.03, p) + simAt(ssm, x - 0.015, p) + simAt(ssm, x + 0.015, p)) * 0.25;
    return saturate(c - 0.55 * m) * smoothstep(0.004, 0.02, abs(x - p));
}

// ---- what is the same for a whole column of pixels: x match with now, y flare, z wavefront, w match with the mouse ----
kernel void columnsK(constant U& u [[buffer(0)]], const device float* st [[buffer(8)]], device float4* cols [[buffer(9)]],
                     texture2d<float> ssm [[texture(2)]], uint id [[thread_position_in_grid]]) {
    if (float(id) >= u.w) return;
    float x = (float(id) + 0.5) / u.w, flare = 0, front = 0;
    // wavefronts leave the fish on each onset; ground that sounds like now answers
    int np = int(st[2]);
    for (int k = 0; k < np; ++k) {
        float tk = st[8 + k], sk = st[16 + k];
        float since = sk > 2.0 ? u.sinceSeek : u.t - tk;
        float age = since - abs(x - tk / u.dur) / u.p5;
        flare += min(sk, 1.4) * smoothstep(0.0, 0.03, age) * exp(-max(age, 0.0) / 0.35);
        front += min(sk, 1.0) * exp(-pow(age * u.p5 * u.w / (1.6 * u.scale), 2.0)) * exp(-since * 1.6);
    }
    flare *= u.playing; front *= u.playing;
    float Mh = u.hover > 0.01 ? matchAt(ssm, x, u.mouseX / u.w) * u.hover : 0.0;   // hover: where else it sounds like there
    cols[id] = float4(flare > 0 ? matchAt(ssm, x, u.pos) : 0.0, flare, front, Mh);
}

fragment float4 image(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float* liveSpec [[buffer(1)]],
                      const device float* st [[buffer(8)]], const device float4* cols [[buffer(9)]],
                      texture2d<float> track [[texture(0)]], texture2d<float> survey [[texture(8)]], texture2d<float> chart [[texture(9)]]) {
    float2 px = in.position.xy;
    float x = in.uv.x, yy = (in.uv.y - 0.5) * 2.0, a = abs(yy);
    int side = yy > 0 ? 1 : 0;
    float hh = u.h * 0.5, aaY = 1.0 / hh;                      // one device pixel in half-height units
    float dark = u.dark, pt = u.scale;
    float cx = u.pos * u.w, dxc = px.x - cx;

    // water column
    Env e = envSide(track, x, 1.0 / u.w, side);
    float wc = wcOf(e.rms, u.p0);
    float wcP = min(wc + 0.16 * u.p0 * max(e.peak - e.rms, 0.0) + 2.0 * aaY, 0.58);   // first bottom return
    float g = saturate((a - wcP) / (1.0 - wcP));
    float inBed = smoothstep(-0.5 * aaY, 0.5 * aaY, a - wcP);
    // the first return: a continuous 2 px line, joined to the neighbouring columns
    Env eL = envSide(track, x - 1.0 / u.w, 1.0 / u.w, side), eR = envSide(track, x + 1.0 / u.w, 1.0 / u.w, side);
    float pL = min(wcOf(eL.rms, u.p0) + 0.16 * u.p0 * max(eL.peak - eL.rms, 0.0) + 2.0 * aaY, 0.58);
    float pR = min(wcOf(eR.rms, u.p0) + 0.16 * u.p0 * max(eR.peak - eR.rms, 0.0) + 2.0 * aaY, 0.58);
    float eLo = min(wcP, 0.5 * (wcP + min(pL, pR))), eHi = max(wcP, 0.5 * (wcP + max(pL, pR)));
    float eD = max(max(eLo - a, a - eHi), 0.0) / aaY;          // pixels to the line's span in this column
    float edge = exp(-pow(eD / 1.15, 2.0));
    float haze = smoothstep(wc, wcP, a) * (1 - inBed);

    // survey lookup
    float gy = clamp(g * NR, 0.5, NR - 0.5);
    float2 suv = float2(x, (float(side * NR) + gy) / (2.0 * NR));
    float4 sv = survey.sample(smp, suv);
    if (u.w < 3000) sv = 0.5 * (survey.sample(smp, suv - float2(0.3 / u.w, 0)) + survey.sample(smp, suv + float2(0.3 / u.w, 0)));
    float echo = sv.r, lit = sv.g, built = sv.a;

    // echo flares: ground that sounds like now answers
    float4 cv = cols[min(uint(px.x), 8191u)];
    float M = cv.x, flare = cv.y, front = cv.z, Mh = cv.w, pulse = 0;
    int np = int(st[2]);
    for (int k = 0; k < np; ++k) {
        float sk = st[16 + k], since = sk > 2.0 ? u.sinceSeek : u.t - st[8 + k];
        float pa = since / 0.12;                                // pulses racing out along the ping line
        pulse += sk * exp(-pow((a - pa) / 0.07, 2.0)) * step(pa, 1.3) * (1 - 0.6 * pa);
    }
    pulse *= u.playing;
    float boost = 1.0 + u.p3 * M * flare + 2.0 * Mh;

    // section kind tints the mid-tones
    float kind = trackRow(track, x, 4).w * 64.0;
    float tint = (hash1(uint(kind + 0.5) * 97u + 11u) - 0.5) * 2.0;

    // ---- which side: played, with the re-survey after a seek
    float reveal = x < u.pos ? 1.0 : 0.0, chase = 0;
    float s = u.sinceSeek;
    if (s < 1.2) {
        float sf = u.seekFrom, d = u.pos - sf;
        if (d > 0 && x > sf && x < u.pos) {                  // forward: the recorder catches up
            float tau = s - 0.45 * (x - sf) / d;
            reveal = smoothstep(0.0, 0.25, tau / 0.2 - g * 0.8);
            chase = exp(-pow(tau * d * u.w / 0.45 / (2.0 * pt), 2.0));
        } else if (d < 0 && x >= u.pos && x < sf) {          // backward: imagery drains back into the chart
            float tau = s - 0.45 * (sf - x) / (-d);
            reveal = 1 - smoothstep(0.0, 0.25, tau / 0.2 - (1 - g) * 0.8);
        }
    }
    float shown = reveal * built;                              // 1 the record, 0 the chart: only what shows is worked out

    // section changes: a short tick on the centre line
    int cw = int(track.get_width()), ci = clamp(int(x * float(cw)), 1, cw - 1), cstep = max(int(ceil(float(cw) / u.w)), 1);
    float oc = (abs(track.read(uint2(ci, 4)).w - track.read(uint2(max(ci - cstep, 0), 4)).w) > 0.5 / 64.0 ? 1.0 : 0.0)
             * smoothstep(5.5 * pt, 4.5 * pt, a * hh);

    // ---- played side: the sonar record
    float3 rec = 0; float v = 0, spk = 1;
    if (shown > 0) {
        // speckle: 3 looks, exponential intensity, frozen except near the fish
        float2 cell = floor(px / pt);
        float reroll = (abs(dxc) < 60.0 * pt && u.playing > 0.5) ? floor(u.time * 8.0) : 0.0;
        uint sd = hashu(uint(cell.x) * 7919u + uint(cell.y) * 104729u + uint(reroll) * 31337u);
        float3 hk = max(hash3(sd), 1e-4);
        spk = -(log(hk.x) + log(hk.y) + log(hk.z)) / 3.0;
        spk = mix(1.0, spk, u.p2 * 0.9);
        float lineGain = 1.0 + 0.10 * (hash1(uint(px.x) * 2654435761u) - 0.5);   // per scan line receiver gain

        float ret = echo * mix(0.035, 1.0, lit) * spk * lineGain;
        ret += haze * 0.10 * spk;

        v = 1.0 - exp(-ret * boost * 1.9);
        float hot = max(ret * boost - 1.6, 0.0);
        float3 deep = float3(0.0025, 0.003, 0.008), indigo = float3(0.017, 0.014, 0.062), midc = float3(0.055, 0.105, 0.215), bone = float3(0.88, 0.81, 0.64);
        midc = mix(midc, tint > 0 ? float3(0.04, 0.16, 0.20) : float3(0.10, 0.08, 0.23), abs(tint) * 0.6);
        bone = mix(bone, float3(0.95, 0.74, 0.46), u.p7 * 0.6);
        rec = mix(indigo * (0.55 + 0.45 * lit), midc, smoothstep(0.0, 0.55, v));      // shadows and silent ground are indigo
        rec = mix(rec, bone, smoothstep(0.35, 1.0, v) * smoothstep(0.35, 1.0, v));
        rec += bone * hot * 0.35;
        rec += float3(0.45, 0.65, 1.0) * M * flare * u.p3 * 0.03 * inBed;               // glow of an answer
        float3 water = deep * 0.5;
        rec = mix(water + bone * haze * 0.05 * spk, rec, inBed);
        rec += bone * edge * (1.5 + 0.5 * spk) * (0.75 + 0.5 * boost - 0.5);
        rec += bone * 0.02 * exp(-a / (1.5 * aaY));                                     // nadir trace
        rec = mix(rec, bone * 0.75, oc);
    }

    // ---- unplayed side: the chart, sepia ink
    float3 ch = 0; float band = 0, heavy = 0, cl = 0, rsym = 0, outl = 0, dotl = 0;
    if (shown < 1) {
        float4 cs = chart.sample(smp, float2(x, 0.5));             // b, a: smoothed rms, so the contours stay calm
        float wcS = wcOf(side == 0 ? cs.b : cs.a, u.p0) + 0.02;
        float gc = saturate((a - wcS) / (1.0 - wcS));
        float2 cuv = float2(x, clamp(gc, 0.02, 0.98));
        float NL = u.p4 * 1.25 * mix(0.6, 1.0, saturate((u.h / pt - 60.0) / 60.0));   // fewer levels on a thin strip
        float c0 = chartAt(chart, cuv);
        float2 ce = float2(2.0 / u.w, 2.0 * aaY / (1.0 - wcS));    // two device pixels
        float2 gr = float2(chartAt(chart, cuv + float2(ce.x, 0)) - c0, chartAt(chart, cuv + float2(0, ce.y)) - c0) * (NL * 0.5);
        float gl = max(length(gr), 1e-5);                          // levels per pixel
        float lv = c0 * NL;
        float dpx = abs(fract(lv - 0.5) - 0.5) / gl;               // distance to the isoline in pixels: constant line width
        float flatK = smoothstep(0.004, 0.012, gl);
        float idx = floor(lv + 0.5);
        heavy = fmod(idx, 4.0) < 0.5 ? 1.0 : 0.0;
        float hw = mix(0.22, 0.5, heavy) * pt;
        cl = (1 - smoothstep(hw - 0.45, hw + 0.65, dpx)) * flatK;
        band = floor(lv) / NL;
        // rocks are charted as a ring with a dot
        float rkc = survey.sample(smp, float2(x, (float(side * NR) + clamp(gc * NR, 0.5, NR - 0.5)) / (2.0 * NR))).b * built;
        float colPx = u.w / 4096.0 * 7.0;
        rsym = max(1 - smoothstep(0.3 * pt, 0.3 * pt + 1.0, abs(rkc - 0.40) * colPx), smoothstep(0.80, 0.90, rkc)) * step(0.05, rkc);
        float3 paper = float3(0.0135, 0.0105, 0.0075), ink = float3(0.62, 0.41, 0.20);
        ch = paper + float3(0.016, 0.010, 0.004) * band * 1.1;                    // layer tint
        ch = mix(ch, ink * (0.20 + 0.26 * heavy), cl * inBed);
        ch = mix(ch, ink * 0.75, rsym * inBed);
        ch *= 1.0 + 0.9 * u.p3 * M * flare + 4.0 * Mh;
        ch += ink * (u.p3 * M * flare * 0.012 + Mh * 0.04) * inBed;
        ch = mix(paper * 0.45, ch, inBed);
        outl = exp(-pow(eD / 0.8, 2.0));
        ch += ink * 0.62 * outl;                                                          // water column outline
        dotl = step(0.5, fract(px.x / (6.0 * pt))) * exp(-pow(a / (0.6 * aaY), 2.0));
        ch += ink * 0.35 * dotl;                                                          // planned track line
        ch = mix(ch, ink * 0.8, oc);
        ch += ink * 0.11 * inBed * chase;                          // the front of the re-survey, faint: it must not pass for the cursor
    }
    float3 c = mix(ch, rec, shown);

    // transmit wavefront along the track
    c += float3(0.55, 0.72, 1.0) * min(front, 1.3) * 0.05 * inBed;                 // under 30 % of the cursor, never in the water column

    // ---- the fish and its ping line
    float pl = exp(-pow(dxc / (0.55 * pt), 2.0));
    float fb = g * 470.0 + 8.0; int bi = clamp(int(fb), 0, 510);
    float live = mix(liveSpec[bi], liveSpec[bi + 1], fract(fb)) * inBed;
    float liveN = mix(liveSpec[min(bi + 4, 511)], liveSpec[min(bi + 5, 511)], fract(fb)) * inBed;   // a little further out, for the slope
    float dim = mix(0.6, 1.0, u.playing);
    float3 pingC = float3(1.0, 0.93, 0.78);
    // A-scope: the raw return of this ping, drawn as a trace standing on the beam, towards the unsurveyed side
    float ampPx = (live * live * 22.0 + pulse * 5.0) * pt * u.playing;
    float slope = abs(liveN * liveN - live * live) * 22.0 * pt / max(4.0 / 470.0 * (1.0 - wcP) * hh, 1e-3);
    float tr = exp(-pow((dxc - ampPx) / (0.7 * pt * sqrt(1.0 + slope * slope)), 2.0)) * step(0.3 * pt, ampPx);
    float fill = smoothstep(0.0, pt, dxc) * smoothstep(ampPx + 0.5 * pt, ampPx - 0.5 * pt, dxc);
    c = mix(c, c * 0.35 + pingC * 0.10 * dim, fill * 0.8);
    c += pingC * tr * (0.6 + 1.2 * live) * dim;
    c = mix(c, pingC * (0.45 + 0.9 * live + 2.5 * pulse) * dim, pl * 0.92);
    c += pingC * (0.04 + 0.3 * pulse) * exp(-abs(dxc) / (4.0 * pt)) * dim * 0.35;
    float2 fp = float2(dxc + 1.5 * pt, yy * hh) / pt;        // fish body, nose at the ping line
    float2 q = abs(fp) - float2(4.5, 1.6) + 1.6;
    float sdf = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - 1.6;
    float body = 1 - smoothstep(-0.5, 0.5, sdf);
    c = mix(c, float3(1.5, 1.35, 1.0) * dim, body);
    c += pingC * 0.18 * exp(-max(sdf, 0.0) / 2.0) * (1 - body) * dim;

    // hover: range marker where the pointer is
    float mk = exp(-pow((px.x - u.mouseX) / (0.6 * pt), 2.0)) * step(0.5, fract(px.y / (4.0 * pt))) * u.hover;
    c += float3(0.9, 0.6, 0.25) * mk * 0.6;

    // ---- light mode: ink chart on cream paper, the survey as a thermal print (strong returns print dark)
    if (dark < 0.5) {
        float3 cream = float3(0.86, 0.83, 0.72), toner = mix(float3(0.035, 0.030, 0.028), float3(0.02, 0.06, 0.08), saturate(0.5 + 0.5 * tint) * 0.6);
        float dens = saturate((0.13 + 1.55 * pow(v, 1.15)) * inBed + haze * 0.12 * spk + edge * 0.95);
        float3 recL = mix(cream, toner, dens);
        float3 inkL = float3(0.03, 0.20, 0.32);
        float amt = u.p3 * M * flare + 3.0 * Mh;
        float3 chL = mix(cream, float3(0.55, 0.70, 0.74), saturate(band * 0.55 + 0.10 * amt) * inBed);
        chL = mix(chL, inkL, saturate(cl * (0.5 + 0.5 * heavy) * (1 + 0.5 * amt)) * inBed);
        chL = mix(chL, inkL, rsym * inBed * 0.9);
        chL = mix(chL, inkL, saturate(0.9 * outl + 0.7 * dotl));
        recL = mix(recL, toner, oc * 0.9); chL = mix(chL, inkL, oc * 0.9);
        c = mix(chL, recL, shown);
        c = mix(c, inkL, saturate(front * 0.12) * inBed);
        float3 red = hotCol(u);
        c = mix(c, mix(float3(0.05, 0.03, 0.02), red, saturate(1.5 * live + pulse)), pl * 0.95 * dim);
        c = mix(c, cream * 0.97, fill * 0.85); c = mix(c, red, saturate(tr));
        c = mix(c, red * 0.9, body);
        c = mix(c, red, mk * 0.8);
    }
    return float4(c, 1);
}
