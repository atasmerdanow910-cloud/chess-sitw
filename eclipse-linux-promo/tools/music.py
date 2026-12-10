#!/usr/bin/env python3
"""Музыка для ролика Eclipse Linux: спокойная атмосферная электроника, синтезируется с нуля.

Без сэмплов и чужих записей: пэды, арпеджио, колокольчики, мягкая перкуссия
и звуки интерфейса генерируются здесь же. Акценты берутся из src/timeline.json,
поэтому совпадают с событиями на экране.

    python3 tools/music.py            -> build/music.wav (48 кГц, стерео, около -16 LUFS)
"""
import json
import math
import os
import subprocess
import sys

import numpy as np
from scipy import signal
from scipy.io import wavfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TL = json.load(open(os.path.join(ROOT, 'src', 'timeline.json'), encoding='utf-8'))
SR = 48000
DUR = float(TL['duration'])
N = int(SR * DUR)
BEAT = 60.0 / TL['bpm']          # 0.625 с
BAR = 4 * BEAT                   # 2.5 с
rng = np.random.default_rng(20261210)
T = np.arange(N) / SR


def mtof(m):
    return 440.0 * 2 ** ((m - 69) / 12)


def buf():
    return np.zeros((N, 2))


def add(dst, t0, sig, gain=1.0):
    """Добавляет стерео-сигнал в дорожку с момента t0 (секунды)."""
    i0 = int(round(t0 * SR))
    if i0 >= N:
        return
    if sig.ndim == 1:
        sig = np.stack([sig, sig], 1)
    if i0 < 0:
        sig = sig[-i0:]
        i0 = 0
    n = min(len(sig), N - i0)
    dst[i0:i0 + n] += sig[:n] * gain


def pan(mono, p):
    """Равномощностная панорама, p от -1 (лево) до 1 (право)."""
    a = (p + 1) * math.pi / 4
    return np.stack([mono * math.cos(a), mono * math.sin(a)], 1)


def env_points(points, t):
    ts, vs = zip(*points)
    return np.interp(t, ts, vs)


# ---------- генераторы ----------
TABLE_N = 4096
_k = np.arange(1, 17)
_ph = np.arange(TABLE_N) / TABLE_N
SAW = (1.0 / _k[:, None] ** 1.25 * np.sin(2 * np.pi * _k[:, None] * _ph[None, :])).sum(0)
SAW /= np.abs(SAW).max()


def osc(freq, n, phase0=0.0, table=SAW):
    ph = (phase0 + freq * np.arange(n) / SR) % 1.0
    idx = ph * TABLE_N
    i0 = idx.astype(np.int64)
    fr = idx - i0
    return table[i0] * (1 - fr) + table[(i0 + 1) % TABLE_N] * fr


def tv_lowpass(x, cutoff_at, block=256, order=2):
    """Фильтр низких частот с плавно меняющейся частотой среза."""
    y = np.zeros_like(x)
    zi = None
    for s0 in range(0, len(x), block):
        fc = float(np.clip(cutoff_at((s0 + block / 2) / SR), 40, SR * 0.45))
        sos = signal.butter(order, fc, 'low', fs=SR, output='sos')
        if zi is None:
            zi = np.zeros((sos.shape[0], 2, x.shape[1]))
        y[s0:s0 + block], zi = signal.sosfilt(sos, x[s0:s0 + block], axis=0, zi=zi)
    return y


def filt(x, kind, f, order=2):
    sos = signal.butter(order, f, kind, fs=SR, output='sos')
    return signal.sosfilt(sos, x, axis=0)


# ---------- гармония: один аккорд на такт ----------
V = {
    'Dmaj9': [57, 61, 64, 66, 69], 'Bm9': [57, 61, 62, 66, 69], 'Gmaj9': [57, 59, 62, 66, 69],
    'Asus4': [57, 59, 62, 64, 69], 'Aadd9': [57, 61, 64, 69, 71], 'Em9': [55, 59, 62, 66, 67],
    'G/D': [59, 62, 66, 69, 71], 'Dfull': [57, 61, 64, 66, 69, 74],
}
ROOT_NOTE = {'Dmaj9': 38, 'Bm9': 35, 'Gmaj9': 43, 'Asus4': 45, 'Aadd9': 45, 'Em9': 40, 'G/D': 38, 'Dfull': 38}
# (начало, конец, аккорд) — смены точно на границах тактов и сцен
CHORDS = []
prog = ['Dmaj9', 'Dmaj9', 'Bm9', 'Gmaj9', 'A', 'Dmaj9', 'Bm9', 'Gmaj9', 'Dmaj9', 'Bm9', 'Gmaj9', 'A', 'Em9', 'GA', 'Dfull', 'G/D', 'Dfull']
for b, c in enumerate(prog):
    a = b * BAR
    if c == 'A':
        CHORDS += [(a, a + 2 * BEAT, 'Asus4'), (a + 2 * BEAT, a + BAR, 'Aadd9')]
    elif c == 'GA':
        CHORDS += [(a, a + 2 * BEAT, 'Gmaj9'), (a + 2 * BEAT, a + BAR, 'Aadd9')]
    else:
        CHORDS.append((a, a + BAR, c))
CHORDS[-1] = (CHORDS[-1][0], DUR, CHORDS[-1][2])


def chord_at(t):
    for a, b, c in CHORDS:
        if a <= t < b:
            return c
    return CHORDS[-1][2]


S = {k: tuple(v) for k, v in TL['scenes'].items()}
FINAL = S['s6_final'][0]

# ---------- пэд ----------
pad = buf()
REL = 1.4
for a, b, c in CHORDS:
    n = int((b - a + REL) * SR)
    tt = np.arange(n) / SR
    att = 0.15 if abs(a - FINAL) < 1e-6 else 0.85
    e = np.clip(tt / att, 0, 1)
    e = np.sin(e * np.pi / 2) ** 2
    e *= np.where(tt > (b - a), np.exp(-(tt - (b - a)) / 0.45), 1.0)
    for m in V[c]:
        f = mtof(m)
        for side, det in ((0, -6.0), (0, 3.0), (1, 6.0), (1, -3.0)):
            w = osc(f * 2 ** (det / 1200), n, rng.random())
            pad[int(a * SR):int(a * SR) + n, side][:len(w)] += (w * e)[:N - int(a * SR)] * 0.16
pad_cut = lambda t: float(np.interp(t, [0, 4, 12.5, 20, 30, 34.95, 35.2, 39, 43],
                                     [520, 1150, 1950, 2700, 3200, 5400, 4300, 3000, 1900]))
pad = tv_lowpass(pad, pad_cut)
pad = filt(pad, 'high', 110)
pad = pad - 0.32 * filt(pad, 'band', [220, 430])          # мягкий провал 220–430 Гц против «каши»
pad *= env_points([(0, 0), (2.6, 0.85), (5, 1), (43, 1)], T)[:, None]

# ---------- мягкий бас (без тяжёлого низа) ----------
bass = buf()
for a, b, c in CHORDS:
    if a < S['s3_interface'][0] - 1e-6:
        continue
    n = int((b - a + 0.6) * SR)
    tt = np.arange(n) / SR
    f = mtof(ROOT_NOTE[c])
    e = np.clip(tt / 0.25, 0, 1) * np.where(tt > (b - a), np.exp(-(tt - (b - a)) / 0.18), 1)
    w = np.sin(2 * np.pi * f * tt) + 0.22 * np.sin(4 * np.pi * f * tt) + 0.08 * np.sin(6 * np.pi * f * tt)
    add(bass, a, w * e)
bass = filt(bass, 'high', 62)
bass *= env_points([(12.5, 0), (14, 0.7), (20, 1), (42, 1), (43, 0.6)], T)[:, None]


# ---------- арпеджио ----------
def pluck(f, vel, bright, length=1.4):
    n = int(length * SR)
    tt = np.arange(n) / SR
    att = np.clip(tt / 0.004, 0, 1)
    w = (np.sin(2 * np.pi * f * tt) * np.exp(-tt / 0.55)
         + 0.42 * bright * np.sin(4 * np.pi * f * tt) * np.exp(-tt / 0.22)
         + 0.16 * bright * np.sin(6 * np.pi * f * tt) * np.exp(-tt / 0.12)
         + 0.06 * bright * np.sin(8 * np.pi * f * tt) * np.exp(-tt / 0.07))
    return w * att * vel


arp = buf()
PATTERN = [0, 2, 4, 2, 3, 1, 4, 2]
for b in range(2, 16):
    a = b * BAR
    if a < S['s3_interface'][0]:
        step, vel, br = 2, 0.5, 0.35          # сцена 2: четверти, тихо
    elif a < S['s4_values'][0]:
        step, vel, br = 1, 0.55, 0.55         # сцена 3: восьмые
    elif a < S['s5_project'][0]:
        step, vel, br = 1, 0.65, 0.75         # сцена 4
    elif a < FINAL:
        step, vel, br = 1, 0.62, 0.9          # сцена 5: нарастание
    elif b == 14:
        step, vel, br = 2, 0.55, 0.7          # финал: реже
    else:
        step, vel, br = 4, 0.45, 0.6
    sub = 2 if (b == 13) else 1               # такт перед финалом — шестнадцатые
    for i in range(0, 8 * sub, step):
        t0 = a + i * (BEAT / 2 / sub)
        if t0 >= 40.0:
            break
        notes = [m + 12 for m in V[chord_at(t0 + 1e-4)]]
        m = notes[PATTERN[(i // step) % len(PATTERN)] % len(notes)]
        accent = 1.0 if i % 8 == 0 else (0.8 if i % 4 == 0 else 0.62)
        hum = 1 + 0.08 * (rng.random() - 0.5)
        ramp = 1 + (0.35 * (i / (8 * sub)) if b == 13 else 0)
        p = pluck(mtof(m), vel * accent * hum * ramp, br)
        add(arp, t0 + 0.004 * rng.random(), pan(p, 0.35 * math.sin(i * 1.3 + b)))


def pingpong(x, d=3 * BEAT / 4, fb=0.36, taps=7, lp=3000):
    y = np.zeros_like(x)
    n = int(d * SR)
    cur = x.mean(1)
    sos = signal.butter(1, lp, 'low', fs=SR, output='sos')
    for k in range(1, taps + 1):
        cur = signal.sosfilt(sos, cur)
        if n * k >= len(x):
            break
        y[n * k:, k % 2] += fb ** k * cur[:len(cur) - n * k]
    return y


arp = arp + 0.55 * pingpong(arp)
arp = filt(arp, 'high', 180)


# ---------- колокольчики (FM) на ключевых событиях ----------
def bell(f, vel=1.0, length=4.5, ratio=3.5, index=1.6):
    n = int(length * SR)
    tt = np.arange(n) / SR
    idx = index * np.exp(-tt / 0.7)
    mod = np.sin(2 * np.pi * f * ratio * tt)
    w = np.sin(2 * np.pi * f * tt + idx * mod) * np.exp(-tt / 1.9)
    w += 0.25 * np.sin(2 * np.pi * 2 * f * tt) * np.exp(-tt / 0.9)
    return w * np.clip(tt / 0.003, 0, 1) * vel


bells = buf()
def chime(t, m, vel=1.0, p=0.0):
    add(bells, t, pan(bell(mtof(m), vel), p))

chime(TL['s1']['logo'] + 0.1, 74, 0.55, -0.15)        # эмблема в начале
chime(TL['s1']['logo'] + 0.28, 81, 0.35, 0.2)
for t, m, p in zip(TL['s2']['words'], [78, 81, 86], [-0.25, 0.0, 0.25]):   # «Свобода. Открытость. Возможности.»
    chime(t + 0.05, m, 0.5, p)
for t, m, p in zip(TL['s4']['blocks'], [81, 85, 88], [-0.35, 0.0, 0.35]):  # FRIENDLY / LIGHT / OPEN
    chime(t + 0.05, m, 0.48, p)
chime(TL['s5']['logo'] + 0.05, 76, 0.5, -0.1)          # эмблема проекта
chime(TL['s5']['logo'] + 0.2, 83, 0.32, 0.15)
for i, m in enumerate([62, 69, 74, 78]):                # финальный аккорд
    chime(FINAL + 0.05 + i * 0.055, m, 0.55 - i * 0.06, -0.3 + i * 0.2)
chime(TL['s6']['slogan'] + 0.1, 90, 0.3, 0.2)          # слоган
chime(TL['s6']['slogan'] + 0.32, 93, 0.2, -0.2)
chime(TL['s6']['cta'] + 0.05, 86, 0.32, 0.0)           # «Открой для себя…»

# ---------- мягкая перкуссия ----------
perc = buf()
noise = rng.standard_normal(int(0.2 * SR))
shaker_src = filt(noise, 'band', [5200, 11000])
tick_src = filt(noise, 'band', [1800, 4200])


def hit(src, decay, length=0.12):
    n = int(length * SR)
    tt = np.arange(n) / SR
    return src[:n] * np.exp(-tt / decay) * np.clip(tt / 0.0015, 0, 1)


SH = hit(shaker_src, 0.022)
TK = hit(tick_src, 0.012, 0.06)
for b in range(5, 14):
    a = b * BAR
    lvl = 0.45 if a < S['s4_values'][0] else (0.7 if a < S['s5_project'][0] else 0.9)
    for i in range(16):
        acc = [0.35, 0.12, 0.6, 0.14][i % 4]
        add(perc, a + i * BEAT / 4 + 0.003 * rng.random(), pan(SH * acc * lvl * (0.9 + 0.2 * rng.random()), 0.25))
    if a >= S['s4_values'][0]:
        for i in (1, 3):
            add(perc, a + i * BEAT, pan(TK * 0.5, -0.2))


def soft_kick(vel=1.0):
    n = int(0.45 * SR)
    tt = np.arange(n) / SR
    f = 62 + 100 * np.exp(-tt / 0.028)
    ph = 2 * np.pi * np.cumsum(f) / SR
    return np.sin(ph) * np.exp(-tt / 0.10) * np.clip(tt / 0.002, 0, 1) * vel


kick = buf()
for b in range(8, 14):
    a = b * BAR
    for i in (0, 2):
        add(kick, a + i * BEAT, soft_kick(0.8 if i == 0 else 0.6))
kick = filt(kick, 'low', 900)
# мягкий «вдох» на финальный аккорд вместо удара
bloom = buf()
nb = int(2.6 * SR)
tb = np.arange(nb) / SR
add(bloom, FINAL, (np.sin(2 * np.pi * mtof(38) * tb) * 0.8 + 0.3 * np.sin(2 * np.pi * mtof(50) * tb)) * np.exp(-tb / 0.9) * np.clip(tb / 0.02, 0, 1))

# ---------- атмосфера, свипы на переходах, нарастание к финалу ----------
fx = buf()
air = filt(rng.standard_normal((N, 2)), 'band', [2500, 9000])
air *= (0.5 + 0.5 * np.sin(2 * np.pi * T / 9.0)[:, None]) * 0.05
fx += air * env_points([(0, 0), (2, 1), (41, 1), (43, 0)], T)[:, None]


def swell(t0, length=1.5, f0=300, f1=2200, vel=1.0):
    n = int(length * SR)
    tt = np.arange(n) / SR
    src = rng.standard_normal((n, 2))
    k = tt / length
    shape = np.sin(np.pi * k) ** 2
    cut = lambda x: f0 + (f1 - f0) * math.sin(math.pi * min(1, x / length))
    y = tv_lowpass(src, cut, block=256, order=2)
    add(fx, t0, y * shape[:, None] * vel)


swell(TL['s2']['desktopIn'] - 0.3, 1.8, 250, 1600, 0.10)
swell(TL['s3']['pullBack'] - 0.1, 1.7, 300, 2000, 0.10)
swell(TL['s3']['out'] - 0.1, 1.4, 300, 1800, 0.08)
swell(TL['s4']['out'] - 0.1, 1.4, 300, 1800, 0.08)
swell(TL['s5']['toFinal'] - 0.1, 1.5, 300, 1800, 0.07)
# нарастание перед финальным аккордом
rl = FINAL - 31.0
nr = int(rl * SR)
tr = np.arange(nr) / SR
riser = tv_lowpass(rng.standard_normal((nr, 2)), lambda x: 350 + 5200 * (x / rl) ** 2.2, block=256)
riser *= ((tr / rl) ** 2.4 * np.clip((rl - tr) / 0.03, 0, 1))[:, None]
add(fx, 31.0, riser * 0.3)

# ---------- звуки интерфейса: клики и набор текста ----------
ui = buf()
for c in TL['s3']['clicks']:
    n = int(0.05 * SR)
    tt = np.arange(n) / SR
    blip = np.sin(2 * np.pi * 1750 * tt) * np.exp(-tt / 0.006)
    add(ui, c, pan(blip * 0.5 + hit(tick_src, 0.006, 0.05) * 0.6, 0.1))


def hash01(i):
    s = math.sin(i * 78.233 + 1.3) * 43758.5453
    return s - math.floor(s)


for e in TL['s3']['typing']:
    times = [e['start'] + (i + 0.3 * hash01(i)) / e['cps'] for i in range(len(e['cmd']))]
    n_ch = len(e['cmd'])
    times.append(e['start'] + (n_ch + 0.3 * hash01(n_ch)) / e['cps'] + 0.15)  # Enter, как в promo.html
    for j, t in enumerate(times):
        v = (0.75 + 0.5 * rng.random()) * (1.4 if j == len(times) - 1 else 1.0)
        add(ui, t, pan(hit(tick_src, 0.005, 0.04) * v * 0.32, 0.35))

# ---------- реверберация ----------
def make_ir(seconds=3.4, rts=(3.0, 2.5, 1.5)):
    n = int(seconds * SR)
    tt = np.arange(n) / SR
    ir = np.zeros((n, 2))
    for ch in range(2):
        nz = rng.standard_normal(n)
        acc = np.zeros(n)
        for (kind, f), rt in zip((('low', 500), ('band', [500, 4000]), ('high', 4000)), rts):
            acc += signal.sosfilt(signal.butter(2, f, kind, fs=SR, output='sos'), nz) * 10 ** (-3 * tt / rt)
        ir[:, ch] = acc * np.clip(tt / 0.012, 0, 1)
    ir = np.vstack([np.zeros((int(0.024 * SR), 2)), ir])
    return ir / np.sqrt((ir ** 2).sum(0)).max()


IR = make_ir()
send = pad * 0.45 + arp * 0.55 + bells * 0.7 + perc * 0.2 + fx * 0.25 + ui * 0.25 + bloom * 0.3
wet = np.stack([signal.fftconvolve(send[:, ch], IR[:, ch])[:N] for ch in range(2)], 1)

# ---------- сведение ----------
if '--levels' in sys.argv:
    def db(x, a, b):
        seg = x[int(a * SR):int(b * SR)]
        return 10 * np.log10((seg ** 2).mean() + 1e-12)
    G = dict(pad=0.95, bass=0.095, arp=0.8, bells=0.54, perc=1.3, kick=0.5, bloom=0.2, fx=0.9, ui=2.0, wet=0.6)
    for name, x in [('pad', pad), ('bass', bass), ('arp', arp), ('bells', bells), ('perc', perc), ('kick', kick),
                    ('fx', fx), ('ui', ui), ('wet', wet)]:
        g = G[name]
        print(f"{name:6s}", ' '.join(f"{db(x * g, a, b):7.1f}" for a, b in [(0, 5), (5, 12.5), (12.5, 20), (20, 30), (30, 35), (35, 42)]))
    sys.exit(0)
dbg = lambda d: 10 ** (d / 20)
pad_g = env_points([(0, dbg(-3)), (12.5, dbg(-3)), (20, dbg(-2.5)), (30, dbg(-1.5)), (34.9, dbg(-1)), (35.15, 1.0), (43, 1.0)], T)[:, None]
G = dict(pad=0.95, bass=0.095, arp=0.8, bells=0.54, perc=1.3, kick=0.5, bloom=0.2, fx=0.9, ui=2.0, wet=0.6)
mix = (pad * G['pad'] * pad_g + bass * G['bass'] + arp * G['arp'] + bells * G['bells'] + perc * G['perc']
       + kick * G['kick'] + bloom * G['bloom'] + fx * G['fx'] + ui * G['ui'] + wet * G['wet'])
mix = filt(mix, 'high', 32)
# общая динамика: тихое начало, раскрытие к финалу, мягкое затухание
mix *= env_points([(0, 0.0), (0.3, 0.62), (5, 0.68), (12.5, 0.78), (20, 0.86), (30, 0.92), (35, 1.0), (41.2, 1.0), (43, 0.0)], T)[:, None]
# мягкая компрессия
pw = signal.lfilter([0.002], [1, -0.998], (mix ** 2).mean(1))
lvl = 10 * np.log10(pw + 1e-12)
gain = 10 ** (np.minimum(0, (-17 - lvl) * (1 - 1 / 1.4)) / 20)
mix *= gain[:, None]
mix = np.tanh(mix * 1.1) / 1.1
mix /= np.abs(mix).max() / 0.7

os.makedirs(os.path.join(ROOT, 'build'), exist_ok=True)
raw = os.path.join(ROOT, 'build', 'music_raw.wav')
out = os.path.join(ROOT, 'build', 'music.wav')
wavfile.write(raw, SR, (mix * 32767).astype(np.int16))

# нормализация громкости по EBU R128 (два прохода ffmpeg loudnorm)
target = '-16'
m = subprocess.run(['ffmpeg', '-hide_banner', '-nostats', '-i', raw, '-af',
                    f'loudnorm=I={target}:TP=-1.5:LRA=11:print_format=json', '-f', 'null', '-'],
                   capture_output=True, text=True).stderr
js = json.loads(m[m.rindex('{'):m.rindex('}') + 1])
af = (f"loudnorm=I={target}:TP=-1.5:LRA=11:measured_I={js['input_i']}:measured_TP={js['input_tp']}:"
      f"measured_LRA={js['input_lra']}:measured_thresh={js['input_thresh']}:offset={js['target_offset']}:linear=true")
subprocess.run(['ffmpeg', '-y', '-hide_banner', '-loglevel', 'error', '-i', raw, '-af', af, '-ar', str(SR),
                '-c:a', 'pcm_s16le', out], check=True)
print(f"music: {out}  ({DUR:.1f} c, исходная громкость {js['input_i']} LUFS → {target} LUFS)")
