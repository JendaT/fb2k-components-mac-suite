// 18 Light Band. See NOTES.md.
// st[3]: eased high, eased loudness
// st[0]: lamp height (eased), bass envelope, play ease, rms p95      st[1]: peak p95, lamp x (px), lamp lift (seek), init flag

#define PI 3.14159265

inline float bell(float x) { return exp(-x * x); }          // not with pow: undefined left of 0

kernel void prep(constant U& u [[buffer(0)]], const device float4* fineFeat [[buffer(4)]], device float4* st [[buffer(8)]],
                 texture2d<float> track [[texture(0)]], texture2d<float> stat [[texture(8)]]) {
    float4 a = st[0], b = st[1], c = st[2], e4 = st[3];
    int W = int(track.get_width());
    float fp0 = u.dur + 3.7 * u.p1 + 11.0 * track.read(uint2(W / 3, 0)).z + 23.0 * track.read(uint2(W / 2, 1)).z + 31.0 * track.read(uint2(2 * W / 3, 5)).w + u.segCount;
    bool dirty = b.w < 0.5 || abs(fp0 - c.x) > 1e-5 || stat.read(uint2(7, 1)).x < 1.0;
    c.x = fp0; c.y = dirty ? 1 : 0;
    if (dirty) {
    // per-track normalisation: 95th percentile of rms and of peak (64-bin histograms)
    uint hr[64], hp[64];
    for (int i = 0; i < 64; ++i) { hr[i] = 0; hp[i] = 0; }
    for (int i = 0; i < W; ++i) {
        float4 l = track.read(uint2(i, 0)), r = track.read(uint2(i, 1));
        float rm = max(l.z, r.z), pk = max(max(-l.x, l.y), max(-r.x, r.y));
        hr[int(clamp(rm * 64, 0.0, 63.0))]++; hp[int(clamp(pk * 64, 0.0, 63.0))]++;
    }
    float r95 = 1, p95 = 1; uint ar = 0, ap = 0, lim = uint(float(W) * 0.95); bool fr = false, fp = false;
    for (int i = 0; i < 64; ++i) {
        ar += hr[i]; ap += hp[i];
        if (!fr && ar >= lim) { r95 = (float(i) + 1) / 64; fr = true; }
        if (!fp && ap >= lim) { p95 = (float(i) + 1) / 64; fp = true; }
    }
    a.w = max(r95, 0.02); b.x = max(p95, 0.04);
    }
    // bass envelope read back from the fine features: no state needed
    float env = 0; int fi = int(u.t * u.fineRate), fc = int(u.fineCount);
    for (int k = 0; k < fineFrames(u, 24); ++k) {
        int j = clamp(fi - k, 0, max(fc - 1, 0));
        env = max(env, fineFeat[j].x * exp(-float(k) / (u.fineRate * 0.16)));
    }
    bool first = b.w < 0.5;
    float play = u.playing;
    float kp = first ? 1 : 1 - exp(-u.dt * 5);
    a.z = mix(a.z, play, kp);
    float target = mix(0.5, 0.5 + 0.25 * env, a.z);
    a.x = mix(a.x, target, first ? 1 : 1 - exp(-u.dt * 30));
    a.y = mix(a.y, env * a.z, first ? 1 : 1 - exp(-u.dt * 30));
    // the seek: the head swings from the old place to the new in 0.5 s, lifted on the way
    float r = saturate(u.sinceSeek / 0.5), e = r * r * (3 - 2 * r);
    b.y = mix(u.seekFrom, u.pos, e) * u.w;
    b.z = sin(PI * r);
    e4.x = mix(e4.x, u.high, first ? 1 : 1 - exp(-u.dt * 5));
    e4.y = mix(e4.y, u.loud, first ? 1 : 1 - exp(-u.dt * 8));
    b.w = 1;
    st[0] = a; st[1] = b; st[2] = c; st[3] = e4;
}

// stat row 0: band half-width L, R; peak reach L, R (fractions of the half height)
// stat row 1: groove pitch (2.2..5.5), ripple, tail weight, signed distance to the nearest section start (columns)
kernel void bake(constant U& u [[buffer(0)]], const device float4* segs [[buffer(5)]], const device float4* st [[buffer(8)]],
                 texture2d<float> track [[texture(0)]], texture2d<float, access::write> o [[texture(8)]], uint2 g [[thread_position_in_grid]]) {
    if (st[2].y < 0.5) return;
    int W = int(track.get_width()), x = int(g.x);
    if (g.y == 0) {
        float4 l = track.read(uint2(x, 0)), r = track.read(uint2(x, 1));
        float r95 = st[0].w, p95 = st[1].x, k = u.p1;
        float wl = 0.76 * k * pow(l.z / r95, 0.8), wr = 0.76 * k * pow(r.z / r95, 0.8);
        float pl = 0.95 * k * pow(max(-l.x, l.y) / p95, 0.8), pr = 0.95 * k * pow(max(-r.x, r.y) / p95, 0.8);
        wl = min(wl, 0.9); wr = min(wr, 0.9);
        o.write(float4(wl, wr, clamp(pl, wl, 0.97), clamp(pr, wr, 0.97)), g);
    } else {
        // preview head: the pitch opens before the loud passage arrives; smoothed so the grooves fan gently
        float acc = 0, wsum = 0;
        for (int j = -6; j <= 6; ++j) {
            float m = 0;
            for (int i = 0; i < 8; ++i) m = max(m, track.read(uint2(clamp(x + j * 10 + i * 8, 0, W - 1), 5)).y);
            float w = 1 - abs(float(j)) / 7; acc += m * w; wsum += w;
        }
        float look = saturate(acc / wsum * 1.25);
        float4 f = track.read(uint2(x, 2)), l = track.read(uint2(x, 0));
        float sd = 1e4;
        for (int k = 1; k < int(u.segCount); ++k) { float dd = float(x) - segs[k].x * float(W); if (abs(dd) < abs(sd)) sd = dd; }
        o.write(float4(mix(2.2, 5.5, look), f.z, saturate((l.w - 2.5) / 6), clamp(sd, -400.0, 400.0)), g);
    }
}

inline float3 spectrum(float t) {   // 0 violet .. 1 red, with soft ends
    float3 x = (t - float3(0.80, 0.52, 0.24)) * float3(5.0, 5.88, 6.67);
    float v = (t - 0.06) * 11.1;
    float3 c = exp(-x * x); c.r += 0.22 * exp(-v * v);
    return c * smoothstep(0.0, 0.12, t) * smoothstep(1.0, 0.85, t);
}

// grating: g = d sin(theta) in units where the visible range is 0.4..0.7; orders 1..6 overlap and wash out as they do on a disc
inline float3 grating(float g) {
    float3 c = 0;
    for (int m = 1; m <= 6; ++m) { float t = (g / float(m) - 0.4) / 0.3; if (t > 0 && t < 1) c += spectrum(t) * (m < 3 ? 1.0 : 0.8); }
    return c;
}

// The thread of lacquer the stylus lifts: a coil of NS steps from the needle (0, 0), once a frame. xy: the point, z: how near the viewer
#define NS 110
struct Swarf { float sq, L, Rm; };
static Swarf swarfOf(constant U& u, const device float4* st) {
    Swarf s; s.sq = min(u.scale * 0.5, u.h * 0.5 / 130);
    float edgeSw = u.sinceSeek < 1.2 && u.pos * u.w > u.seekFrom * u.w ? smoothstep(0.7, 0.1, u.sinceSeek) : 0.0;
    s.L = (150 + 190 * sqrt(st[3].x) + 160 * edgeSw) * s.sq * (0.4 + u.p7); s.Rm = 16 * s.sq; return s;
}
kernel void windCoil(constant U& u [[buffer(0)]], const device float4* st [[buffer(8)]], device float4* coil [[buffer(9)]], uint i [[thread_position_in_grid]]) {
    if (i == 0) { coil[0] = float4(0); return; }
    Swarf s = swarfOf(u, st); float play = st[0].z, Hs = 0.56 * (u.h * 0.5);
    float turns = s.L / (30 * s.sq), spin = u.time * 6 * play;
    float sway = 0.10 * sin(u.time * 1.3) * play;
    float t = float(i) / float(NS), ph = 2 * PI * turns * t - spin;
    float R = s.Rm * (0.10 + 0.90 * pow(t, 0.55));
    float2 axp = float2(-s.L * t, -Hs * (1 + sway * t) * (1 - pow(1 - t, 2.4)) + 0.5 * Hs * t * t * t);
    float2 c = axp + R * float2(0.75 * sin(ph) + 0.75 * sin(spin) * (1 - t), cos(ph) - cos(spin) * (1 - t));
    coil[i] = float4(c, 0.5 + 0.5 * sin(ph + 1.2), 0);
}

fragment float4 surface(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float4* fineFeat [[buffer(4)]], const device float4* st [[buffer(8)]],
                        const device float4* coil [[buffer(9)]], texture2d<float> track [[texture(0)]], texture2d<float> spec [[texture(1)]], texture2d<float> stat [[texture(8)]]) {
    float2 p = in.position.xy;
    float q = u.scale * 0.5, H2 = u.h * 0.5, yp = p.y - H2, yv = yp / H2, ay = abs(yv);
    float px = 1 / u.w;
    float4 sa = stat.sample(smp, float2(in.uv.x - 0.6 * px, 0.25)), sb = stat.sample(smp, float2(in.uv.x + 0.6 * px, 0.25));
    float4 s0 = 0.5 * (sa + sb);
    float4 s1 = stat.sample(smp, float2(in.uv.x, 0.75));
    float d1 = stat.sample(smp, float2(in.uv.x + 2 * px, 0.75)).x, d0 = stat.sample(smp, float2(in.uv.x - 2 * px, 0.75)).x;

    float hL = st[0].x, bassE = st[0].y, play = st[0].z, xL = st[1].y, lift = st[1].z;
    float loudE = st[3].y;
    float xN = u.pos * u.w;
    float dxl = (p.x - xL) / u.w, adx = abs(dxl);
    float lampI = mix(0.8, 0.75 + 0.5 * loudE, play) * (1 + 0.5 * lift);
    float hLn = (hL + 0.5 * lift) * 2;                       // 1 at rest
    float tight = 1 - u.p4 * 0.25 * (hLn - 1);               // lamp up: the band tightens
    float dark = u.dark;

    // ---- which side: cut (played) or uncut lacquer
    float cut = p.x < xN ? 1 : 0, edgeGlow = 0;
    if (u.sinceSeek < 1.2) {
        float sf = u.seekFrom * u.w;
        if (xN > sf && p.x > sf && p.x < xN) {               // forward: cut in a streak, from the centre outward
            float front = sf + 3 * u.sinceSeek * u.w, back = (front - p.x) / (0.06 * u.w);
            cut = smoothstep(0.0, 0.06, back - ay);
            edgeGlow = 0.7 * exp(-abs(back - ay) * 22) * step(p.x, front) * smoothstep(0.6, 0.3, u.sinceSeek);
        } else if (xN < sf && p.x >= xN && p.x < sf) {       // backward: the lacquer closes over the grooves, from the edges inward
            float front = sf - 3 * u.sinceSeek * u.w, back = (p.x - front) / (0.06 * u.w);
            cut = 1 - smoothstep(0.0, 0.06, back - (1 - ay));
            edgeGlow = 0.6 * exp(-abs(back - (1 - ay)) * 22) * step(front, p.x) * smoothstep(0.6, 0.3, u.sinceSeek);
        }
    }

    // ---- grooves: stack coordinate, analytically prefiltered
    float d = s1.x * q * u.p0, dd = (d1 - d0) * q * u.p0 / 4;
    float g = yp / d, gx = -yp * dd / (d * d), gy = 1 / d;
    float fw2 = gx * gx + gy * gy;
    float a1 = exp(-4.93 * fw2), a2 = exp(-19.7 * fw2);
    float c1 = cos(2 * PI * (g - 0.5)), c2 = cos(4 * PI * (g - 0.5));
    float lineP = 0.36 + 0.56 * a1 * c1 + 0.20 * a2 * c2;    // bright wall of each V
    float n = floor(g), f = g - n;

    // ---- the band: slope distribution -> light
    float sv = yv, s = abs(sv);
    float Wd = max((sv < 0 ? s0.x : s0.y) * tight, 1.3 / H2), Pk = max((sv < 0 ? s0.z : s0.w) * tight, Wd);
    float cell = p.x / (30 * q), ci = floor(cell), cf = cell - ci; cf = cf * cf * (3 - 2 * cf);
    uint hn = uint(int(n) + 4096) * 7919u;
    float M = mix(hash1(hn + uint(ci) * 31u), hash1(hn + uint(ci + 1) * 31u), cf);
    float e = 0.69 * pow(s / Wd, 3.0);
    float D = exp(-e * (0.55 + 0.9 * M));
    float D0 = exp(-e);
    float T = s1.z * smoothstep(Pk, Wd, s) * step(Wd * 0.8, s);

    // what is inside the band: the spectrum at this moment, bass at the centre line, treble at the band's edge
    float sp = spec.sample(smp, float2(in.uv.x, 0.04 + 0.9 * saturate(s / Wd))).x;
    float inner = mix(1.0, 0.62 + 0.75 * saturate(sp * 1.15), saturate(Wd * 4 - 0.2));

    // second octave of the per-groove streaks: short runs of light along each groove
    float cell2 = p.x / (7 * q) + 17.3 * hash1(hn), cj = floor(cell2), cg = cell2 - cj; cg = cg * cg * (3 - 2 * cg);
    float M2 = mix(hash1(hn ^ (uint(cj) * 977u)), hash1(hn ^ (uint(cj + 1) * 977u)), cg);
    float fibre = (0.40 + 0.75 * M) * (0.55 + 0.9 * M2);

    // ---- the lamp: a hot specular core at the stylus, a wide skirt, and the bass sent out along the grooves
    float reach = u.p5;
    float core = exp(-adx / (0.030 * reach * (1 + 0.7 * bassE)));
    float skirt = 1 / (1 + pow(adx / (0.11 * reach), 2));
    float fpos = (u.t - adx / 0.42) * u.fineRate;            // light travels 0.42 strip widths a second
    int fc = max(int(u.fineCount) - 1, 0);
    float sig = 0;
    for (int k = 0; k < 5; ++k) {                            // each onset leaves a short tail behind its front
        float fk = fpos - float(3 * k) * fineStep(u); int fi = int(floor(fk));
        float4 fa = fineFeat[clamp(fi, 0, fc)], fb = fineFeat[clamp(fi + 1, 0, fc)];
        float2 v = mix(fa.xw, fb.xw, fk - floor(fk));
        sig = max(sig, v.y * (0.6 + 0.8 * v.x) * 1.4 * exp(-float(k) * 0.6));
    }
    float pulse = u.p4 * 2 * play * step(0.0, fpos) * saturate(sig) * exp(-adx / (0.35 * reach)) * smoothstep(0.0, 0.015, adx);
    float light = lampI * (1.25 * core + 0.50 * skirt + 1.3 * pulse) + 0.24;
    float whiteF = saturate(1.3 * core + 0.42 * skirt + 0.5 * pulse);

    // ---- diffraction over the whole band: the groove stack is a grating, the angle to the lamp grows with distance
    float theta = sqrt(dxl * dxl * 20 + yv * yv * 0.5) + u.p4 * (0.7 * (hLn - 1) + 0.16 * pulse) + 0.10;
    theta = 1.3 * log(1 + 1.6 * theta);
    float3 rain = grating(0.30 + (0.5 + 0.5 * s1.x / 3.2) * theta * 1.5);
    float rl = max(rain.r, max(rain.g, rain.b));
    float3 rainN = mix(float3(0.62, 0.60, 0.55), rain / max(rl, 0.35), saturate(rl * 2.5));   // hue at even strength; white between orders

    float3 lampC = float3(1.0, 0.82, 0.54);
    float3 hotW = float3(1.0, 0.95, 0.86);

    // glints: one candidate per groove and cell, lit while its slope meets the lamp
    float cw = 9 * q, gi = floor(p.x / cw);
    float3 h = hash3(hn ^ (uint(gi) * 2654435761u));
    float gx0 = (gi + 0.3 + 0.4 * h.x) * cw;
    float yvn = (n + 0.5) * d / H2;
    float phase = 5.0 * (yvn / tight + 0.5 * (gx0 - xL) / u.w) + 0.6 * pulse;
    float prob = u.p2 * (0.06 * D0 + 0.40 * T);
    float ph = fract(h.y + phase);
    float lit = smoothstep(prob, prob * 0.5, ph);
    float sx = max((0.65 + 1.2 * s1.y) * q, 0.6), sy = max(0.5, 0.15 * d);
    float gdx = p.x - gx0, gdy = (f - 0.5) * d;
    float foot = exp(-0.5 * gdx * gdx / (sx * sx)) * exp(-0.5 * gdy * gdy / (sy * sy));
    foot += 0.22 * exp(-abs(gdx) / (2.2 * q)) * exp(-0.5 * gdy * gdy / (0.2 * sy * sy + 0.16)) * smoothstep(0.5 * cw, 0.3 * cw, abs(gdx));
    float glint = lit * foot * (0.5 + 1.0 * h.z * h.z);
    float3 glC = mix(hotW, rainN * 1.5, 0.55 * (1 - whiteF));

    // pointer: a small inspection lamp
    float mdx = (p.x - u.mouseX) / (70 * q);
    float insp = u.hover * exp(-mdx * mdx);

    // the plan on uncut lacquer: one thin line exactly on the coming band's edge (joined across steep steps)
    float Wa = max(yv < 0 ? sa.x : sa.y, 1.3 / H2) * H2, Wb = max(yv < 0 ? sb.x : sb.y, 1.3 / H2) * H2;
    float ypx = ay * H2, eD = max(max(min(Wa, Wb) - ypx, ypx - max(Wa, Wb)), 0.0);
    float envLine = exp(-0.5 * eD * eD / (0.16 * q * q + 0.08));
    float Wm = max(yv < 0 ? s0.x : s0.y, 1.3 / H2);
    float inside = smoothstep(Wm + 1.5 / H2, Wm - 1.5 / H2, ay);
    float pv = u.p6 * 2 * (1 + 1.5 * insp);

    float3 col; float bloom = 0;
    float bandI = D * fibre * lineP * inner;
    if (dark > 0.5) {
        float3 lacquer = float3(0.0042, 0.0042, 0.0052);
        // cut side
        float3 cutC = lacquer * (0.4 + 1.2 * lineP);
        cutC += (lampC * whiteF + rainN * (1 - whiteF) * 0.35) * light * 0.035 * (0.2 + 0.8 * lineP);       // silent grooves: faint lines only
        float3 bandC = mix(rainN * u.p3 * 1.25 + lampC * (1 - u.p3) * 0.5, mix(float3(1.0, 0.50, 0.16), lampC, saturate(D0 * 1.2)), whiteF);
        float3 bl = bandC * light * bandI * 2.3;
        bl /= 1 + 0.55 * max(bl.r, max(bl.g, bl.b));                                                       // shoulder: the core keeps its grooves
        cutC += bl;
        cutC += glC * glint * 1.7 * (0.22 + 0.9 * light);
        cutC += float3(0.75, 0.85, 1.0) * insp * lineP * 0.05;

        // uncut side: black lacquer, one soft reflection of the lamp, the plan line
        float refl = 0.050 * exp(-adx / 0.16) * bell((yv + 0.15) / 0.55) + 0.16 * exp(-adx / 0.022) * exp(-yv * yv / 0.10);
        float3 mirC = lacquer + lampC * lampI * refl * (1 + 0.8 * pulse);
        mirC += float3(0.62, 0.74, 1.0) * 0.016 * pv * inside * (0.6 + 1.2 * skirt);
        mirC += mix(float3(0.50, 0.62, 0.95), hotW, saturate(core + 0.5 * skirt)) * envLine * pv * (0.085 + 0.20 * skirt + 0.2 * core + 0.2 * pulse);

        col = mix(mirC, cutC, cut);
        bloom += (glint * 1.5 * (0.22 + 0.9 * light) + 0.16 * bandI * core * lampI) * cut;
    } else {
        // silver disc: the band is the part that throws colour
        float lampL = saturate(0.9 * core + 0.55 * skirt + 0.4 * pulse);
        float3 silver = float3(0.70, 0.72, 0.75) * (0.94 + 0.16 * exp(-adx / 0.2) * bell((yv + 0.2) / 0.6));
        float3 cutC = silver * (0.74 + 0.24 * lineP);
        float amt = saturate(D * (0.55 + 0.9 * fibre) * (0.5 + 0.6 * inner));
        float3 irid = mix(float3(dot(rainN, float3(0.33))), rainN, 1.0 + 0.5 * u.p3);
        irid = max(irid, 0.0); irid = irid * (0.25 + 0.75 * irid) * (0.34 + 0.62 * lineP) * (0.80 + 0.5 * lampL);
        irid = mix(irid, float3(1.0, 0.95, 0.84) * (0.50 + 0.75 * lineP), 0.85 * saturate(core * 1.3));
        cutC = mix(cutC, mix(irid, silver * (0.45 + 0.6 * lineP), 0.22), saturate(amt * 1.15));
        cutC += hotW * glint * 0.9 * (0.3 + 0.7 * lampL);
        float3 mirC = float3(0.76, 0.78, 0.81) * (0.92 + 0.16 * exp(-adx / 0.16) * bell((yv + 0.15) / 0.55));
        mirC *= 1 - 0.035 * pv * inside;
        mirC *= 1 - saturate(0.5 * pv * envLine);
        col = mix(mirC, cutC, cut);
        bloom += glint * 0.4 * cut;
    }
    float3 hot = hotCol(u);
    col = mix(col, hot * 0.8, saturate(edgeGlow * (1 - dark) * 0.8));
    col += mix(hot, hotW, 0.5) * edgeGlow * 0.9 * dark; bloom += edgeGlow * 0.3 * dark;

    // ---- swarf: the thread of lacquer the stylus lifts, a coil seen from the side
    float2 rel = p - float2(xN, H2);
    Swarf sw = swarfOf(u, st); float sq = sw.sq, L = sw.L, Rm = sw.Rm;
    float swarf = 0, swT = 0, swF = 0;
    if (u.p7 > 0.001 && rel.x < Rm && rel.x > -L - Rm && rel.y < Rm) {
        float2 prev = float2(0); float best = 1e9;
        for (int i = 1; i <= NS; ++i) {
            float2 c = coil[i].xy;
            float2 pa = rel - prev, ba = c - prev;
            float hh = saturate(dot(pa, ba) / max(dot(ba, ba), 1e-4));
            float dist = length(pa - ba * hh);
            float nearS = coil[i].z;
            dist -= 0.5 * sq * nearS;                                        // the near side of the coil is drawn over the far side
            if (dist < best) { best = dist; swT = float(i) / float(NS); swF = nearS; }
            prev = c;
        }
        best = max(best, 0.0);
        float wth = (0.8 + 0.6 * swT) * sq + 0.3;
        swarf = exp(-0.5 * best * best / (wth * wth)) * smoothstep(1.0, 0.85, swT) * (0.5 + 0.5 * play);
    }
    float3 swC = mix(mix(float3(0.95, 0.45, 0.12), float3(0.55, 0.30, 0.12), saturate(swT * 1.3)), hotW * 1.6, exp(-swT * 9)) * (0.35 + 0.9 * swF);
    col = dark > 0.5 ? col * (1 - 0.8 * saturate(swarf * 1.6)) + swC * swarf * 1.3
                     : mix(col, mix(float3(0.10, 0.09, 0.10), float3(0.42, 0.40, 0.42), swF), saturate(swarf * 1.2));
    bloom += swarf * exp(-swT * 6) * 0.8 * dark;

    // ---- the stylus: a hairline over the full height, and the white-hot cutting point on the centre line
    float dxn = p.x - xN;
    float nv = dxn / (0.8 * q), nd = exp(-0.5 * nv * nv);
    float r2 = dot(rel, rel) / (q * q);
    float point = 2.6 * exp(-r2 / 9) + 0.55 / (1 + r2 / 14)
                + 0.9 * exp(-abs(rel.x) / (26 * q)) * exp(-0.5 * rel.y * rel.y / (0.8 * q * q))      // horizontal flare
                + 0.5 * exp(-abs(rel.y) / (0.45 * H2)) * nd;
    point *= 0.75 + 0.5 * loudE * play + 0.4 * bassE;
    float nI = 0.75;
    if (dark > 0.5) {
        col += hotW * (nd * nI + point);
        bloom += nd * 0.6 + point * 0.8;
    } else {
        col = mix(col, float3(0.10, 0.08, 0.07), saturate(nd * 1.1));
        col = mix(col, float3(1.0, 0.55, 0.12), saturate(0.5 * point));
        col = mix(col, float3(1.0, 0.97, 0.9), saturate(point - 1.2));
        bloom += point * 0.15;
    }

    // pointer hairline
    float md = abs(p.x - u.mouseX);
    float hair = u.hover * exp(-0.5 * md * md / (0.5 * q * q + 0.2)) * 0.35;
    col = dark > 0.5 ? col + float3(0.7, 0.8, 1.0) * hair : mix(col, float3(0.1, 0.12, 0.2), hair);

    return float4(col, bloom);
}

fragment float4 image(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float4* st [[buffer(8)]],
                      texture2d<float> scene [[texture(8)]]) {
    float4 c = scene.sample(smp, in.uv, level(0));
    float b = scene.sample(smpMip, in.uv, level(2)).a * 0.30 + scene.sample(smpMip, in.uv, level(3.5)).a * 0.30 + scene.sample(smpMip, in.uv, level(5)).a * 0.25;
    float3 col = c.rgb + float3(1.0, 0.78, 0.5) * b * 0.5 * (u.dark > 0.5 ? 1.0 : 0.6);
    return float4(col, 1);
}
