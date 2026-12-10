#!/usr/bin/env python3
"""
Original score for "Eclipse Linux — Beyond the familiar" (philosophy & release model film).
60 s, D major, 96 BPM (beat = 0.625 s). Felt piano, string ensemble, warm bass,
soft felt kick and shaker, glass bells. Fully synthesised with numpy/scipy:
no samples, no third-party audio.

    python3 tools/music_philosophy.py out/philosophy/.soundtrack-raw.wav [stems_dir]

Cue sheet (picture: src/philosophy.js)
  0.5–4.7   the eclipse mark draws, the moon slides into place → bells at contact (4.7)
  6.25      quote — Bm, sparse piano melody
  12.2/13.6 wordmark and "Beyond the familiar." — the main motif (F#–E–D)
  17.5      five principles, one chord per card (3.75 s); felt kick in 3/4, shaker joins on card 2
  36.25     release model, groove moves to 4/4; a bell rises with each branch
            (Stable 38.1 · Testing 40.6 · Development 43.1 · all 45.6)
  47.5      Linux From Scratch: drums out, low piano climbs with the strata
  52.5      final card: warm Dmaj9, soft low swell, bells; motif again at 54.6
"""
import sys
import numpy as np
from scipy import signal
from scipy.io import wavfile

SR = 48000
DUR = 60.0
N = int(SR * DUR)
BEAT = 0.625
rng = np.random.default_rng(1996)


def mtof(m):
    return 440.0 * 2 ** ((m - 69) / 12.0)


def stereo():
    return np.zeros((N, 2), dtype=np.float64)


def pan2(x, p):
    a = (np.clip(p, -1, 1) + 1) * np.pi / 4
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
    """band-limited (polyBLEP) sawtooth"""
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
    """time-varying Butterworth filter, block-wise with state carry"""
    y = np.zeros_like(x)
    zi = None
    for i in range(0, len(x), block):
        fc = float(np.clip(fc_curve[min(i + block // 2, len(fc_curve) - 1)], 30, SR * 0.44))
        if kind == 'band':
            sos = signal.butter(order, [fc / (1 + width), min(fc * (1 + width), SR * 0.44)], 'band', fs=SR, output='sos')
        else:
            sos = signal.butter(order, fc, kind, fs=SR, output='sos')
        seg = x[i:i + block]
        if zi is None:
            zi = np.zeros((sos.shape[0], 2) + seg.shape[1:])
        out, zi = signal.sosfilt(sos, seg, axis=0, zi=zi)
        y[i:i + block] = out
    return y


def curve(points):
    ts, vs = zip(*points)
    return np.interp(np.arange(N) / SR, ts, vs)


def b2t(b):
    return b * BEAT


# ── buses ────────────────────────────────────────────────────────────────────
piano = stereo(); strings = stereo(); bass = stereo(); drums = stereo(); bells = stereo(); fx = stereo()
send = stereo()


# ── felt piano ───────────────────────────────────────────────────────────────
_pc = {}


def piano_note(m, vel, hold):
    """Additive felt piano: slightly inharmonic partials, two detuned strings each,
    two-stage decay, dark felt-hammer rolloff. hold = seconds until the damper falls."""
    vel = round(vel * 20) / 20
    hold = round(hold * 4) / 4
    key = (m, vel, hold)
    if key in _pc:
        return _pc[key]
    r = np.random.default_rng(m * 1000 + int(vel * 100))
    f0 = mtof(m)
    tau0 = float(np.clip(9.0 * (110.0 / f0) ** 0.62, 0.7, 16.0))
    rel = float(np.clip(0.2 * (220.0 / f0) ** 0.4, 0.08, 0.5))
    Bc = float(np.clip(0.00035 * (f0 / 261.6) ** 0.9, 6e-5, 0.003))
    fc = 900 + 3200 * vel ** 1.4
    L = min(hold, 5 * tau0) + 6 * rel + 0.05
    n = int(L * SR)
    tt = np.arange(n) / SR
    y = np.zeros(n)
    att = 0.0065 - 0.004 * vel
    damp = np.where(tt > hold, np.exp(-(tt - hold) / rel), 1.0)
    for k in range(1, 41):
        fk = k * f0 * np.sqrt(1 + Bc * k * k)
        if fk > 9500:
            break
        ak = k ** -0.85 / (1 + (fk / fc) ** 2) * (0.3 + 0.7 * abs(np.sin(np.pi * k / 7.3)))
        if k > 1 and ak < 3e-4:
            continue
        tk = tau0 / (1 + 0.42 * (k - 1))
        nk = min(n, int(7.5 * tk * SR) + 1)
        tk_t = tt[:nk]
        d = 0.00028 * (1 + 0.6 * r.random())
        s = np.sin(2 * np.pi * fk * (1 - d) * tk_t + r.random() * 6.28) + 0.75 * np.sin(2 * np.pi * fk * (1 + d) * tk_t + r.random() * 6.28)
        env = (0.62 * np.exp(-tk_t / (0.22 * tk)) + 0.38 * np.exp(-tk_t / tk)) * np.minimum(1, tk_t / att)
        y[:nk] += ak * s * env
    y *= damp
    # felt hammer: soft low thud + a little breath
    nn = min(n, int(0.12 * SR))
    th = tt[:nn]
    noise = r.standard_normal(nn)
    y[:nn] += lp(noise, 350 + 1400 * vel) * np.exp(-th / 0.011) * 0.05 * vel
    y[:nn] += bp(noise, 140, 700) * np.exp(-th / 0.028) * 0.07 * vel
    y *= 0.2 * vel ** 1.25
    _pc[key] = y
    return y


piano_events = []  # (t, midi, vel, hold)


def P(t, m, v, hold, jitter=0.006):
    piano_events.append((t + (rng.normal(0, jitter) if jitter else 0.0), m, float(np.clip(v + rng.normal(0, 0.02), 0.08, 1.0)), hold))


def roll(t, notes, v, hold, spread=0.028):
    for i, m in enumerate(sorted(notes)):
        P(t + i * spread, m, v * (1.0 if i == 0 else 0.86), hold - i * spread, jitter=0.003)


# ── harmony (t0, string voicing, bass root) ──────────────────────────────────
CHORDS = [
    (0.0,    [50, 57, 62, 64], 38),               # Dadd9 drone
    (6.25,   [47, 54, 59, 62, 66], 35),           # Bm
    (8.75,   [43, 50, 59, 62, 66], 31),           # Gmaj7
    (11.25,  [50, 57, 62, 66, 69], 38),           # D
    (13.75,  [49, 52, 57, 61, 64], 37),           # A/C#
    (16.25,  [47, 54, 59, 62, 66], 35),           # Bm
    (17.5,   [47, 54, 59, 62, 66], 35),           # Bm      — Stability first
    (21.25,  [43, 50, 59, 62, 67], 31),           # G       — Independence
    (25.0,   [50, 57, 62, 66, 69], 38),           # D       — Lightweight
    (28.75,  [45, 52, 57, 61, 64, 71], 33),       # A(add9) — Consistency
    (32.5,   [52, 55, 59, 62, 67], 40),           # Em7     — Identity
    (36.25,  [43, 55, 59, 62, 67, 71], 31),       # G       — release model
    (38.125, [42, 54, 57, 62, 66, 69], 30),       # D/F#    — Stable
    (40.625, [47, 54, 59, 62, 66, 71], 35),       # Bm      — Testing
    (43.125, [43, 55, 59, 62, 66, 71], 31),       # Gmaj7   — Development
    (45.625, [45, 52, 57, 62, 64, 69], 33),       # Asus4   — all branches
    (46.875, [45, 52, 57, 61, 64, 69], 33),       # A
    (47.5,   [47, 54, 59, 62, 66], 35),           # Bm      — Linux From Scratch
    (50.0,   [43, 50, 59, 62, 66], 31),           # Gmaj7
    (51.25,  [45, 52, 57, 61, 64, 69], 33),       # A
    (52.5,   [50, 57, 61, 64, 66, 69, 76], 38),   # Dmaj9   — final card
]


def chord_end(i):
    return CHORDS[i + 1][0] if i + 1 < len(CHORDS) else DUR


# ── strings ──────────────────────────────────────────────────────────────────
for i, (t0, notes, _) in enumerate(CHORDS):
    t1 = chord_end(i)
    final = t0 >= 52.5
    att = 2.6 if t0 == 0 else (0.5 if final else 0.9)
    rel = 2.2 if final else 1.0
    end = DUR if final else min(DUR, t1 + rel * 4)
    n = int((end - t0) * SR)
    tt = np.arange(n) / SR
    env = 0.5 - 0.5 * np.cos(np.pi * np.minimum(1, tt / att))
    env *= np.where(tt > t1 - t0, np.exp(-(tt - (t1 - t0)) / rel), 1.0)
    for j, m in enumerate(notes):
        w = (0.55 if m < 48 else 1.0) / np.sqrt(len(notes))
        p0 = -0.55 + 1.1 * j / max(1, len(notes) - 1)
        for dt, pp in ((-0.0042, -0.22), (0.0, 0.0), (0.0045, 0.22)):
            vib = 1 + 0.0016 * np.sin(2 * np.pi * (4.7 + 0.8 * rng.random()) * tt + rng.random() * 6.28) * np.clip((tt - 0.35) / 1.6, 0, 1)
            drift = 1 + 0.0007 * np.sin(2 * np.pi * (0.11 + 0.1 * rng.random()) * tt + rng.random() * 6.28)
            v = saw(mtof(m) * (1 + dt) * vib * drift, n, rng.random()) * env * w / 3
            add(strings, t0, pan2(v, p0 + pp))

str_fc = curve([(0, 450), (4.7, 850), (6.25, 900), (13.75, 1500), (16.4, 1200), (17.5, 1100), (32.5, 1400), (36.25, 1500),
                (45.6, 2500), (47.3, 2000), (47.6, 1000), (51.25, 1200), (52.4, 2600), (52.6, 3000), (56, 2100), (60, 900)])
strings = sweep_filter(strings, str_fc * 1.3, 'low', order=2)
strings = lp(hp(strings, 110), 6000)
str_gain = curve([(0, 0.0), (0.3, 0.0), (4.0, 0.36), (6.25, 0.45), (11.25, 0.55), (13.75, 0.62), (16.0, 0.55), (17.2, 0.62),
                  (17.6, 0.4), (25, 0.44), (32.5, 0.55), (36.25, 0.6), (45.6, 0.86), (47.2, 0.74), (47.7, 0.42),
                  (51.25, 0.52), (52.35, 0.92), (52.6, 1.0), (57, 0.85), (60, 0.55)])
strings *= str_gain[:, None]


# ── warm bass (sine + soft harmonics) ────────────────────────────────────────
for i, (t0, _, root) in enumerate(CHORDS):
    t1 = chord_end(i)
    final = t0 >= 52.5
    end = DUR if final else min(DUR, t1 + 0.5)
    n = int((end - t0) * SR)
    tt = np.arange(n) / SR
    env = 0.5 - 0.5 * np.cos(np.pi * np.minimum(1, tt / (0.03 if final else 0.09)))
    env *= np.where(tt > t1 - t0, np.exp(-(tt - (t1 - t0)) / 0.09), 1.0)
    f = mtof(root)
    h2 = 0.45 if root < 32 else 0.3
    y = sine(f, n) + h2 * sine(2 * f, n, 0.25) + 0.07 * sine(3 * f, n)
    add(bass, t0, np.tanh(1.3 * y) / 1.3 * env)
bass = lp(bass, 340)
bass_gain = curve([(0, 0.0), (1.0, 0.0), (4.7, 0.16), (6.25, 0.22), (16.25, 0.28), (17.4, 0.3), (17.5, 0.55), (36.25, 0.62),
                   (45.6, 0.74), (47.4, 0.6), (51.25, 0.5), (52.45, 0.55), (52.5, 0.95), (55, 0.7), (60, 0.35)])
bass *= bass_gain[:, None]


# ── drums: felt kick, shaker, soft wooden tick ───────────────────────────────
kick_times = []


def kick(t0, lv):
    n = int(0.55 * SR); tt = np.arange(n) / SR
    f = 46 + 68 * np.exp(-tt / 0.028)
    body = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-tt / 0.17)
    nz = rng.standard_normal(n)
    felt = bp(nz, 150, 650) * np.exp(-tt / 0.018) * 0.22
    click = lp(nz, 1600) * np.exp(-tt / 0.0035) * 0.12
    v = (np.tanh(1.4 * body) + felt + click) * lv
    add(drums, t0, v)
    add(send, t0, pan2(v * 0.04, 0))
    kick_times.append((t0, lv))


def shaker(t0, lv, p=0.0):
    n = int(0.1 * SR); tt = np.arange(n) / SR
    env = np.minimum(1, tt / 0.014) * np.exp(-tt / 0.028)
    v = bp(rng.standard_normal(n), 4800, 12000) * env * lv
    add(drums, t0, pan2(v, p))
    add(send, t0, pan2(v * 0.18, p))


def tick(t0, lv, p=0.25):
    n = int(0.12 * SR); tt = np.arange(n) / SR
    v = np.sin(2 * np.pi * 1250 * tt) * np.exp(-tt / 0.012) * 0.6 + bp(rng.standard_normal(n), 1500, 5000) * np.exp(-tt / 0.004) * 0.4
    add(drums, t0, pan2(v * lv, p))
    add(send, t0, pan2(v * lv * 0.3, p))


# Principles (17.5–36.25): 3/4 sway, kick on each bar; shaker from card 2, ghost kicks from card 3
for b in range(28, 58, 3):
    t = b2t(b)
    kick(t, 0.5 if b < 40 else 0.58)
    if b >= 40:
        kick(b2t(b + 2.5), 0.22)
for k in range(int((58 - 34) * 2)):
    b = 34 + k * 0.5
    acc = 1.0 if k % 2 == 1 else 0.55
    ramp = min(1.0, (b - 34) / 6 + 0.3)
    shaker(b2t(b) + rng.normal(0, 0.004), 0.06 * acc * ramp * (0.85 + 0.3 * rng.random()), 0.3 if k % 2 else -0.15)

# Release model (36.25–47.5): 4/4, kick on 1 and 3 with a ghost on the "and" of 2, sixteenth shaker, ticks on 2 and 4
kick(b2t(58), 0.6)
for b in range(61, 75, 4):
    kick(b2t(b), 0.62); kick(b2t(b + 1.5), 0.22); kick(b2t(b + 2), 0.55)
    tick(b2t(b + 1), 0.05); tick(b2t(b + 3), 0.05)
kick(b2t(73), 0.6); kick(b2t(74.5), 0.3); kick(b2t(75), 0.5); kick(b2t(75.5), 0.32)
for k in range(int((76 - 58) * 4)):
    b = 58 + k * 0.25
    acc = [0.75, 0.35, 1.0, 0.45][k % 4]
    fade = 1.0 if b < 74.5 else max(0.0, (76 - b) / 1.5)
    shaker(b2t(b) + rng.normal(0, 0.003), 0.075 * acc * fade * (0.85 + 0.3 * rng.random()), 0.3 if k % 2 else -0.2)


# ── piano part ───────────────────────────────────────────────────────────────
# Intro: single notes follow the mark as it draws; the moon's contact gets a low dyad
P(0.55, 69, 0.32, 3.0, 0); P(1.75, 78, 0.34, 2.5, 0); P(2.65, 76, 0.3, 2.0, 0); P(3.45, 74, 0.32, 2.5, 0)
roll(4.7, [38, 62, 69], 0.34, 1.6)

# Quote (6.25–11.25): a sparse question
roll(6.25, [47, 54, 62], 0.33, 2.5); P(6.875, 78, 0.36, 0.9); P(7.8125, 76, 0.3, 0.6); P(8.4375, 74, 0.32, 0.4)
roll(8.75, [43, 50, 59, 66], 0.32, 2.5); P(9.375, 71, 0.33, 0.6); P(10.0, 74, 0.32, 0.6); P(10.625, 76, 0.34, 0.6)
# Title: wordmark (12.2) and "Beyond the familiar." (13.6) — the motif F#–E–D
roll(11.25, [38, 45, 54, 64], 0.33, 2.5); P(12.5, 81, 0.36, 0.6); P(13.125, 78, 0.32, 0.6)
roll(13.75, [37, 52, 57, 64], 0.33, 2.5); P(13.75, 78, 0.42, 0.62); P(14.375, 76, 0.36, 0.62); P(15.0, 74, 0.38, 1.2)
roll(16.25, [35, 47, 54, 62], 0.3, 1.25); P(16.25, 71, 0.32, 1.2)

# Principles: ostinato over one chord per card (6 beats), melody enters with each title
PHIL = [  # (beat, bass, arpeggio, melody [(beat offset, midi, hold beats)])
    (28, 35, [54, 59, 61, 62], [(0.5, 78, 2.5), (3, 76, 1), (4, 74, 2)]),
    (34, 31, [55, 59, 62, 66], [(0.5, 74, 2.5), (3, 71, 1), (4, 76, 2)]),
    (40, 38, [57, 62, 64, 66], [(0.5, 78, 2.5), (3, 81, 3)]),
    (46, 33, [57, 61, 64, 71], [(0.5, 76, 2.5), (3, 73, 1), (4, 76, 2)]),
    (52, 28, [52, 59, 62, 66], [(0.5, 79, 2.5), (3, 78, 1), (4, 76, 2)]),
]
PAT = [0, 1, 2, 3, 2, 1]
for ci, (b0, low, arp, mel) in enumerate(PHIL):
    P(b2t(b0), low + 12, 0.4, 6 * BEAT, 0.002)
    P(b2t(b0), low, 0.3, 6 * BEAT, 0.002)
    for e in range(12):
        if ci == 0 and e % 2:
            continue  # card 1: quarter notes only
        v = 0.36 if e % 6 == 0 else (0.29 if e % 2 == 0 else 0.23)
        P(b2t(b0 + e * 0.5), arp[PAT[e % 6]], v + 0.02 * ci, 1.5)
    for (off, m, hb) in mel:
        P(b2t(b0 + off), m, 0.46, hb * BEAT)

# Release model: straight eighths in 4/4
REL = [  # (beat, beats, bass, arpeggio)
    (58, 3, 31, [55, 59, 62, 67]),
    (61, 4, 30, [54, 57, 62, 66]),
    (65, 4, 35, [54, 59, 62, 66]),
    (69, 4, 31, [55, 59, 62, 66]),
    (73, 2, 33, [57, 62, 64, 69]),
    (75, 1, 33, [57, 61, 64, 69]),
]
PAT4 = [0, 1, 2, 3, 1, 2, 3, 2]
for (b0, nb, low, arp) in REL:
    P(b2t(b0), low + 12, 0.42, nb * BEAT, 0.002)
    P(b2t(b0), low, 0.32, nb * BEAT, 0.002)
    for e in range(nb * 2):
        v = 0.34 if e % 2 == 0 else 0.26
        P(b2t(b0 + e * 0.5), arp[PAT4[e % 8]], v, 1.25)
P(b2t(58.5), 74, 0.42, 2.5 * BEAT)  # D5 under the header

# Linux From Scratch: the low register climbs with the three strata
roll(47.5, [35, 47], 0.42, 2.5)
P(47.7, 54, 0.33, 2.2); P(48.15, 59, 0.33, 1.8); P(48.6, 62, 0.35, 1.4); P(49.6, 78, 0.3, 1.0)
roll(50.0, [31, 43], 0.38, 1.25); P(50.3125, 50, 0.3, 0.9); P(50.625, 59, 0.31, 0.6); P(50.9375, 66, 0.32, 0.3)
roll(51.25, [33, 45], 0.4, 1.25); P(51.5625, 52, 0.31, 0.9); P(51.875, 57, 0.33, 0.6); P(52.1875, 61, 0.35, 0.3)

# Final card: rolled Dmaj9, then the motif under "Beyond the familiar." (54.6)
roll(52.5, [26, 38, 45, 54, 61, 64, 69], 0.5, 6.5, spread=0.026)
P(54.6, 78, 0.4, 0.5, 0); P(55.08, 76, 0.36, 0.5, 0); P(55.56, 74, 0.38, 3.0, 0)
P(56.05, 81, 0.26, 2.5, 0)

for (t, m, v, hold) in piano_events:
    y = piano_note(m, v, max(0.1, hold))
    p = float(np.clip((m - 62) / 34, -0.45, 0.45))
    st = pan2(y, p)
    add(piano, t, st)
    add(send, t, st * 0.3)


# ── bells, swells, shimmer ───────────────────────────────────────────────────
def bell(t0, m, level=0.05, decay=2.6, p=0.0):
    n = int(decay * 3.2 * SR); tt = np.arange(n) / SR
    fc = mtof(m)
    idx = 1.6 * np.exp(-tt / 0.32)
    v = np.sin(2 * np.pi * fc * tt + idx * np.sin(2 * np.pi * fc * 2 * tt)) * np.exp(-tt / decay)
    v += 0.22 * np.sin(2 * np.pi * fc * 2.76 * tt) * np.exp(-tt / (decay * 0.28))
    v *= np.minimum(1, tt / 0.002)
    st = pan2(v * level, p)
    add(bells, t0, st)
    add(send, t0, st * 0.9)


def reverse_swell(t_end, notes, dur, level):
    n = int(dur * SR)
    buf = np.zeros(n)
    for m in notes:
        x = piano_note(m, 0.55, dur + 0.5)[:n]
        buf[:len(x)] += x
    rev = buf[::-1] * np.linspace(0, 1, n) ** 1.5
    st = np.stack([rev, np.roll(rev, 90)], axis=1) * level
    add(fx, t_end - dur, st)
    add(send, t_end - dur, st * 0.6)


def air_swell(t0, t1, f0, f1, level):
    n = int((t1 - t0) * SR); tt = np.arange(n) / SR
    x = tt / (t1 - t0)
    nz = rng.standard_normal((n, 2))
    fcv = f0 * (f1 / f0) ** x
    v = sweep_filter(nz, fcv, 'band', width=0.6) * (x ** 2.2)[:, None] * level
    v *= np.clip((t1 - t0 - tt) / 0.06, 0, 1)[:, None]
    add(fx, t0, v)
    add(send, t0, v * 0.5)


# 0.5–3.0: a faint glass shimmer while the ring draws
n = int(3.4 * SR); tt = np.arange(n) / SR
sh = sum(np.sin(2 * np.pi * mtof(m) * tt + k) * w for k, (m, w) in enumerate([(86, 0.5), (93, 0.3), (100, 0.15)]))
sh *= np.clip(tt / 0.9, 0, 1) * np.where(tt > 2.4, np.exp(-(tt - 2.4) / 0.5), 1) * (0.8 + 0.2 * np.sin(2 * np.pi * 4.5 * tt))
add(bells, 0.5, pan2(sh * 0.018, 0.1)); add(send, 0.5, pan2(sh * 0.02, 0.1))

# 4.7: the moon settles — the eclipse
bell(4.7, 86, 0.05, 3.0, -0.2); bell(4.73, 93, 0.032, 2.6, 0.25)
air_swell(3.4, 4.7, 400, 2400, 0.012)
# 13.75: "Beyond the familiar."
bell(13.75, 90, 0.026, 2.4, 0.2)
# into the principles
reverse_swell(17.5, [47, 54, 59, 66], 1.4, 0.55); air_swell(16.3, 17.5, 300, 3200, 0.014)
# into the release model
air_swell(35.4, 36.25, 500, 3000, 0.011)
# a bell rises with each branch: Stable, Testing, Development, then all
bell(38.125, 81, 0.05, 2.4, -0.25); bell(40.625, 83, 0.05, 2.4, 0.0); bell(43.125, 86, 0.05, 2.4, 0.25)
bell(45.625, 88, 0.045, 2.6, 0.1); bell(45.65, 81, 0.035, 2.6, -0.2); bell(46.875, 85, 0.045, 2.4, 0.0)
# promotions (DEVELOPMENT → TESTING → STABLE): faint glass taps where the dots land
for k in range(9):
    tl = 43.6 + k * 0.28 + 1.15
    if tl > 47.2:
        break
    m = [86, 83, 81, 78, 81, 83, 76, 78, 81][k]
    bell(tl, m, 0.014, 0.9, float(np.clip(-0.5 + rng.random(), -0.5, 0.5)))
# "Проект в активной разработке"
bell(49.6, 90, 0.018, 2.0, 0.2)
# into the final card: reversed piano + soft air, no boom
reverse_swell(52.5, [45, 52, 57, 61, 64, 69], 1.6, 0.6); air_swell(51.2, 52.5, 250, 3600, 0.016)


def low_swell(t0, level):
    n = int(5.0 * SR); tt = np.arange(n) / SR
    f = 37 + 30 * np.exp(-tt / 0.08)
    body = np.sin(2 * np.pi * np.cumsum(f) / SR) * (1 - np.exp(-tt / 0.02)) * np.exp(-tt / 1.3)
    breath = lp(rng.standard_normal(n), 500) * np.exp(-tt / 0.35) * 0.18
    add(fx, t0, pan2((body + breath) * level, 0))


low_swell(52.5, 0.28)
bell(52.55, 86, 0.045, 3.4, -0.25); bell(52.58, 93, 0.032, 3.0, 0.25); bell(52.62, 90, 0.026, 3.0, 0.0)
bell(56.05, 93, 0.022, 3.0, 0.15)


# ── mix ──────────────────────────────────────────────────────────────────────
tt_all = np.arange(N) / SR
duck = np.ones(N)
for kt, lv in kick_times:
    i0 = int(kt * SR); i1 = min(N, i0 + int(0.5 * SR))
    seg = tt_all[i0:i1] - kt
    duck[i0:i1] = np.minimum(duck[i0:i1], 1 - 0.35 * lv * np.exp(-seg / 0.14))
bass *= duck[:, None]; strings *= (0.6 + 0.4 * duck)[:, None]

send += strings * 0.45 + bass * 0.02

# warm hall IR (~3 s)
irn = int(3.2 * SR); it = np.arange(irn) / SR
ir = rng.standard_normal((irn, 2)) * np.exp(-it / 0.62)[:, None]
ir = lp(ir, 4600); ir[: int(0.022 * SR)] = 0
ir /= np.sqrt((ir ** 2).sum(axis=0))
rev = np.stack([signal.fftconvolve(send[:, c], ir[:, c])[:N] for c in range(2)], axis=1)
rev = hp(rev, 140)

G = {'piano': 1.6, 'strings': 0.32, 'bass': 0.24, 'drums': 0.42, 'bells': 1.0, 'fx': 0.8, 'rev': 0.32}
stems = {'piano': piano, 'strings': strings, 'bass': bass, 'drums': drums, 'bells': bells, 'fx': fx, 'rev': rev}
mix = sum(stems[k] * G[k] for k in stems)
mix = hp(mix, 26)
mix += hp(mix, 3200) * 0.45  # gentle high shelf: a little air on top of the felt
mix -= lp(mix, 65) * 0.3    # and a little less weight under 65 Hz
rms = np.sqrt(lp(np.mean(mix ** 2, axis=1), 5) + 1e-9)
thr = 0.2
gain = np.where(rms > thr, (thr / rms) ** 0.35, 1.0)
mix *= gain[:, None]
mix = np.tanh(mix * 1.1) / 1.1
fade_in = np.clip(tt_all / 0.05, 0, 1)
fade_out = np.clip((DUR - tt_all) / 1.6, 0, 1) ** 1.4
mix *= (fade_in * fade_out)[:, None]
mix /= np.max(np.abs(mix)) / 0.89

out = sys.argv[1] if len(sys.argv) > 1 else 'soundtrack.wav'
wavfile.write(out, SR, mix.astype(np.float32))
print('wrote', out, f'{DUR:.1f}s', 'peak', float(np.max(np.abs(mix))), 'piano notes', len(piano_events), 'unique', len(_pc))

if len(sys.argv) > 2:  # optional: dump stems for level checks
    import os
    os.makedirs(sys.argv[2], exist_ok=True)
    for k in stems:
        wavfile.write(os.path.join(sys.argv[2], k + '.wav'), SR, (stems[k] * G[k]).astype(np.float32))
