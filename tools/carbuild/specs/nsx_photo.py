"""Honda NSX (NA1, NSX-R wheels and spoiler) built straight from the owner's photos (photohull.py).
Real size 4.43 x 1.81 x 1.17 m, wheelbase 2.53. The side photo shows the car's left side, nose
to the left (dir -1). Front / rear placed by the dealer plate (0.33 m) and lip / roof heights.
Red paint: the paint mask is by hue."""
import math, os
from carbuild import corner
import numpy as np

UP = '/mnt/user-data/uploads/'



def _rear_slot(Q):
    # the NSX's tail: a thin blade spans the rear wings at the top (Z 0.97-1.01, side photo) and
    # under it is an open slot; the old model filled it in as one block. Lower its middle to the
    # trunk lid (0.80 at the tail, rising to the engine cover by F -1.6); the blade is a part.
    X, F, Z = Q[:, 0], Q[:, 1], Q[:, 2]
    wx = np.clip((0.58 - np.abs(X)) / 0.08, 0, 1)
    t = np.clip((F + 1.95) / 0.35, 0, 1)
    target = 0.80 + (1.02 - 0.80) * t * t * (3 - 2 * t)
    w = wx * (F < -1.55)
    Q = Q.copy()
    Q[:, 2] = np.where(Z > target, Z - (Z - target) * w, Z)
    return Q


SPEC = {
    'base_edit': _rear_slot,
    'base_parts': True,
    # the shape from the earlier real-time model (panel lines, bumpers, vents), fitted to the photos
    'base_snap_skip': lambda X, F, Z: (F < -1.7) & (Z > 0.95),       # the wing
    'base_model': os.path.join(os.path.dirname(__file__), '..', 'base', 'nsx', 'model.gltf'),
    'photos': {
        'side': {'file': UP + '1292f7d1-image.png',
                 'cam': {'kind': 'side', 'dir': -1, 'D': 19.023, 'F': 0.008, 'Z': 0.606, 'kx': 6994.6, 'ky': 6572.7,
                         'cu': 831.0, 'cv': 240.5},
                 'hide': [(595, 135, 675, 200)]},                                # the mirror: a part
        'front': {'file': UP + 'e346f65c-image.png',
                  'cam': {'kind': 'front', 'D': 10.05, 'Z': 0.547, 'k': 4675.0, 'cu': 590.0, 'cv': 355.0},
                  'cut': [(90, 190, 200, 270), (965, 190, 1070, 270)]},
        'rear': {'file': UP + '41a9e606-image.png',
                 'cam': {'kind': 'rear', 'D': 10.14, 'Z': 0.54, 'k': 4597.0, 'cu': 535.0, 'cv': 333.5},
                 'cut': [(72, 175, 128, 228), (945, 175, 990, 228)]},
    },
    'front': 2.215, 'rear': -2.215, 'half_width': 0.95, 'height': 1.24,
    # corners through where both photos put the lamps: front (0.73, 2.04), rear (0.76, -2.10)
    'plan': [(1.7, 0.86), (1.4, 0.9), (-1.5, 0.905), (-1.8, 0.89), (-2.0, 0.83), (-2.1, 0.765), (-2.17, 0.69), (-2.215, 0.55)] + corner(0.86, 1.88, 2.215, 1.5, 0.35),
    # the nose at headlight height and up: through where both photos put the headlight ends: outer (0.725, 1.946), inner (0.425, 2.108); front u 172 / 340, side u 90 / 42
    'plan_bands': [(0.33, 1.6, corner(0.725, 1.946, 2.213, 1.5, 0.10))],
    'faces': 32000,
    # the glass, traced on the photos (pixels)
    'glass': {
        'side': [[(529, 169), (600, 125), (660, 85), (730, 57), (860, 52), (970, 52), (1010, 80), (1035, 155),
                  (700, 165)]],
        'front': [[(331, 81), (575, 65), (825, 81), (962, 250), (575, 255), (212, 250)]],
        'rear': [[(265, 71), (400, 50), (524, 47), (650, 50), (794, 61), (830, 95), (845, 120), (524, 122),
                  (215, 124), (240, 95)]],
    },
    'arches': [(1.295, 0.345, 0.30), (-1.235, 0.37, 0.314)],
    'well_inner': 0.45,
    'axle_front': 1.295, 'axle_rear': -1.235,
    'track_front': 0.755, 'track_rear': 0.765,
    'wheel_r': 0.307,
    'wheel': {'width': 0.235, 'rim_r': 0.21, 'spokes': 7, 'spoke_w': (0.045, 0.034), 'spoke_t': 0.028,
              'dish': 0.035, 'hub_r': 0.06, 'calliper_deg': 20},
    'materials': {
        'rim': ((0.12, 0.13, 0.15), 0.9, 0.3, (0, 0, 0), 0.0),
        'hub': ((0.08, 0.08, 0.09), 0.9, 0.35, (0, 0, 0), 0.0),
        'calliper': ((0.15, 0.15, 0.16), 0.6, 0.4, (0, 0, 0), 0.0),
    },
    'paint_hsv': ((170, 10), 120, 60),
    'patches': {'paint': (200, 14, 18), 'black': (12, 12, 14), 'glass': (18, 20, 24)},
    # the black canopy roof and the glass engine cover behind it
    'rules': lambda X, F, Z, nX, nF, nZ: {'black': (((Z > 0.98) & (F < 0.32) & (F > -1.85)) | ((Z > 1.08) & (F < 0.62))) & (nZ > 0.12) & (np.abs(X) < 0.72)},
}


def parts(P, S):
    if S.get('base_model'):
        # the body's tail top: a band of bodywork from rear wing to rear wing, with the open slot
        # under it (not a bolted-on wing: it runs into the wings and is painted with the body)
        prof = [(-2.18, 0.862), (-2.17, 0.895), (-2.08, 0.912), (-1.98, 0.905), (-1.95, 0.89), (-2.0, 0.858), (-2.12, 0.85)]
        secs = []
        for x in np.linspace(-0.62, 0.62, 27):
            a = abs(x) / 0.62
            dz = -0.045 * a ** 4                       # the ends bend down into the rear wings
            k = 1.0 - 0.55 * a ** 3                    # and pull forward with the tail's taper
            secs.append([(x * (1 - 0.06 * a ** 6), -(-1.95 + (f + 1.95) * k), z + dz) for f, z in prof])
        P.loft(secs, 'paint')
        return
    for sx in (1, -1):
        # door mirrors in body colour, where the side (F 0.52, Z 0.80) and front photos have them
        P.box((0.93 * sx, -0.52, 0.81), (0.15, 0.10, 0.12), 'paint', bevel=0.035)
        P.box((0.84 * sx, -0.55, 0.78), (0.07, 0.05, 0.035), 'black')
