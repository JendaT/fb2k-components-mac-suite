// 24 Daybreak. A Mandelbox city over a straight baseline, marched once into materials and horizon angles, lit every frame by
// the sunrise at the cursor. World unit: the height of the tallest tower. x right, y up, z away from the viewer.
#define NC 8192            // columns the tables can hold
#define ROWS 3
#define CELLS 1024
#define EASED 64
#define LEVELS 11
#define BLOCK 16
#define SLOTS 512          // blocks of 16x16 the bake is dispatched for, = 512x256 threads
#define LAST_FRAME 290     // the bake runs for 300 frames ("settles"), what is not done by then stays coarse
#define DCAM 1.6           // distance of the eye from the skyline's plane

// state: 0 signature, 1 blocks done, 2 first block of this frame, 3 blocks of this frame, 4 redraw coarse, 5 loudness gain,
//        6 eased playing, 7 eased bass, 8 eased onset, 9 traffic clock,
//        10 frames since the signature changed, 11 the track's own number, 12 1 = four samples a pixel
struct Lay { float H, base, yc, px, step; int cols; };
inline Lay layout(constant U& u) {
    Lay l;
    l.H = max(min(u.h * 0.75, u.w * 0.8), 4.0);           // a tall panel keeps a city and gets more sky
    l.base = u.h - max(u.h * 0.19, l.H * 0.25);
    if (l.H < u.h * 0.74) l.base = u.h - l.H * 0.45;
    l.yc = u.p0; l.px = 1 / l.H;
    l.step = max(1.0, u.w / float(NC)); l.cols = clamp(int(ceil(u.w / l.step)), 1, NC);
    return l;
}
constant float ROWZ0[3] = {-0.07, -0.26, -0.45};   // front of each row
constant float ROWZ1[3] = {0.10, -0.07, -0.26};    // back
constant float ROWF[3] = {1.0, 0.62, 0.36};        // height, as a share of the loudness
#define PLAIN 0.022
#define SQUARE 0.010         // the open ground in front of the city

inline float peakAt(texture2d<float> track, int c) {
    float4 l = track.read(uint2(clamp(c, 0, 4095), 0)), r = track.read(uint2(clamp(c, 0, 4095), 1));
    return max(max(-l.x, l.y), max(-r.x, r.y));
}
kernel void ctl(constant U& u [[buffer(0)]], texture2d<float> track [[texture(0)]], device float* st [[buffer(8)]]) {
    float sig = 1 + u.dur + 13.7 * trackRow(track, 0.37, 5).w + 7.1 * trackRow(track, 0.71, 0).z + 311.0 * u.p0 + 53.0 * u.p1 + 117.0 * u.p2 + u.w * 0.013 + u.h * 1.7 + 0.31 * u.scale;
    float n = ceil(u.w / BLOCK) * ceil(u.h / BLOCK);
    st[4] = 0;
    if (sig != st[0]) {
        st[0] = sig; st[1] = 0; st[4] = 1; st[10] = 0; st[12] = u.w * u.h <= 1.9e6 ? 1 : 0;
        uint id = as_type<uint>(u.dur); for (int i = 0; i < 8; ++i) id = hashu(id ^ as_type<uint>(trackRow(track, (float(i) + 0.5) / 8, 5).w)) + uint(i);
        st[11] = float(id >> 12);        // 20 bits, exact in a float
        float hist[128]; for (int i = 0; i < 128; ++i) hist[i] = 0;
        for (int i = 0; i < 4096; ++i) hist[clamp(int(peakAt(track, i) * 127), 0, 127)] += 1;
        float acc = 0; int b = 127;
        for (int i = 0; i < 128; ++i) { acc += hist[i]; if (acc >= 0.985 * 4096) { b = i; break; } }
        st[5] = min(0.93 / max((float(b) + 1) / 127, 1e-3), 3.0);     // a track that is quiet throughout stays low
    }
    float per = st[4] < 0.5 && st[10] < LAST_FRAME ? (st[12] > 0.5 ? 320.0 : float(SLOTS)) : 0.0;
    // the frame that draws the coarse picture bakes nothing
    st[2] = st[1]; st[3] = clamp(n - st[1], 0.0, per); st[1] += st[3]; st[10] = min(st[10] + 1, 1e4);
    float e = 1 - exp(-u.dt / 0.18);
    st[6] += (u.playing - st[6]) * e;
    st[7] += (u.bass - st[7]) * (1 - exp(-u.dt / (u.bass > st[7] ? 0.02 : 0.22)));
    st[8] += (u.onset - st[8]) * (1 - exp(-u.dt / (u.onset > st[8] ? 0.01 : 0.16)));
    st[9] = fmod(st[9] + u.dt * st[6], 4096.0);
}

// The live spectrum in 64 bands, quick to rise and slow to fall, so that the windows breathe and do not blink
kernel void easePass(constant U& u [[buffer(0)]], const device float* live [[buffer(1)]], device float* ease [[buffer(8)]], uint i [[thread_position_in_grid]]) {
    float s = 0; for (uint k = 0; k < 8; ++k) s += live[min(i * 8 + k, 511u)];
    s = saturate(s / 8) * u.playing; ease[i] += (s - ease[i]) * (1 - exp(-u.dt / (s > ease[i] ? 0.07 : 0.5)));
}
// The city's districts, each with its own piece of the Mandelbox: turned by the key, folded by the kind of section, moved by the brightness
struct Cell { float2 turn, slide; float scale, lift, pad0, pad1; };
inline float cellWidth(constant U& u) { return 0.87 * u.p1; }
kernel void cellsPass(constant U& u [[buffer(0)]], texture2d<float> track [[texture(0)]], const device float* st [[buffer(8)]], device Cell* cells [[buffer(9)]], uint i [[thread_position_in_grid]]) {
    Lay L = layout(u); uint seed = uint(st[11]); float x = saturate((float(i) + 0.5) * cellWidth(u) * L.H / u.w);
    float4 t3 = trackRow(track, x, 3), t4 = track.read(uint2(clamp(int(x * 4096), 0, 4095), 4)); float3 h = hash3(i * 71u + 9u + seed * 5u);
    float kind = hash1(uint(max(floor(t4.w * 64 + 0.5), 0.0)) * 37u + 4u + seed), key = atan2(t4.y, t4.x + 1e-6) / 6.2832;
    float a = 0.9 * (key + 0.45 * (h.x - 0.5)); Cell c;
    c.turn = float2(cos(a), sin(a)); c.slide = (h.yz - 0.5) * 1.6 + float2(1.4 * (saturate(t3.y) - 0.4), 0);
    c.scale = mix(2.0, 3.0, saturate(u.p2 + (kind - 0.5) * 0.7)); c.lift = 2.4 * (hash1(i * 53u + seed) - 0.5); c.pad0 = 0; c.pad1 = 0;
    cells[i] = c;
}

inline float shapeH(float v) { return v < 0.85 ? v : 0.85 + 0.15 * (1 - exp(-(v - 0.85) / 0.15)); }
// raw: x peak of the column, y loudness over a strip height, z a number 0..1 for the kind of section
kernel void rawPass(constant U& u [[buffer(0)]], texture2d<float> track [[texture(0)]], const device float* st [[buffer(8)]], device float4* raw [[buffer(9)]], uint i [[thread_position_in_grid]]) {
    Lay L = layout(u); if (int(i) >= L.cols) { raw[i] = float4(0); return; }
    float x = (float(i) + 0.5) * L.step / u.w, px = L.step / u.w;
    float3 e = envelopeAt(track, x, px);
    float s = 0, w = 0, reach = 0.16 * L.H / u.w;
    for (int k = -16; k <= 16; ++k) { float d = float(k) / 8, g = exp(-d * d); float xx = saturate(x + d * reach); s += g * envelopeAt(track, xx, reach / 8).y; w += g; }
    float kind = floor(track.read(uint2(clamp(int(x * 4096), 0, 4095), 4)).w * 64 + 0.5);
    raw[i] = float4(shapeH(max(-e.x, e.y) * st[5]), shapeH(s / w * st[5]), hash1(uint(max(kind, 0.0)) * 37u + 4u), 0);
}
// Buildings: every row is cut into lots of its own widths. x height, y place in the lot -1..1, z half width, w lot number's hash
kernel void rowsPass(constant U& u [[buffer(0)]], const device float* st [[buffer(8)]], const device float4* raw [[buffer(9)]], device float4* rows [[buffer(10)]], uint2 g [[thread_position_in_grid]]) {
    Lay L = layout(u); int c = int(g.x), k = int(g.y); uint at = g.y * NC + g.x;
    if (c >= L.cols) { rows[at] = float4(PLAIN, 0, 1, 0); return; }
    const float wide[3] = {0.068, 0.2, 0.3}; uint seed = uint(st[11]) * 4099u;
    float W = max(wide[k] * L.H / L.step, k == 0 ? 6.0 : 10.0);
    float lot = floor(float(c) / W); uint id = uint(lot) * 4u + uint(k) + seed; float a = lot * W, b = a + W;
    float h0 = hash1(id * 31u + 5u), cut = 0.3 + 0.4 * hash1(id * 17u + 3u);      // two lots in three are cut in two
    if (h0 < 0.67) { float m = a + W * cut; if (float(c) < floor(m) ) b = floor(m); else { a = floor(m); id += 0x1000000u; } }
    int ia = clamp(int(ceil(a)), 0, L.cols - 1), ib = clamp(int(ceil(b)) - 1, ia, L.cols - 1);
    float h = 0, mean = 0;
    float hop = max(1.0, float(ib - ia) / 255); int n = ib == ia ? 1 : clamp(int(ceil(float(ib - ia) / hop)) + 1, 1, 257);    // a wide lot on a large panel is read in strides
    for (int j = 0; j < n; ++j) { int i = min(ia + int(float(j) * hop), ib); h = max(h, raw[i].x); mean += raw[i].y; }
    mean /= float(n);
    float H = k == 0 ? h : min(mean * ROWF[k] * (0.72 + 0.5 * hash1(id * 7u + 11u)), h * 0.8);
    if (k == 2 && hash1(id * 41u + 2u) < 0.22) H *= 0.12;        // an open square
    rows[at] = float4(PLAIN + H * (1 - PLAIN), clamp((float(c) + 0.5 - 0.5 * (float(ia) + float(ib) + 1)) / max(0.5 * float(ib - ia + 1), 0.5), -1.0, 1.0), 0.5 * float(ib - ia + 1) * L.step * L.px, hash1(id * 13u + 29u));
}
// Highest building in the next 2^level columns
kernel void pyrPass(constant uint& it [[buffer(7)]], const device float* st [[buffer(8)]], const device float4* rows [[buffer(9)]], device float* pyr [[buffer(10)]], uint2 g [[thread_position_in_grid]]) {
    uint base = (it * ROWS + g.y) * NC;
    if (it == 0) { pyr[base + g.x] = rows[g.y * NC + g.x].x; return; }
    uint low = ((it - 1) * ROWS + g.y) * NC, far = min(g.x + (1u << (it - 1)), uint(NC - 1));
    pyr[base + g.x] = max(pyr[low + g.x], pyr[low + far]);
}

// Mandelbox (Tom Lowe): box fold, sphere fold, scale. Returns the distance; trap gets the orbit's nearest approach
inline float mandelbox(float3 p, float sc, float3 shift, int n, thread float& trap) {
    float3 z = p; float dr = 1; trap = 10;
    for (int i = 0; i < n; ++i) {
        z = clamp(z, -1.0, 1.0) * 2 - z;
        float r2 = dot(z, z), f = r2 < 0.25 ? 4.0 : (r2 < 1 ? 1 / r2 : 1.0);
        z = z * f * sc + p + shift; dr = dr * f * abs(sc) + 1;
        trap = min(trap, abs(r2 - 0.6));
    }
    return (length(z) - 1.2) / dr;
}
struct Scene { Lay L; float mod, cellW; int iters; };
inline Scene scene(constant U& u) { Scene s; s.L = layout(u); s.mod = 0.128 * u.p1; s.cellW = cellWidth(u); s.iters = s.L.H > 260 ? 8 : (s.L.H > 110 ? 6 : 4); return s; }

// x in columns
inline float city(float x, float y, float z, thread const Scene& S, const device float4* rows, const device Cell* cells, thread float& trap) {
    float xc = clamp(x, 0.0, float(S.L.cols) - 0.51); int c = int(xc);
    bool open = z < ROWZ0[ROWS - 1]; float solid = y - (open ? SQUARE : PLAIN), bound = solid, near = 1e3, own = 0; trap = 1;
    for (int k = 0; k < ROWS; ++k) {
        float4 r = rows[k * NC + c];
        float prow = min(r.z, 0.075) * abs(r.y) * (r.w < 0.75 ? 1.1 : 0.15);        // most plans are wedges, so that a wall looks left or right
        float zf = ROWZ0[k] + prow + (k == 0 ? 0.0 : 0.05 * fract(r.w * 7.3));
        // skyline: spires that step back to the peak. Terraces: free-standing pieces of the fractal round a core
        float top = r.x;
        if (k == 0) { float st = floor(abs(r.y) * 3.99) / 3; top -= (r.x - PLAIN) * st * (r.w < 0.6 ? 0.22 : 0.05); zf += 0.03 * st; }
        float b = max(max(zf - z, z - ROWZ1[k]), y - top);
        float in = k == 0 ? 0.03 : 0.10;
        float core = max(max(zf + in - z, z - ROWZ1[k]), y - top + (k == 0 ? 0.0 : min(in, r.x * 0.5)));
        bound = min(bound, b); solid = min(solid, core); if (b < near) { near = b; own = r.w; }
    }
    if (bound > 0.03) return bound;
    float xw = xc * S.L.step * S.L.px, cell = floor(xw / S.cellW); const device Cell& q = cells[clamp(int(cell), 0, CELLS - 1)];
    float3 p = float3(xw - (cell + 0.5) * S.cellW, y - 0.25, z + 0.3) / S.mod;
    // every building stands a little differently in the fractal, or its planes of symmetry run through the whole city as grooves
    p.y += q.lift + (z > ROWZ0[0] ? 3.0 : 0.7) * own;
    p.xz = float2(q.turn.x * p.x - q.turn.y * p.z, q.turn.y * p.x + q.turn.x * p.z) + q.slide;
    float m = mandelbox(p, q.scale, float3(0), S.iters, trap) * S.mod;
    return min(max(bound, m), solid);
}
inline float groundY(float z, float Y, thread const Lay& L) { return L.yc + (Y - L.yc) * (z + DCAM) / DCAM; }

// Elevation, as an angle, above which the sky is free towards dir (-1 or 1). The way to the sun also leads away from the viewer.
#define AZ 0.4
inline float horizonAngle(float x, float y, float z, int dir, float az, thread const Scene& S, const device float* pyr) {
    // from the open ground the first building is some way off, and its shadow falls on a smooth surface: finer steps
    bool ground = z < ROWZ0[ROWS - 1] && az > 0; float best = 0, unit = S.L.step * S.L.px, s = ground ? max(1.5, (ROWZ0[ROWS - 1] - z) / (az * unit)) : 1.5, grow = ground ? 0.05 : 0.22;
    for (int i = 0; i < 56; ++i) {
        float len = max(1.0, s * grow); int l = clamp(int(log2(len)), 0, LEVELS - 1); len = float(1 << l);
        float mid = (s + 0.5 * len) * unit, zz = z + az * mid;
        if (az > 0 ? zz > ROWZ1[0] : zz < ROWZ0[ROWS - 1]) break;
        int k = ROWS; for (int j = 0; j < ROWS; ++j) if (zz > ROWZ0[j] + (j == 0 ? 0.03 : 0.08) && zz <= ROWZ1[j]) k = j;
        float xa = dir > 0 ? x + s : x - s - len;
        if (xa < -len || xa >= float(S.L.cols)) break;
        if (k < ROWS) best = max(best, (pyr[(l * ROWS + k) * NC + clamp(int(xa), 0, NC - 1)] - y) / mid);
        s += len;
    }
    return atan(best);
}
// The planet's edge: a slight arch over the whole width
inline float limb(float x, constant U& u, thread const Lay& L) { float c = 2 * x / u.w - 1; return L.yc * (1 - 0.62 * c * c); }
struct Texel { float4 a, b; float z; };
// a: normal, coverage. b: horizon towards -x and +x, occlusion, orbit trap. z: depth of the first hit
inline Texel bakePixel(float2 at, float2 size, int ns, constant U& u, const device float4* rows, const device float* pyr, const device Cell* cells) {
    Scene S = scene(u); Lay L = S.L; Texel o; o.a = float4(0); o.b = float4(0, 0, 1, 0); o.z = 99;
    float3 N = float3(0); float hits = 0, trapS = 0, near = 0; float3 hor = float3(0);
    float eps = 0.6 * L.px * max(size.x, 1.0) ;
    for (int s = 0; s < ns; ++s) {
        float2 j = ns == 1 ? float2(0.5) : float2(float(s) * 0.25 + 0.125, fract(float(s) * 0.5 + 0.25 + (s > 1 ? 0.25 : 0.0)));
        float2 q = at + j * size; float x = q.x / L.step, Y = (L.base - q.y) * L.px, trap = 1;
        float k = (Y - L.yc) / DCAM, inv = 1 / sqrt(1 + k * k), z = -0.95; bool hit = false;
        for (int i = 0; i < 96; ++i) {
            float y = groundY(z, Y, L), d = city(x, y, z, S, rows, cells, trap);
            if (d < eps * 0.6) { hit = true; break; }
            z += max(d * 0.85, eps * 0.4) * inv;
            if (z > ROWZ1[0]) break;
        }
        float3 n = float3(0, 1, 0);
        if (hit) {
            float y = groundY(z, Y, L), e = eps, t; float ec = e / (L.px * L.step);
            float d0 = city(x + ec, y - e, z - e, S, rows, cells, t), d1 = city(x - ec, y - e, z + e, S, rows, cells, t), d2 = city(x - ec, y + e, z - e, S, rows, cells, t), d3 = city(x + ec, y + e, z + e, S, rows, cells, t);
            float3 g = float3(d0 - d1 - d2 + d3, -d0 - d1 + d2 + d3, -d0 + d1 - d2 + d3);
            n = g / max(length(g), 1e-6);
        } else if (Y < limb(q.x, u, L) - 1e-3) { float yl = limb(q.x, u, L); z = DCAM * (yl - PLAIN) / (yl - Y) - DCAM; z = clamp(z, ROWZ1[0] + 1e-3, 90.0); hit = true; trap = 1; }
        if (!hit) continue;
        if (hits < 0.5) o.z = z;
        hits += 1; N += n; trapS += trap;
        if (abs(z - o.z) > 0.03 + 0.2 * abs(o.z)) continue;           // light and shade only from samples of the first one's surface
        near += 1;
        if (z > ROWZ1[0]) { hor += float3(0, 0, 1); continue; }
        float az = n.y > 0.6 ? AZ : -AZ, occ = 0, w = 1, t, y0 = groundY(z, Y, L) + n.y * L.px, z0 = z + n.z * L.px;
        for (int i = 1; i <= 4; ++i) { float r = 0.010 * float(i * i); float d = city(x + n.x * r / (L.px * L.step), y0 + n.y * r, z0 + n.z * r, S, rows, cells, t); occ += w * saturate((r - d) / r); w *= 0.7; }
        hor += float3(horizonAngle(x, y0, z0, -1, az, S, pyr), horizonAngle(x, y0, z0, 1, az, S, pyr), saturate(1 - occ * 0.36));
    }
    if (hits < 0.5) return o;
    o.a = float4(N / hits, hits / float(ns)); o.b = float4(hor / max(near, 1.0), trapS / hits);        // a short normal is a rough surface
    return o;
}
kernel void coarse(constant U& u [[buffer(0)]], texture2d<float, access::write> cA [[texture(8)]], texture2d<float, access::write> cB [[texture(9)]], texture2d<float, access::write> cZ [[texture(10)]],
                   const device float* st [[buffer(8)]], const device float4* rows [[buffer(9)]], const device float* pyr [[buffer(10)]], const device Cell* cells [[buffer(11)]], uint2 g [[thread_position_in_grid]]) {
    if (st[4] < 0.5) return;
    float2 size = float2(u.w, u.h) / float2(cA.get_width(), cA.get_height());
    Texel t = bakePixel(float2(g) * size, size, 1, u, rows, pyr, cells);
    cA.write(t.a, g); cB.write(t.b, g); cZ.write(float4(t.z), g);
}
kernel void bake(constant U& u [[buffer(0)]], texture2d<float, access::write> gA [[texture(8)]], texture2d<float, access::write> gB [[texture(9)]], texture2d<float, access::write> gZ [[texture(10)]],
                 const device float* st [[buffer(8)]], const device float4* rows [[buffer(9)]], const device float* pyr [[buffer(10)]], const device Cell* cells [[buffer(11)]], uint2 g [[thread_position_in_grid]]) {
    int slot = int(g.y / BLOCK) * 32 + int(g.x / BLOCK); if (slot >= int(st[3])) return;
    int tall = int(ceil(u.h / BLOCK)), n = int(st[2]) + slot;
    uint2 p = uint2(uint(n / tall), uint(n % tall)) * BLOCK + g % BLOCK;
    if (p.x >= gA.get_width() || p.y >= gA.get_height()) return;
    Texel t = bakePixel(float2(p), float2(1), st[12] > 0.5 ? 4 : 1, u, rows, pyr, cells);
    gA.write(t.a, p); gB.write(t.b, p); gZ.write(float4(t.z), p);
}

// ---- light ----
inline float front(constant U& u) { return mix(u.seekFrom, u.pos, u.sinceSeek < 3 ? smoothstep(0.0, 0.6, u.sinceSeek) : 1.0) * u.w; }
inline float2 rawAt(const device float4* raw, float px, thread const Lay& L) {
    float c = clamp(px / L.step - 0.5, 0.0, float(L.cols - 1)); int i = int(c); return mix(raw[i].xy, raw[min(i + 1, L.cols - 1)].xy, fract(c));
}
inline float sunY(constant U& u, const device float4* raw, thread const Lay& L, float cx) { return max(rawAt(raw, cx, L).y * 0.92 + 0.06, L.yc * 0.8); }

// Air at a quarter of the size: r shafts of the sun over the roofs
fragment float4 airF(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float* st [[buffer(8)]], const device float4* raw [[buffer(9)]]) {
    Lay L = layout(u); float2 p = in.uv * float2(u.w, u.h); float cx = front(u);
    float2 q = float2((p.x - cx) * L.px, (L.base - p.y) * L.px), s = float2(0, sunY(u, raw, L, cx) + 0.05);
    float vis = 0;
    for (int i = 0; i < 28; ++i) { float f = (float(i) + 0.5) / 28; f *= f; float2 r = mix(s, q, f); float h = rawAt(raw, cx + r.x * L.H, L).x; vis += smoothstep(-0.02, 0.06, r.y - h); }
    return float4(vis / 28, 0, 0, 1);
}

inline float3 bandColour(float b) { return b < 0.5 ? mix(float3(1.0, 0.24, 0.035), float3(1.0, 0.66, 0.26), b * 2) : mix(float3(1.0, 0.66, 0.26), float3(0.22, 0.68, 1.0), b * 2 - 1); }

// A ringed world far behind the city, placed by the track's number. Its lit side looks at the sun: rgb light, w cover
inline float4 neighbour(float2 p, float cx, uint seed, constant U& u, thread const Lay& L) {
    float2 h = hash2(seed * 3u + 77u); float R = (0.34 + 0.10 * h.y) * clamp(u.w * L.px / 6, 0.3, 1.0), mx = u.w * (0.14 + 0.72 * h.x);
    float2 q = float2((p.x - mx) * L.px, (L.base - p.y) * L.px - 0.80) / R; if (dot(q, q) > 6.5) return float4(0);
    float aa = 1.5 * L.px / R, r2 = dot(q, q), disc = smoothstep(1 + aa, 1 - aa, sqrt(r2)), way = clamp((cx - mx) * L.px * 0.4, -1.0, 1.0), tilt = h.y > 0.5 ? 0.42 : -0.42;
    float3 n = float3(q, sqrt(max(1 - r2, 0.0))), l = normalize(float3(way, -0.25, 0.30 * abs(way) - 0.25));
    float2 e = float2(q.x * cos(tilt) + q.y * sin(tilt), q.y * cos(tilt) - q.x * sin(tilt));
    float belt = 0.75 + 0.35 * sin(e.y * 9 + 1.5 * noise(float2(e.y * 6, e.x * 1.2 + 5))), light = saturate(dot(n, l) * 1.3);
    float3 c = float3(0.52, 0.50, 0.66) * belt * light * 0.42 * disc + float3(0.10, 0.16, 0.34) * 0.10 * disc * pow(saturate(1 - n.z), 2.0);
    float k = length(float2(e.x, e.y / 0.24)), ring = smoothstep(1.32, 1.36, k) * smoothstep(2.18, 2.10, k) * (1 - 0.85 * smoothstep(0.05, 0.02, abs(k - 1.78))) * (0.55 + 0.45 * noise(float2(k * 26, 3)));
    if (e.y > 0) ring *= 1 - disc;
    ring *= 1 - 0.8 * smoothstep(1.05, 0.9, length(q + l.xy * dot(q, -l.xy) / max(dot(l.xy, l.xy), 0.05))) * step(dot(q, l.xy), 0.0);      // the world's shadow on its ring
    c = mix(c, float3(0.60, 0.55, 0.58) * (0.10 + 0.22 * abs(way)), ring * 0.6);
    return float4(c, max(disc, ring * 0.6));
}

fragment float4 image(VOut in [[stage_in]], constant U& u [[buffer(0)]], texture2d<float> spec [[texture(1)]],
                      texture2d<float> gA [[texture(8)]], texture2d<float> gB [[texture(9)]], texture2d<float> gZ [[texture(10)]], texture2d<float> cA [[texture(11)]], texture2d<float> cB [[texture(12)]], texture2d<float> cZ [[texture(13)]],
                      texture2d<float> air [[texture(14)]], const device float* st [[buffer(8)]], const device float4* raw [[buffer(9)]], const device float4* rows [[buffer(10)]], const device float* ease [[buffer(11)]]) {
    Lay L = layout(u); float2 p = in.position.xy; bool dark = u.dark > 0.5;
    float Y = (L.base - p.y) * L.px, cx = front(u), wide = max(1.0, 5 * L.H / u.w), d = (cx - p.x) * L.px * wide, pt = u.scale;     // d > 0: played; a narrow panel gets its day in less room
    float dot1 = pt * clamp(L.H / (95 * pt), 0.45, 1.0);
    uint2 ip = uint2(p); int tall = int(ceil(u.h / BLOCK)); bool fine = int(ip.x / BLOCK) * tall + int(ip.y / BLOCK) < int(st[1]);
    float4 a, b; float z;
    if (fine) { a = gA.read(ip); b = gB.read(ip); z = gZ.read(ip).x; }
    else { uint2 c = min(uint2(in.uv * float2(cA.get_width(), cA.get_height())), uint2(cA.get_width() - 1, cA.get_height() - 1)); a = cA.read(c); b = cB.read(c); z = cZ.read(c).x; }

    float sy = sunY(u, raw, L, cx); float2 ds = float2((p.x - cx) * L.px, Y - sy) * sqrt(wide); float r = length(ds);
    float shaft = air.sample(smp, in.uv).x, kick = st[7] * st[6], day = smoothstep(-0.1, 0.5, d), noon = 1 - exp(-max(d, 0.0) / 4.0);
    // Space, and the thin shell of air on the planet's edge: red next to the ground, then gold, then blue
    float alt = max(Y - limb(p.x, u, L), 0.0), near = exp(-abs(d) * 0.55);
    float3 red = float3(1.0, 0.20, 0.03), gold = float3(1.0, 0.50, 0.16), blue = float3(0.04, 0.20, 0.72);
    float3 sr = red * (0.06 + 1.1 * near) * (1 - 0.7 * noon), sg = gold * (0.02 + 0.56 * near), sb = blue * (0.05 + 0.38 * near + 0.40 * day);
    float3 shell = sr * exp(-alt * 16) + sg * exp(-alt * 8) + sb * exp(-alt * 3.6);
    float3 sky = float3(0.0010, 0.0015, 0.0035) + shell * u.p5;
    float haloed = exp(-alt * 55) * (0.05 + 0.75 * near + 0.35 * day); sky += mix(float3(0.45, 0.65, 1.0), float3(1.0, 0.72, 0.42), near) * haloed * min(u.p5, 1.5);      // the edge of the planet itself
    float glow = exp(-r * 3.4) + 0.16 * exp(-r * 0.9);
    sky += gold * glow * (0.15 + 1.1 * shaft) * (0.8 + 0.5 * kick) * u.p7;
    float4 world = neighbour(p, cx, uint(st[11]), u, L); world.rgb *= 1 - 0.45 * day;
    { float g = 3.5 * pt; float2 c = floor(p / g); float2 h = hash2(hashu(uint(c.x) * 7919u) ^ uint(c.y)); float s = hash1(c + 3.3);
      float2 o = (fract(p / g) - 0.25 - 0.5 * h) * g; sky += float3(0.8, 0.9, 1.0) * step(0.93, s) * exp(-dot(o, o) * 2.2 / (pt * pt * 0.5)) * (0.08 + 0.9 * pow(h.x, 5.0)) * exp(-dot(shell, float3(6))) * saturate(alt * 3) * (1 - 0.6 * day) * (1 - world.w); sky += world.rgb * saturate(alt * 5); }
    sky += float3(5.0, 3.3, 1.7) * smoothstep(0.075, 0.066, r / sqrt(wide)) * u.p7;
    float3 col = sky, lamps = float3(0); float3 district = float3(1); float sunlit = 0, rim = 0;
    if (a.w > 0) {
        float3 n = a.xyz; float y = groundY(z, Y, L); bool plain = z > ROWZ1[0];
        float el = 0.05 + 0.9 * (1 - exp(-max(d, 0.0) / (6.5 * u.p4))), terrace = plain ? 0.0 : smoothstep(-0.05, -0.12, z), rough = 1 - saturate(length(n));
        float hz = d > 0 ? b.y : b.x;
        float soft = !plain && z < ROWZ0[ROWS - 1] ? 0.11 : 0.05, vis = smoothstep(hz - soft, hz + soft, el);
        if (d <= 0) vis = smoothstep(-0.03, 0.10, y - 0.25 + d * 0.3) * smoothstep(1.2, 0.5, hz);     // ahead only the tops reach the light
        float3 l = normalize(float3((d > 0 ? 1.0 : -1.0) * cos(el), sin(el), n.y > 0.6 ? AZ : -AZ));
        float3 sunC = mix(float3(4.6, 1.55, 0.36), float3(3.3, 2.7, 2.0), smoothstep(0.0, 1.0, noon)) * u.p7;
        sunlit = vis * saturate(dot(n, l) * 1.2 + 0.1 + 0.25 * rough); if (d <= 0) rim = sunlit;
        // every kind of section is built of its own stone, from rose to pale green
        float kind = raw[clamp(int(p.x / L.step), 0, L.cols - 1)].z; district = mix(float3(1.10, 0.88, 0.80), float3(0.86, 1.03, 1.0), kind);
        float3 stone = mix(float3(0.40, 0.25, 0.16), float3(0.78, 0.66, 0.52), saturate(b.w * 1.4)) * district;
        float3 fill = mix(float3(0.010, 0.016, 0.034), mix(float3(0.085, 0.065, 0.10), float3(0.15, 0.19, 0.30), noon), day);
        // the terraces step back a little, the skyline is the waveform
        bool open = !plain && z < ROWZ0[ROWS - 1] && y < 0.02 && n.y > 0.8; float deep = saturate((ROWZ0[ROWS - 1] - z) / 0.22);
        if (open) { stone = float3(0.12, 0.17, 0.21) * (0.6 + 0.6 * noise(float2(p.x / (14 * pt), p.y / (1.6 * pt)))); district = float3(1); }      // water
        sunC *= 1 - 0.28 * terrace; fill *= 1 + 0.35 * terrace;
        float avenue = 0;
        if (plain) {      // districts, smaller towards the edge
            float2 g = float2(p.x * L.px * 3.2, log2(z + 1) * 5.5), i = floor(g), e = abs(fract(g + float2(0.37 * i.y, 0)) - 0.5); i.x = floor(g.x + 0.37 * i.y);
            avenue = max(smoothstep(0.46, 0.495, e.x), smoothstep(0.42, 0.49, e.y)); stone *= (0.45 + 0.75 * hash1(i + 31.0)) * (1 - 0.6 * avenue);
        }
        float3 lit = stone * (sunC * vis * saturate(dot(n, l) * 0.9 + 0.1 + 0.25 * rough) + fill * (0.65 + 0.35 * n.y) * (0.25 + 0.75 * b.z));
        if (open) lit += (sr * 0.10 + sg * 0.22 + sb * 0.28) * mix(0.18, 0.5 + 0.5 * vis, day) * (0.45 + 0.8 * noise(float2(p.x / (9 * pt), p.y / (1.3 * pt))));
        // City lights. Storeys carry the bands, low notes in the streets; windows on the walls, a glow in the hollows
        float night = 1 - smoothstep(-0.5, 0.35, d);
        if (night > 0) {
            float band = plain ? saturate(0.1 + (z - 0.1) * 0.16) : saturate(y * 1.02), sp = min(spec.sample(smp, float2(p.x / u.w, band)).x * (0.8 + 0.9 * band), 1.0);
            float2 cs = max(max(float2(1.5, 2.0) * pt, 2.0), float2(0.0085, 0.0115) * L.H); float2 g = float2(p.x, y * L.H) / cs, wi = floor(g), wf = abs(fract(g) - 0.5);
            float hw = hash1(wi + 11.0), own = hash1(wi + 57.0), at = band * (EASED - 1), reach = st[6] * exp(-abs(d) * 1.3);
            float now = mix(ease[clamp(int(at), 0, EASED - 1)], ease[clamp(int(at) + 1, 0, EASED - 1)], fract(at)) * (0.9 + 0.8 * band);
            float on = smoothstep(hw, hw + 0.2, sp * 0.95 - 0.12 + 0.15 * reach * (now - 0.35));      // the track lights the windows, the music of the moment makes them glow
            float gain = 1 + reach * (2.2 * now * own - 0.35);
            float pane = smoothstep(0.42, 0.22, wf.x) * smoothstep(0.42, 0.22, wf.y) * step(n.y, 0.55);
            if (plain) {      // towns and avenues on the way to the planet's edge
                float2 far = float2(p.x / (2.5 * pt), log2(z + 1) * 14), fi = floor(far), ff = fract(far) - 0.5;
                on = step(0.55, hash1(fi)) * smoothstep(0.3, 0.75, noise(float2(p.x * L.px * 5, z * 2.5))) * (0.15 + sp); pane = 1.6 * exp(-dot(ff, ff) * 9) * exp(-z * 0.10); gain = 1;
                on += avenue * 0.35 * (0.2 + sp) * exp(-z * 0.06); pane = max(pane, avenue * 0.6);
            }
            if (open) {       // the wet square mirrors the storeys above it, lows at the far side
                float b2 = deep * 0.9 + 0.03, s2 = spec.sample(smp, float2(p.x / u.w, b2)).x; band = b2;
                lit += bandColour(b2) * s2 * s2 * (0.25 + 0.75 * noise(float2(p.x / (2.2 * pt), deep * 1.5))) * 0.75 * (1 - 0.6 * deep) * u.p3 * night; pane = 0;
            }
            float3 c = bandColour(band); float hollow = 1 - b.z;
            lamps = (c * on * pane * gain * (0.5 + 1.6 * sp * sp) + c * hollow * hollow * sp * 0.55) * u.p3 * night; lit += lamps;
        }
        // lanes of traffic between the rows of buildings
        if (night > 0 && u.p6 > 0) for (int i = 0; i < 6; ++i) {
            float zl = i < 2 ? -0.09 : i < 4 ? -0.28 : -0.47, yl = 0.10 + 0.13 * float(i % 2) + (i < 2 ? 0.22 : i < 4 ? 0.09 : 0.0); if (z < zl) continue;
            float gap = 0.61 + 0.17 * float(i), way = i & 1 ? 1.0 : -1.0, q = p.x * L.px / gap + 0.37 * float(i) + way * st[9] * (3 + float(i)) / 64, id = floor(q);
            float2 jt = hash2(uint(int(id) & 1023) + uint(i) * 2048u); if (jt.x + jt.y > 1.2) continue; yl += 0.09 * (jt.y - 0.5);
            float dx = (fract(q) - 0.25 - 0.5 * jt.x) * gap * L.H / dot1, dy = (Y - (L.yc + (yl - L.yc) * DCAM / (zl + DCAM))) * L.H / dot1, tail = dx * way > 0 ? 5.0 : 0.6;
            lit += (way > 0 ? float3(1.6, 0.18, 0.06) : float3(1.3, 1.25, 1.1)) * 0.8 * exp(-dx * dx / (tail * tail) - dy * dy * 4.0) * u.p6 * night;
        }
        float hazeT = plain ? 1 - (1 - 0.16) * exp(-(z - 0.1) * 0.22) : 0.03 + 0.17 * (z + 0.7);
        float3 air3 = mix(sr * 0.25 + sg * 0.5 + sb * 0.8, sr + sg + sb, plain ? 1 - exp(-z * 0.12) : 0.0) + gold * glow * (0.08 + 0.25 * shaft);
        if (plain) { float tex = fbm(float2(p.x * L.px * 9, log2(z + 1) * 9), 3); lit *= 0.45 + 1.1 * tex; }
        lit = mix(lit, air3, saturate(hazeT * u.p5));
        col = mix(sky, lit, a.w);
    }
    float lx = abs(p.x - u.pos * u.w), line = smoothstep(0.5 * pt + 0.5, 0.5 * pt - 0.5, lx), side = smoothstep(2.6 * pt, 1.0 * pt, lx);
    float hov = u.hover * smoothstep(0.5 * pt + 0.5, 0.5 * pt - 0.5, abs(p.x - u.mouseX));
    {   // beacons on the highest spires, on the beat
        int c = clamp(int(p.x / L.step), 0, L.cols - 1); float4 q = rows[c]; float by = (Y - q.x) * L.H / dot1 - 1, bx = q.y * q.z * L.H / dot1;
        if (q.x > 0.6 && q.w > 0.8) col += float3(2.2, 0.10, 0.05) * exp(-(bx * bx + by * by) * 1.4) * smoothstep(0.3, -0.3, d) * (0.25 + 0.75 * st[6] * exp(-3 * fract(u.beat * 0.5 + (q.w > 0.9 ? 0.5 : 0.0))));
    }
    if (dark) {
        col += float3(1.0, 0.5, 0.2) * (exp(-r * 7) * 0.4 + exp(-r * 2.2) * 0.06 * (1 - 0.5 * a.w)) * u.p7;
        col = aces(col) * (1 - 0.45 * side);
        col = mix(col, float3(0.8, 0.9, 1.0), hov * 0.5);
        return float4(max(mix(col, float3(1.6, 1.4, 1.1), line), 0.0), 1);
    }
    // Light mode: pale haze over paper, the sunlit city white with blue shadows, the coming one grey
    float3 paper = bgCol(u); float g1 = saturate(exp(-r * 1.6) * (0.35 + 0.65 * shaft) * u.p7);
    float3 page = paper * mix(float3(1), mix(mix(float3(0.93, 0.95, 0.99), float3(0.58, 0.80, 1.04), day), float3(1.0, 0.86, 0.74), near), 0.85 * exp(-alt * 2.2) * min(u.p5, 1.5));
    page = mix(page, float3(0.50, 0.55, 0.70), saturate(alt * 5) * 0.55 * world.w * saturate(0.35 + 1.5 * world.b));
    page = mix(page, float3(1.0, 0.78, 0.48), g1 * 0.75);
    page = mix(page, float3(1.0, 0.42, 0.10), smoothstep(0.075, 0.066, r / sqrt(wide)));
    if (a.w > 0) {
        float y = groundY(z, Y, L); bool plain = z > ROWZ1[0];
        float3 sunny = mix(float3(1.06, 0.74, 0.46), float3(1.02, 0.95, 0.84), noon) * mix(0.86, 1.0, saturate(b.w * 1.4)) * mix(float3(1), district, 0.6), shade = mix(float3(0.21, 0.13, 0.19), float3(0.11, 0.16, 0.27), noon);
        float3 played = mix(shade * (0.4 + 0.6 * b.z), sunny, saturate(sunlit * 1.3)), coming = float3(0.31, 0.345, 0.40) * (0.45 + 0.55 * b.z) * (0.95 + 0.3 * a.y) + rim * float3(0.9, 0.45, 0.12);
        coming = mix(coming, float3(1.0, 0.72, 0.30), plain ? 0.0 : saturate(dot(lamps, float3(0.33)) * 1.1));
        float3 body = mix(coming, played, smoothstep(-0.05, 0.12, d));
        body = mix(body, page, saturate((plain ? 1 - 0.75 * exp(-(z - 0.1) * 0.35) : 0.02 + 0.12 * (z + 0.7)) * min(u.p5, 1.5)));
        page = mix(page, body, a.w);
    }
    page = mix(page, float3(0.2, 0.25, 0.35), hov * 0.5);
    page = mix(mix(page, float3(1), side * 0.7), hotCol(u), line);
    return float4(max(page, 0.0), 1);
}
