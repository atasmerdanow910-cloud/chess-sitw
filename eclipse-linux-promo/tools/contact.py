# Склейка нескольких кадров в одну контрольную картинку (только для проверки).
import sys
from PIL import Image
out, cols, files = sys.argv[1], int(sys.argv[2]), sys.argv[3:]
ims = [Image.open(f).convert('RGB') for f in files]
w = 640 if ims[0].width > ims[0].height else 360
ims = [im.resize((w, round(im.height * w / im.width)), Image.LANCZOS) for im in ims]
h = ims[0].height; rows = (len(ims) + cols - 1) // cols
sheet = Image.new('RGB', (cols * w + (cols + 1) * 8, rows * h + (rows + 1) * 8), (40, 40, 40))
for i, im in enumerate(ims):
    sheet.paste(im, (8 + (i % cols) * (w + 8), 8 + (i // cols) * (h + 8)))
sheet.save(out)
