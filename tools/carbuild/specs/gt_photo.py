"""Dodge (SRT) Viper GTS, 2013-on, built straight from the owner's photos (photohull.py). It takes
the default 'gt' slot. Real size 4.463 x 1.941 x 1.246 m, wheelbase 2.51. Small press photos on a
long lens: the side camera fits as near-orthographic; front and rear placed by the body's width
and the splitter / roof heights."""
import math
import numpy as np

UP = '/mnt/user-data/uploads/'

SPEC = {
    'photos': {
        'side': {'file': UP + 'f7d36a36-image.png',
                 'cam': {'kind': 'side', 'D': 70.209, 'F': 0.05, 'Z': 0.615, 'kx': 12375.2, 'ky': 11463.9,
                         'cu': 406.0, 'cv': 112.5},
                 'hide': [(365, 48, 425, 80)]},                                  # mirror: a part
        'front': {'file': UP + '432ad09e-image.png',
                  'cam': {'kind': 'front', 'D': 12.0, 'Z': 0.603, 'k': 2485.0, 'cu': 256.0, 'cv': 157.5},
                  'cut': [(28, 70, 80, 104), (432, 70, 486, 104)]},
        'rear': {'file': UP + '8dc6cc15-image.png',
                 'cam': {'kind': 'rear', 'D': 12.0, 'Z': 0.626, 'k': 2576.0, 'cu': 285.0, 'cv': 170.0},
                 'cut': [(46, 80, 80, 106), (494, 80, 526, 106)]},
    },
    'front': 2.2315, 'rear': -2.2315, 'half_width': 1.0, 'height': 1.30,
    # corners through the lamps both photos see: headlight (0.85, 1.9), tail light (0.87, -2.0)
    'plan': [(2.2315, 0.45), (2.18, 0.62), (2.10, 0.75), (2.0, 0.82), (1.9, 0.86), (1.7, 0.92), (1.4, 0.97),
             (-1.4, 0.97), (-1.8, 0.93), (-2.0, 0.87), (-2.1, 0.80), (-2.18, 0.68), (-2.2315, 0.50)],
    'faces': 32000,
    'arches': [(1.39, 0.367, 0.317), (-1.12, 0.375, 0.348)],
    'well_inner': 0.48,
    'axle_front': 1.39, 'axle_rear': -1.12,
    'track_front': 0.80, 'track_rear': 0.80,
    'wheel_r': 0.33,
    'wheel': {'width': 0.30, 'rim_r': 0.235, 'spokes': 10, 'spoke_w': (0.03, 0.022), 'spoke_t': 0.025,
              'dish': 0.035, 'hub_r': 0.06, 'calliper_deg': 20},
    'materials': {
        'rim': ((0.03, 0.03, 0.035), 0.6, 0.35, (0, 0, 0), 0.0),
        'hub': ((0.05, 0.05, 0.055), 0.8, 0.35, (0, 0, 0), 0.0),
        'calliper': ((0.5, 0.5, 0.52), 0.7, 0.35, (0, 0, 0), 0.0),
    },
    'paint_hsv': ((168, 12), 90, 45),
    'patches': {'paint': (170, 22, 30), 'black': (12, 12, 14), 'glass': (18, 20, 24)},
    # the rear glass
    'rules': lambda X, F, Z, nX, nF, nZ: {'glass': (F < -0.55) & (F > -1.55) & (Z > 1.0) & (nZ > 0.3) & (np.abs(X) < 0.52)},
}


def parts(P, S):
    for sx in (1, -1):
        # door mirrors in body colour on a stalk, where the side and front photos have them
        P.box((0.98 * sx, 0.0, 0.92), (0.15, 0.12, 0.09), 'paint', bevel=0.035)
        P.box((0.88 * sx, -0.03, 0.88), (0.08, 0.04, 0.05), 'black')
