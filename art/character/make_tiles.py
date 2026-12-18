"""Kip's character tiles from Todd's art (Dec 18): the toy boat cut out of its white background
and set on the pale sky of Kip's tile, so it reads the same in light and dark mode.

- KipMark.png: the still (kip.jpg), for the small tile beside Kip's replies and wherever the
  boat shows without moving.
- kip-idle.mp4: the welcome screen's loop, 1.62-7.88 s of the rocking clip (the frames there
  match closely enough to loop without a jump).
- kip-working.mp4: the small tile's loop while Kip works, 0.67-4.25 s of the smoke clip.

Every frame puts the boat in the same place: bottom-centred, 68% of the tile wide, leaving the
top for the flag and smoke. The tile's colours match KipMark.tileTop and tileBottom in Swift.

    python3 make_tiles.py kip.jpg rocking-source.mp4 smoke-source.mp4 OUTDIR
"""
import sys, subprocess, pathlib
import numpy as np
from PIL import Image
from scipy import ndimage


def mask_for(rgb, tol=244, sat=14):
    a = rgb.astype(np.int16)
    mn = a.min(axis=2); mx = a.max(axis=2)
    whiteish = (mn >= tol) & ((mx - mn) <= sat)
    lab, _ = ndimage.label(whiteish)
    border = np.unique(np.concatenate([lab[0], lab[-1], lab[:, 0], lab[:, -1]]))
    bg = np.isin(lab, border[border > 0])
    fg = ~bg
    fg = ndimage.binary_fill_holes(fg)
    fg = ndimage.binary_opening(fg, iterations=2)
    # keep the biggest piece (the boat) plus anything sizable (smoke puffs)
    lab2, n = ndimage.label(fg)
    if n > 1:
        sizes = ndimage.sum(fg, lab2, range(1, n + 1))
        keep = [i + 1 for i, s in enumerate(sizes) if s > 0.002 * fg.size]
        fg = np.isin(lab2, keep)
    alpha = ndimage.gaussian_filter(fg.astype(np.float32), 1.2)
    # pull the soft edge slightly inward so no white rim shows
    alpha = np.clip((alpha - 0.35) / 0.65, 0, 1)
    return alpha


def frames(path, start, end, fps):
    w, h = map(int, subprocess.run(['ffprobe','-v','error','-select_streams','v:0','-show_entries','stream=width,height','-of','csv=p=0',path],capture_output=True,text=True).stdout.strip().split(','))
    raw = subprocess.run(['ffmpeg','-v','error','-ss',str(start),'-to',str(end),'-i',path,'-vf',f'fps={fps}','-f','rawvideo','-pix_fmt','rgb24','-'],capture_output=True).stdout
    return np.frombuffer(raw, np.uint8).reshape(-1, h, w, 3)

def boat_box(alpha):
    fg = alpha > 0.5
    lab, n = ndimage.label(fg)
    sizes = ndimage.sum(fg, lab, range(1, n+1))
    big = int(np.argmax(sizes)) + 1
    ys, xs = np.where(lab == big)
    return xs.min(), ys.min(), xs.max(), ys.max()

def normalize(rgba_list, boxes, size, width_frac=0.80, bottom_pad=0.06):
    """Place each frame so the union of the boat boxes sits bottom-centred, boat width = width_frac."""
    x0 = min(b[0] for b in boxes); y0 = min(b[1] for b in boxes)
    x1 = max(b[2] for b in boxes); y1 = max(b[3] for b in boxes)
    bw = x1 - x0
    scale = size * width_frac / bw
    out = []
    for im in rgba_list:
        H, W = im.shape[:2]
        pil = Image.fromarray(im, 'RGBA').resize((max(1,int(W*scale)), max(1,int(H*scale))), Image.LANCZOS)
        canvas = Image.new('RGBA', (size, size), (0,0,0,0))
        cx = (x0 + x1) / 2 * scale; by = y1 * scale
        canvas.paste(pil, (int(round(size/2 - cx)), int(round(size*(1-bottom_pad) - by))), pil)
        out.append(canvas)
    return out

TOP = np.array([0xCF, 0xE4, 0xFA], float); BOTTOM = np.array([0xEE, 0xF5, 0xFD], float)

def tile_bg(size):
    t = np.linspace(0, 1, size)[:, None, None]
    g = TOP * (1 - t) + BOTTOM * t
    return np.broadcast_to(g, (size, size, 3)).astype(np.uint8)

def on_tile(canvas):
    size = canvas.size[0]
    bg = Image.fromarray(np.ascontiguousarray(tile_bg(size)), 'RGB').convert('RGBA')
    bg.alpha_composite(canvas)
    return bg.convert('RGB')

def keyed(rgb):
    a = mask_for(rgb)
    return np.dstack([rgb, (a * 255).astype(np.uint8)]), a

WIDTH = 0.68      # of the tile, for the boat's hull
GAP = 0.12        # under the hull

def fade_smoke(rgba, band, height):
    """The smoke clip's puffs rise off the top of the video, so they'd be cut flat on the tile.
    Fade them out as they rise: over the top `height` rows, in the columns `band` (x0, x1) where
    the smoke is, with soft sides. The flag, left of the funnel, is left alone."""
    h, w = rgba.shape[:2]
    y = np.arange(h)[:, None] / height
    vertical = np.clip(y, 0, 1) ** 1.5
    x = np.arange(w)[None, :]
    soft = 40.0
    inside = np.clip((x - band[0]) / soft, 0, 1) * np.clip((band[1] - x) / soft, 0, 1)
    keep = 1 - inside * (1 - vertical)
    out = rgba.copy()
    out[..., 3] = (out[..., 3] * keep).astype(np.uint8)
    return out

def build_clip(path, start, end, fps, size, out, smoke=None):
    fr = frames(path, start, end, fps)
    rgbas, boxes = [], []
    for f in fr:
        rgba, a = keyed(f)
        if smoke:
            rgba = fade_smoke(rgba, *smoke)
        rgbas.append(rgba); boxes.append(boat_box(a))
    canv = normalize(rgbas, boxes, size, width_frac=WIDTH, bottom_pad=GAP)
    tiles = [on_tile(c) for c in canv]
    p = subprocess.Popen(['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s',f'{size}x{size}','-r',str(fps),'-i','-',
                          '-c:v','libx264','-preset','slow','-crf','22','-pix_fmt','yuv420p','-movflags','+faststart','-tag:v','avc1','-an',out], stdin=subprocess.PIPE)
    for t in tiles: p.stdin.write(np.asarray(t).tobytes())
    p.stdin.close(); p.wait()
    return tiles


if __name__ == "__main__":
    still, rock, smoke, outdir = sys.argv[1], sys.argv[2], sys.argv[3], pathlib.Path(sys.argv[4])
    outdir.mkdir(parents=True, exist_ok=True)
    build_clip(rock, 1.625, 7.875, 24, 360, str(outdir / "kip-idle.mp4"))
    build_clip(smoke, 0.667, 4.25, 24, 144, str(outdir / "kip-working.mp4"), smoke=((330, 600), 140))
    rgb = np.asarray(Image.open(still).convert("RGB"))
    rgba, a = keyed(rgb)
    canvas = normalize([rgba], [boat_box(a)], 360, width_frac=WIDTH, bottom_pad=GAP)[0]
    on_tile(canvas).save(outdir / "KipMark.png", optimize=True)
