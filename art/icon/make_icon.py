"""Kip's app icon from Todd's art: drop the drawn rounded frame, keep the boat, smoke and sky.

1. Fit a smooth sky (low-order polynomial in x and y, per channel) to the art's background,
   robustly, ignoring the boat, smoke and the frame's glassy rim.
2. Keep the original pixels only where they differ from that sky (the boat, smoke, glow and
   shadow), feathered, and only well inside the frame; paint the fitted sky everywhere else.
3. Crop a square around the boat and scale to 1024.
"""
import sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

src, out = sys.argv[1], sys.argv[2]
debug = len(sys.argv) > 3
im = np.asarray(Image.open(src).convert("RGB")).astype(np.float64)
H, W, _ = im.shape

# The frame's inner edge, measured on the art.
L, T, R, B, RAD = 160, 140, 1262, 1285, 175
FIT = (L + 30, T + 30, R - 30, B - 30)   # where the sky is sampled and fitted

def design(x, y):
    x = (np.clip(x, FIT[0], FIT[2]) - W / 2) / (W / 2)
    y = (np.clip(y, FIT[1], FIT[3]) - H / 2) / (H / 2)
    cols = []
    for i in range(3):          # x^0..x^2
        for j in range(7):      # y^0..y^6
            cols.append((x ** i) * (y ** j))
    return np.stack(cols, axis=-1)

def rounded(inset, blur):
    m = Image.new("L", (W, H), 0)
    ImageDraw.Draw(m).rounded_rectangle(
        (L + inset, T + inset, R - inset, B - inset), radius=max(RAD - inset, 1), fill=255)
    if blur:
        m = m.filter(ImageFilter.GaussianBlur(blur))
    return np.asarray(m).astype(np.float64) / 255.0

# Sample points well inside the frame.
gy, gx = np.mgrid[0:H:6, 0:W:6]
inside = rounded(30, 0)[gy, gx] > 0.5
px, py = gx[inside].astype(np.float64), gy[inside].astype(np.float64)
vals = im[gy, gx][inside]
A = design(px, py)
keep = np.ones(len(px), bool)
for _ in range(6):
    coef, *_ = np.linalg.lstsq(A[keep], vals[keep], rcond=None)
    resid = np.abs(A @ coef - vals).max(axis=1)
    keep = resid < 14

def sky_at(x, y, step=40.0, extend=True):
    """The fitted sky, carried on in a straight line past the fitted box (no kink at its edge)."""
    x = np.asarray(x, np.float64); y = np.asarray(y, np.float64)
    xc = np.clip(x, FIT[0], FIT[2]); yc = np.clip(y, FIT[1], FIT[3])
    base = design(xc, yc) @ coef
    if not extend:
        return base
    dx = np.where(x < FIT[0], -step, step)[..., None]
    dy = np.where(y < FIT[1], -step, step)[..., None]
    gx = (design(xc - dx[..., 0], yc) @ coef - base) / -dx
    gy = (design(xc, yc - dy[..., 0]) @ coef - base) / -dy
    return base + gx * (x - xc)[..., None] + gy * (y - yc)[..., None]

yy, xx = np.mgrid[0:H, 0:W]
sky = sky_at(xx, yy, extend=False)

# What isn't sky: the boat, smoke, its glow and the shadow.
d = np.abs(im - sky).max(axis=2)
content = np.clip((d - 30) / (64 - 30), 0, 1)
cm = Image.fromarray((content * 255).astype(np.uint8)).filter(ImageFilter.MaxFilter(11))
cm = cm.filter(ImageFilter.GaussianBlur(14))
content = np.asarray(cm).astype(np.float64) / 255.0
# Only well inside the frame, whose glassy rim lightens the sky near it, plus the smoke, which
# rises close to the frame's top edge.
smoke = Image.new("L", (W, H), 0)
ImageDraw.Draw(smoke).ellipse((420, 150, 790, 420), fill=255)
smoke = np.asarray(smoke.filter(ImageFilter.GaussianBlur(10))).astype(np.float64) / 255.0
content *= np.maximum(rounded(95, 28), smoke)
m = content[..., None]
comp = im * m + sky * (1 - m)
rng = np.random.default_rng(7)
comp += rng.normal(0, 0.7, comp.shape) * (1 - m)

# Square around the boat (content spans about x300-1130, y145-1160).
S, cx, cy = 1240, 715, 650
x0, y0 = cx - S // 2, cy - S // 2
xs = np.arange(x0, x0 + S); ys = np.arange(y0, y0 + S)
inb = (xs[None, :] >= 0) & (xs[None, :] < W) & (ys[:, None] >= 0) & (ys[:, None] < H)
sq = sky_at(xs[None, :].repeat(S, 0), ys[:, None].repeat(S, 1), extend=False)
sq += rng.normal(0, 0.7, sq.shape)
cxs = np.clip(xs, 0, W - 1); cys = np.clip(ys, 0, H - 1)
sq = np.where(inb[..., None], comp[cys][:, cxs], sq)

img = Image.fromarray(np.clip(sq + 0.5, 0, 255).astype(np.uint8), "RGB")
img.resize((1024, 1024), Image.LANCZOS).save(out)
if debug:
    Image.fromarray((content * 255).astype(np.uint8)).resize((470, 470)).save(sys.argv[3])
