"""Mazda RX-7 (FD3S) built straight from the owner's photos (photohull.py). Real size
4.295 x 1.76 x 1.23 m, wheelbase 2.425. Side camera fitted to wheels, ground, roof and tips;
front / rear placed by the dealer plate (0.33 m) and lip / roof heights. The hoop wing is cut out
of the side outline and built as a part."""
import math, os
from carbuild import corner
import numpy as np

UP = '/mnt/user-data/uploads/'

SPEC = {
    'double_sided': True,
    # the shape from the earlier real-time model (panel lines, bumpers, vents), fitted to the photos
    'base_snap_skip': lambda X, F, Z: (F < -1.6) & (Z > 0.95),       # the wing
    'base_model': os.path.join(os.path.dirname(__file__), '..', 'base', 'rx7', 'model.gltf'),
    'photos': {
        'side': {'file': UP + 'e9dc9e65-image.png',
                 'cam': {'kind': 'side', 'D': 14.518, 'F': 0.012, 'Z': 0.665, 'kx': 5210.6, 'ky': 5084.2,
                         'cu': 786.0, 'cv': 256.0},
                 'cut': [(28, 112, 215, 160)]},                                  # wing
        'front': {'file': UP + 'c38498d1-image.png',
                  'cam': {'kind': 'front', 'D': 14.2, 'Z': 0.60, 'k': 7042.0, 'cu': 565.0, 'cv': 353.0},
                  'cut': [(92, 160, 202, 252), (932, 160, 1048, 252)]},          # mirrors
        'rear': {'file': UP + 'd306e344-image.png',
                 'cam': {'kind': 'rear', 'D': 8.53, 'Z': 0.559, 'k': 3564.0, 'cu': 478.0, 'cv': 340.5},
                 'cut': [(40, 170, 132, 235), (800, 170, 895, 235)],
                 'hide': [(140, 120, 810, 153), (140, 120, 185, 222), (765, 120, 810, 222)]},   # wing blade, uprights
    },
    'front': 2.1475, 'rear': -2.1475, 'half_width': 0.92, 'height': 1.30,
    # corners through the lamps both photos see: headlight (0.72, 1.95), tail light (0.73, -1.9)
    'plan': [(1.8, 0.79), (1.6, 0.85), (1.4, 0.88), (-1.4, 0.88), (-1.7, 0.86), (-1.85, 0.8), (-1.95, 0.74), (-2.05, 0.65), (-2.12, 0.54), (-2.1475, 0.42)] + corner(0.80, 1.86, 2.1475, 2.0, 0.30),
    # the nose at headlight height and up: through where both photos put the headlight ends: outer (0.733, 1.90), inner (0.456, 2.087); front u 145 / 300, side u 1500 / 1555
    'plan_bands': [(0.4, 1.6, corner(0.733, 1.90, 2.1475, 2.0, 0.15))],
    'faces': 32000,
    # the glass, traced on the photos (pixels)
    'glass': {
        'side': [[(523, 175), (530, 120), (570, 82), (650, 72), (790, 72), (860, 105), (930, 150), (960, 190),
                  (800, 192), (600, 185)],
                 [(375, 140), (440, 100), (510, 64), (500, 100), (470, 140)]],
        'front': [[(326, 73), (597, 56), (809, 73), (903, 218), (597, 224), (226, 218)]],
        'rear': [[(200, 100), (250, 70), (311, 61), (467, 50), (620, 58), (720, 75), (745, 105), (740, 195),
                  (467, 198), (195, 195)]],
    },
    'arches': [(1.337, 0.355, 0.32), (-1.087, 0.36, 0.32)],
    'well_inner': 0.45,
    'axle_front': 1.337, 'axle_rear': -1.087,
    'track_front': 0.74, 'track_rear': 0.74,
    'wheel_r': 0.32,
    'wheel': {'width': 0.235, 'rim_r': 0.216, 'spokes': 5, 'spoke_w': (0.07, 0.05), 'spoke_t': 0.03,
              'dish': 0.03, 'hub_r': 0.065, 'calliper_deg': 20},
    'materials': {
        'rim': ((0.62, 0.63, 0.65), 0.9, 0.25, (0, 0, 0), 0.0),
        'hub': ((0.4, 0.4, 0.42), 0.9, 0.3, (0, 0, 0), 0.0),
        'calliper': ((0.55, 0.04, 0.03), 0.4, 0.35, (0, 0, 0), 0.0),
    },
    'paint_luma_range': (0.33, 1.01), 'paint_sat': 0.13,
    'patches': {'paint': (188, 190, 194), 'black': (12, 12, 14), 'glass': (18, 20, 24)},
    # the big glass hatch
    'rules': lambda X, F, Z, nX, nF, nZ: {'glass': (F < -0.55) & (F > -1.62) & (Z > 0.95) & (nZ > 0.3) & (np.abs(X) < 0.58)},
}


def parts(P, S):
    for sx in (1, -1):
        # door mirrors (body colour) on a stalk, where the side and front photos have them
        P.box((0.93 * sx, -0.55, 0.93), (0.14, 0.12, 0.10), 'paint', bevel=0.035)
        P.box((0.84 * sx, -0.58, 0.88), (0.06, 0.04, 0.06), 'paint')
        # the wing's uprights
        P.prism([(-1.62, 0.84), (-1.86, 0.84), (-1.93, 1.0), (-1.70, 1.0)], 0.60 * sx - 0.02, 0.60 * sx + 0.02, 'paint')
    foil = [(-1.55, 1.0), (-1.60, 1.022), (-1.75, 1.032), (-1.96, 1.026), (-1.97, 1.016), (-1.75, 1.0), (-1.60, 0.995)]
    P.prism(foil, -0.63, 0.63, 'paint', smooth_=True)
