// Plasmodium: physarum agents (after Jones 2010) fed by the track's spectrogram.
// Units: px = device pixel. trail = what the agents smell (full resolution); body = the trail settled over time (what is drawn).

#define EDGE_SRC 0.06
static inline float2 envRaw(texture2d<float> track, float x) {
    float4 l = trackRow(track, x, 0), r = trackRow(track, x, 1);
    return float2(0.12 * max(l.y, -l.x) + 2.0 * l.z, 0.12 * max(r.y, -r.x) + 2.0 * r.z);     // rms with a little peak
}
static inline float2 envShape(float2 e) { return min(pow(e * 4.0, float2(0.6)), float2(1)); }
static inline float2 envLR1(texture2d<float> track, float x) { return envShape(envRaw(track, x)); }
static inline float2 envLR(texture2d<float> track, float x) {       // half-height 0..1: x top (left ch), y bottom (right ch)
    return envShape((envRaw(track, x - 0.001) + envRaw(track, x - 0.0005) + envRaw(track, x) + envRaw(track, x + 0.0005) + envRaw(track, x + 0.001)) / 5.0);
}
// The envelope is baked once into a 4096x1 texture: xy = film/confinement edge (L up, R down), zw = the smoother edge the veins follow
fragment float4 bakeEnv(VOut in [[stage_in]], texture2d<float> track [[texture(0)]]) {
    float2 env = envLR(track, in.uv.x), ew = env;
    for (int k = 1; k <= 3; ++k) ew += envLR1(track, in.uv.x - 0.0011 * float(k)) + envLR1(track, in.uv.x + 0.0011 * float(k));
    return float4(env, min(env, ew / 7.0));
}
static inline float4 envT(texture2d<float> envt, float x) { return envt.sample(smp, float2(x, 0.5)); }
static inline float limitX(constant U& u) {                         // growth front, 0..1; runs across a forward seek in 0.5 s
    if (u.sinceSeek < 0.5 && u.seekFrom < u.pos) return mix(u.seekFrom, u.pos, smoothstep(0.0, 0.5, u.sinceSeek));
    return u.pos;
}
static inline float agePos(constant U& u) {                         // "now" for ageing: catches up after a seek instead of jumping
    return u.sinceSeek < 1.5 ? mix(u.seekFrom, u.pos, smoothstep(0.0, 1.5, u.sinceSeek)) : u.pos;
}
static inline float ageN(constant U& u, float x01) {                // 0 fresh .. 1 old, from seconds since heard
    float a = max(agePos(u) - x01, 0.0) * u.dur;
    float told = clamp(u.dur * 0.45, 30.0, 600.0) / max(u.p1, 0.05);
    return smoothstep(3.0 / max(u.p1, 0.05), told, a);
}
// edge veins: in loud, old places the organism keeps a vein along each envelope edge. w = how strongly (0..1)
static inline float edgeKeep(float envSide, float an) { return smoothstep(0.30, 0.55, envSide) * smoothstep(0.08, 0.40, an); }
static inline float simRate(constant U& u) { return clamp(u.dt * 60.0, 0.25, 2.0) * mix(0.2, 1.0, u.playing); }

// Flecks: at most one in each cell of a jittered grid. They never move, so each cell is worked out once: centre, radius (0: no fleck), a random number
static inline float fleckGrid(constant U& u) { return max(4.6 * u.scale, u.h / 26.0); }
kernel void bakeCells(constant U& u [[buffer(0)]], texture2d<float> track [[texture(0)]], texture2d<float> spec [[texture(1)]],
                      texture2d<float, access::write> cells [[texture(8)]], uint2 gid [[thread_position_in_grid]]) {
    float g = fleckGrid(u); float2 cell = float2(gid) - 1.0;                // the grid starts one cell outside the strip
    uint id = hashu(uint(cell.x + 8.0) * 7919u + uint(cell.y + 8.0) * 104729u + 13u);
    float3 rn = hash3(id);
    float2 c = (cell + 0.5 + (rn.xy - 0.5) * 0.85) * g;
    float x01 = c.x / u.w;
    float2 env = envLR1(track, x01);
    float dy = c.y - u.h * 0.5;
    float yn = abs(dy) / (max(dy < 0 ? env.x : env.y, 1e-3) * u.h * 0.45);
    float sp = spec.sample(smp, float2(x01, 0.07 + 0.88 * yn), level(0)).r * (1.0 + 6.0 * yn * yn + 2.0 * yn);
    float loud = trackRow(track, x01, 2).w;
    bool none = yn > 1.0 || sp * (0.5 + 1.5 * loud) < 0.10 + 0.8 * rn.z;
    float rnd = hash1(id ^ 0x5bd1e995u);
    cells.write(float4(c, none ? 0.0 : g * mix(0.30, 0.13, yn) * (0.75 + 0.5 * rnd), rnd), gid);
}
struct Fleck { float d, r, on; float2 c; float rnd; };
static Fleck fleckAt(float2 p, constant U& u, texture2d<float> cells) {
    Fleck f; f.on = 0; f.d = 1e3; f.r = 1; f.rnd = 0; f.c = p;
    int2 base = int2(floor(p / fleckGrid(u) - 0.5)) + 1, most = int2(cells.get_width(), cells.get_height()) - 1;
    float best = 1e3;
    for (int k = 0; k < 4; ++k) {
        float4 c = cells.read(uint2(clamp(base + int2(k & 1, k >> 1), int2(0), most)));
        if (c.z <= 0.0) continue;
        float d = length(p - c.xy);
        if (d - c.z < best) { best = d - c.z; f.on = 1; f.c = c.xy; f.rnd = c.w; f.r = c.z; f.d = d; }
    }
    return f;
}
// What else of the picture never changes. bands: bass, highs and all of the 12 columns around x. The sum of samples bends where x passes
// from one column to the next, so there is a texel for each such border. grain, per pixel: the agar's and the film's mottling
#define BORDERS 4097.0
fragment float4 bakeBands(VOut in [[stage_in]], texture2d<float> track [[texture(0)]]) {
    float x = floor(in.position.x) / (BORDERS - 1.0);
    float4 b = float4(0); for (int k = -6; k < 6; ++k) b += trackRow(track, x + (float(k) + 0.5) * 0.000244, 2);
    return float4(b.x, b.z, b.x + b.y + b.z + 1e-4, 0);
}
fragment float4 bakeGrain(VOut in [[stage_in]], constant U& u [[buffer(0)]]) {
    float2 p = in.uv * float2(u.w, u.h);
    return float4(fbm(p / (u.scale * 38.0), 4), fbm(p / (u.scale * 7.0), 3), 0, 0);
}

// ---- food: what the agents smell (flecks + onset cross-stripes), half resolution
fragment float4 bakeFood(VOut in [[stage_in]], constant U& u [[buffer(0)]], texture2d<float> envt [[texture(8)]], texture2d<float> cells [[texture(9)]]) {
    float2 p = in.uv * float2(u.w, u.h);
    Fleck f = fleckAt(p, u, cells);
    float fl = f.on * smoothstep(f.r * 1.6, f.r * 0.3, f.d);
    float2 env = envT(envt, in.uv.x).xy;
    float dy = (in.uv.y - 0.5) * 2.0;
    float inside = smoothstep(0.9, 0.7, abs(dy) / max(dy < 0 ? env.x : env.y, 1e-3) / 0.9);
    return float4(2.0 * fl, inside, 0, 1);
}

// ---- agents
struct Agent { float x, y, a, alive; };
static inline float agentHome(uint i) { return fract(float(i) * 0.61803398875 + 0.137); }

kernel void move(constant U& u [[buffer(0)]], device Agent* ag [[buffer(8)]], texture2d<float> track [[texture(0)]],
                 texture2d<float> trail [[texture(8)]], texture2d<float> food [[texture(9)]], texture2d<float> envt [[texture(10)]],
                 constant uint& iteration [[buffer(7)]], uint i [[thread_position_in_grid]]) {
    float W = float(trail.get_width()), H = float(trail.get_height());
    Agent A = ag[i];
    float home = agentHome(i), lim = limitX(u);
    float ageS = max(0.0, (agePos(u) - home) * u.dur);
    float2 envH = envT(envt, home).xy;
    float mass = mix(0.35, 1.0, saturate(0.5 * (envH.x + envH.y)));          // quiet music keeps fewer agents: vein mass follows loudness
    bool alive = float(i) < u.p5 * 1000.0 && home < lim && hash1(i * 2246822519u + 7u) < 0.9 * mass * clamp(W * H / 1040000.0, 0.15, 1.0) / (1.0 + ageS * u.p1 / 40.0);
    if (!alive) { A.alive = 0; A.x = -100; ag[i] = A; return; }
    uint seed = hashu(i * 747796405u + uint(u.frame) * 2891336453u + uint(A.x * 16.0) + uint(A.y * 16.0) * 977u);
    float3 rn = hash3(seed);
    float leash = 80.0 * H / 260.0;
    float homeS = hash1(i * 3266489917u + 3u) * 2.0 - 1.0;
    float leashY = mix(10.0, 50.0, ageN(u, home)) * H / 260.0;
    bool respawn = A.alive < 0.5 || rn.z < 0.0006;
    if (!respawn) {
        float2 env = envT(envt, A.x / W).xy;
        float dy = A.y - H * 0.5;
        if (abs(dy) > max(dy < 0 ? env.x : env.y, 0.02) * H * 0.45 + 1.5 || A.x > lim * W + 1.0 || abs(A.x - home * W) > leash + 2.0) respawn = true;
    }
    if (respawn) {
        float hx = min(clamp(home * W + (rn.x - 0.5) * 1.4 * leash, 0.5, lim * W - 0.5), lim * W - rn.x * 30.0 * H / 260.0);   // spread out: a curtain of new agents at the front would draw a ladder
        float2 env = envT(envt, hx / W).xy;
        A.x = hx; A.y = H * 0.5 + homeS * (homeS < 0 ? env.x : env.y) * H * 0.44 + (rn.y - 0.5) * leashY;
        A.a = hash1(seed ^ 0xabcdu) * 6.2831853; A.alive = 1;
        ag[i] = A; return;
    }
    float an = ageN(u, A.x / W);
    float tonal = trackRow(track, A.x / W, 4).z;
    float reach = u.p0 * (H / 260.0) * mix(0.6, 2.6, an);
    float sa = mix(0.38, 0.78, saturate(tonal * 1.3));
    float2 inv = 1.0 / float2(W, H), P = float2(A.x, A.y);
    float2 dF = float2(cos(A.a), sin(A.a)), dL = float2(cos(A.a - sa), sin(A.a - sa)), dR = float2(cos(A.a + sa), sin(A.a + sa));
    float2 pF = (P + dF * reach) * inv, pL = (P + dL * reach) * inv, pR = (P + dR * reach) * inv;
    float sF = trail.sample(smp, pF, level(0)).r + food.sample(smp, pF).r;
    float sL = trail.sample(smp, pL, level(0)).r + food.sample(smp, pL).r;
    float sR = trail.sample(smp, pR, level(0)).r + food.sample(smp, pR).r;
    float ra = sa * 0.9;
    if (sF >= sL && sF >= sR) { }
    else if (sF < sL && sF < sR) A.a += (rn.x < 0.5 ? -ra : ra);
    else if (sL > sR) A.a -= ra; else A.a += ra;
    float2 Q = P + float2(cos(A.a), sin(A.a)) * simRate(u);
    float2 env = envT(envt, Q.x / W).xy;
    float dy = Q.y - H * 0.5;
    float hy = H * 0.5 + homeS * (homeS < 0 ? env.x : env.y) * H * 0.44;
    bool ok = abs(Q.y - hy) <= leashY && abs(dy) <= max(dy < 0 ? env.x : env.y, 0.02) * H * 0.45 && Q.x <= lim * W - 0.5 && Q.x > 0.5 && abs(Q.x - home * W) <= leash;
    if (ok) { A.x = Q.x; A.y = Q.y; }
    else if (Q.x > lim * W - 0.5) A.a = 3.14159265 + (rn.y - 0.5) * 2.6;     // at the growth front: turn back into the body, never run along the wall
    else A.a = rn.y * 6.2831853;
    ag[i] = A;
}

struct PV { float4 position [[position]]; float size [[point_size]]; float amt; };
vertex PV depositV(constant U& u [[buffer(0)]], const device Agent* ag [[buffer(8)]], uint i [[vertex_id]]) {
    Agent A = ag[i];
    float2 wh = float2(u.w, u.h);
    PV o; o.position = float4(A.x / wh.x * 2 - 1, 1 - A.y / wh.y * 2, 0, 1); o.size = 1;
    o.amt = A.alive > 0.5 ? 0.06 * simRate(u) : 0.0;
    if (A.alive < 0.5) o.position = float4(-5, -5, 0, 1);
    return o;
}
fragment float4 depositF(PV in [[stage_in]]) { return float4(in.amt, 0, 0, 0); }

fragment float4 diffuse(VOut in [[stage_in]], constant U& u [[buffer(0)]], texture2d<float> envt [[texture(9)]], texture2d<float> trail [[texture(8)]]) {
    float2 px = 1.0 / float2(trail.get_width(), trail.get_height());
    float c = trail.sample(smp, in.uv, level(0)).r, s = 0;
    for (int y = -1; y <= 1; ++y) for (int x = -1; x <= 1; ++x) s += trail.sample(smp, in.uv + float2(x, y) * px, level(0)).r;
    float r = simRate(u);
    float v = mix(c, s / 9.0, saturate(0.35 * r));
    float an = ageN(u, in.uv.x);
    float keep = mix(0.92, 0.955, an);
    v *= pow(keep, r);
    {   // the two veins the organism never gives up: a weak source along each envelope edge where the music was loud
        float H = float(trail.get_height()), hs = H / 260.0;
        float2 env = envT(envt, in.uv.x).zw;                                    // the vein follows a smoother edge than the film, but never leaves it
        float dy = (in.uv.y - 0.5) * H; float es = dy < 0 ? env.x : env.y;
        float wob = (noise(float2(in.uv.x * float(trail.get_width()) / (90.0 * hs), dy < 0 ? 3.7 : 9.1)) - 0.5) * 7.0 * hs;
        float de = es * H * 0.45 - abs(dy) - (5.5 * hs + wob);
        float rd = de / (2.2 * max(hs, 0.6));
        float cw = (noise(float2(in.uv.x * float(trail.get_width()) / (140.0 * hs), 5.3)) - 0.5) * 1.1 * min(env.x, env.y) * H * 0.45;
        float cd = (dy - cw) / (2.2 * max(hs, 0.6));                            // and the trunk between them
        v += EDGE_SRC * r * (edgeKeep(es, an) * exp(-rd * rd) + 0.7 * smoothstep(0.35, 0.8, an) * exp(-cd * cd)) * step(in.uv.x, limitX(u));
    }
    if (in.uv.x > limitX(u) + px.x) v *= exp2(-u.dt * 0.5 / 0.2);      // abandoned range starves (two passes a frame)
    return float4(min(v, 1.2), 0, 0, 1);
}

// ---- body: the trail settled over time (what is drawn). Removes the per-frame grain of sparse old agents.
fragment float4 settle(VOut in [[stage_in]], constant U& u [[buffer(0)]], texture2d<float> trail [[texture(8)]], texture2d<float> body [[texture(9)]]) {
    float t = trail.sample(smp, in.uv, level(0)).r, b = body.sample(smp, in.uv, level(0)).r;
    float an = ageN(u, in.uv.x);
    float tau = mix(0.10, 0.50, an);
    tau = mix(0.07, tau, smoothstep(0.3, 1.5, u.sinceSeek));
    if (in.uv.x > limitX(u)) tau = 0.05;
    return float4(mix(b, t, 1.0 - exp(-u.dt / tau)), 0, 0, 1);
}

// ---- picture
static inline float4 fineAt(constant U& u, const device float4* fine, float tt) {
    float fi = clamp(tt * u.fineRate, 0.0, u.fineCount - 2.0); int k = int(fi);
    return mix(fine[k], fine[k + 1], fi - float(k));
}
static inline float bulge(constant U& u, const device float4* fine, float dPt) {      // the kick heard dPt/420 s ago, still travelling left
    float tt = u.t - dPt / 420.0;
    float4 f = 0.25 * fineAt(u, fine, tt - 0.04) + 0.5 * fineAt(u, fine, tt) + 0.25 * fineAt(u, fine, tt + 0.04);    // soft front
    float avg = 0.5 * (fineAt(u, fine, tt - 0.17).x + fineAt(u, fine, tt + 0.17).x);
    float live = clamp(3.2 * (f.x - avg) + 0.9 * f.w, -0.35, 1.6) * step(0.0, tt);
    float idle = sin(6.2831853 * (dPt / 300.0 + u.time * 0.2));
    return mix(idle * 0.5, live, u.playing);
}
static inline float tubeK(float T, float th, float an) { return (T - th) / (th * mix(3.0, 8.0, an)); }
static inline float tubeH(float T, float th, float an) { float k = saturate(tubeK(T, th, an)); return sqrt(k * (2.0 - k)); }
static inline float bic(texture2d<float> t, float2 uv, float2 size, float lv) {      // B-spline bicubic from 4 bilinear taps
    float2 st = uv * size - 0.5, i = floor(st), f = st - i, f2 = f * f, f3 = f2 * f;
    float2 w0 = (1.0 - 3.0 * f + 3.0 * f2 - f3) / 6.0, w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0, w3 = f3 / 6.0, w2 = 1.0 - w0 - w1 - w3;
    float2 g0 = w0 + w1, g1 = w2 + w3;
    float2 p0 = (i - 0.5 + w1 / g0) / size, p1 = (i + 1.5 + w3 / g1) / size;
    return g0.y * (g0.x * t.sample(smp, float2(p0.x, p0.y), level(lv)).r + g1.x * t.sample(smp, float2(p1.x, p0.y), level(lv)).r)
         + g1.y * (g0.x * t.sample(smp, float2(p0.x, p1.y), level(lv)).r + g1.x * t.sample(smp, float2(p1.x, p1.y), level(lv)).r);
}
static inline float veinLv(float an, float ls) { return max(0.45 + 1.2 * an + ls, 0.0); }
static inline float trailAt(texture2d<float> t, float2 uv, float2 size, float an, float ls) {
    float lv = veinLv(an, ls), l0 = floor(lv), fr = lv - l0;
    float a = bic(t, uv, floor(size / exp2(l0)), l0), b = bic(t, uv, floor(size / exp2(l0 + 1.0)), l0 + 1.0);
    return mix(a, b, fr) * (1.0 + 0.15 * an);
}

fragment float4 compose(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float4* fine [[buffer(4)]],
                        texture2d<float> body [[texture(8)]], texture2d<float> envt [[texture(9)]], texture2d<float> cells [[texture(10)]], texture2d<float> bands [[texture(11)]], texture2d<float> grain [[texture(12)]]) {
    float2 p = in.uv * float2(u.w, u.h), uv = in.uv;
    float2 tsz = float2(body.get_width(), body.get_height()), cpx = 1.0 / tsz;
    float posPx = u.pos * u.w, dPx = posPx - p.x, lim = limitX(u);
    float played = smoothstep(-1.0, 1.0, lim * u.w - p.x);
    float an = ageN(u, uv.x);
    float hs = u.h / 260.0, ls = log2(hs);
    float film = body.sample(smpMip, uv, level(max(4.5 + an + ls, 1.0))).r;
    // Where nothing has grown, ahead of the front and outside the envelope, the veins need not be rebuilt: their threshold is far above
    float bl = 0, T = 0, th = 1, hC = 0; float3 n = float3(0, 0, 1);
    if (film > 1e-4) {
        bl = bulge(u, fine, (max(dPx, 0.0) + 1.3 * abs(p.y - u.h * 0.5)) / u.scale);   // reaches the trunk first, the edges later
        float pump = 1.0 + u.p3 * 1.2 * clamp(bl, -0.35, 1.6);
        th = max(mix(0.04, 0.10, an), film * mix(1.05, 0.85, an)) / pump;
        float e = max(1.1, 0.8 * exp2(veinLv(an, ls)));
        T = trailAt(body, uv, tsz, an, ls);
        hC = tubeH(T, th, an);
        float hR = tubeH(trailAt(body, uv + float2(e, 0) * cpx, tsz, an, ls), th, an), hD = tubeH(trailAt(body, uv + float2(0, e) * cpx, tsz, an, ls), th, an);
        n = normalize(float3((hC - hR) * 3.2, (hC - hD) * 3.2, 1.0));
    }
    float shadow = body.sample(smpMip, uv - float2(5.0, 7.0) * hs * cpx, level(max(3.0 + ls, 1.0))).r;

    // envelope: the same one that confines flecks and agents
    float2 env = envT(envt, uv.x).xy, envR = envT(envt, uv.x + 2.0 * cpx.x).xy;
    float dyp = p.y - u.h * 0.5;
    float es = max(dyp < 0 ? env.x : env.y, 0.02), esR = max(dyp < 0 ? envR.x : envR.y, 0.02);
    float slope = (esR - es) * u.h * 0.45 * 0.5;
    float dE = (es * u.h * 0.45 - abs(dyp)) / sqrt(1.0 + slope * slope);          // px inside the envelope
    float yn = saturate(abs(dyp) / (es * u.h * 0.45));

    // agar
    float dark = u.dark;
    float3 agarD = mix(float3(0.030, 0.019, 0.010), bgCol(u), 0.25), agarL = mix(float3(0.80, 0.74, 0.60), bgCol(u), 0.3);
    float3 agar = mix(agarL, agarD, dark);
    float2 still = grain.read(uint2(in.position.xy)).rg;
    float gr = still.x - 0.5;
    agar *= 1.0 + gr * mix(0.10, 0.5, dark);
    float vig = smoothstep(0.5, 0.05, abs(uv.y - 0.5)) ;
    agar *= mix(0.78, 1.0, vig);
    float3 col = agar;

    // food
    Fleck f = fleckAt(p, u, cells);
    float3 share = bands.sample(smp, float2((uv.x * (BORDERS - 1.0) + 0.5) / BORDERS, 0.5)).rgb; float bassShare = share.x / share.z, highShare = share.y / share.z;
    if (f.on > 0.5) {
        float aa = 0.8;
        float disc = smoothstep(f.r + aa, f.r - aa, f.d);
        float ring = disc * smoothstep(f.r - 2.2 * u.scale * 0.5 - aa, f.r - 2.2 * u.scale * 0.5 + aa, f.d);
        float near = smoothstep(40.0 * u.scale, 0.0, -dPx) * (1.0 - played);
        float3 oat = mix(float3(0.50, 0.40, 0.25), float3(0.10, 0.065, 0.035), 1.0 - dark) * (0.75 + 0.5 * f.rnd);
        float dome = 0.65 + 0.5 * saturate(1.0 - f.d / f.r) + 0.3 * saturate(dot(normalize(float2(-0.6, -0.8)), (p - f.c) / f.r) * -1.0);
        float3 solid = oat * dome * (0.55 + near * 1.6) * u.p4;
        col = mix(col, solid, disc * (1.0 - played) * saturate(u.p4));
        col = mix(col, mix(agar * 2.2 + 0.02, agar * 0.6, 1.0 - dark), ring * played * 0.55);
    }

    // membrane: the pale film the organism leaves on everything it has covered, cut at the exact envelope
    float mott = still.y;
    float memb = smoothstep(-0.7, 0.7, dE) * played;
    float rw = 0.6 * u.scale, rimd = (dE - rw) / rw;
    float rim = exp(-rimd * rimd) * played;
    float bandX = highShare * 2.6 - bassShare * 1.7;
    float3 filmC = mix(float3(0.52, 0.34, 0.06), float3(0.150, 0.110, 0.026), dark);
    filmC = mix(filmC, filmC * (bandX > 0 ? float3(0.80, 1.12, 0.9) : float3(1.15, 0.85, 0.7)), u.p7 * saturate(abs(bandX)));
    filmC *= 0.78 + 0.45 * mott;
    float filmA = mix(0.58, 0.62, dark) * (0.85 + 0.15 * smoothstep(9.0 * u.scale, 0.0, dE));
    col = mix(col, filmC, memb * filmA);
    col = mix(col, mix(filmC * 0.45, filmC * 2.6 + 0.01, dark), rim * mix(0.55, 0.8, dark));

    // organism: waxy, not metallic. Ochre where the bass rules (and along the centre line), lime where the highs do (and at the edges)
    float3 ochre = float3(0.74, 0.33, 0.035), sulph = float3(0.90, 0.62, 0.05), lime = float3(0.56, 0.80, 0.085);
    float bandT = 2.0 * u.p7 * (bandX + (yn - 0.42) * 1.5 + (mott - 0.5) * 0.5);
    float3 vein = bandT > 0 ? mix(sulph, lime, saturate(bandT)) : mix(sulph, ochre, saturate(-bandT));
    float3 L = normalize(float3(-0.45, -0.65, 0.62));
    float dif = saturate(dot(n, L)), wrap = saturate(dot(n, L) * 0.6 + 0.4);
    float3 Hh = normalize(L + float3(0, 0, 1));
    float spc = pow(saturate(dot(n, Hh)), mix(14.0, 90.0, u.p2)) * u.p2 * 1.1;
    float kq = tubeK(T, th, an); float cover = smoothstep(-0.5, 1.0, kq / max(fwidth(kq), 1e-4));
    float3 rimC = mix(vein * float3(0.30, 0.16, 0.10), vein * float3(0.085, 0.040, 0.02), dark);
    float3 deep = vein * float3(0.50, 0.30, 0.22);                    // light that went through the tube
    float3 bodyC = mix(deep * 0.55, vein, wrap) * (0.22 + 0.50 * wrap) + deep * 0.22 * (1.0 - n.z);
    float wave = smoothstep(0.05, 1.2, bl);                           // the kick, travelling left through the body
    bodyC *= 1.0 + u.p3 * (2.6 * wave - 0.6 * saturate(-bl * 3.0)) * mix(0.55, 1.0, an);
    bodyC += mix(vein, float3(1.0, 0.9, 0.45), 0.35) * pow(hC, 3.0) * (0.3 + 0.7 * dif) * u.p3 * 1.3 * wave;
    bodyC = mix(rimC, bodyC, smoothstep(0.05, 0.5, hC));
    bodyC += mix(vein, float3(1.0), 0.6) * spc * smoothstep(0.35, 0.8, hC);
    col *= 1.0 - mix(0.4, 0.25, an) * smoothstep(0.3, 1.4, shadow / max(film * 2.0, 0.05)) * (1.0 - cover) * played;
    col = mix(col, bodyC, cover);

    // growth front
    float frontGlow = smoothstep(26.0 * u.scale, 0.0, dPx) * step(0.0, dPx);
    col += vein * frontGlow * frontGlow * cover * 0.9 * u.p6;
    float dl = abs(p.x - posPx);
    float lw = mix(1.2, 0.75, dark) * u.scale; float line = smoothstep(lw + 0.5, lw - 0.5, dl);
    float halo = exp(-dl / (5.0 * u.scale)) * 0.22 + exp(-dl / (22.0 * u.scale)) * 0.06;
    float3 lineC = mix(float3(0.12, 0.035, 0.0), float3(1.0, 0.95, 0.62) * 1.8, dark);
    col += float3(1.0, 0.8, 0.3) * halo * u.p6 * dark;
    col = mix(col, col * float3(1.0, 0.86, 0.55), (1.0 - dark) * saturate(halo * 2.5));
    col = mix(col, lineC * u.p6, line);
    float md = abs(p.x - u.mouseX);                                  // hover: a pale hairline, food under it glistens
    col = mix(col, mix(float3(0.25, 0.12, 0.02), float3(1.0, 0.93, 0.7), dark), u.hover * 0.55 * smoothstep(0.5 * u.scale + 0.5, 0.5 * u.scale - 0.5, md));
    col *= 1.0 + u.hover * 0.5 * exp(-md / (18.0 * u.scale)) * dark;

    col = mix(col, aces(col * 1.15), dark * 0.85 + 0.15);
    col += (hash1(p + fract(u.time) * 61.0) - 0.5) / 255.0;
    return float4(max(col, 0.0), 1);
}
