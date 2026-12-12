"""Exact edge trace: per pixel column, the edge's row is picked by dynamic programming along the
photo's own brightness edge (strongest gradient of the asked sign, moving at most `step` px
between neighbouring columns), so it follows the edge as it really runs: arcs stay arcs."""
import cv2, numpy as np
def seam(g, x0, x1, ylo, yhi, sign, step=1, skip=()):
    """g: grey float image; ylo/yhi: per-column band (arrays or ints); sign +1: dark above bright
    (a bottom edge of glass), -1: bright above dark (a top edge). Returns rows (float) x0..x1."""
    gy = cv2.Sobel(g, cv2.CV_32F, 0, 1, ksize=3) * sign
    W = x1 - x0 + 1
    ylo = np.broadcast_to(ylo, W).astype(int); yhi = np.broadcast_to(yhi, W).astype(int)
    H = g.shape[0]; INF = 1e9
    cost = np.full((W, H), INF); back = np.zeros((W, H), int)
    for i in range(W):
        x = x0 + i
        c = np.full(H, INF); c[ylo[i]:yhi[i] + 1] = -gy[ylo[i]:yhi[i] + 1, x]
        if any(lo <= x <= hi for lo, hi in skip): c[ylo[i]:yhi[i] + 1] = 0      # hidden: no evidence
        if i == 0: cost[0] = c; continue
        prev = cost[i - 1]
        best = np.full(H, INF); arg = np.zeros(H, int)
        for d in range(-step, step + 1):
            sh = np.roll(prev, d) + 0.5 * abs(d)
            if d > 0: sh[:d] = INF
            if d < 0: sh[d:] = INF
            better = sh < best; best[better] = sh[better]; arg[better] = (np.arange(H) - d)[better]
        cost[i] = c + best; back[i] = arg
    y = np.zeros(W, int); y[-1] = np.argmin(cost[-1])
    for i in range(W - 1, 0, -1): y[i - 1] = back[i, y[i]]
    return y.astype(float)
