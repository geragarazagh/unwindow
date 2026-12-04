# AppKit's own minimise light (appkit-minimize-*.f32, read by capture.m) taken to any size: its unpremultiplied colour
# field resampled with a cubic B-spline (smooth, no ringing seen at 1024 px), times the exact circle of radius 14.00 px
# (the alpha sums to pi * 14.00^2) drawn at the target resolution; outside it the light appearance's soft shadow,
# resampled the same way. Fitting a model of shapes instead (light_model.py) left 17-21 levels at the 99th percentile
# and its rings and streaks showed at 1024 px; this keeps AppKit's pixels. Opus 5.5, 2026-12-04.
import numpy as np, os
from scipy.ndimage import map_coordinates, distance_transform_edt, spline_filter
HERE = os.path.dirname(os.path.abspath(__file__)); R = 14.0
def load(kind):
    d = np.fromfile(os.path.join(HERE, f'appkit-minimize-{kind}.f32'), '<f4').reshape(44, 44, 4).astype(float)
    a = d[..., 3]; yy, xx = np.mgrid[0:44, 0:44] + 0.5 - 22; r = np.hypot(xx, yy)
    inner = (r < R - 0.75)                         # pixels wholly inside: clean colour and alpha
    col = np.where(a[..., None] > 1e-4, d[..., :3] / np.maximum(a, 1e-4)[..., None], 0)
    edge_ok = (r < R) & (a > 0.9)                    # edge pixels mixed with the light's shadow outside are dark: left out
    good = inner | edge_ok
    idx = distance_transform_edt(~good, return_distances=False, return_indices=True)
    col = col[idx[0], idx[1]]                        # carry the colour outward past the edge
    ain = np.where(inner, a, np.nan); i2 = distance_transform_edt(~inner, return_distances=False, return_indices=True)
    ain = a[i2[0], i2[1]]                           # interior alpha (translucent in the light appearance)
    outside = r > R + 0.75; i3 = distance_transform_edt(~outside, return_distances=False, return_indices=True)
    sh = a[i3[0], i3[1]] * 1.0                      # the shadow outside, carried inward
    return [spline_filter(col[..., c], order=3, mode='nearest') for c in range(3)] + \
           [spline_filter(ain, order=3, mode='nearest'), spline_filter(sh, order=3, mode='nearest')]
# The rim is 2-3 px wide on a curve: resampled on the square grid it shows a staircase at 25x. Its strength changes
# slowly with the angle, so the samples are averaged over small rotations about the centre (Gaussian, sigma 6 deg: 3 deg still left blotches on the light appearance's 1 px side rim).
ROT = np.radians(np.linspace(-15, 15, 21)); ROTW = np.exp(-0.5 * (np.degrees(ROT) / 6) ** 2); ROTW /= ROTW.sum()
def sample(coefs, X, Y):
    """X, Y in AppKit px from the centre (y down). Returns (rgb unpremultiplied, alpha inside, shadow alpha)."""
    c = [0] * len(coefs)
    for t, w in zip(ROT, ROTW):
        xr, yr = X * np.cos(t) - Y * np.sin(t), X * np.sin(t) + Y * np.cos(t)
        for i, k in enumerate(coefs): c[i] = c[i] + w * map_coordinates(k, [yr + 22 - 0.5, xr + 22 - 0.5], order=3, mode='nearest', prefilter=False)
    return np.stack(c[:3], -1), np.clip(c[3], 0, 1), np.clip(c[4], 0, 1)
