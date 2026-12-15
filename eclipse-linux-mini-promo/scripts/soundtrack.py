"""Calm ambient soundtrack for the promo, synthesised from scratch (no samples).

Soft additive-synth pads follow a slow chord progression in D major; a quiet
bell marks each appearance of the logo, a soft click the CRT power-on, three
gentle plucks the three facts. Everything is read from the timeline in
index.html, so picture and sound stay in sync.

    python3 scripts/soundtrack.py output/soundtrack.wav
(the file is loudness-normalised afterwards by scripts/build.sh with ffmpeg)
"""
import re, sys, wave
import numpy as np

SR = 48000
OUT = sys.argv[1] if len(sys.argv) > 1 else "output/soundtrack.wav"
html = open("index.html", encoding="utf-8").read()
T = {k: float(v) for k, v in re.findall(r"^\s+(\w+):\s*([\d.]+),", html[html.index("const T = {"):], re.M)}
DUR = float(re.search(r"const DURATION = ([\d.]+);", html).group(1))
N = int(DUR * SR)
rng = np.random.default_rng(7)
L = np.zeros(N); R = np.zeros(N)

NOTE = {}
for i, name in enumerate(["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]):
    for octv in range(1, 8):
        NOTE[f"{name}{octv}"] = 440.0 * 2 ** ((i - 9) / 12 + (octv - 4))

def env(n, att, rel, hold_until):
    """raised-cosine attack, sustain, raised-cosine release (all in samples)"""
    e = np.ones(n)
    a = min(att, n); e[:a] = 0.5 - 0.5 * np.cos(np.pi * np.arange(a) / max(a, 1))
    r0 = min(hold_until, n)
    r = n - r0
    if r > 0:
        e[r0:] *= 0.5 + 0.5 * np.cos(np.pi * np.arange(r) / r)
    return e

def add(sig_l, sig_r, t0):
    i0 = int(t0 * SR)
    if i0 >= N: return
    n = min(len(sig_l), N - i0)
    L[i0:i0 + n] += sig_l[:n]; R[i0:i0 + n] += sig_r[:n]

def pad_note(f, t_on, t_off, amp, att=1.6, rel=2.2, cutoff=1900.0):
    n = int((t_off - t_on + rel) * SR)
    t = np.arange(n) / SR
    out = []
    # three unevenly detuned, unequal voices per channel: a soft ensemble without deep beating
    for voices in (((-8, .8), (1, 1.0), (6, .6)), ((-5, .6), (-1, 1.0), (8, .8))):   # left / right
        s = np.zeros(n)
        for c, va in voices:
            fv = f * 2 ** (c / 1200)
            for h in range(1, 40):
                fh = fv * h
                if fh > 6000: break
                a = va * h ** -1.3 / np.sqrt(1 + (fh / cutoff) ** 4)
                s += a * np.sin(2 * np.pi * fh * t + rng.uniform(0, 2 * np.pi))
        out.append(s / 2.4)
    e = env(n, int(att * SR), int(rel * SR), int((t_off - t_on) * SR))
    trem = 1 + 0.06 * np.sin(2 * np.pi * 0.13 * t + rng.uniform(0, 6.28))
    add(out[0] * e * trem * amp, out[1] * e * trem * amp, t_on)

def bass_note(f, t_on, t_off, amp, att=2.0, rel=2.4):
    n = int((t_off - t_on + rel) * SR)
    t = np.arange(n) / SR
    s = np.sin(2 * np.pi * f * t) + 0.18 * np.sin(2 * np.pi * 2 * f * t + 0.5) + 0.05 * np.sin(2 * np.pi * 3 * f * t)
    e = env(n, int(att * SR), int(rel * SR), int((t_off - t_on) * SR))
    add(s * e * amp, s * e * amp, t_on)

def bell(f, t0, amp, decay=2.6, pan=0.0):
    """soft FM bell: inharmonic modulator, decaying index"""
    n = int((decay * 4) * SR)
    t = np.arange(n) / SR
    idx = 1.6 * np.exp(-t / 0.7)
    s = np.sin(2 * np.pi * f * t + idx * np.sin(2 * np.pi * f * 3.5 * t))
    s += 0.35 * np.sin(2 * np.pi * 2 * f * t) * np.exp(-t / (decay * 0.4))
    e = np.exp(-t / decay) * np.minimum(1, t / 0.006)
    s *= e * amp
    add(s * (1 - pan) * 0.9, s * (1 + pan) * 0.9, t0)

def pluck(f, t0, amp, pan=0.0):
    """kalimba-like: a few harmonics with short decays"""
    n = int(3.0 * SR)
    t = np.arange(n) / SR
    s = (np.sin(2 * np.pi * f * t) * np.exp(-t / 0.9)
         + 0.25 * np.sin(2 * np.pi * 2 * f * t) * np.exp(-t / 0.35)
         + 0.08 * np.sin(2 * np.pi * 5.4 * f * t) * np.exp(-t / 0.08))
    s *= np.minimum(1, t / 0.004) * amp
    add(s * (1 - pan), s * (1 + pan), t0)

def power_click(t0, amp):
    """CRT power-on: a short soft thump plus a faint filtered tick"""
    n = int(0.5 * SR)
    t = np.arange(n) / SR
    thump = np.sin(2 * np.pi * (52 + 30 * np.exp(-t / 0.03)) * t) * np.exp(-t / 0.09)
    noise = rng.standard_normal(n)
    spec = np.fft.rfft(noise); fr = np.fft.rfftfreq(n, 1 / SR)
    spec *= np.exp(-((fr - 2600) / 1400) ** 2)
    tick = np.fft.irfft(spec, n) * np.exp(-t / 0.012)
    tick /= np.abs(tick).max() + 1e-9
    s = (0.8 * thump + 0.25 * tick) * np.minimum(1, t / 0.002) * amp
    add(s, s, t0)

# ---------------- score ----------------
CH = {
    "Dmaj9":  ("D2", ["F#3", "A3", "C#4", "E4"]),
    "Bm11":   ("B1", ["A3", "D4", "E4", "F#4"]),
    "Gmaj9":  ("G2", ["B3", "D4", "F#4", "A4"]),
    "Em9":    ("E2", ["G3", "B3", "D4", "F#4"]),
    "A9sus4": ("A2", ["G3", "B3", "D4", "E4"]),
}
plan = [
    ("Dmaj9",  T["fadeIn"] + 0.1, T["pcIn"] + 0.2, 2.6),
    ("Bm11",   T["pcIn"] - 0.2,   T["crt"] + 0.1,  1.6),
    ("Gmaj9",  T["crt"] - 0.3,    T["facts"] + 0.1, 1.4),
    ("Em9",    T["facts"] - 0.3,  T["facts"] + 3.1, 1.4),
    ("A9sus4", T["facts"] + 2.8,  T["logo2In"] + 0.3, 1.5),
    ("Dmaj9",  T["logo2In"],      T["end"] - 0.3, 1.8),
]
for name, t_on, t_off, att in plan:
    bass, notes = CH[name]
    bass_note(NOTE[bass], t_on, t_off, 0.065, att=att + 0.4)
    for k, nm in enumerate(notes):
        pad_note(NOTE[nm], t_on + 0.06 * k, t_off, 0.10, att=att)
    # airy shimmer: the top chord tone one octave up, very soft
    pad_note(NOTE[notes[-1]] * 2, t_on + 0.4, t_off, 0.022, att=att + 1.0, cutoff=3000.0)

bell(NOTE["D5"], T["logoIn"] + 0.05, 0.11, pan=-0.1)
bell(NOTE["A5"], T["logoIn"] + 0.30, 0.06, pan=0.15)
power_click(T["crt"], 0.10)
pluck(NOTE["B4"],  T["facts"] + 0.05, 0.12, pan=-0.15)
pluck(NOTE["D5"],  T["facts"] + 1.20, 0.12, pan=0.0)
pluck(NOTE["F#5"], T["facts"] + 2.35, 0.12, pan=0.15)
bell(NOTE["D5"], T["logo2In"] + 0.05, 0.11, pan=-0.1)
bell(NOTE["A5"], T["logo2In"] + 0.30, 0.06, pan=0.15)
bell(NOTE["A5"], T["soon"] + 0.15, 0.07, pan=0.1)
bell(NOTE["D6"], T["soon"] + 0.40, 0.045, pan=-0.1)

# ---------------- reverb (convolution with a synthetic hall) ----------------
def impulse(seconds=3.6, rt_low=3.2, rt_high=1.4, seed=11):
    n = int(seconds * SR); t = np.arange(n) / SR
    r = np.random.default_rng(seed)
    irs = []
    for ch in range(2):
        w = r.standard_normal(n)
        spec = np.fft.rfft(w); fr = np.fft.rfftfreq(n, 1 / SR)
        lo = np.fft.irfft(spec * (fr < 1200), n) * np.exp(-6.9 * t / rt_low)
        hi = np.fft.irfft(spec * ((fr >= 1200) & (fr < 7000)), n) * np.exp(-6.9 * t / rt_high)
        ir = lo + 0.6 * hi
        ir *= np.minimum(1, t / 0.02)                       # soft onset
        ir[: int(0.018 * SR)] = 0                           # pre-delay
        irs.append(ir / np.sqrt(np.sum(ir ** 2)))
    return irs

def convolve(x, h):
    m = len(x) + len(h) - 1
    nfft = 1 << (m - 1).bit_length()
    return np.fft.irfft(np.fft.rfft(x, nfft) * np.fft.rfft(h, nfft), nfft)[: len(x)]

irL, irR = impulse()
wetL, wetR = convolve(L, irL), convolve(R, irR)
mixL = 0.78 * L + 0.42 * wetL
mixR = 0.78 * R + 0.42 * wetR

# remove DC / sub rumble (gentle 30 Hz high-pass in the frequency domain)
def highpass(x, fc=30):
    spec = np.fft.rfft(x); fr = np.fft.rfftfreq(len(x), 1 / SR)
    spec *= 1 / np.sqrt(1 + (fc / np.maximum(fr, 1e-3)) ** 4)
    return np.fft.irfft(spec, len(x))
mixL, mixR = highpass(mixL), highpass(mixR)

# master fades: rise with the light, settle into silence with the final fade
t = np.arange(N) / SR
fade_in = np.clip((t - T["fadeIn"] + 0.1) / 2.6, 0, 1); fade_in = 0.5 - 0.5 * np.cos(np.pi * fade_in)
fade_out = np.clip((t - (T["end"] - 0.4)) / (DUR - T["end"] + 0.35), 0, 1); fade_out = 0.5 + 0.5 * np.cos(np.pi * fade_out)
g = fade_in * fade_out
mixL *= g; mixR *= g

peak = max(np.abs(mixL).max(), np.abs(mixR).max())
mixL, mixR = mixL / peak * 0.7, mixR / peak * 0.7
pcm = (np.stack([mixL, mixR], axis=1) * 32767).astype(np.int16)
with wave.open(OUT, "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR); w.writeframes(pcm.tobytes())
print(f"wrote {OUT}: {DUR:.2f} s, peak normalised to -3.1 dBFS")
