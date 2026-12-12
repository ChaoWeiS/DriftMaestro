"""Lay the orthographic side render over the side photo, matched on the axles and the ground.
    python3 -I overlay.py render.png photo.png out.png  x_rear_axle x_front_axle y_ground f_rear f_front [sx]
Render: 960 px across 5.2 m, centred on f = 0, z = 0.7 at row 200 (render.py's side shot)."""
import sys
from PIL import Image
import numpy as np

r = Image.open(sys.argv[1]).convert('RGBA')
ph = Image.open(sys.argv[2]).convert('RGB')
xr, xf, yg = float(sys.argv[4]), float(sys.argv[5]), float(sys.argv[6])
fr, ff = float(sys.argv[7]), float(sys.argv[8])
ppm_r = r.width / 5.2
kx = (xf - xr) / (ff - fr)            # photo px per metre along the car
ky = kx / (float(sys.argv[9]) if len(sys.argv) > 9 else 1.0)
# render px -> metres: f = (px - w/2)/ppm (the side camera looks from -x: forward is image right?)
W, H = ph.size
out = np.asarray(ph).astype(float)
samp_shape = None
ra = np.asarray(r).astype(float)
ys, xs = np.mgrid[0:H, 0:W]
f = fr + (xs - xr) / kx
z = (yg - ys) / ky
# the side camera at -x looks toward +x with z up: image right is -y = forward
px = (r.width / 2 + f * ppm_r).astype(int)
py = (200 - (z - 0.7) * ppm_r).astype(int)
ok = (px >= 0) & (px < r.width) & (py >= 0) & (py < r.height)
samp = np.zeros((H, W, 4))
samp[ok] = ra[py[ok], px[ok]]
car = ok & (samp[..., 3] > 128)
edge = car & ~(np.roll(car, 1, 0) & np.roll(car, -1, 0) & np.roll(car, 1, 1) & np.roll(car, -1, 1))
blend = out.copy()
blend[car] = out[car] * 0.5 + samp[car][:, :3] * 0.5
for dy in (0, 1):
    blend[np.roll(edge, dy, 0)] = (255, 0, 0)
Image.fromarray(blend.clip(0, 255).astype(np.uint8)).save(sys.argv[3])
