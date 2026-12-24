"""Kip's first boat with no tile behind it (transparent background). Kept for the record: since
kip#212 the still, the rock, the nod and the turn are pictures from the boat built in Blender
(Kip/Resources/Tugboat), and the clips come from pairing/ through encode_alpha.swift.

Uses the same cut-out boat as make_tiles.py, but keeps the alpha instead of putting the boat
on the pale sky tile, and writes:

- frames-working/fNNNN.png: kip-working's loop (smoke clip, 0.667-4.25 s)
- frames-still/f0000.png: the still (kip.jpg)

at 288 px square, so the 40 pt boat in the chat stays crisp at 3x. ffmpeg can't write HEVC
with alpha, so encode each folder with AVFoundation:

    python3 make_alpha_clips.py OUTDIR
    swiftc -O encode_alpha.swift -o /tmp/encode_alpha
    /tmp/encode_alpha OUTDIR/frames-working ../../Kip/Resources/Tugboat/kip-working-alpha.mov
    /tmp/encode_alpha OUTDIR/frames-still   ../../Kip/Resources/Tugboat/kip-still-alpha.mov

The clips are video, not PNGs, so no PNG joins the repo for the transparent boat.
"""
import sys, pathlib
import numpy as np
from PIL import Image
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import make_tiles as mt

SIZE = 288

if __name__ == "__main__":
    here = pathlib.Path(__file__).resolve().parent
    out = pathlib.Path(sys.argv[1])
    work = out / "frames-working"; still = out / "frames-still"
    work.mkdir(parents=True, exist_ok=True); still.mkdir(parents=True, exist_ok=True)
    fr = mt.frames(str(here / "smoke-source.mp4"), 0.667, 4.25, 24)
    rgbas, boxes = [], []
    for f in fr:
        rgba, a = mt.keyed(f)
        rgbas.append(mt.fade_smoke(rgba, (330, 600), 140)); boxes.append(mt.boat_box(a))
    for i, c in enumerate(mt.normalize(rgbas, boxes, SIZE, width_frac=mt.WIDTH, bottom_pad=mt.GAP)):
        c.save(work / f"f{i:04d}.png")
    rgb = np.asarray(Image.open(here / "kip.jpg").convert("RGB"))
    rgba, a = mt.keyed(rgb)
    mt.normalize([rgba], [mt.boat_box(a)], SIZE, width_frac=mt.WIDTH, bottom_pad=mt.GAP)[0].save(still / "f0000.png")
    print(len(rgbas), "working frames and the still, at", SIZE)
