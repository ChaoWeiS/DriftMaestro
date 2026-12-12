"""Honda NSX (NA1), rebuilt straight from the owner's grey-car photos (photohull.py): the side
(bae0744e), front (f56370d3) and rear (792c9daf). Every shape is traced from them:
  side   - wheelbase 2.53 m = 910 px (hubs x 338 / 1248, y 375), ground y 478; camera 10 m out
           (the near and far rear fins: their tops at y 162 / 175 put it there), centred
  front  - the 330 mm plate = 197 px; the body's 1.81 m at the front wheels = 965 px: 6.7 m
           from the plate, k 4000; tyre bottoms (y 640) and the roof (1.146 m, y 45): height
  rear   - the plate = 188 px, the tyres' 1.81 m = 923 px: 7.2 m from the tail, k 4068; the
           band's top (0.88 m, y 137) and the tyre bottoms (y 590): height
The near rear fin follows the owner's traced line; the tunnel under the spoiler is cut through;
the side intakes are recessed; the glass is traced on all three. Grey paint: low-saturation
pixels. Textured from the same three photos."""
import math
import numpy as np
from carbuild import corner

UP = '/mnt/user-data/uploads/'

import json, os
# every outline below is traced off the photos pixel by pixel (specs/nsx_trace.json, made by
# tools/carbuild/trace/): one point per 2 px column, so curves stay curves
TRACE = json.load(open(os.path.join(os.path.dirname(__file__), 'nsx_trace.json')))

# the near rear fin's top: the owner's yellow line on the side photo, its centre per column,
# through the side camera at the fin (|X| 0.75): (F, Z)
_d = 10.0 - 0.75
FIN_TOP = [(0.009 + (u - 786.0) * _d / 3276.0, 0.633 - (v - 250.0) * _d / 3276.0) for u, v in TRACE['fin']]


def _keep(X, F, Z):
    """What the silhouettes alone can't show: the near fin's top (the far fin shows higher in
    the side photo) and the open tunnel under the spoiler (rear photo x 240-853, y 148-192 at
    the tail; the near fin's flat top ends at side x 195, F -1.69)."""
    f, z = zip(*FIN_TOP)
    zt = np.interp(F, f, z, left=z[0], right=z[-1])
    fin = (np.abs(X) > 0.61) & (F < -1.10) & (Z > zt)
    hx, z0, z1 = 0.5425, 0.781, 0.858
    rr, zc = (z1 - z0) / 2, (z0 + z1) / 2
    dx = np.maximum(np.abs(X) - (hx - rr), 0)
    tunnel = (dx ** 2 + (Z - zc) ** 2 <= rr ** 2) & (F < -1.69)
    return ~(fin | tunnel)


SIDE = {'kind': 'side', 'dir': 1, 'D': 10.0, 'F': 0.009, 'Z': 0.633, 'kx': 3276.0, 'ky': 3276.0, 'cu': 786.0, 'cv': 250.0}

SPEC = {
    'photos': {
        'side': {'file': UP + 'bae0744e-image.png', 'cam': SIDE,
                 'hide': [(905, 135, 1012, 212)]},                              # the mirror: a part
        'front': {'file': UP + 'f56370d3-image.png',
                  'cam': {'kind': 'front', 'D': 8.81, 'Z': 0.985, 'k': 4000.0, 'cu': 544.5, 'cv': 116.0},
                  'cut': [(48, 175, 156, 255), (940, 172, 1046, 255)]},
        'rear': {'file': UP + '792c9daf-image.png',
                 'cam': {'kind': 'rear', 'D': 9.21, 'Z': 0.779, 'k': 4068.0, 'cu': 546.5, 'cv': 192.9},
                 'cut': [(112, 165, 142, 202), (950, 165, 980, 202)]},
    },
    'front': 2.26, 'rear': -2.23, 'half_width': 0.95, 'height': 1.24,
    'plan': [(1.7, 0.86), (1.4, 0.9), (-1.5, 0.905), (-1.8, 0.89), (-2.0, 0.83), (-2.1, 0.765), (-2.17, 0.69), (-2.215, 0.55)] + corner(0.86, 1.88, 2.215, 1.5, 0.35),
    'plan_bands': [(0.33, 1.6, corner(0.725, 1.946, 2.213, 1.5, 0.10))],
    'carve_keep': _keep,
    # the intakes behind the doors, traced on the side photo, 8 cm deep
    'pockets': [('side', [tuple(p) for p in TRACE['vent']], 0.08)],
    'smooth_sigma': 1.0, 'taubin_iter': 12, 'smooth_F': 0.04,
    'faces': 36000,
    # the glass, traced on the photos (pixels)
    'glass': {k: [[tuple(p) for p in TRACE[k]]] for k in ('side', 'front', 'rear')},
    # wheel arches from the side photo: hubs at y 375 (0.286 m), the arch tops at y 262 / 265
    'arches': [(1.292, 0.305, 0.286), (-1.235, 0.314, 0.286)],
    'well_inner': 0.45,
    'axle_front': 1.292, 'axle_rear': -1.235,
    'track_front': 0.755, 'track_rear': 0.765,
    'wheel_r': 0.287,                    # 103 px at 360 px/m
    'wheel': {'width': 0.235, 'rim_r': 0.218, 'spokes': 7, 'spoke_w': (0.04, 0.03), 'spoke_t': 0.026,
              'dish': 0.035, 'hub_r': 0.06, 'calliper_deg': 20},
    'materials': {
        'rim': ((0.55, 0.56, 0.58), 0.9, 0.28, (0, 0, 0), 0.0),
        'hub': ((0.3, 0.3, 0.32), 0.9, 0.35, (0, 0, 0), 0.0),
        'calliper': ((0.15, 0.15, 0.16), 0.6, 0.4, (0, 0, 0), 0.0),
    },
    'paint_luma_range': (0.30, 1.01), 'paint_sat': 0.30,
    'patches': {'paint': (118, 124, 128), 'black': (12, 12, 14), 'glass': (18, 20, 24)},
    'rules': lambda X, F, Z, nX, nF, nZ: {},
}


def parts(P, S):
    for sx in (1, -1):
        # door mirrors, where the side (F 0.51, Z 0.80) and front (X 0.82-1.02) photos have them
        P.box((0.92 * sx, -0.51, 0.80), (0.19, 0.10, 0.11), 'paint', bevel=0.035)
        P.box((0.82 * sx, -0.53, 0.77), (0.06, 0.05, 0.035), 'black')
