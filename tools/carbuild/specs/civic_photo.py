"""Honda Civic Type R (EK9) built straight from the owner's photos (photohull.py). Real size
4.18 x 1.695 x 1.36 m, wheelbase 2.62. Side camera fitted to the wheels, ground, roof and bumper
tips; front and rear placed by the dealer plate (0.33 m) and the lip / roof heights."""
import math, os
from carbuild import corner
import numpy as np

UP = '/mnt/user-data/uploads/'

SPEC = {
    # the old model's shape (an EG body, but closer than the hull), textured from the photos all over
    'base_model': os.path.join(os.path.dirname(__file__), '..', 'base', 'civic', 'model.gltf'),
    'base_texture': 'photo',
    'photos': {
        'side': {'file': UP + '5494f267-image.png',
                 'cam': {'kind': 'side', 'D': 17.366, 'F': -0.008, 'Z': 0.71, 'kx': 6179.0, 'ky': 6005.2,
                         'cu': 771.0, 'cv': 276.0}},
        'front': {'file': UP + '5de6b584-image.png',
                  'cam': {'kind': 'front', 'D': 9.1, 'Z': 0.57, 'k': 4128.0, 'cu': 562.0, 'cv': 385.0},
                  'cut': [(55, 185, 182, 280), (945, 185, 1050, 280)]},           # mirrors: parts
        'rear': {'file': UP + '34f9a5c4-image.png',
                 'cam': {'kind': 'rear', 'D': 5.37, 'Z': 0.68, 'k': 1855.0, 'cu': 562.0, 'cv': 388.5},
                 'cut': [(110, 235, 165, 305), (955, 232, 1015, 300)]},
    },
    'front': 2.09, 'rear': -2.09, 'half_width': 0.90, 'height': 1.42,
    'plan': [(-1.75, 0.8475), (-1.9, 0.835), (-2.0, 0.8), (-2.07, 0.72), (-2.09, 0.62)] + corner(0.84, 1.55, 2.09, 1.7, 0.30),
    # the nose at headlight height and up: through where both photos put the headlight ends: outer (0.79, 1.60), inner (0.42, 1.94); front u 125 / 322, side u 1370 / 1480
    'plan_bands': [(0.45, 1.6, corner(0.79, 1.60, 2.04, 1.7, 0.10))],
    'faces': 32000,
    # the glass, traced on the photos (pixels)
    'glass': {
        'side': [[(262, 172), (300, 120), (370, 80), (450, 64), (550, 60), (700, 64), (800, 80), (870, 115),
                  (925, 165), (950, 205), (700, 205), (450, 200), (290, 192)]],
        'front': [[(305, 51), (572, 42), (839, 51), (950, 207), (950, 257), (572, 260), (183, 257), (194, 196)]],
        'rear': [[(272, 73), (572, 64), (883, 73), (972, 246), (572, 248), (189, 246)]],
    },
    'arches': [(1.23, 0.345, 0.30), (-1.39, 0.345, 0.30)],
    'well_inner': 0.45,
    'axle_front': 1.23, 'axle_rear': -1.39,
    'track_front': 0.74, 'track_rear': 0.74,
    'wheel_r': 0.298,
    'wheel': {'width': 0.195, 'rim_r': 0.19, 'spokes': 5, 'spoke_w': (0.055, 0.04), 'spoke_t': 0.028,
              'dish': 0.025, 'hub_r': 0.06, 'calliper_deg': 20, 'twin': 0.0},
    'materials': {
        'rim': ((0.82, 0.82, 0.80), 0.3, 0.35, (0, 0, 0), 0.0),            # Championship White wheels
        'hub': ((0.7, 0.7, 0.68), 0.5, 0.35, (0, 0, 0), 0.0),
        'calliper': ((0.15, 0.15, 0.16), 0.6, 0.4, (0, 0, 0), 0.0),
    },
    'patches': {'paint': (236, 236, 232), 'black': (14, 14, 15), 'glass': (18, 20, 24)},
    'rules': lambda X, F, Z, nX, nF, nZ: {},
}


def parts(P, S):
    for sx in (1, -1):
        # door mirrors, body colour (cut out of the front photo's outline)
        # where the side (F 0.47, Z 0.93) and front (out to X 1.03) photos have them
        P.box((0.95 * sx, -0.47, 0.95), (0.16, 0.10, 0.11), 'paint', bevel=0.035)
        P.box((0.85 * sx, -0.50, 0.92), (0.07, 0.05, 0.035), 'black')
