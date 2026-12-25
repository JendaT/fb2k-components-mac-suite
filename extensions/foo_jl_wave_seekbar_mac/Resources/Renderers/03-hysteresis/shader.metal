// 03 Hysteresis: ferrofluid in the shape of the track. The cursor is a magnet; behind it the fluid stands as a
// lattice of liquid spikes that stay, ahead of it the fluid is a black mirror. See NOTES.md.

#define NS 12              // onset slots
#define ST_SIG 0
#define ST_PLAY 1
#define ST_BASS 2
#define ST_NORM 3
#define ST_AGE 4
#define ST_STR 20
#define WSPD 520.0f        // height wave speed through the lattice, pt/s
#define WSIG 58.0f         // its width, pt
#define JC 8               // lattice row that lies on the centre line

// ---------- the lattice: hexagonal, jittered, one site per texel of `site` / `geom` ----------
struct Lat { float P, rowH, cy; };
inline Lat lat(constant U& u) {
    Lat L;
    L.P = max(max(0.135 * u.h, 8.0 * u.scale) * u.p1, u.w / 1000.0);
    L.rowH = 0.8660254 * L.P; L.cy = u.h * 0.5;
    return L;
}
inline float2 sitePos(int i, int j, Lat L) {
    float2 jit = hash2(uint(i) * 16u + uint(j) + 77u) - 0.5;
    return float2((float(i) - 0.5 + 0.5 * float(j & 1)) * L.P, L.cy + float(j - JC) * L.rowH) + jit * L.P * float2(0.30, 0.16);
}
inline float frontPos(constant U& u) { return u.sinceSeek < 0.6 ? mix(u.seekFrom, u.pos, smoothstep(0.0, 0.4, u.sinceSeek)) : u.pos; }

// kick waves through the played lattice, closed form. d: points behind the cursor
inline float waveAt(const device float* st, float d, constant U& u) {
    float wave = 0;
    for (int k = 0; k < NS; ++k) {
        float age = st[ST_AGE + k], str = st[ST_STR + k];
        if (str <= 0) continue;
        float q = (d - age * WSPD) / WSIG;
        wave += str * exp(-age / 1.0) * exp(-q * q);
    }
    return min(wave, 1.3) * st[ST_PLAY] * u.p5 * exp(-max(d, 0.0) / 1300.0) * smoothstep(-10.0, 30.0, d);
}

struct Sh { float d; float2 g; };   // signed distance (px, inside > 0) and its gradient
inline Sh shapeEnv(float2 e, float2 de, float py, constant U& u) {
    float cy = u.h * 0.5, Hh = u.h * 0.46, thr = 0.8 * u.scale;
    bool up = py < cy;
    float ee = max((up ? e.x : e.y) * Hh, thr), sl = up ? de.x : de.y, inv = rsqrt(1 + sl * sl);
    float dv = ee - abs(py - cy);
    inv = mix(inv, 1.0, saturate(-dv / (4.0 * u.scale)));      // far outside, the plain vertical distance is the honest one
    Sh s; s.d = dv * inv; s.g = float2(sl, up ? 1.0 : -1.0) * inv; return s;
}
inline Sh shapeRidge(float px, float py, float cx, float halfW, float halfH, constant U& u) {
    float t = (py - u.h * 0.5) / halfH;
    Sh s; s.d = halfW * (1 - t * t) - abs(px - cx); s.g = float2(px > cx ? -1.0 : 1.0, -2 * halfW * t / halfH); return s;
}
inline Sh smaxSh(Sh a, Sh b, float k) {
    float h = saturate(0.5 + 0.5 * (a.d - b.d) / k);
    Sh s; s.d = mix(b.d, a.d, h) + k * h * (1 - h); s.g = mix(b.g, a.g, h); return s;
}
inline float ridgeHalfW(Lat L) { return 0.2 * L.P; }
inline float ridgeHalfH(constant U& u, float playE, float bassE) { return u.h * 0.46 * mix(0.35, 0.80 + 0.18 * bassE, playE); }

// ---------- one thread: peak normalisation (once per track), eased state, recent onsets ----------
kernel void bake(constant U& u [[buffer(0)]], const device float4* fineFeat [[buffer(4)]], device float* st [[buffer(8)]],
                 texture2d<float> track [[texture(0)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x != 0 || gid.y != 0) return;
    float sig = 1 + track.read(uint2(517, 5)).w * 100 + track.read(uint2(2011, 2)).w * 10 + track.read(uint2(3301, 0)).y + u.dur;
    if (st[ST_SIG] != sig) {
        float pk = 0.02, run = 0;
        int W = int(track.get_width());
        for (int i = 0; i < W; ++i) { float4 l = track.read(uint2(i, 0)), r = track.read(uint2(i, 1)); run += (max(max(-l.x, l.y), max(-r.x, r.y)) - run) * 0.2; pk = max(pk, run); }
        st[ST_NORM] = 1.0 / pk;
        st[ST_SIG] = sig; st[ST_PLAY] = u.playing; st[ST_BASS] = u.bass * u.playing;
    }
    st[ST_PLAY] += (u.playing - st[ST_PLAY]) * (1 - exp(-u.dt * 5));
    st[ST_BASS] += (u.bass * u.playing - st[ST_BASS]) * (1 - exp(-u.dt * 16));
    // the last kicks before now (peaks of the bass band that stand out of what came just before), for the closed-form waves
    int now = int(u.t * u.fineRate), cnt = 0, fc = int(u.fineCount);
    float lastAge = -1;
    int near = fineFrames(u, 2), reach = fineFrames(u, 112), b0 = fineFrames(u, 3), b1 = fineFrames(u, 8);
    for (int k = near; k < reach && cnt < NS; ++k) {
        int i = now - k; if (i < 9 || i + 2 >= fc) continue;
        float b = fineFeat[i].x;
        if (b < 0.25 || b < fineFeat[i - 1].x || b <= fineFeat[i + 1].x || b < fineFeat[i - near].x || b < fineFeat[i + near].x) continue;
        float lo = b; for (int m = b0; m <= b1; ++m) lo = min(lo, fineFeat[i - m].x);
        float str = 1.3 * saturate((b - lo) * 2.6 - 0.15) * saturate(b * 1.5) * (0.6 + 0.4 * saturate(fineFeat[i].w * 3.0 + fineFeat[i - 1].w * 3.0));
        float age = u.t - (float(i) + 0.5) / u.fineRate;
        if (str < 0.05 || (lastAge > 0 && age - lastAge < 0.12)) continue;
        st[ST_AGE + cnt] = age; st[ST_STR + cnt] = age < u.sinceSeek ? str : 0.0; ++cnt; lastAge = age;
    }
    for (; cnt < NS; ++cnt) { st[ST_AGE + cnt] = 9; st[ST_STR + cnt] = 0; }
}

// outline of the fluid at display resolution: peak envelope, smoothed like surface tension would
fragment float4 envPass(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float* st [[buffer(8)]], texture2d<float> track [[texture(0)]]) {
    // a true convolution over the track's own columns; the 4-norm keeps the peaks' height while the outline flows
    float W = float(track.get_width()), c = in.uv.x * W - 0.5, sg = max(2.6 * u.scale * W / u.w, 1.5);
    int i0 = int(floor(c - 2.6 * sg)), i1 = int(ceil(c + 2.6 * sg));
    float2 acc = 0; float ws = 0;
    for (int i = i0; i <= i1; ++i) {
        int k = clamp(i, 0, int(W) - 1);
        float4 l = track.read(uint2(k, 0)), r = track.read(uint2(k, 1));
        float2 e = pow(min(float2(max(-l.x, l.y), max(-r.x, r.y)) * st[ST_NORM], 1.0), float2(0.62));
        float d = (float(i) - c) / sg, w = exp(-0.5 * d * d);
        acc += w * e * e * e * e; ws += w;
    }
    return float4(sqrt(sqrt(acc / ws)), 0, 1);
}

// ---------- one spike per lattice site. site: r amplitude 0..1 (a damped spring), g its velocity, a initialised.
// geom: r height px, g base radius px, ba lean of the apex px ----------
kernel void sitePass(constant U& u [[buffer(0)]], const device float4* segs [[buffer(5)]], const device float* st [[buffer(8)]],
                     texture2d<float> track [[texture(0)]],
                     texture2d<float, access::read> src [[texture(8)]], texture2d<float, access::write> dst [[texture(9)]],
                     texture2d<float, access::write> geom [[texture(10)]], texture2d<float> envT [[texture(11)]],
                     uint2 gid [[thread_position_in_grid]]) {
    Lat L = lat(u);
    int i = int(gid.x), j = int(gid.y);
    float2 c = sitePos(i, j, L);
    float4 s = src.read(gid);
    float3 hh = hash3(uint(i) * 16u + uint(j) + 913u);
    float xt = c.x / u.w, Hh = u.h * 0.46, playE = st[ST_PLAY], bassE = st[ST_BASS];
    bool exists = xt > 0.0 && xt < 1.0;

    // size from this place in the track: loud = wide and tall, bright = slender, punchy = taller
    float2 e0 = envT.sample(smp, float2(xt, 0.5), level(0)).xy;
    float loud = max(e0.x, e0.y);
    float cen = saturate(trackRow(track, xt, 3).y * 1.6), crest = saturate(trackRow(track, xt, 0).w * 0.25);
    float R0 = min(L.P * (0.27 + 0.30 * loud) * (0.78 + 0.44 * hh.x) * (1.08 - 0.22 * cen) * (1 + 3.0 * u.p2), 0.6 * L.P);
    // a spike needs fluid under its whole foot: clearance to the outline at the centre and at both sides
    float2 eL = envT.sample(smp, float2(xt - R0 / u.w, 0.5), level(0)).xy, eR = envT.sample(smp, float2(xt + R0 / u.w, 0.5), level(0)).xy;
    float2 em = min(e0, min(eL, eR)) * Hh;
    float dEdge = min(em.x - (L.cy - c.y), em.y - (c.y - L.cy)) - 1.0 * u.scale;
    float R = min(R0, 0.92 * dEdge);
    exists = exists && R > 0.5 * R0 && R > 1.5 * u.scale;
    // section boundaries: a lane with no spikes
    for (int k = 1; k < int(u.segCount); ++k) if (abs(segs[k].x * u.w - c.x) < 0.5 * L.P) exists = false;

    float cx = frontPos(u) * u.w;
    float target = exists && c.x + 0.6 * R < cx ? 1.0 : 0.0;
    float a = s.r, v = s.g;
    if (s.a < 0.5) { a = target; v = 0; }                 // fresh texture (open, resize): start settled
    else {
        float w0 = 6.2831853 * (target > 0.5 ? mix(2.3, 3.3, hh.y) : 2.0), zeta = target > 0.5 ? 0.30 : 0.75;
        int n = int(clamp(ceil(u.dt * 240.0), 1.0, 8.0)); float h = min(u.dt, 0.05) / float(n);
        for (int k = 0; k < n; ++k) { v += h * (w0 * w0 * (target - a) - 2 * zeta * w0 * v); a += h * v; }
        a = clamp(a, -0.3, 1.8);
    }
    dst.write(float4(a, v, 0, 1), gid);

    // live part: the magnet's crown and the kick waves, closed form
    float d = (u.pos * u.w - c.x) / u.scale;              // points behind the cursor
    float wave = waveAt(st, d, u);
    float gq = d / 58.0, g = exp(-gq * gq) * u.p5;
    float asp = (2.5 + 1.2 * cen + 0.9 * crest) * mix(0.6, 1.3, hh.z);
    float H = max(a, 0.0) * R * asp * u.p0 * (1 + 0.42 * wave) * (1 + g * (0.15 + 0.95 * bassE) * (0.3 + 0.7 * playE));
    float2 lean = R * float2(0.78 * g * (0.3 + 0.7 * bassE) * (0.3 + 0.7 * playE) + 0.45 * wave + 0.14 * (hh.y - 0.5), 0.14 * (hh.x - 0.5));
    float ll = length(lean); lean *= min(1.0, 0.8 * R / max(ll, 1e-4));
    geom.write(float4(H, R, lean), gid);
}

// ---------- the liquid surface as a height field in device pixels. r height, g signed distance to the outline,
// b spike part, a position up the spike 0..1 ----------
fragment float4 heightPass(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float* st [[buffer(8)]],
                           texture2d<float> envT [[texture(8)]], texture2d<float> geom [[texture(9)]]) {
    float2 p = in.position.xy;
    Lat L = lat(u);
    float px1 = 1.0 / u.w, xt = p.x * px1, cy = L.cy, Hh = u.h * 0.46;
    float playE = st[ST_PLAY], bassE = st[ST_BASS], cx = frontPos(u) * u.w, posx = u.pos * u.w;

    float2 eC = envT.sample(smp, float2(xt, 0.5)).xy;
    float2 de = clamp((envT.sample(smp, float2(xt + 1.5 * px1, 0.5)).xy - envT.sample(smp, float2(xt - 1.5 * px1, 0.5)).xy) * Hh / 3.0, -3.0, 3.0);
    Sh f = smaxSh(shapeEnv(eC, de, p.y, u), shapeRidge(p.x, p.y, cx, ridgeHalfW(L), ridgeHalfH(u, playE, bassE), u), 5.0 * u.scale);
    if (f.d < -1.5) return float4(0, max(f.d, -60.0), 0, 0);

    // meniscus dome
    float wm = 13.0 * u.scale, Hm = wm * u.p7 * 11.0, tm = saturate(f.d / wm);
    float h = Hm * (1 - (1 - tm) * (1 - tm));
    float body = smoothstep(0.0, wm, f.d);

    // the mirror ahead of the magnet: a ring per onset running out through the fluid, and a bass swell
    float rl = length(p - float2(posx, cy)), rip = 0;
    for (int i = 0; i < NS; ++i) {
        float age = st[ST_AGE + i], str = st[ST_STR + i];
        if (str <= 0 || age > 1.1) continue;
        float q = (rl - age * 260.0 * u.scale) / (7.0 * u.scale);
        rip += str * exp(-age / 0.34) * exp(-q * q) * cos(q * 2.2);
    }
    float ahead = (p.x - posx) / u.scale;
    float swell = bassE * exp(-max(ahead, 0.0) / 240.0) * sin(ahead * 0.105 - u.time * 9.0) * smoothstep(0.0, 14.0, ahead);
    h += body * (rip * 2.0 + swell * 1.1) * u.scale * playE * u.p5;

    // spikes: an oblique cone on every lattice site near this pixel
    float hs = 0, lam = 0;
    int j0 = int(round((p.y - cy) / L.rowH)) + JC;
    for (int j = max(j0 - 1, 0); j <= min(j0 + 1, 15); ++j) {
        int i0 = int(round(p.x / L.P + 0.5 - 0.5 * float(j & 1)));
        for (int i = max(i0 - 1, 0); i <= min(i0 + 1, 1023); ++i) {
            float4 gm = geom.read(uint2(i, j));
            if (gm.x < 0.02) continue;
            float2 e = p - sitePos(i, j, L), dl = gm.zw; float R = gm.y;
            float C = dot(e, e) - R * R; if (C >= 0) continue;
            // level sets of an oblique cone: circle of radius R(1-l) centred at l*lean. Largest l that still holds this pixel
            float A = dot(dl, dl) - R * R, B = 2 * R * R - 2 * dot(e, dl);
            float l = saturate((-B + sqrt(max(B * B - 4 * A * C, 0.0))) / (2 * A));
            l = 1 - sqrt((1 - l) * (1 - l) + 0.0006);                    // a rounded tip
            float hc = gm.x * (0.22 * l + 0.78 * pow(max(l, 0.0), 1.9)); // flared foot, slender neck
            if (hc > hs) { hs = hc; lam = l; }
        }
    }
    hs *= smoothstep(0.0, 2.0 * u.scale, f.d);
    h += hs;
    // behind the magnet the pool between the spikes stays agitated: it shatters the strip lights into glints
    float played = smoothstep(0.0, -0.8 * L.P, p.x - cx);
    h += body * played * 0.55 * u.scale * (noise(p / (3.6 * u.scale)) + 0.5 * noise(p / (1.9 * u.scale) + 31.0) - 0.75) * (1 - smoothstep(0.0, 0.25, lam));

    // hover: the fluid swells a little under the pointer
    if (u.hover > 0.001) {
        float2 mv = p - float2(u.mouseX, clamp(u.mouseY, 0.0, u.h)); float mr = 16.0 * u.scale;
        h += body * u.hover * 5.0 * u.scale * exp(-dot(mv, mv) / (mr * mr));
    }
    return float4(h, min(f.d, 60.0), hs, lam);
}

// ---------- shading ----------
inline float boxL(float x, float c, float w, float aa) { return (1 - smoothstep(w - aa, w + aa, abs(x - c))) * w / max(w, aa); }

struct Scene { float2 size; Lat L; float3 keyC, accC, hotC, bg; float F0, lightMode, dark, tilt, cx, bassE, playE; };

// The studio, as a function of the reflected direction r (x right, y down the screen = towards the camera, z up).
// phi: 0 overhead, +pi/2 the far horizon, -pi/2 the near one.
inline float3 studio(float3 r, float aa, Scene sc, float3 accC, float spike, float lowVis) {
    float phi = atan2(-r.y, r.z);
    float xf = smoothstep(1.0, 0.45, abs(r.x));
    float3 c = float3(0.012, 0.017, 0.028) * smoothstep(2.2, 0.4, abs(phi)) * (1 + 7 * sc.lightMode);
    // a big dim softbox overhead, brighter towards the far side: the mirror's own body
    c += sc.keyC * xf * (0.05 + 0.42 * smoothstep(0.75, 0.05, phi)) * smoothstep(-0.5, 0.1, phi) * (1 - 0.6 * spike);
    // two long strip lights over the far side: the mirror shows them as two lines, the meniscus bends them
    c += sc.keyC * xf * 4.5 * boxL(phi, 0.365, 0.011, aa);
    c += accC * xf * 5.0 * boxL(phi, 0.555, 0.015, aa);
    // a low soft box beyond the far edge, and the dim accent wall on the camera's side
    c += sc.keyC * xf * lowVis * 0.30 * smoothstep(0.75, 1.25, phi) * smoothstep(2.0, 1.5, phi);
    float nearBand = smoothstep(-0.25, -0.8, phi) * smoothstep(-2.8, -2.1, phi) * lowVis;
    c += accC * nearBand * 0.30 * xf;
    // upright tubes on the camera's side: each one draws a streak down every spike
    c += spike * nearBand * (sc.keyC * 7.0 * boxL(r.x, -0.10, 0.085, aa) + accC * 5.0 * boxL(r.x, 0.52, 0.10, aa) + accC * 2.6 * boxL(r.x, -0.66, 0.07, aa));
    return c;
}

// colour of the surface point above ground position q
inline float3 shade(float2 q, Scene sc, constant U& u, const device float* st, texture2d<float> track, texture2d<float> hgt) {
    float2 iv = 1.0 / sc.size;
    float4 c = hgt.sample(smp, q * iv);
    float shd = hgt.sample(smpMip, (q + float2(0, -0.35 * sc.L.P)) * iv, level(3.0)).b / sc.L.P;
    float ao = exp(min(c.g, 0.0) / (3.5 * u.scale));
    float3 tray = sc.bg * (1 + 0.5 * sc.dark * exp(-pow((q.y / u.h - 0.3) / 0.5, 2.0)));
    tray *= (1 - 0.5 * saturate(shd * 1.4)) * (1 - 0.4 * ao);
    if (c.g <= -0.7) return tray;                              // beside the fluid
    float hl = hgt.sample(smp, (q - float2(1, 0)) * iv).r, hr = hgt.sample(smp, (q + float2(1, 0)) * iv).r;
    float hu = hgt.sample(smp, (q - float2(0, 1)) * iv).r, hd = hgt.sample(smp, (q + float2(0, 1)) * iv).r;
    float2 gh = float2(hr - hl, hd - hu) * 0.5;
    float curv = abs(hr + hl - 2 * c.r) + abs(hu + hd - 2 * c.r);
    float cov = smoothstep(-0.7, 0.7, c.g);
    float xt = q.x / u.w;

    float3 v = normalize(float3((xt - 0.5) * 0.25, sin(sc.tilt) + (q.y / u.h - 0.5) * 0.9, cos(sc.tilt)));
    float3 n = normalize(float3(-gh, 1.0));
    float3 r = reflect(-v, n);
    float aa = clamp(curv * 0.8 / (1 + dot(gh, gh)), 0.012, 0.6);
    float4 key = (trackRow(track, xt - 0.006, 4) + trackRow(track, xt - 0.002, 4) + trackRow(track, xt + 0.002, 4) + trackRow(track, xt + 0.006, 4)) * 0.25;
    float3 accC = sc.accC * hsv(atan2(key.y, key.x) / 6.2831853 + 0.5, 0.35 * key.z, 1.0);
    float spike = smoothstep(0.02, 0.12, c.a);
    // deep between the spikes the low lights are hidden by the neighbours
    float dens = saturate(hgt.sample(smpMip, q * iv, level(5.0)).b / (0.9 * sc.L.P));
    float lowVis = 1 - 0.85 * dens * (1 - smoothstep(0.25, 0.8, c.a));
    float3 env = studio(r, aa, sc, accC, spike, lowVis);
    float nv = saturate(dot(n, v));
    float F = sc.F0 + (1 - sc.F0) * pow(1 - nv, 5.0);
    float3 fluid = float3(0.0025, 0.0027, 0.003) + env * F;

    // erupted fluid only: an accent rim from behind, and the glow of the magnet on the faces turned to it
    float rim = pow(1 - nv, 2.2) * smoothstep(0.05, 0.5, c.a) * saturate(0.55 + 0.45 * n.z + 0.5 * -n.y);
    float dxp = (sc.cx - q.x) / u.scale;
    float wave = spike > 0.01 ? waveAt(st, dxp, u) : 0.0;                 // the kick wave also carries light
    fluid += accC * rim * (1.3 + 1.7 * wave) * spike;
    fluid += mix(accC, sc.keyC, 0.5) * wave * spike * 0.28 * smoothstep(0.1, 0.9, c.a);
    float3 lm = normalize(float3(sign(dxp) * 1.0, 0.25, 0.55));
    float mg = exp(-abs(dxp) / 70.0) * (0.35 + 1.4 * sc.bassE) * (0.25 + 0.75 * sc.playE);
    fluid += sc.hotC * mg * spike * (0.9 * pow(saturate(dot(r, lm)), 10.0) + 0.5 * pow(saturate(dot(n, lm)), 3.0) * (0.3 + 0.7 * c.a));

    return mix(tray, fluid, cov);
}

fragment float4 image(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float* st [[buffer(8)]],
                      texture2d<float> track [[texture(0)]], texture2d<float> hgt [[texture(8)]]) {
    float2 p = in.position.xy;
    Scene sc; sc.size = float2(u.w, u.h); sc.L = lat(u);
    float3 ac = accent(u);
    sc.keyC = float3(0.86, 0.93, 1.0); sc.accC = mix(sc.keyC, ac * 2.2, u.p6) * (0.35 + 0.65 * u.p6 / 0.6);
    sc.hotC = mix(sc.keyC, hotCol(u) * 2.4, 0.8);
    sc.bg = bgCol(u); sc.F0 = mix(0.03, 0.14, u.p3); sc.lightMode = 1 - u.dark; sc.dark = u.dark; sc.tilt = u.p4;
    sc.cx = u.pos * u.w; sc.bassE = st[ST_BASS]; sc.playE = st[ST_PLAY];

    // the camera looks from the near edge at an angle: a point at height t appears t*tan(tilt) further up.
    // March the height field down the view ray; remember the closest near miss for a soft silhouette.
    float T = tan(u.p4), tMax = sc.L.P * 0.6 * 4.6 * u.p0 * 2.5 + 9.0 * u.scale * u.p7 * 11.0 + 4.0 * u.scale;
    tMax = min(tMax, (p.y + 2.0) / max(T, 0.01));
    const int N = 28;
    float t = 0, tPrev = tMax, cMin = 1e3, tNear = 0; bool hit = false;
    float2 iv = 1.0 / sc.size;
    if (p.y > u.h * 0.5 && hgt.read(uint2(p)).g <= -1.5) {
        // below the outline there is nothing further down either: the march would end here, next to the pixel itself
        t = T > 0.01 ? tMax / float(N) / 32 : 0;
    } else if (T > 0.01) {
        for (int i = 0; i <= N; ++i) {
            float ti = tMax * (1 - float(i) / float(N));
            float c = ti - hgt.sample(smp, (p + float2(0, ti * T)) * iv).r;
            if (c <= 0) {
                float a = tPrev, b = ti;                    // refine between the last free and the first buried sample
                for (int k = 0; k < 4; ++k) { float m = 0.5 * (a + b); if (m - hgt.sample(smp, (p + float2(0, m * T)) * iv).r > 0) a = m; else b = m; }
                t = 0.5 * (a + b); hit = i > 0; break;
            }
            if (c < cMin && ti > 0.5) { cMin = c; tNear = ti; }
            tPrev = ti;
        }
    }
    float3 col = shade(p + float2(0, t * T), sc, u, st, track, hgt);
    float sil = smoothstep(0.9, 0.0, cMin / max(T, 0.2)) * (t < tNear - 1.0 || !hit ? 1.0 : 0.0);
    if (sil > 0.003) col = mix(col, shade(p + float2(0, (tNear - cMin) * T), sc, u, st, track, hgt), sil);

    // hover line and the exact cursor line
    float posx = u.pos * u.w;
    float hl = u.hover * 0.35 * smoothstep(1.0 * u.scale, 0.3 * u.scale, abs(p.x - u.mouseX));
    col = mix(col, mix(float3(1), float3(0), 1 - u.dark) * 0.6 + col * 0.4, hl);
    float dc = abs(p.x - posx);
    float core = smoothstep(0.75 * u.scale, 0.25 * u.scale, dc * mix(0.6, 1.0, u.dark));
    col += ac * exp(-dc / (2.5 * u.scale)) * 0.35 * (0.3 + 0.7 * u.dark);
    col = mix(col, mix(ac * 0.6, float3(1.5), u.dark), core);

    float3 hi = max(col - 0.8, 0.0); col = min(col, 0.8) + 0.8 * (1 - exp(-hi / 0.8));
    return float4(col, 1);
}
