# Draws Unwindow's icon pictures (light.png, dark.png; 1024 px, the plate = the whole canvas, as every icon.swift of
# the family) from AppKit's own minimise light taken to size (upsample.py) and AppKit's own minus.
# The minus: the hover glyph, measured on AppKit's composited picture (live-blocks traffic-lights/tl/minimize-minus.png)
# and checked on his zoomed hover screenshot (2026-12-04 07-05-29): a capsule 15.8 x 3.8 px at 2x on the 28 px disc,
# centred, i.e. 0.559 and 0.134 of the disc's diameter; drawn as AppKit does it: plus-darker of
# (0.65, 0.228, 0, 0.7) over the light (out = max(0, dst + src*a - a)).
# Colour: the model is in extended sRGB (the yellow lies outside sRGB: blue -0.26); written as Display P3 PNGs, so the
# icon is the same yellow the button shows on his P3 screen. Opus 5.5, 2026-12-04.
# Usage: render.py OUTDIR TAKE   (TAKE 1: light with minus; 2: light at rest; 3: light with minus filling the plate)
import numpy as np, json, sys, os
from PIL import Image
import upsample as U
N = 1024
GLYPH = (0.65, 0.228, 0.0, 0.7); MW, MH = 15.8, 3.8      # AppKit px at 2x (disc 28.28 px)
def light(kind, D, cx, cy, glyph, ss=1):
    R = U.R; coefs = U.load(kind); s = D / (2 * R)  # canvas px per AppKit px
    out = np.zeros((N, N, 4))
    xs = (np.arange(N) + 0.5 - cx) / s
    for r0 in range(0, N, 64):
        ys = (np.arange(r0, r0 + 64) + 0.5 - cy) / s
        X, Y = np.meshgrid(xs, ys)
        r = np.hypot(X, Y)
        # analytic edge coverage at canvas resolution (1 canvas px ramp), instead of the model's hard indicator
        cov = np.clip((R - r) * s + 0.5, 0, 1)
        rgb, ain, sh = U.sample(coefs, X, Y)
        a_ = ain * cov; val = np.concatenate([rgb * a_[..., None], (a_ + sh * (1 - cov))[..., None]], -1)
        if glyph:
            # capsule mask with a 1 canvas px anti-aliased edge
            hx = MW / 2 - MH / 2; dx = np.maximum(np.abs(X) - hx, 0); dd = np.hypot(dx, Y) - MH / 2
            mk = np.clip(0.5 - dd * s, 0, 1)
            a = GLYPH[3] * mk
            for ch in range(3):
                val[..., ch] = np.maximum(0, val[..., ch] + GLYPH[ch] * a * val[..., 3] - a * val[..., 3])
        out[r0:r0 + 64] = val
    return out
def to_p3(prem):
    a = np.clip(prem[..., 3:4], 0, 1); rgb = np.where(a > 1e-6, prem[..., :3] / np.maximum(a, 1e-6), 0)
    lin = np.sign(rgb) * np.where(np.abs(rgb) <= 0.04045, np.abs(rgb) / 12.92, ((np.abs(rgb) + 0.055) / 1.055) ** 2.4)
    M_srgb = np.array([[0.4124564, 0.3575761, 0.1804375], [0.2126729, 0.7151522, 0.0721750], [0.0193339, 0.1191920, 0.9503041]])
    M_p3 = np.array([[0.4865709, 0.2656677, 0.1982173], [0.2289746, 0.6917385, 0.0792869], [0.0000000, 0.0451134, 1.0439444]])
    p3 = lin @ (np.linalg.inv(M_p3) @ M_srgb).T
    p3 = np.clip(p3, 0, 1)
    g = np.where(p3 <= 0.0031308, p3 * 12.92, 1.055 * p3 ** (1 / 2.4) - 0.055)
    return np.concatenate([g, a], -1)
def save(rgba, path):
    icc = open('/System/Library/ColorSync/Profiles/Display P3.icc', 'rb').read()
    Image.fromarray(np.round(rgba * 255).astype(np.uint8), 'RGBA').save(path, icc_profile=icc, optimize=True)
TAKES = {  # disc diameter on the canvas, glyph
    '1': (576 / 824 * 1024, True),   # the family's mark height (576 of the 824 plate), as the night's draft
    '2': (576 / 824 * 1024, False),  # the light at rest, no hover
    '3': (0.94 * 1024, True),        # risky: the button is the icon, the plate left only in the corners
}
if __name__ == '__main__':
    out, take = sys.argv[1], sys.argv[2]; D, g = TAKES[take]
    os.makedirs(out, exist_ok=True)
    for kind, appearance in (('light', 'light'), ('dark', 'dark')):
        save(to_p3(light(kind, D, N / 2, N / 2, g)), os.path.join(out, f'{appearance}.png'))
