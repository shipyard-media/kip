"""The Mac icon sizes, in Hashmark's style: the art in a rounded square (824 of 1024, radius 185)
on a transparent canvas with a soft drop shadow below, as the macOS icon grid draws it."""
import sys, pathlib
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

art, outdir = sys.argv[1], pathlib.Path(sys.argv[2])
outdir.mkdir(parents=True, exist_ok=True)
K = 4                      # draw at 4096 and scale down for smooth edges
N, inset, side, radius = 1024 * K, 100 * K, 824 * K, 185 * K

shape = Image.new("L", (N, N), 0)
ImageDraw.Draw(shape).rounded_rectangle((inset, inset, inset + side - 1, inset + side - 1), radius=radius, fill=255)

shadow = Image.new("L", (N, N), 0)
shadow.paste(shape, (0, 12 * K))
shadow = shadow.filter(ImageFilter.GaussianBlur(14 * K)).point(lambda v: int(v * 0.30))

canvas = Image.new("RGBA", (N, N), (0, 0, 0, 0))
canvas.paste(Image.new("RGBA", (N, N), (0, 0, 0, 255)), (0, 0), shadow)
body = Image.open(art).convert("RGB").resize((side, side), Image.LANCZOS)
layer = Image.new("RGBA", (N, N), (0, 0, 0, 0))
layer.paste(body, (inset, inset))
layer.putalpha(shape)
canvas = Image.alpha_composite(canvas, layer)
big = canvas.resize((1024, 1024), Image.LANCZOS)

for pt in (16, 32, 128, 256, 512):
    for scale in (1, 2):
        px = pt * scale
        name = f"icon_{pt}x{pt}{'@2x' if scale == 2 else ''}.png"
        img = big if px == 1024 else big.resize((px, px), Image.LANCZOS)
        img.save(outdir / name, optimize=True)
