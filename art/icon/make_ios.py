"""Every iPhone and iPad icon size from the full-bleed art (AppIcon.png, 1024 square, no alpha),
so the icon set names each size Xcode asks for and no device scales one itself.

    python3 make_ios.py AppIcon.png <AppIcon.appiconset>
"""
import sys, pathlib
from PIL import Image

art, outdir = Image.open(sys.argv[1]).convert("RGB"), pathlib.Path(sys.argv[2])

# (idiom, points, scales)
SIZES = [
    ("iphone", 20, (2, 3)), ("iphone", 29, (2, 3)), ("iphone", 38, (2, 3)), ("iphone", 40, (2, 3)),
    ("iphone", 60, (2, 3)), ("iphone", 64, (2, 3)), ("iphone", 68, (2,)),
    ("ipad", 20, (1, 2)), ("ipad", 29, (1, 2)), ("ipad", 40, (1, 2)), ("ipad", 76, (1, 2)),
    ("ipad", 83.5, (2,)),
]

entries = []
for idiom, pt, scales in SIZES:
    for s in scales:
        px = round(pt * s)
        label = f"{pt:g}x{pt:g}"
        name = f"ios_{px}.png"
        art.resize((px, px), Image.LANCZOS).save(outdir / name, optimize=True)
        entries.append({"filename": name, "idiom": idiom, "scale": f"{s}x", "size": label})
entries.append({"filename": "AppIcon.png", "idiom": "ios-marketing", "scale": "1x", "size": "1024x1024"})

for e in entries:
    print(e)
