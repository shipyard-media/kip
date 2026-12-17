"""A sheet for looking at the icon: the iPhone icon as the Home Screen masks it, and the Mac sizes
at their real pixel sizes on light and dark backgrounds (also enlarged 4x, pixel for pixel)."""
import sys, pathlib
from PIL import Image, ImageDraw

ios, mac, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3]
W, H = 1400, 980
sheet = Image.new("RGB", (W, H), (242, 242, 247))
dark = Image.new("RGB", (W // 2, 360), (30, 30, 30))
sheet.paste(dark, (W // 2, 620))

def masked(size):
    big = Image.open(ios).convert("RGB").resize((size * 4, size * 4), Image.LANCZOS)
    m = Image.new("L", big.size, 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, size * 4 - 1, size * 4 - 1), radius=int(size * 4 * 0.2237), fill=255)
    big.putalpha(m)
    return big.resize((size, size), Image.LANCZOS)

x = 40
for s in (520, 180, 120, 80, 58, 40):
    img = masked(s)
    sheet.paste(img, (x, 40 + (520 - s)), img)
    x += s + 30

for half, x0 in (("light", 40), ("dark", W // 2 + 40)):
    x = x0
    for name in ("icon_16x16.png", "icon_32x32.png", "icon_32x32@2x.png", "icon_128x128.png"):
        img = Image.open(mac / name)
        sheet.paste(img, (x, 640), img)
        x += img.width + 24
    x = x0
    for name in ("icon_16x16.png", "icon_32x32.png"):
        img = Image.open(mac / name)
        img = img.resize((img.width * 4, img.height * 4), Image.NEAREST)
        sheet.paste(img, (x, 800), img)
        x += img.width + 24
sheet.save(out)
