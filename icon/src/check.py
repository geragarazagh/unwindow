# Checks the drawn light against AppKit's own pixels: the picture drawn at 16x (disc 448 px), box-averaged back to 2x,
# compared with appkit-minimize-*.f32 (premultiplied extended sRGB, 8-bit levels); the minus drawn the same way compared
# with AppKit's composited hover picture (live-blocks tl/minimize-minus.png, Dark, clipped sRGB). Opus 5.5, 2026-12-04.
# Usage: check.py [path to the live blocks' tl/minimize-minus.png] (without it the minus is not compared)
import numpy as np, sys, render as Rn
from PIL import Image
K = 16; D = 28 * K; W = 44 * K; o = 512 - W // 2
for kind in ('dark', 'light'):
    ref = np.fromfile(f'appkit-minimize-{kind}.f32', '<f4').reshape(44, 44, 4)
    for glyph in (False, True):
        big = Rn.light(kind, D, 512, 512, glyph)[o:o + W, o:o + W]
        small = big.reshape(44, K, 44, K, 4).mean(axis=(1, 3))
        if not glyph:
            d = np.abs(small - ref) * 255; yy, xx = np.mgrid[0:44, 0:44] + 0.5 - 22; inside = np.hypot(xx, yy) < 11  # away from the rim
            print(f'{kind} light vs AppKit: mean {d.mean():.2f}, inside r < 11 px mean {d[inside].mean():.2f}, '
                  f'99th pct {np.percentile(d, 99):.1f}, max {d.max():.1f} levels')
        elif kind == 'dark' and len(sys.argv) > 1:
            png = np.asarray(Image.open(sys.argv[1]).convert('RGBA')) / 255
            a = np.clip(small[..., 3:4], 1e-6, 1); un = np.clip(small[..., :3] / a, 0, 1)
            d = np.abs(un - png[..., :3])[18:26, 12:32] * 255
            print(f'minus (dark) vs AppKit hover picture, rows 18-25 x cols 12-31: mean {d.mean():.2f}, max {d.max():.1f} levels')
            dif = np.abs(un - np.clip(ref[..., :3] / np.clip(ref[..., 3:4], 1e-6, 1), 0, 1)).sum(2) * 255
            dif[:15] = 0; dif[30:] = 0; ys, xs = np.nonzero(dif > 100); print(f'  minus bbox drawn x {xs.min()}-{xs.max()} y {ys.min()}-{ys.max()} (AppKit x 14-29, y 20-23)')
