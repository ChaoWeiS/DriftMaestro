"""Preview and sanity-check track files.

Usage: python tools/track_preview.py tracks/*.json  [--out previews/]

For each track: draws a PNG (asphalt, grass, start line, direction arrows) and
reports length, tightest corner radius and the narrowest gap between two
different parts of the track (should be > width unless it is a crossover).

The spline maths matches scripts/track.gd: a closed Catmull-Rom curve through
the control points, sampled about every 2 m.
"""
import sys, json, math, os
from PIL import Image, ImageDraw

STEP = 2.0


def catmull(p0, p1, p2, p3, t):
    t2, t3 = t * t, t * t * t
    return tuple(0.5 * ((2 * p1[i]) + (-p0[i] + p2[i]) * t + (2 * p0[i] - 5 * p1[i] + 4 * p2[i] - p3[i]) * t2
                        + (-p0[i] + 3 * p1[i] - 3 * p2[i] + p3[i]) * t3) for i in range(2))


def sample(points):
    n = len(points)
    out = []
    for i in range(n):
        p0, p1, p2, p3 = points[i - 1], points[i], points[(i + 1) % n], points[(i + 2) % n]
        seg = math.dist(p1, p2)
        steps = max(2, math.ceil(seg / STEP))
        for k in range(steps):
            out.append(catmull(p0, p1, p2, p3, k / steps))
    return out


def analyse(track):
    pts = sample(track['points'])
    n = len(pts)
    length = sum(math.dist(pts[i], pts[(i + 1) % n]) for i in range(n))
    # tightest radius from three consecutive samples, spread a little
    rmin = 1e9
    for i in range(n):
        a, b, c = pts[i - 3], pts[i], pts[(i + 3) % n]
        ab, bc, ca = math.dist(a, b), math.dist(b, c), math.dist(c, a)
        area2 = abs((b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]))
        if area2 > 1e-6:
            rmin = min(rmin, ab * bc * ca / (2 * area2))
    # narrowest gap between parts of the track that are far apart along it
    gap = 1e9
    w = track['width']
    skip = int(3 * w / STEP) + 4
    for i in range(0, n, 2):
        for j in range(i + skip, n, 2):
            if (n - j + i) < skip:
                continue
            gap = min(gap, math.dist(pts[i], pts[j]))
    return pts, length, rmin, gap


def draw(track, pts, path, scale=3):
    w = track['width']
    xs, ys = [p[0] for p in pts], [p[1] for p in pts]
    m = w + 10
    x0, y0 = min(xs) - m, min(ys) - m
    W, H = int((max(xs) - x0 + m) * scale), int((max(ys) - y0 + m) * scale)
    img = Image.new('RGB', (W, H), (51, 105, 58))
    d = ImageDraw.Draw(img)
    P = lambda p: ((p[0] - x0) * scale, (p[1] - y0) * scale)
    for i in range(len(pts)):
        d.line([P(pts[i]), P(pts[(i + 1) % len(pts)])], fill=(107, 110, 115), width=int(w * scale))
        r = w * scale / 2
        cx, cy = P(pts[i]); d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(107, 110, 115))
    for i in range(0, len(pts), 12):
        a, b = P(pts[i]), P(pts[(i + 1) % len(pts)])
        d.line([a, b], fill=(255, 255, 255), width=2)
    # start line
    a, b = pts[0], pts[1]
    dx, dy = b[0] - a[0], b[1] - a[1]; L = math.hypot(dx, dy); nx, ny = -dy / L, dx / L
    d.line([P((a[0] + nx * w / 2, a[1] + ny * w / 2)), P((a[0] - nx * w / 2, a[1] - ny * w / 2))], fill=(255, 255, 255), width=5)
    for i, p in enumerate(track['points']):
        cx, cy = P(p); d.ellipse([cx - 5, cy - 5, cx + 5, cy + 5], fill=(255, 200, 0)); d.text((cx + 6, cy - 6), str(i), fill=(255, 255, 255))
    d.text((10, 10), track['name'], fill=(255, 255, 255))
    img.save(path)


if __name__ == '__main__':
    files = [a for a in sys.argv[1:] if a.endswith('.json')]
    out = sys.argv[sys.argv.index('--out') + 1] if '--out' in sys.argv else 'previews'
    os.makedirs(out, exist_ok=True)
    for f in files:
        t = json.load(open(f))
        pts, length, rmin, gap = analyse(t)
        draw(t, pts, os.path.join(out, os.path.basename(f).replace('.json', '.png')))
        flag = '' if gap > t['width'] + 4 or t.get('crossover') else '   <-- parts of the track overlap'
        print(f"{t['name']:<22} length {length:6.0f} m   tightest radius {rmin:5.1f} m   closest other part {gap:5.1f} m{flag}")
