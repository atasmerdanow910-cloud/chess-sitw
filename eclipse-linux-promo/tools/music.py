#!/usr/bin/env python3
"""
Original soundtrack for the Eclipse Linux promo (56 s, D minor, 120 BPM).
Fully synthesised with numpy/scipy — no samples, no third-party audio.

    python3 tools/music.py out/eclipse-linux-soundtrack.wav

Cues are locked to the picture (see src/promo.js):
  0.55  ring starts drawing (shimmer)      4.05  diamond-ring flash (bell + thump)
  7.2   dive into the eclipse (swell)      16.0  scan-line cut → build scene (impact, groove starts)
  28.0  team scene                         32.85 pull request merged (ping)
  36.0  future / concept scene             42–46 build-up, drums drop out, snare roll
  46.0  final logo hit                     48.6  URL (chime)          56.0 end
"""
import sys
import numpy as np
from scipy import signal
from scipy.io import wavfile

SR = 48000
DUR = 56.0
N = int(SR * DUR)
rng = np.random.default_rng(2026)


def mtof(m):
    return 440.0 * 2 ** ((m - 69) / 12.0)


def stereo():
    return np.zeros((N, 2), dtype=np.float64)


def pan2(x, p):
    """constant-power pan, p in [-1, 1]"""
    a = (p + 1) * np.pi / 4
    return np.stack([x * np.cos(a), x * np.sin(a)], axis=1)


def add(bus, t0, sig):
    i0 = int(round(t0 * SR))
    if sig.ndim == 1:
        sig = pan2(sig, 0.0)
    if i0 < 0:
        sig = sig[-i0:]
        i0 = 0
    i1 = min(N, i0 + len(sig))
    if i1 > i0:
        bus[i0:i1] += sig[: i1 - i0]


def saw(freq, n, phase0=0.0):
    """band-limited (polyBLEP) sawtooth; freq scalar or array"""
    f = np.broadcast_to(np.asarray(freq, dtype=np.float64), (n,))
    dt = f / SR
    ph = (phase0 + np.cumsum(dt)) % 1.0
    y = 2.0 * ph - 1.0
    m1 = ph < dt
    t1 = ph[m1] / dt[m1]
    y[m1] -= t1 + t1 - t1 * t1 - 1.0
    m2 = ph > 1.0 - dt
    t2 = (ph[m2] - 1.0) / dt[m2]
    y[m2] -= t2 * t2 + t2 + t2 + 1.0
    return y


def sine(freq, n, phase0=0.0):
    f = np.broadcast_to(np.asarray(freq, dtype=np.float64), (n,))
    return np.sin(2 * np.pi * (phase0 + np.cumsum(f) / SR))


def lp(x, fc, order=2):
    sos = signal.butter(order, min(fc, SR * 0.45), 'low', fs=SR, output='sos')
    return signal.sosfilt(sos, x, axis=0)


def hp(x, fc, order=2):
    sos = signal.butter(order, fc, 'high', fs=SR, output='sos')
    return signal.sosfilt(sos, x, axis=0)


def bp(x, lo, hi, order=2):
    sos = signal.butter(order, [lo, min(hi, SR * 0.45)], 'band', fs=SR, output='sos')
    return signal.sosfilt(sos, x, axis=0)


def sweep_filter(x, fc_curve, kind='low', block=1024, order=2, width=1.0):
    """time-varying Butterworth filter, block-wise with state carry. x: (n,) or (n,2)"""
    y = np.zeros_like(x)
    zi = None
    for i in range(0, len(x), block):
        fc = float(np.clip(fc_curve[min(i + block // 2, len(fc_curve) - 1)], 30, SR * 0.44))
        if kind == 'band':
            lo, hi = fc / (1 + width), min(fc * (1 + width), SR * 0.44)
            sos = signal.butter(order, [lo, hi], 'band', fs=SR, output='sos')
        else:
            sos = signal.butter(order, fc, kind, fs=SR, output='sos')
        seg = x[i:i + block]
        if zi is None:
            zi = np.zeros((sos.shape[0], 2) + seg.shape[1:])
        out, zi = signal.sosfilt(sos, seg, axis=0, zi=zi)
        y[i:i + block] = out
    return y


def curve(points):
    """piecewise-linear automation over the whole timeline: [(t, v), ...]"""
    ts, vs = zip(*points)
    return np.interp(np.arange(N) / SR, ts, vs)


def env_ar(n, a, r_tau, hold=0.0):
    tt = np.arange(n) / SR
    e = np.minimum(1.0, tt / max(a, 1e-4))
    rel = np.where(tt > a + hold, np.exp(-(tt - a - hold) / r_tau), 1.0)
    return e * rel


# ── harmony ──────────────────────────────────────────────────────────────────
CHORDS = [  # (t0, t1, voicing (midi), bass root midi)
    (0.0, 8.0, [50, 57, 62, 64, 69], 26),      # Dm(add9) drone
    (8.0, 12.0, [50, 57, 62, 65, 69], 38),     # Dm
    (12.0, 16.0, [46, 53, 57, 62, 65], 34),    # Bbmaj7
    (16.0, 20.0, [50, 57, 62, 65, 69], 38),    # Dm
    (20.0, 24.0, [46, 53, 57, 62, 65], 34),    # Bbmaj7
    (24.0, 26.0, [41, 48, 57, 60, 65], 41),    # F
    (26.0, 28.0, [48, 55, 60, 64, 67], 36),    # C
    (28.0, 32.0, [50, 57, 62, 65, 69], 38),    # Dm
    (32.0, 36.0, [46, 53, 57, 62, 65], 34),    # Bbmaj7
    (36.0, 40.0, [41, 48, 57, 60, 65, 69], 41),  # F(add A)
    (40.0, 42.0, [43, 50, 55, 58, 62], 43),    # Gm
    (42.0, 44.0, [46, 53, 58, 62, 65], 34),    # Bb
    (44.0, 45.0, [45, 52, 57, 62, 64], 33),    # Asus4
    (45.0, 46.0, [45, 52, 57, 61, 64], 33),    # A
    (46.0, 56.0, [38, 50, 57, 62, 64, 65, 69], 26),  # Dm(add9) — finale
]


def chord_at(t):
    for c in CHORDS:
        if c[0] <= t < c[1]:
            return c
    return CHORDS[-1]


# ── buses ────────────────────────────────────────────────────────────────────
pad = stereo(); bass = stereo(); arp = stereo(); drums = stereo(); fx = stereo(); sub = stereo()
send = stereo()  # reverb send


# Pad: detuned band-limited saws, slow attack, crossfading chords
for (t0, t1, notes, _) in CHORDS:
    final = t0 >= 46.0
    a = 0.03 if final else (1.6 if t0 == 0 else 0.5)
    rel = 3.5 if final else 1.1
    end = min(DUR, t1 + rel * 2.5) if not final else DUR
    n = int((end - t0) * SR)
    tt = np.arange(n) / SR
    env = np.minimum(1, tt / a) * np.where(tt > (t1 - t0), np.exp(-(tt - (t1 - t0)) / rel), 1.0)
    if final:
        env = np.minimum(1, tt / a) * (0.55 + 0.45 * np.exp(-tt / 1.2)) * np.clip((DUR - 0.2 - t0 - tt) / 6.5, 0, 1) ** 1.5
    for k, m in enumerate(notes):
        for d, p in ((-0.11, -0.7), (0.0, 0.0), (0.12, 0.7)):
            f = mtof(m + d * 0.6) * (1 + 0.0015 * np.sin(2 * np.pi * (0.13 + 0.05 * k) * tt + k))
            v = saw(f, n, phase0=rng.random()) * env * (0.9 if m > 45 else 0.6) / len(notes)
            add(pad, t0, pan2(v, p * (0.4 + 0.1 * k / len(notes))))

pad_fc = curve([(0, 380), (6, 900), (8, 800), (16, 1400), (28, 2400), (36, 2600), (44, 4800), (45.99, 6500),
                (46.0, 5200), (48, 2600), (56, 900)])
pad = sweep_filter(pad, pad_fc, 'low', order=2)
pad_gain = curve([(0, 0.0), (0.4, 0.0), (3, 0.2), (7.6, 0.27), (8.2, 0.36), (16, 0.46), (28, 0.58), (36, 0.68), (44, 0.8), (46, 1.15), (56, 1.15)])
pad = hp(pad, 120) * pad_gain[:, None]


# Sub drone & sub follows the root
for (t0, t1, notes, root) in CHORDS:
    final = t0 >= 46.0
    end = DUR if final else min(DUR, t1 + 0.4)
    n = int((end - t0) * SR)
    tt = np.arange(n) / SR
    m = 26 if root >= 38 and not final else root
    f = mtof(m if m < 34 else m - 12)
    lvl = 0.0 if t0 < 0.1 else 0.22
    if t0 == 0.0:
        env = np.clip((tt - 0.3) / 5.0, 0, 1) ** 2 * 0.3
        env *= np.where(tt > 7.6, np.exp(-(tt - 7.6) / 0.25), 1)
    elif final:
        env = np.clip(tt / 0.02, 0, 1) * (0.35 + 0.65 * np.exp(-tt / 2.0)) * np.clip((DUR - 0.3 - t0 - tt) / 6, 0, 1) ** 1.5 * 0.7
    else:
        env = np.minimum(1, tt / 0.08) * np.where(tt > t1 - t0, np.exp(-(tt - (t1 - t0)) / 0.08), 1) * lvl
    s = np.tanh(1.6 * sine(f, n)) * env
    add(sub, t0, s)


# Bass: sustained 8–16, eighth-note pulses 16–44, held A 44–46
for (t0, t1, notes, root) in CHORDS:
    if t0 < 8 or t0 >= 46:
        continue
    r = root if root >= 33 else root + 12
    if t0 < 16:
        n = int((t1 - t0 + 0.3) * SR); tt = np.arange(n) / SR
        env = np.minimum(1, tt / 0.6) * np.where(tt > t1 - t0, np.exp(-(tt - (t1 - t0)) / 0.1), 1)
        v = lp(saw(mtof(r), n) + 0.5 * saw(mtof(r) * 1.003, n), 260) * env * 0.22
        add(bass, t0, v)
        continue
    if t0 >= 44:
        n = int((t1 - t0 + 0.05) * SR)
        v = saw(mtof(33), n) * np.minimum(1, np.arange(n) / SR / 0.05) * 0.35
        add(bass, t0, v)
        continue
    step = 0.25
    tb = t0
    while tb < t1 - 1e-6:
        n = int(0.32 * SR); tt = np.arange(n) / SR
        e = np.minimum(1, tt / 0.004) * np.exp(-tt / 0.16)
        f = mtof(r)
        v = saw(f, n) + 0.6 * saw(f * 0.5, n)
        v = sweep_filter(v, 180 + 1400 * np.exp(-np.arange(n) / SR / 0.045), 'low', block=256)
        accent = 1.0 if abs((tb - t0) % 1.0) < 1e-6 else 0.78
        add(bass, tb, v * e * 0.33 * accent)
        tb += step
bass[int(44.0 * SR):int(46.0 * SR)] = sweep_filter(bass[int(44.0 * SR):int(46.0 * SR)], np.linspace(200, 2500, int(2 * SR)), 'low')


# Arp: sixteenth-note plucks over chord tones, filter opening through the film
PATTERN = [0, 2, 1, 3, 2, 4, 3, 1]
tb = 8.0
i = 0
while tb < 44.0 - 1e-6:
    c = chord_at(tb + 1e-4)
    tones = sorted(set([m % 12 for m in c[2]]))
    base = 62 if tb < 28 else 69
    pool = sorted([base + ((x - base) % 12) for x in tones]) + [base + 12 + ((tones[0] - base) % 12)]
    m = pool[PATTERN[i % len(PATTERN)] % len(pool)]
    dens_ok = (tb < 16 and i % 2 == 0) or tb >= 16
    if dens_ok:
        n = int(0.45 * SR); tt = np.arange(n) / SR
        fc = np.interp(tb, [8, 16, 28, 36, 44], [1100, 1800, 2600, 3600, 6000])
        v = 0.6 * saw(mtof(m), n) + 0.4 * np.sign(sine(mtof(m) * 1.001, n))
        v = lp(v, fc) * np.minimum(1, tt / 0.003) * np.exp(-tt / (0.09 if tb < 36 else 0.12))
        lvl = 3.2 * np.interp(tb, [8, 16, 28, 36, 43, 44], [0.09, 0.11, 0.13, 0.15, 0.17, 0.12])
        acc = 1.0 if i % 4 == 0 else 0.72
        p = 0.35 * np.sin(i * 0.7)
        add(arp, tb, pan2(v * lvl * acc, p))
    tb += 0.125
    i += 1
# ping-pong delay (dotted eighth)
dl = int(0.375 * SR)
wet = np.zeros_like(arp)
src = arp.copy()
for k in range(1, 6):
    g = 0.42 ** k
    sh = np.zeros_like(arp)
    sh[k * dl:] = src[:-k * dl] * g
    if k % 2:
        sh = sh[:, ::-1]
    wet += sh
arp += lp(wet, 3500) * 0.8


# ── drums ────────────────────────────────────────────────────────────────────
def kick(level=1.0, long=False):
    n = int((1.2 if long else 0.6) * SR); tt = np.arange(n) / SR
    f = 44 + 120 * np.exp(-tt / 0.032)
    body = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-tt / (0.55 if long else 0.32))
    click = hp(rng.standard_normal(n), 2500) * np.exp(-tt / 0.004) * 0.25
    return np.tanh(1.8 * (body + click)) * level


def snare(level=1.0):
    n = int(0.6 * SR); tt = np.arange(n) / SR
    nz = bp(rng.standard_normal(n), 1400, 7000) * np.exp(-tt / 0.14)
    body = np.sin(2 * np.pi * 185 * tt) * np.exp(-tt / 0.06)
    return (0.75 * nz + 0.6 * body) * level


def hat(level=1.0, open_=False):
    n = int(0.3 * SR); tt = np.arange(n) / SR
    return hp(rng.standard_normal(n), 7500, order=4) * np.exp(-tt / (0.09 if open_ else 0.03)) * level


kick_times = []
for bar in np.arange(16.0, 44.0, 2.0):
    if bar < 28:
        pat = [(0, 1.0), (0.75, 0.7)]
    elif bar < 36:
        pat = [(0, 1.0), (0.75, 0.7), (1.25, 0.5)]
    else:
        pat = [(0, 1.0), (0.5, 0.6), (0.75, 0.7), (1.25, 0.55), (1.5, 0.6)]
    for off, lv in pat:
        kt = bar + off
        add(drums, kt, kick(0.9 * lv))
        kick_times.append((kt, lv))
    if bar >= 20:
        add(drums, bar + 1.0, pan2(snare(0.5), 0.05))
        add(send, bar + 1.0, pan2(snare(0.3), 0.05))
add(drums, 8.35, kick(0.45, long=True)); kick_times.append((8.35, 0.5))

for k, ht in enumerate(np.arange(12.0, 44.0, 0.125)):
    sixteenth = k % 2 == 1
    if ht < 28 and sixteenth:
        continue
    offbeat = (round(ht * 4) % 4) == 2
    lv = np.interp(ht, [12, 16, 28, 44], [0.035, 0.06, 0.07, 0.085]) * (1.0 if offbeat else 0.6) * (0.7 if sixteenth else 1)
    add(drums, ht, pan2(hat(lv, open_=(offbeat and ht >= 36 and k % 16 == 4)), 0.35))

# snare roll into the final hit
rt, iv = 44.0, 0.25
while rt < 45.95:
    lv = 0.12 + 0.55 * ((rt - 44.0) / 2.0) ** 1.6
    add(drums, rt, pan2(snare(lv), 0.0))
    add(send, rt, pan2(snare(lv * 0.5), 0.0))
    rt += iv
    iv = max(0.0625, iv * 0.9)


# ── fx ───────────────────────────────────────────────────────────────────────
def riser(t0, t1, f0=300, f1=7000, level=0.3, width=0.6):
    n = int((t1 - t0) * SR); tt = np.arange(n) / SR; x = tt / (t1 - t0)
    nz = rng.standard_normal((n, 2))
    fcurve = f0 * (f1 / f0) ** x
    v = sweep_filter(nz, fcurve, 'band', width=width) * (x ** 2.2)[:, None] * level
    tone = sine(mtof(57) * (1 + 1.0 * x ** 2), n) * x ** 3 * level * 0.25
    add(fx, t0, v + pan2(tone, 0))
    add(send, t0, v * 0.6)


def rev_cymbal(t0, t1, level=0.25):
    n = int((t1 - t0) * SR); tt = np.arange(n) / SR; x = tt / (t1 - t0)
    v = hp(rng.standard_normal((n, 2)), 3500) * (x ** 3)[:, None] * level
    add(fx, t0, v); add(send, t0, v * 0.4)


def impact(t0, level=1.0, decay=1.4, f0=110, f1=30):
    n = int((decay * 3.5) * SR); tt = np.arange(n) / SR
    f = f1 + (f0 - f1) * np.exp(-tt / 0.12)
    boom = np.tanh(2.2 * np.sin(2 * np.pi * np.cumsum(f) / SR)) * np.exp(-tt / decay)
    nz = lp(rng.standard_normal((n, 2)), 1800) * np.exp(-tt / 0.25)[:, None] * 0.6
    add(fx, t0, pan2(boom * level * 0.9, 0) + nz * level)
    add(send, t0, nz * level * 0.5 + pan2(boom * level * 0.08, 0))


def bell(t0, m, level=0.3, decay=2.4, p=0.0):
    n = int(decay * 3 * SR); tt = np.arange(n) / SR
    fc = mtof(m); idx = 3.2 * np.exp(-tt / 0.5)
    v = np.sin(2 * np.pi * fc * tt + idx * np.sin(2 * np.pi * fc * 3.5 * tt)) * np.exp(-tt / decay)
    v += 0.3 * np.sin(2 * np.pi * fc * 2 * tt) * np.exp(-tt / (decay * 0.5))
    add(fx, t0, pan2(v * level, p)); add(send, t0, pan2(v * level * 1.0, p))


# 0.55–3.0: shimmer that follows the ring being drawn (pan follows the arc head)
n = int(3.6 * SR); tt = np.arange(n) / SR
prog = np.clip(tt / 2.35, 0, 1)
ang = -np.pi / 2 + 2 * np.pi * (prog * prog * (3 - 2 * prog))
shim = sum(np.sin(2 * np.pi * mtof(m) * tt + k) * w for k, (m, w) in enumerate([(86, 0.5), (93, 0.35), (100, 0.2), (98, 0.15)]))
shim *= np.clip(tt / 0.8, 0, 1) * np.where(tt > 2.6, np.exp(-(tt - 2.6) / 0.5), 1) * (0.75 + 0.25 * np.sin(2 * np.pi * 5.5 * tt))
st = np.stack([shim * np.cos((np.cos(ang) + 1) * np.pi / 4), shim * np.sin((np.cos(ang) + 1) * np.pi / 4)], axis=1) * 0.06
add(fx, 0.55, st); add(send, 0.55, st * 0.8)
riser(0.4, 2.9, 200, 2200, 0.06, width=0.4)

# 4.05: diamond-ring flash
bell(4.0, 74, 0.12, 3.0, -0.2); bell(4.02, 81, 0.08, 2.6, 0.25); bell(4.05, 86, 0.045, 2.0, 0.0)
impact(4.0, 0.2, 1.6, 80, 34)
riser(2.9, 4.0, 800, 6000, 0.05)

# 7.2–8.4: dive into the moon
riser(6.6, 8.35, 200, 5000, 0.14, width=0.8)
rev_cymbal(7.5, 8.35, 0.12)

# scene 2: soft keyboard clicks while commands are typed (times match TERM2 in promo.js)
for (t0, chars, cps) in [(8.55, 9, 24), (9.2, 48, 46), (10.35, 45, 46), (12.55, 15, 30)]:
    for c in range(chars):
        ct = t0 + c / cps + rng.normal(0, 0.006)
        n = int(0.03 * SR); tt = np.arange(n) / SR
        v = bp(rng.standard_normal(n), 1800, 6000) * np.exp(-tt / 0.004) * 0.05 * (0.6 + 0.4 * rng.random())
        v += np.sin(2 * np.pi * 140 * tt) * np.exp(-tt / 0.01) * 0.03
        add(fx, ct, pan2(v, 0.15))

# 15.3–16.0 riser → 16.0 scan-line impact
riser(14.6, 16.0, 300, 9000, 0.26)
impact(16.0, 0.9, 1.3)
bell(16.0, 69, 0.06, 1.5)
# 28.0 team / 36.0 future
rev_cymbal(27.2, 28.0, 0.2); impact(28.0, 0.45, 1.0)
bell(32.85, 81, 0.09, 1.2, 0.4); bell(32.9, 88, 0.05, 1.0, 0.4)   # PR merged
rev_cymbal(35.2, 36.0, 0.22); impact(36.0, 0.5, 1.1)
bell(36.05, 74, 0.08, 2.5, -0.3)
# 42–46 build-up → 46.0 final hit
riser(41.5, 46.0, 150, 12000, 0.34, width=0.9)
rev_cymbal(44.6, 46.0, 0.3)
impact(46.0, 1.5, 2.6, 130, 28)
bell(46.0, 74, 0.26, 4.0, -0.15); bell(46.02, 81, 0.18, 3.6, 0.2); bell(46.05, 62, 0.16, 4.0, 0.0)
bell(48.6, 86, 0.08, 2.4, 0.2)   # URL
bell(50.0, 81, 0.04, 2.4, -0.2)


# ── mix ──────────────────────────────────────────────────────────────────────
# sidechain ducking from the kick
duck = np.ones(N)
tt_all = np.arange(N) / SR
for kt, lv in kick_times:
    i0 = int(kt * SR); i1 = min(N, i0 + int(0.6 * SR))
    seg = tt_all[i0:i1] - kt
    duck[i0:i1] = np.minimum(duck[i0:i1], 1 - 0.5 * lv * np.exp(-seg / 0.16))
pad *= duck[:, None]; bass *= duck[:, None]; arp *= (0.5 + 0.5 * duck)[:, None]

send += pad * 0.35 + arp * 0.45 + bass * 0.05

# synthetic stereo hall IR (~3.4 s)
irn = int(3.6 * SR); it = np.arange(irn) / SR
ir = rng.standard_normal((irn, 2)) * np.exp(-it / 0.75)[:, None]
ir = lp(ir, 5200); ir[: int(0.018 * SR)] = 0
ir /= np.sqrt((ir ** 2).sum(axis=0))
rev = np.stack([signal.fftconvolve(send[:, c], ir[:, c])[:N] for c in range(2)], axis=1)
rev = hp(rev, 120)

mix = pad * 0.55 + bass * 0.9 + arp * 0.8 + drums * 0.62 + fx * 0.9 + sub * 0.8 + rev * 0.38
mix = hp(mix, 24)
# gentle bus compression (RMS follower) + soft clip
rms = np.sqrt(lp(np.mean(mix ** 2, axis=1), 6) + 1e-9)
thr = 0.28
gain = np.where(rms > thr, (thr / rms) ** 0.4, 1.0)
mix *= gain[:, None]
mix = np.tanh(mix * 1.15) / 1.15
# fades
fade_in = np.clip(tt_all / 0.05, 0, 1)
fade_out = np.clip((DUR - tt_all) / 1.0, 0, 1) ** 1.5
mix *= (fade_in * fade_out)[:, None]
mix /= np.max(np.abs(mix)) / 0.89

out = sys.argv[1] if len(sys.argv) > 1 else 'soundtrack.wav'
wavfile.write(out, SR, mix.astype(np.float32))
print('wrote', out, f'{DUR:.1f}s', 'peak', float(np.max(np.abs(mix))))

if len(sys.argv) > 2:  # optional: dump stems for level checks
    import os
    os.makedirs(sys.argv[2], exist_ok=True)
    for name, b in [('pad', pad * 0.55), ('bass', bass * 0.9), ('arp', arp * 0.8), ('drums', drums * 0.62), ('fx', fx * 0.9), ('sub', sub * 0.8), ('rev', rev * 0.38)]:
        wavfile.write(os.path.join(sys.argv[2], name + '.wav'), SR, b.astype(np.float32))
