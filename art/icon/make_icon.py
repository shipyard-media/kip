"""Kip's app icon from Todd's close-up art (Dec 18): drop the rounded frame drawn into the art
and make full-bleed square art, which iOS masks itself and make_mac.py frames for the Mac.

The art's frame has an inner edge at about (64, 63)-(1344, 1341) with a radius of about 270.
Everything outside a slightly smaller rounded square (to leave out the frame's glassy rim) is
filled from the nearest pixel inside it; those corners are under the system's own mask anyway.

    python3 make_icon.py source.jpg AppIcon.png
"""
import sys
import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage

src, out = sys.argv[1], sys.argv[2]
im = np.asarray(Image.open(src).convert("RGB"))
H, W, _ = im.shape
L, T, R, B, RAD, INSET = 64, 63, 1344, 1341, 270, 12

m = Image.new("L", (W, H), 0)
ImageDraw.Draw(m).rounded_rectangle((L + INSET, T + INSET, R - INSET, B - INSET), radius=RAD - INSET, fill=255)
inside = np.asarray(m) > 128
_, (iy, ix) = ndimage.distance_transform_edt(~inside, return_indices=True)
filled = im[iy, ix].astype(np.float64)
blur = ndimage.gaussian_filter(filled, sigma=(3, 3, 0))
w = ndimage.gaussian_filter(inside.astype(np.float64), 3)[..., None]
comp = (filled * w + blur * (1 - w)).astype(np.uint8)

side = min(R - L, B - T)
Image.fromarray(comp).crop((L, T, L + side, T + side)).resize((1024, 1024), Image.LANCZOS).save(out)
