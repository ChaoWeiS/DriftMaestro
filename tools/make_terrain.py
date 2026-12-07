"""Add elevation to a point-to-point (mountain) track: height along the road and a terrain grid.

    python3 tools/make_terrain.py tracks/06_akina_downhill.json --climb 330 --uphill-file tracks/07_akina_uphill.json

The road's control points must run from the bottom of the hill to the top.
Height grows along the road, steeper where the road twists (hairpins are
where mountain roads climb fastest), adding up to --climb metres. Then:
  "z":       height at each control point (metres),
  "terrain": a coarse grid of ground height around the road (for shading and
             contour lines): a tilted plane fitted to the road plus the road's
             own heights spread out to the sides.
With --uphill-file it also writes the same road run uphill; the main file is
then turned round to run downhill (summit first).
"""
import argparse, json
import numpy as np


def heights(P, climb):
    seg = np.hypot(*np.diff(P, axis=0).T)
    s = np.r_[0, np.cumsum(seg)]
    # turning per metre, averaged over ~300 m: twisty stretches climb faster
    d = np.diff(P, axis=0)
    ang = np.unwrap(np.arctan2(d[:, 1], d[:, 0]))
    turn = np.abs(np.diff(ang))
    turn = np.r_[turn, turn[-1:], turn[-1:]]
    step = np.median(seg)
    k = max(3, int(300 / step))
    density = np.convolve(turn, np.ones(k) / k, 'same') / step
    grade = 0.6 + density / (density.mean() + 1e-9)
    grade[0] = 0
    z = np.r_[0, np.cumsum(grade[1:] * seg)]
    return z / z[-1] * climb, s


def terrain(P, z, cell=25.0, margin=140.0):
    x0, y0 = P.min(axis=0) - margin
    x1, y1 = P.max(axis=0) + margin
    w, h = int(np.ceil((x1 - x0) / cell)) + 1, int(np.ceil((y1 - y0) / cell)) + 1
    A = np.c_[P, np.ones(len(P))]
    plane, *_ = np.linalg.lstsq(A, z, rcond=None)
    res = z - A @ plane
    gx, gy = np.meshgrid(x0 + np.arange(w) * cell, y0 + np.arange(h) * cell)
    G = np.c_[gx.ravel(), gy.ravel()]
    # residual spread from the nearest road points (inverse distance, 300 m reach)
    sub = slice(None, None, max(1, len(P) // 700))
    Q, R = P[sub], res[sub]
    out = np.zeros(len(G))
    for i0 in range(0, len(G), 2000):
        g = G[i0:i0 + 2000]
        d2 = ((g[:, None, :] - Q[None]) ** 2).sum(-1) + 400.0
        reach = np.clip(1 - np.sqrt(d2) / 400.0, 0, 1) ** 2      # fades out smoothly by 400 m
        wgt = 1 / d2 ** 1.5 * reach
        near = reach.max(1)                                        # how close the nearest road is (0..1)
        out[i0:i0 + 2000] = (wgt * R).sum(1) / (wgt.sum(1) + 1e-12) * near
    Z = (G @ plane[:2] + plane[2] + out).reshape(h, w)
    return {'x0': round(float(x0), 1), 'y0': round(float(y0), 1), 'cell': cell, 'w': w, 'h': h,
            'z': [int(round(v)) for v in Z.ravel()]}


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('track')
    ap.add_argument('--climb', type=float, default=300)
    ap.add_argument('--uphill-file')
    a = ap.parse_args()
    t = json.load(open(a.track))
    P = np.array(t['points'], float)
    z, s = heights(P, a.climb)
    t['open'] = True
    t['terrain'] = terrain(P, z)
    pts = [[round(x, 1), round(y, 1)] for x, y in P]
    zs = [round(float(v), 1) for v in z]
    if a.uphill_file:
        up = dict(t, name=t['name'] + ' Uphill', points=pts, z=zs)
        json.dump(up, open(a.uphill_file, 'w'), separators=(',', ':'))
        t.update(name=t['name'] + ' Downhill', points=pts[::-1], z=zs[::-1])
    else:
        t.update(points=pts, z=zs)
    json.dump(t, open(a.track, 'w'), separators=(',', ':'))
    print(a.track, len(pts), 'points, climb', a.climb, 'm, terrain', t['terrain']['w'], 'x', t['terrain']['h'],
          'max grade %.1f%%' % (100 * np.max(np.diff(z) / np.maximum(np.diff(s), 1e-6))))
