// Raked Ink: closed-form marbling. Everything visible is a pure function of the track and the clock;
// the only state is a bake signature and the eased pause clock.
struct Tine { float x, z, up, down; float time, strength, soft, len; };   // z: comb pull; up, down: plume
struct Drop { float x, y, r, time; float colour, seed, rings, now; };   // now: the radius it has grown to

inline float bakeSig(constant U& u) { return u.w + u.h * 0.37 + u.p0 * 91.7 + u.p1 * 53.1 + u.p2 * 37.3 + u.p3 * 17.9 + u.p5 * 29.3 + u.scale * 5.7 + u.fineCount * 0.001 + 1; }
inline float lens(float level) { return 0.05 + 0.87 * pow(saturate(level), 0.8); }   // loudness to half-height

kernel void seal(constant U& u [[buffer(0)]], const device float* live [[buffer(1)]], device float4* st [[buffer(8)]]) {
    // the needle rides on the low end: kicks push it up, it falls back through the slow mean
    float e = u.bass * 0.8 + u.onset * 0.6;
    st[2].z = mix(st[2].z, e, 1 - exp(-u.dt * 1.5));
    float m = clamp((st[2].z - e) * 2.4, -1.0, 1.0) * u.playing;
    st[2].x = mix(st[2].x, m, 1 - exp(-u.dt * 26)); st[2].y = mix(st[2].y, st[2].x, 1 - exp(-u.dt * 6));
    st[0].x = bakeSig(u);
    // how strongly each ribbon's own frequency band sounds right now
    for (int b = 0; b < 8; ++b) {
        float level = 0; for (int k = 0; k < 6; ++k) level += live[b * 58 + 26 + k * 10] / 6;
        st[3 + b / 4][b % 4] = smoothstep(0.2, 0.85, level);
    }
}

// 1. Spectrum pooled into 8 ink groups per column
kernel void poolBands(constant U& u [[buffer(0)]], const device float4* st [[buffer(8)]], texture2d<float> spec [[texture(1)]],
                      texture2d<float, access::write> raw [[texture(8)]], uint2 g [[thread_position_in_grid]]) {
    if (st[0].x == bakeSig(u) || g.y > 1) return;
    float4 e = 0;
    for (int k = 0; k < 4; ++k) {
        int b = int(g.y) * 4 + k;
        for (int r = 0; r < 15; ++r) { float s = spec.read(uint2(g.x, 3 + b * 15 + r)).x; e[k] += s * s; }
    }
    raw.write(sqrt(e / 15), g);
}

// 2. Smoothed along the track, stacked from the centre outwards. Rows 0,1 = left half, 2,3 = right half
kernel void stackBands(constant U& u [[buffer(0)]], const device float4* st [[buffer(8)]], texture2d<float> track [[texture(0)]],
                       texture2d<float> raw [[texture(8)]], texture2d<float, access::write> outT [[texture(9)]], uint2 g [[thread_position_in_grid]]) {
    if (st[0].x == bakeSig(u)) return;
    float sig = 5.0 * 4096 / u.w * u.scale * 0.5;
    int R = int(ceil(sig * 2.5));
    float4 a = 0, b = 0; float n = 0, rms = 0, wide = 0, m = 0;
    int ch = g.y < 2 ? 0 : 1;
    for (int i = -R; i <= R; ++i) {
        int x = clamp(int(g.x) + i, 0, 4095);
        float w = exp(-0.5 * float(i * i) / (sig * sig)), w2 = exp(-0.9 * float(i * i) / (sig * sig));
        a += w * raw.read(uint2(x, 0)); b += w * raw.read(uint2(x, 1)); n += w;
        float4 t = track.read(uint2(x, ch));
        rms += w2 * t.z; m += w2;
        wide += w * track.read(uint2(x, 5)).x;
    }
    a /= n; b /= n; rms /= m; wide /= n;
    float E = u.p5 * (lens(rms / st[0].z));
    a = pow(a, 1.7) + 0.02; b = pow(b, 1.7) + 0.02;
    float tot = dot(a, float4(1)) + dot(b, float4(1));
    a *= E / tot; b *= E / tot;
    float4 ca = float4(a.x, a.x + a.y, a.x + a.y + a.z, dot(a, float4(1)));
    float4 cb = ca.w + float4(b.x, b.x + b.y, b.x + b.y + b.z, dot(b, float4(1)));
    outT.write((g.y & 1) ? cb : ca, g);
}

inline float s0(float o, float thr) { return saturate((o - thr) / (1 - thr)); }

// punch: how much the level really jumps at a hit
inline float punchAt(constant U& u, const device float4* feat, int i, int N) {
    int K = fineFrames(u, 6);
    float before = 0, after = 0;
    for (int k = 1; k <= K; ++k) { before += dot(feat[max(i - k, 0)].xyz, float3(1)); after += dot(feat[min(i + k - 1, N - 1)].xyz, float3(1)); }
    return saturate((after - before) / K * 1.6);
}

// The hits, collected by one thread per block of fine frames, each block's in order from its own place on.
// at: the fine frame, negative when a stronger hit is near, 0 behind the last hit of a block
struct Hit { float punch; int at; };
constant int BLOCK = 256;
kernel void findHits(constant U& u [[buffer(0)]], const device float4* feat [[buffer(4)]], const device float4* st [[buffer(8)]], device Hit* hits [[buffer(9)]],
                     uint id [[thread_position_in_grid]]) {
    int N = int(u.fineCount), first = int(id) * BLOCK, n = first;
    if (st[0].x == bakeSig(u) || first >= N) return;
    float px = u.scale * 0.5, thr = u.p2 * 0.5;
    int R = max(fineFrames(u, 6), int(6.5 * px / u.w * N));
    for (int i = max(first, 1); i < min(first + BLOCK, N - 1); ++i) {
        float o = feat[i].w;
        if (o < thr || o < feat[i - 1].w || o <= feat[i + 1].w) continue;     // at most every second frame passes
        bool top = true;
        for (int k = max(0, i - R); k <= min(N - 1, i + R) && top; ++k) top = feat[k].w < o || k == i || (feat[k].w == o && k > i);
        hits[n].punch = punchAt(u, feat, i, N); hits[n++].at = top ? i : -i;
    }
    hits[n].at = 0;
}

// 3. One serial scan over the hits: which become tines, which tonal moments become drops
kernel void findTines(constant U& u [[buffer(0)]], const device float4* feat [[buffer(4)]], device float4* st [[buffer(8)]],
                      device Tine* tn [[buffer(9)]], device uint* start [[buffer(10)]], device Drop* dr [[buffer(11)]], const device Hit* hits [[buffer(12)]],
                      texture2d<float> track [[texture(0)]]) {
    // pause clock: settles the ink while the song time stands still
    st[1].x = u.playing > 0.5 ? st[1].x * exp(-u.dt * 4) : min(st[1].x + u.dt, 4.0);
    st[1].y = st[0].x == 0 ? u.playing : mix(st[1].y, u.playing, 1 - exp(-u.dt * 5));
    if (st[0].x == bakeSig(u)) return;
    float top99 = 0.02;                                        // loudest smoothed level: the lens is scaled to it
    for (int x = 4; x < 4092; x += 2) { float m = 0; for (int k = -4; k <= 4; k += 2) m += max(track.read(uint2(x + k, 0)).z, track.read(uint2(x + k, 1)).z); top99 = max(top99, m / 5); }
    st[0].z = top99;
    int N = int(u.fineCount), n = 0;
    float px = u.scale * 0.5;                                  // design unit: one pixel at 2x
    float thr = u.p2 * 0.5;
    // Onsets are normalised per track, so ambient music has as many as techno. What differs is whether the level jumps with them.
    float drive = 0, all = 0;
    for (int b = 0; b < N; b += BLOCK) for (int k = b; k < b + BLOCK && hits[k].at != 0; ++k) { drive += hits[k].punch; ++all; }
    drive = smoothstep(0.28, 0.58, drive / max(all, 1.0)); st[0].w = drive;
    for (int b = 0; b < N; b += BLOCK) for (int k = b; k < b + BLOCK && hits[k].at != 0 && n < 1023; ++k) {
        int i = hits[k].at;
        if (i < 0) continue;
        float o = feat[i].w, fx = float(i) / N;
        float lvl = 0; for (int k = -3; k <= 3; ++k) lvl += trackRow(track, fx + k * 4.0 * px / u.w, 0).z / 7;
        float punch = hits[k].punch;
        float s = s0(o, thr), bite = smoothstep(0.05, 0.7, punch) * (0.4 + 0.6 * s);
        if (bite < 0.03 || (n > 0 && fx * u.w - tn[n - 1].x < px * mix(mix(52, 30, drive), mix(26, 11, drive), saturate(bite * 2)))) continue;   // soft hits need room
        int rule = int(round(trackRow(track, fx, 4).w * 64)) % 3;
        float sgn = rule == 1 ? 1 : rule == 2 ? ((n % 4) < 2 ? 1 : -1) : ((n & 1) ? 1 : -1);   // nonpareil pulls one way only
        Tine t; t.x = fx * u.w; t.z = sgn; t.up = t.down = 0; t.time = i / u.fineRate; t.strength = bite;
        t.soft = max(1 - smoothstep(0.08, 0.45, punch), 0.9 * (1 - drive)); t.len = u.p5 * lens(lvl / top99) * u.h * 0.5;   // for now: ink height here
        tn[n++] = t;
    }
    st[0].y = n;
    // second look, with the neighbours known: a crowd becomes a fine comb, and only the hit that leads its crowd throws a plume
    for (int i = 0; i < n; ++i) {
        float crowd = 0, lead = 1, R1 = 90 * px;
        for (int k = i - 1; k >= 0 && tn[i].x - tn[k].x < R1; --k) { crowd += 1 - (tn[i].x - tn[k].x) / R1; if (tn[k].strength >= tn[i].strength) lead = 0; }
        for (int k = i + 1; k < n && tn[k].x - tn[i].x < R1; ++k) { crowd += 1 - (tn[k].x - tn[i].x) / R1; if (tn[k].strength > tn[i].strength) lead = 0; }
        float E = tn[i].len, b = tn[i].strength, h = hash1(uint(i) * 7u + 3u);
        tn[i].z *= u.p0 * E * (0.10 + 0.9 * b) * (0.75 + 0.5 * h) * mix(1.6, 2.4, drive) / (1 + 0.16 * crowd);
        float pl = lead * smoothstep(0.12, 0.6, b) * u.p0 * E * 0.5;
        tn[i].up = pl * (h < 0.5 ? 1.0 : 0.4); tn[i].down = pl * (h < 0.5 ? 0.4 : 1.0);
        tn[i].len = px * mix(13, 6, saturate(u.p1 * 0.6 + 0.05 * crowd));
    }
    int j = 0;
    for (int x = 0; x < 8192; ++x) { while (j < n && tn[j].x < x - 72 * px) ++j; start[x] = j; }
    // drops: at most one per 64 px tile, on the most tonal, strongest moment in it
    float tile = 64 * px;
    for (int c = 0; c < 512; ++c) {
        Drop d; d.x = 0; d.y = 0; d.r = 0; d.time = 0; d.colour = 0; d.seed = 0; d.rings = 0; d.now = 0;
        if (c * tile < u.w) {
            float best = 0; float bx = 0;
            for (int k = 0; k < 16; ++k) {
                float x = (c + 0.15 + 0.7 * k / 15.0) * tile / u.w;
                float v = (0.3 + trackRow(track, x, 4).z) * (0.3 + trackRow(track, x, 3).x) * (0.3 + trackRow(track, x, 2).w);
                if (v > best) { best = v; bx = x; }
            }
            float h = hash1(uint(c) * 31u + 5u);
            float loud = trackRow(track, bx, 5).x;
            if (h < u.p3 * 1.3 * saturate(best * 5)) {
                float2 q = hash2(uint(c) * 97u + 11u);
                float E = u.h * 0.5 * u.p5 * lens(trackRow(track, bx, 0).z / top99);
                d.r = min(px * mix(7, 15, q.y) * mix(0.75, 1.0, loud) * mix(0.45, 1.0, min(u.h / (260 * px), 1.0)), 0.42 * E);
                d.x = bx * u.w; d.y = (q.x < 0.5 ? -1 : 1) * (0.15 + 0.6 * abs(2 * q.x - 1)) * E; d.time = bx * u.dur;
                if (d.r < 3.5 * px) d.r = 0;
                float4 kh = trackRow(track, bx, 4);
                d.colour = fract(atan2(kh.y, kh.x) / 6.2831853 + 1); d.seed = h; d.rings = 2 + floor(3 * hash1(uint(c) + 900u));
            }
        }
        dr[c] = d;
    }
}

// How far a hit at song time `time` has been dragged: 0 clean, 1 settled. Seeks run the same map as one stroke.
inline float strokeS(float a, float rate) { return a <= 0 ? 0 : 1 - exp(-a * rate) * cos(a * 8); }
inline float developed(float time, constant U& u, float extra, bool bounce) {
    float land = u.t - (u.playing > 0.5 ? u.sinceSeek : 0), from = u.seekFrom * u.dur;
    float age = u.t + extra - time;
    if (time > u.t) age = -1;
    bool back = false;
    if (u.sinceSeek < 3 && from >= 0) {
        if (from < land && time > from && time < land) age = min(age, u.sinceSeek - 0.45 * (time - from) / max(land - from, 0.01));
        if (from > land && time > u.t && time < from) { back = true; age = u.sinceSeek - 0.45 * (from - time) / max(from - land, 0.01); }
    }
    float s = bounce ? strokeS(age, 3.4) : saturate(1 - exp(-max(age, 0.0) * 7));
    return back ? 1 - s : s;
}

// 4. How far each stone has spread
kernel void growDrops(constant U& u [[buffer(0)]], const device float4* st [[buffer(8)]], device Drop* dr [[buffer(9)]], uint i [[thread_position_in_grid]]) {
    float grow = dr[i].r > 0 ? developed(dr[i].time, u, st[1].x, true) : 0;
    dr[i].now = grow > 0 ? dr[i].r * sqrt(grow) : 0;
}

// 5. Sum of all tines per pixel column
kernel void displace(constant U& u [[buffer(0)]], const device float4* feat [[buffer(4)]], const device float4* st [[buffer(8)]], const device Tine* tn [[buffer(9)]],
                     const device uint* start [[buffer(10)]], texture2d<float> track [[texture(0)]], texture2d<float, access::write> outT [[texture(8)]], uint2 g [[thread_position_in_grid]]) {
    float px = u.scale * 0.5, x = float(g.x) + 0.5, cur = u.pos * u.w;
    if (g.y == 0) {
        float3 D = 0; float near = 0;
        int n = int(st[0].y);
        for (int j = start[min(g.x, 8191u)]; j < n; ++j) {
            Tine t = tn[j];
            float d = x - t.x;
            if (d < -72 * px) break;
            float s = developed(t.time, u, st[1].x, true);
            if (s == 0) continue;
            float tip = 3.5 * px, ad = sqrt(d * d + tip * tip) - tip, sw = d / (24 * px);
            float w = mix(exp(-ad / t.len), exp(-sw * sw), t.soft) * s;          // struck hits: rounded needle; soft ones: a slow swell
            D.x += t.z * (w - s * exp(-d * d / (900 * px * px)) * mix(t.len / (26.6 * px), 0.35, t.soft)); near += w;   // the wide bell takes the mean back out: no drift
            D.yz += exp(-ad / (7 * px)) * s * float2(t.up, t.down);
        }
        D.x /= 1 + 0.35 * near;
        // fresh ink is still loose: the last hits keep swinging with the low end
        D *= 1 + (x < cur ? 0.9 * exp((x - cur) / (170 * px)) : 0.0) * clamp(-st[2].x, -0.5, 1.0);
        float prog = developed(x / u.w * u.dur, u, st[1].x, false);
        if (u.sinceSeek > 3 || x > cur) prog *= x < cur ? smoothstep(0.0, 34 * px, cur - x) : 1;
        outT.write(float4(D.xy, prog, D.z), g);
    } else if (g.y == 1) {
        // the bath carries the last second of low end outwards from the stylus
        float d = abs(x - cur), delay = d / (u.w / 2.4);
        float env = exp(-delay * 0.9) * smoothstep(0.0, 6 * px, d) * st[1].y;
        float h = 0;
        float ft = max((u.t - delay) * u.fineRate, 0.0), fi = floor(ft), wsum = 0, wide = max(1.7 * fineStep(u), 0.8);
        for (int k = -3; k <= 4; ++k) {                        // smooth in time, or the wave shows the steps of the frames
            float4 f = feat[clamp(int(fi) + k, 0, int(u.fineCount) - 1)];
            float q = (fi + k + 0.5 - ft) / wide, w = exp(-q * q);
            h += w * f.w * (0.35 + 0.65 * f.x); wsum += w;
        }
        h *= u.t > delay ? 1 / wsum : 0;
        // comb rule per section kind, eased over the section border: coarse, nonpareil, bouquet
        float3 rule = 0;
        for (int k = -4; k <= 4; ++k) { int kd = int(round(track.read(uint2(clamp(int((x + k * 8 * px) / u.w * 4096), 0, 4095), 4)).w * 64)) % 3; rule[kd] += 1.0 / 9; }
        outT.write(float4(mix(0.35, 1.1, st[0].w) * tanh(2.6 * h) * env, rule), g);
    } else {
        // section tints, eased over 60 px
        float2 tw = 0; float n = 0;
        for (int k = -8; k <= 8; ++k) {
            int kd = int(round(track.read(uint2(clamp(int((x + k * 7 * px) / u.w * 4096), 0, 4095), 4)).w * 64));
            float w = 1 + cos(k * 0.349); tw += w * float2(kd & 1, (kd >> 1) & 1); n += w;
        }
        outT.write(float4(tw / n, 0, 0), g);
    }
}

// ---- pigments, linear light ----
inline float3 srgb(float r, float g, float b) { return pow(float3(r, g, b) / 255, float3(2.2)); }

constant float3 kSets[4][6] = {   // indigo, madder, ochre, bone, tint a, tint b (sRGB, 0..255)
    { float3(30, 58, 112), float3(168, 44, 40), float3(210, 148, 60), float3(240, 229, 205), float3(94, 150, 140), float3(206, 122, 96) },
    { float3(28, 78, 98), float3(150, 38, 62), float3(222, 172, 92), float3(238, 232, 216), float3(118, 146, 104), float3(196, 138, 128) },
    { float3(48, 50, 92), float3(196, 82, 40), float3(196, 160, 84), float3(236, 226, 208), float3(72, 120, 146), float3(160, 72, 78) },
    { float3(40, 44, 52), float3(142, 34, 34), float3(178, 142, 82), float3(238, 232, 220), float3(108, 116, 122), float3(178, 168, 148) } };
inline float3 pig(int set, int k) { float3 c = kSets[set][k]; return srgb(c.x, c.y, c.z); }

struct Src { float2 p; float4 drop; };   // drop: colour id, ring coordinate, depth px inside, present

// one pass of a horizontal comb with rounded pins: alternating pull, spacing breathing along the sheet
inline float combWave(float y, float period) { return sin(y * 6.2831853 / period + 0.9 * sin(y * 1.7 / period)); }

fragment float4 marble(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float4* st [[buffer(8)]], const device Drop* dr [[buffer(9)]],
                       texture2d<float> track [[texture(0)]], texture2d<float> bands [[texture(8)]], texture2d<float> disp [[texture(9)]]) {
    float px = u.scale * 0.5, H = u.h * 0.5, cur = u.pos * u.w;
    float2 P = in.position.xy;
    float rows = disp.get_height();
    // waves leave the stylus as rings, so their fronts are arcs near it and slightly uneven far out
    float wx = P.x - cur, side0 = wx < 0 ? -1 : 1;
    float wd = length(float2(wx, 1.5 * (P.y - H))) + 26 * px * (noise(float2(P.y / (60 * px), P.x / (400 * px))) - 0.5) * smoothstep(0.0, 200 * px, abs(wx));
    float X = cur + side0 * max(wd, 0.0);
    float4 aux = disp.sample(smp, float2(X / u.w, 1.5 / rows));
    aux.yzw = disp.sample(smp, float2(P.x / u.w, 1.5 / rows)).yzw;
    float ripR = disp.sample(smp, float2((X + 6 * px) / u.w, 1.5 / rows)).x, ripL = disp.sample(smp, float2((X - 6 * px) / u.w, 1.5 / rows)).x;
    float slopeX = (ripR - ripL) * 2 * clamp(u.w / (4000 * px), 0.3, 1.5);
    float lineC = 0;
    const float2 off[4] = { float2(-.125, -.375), float2(.375, -.125), float2(.125, .375), float2(-.375, .125) };
    float tile = 64 * px;
    Src s[4];
    float ks = u.h / (260 * px);                    // smaller strips get a finer comb
    float per = 46 * px * mix(0.6, 1.0, ks);
    float wob = 40 * px * (noise(float2(P.x / (170 * px), 3.7)) - 0.5);
    for (int i = 0; i < 4; ++i) {
        float2 q = P + off[i];
        q.y -= H; q.y += aux.x * 10 * px * ks;
        if (u.sinceSeek < 1.0) {                                // touch-down: a real ring wave that lenses the ink
            float2 v = float2(q.x - cur, q.y); float L = length(v) + 0.01, rr = (L - u.sinceSeek * 330 * px) / (13 * px);
            q -= v / L * (rr * exp(-rr * rr)) * 17 * px * ks * (1 - u.sinceSeek);
        }
        // stones lie on top of the combed sheet: they fall last, so they are undone first
        s[i].drop = 0;
        int c0 = int(floor(q.x / tile));
        for (int c = min(c0 + 1, 511); c >= max(c0 - 1, 0); --c) {
            Drop d = dr[c];
            float r = d.now;
            if (r <= 0) continue;
            float2 v = q - float2(d.x, d.y); float L = length(v);
            if (L < r) { s[i].drop = float4(d.colour, L / r * d.rings, (r - L), 1 + d.rings); break; }
            float fall = saturate(1 - L / tile); float r2 = r * r * fall * fall * (3 - 2 * fall);
            q = float2(d.x, d.y) + v * sqrt(max(0.0, 1 - r2 / (L * L)));
        }
        float E = max(bands.sample(smp, float2(q.x / u.w, q.y < 0 ? 0.375 : 0.875)).w * H, 1.0);
        float ar = abs(q.y) / E;
        if (s[i].drop.w < 0.5) lineC += saturate(1 - abs(abs(q.y) - E + 0.5 * px) / (1.1 * px)) * 0.25;
        // the sheet is held at the outline: inside it the ink is combed freely, the outline itself stays where the loudness is
        float hold = ar < 1 ? 1 - ar * ar : 0.45 * (1 - exp((1 - ar) * 1.2));
        float pr = disp.sample(smp, float2(q.x / u.w, 0.5 / rows)).z * hold;
        float yc = q.y + wob;
        float hx = u.p4 * (combWave(yc, per) * (aux.y + 0.4 * aux.w) + 0.55 * combWave(yc, per * 0.55) * aux.z
               + aux.w * 0.7 * sin(yc / (15 * px) + 2.2 * sin(q.x / (70 * px)))) + 2.5 * sin(yc / (19 * px) + q.x / (90 * px) + u.time * 0.5);
        q.x -= pr * px * 6 * tanh(hx / 6);
        float4 D = disp.sample(smp, float2(q.x / u.w, 0.5 / rows));
        float hd = (q.x - u.mouseX) / (13 * px);
        q.y -= u.hover * (u.mouseY - H) * 0.45 * exp(-(sqrt(hd * hd + 0.1) - 0.316));
        D.xyw *= 1 + 0.7 * aux.x;                                 // a passing wave swings the whole comb
        float lim = 0.42 * E;                                    // both limits together keep the map free of folds
        float pl = 0.36 * E * tanh((q.y < 0 ? D.y : D.w) / (0.36 * E)) * smoothstep(0.0, 1.0, ar);
        q.y -= lim * tanh(D.x / lim) * hold + (q.y < 0 ? -pl : pl);
        s[i].p = q;
    }
    float2 gradY = 0; float ndrop = 0, dropRings = 0;
    for (int i = 0; i < 4; ++i) if (s[i].drop.w > 0.5) dropRings = s[i].drop.w - 1;
    for (int i = 0; i < 4; ++i) { gradY += s[i].p.y * off[i] / 0.3125; ndrop += s[i].drop.w > 0.5 ? 1 : 0; }
    if (ndrop > 0.5) gradY = float2(0, 1);
    float2 mid = (s[0].p + s[1].p + s[2].p + s[3].p) * 0.25;
    float bx = mid.x / u.w; int half0 = mid.y < 0 ? 0 : 2;
    float4 ca = bands.sample(smp, float2(bx, (half0 + 0.5) / 4)), cb = bands.sample(smp, float2(bx, (half0 + 1.5) / 4));
    float edge[9] = { 0, ca.x * H, ca.y * H, ca.z * H, ca.w * H, cb.x * H, cb.y * H, cb.z * H, cb.w * H };

    int set = clamp(int(u.p7 + 0.5), 0, 3);
    float2 tw = disp.sample(smp, float2(bx, 2.5 / rows)).xy;
    bool dark = u.dark > 0.5;
    float3 ind = pig(set, 0), mad = pig(set, 1), och = pig(set, 2), bone = pig(set, 3), ta = pig(set, 4), tb = pig(set, 5);
    float3 black = srgb(18, 19, 24), tint = mix(ta, tb, tw.x), tint2 = mix(ind * 1.6, ta, tw.y);
    float3 ground = dark ? srgb(13, 16, 25) : srgb(243, 235, 217);
    float3 cm[8] = { mad, ind, bone, black, och, tint, ind, bone };
    float3 cl[8] = { bone, och, mad, bone, black, bone, black, ind };
    if (!dark) { cm[7] = ind; cm[6] = tint2; }

    // every ribbon is a frequency band, so it lights up with that band's sound right now
    float glow[8];
    for (int b = 0; b < 8; ++b) {
        float a = st[3 + b / 4][b % 4] * st[1].y * exp(-abs(P.x - cur) / (2200 * px));
        glow[b] = mix(1.0, dark ? 0.72 + 1.0 * a : 0.9 + 0.5 * a, st[1].y);
    }
    float gEdge[13]; gEdge[0] = edge[8];
    for (int b = 0; b < 12; ++b) gEdge[b + 1] = gEdge[b] + px * max(ks, 0.75) * (9 + 13 * hash1(uint(b) * 13u + 3u));
    float3 gm[4], gl[3];
    if (dark) { gm[0] = black * 0.5; gm[1] = ind * 0.22; gm[2] = black * 0.8; gm[3] = mix(ind, ta, 0.5) * 0.09; gl[0] = och * 0.26; gl[1] = ind * 0.6; gl[2] = bone * 0.07; }
    else { gm[0] = ground; gm[1] = mix(ground, ta, 0.22); gm[2] = ground * 0.97; gm[3] = mix(ground, och, 0.25); gl[0] = mix(ground, ind, 0.55); gl[1] = mix(ground, mad, 0.4); gl[2] = mix(ground, ta, 0.6); }

    float e8r = bands.sample(smp, float2((mid.x + 1) / u.w, (half0 + 1.5) / 4)).w * H, e8l = bands.sample(smp, float2((mid.x - 1) / u.w, (half0 + 1.5) / 4)).w * H;
    float es = (e8r - e8l) * 0.5;                              // slope of the envelope itself, shared by the stack in proportion
    float rel = min(abs(mid.y) / max(edge[8], 1.0), 1.0), sg = mid.y < 0 ? -1 : 1;
    float gxT = gradY.x * sg - es * rel;
    float width = max(0.55 * (abs(gxT) + abs(gradY.y)), 0.5);
    float3 col = 0; float lineCov = 0;
    for (int i = 0; i < 4; ++i) {
        if (s[i].drop.w > 0.5) {
            int ring = int(s[i].drop.y);
            int hue = int(s[i].drop.x * 5.99);
            float3 a = hue == 0 ? mad : hue == 1 ? och : hue == 2 ? ta : hue == 3 ? ind : hue == 4 ? tb : och;
            float3 inner = (ring & 1) ? a : bone, outer = ((ring + 1) & 1) ? a : bone;
            inner = mix(inner, outer, smoothstep(0.86, 1.0, fract(s[i].drop.y)) * step(float(ring) + 1.5, dropRings));
            col += mix(black, inner, smoothstep(1.0 * px, 2.2 * px, s[i].drop.z)); continue;
        }
        float y = abs(s[i].p.y) - es * rel * (s[i].p.x - mid.x), lo = y - width * 0.5, hi = y + width * 0.5;
        float3 c = 0; float used = 0;
        for (int b = 0; b < 8; ++b) {
            float e0 = edge[b], e1 = edge[b + 1], e2 = e1 - min(1.6 * px, (e1 - e0) * 0.3);
            float w0 = max(0.0, min(hi, e2) - max(lo, e0)), w1 = max(0.0, min(hi, e1) - max(lo, e2));
            c += (cm[b] * w0 + cl[b] * w1) * glow[b]; used += w0 + w1; lineCov += w1 / width;
        }
        if (hi > edge[8]) for (int b = 0; b < 12; ++b) {
            float e0 = gEdge[b], e1 = gEdge[b + 1], e2 = e1 - 1.3 * px;
            if (e0 > hi) break;
            float w0 = max(0.0, min(hi, e2) - max(lo, e0)), w1 = max(0.0, min(hi, e1) - max(lo, e2));
            c += gm[b % 4] * w0 + gl[b % 3] * w1; used += w0 + w1;
        }
        float below = max(0.0, min(hi, 0.0) - lo);     // the part of the footprint across the centre line
        c += cm[0] * below; used += below;
        c += ground * max(0.0, width - used);
        col += c / width;
    }
    col *= 0.25;
    float prog = disp.sample(smp, float2(P.x / u.w, 0.5 / rows)).z;
    float3 washed = mix(ground, col, dark ? 0.38 : 0.78);
    col = mix(washed, col, prog);
    col = mix(col, dark ? bone * 1.05 : black, lineC * prog * 0.9);        // the true outline, never pulled

    // wet surface: every ribbon is a slightly domed film, the bath has a slow swell and carries the ripples
    float ay = abs(mid.y), side = mid.y < 0 ? -1 : 1, best = 1e3, sgnE = 0;
    for (int b = 1; b < 9; ++b) { float d = ay - edge[b]; if (abs(d) < abs(best)) { best = d; } }
    for (int b = 1; b < 12; ++b) { float d = ay - gEdge[b]; if (abs(d) < abs(best)) { best = d; } }
    float gl2 = max(length(gradY), 0.2); float pd = best / gl2;             // px to the nearest ink border
    sgnE = best > 0 ? 1 : -1;
    float2 nrm = gradY / gl2 * side * sgnE * -(0.75 * exp(-abs(pd) / (1.8 * px)) + 0.6 * exp(-abs(pd) / (6.5 * px))) * smoothstep(0.0, 1.0 * px, abs(pd)) * (1 - ndrop * 0.25);
    nrm *= (ay > edge[8] ? 0.5 : 1.0) / (1 + pow(gl2 / 3.2, 2.0));       // no relief on ribbons squeezed to a hair
    float drift = u.time * 0.05;
    float2 sp = float2(P.x / (210 * px), P.y / (120 * px));
    float sw = noise(sp + float2(drift, 0)), swx = noise(sp + float2(drift + 0.05, 0)) - sw, swy = noise(sp + float2(drift, 0.05)) - sw;
    float2 N2 = nrm * 0.8 + float2(swx, swy) * 1.4 + float2(slopeX * 1.6, 0);
    float lit = dot(N2, normalize(float2(-0.45, -0.9)));
    float yN = P.y / u.h * 2 - 1, dc = abs(P.x - cur);
    float lamp = 0.45 + 0.55 * exp(-dc / (420 * px));                      // the light hangs over the stylus
    float wet = u.p6 * 2 * (0.35 + 0.65 * prog);
    col *= max(0.25, 1 + 0.75 * wet * lit);
    float sl = noise(float2(P.x / (420 * px) + drift, 1.5)) - 0.5;
    float refl = yN + 0.60 + sl * 0.45 + (sw - 0.5) * 0.12 + nrm.y * 0.05 + slopeX * 0.45 + aux.x * 0.10;
    float win = smoothstep(0.028, 0.012, abs(refl)) + 0.45 * smoothstep(0.012, 0.004, abs(refl - 0.055)) + 0.35 * exp(-refl * refl * 60) ;
    win *= smoothstep(0.25, 0.6, noise(float2(P.x / (260 * px) - drift * 1.7, 9.1)));
    col += wet * lamp * win * (dark ? 0.10 : 0.12) * float3(0.92, 0.96, 1.0) * (dark ? 0.07 + 2.2 * sqrt(max(col, 0.0)) : 0.35 + sqrt(max(col, 0.0)));
    float glint = pow(saturate(lit * 1.35 + 0.3 * slopeX), 6);
    float crest = smoothstep(0.03, 0.22, -slopeX * sign(P.x - cur));          // the lit face of a wave on its way out
    col += u.p6 * 2 * crest * (dark ? 0.012 + 1.1 * col : 0.25 * (1 - col)) * float3(0.95, 0.98, 1.0);
    col += wet * lamp * glint * (dark ? 0.9 : 0.5) * (0.05 + col) * (0.4 + 1.6 * smoothstep(0.35, 0.8, noise(P / (60 * px) + drift * 3)));

    col *= 0.965 + 0.07 * hash1(P);
    // the stylus: hairline, pin, meniscus, and a thread of fresh ink in the colour of the key
    float land = smoothstep(0.0, 0.35, u.sinceSeek), dx = P.x - cur, ax = abs(dx);
    float pinY = H + st[2].x * 0.35 * H * land;
    float thY = H + mix(st[2].x, st[2].y, saturate(-dx / (46 * px))) * 0.35 * H * land;
    float4 kh = trackRow(track, u.pos, 4);
    float3 fresh = mix(och, mix(mad, ta, 0.5 + 0.5 * kh.x), 0.35) * (dark ? 1.5 : 1.0);
    if (dx < 0) { float tw = 1.8 * px * saturate(1 + dx / (46 * px)); col = mix(col, fresh, smoothstep(tw + 0.6, tw - 0.6, abs(P.y - thY)) * step(0.05, tw) * land); }
    float dent = smoothstep(5.5 * px, 2.2 * px, ax);           // the bath bends down to the needle
    col = mix(col, dark ? ground * 0.25 : float3(1.0, 0.98, 0.93), 0.85 * dent);
    float rp = length(float2(dx, P.y - pinY));
    float R0 = 5.5 * px * land * mix(0.75, 1.0, ks), men = R0 + 5 * px;
    col = mix(col, dark ? ground * 0.2 : float3(1.0, 0.98, 0.93), 0.9 * smoothstep(men, men - 1.5, rp) * land);
    float ring = smoothstep(1.3 * px, 0.3 * px, abs(rp - men));
    col += ring * land * (dark ? 0.5 : 0.0) * saturate(0.3 - (P.y - pinY) / men) * bone;
    float3 pinc = dark ? float3(1.25, 1.2, 1.1) : float3(0.03, 0.03, 0.045);
    col = mix(col, pinc, smoothstep(2.1 * px, 1.2 * px, ax));
    float ball = smoothstep(R0 + 0.6, R0 - 0.6, rp);
    float2 bn = float2(dx, P.y - pinY) / max(R0, 1.0);
    float3 steel = mix(dark ? float3(0.75, 0.72, 0.66) : mad, dark ? float3(1.6) : bone, smoothstep(0.55, 0.15, length(bn + float2(0.3, 0.35))));
    steel *= 1 - 0.55 * saturate(dot(bn, float2(0.6, 0.7)));
    col = mix(col, steel, ball * step(0.5, R0));
    col = mix(col, pinc, u.hover * 0.45 * smoothstep(1.0 * px, 0.3 * px, abs(P.x - u.mouseX)) * step(fract(P.y / (10 * px)), 0.5));
    col = max(col, 0.0);
    return float4(col / (1 + max(col - 0.8, 0.0) * 0.25), 1);
}
