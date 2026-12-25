// 06 Reference Beam. Fresnel diffraction of the track (a slit with a phase relief and one prism per section),
// read by a point reference source at the cursor. Played: coherent. Unplayed: the same field under an extended (lamp) source.
#define PI 3.14159265
#define BLK 128
#define ZMAX 200.0

inline float3 lambdas(constant U& u) { return u.p0 * 1.6 * pow(float3(1.13, 1.0, 0.89), float3(u.p3 / 0.6)); }
// Layout, device px: horizon (the slit line) and the half-height of the drawn waveform
inline float horizon(constant U& u) { return floor(u.h * 0.58) + 0.5; }
inline float waveHalf(constant U& u) { return u.h * 0.16; }
inline float thetaMax(constant U& u) { return min(0.55 * horizon(u) / ZMAX, 0.42) * min(u.p6, 1.5); }

// state: 0 next order index, 1 signature, 2 eased playing, 3 ring phase, 4 centre block, 5 block to bake this frame (-1 none),
//        6 1/p95 rms, 7 1/p95 peak, 8 1/p95 loudness
kernel void ctl(constant U& u [[buffer(0)]], texture2d<float> track [[texture(0)]], device float* st [[buffer(8)]]) {
    float sig = u.dur + 13.7 * trackRow(track, 0.37, 5).w + 7.1 * trackRow(track, 0.71, 0).z + 3.1 * u.p0 + 5.3 * u.p3 + 11.0 * u.p5 + 17.0 * u.p6 + u.w * 0.001 + u.h;
    if (sig != st[1]) {
        st[1] = sig; st[0] = 0; st[4] = floor(u.pos * u.w / BLK);
        float3 m = float3(1e-4);
        for (uint i = 0; i < 4096; ++i) {
            float4 l = track.read(uint2(i, 0)), r = track.read(uint2(i, 1));
            m = max(m, float3(max(l.z, r.z), max(max(-l.x, l.y), max(-r.x, r.y)), track.read(uint2(i, 2)).w));
        }
        float hist[3][64]; for (int k = 0; k < 3; ++k) for (int i = 0; i < 64; ++i) hist[k][i] = 0;
        for (uint i = 0; i < 4096; ++i) {
            float4 l = track.read(uint2(i, 0)), r = track.read(uint2(i, 1));
            float3 v = float3(max(l.z, r.z), max(max(-l.x, l.y), max(-r.x, r.y)), track.read(uint2(i, 2)).w) / m;
            for (int k = 0; k < 3; ++k) hist[k][clamp(int(v[k] * 64), 0, 63)] += 1;
        }
        for (int k = 0; k < 3; ++k) {
            float acc = 0; int b = 63;
            for (int i = 0; i < 64; ++i) { acc += hist[k][i]; if (acc >= 0.95 * 4096) { b = i; break; } }
            st[6 + k] = 1 / max(m[k] * (float(b) + 1) / 64, 1e-4);
        }
    }
    int NB = int(ceil(u.w / BLK)), k = int(st[0]), b0 = int(st[4]), blk = -1;
    while (k < 2 * NB + 2) { int off = (k + 1) / 2, b = b0 + ((k & 1) ? off : -off); k++; if (b >= 0 && b < NB) { blk = b; break; } }
    st[0] = float(k); st[5] = float(blk);
    st[2] += (u.playing - st[2]) * (1 - exp(-u.dt / 0.15));
    st[3] = fmod(st[3] + u.p7 * u.dt * st[2], 2 * PI);
}

// Prism phase: every section tilts the light by its own angle (sign alternates, size by kind). x in device px.
inline float2 tiltAt(float x, constant U& u, const device float4* segs) {
    float kq = 2 * PI * thetaMax(u) / lambdas(u).y, ph = 0, th = 0;
    for (int i = 0; i < int(u.segCount); ++i) {
        float a = segs[i].x * u.w, b = segs[i].y * u.w;
        float t = ((i & 1) ? -1.0 : 1.0) * (0.55 + 0.45 * hash1(uint(segs[i].z) * 7u + 3u));
        ph += kq * t * (clamp(x, a, b) - a);
        if (x >= a && x < b) th = t * thetaMax(u);
    }
    return float2(ph, th);
}

fragment float4 tiltF(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float4* segs [[buffer(5)]]) {
    float2 t = tiltAt(in.position.x, u, segs);
    return float4(cos(t.x), sin(t.x), t.y, 0);
}

// Complex aperture per device column: xy = L (re, im), zw = R
fragment float4 aperF(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float4* segs [[buffer(5)]], texture2d<float> track [[texture(0)]], const device float* st [[buffer(8)]]) {
    float x = in.uv.x, px = 1 / u.w;
    float rl = 0, rr = 0, on = 0;
    for (int i = -1; i <= 1; ++i) {
        float xx = x + float(i) * px / 3;
        rl += trackRow(track, xx, 0).z; rr += trackRow(track, xx, 1).z; on = max(on, trackRow(track, xx, 3).x);
    }
    rl = min(rl * st[6] / 3, 1.6); rr = min(rr * st[6] / 3, 1.6);
    float shape = 1.0 - 0.2 * (1 - on * on);
    float g1 = 0, g2 = 0, w1 = 0, w2 = 0;
    for (int i = -48; i <= 48; i += 2) {
        float l = trackRow(track, x + float(i) * px, 2).w, d = float(i);
        float a = exp(-d * d / (2 * 6 * 6)), b = exp(-d * d / (2 * 22 * 22));
        g1 += a * l; w1 += a; g2 += b * l; w2 += b;
    }
    g1 *= st[8] / w1; g2 *= st[8] / w2;
    float ph = clamp(42 * u.p5 * (g1 - g2) / (g2 + 0.12), -7.0, 7.0) + on + tiltAt(in.position.x, u, segs).x;
    float2 e = float2(cos(ph), sin(ph));
    return float4(pow(rl, 0.32) * shape * e, pow(rr, 0.32) * shape * e);
}

kernel void bake(constant U& u [[buffer(0)]], texture2d<float> aper [[texture(8)]], texture2d<float> tilt [[texture(9)]], texture2d<float, access::write> fRG [[texture(10)]],
                 texture2d<float, access::write> fB [[texture(11)]], const device float* st [[buffer(8)]], uint2 gid [[thread_position_in_grid]]) {
    int blk = int(st[5]); if (blk < 0) return;
    int x0 = blk * BLK, gx = int(gid.x); if (gx < x0 || gx >= x0 + BLK) return;
    float hy = horizon(u), yy = float(gid.y) + 0.5; bool up = yy < hy;
    float3 lam = lambdas(u);
    float zf = up ? (hy - yy) / hy : (yy - hy) / (u.h - hy);
    float z = zf * ZMAX + 3.0 / lam.z;
    float3 lz = lam * z, k = PI / lz, Wk = 0.5 * lz + 2, gk = 1.3 / (Wk * Wk);
    int W = min(int(ceil(Wk.x)), 230), aw = int(aper.get_width());
    float4 a0 = aper.read(uint2(gx, 0)); float2 c0 = up ? a0.xy : a0.zw;
    float2 sr = c0, sg = c0, sb = c0; float inc = dot(c0, c0), incw = 1;
    for (int d = 1; d <= W; ++d) {
        int xa = gx - d, xb = gx + d;
        float4 Aa = xa < 0 ? float4(0) : aper.read(uint2(xa, 0)); float4 Ab = xb >= aw ? float4(0) : aper.read(uint2(xb, 0));
        float4 A = Aa + Ab;
        float2 s = up ? A.xy : A.zw; float d2 = float(d * d);
        float3 win = exp(-gk * d2) * step(float3(float(d)), Wk), arg = k * d2;
        float3 cs = cos(arg) * win, sn = sin(arg) * win;
        sr += float2(s.x * cs.x - s.y * sn.x, s.x * sn.x + s.y * cs.x);
        sg += float2(s.x * cs.y - s.y * sn.y, s.x * sn.y + s.y * cs.y);
        sb += float2(s.x * cs.z - s.y * sn.z, s.x * sn.z + s.y * cs.z);
        inc += (up ? dot(Aa.xy, Aa.xy) + dot(Ab.xy, Ab.xy) : dot(Aa.zw, Aa.zw) + dot(Ab.zw, Ab.zw)) * win.y; incw += 2 * win.y;
    }
    // remove the local prism carrier, so the stored field is smooth and the reference rings stay centred on the cursor
    float2 cj = tilt.read(uint2(gx, 0)).xy; cj.y = -cj.y;
    float3 n = 1 / sqrt(lz);
    sr = float2(sr.x * cj.x - sr.y * cj.y, sr.x * cj.y + sr.y * cj.x) * n.x;
    sg = float2(sg.x * cj.x - sg.y * cj.y, sg.x * cj.y + sg.y * cj.x) * n.y;
    sb = float2(sb.x * cj.x - sb.y * cj.y, sb.x * cj.y + sb.y * cj.x) * n.z;
    fRG.write(float4(sr, sg), gid);
    fB.write(float4(sb, inc / incw, 1), gid);
}

fragment float4 image(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float4* fine [[buffer(4)]], const device float4* segs [[buffer(5)]], texture2d<float> track [[texture(0)]],
                      texture2d<float> fRG [[texture(8)]], texture2d<float> fB [[texture(9)]], texture2d<float> tilt [[texture(10)]], const device float* st [[buffer(8)]]) {
    float2 p = in.position.xy;
    bool dark = u.dark > 0.5;
    float s = u.scale * 0.5, hy = horizon(u), hp = waveHalf(u), dy = p.y - hy, ady = abs(dy); bool up = dy < 0;
    float cx = u.pos * u.w, sx = u.seekFrom * u.w;
    bool seeking = u.sinceSeek < 3.0;
    float fx = seeking ? mix(sx, cx, smoothstep(0.0, 0.45, u.sinceSeek)) : cx;
    float coh = smoothstep(fx + 36 * s, fx, p.x);
    float probe = u.hover * smoothstep(110 * s, 25 * s, abs(p.x - u.mouseX));   // hover: a patch of lamp light becomes laser light
    coh = max(coh, probe);
    float play = st[2];
    float zf = up ? -dy / hy : dy / (u.h - hy), zv = zf * ZMAX + 3.0 / lambdas(u).z;

    // reference wave(s): point source at the cursor, ring pitch grows with distance (ripples on a pond)
    float3 Lam = u.p2 * s * (1 + 0.02 * u.p3 * float3(1, 0, -1));
    float2 RR = 0, RG = 0, RB = 0;
    float v = 0.35 * u.w, r0 = 150 * s, push = 0;
    for (int q = 0; q < (seeking ? 2 : 1); ++q) {
        float ox = q == 0 ? cx : sx;
        float amp = (q == 0 ? (seeking ? 1 - exp(-u.sinceSeek / 0.12) : 1.0) : exp(-u.sinceSeek / 0.3)) * (seeking ? 1 + 1.2 * exp(-u.sinceSeek / 0.3) : 1.0);
        float r = length(float2(p.x - ox, dy * 1.6));
        float tau = r / v;
        float ff = clamp((u.t - tau) * u.fineRate - 0.5, 0.0, u.fineCount - 2), on = 0;
        for (int k = 0; k < 3; ++k) { float g = max(ff - float(k) * fineStep(u), 0.0); int fi = int(g); on += mix(fine[fi].w, fine[fi + 1].w, g - float(fi)) / 3; }
        float pulse = q == 0 ? on * exp(-tau / 1.1) * play : 0;
        if (q == 0) push = pulse * (p.x - ox) / sqrt((p.x - ox) * (p.x - ox) + 1600 * s * s);
        float rho = u.p1 * amp * (0.22 + 0.14 * u.loud + 0.55 * pulse) * exp(-r / (0.42 * u.w)) * (0.3 + 0.7 * play);
        float3 arg = 2 * PI * r0 * log(1 + r / r0) / Lam - st[3];
        RR += rho * float2(cos(arg.x), sin(arg.x)); RG += rho * float2(cos(arg.y), sin(arg.y)); RB += rho * float2(cos(arg.z), sin(arg.z));
    }

    // the field: one sample when coherent, nine source angles when lamp-lit; onsets push the caustics outwards
    float sway = play * (0.05 * push + 0.012 * sin(u.time * 0.9 - p.x * 0.006 / s));
    float spread = (1 - coh) * 0.11;
    const float off[9] = { 0, -0.25, 0.25, -0.5, 0.5, -0.75, 0.75, -1, 1 }; const float wt[9] = { 0.17, 0.155, 0.155, 0.12, 0.12, 0.085, 0.085, 0.055, 0.055 };
    const int angles = coh < 1 ? 9 : 1;
    float3 I = 0; float inc = 0, baked = 0;
    for (int i = 0; i < angles; ++i) {
        float w = angles > 1 ? wt[i] : 1;
        float2 uv = float2((p.x - zv * (sway + spread * off[i])) / u.w, in.uv.y);
        float4 a = fRG.sample(smp, uv), b = fB.sample(smp, uv);
        float2 UR = a.xy + RR, UG = a.zw + RG, UB = b.xy + RB;
        I += w * float3(dot(UR, UR), dot(UG, UG), dot(UB, UB));
        inc += w * b.z; baked += w * b.w;
    }
    // loudness limits how far the light reaches (display-side): the light is a silhouette of the track
    float xs = in.uv.x;
    float env = min(max(trackRow(track, xs, 5).x, 0.6 * trackRow(track, xs, 2).w) * st[8], 1.25);
    float reach = hp * (0.7 + 3.2 * env) * (up ? 1.0 : 0.72);
    float q3 = ady / reach;
    float med = exp(-q3 * q3 * q3) * (up ? 1.0 : 0.7) * baked;
    I = (I + 0.10 * inc) * med;

    float lum = dot(I, float3(0.36, 0.40, 0.24));
    float3 spec = I.x * float3(0.95, 0.55, 0.12) + I.y * float3(0.10, 0.45, 0.10) + I.z * float3(0.30, 0.22, 0.85);
    float3 chroma = spec / max(dot(spec, float3(0.3, 0.5, 0.2)), 1e-4);
    float3 c;
    if (dark) {
        float3 rp = mix(float3(0.42, 0.16, 1.0), float3(1.0, 0.56, 0.16), smoothstep(0.06, 0.5, lum));
        rp = mix(rp, float3(1.0, 0.93, 0.82), smoothstep(0.7, 2.4, lum));
        float xl = 2.6 * pow(lum, 1.35);
        float3 cp = rp * mix(float3(1), chroma, 0.55) * (1.15 * xl / (1 + xl));
        float3 ru = mix(float3(0.30, 0.20, 0.72), float3(0.74, 0.70, 0.95), smoothstep(0.15, 1.6, lum));
        float xu = 2.2 * pow(lum, 1.2);
        float3 cu = ru * mix(float3(1), chroma, 0.25) * (u.p4 * 1.1 * xu / (1 + xu));
        c = bgCol(u) * 0.4 + mix(cu, cp, coh);
    } else {
        float3 ink = mix(float3(0.9, 1.0, 0.55) * u.p4 * 1.5, float3(0.55, 1.25, 2.3), coh);
        c = bgCol(u) * exp(-2.6 * pow(lum, 1.1) * ink * mix(float3(1), 1 / max(chroma, 0.3), 0.3));
    }

    // the waveform itself: the luminous slit. L up, R down; rms core, peak shell
    if (ady < hp * 1.3 + 2) {
        float lo = 0, hi = 0, rm = 0;
        for (int i = -1; i <= 1; ++i) {
            float4 row = trackRow(track, in.uv.x + float(i) / (3 * u.w), up ? 0 : 1);
            lo = min(lo, row.x); hi = max(hi, row.y); rm += row.z / 3;
        }
        float pk = min((up ? hi : -lo) * st[7], 1.25) * hp, rh = min(rm * st[6] * 0.55, 1.0) * hp;
        float aP = smoothstep(pk + 0.7, pk - 0.7, ady), aR = smoothstep(max(rh, 0.8) + 0.7, max(rh, 0.8) - 0.7, ady);
        float depth = 1 - 0.45 * ady / max(pk, 1.0);
        if (dark) {
            float3 shell = mix(float3(0.26, 0.20, 0.55), float3(1.0, 0.42, 0.08) * 0.8, coh) * depth;
            float3 core = mix(float3(0.62, 0.58, 0.86) * 0.75, float3(1.0, 0.86, 0.62) * (1.05 - 0.3 * ady / max(rh, 1.0)), coh);
            c = mix(c, c * 0.12 + shell, aP * 0.92);
            c = mix(c, core, aR);
        } else {
            c = mix(c, mix(float3(0.55, 0.55, 0.66), float3(0.60, 0.30, 0.10), coh), aP * 0.7);
            c = mix(c, mix(float3(0.36, 0.36, 0.46), float3(0.13, 0.045, 0.02), coh), aR);
        }
        float notch = 0;
        if (ady < hp * 0.28) for (int i = 1; i < int(u.segCount); ++i) notch = max(notch, smoothstep(s, 0.0, abs(p.x - segs[i].x * u.w)));
        c = mix(c, dark ? float3(0.9, 0.85, 1.0) : float3(0.1), 0.6 * notch * smoothstep(hp * 0.28, hp * 0.2, ady));
    }
    // cursor: bright line, glow, node on the slit
    float dxp = abs(p.x - cx);
    float line = smoothstep(2.2 * s, 0.8 * s, dxp);
    float glow = 0.7 * exp(-dxp / (4.5 * s));
    float2 dd = float2(p.x - cx, dy);
    float core = exp(-dot(dd, dd) / (2 * 3.2 * 3.2 * s * s));
    c = mix(c, dark ? float3(0.8) : float3(0.1), smoothstep(s, 0.0, abs(p.x - u.mouseX)) * 0.3 * u.hover);
    if (dark) {
        float3 cc = float3(1.0, 0.93, 0.80);
        c += float3(1.0, 0.62, 0.25) * glow * (0.25 + 0.75 * exp(-ady / (0.22 * u.h)));
        c = mix(c, cc * 1.5, line);
        c += cc * (core * 2.0 + 0.6 * exp(-ady / (1.4 * s) - dxp / (60 * s)));
    } else {
        c *= 1 - 0.35 * glow * float3(0.4, 0.8, 1.0);
        c = mix(c, hotCol(u) * 0.8, line);
    }
    return float4(c, 1);
}
