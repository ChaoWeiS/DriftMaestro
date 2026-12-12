"""Trace a glass pane exactly off a photo: the dark region around a seed point, stopped by the
photo's own orange edge line, holes filled (the interior seen through it), then read off as
one top and one bottom edge point per pixel column. Columns hidden by a part (the mirror)
get their bottom bridged from the columns either side."""
import cv2, numpy as np, sys, json
a = sys.argv
f = a[1]; x0, y0, x1, y1 = map(int, a[2].split(',')); thr = int(a[3]); sx, sy = map(int, a[4].split(','))
out = a[5]; skip = [tuple(map(int, s.split('-'))) for s in a[6:]]
im = cv2.imread(f); g = cv2.GaussianBlur(cv2.cvtColor(im, cv2.COLOR_BGR2GRAY), (3, 3), 0)
hsv = cv2.cvtColor(im, cv2.COLOR_BGR2HSV)
orange = ((hsv[..., 0] > 5) & (hsv[..., 0] < 25) & (hsv[..., 1] > 90) & (hsv[..., 2] > 90)).astype(np.uint8)
orange = cv2.dilate(orange, np.ones((3, 3), np.uint8))
m = np.zeros(g.shape, np.uint8)
m[y0:y1 + 1, x0:x1 + 1] = ((g[y0:y1 + 1, x0:x1 + 1] < thr) & (orange[y0:y1 + 1, x0:x1 + 1] == 0))
n, lab = cv2.connectedComponents(m, connectivity=4)
m = (lab == lab[sy, sx]).astype(np.uint8)
assert lab[sy, sx] > 0, 'seed not dark'
# fill holes: what can't be reached from outside
inv = (1 - m).astype(np.uint8); n, lab = cv2.connectedComponents(inv, connectivity=4)
border = set(np.unique(np.r_[lab[0], lab[-1], lab[:, 0], lab[:, -1]]))
m = np.isin(lab, list(border), invert=True).astype(np.uint8) | m
xs, top, bot = [], [], []
for x in range(x0, x1 + 1):
    c = np.nonzero(m[:, x])[0]
    if len(c): xs.append(x); top.append(c.min()); bot.append(c.max() + 1)
xs, top, bot = map(lambda v: np.array(v, float), (xs, top, bot))
for lo, hi in skip:
    h = (xs >= lo) & (xs <= hi)
    bot[h] = np.interp(xs[h], xs[~h], bot[~h])
poly = [(int(x), int(round(t))) for x, t in zip(xs, top)] + [(int(x) + 1, int(round(b))) for x, b in zip(xs[::-1], bot[::-1])]
vis = im.copy(); cv2.polylines(vis, [np.array(poly, np.int32)], True, (0, 255, 255), 1, cv2.LINE_AA)
crop = vis[max(0, y0 - 15):y1 + 15, max(0, x0 - 15):x1 + 15]
sc = min(1.6, 1200 / crop.shape[1])
cv2.imwrite(out, cv2.resize(crop, None, fx=sc, fy=sc, interpolation=cv2.INTER_CUBIC))
json.dump(poly, open(out + '.json', 'w')); print(out, len(poly), 'cols', len(xs))
