#!/usr/bin/env python3
"""Готовит логотип для ролика: снимает фон, форму знака не меняет.

Исходник (assets/logo-original.jpg) — однотонный зелёный знак на чёрном фоне,
по краям светлая кайма от сглаживания на белом. Скрипт:
  * берёт цвет заливки как медиану зелёных пикселей (сам знак не перекрашивается);
  * считает прозрачность каждого пикселя: по яркости для перехода «знак → чёрный»
    и по цветности для светлой каймы (белая кайма — это фон, а не знак);
  * обрезает по краям знака с небольшим полем и сохраняет assets/logo.png (RGBA).

    python3 tools/prepare_logo.py [вход] [выход]
"""
import os
import sys

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
src = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, 'assets', 'logo-original.jpg')
dst = sys.argv[2] if len(sys.argv) > 2 else os.path.join(ROOT, 'assets', 'logo.png')

a = np.asarray(Image.open(src).convert('RGB')).astype(np.float64)
luma = a @ np.array([0.299, 0.587, 0.114])

# цвет заливки
greenish = (a[..., 1] > a[..., 0] + 15) & (a[..., 1] > a[..., 2] + 10) & (luma > 40)
G = np.median(a[greenish], axis=0)
lumaG = G @ np.array([0.299, 0.587, 0.114])

# прозрачность по яркости: чёрный фон -> 0, заливка -> 1
a_luma = np.clip((luma / lumaG - 0.05) / (0.85 - 0.05), 0, 1)   # запас на шум JPEG внутри заливки
# прозрачность по цветности: белое и чёрное не имеют цветности, заливка — имеет
dG = G - G.mean()
dc = a - a.mean(axis=2, keepdims=True)
a_chroma = np.clip((dc @ dG) / (dG @ dG), 0, 1.5)
t = np.clip((a_chroma - 0.10) / (0.75 - 0.10), 0, 1)
a_chroma = t * t * (3 - 2 * t)
alpha = np.minimum(a_luma, a_chroma)
alpha[alpha < 0.02] = 0

# обрезка по знаку с полем 1,5 %
ys, xs = np.nonzero(alpha > 0.02)
pad = int(round(0.015 * max(a.shape[:2])))
y0, y1 = max(0, ys.min() - pad), min(a.shape[0], ys.max() + 1 + pad)
x0, x1 = max(0, xs.min() - pad), min(a.shape[1], xs.max() + 1 + pad)
side = max(y1 - y0, x1 - x0)                     # квадрат, центр знака сохраняется
cy, cx = (y0 + y1) / 2, (x0 + x1) / 2
y0, x0 = int(round(cy - side / 2)), int(round(cx - side / 2))

mask = np.zeros((side, side))
sy0, sx0 = max(0, y0), max(0, x0)
sy1, sx1 = min(a.shape[0], y0 + side), min(a.shape[1], x0 + side)
mask[sy0 - y0:sy1 - y0, sx0 - x0:sx1 - x0] = alpha[sy0:sy1, sx0:sx1]
rgba = np.dstack([np.full((side, side, 3), np.round(G), dtype=np.uint8),
                  np.round(mask * 255).astype(np.uint8)])
img = Image.fromarray(rgba, 'RGBA')
if side > 1200:
    img = img.resize((1200, 1200), Image.LANCZOS)
img.save(dst, optimize=True)
print(f'{dst}: {img.size[0]}×{img.size[1]}, цвет знака #{int(round(G[0])):02X}{int(round(G[1])):02X}{int(round(G[2])):02X}')
