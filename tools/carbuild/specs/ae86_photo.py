"""Toyota Sprinter Trueno (AE86) built straight from the owner's photos (photohull.py). Studio
shots on a long lens: the side camera fits as near-orthographic (wheel centres, ground, roof,
bumper tips), the front and rear ones are placed by the plate (0.33 m) and the roof's height."""
import math, os
from carbuild import corner
import numpy as np

UP = '/mnt/user-data/uploads/'

SPEC = {
    # the shape from the earlier real-time model (panel lines, bumpers, vents), fitted to the photos
    'base_model': os.path.join(os.path.dirname(__file__), '..', 'base', 'ae86', 'model.gltf'),
    'photos': {
        'side': {'file': UP + 'd40f0b62-image.png',
                 'cam': {'kind': 'side', 'D': 50.0, 'F': 0.039, 'Z': 0.714, 'kx': 8880.0, 'ky': 8475.0,
                         'cu': 403.5, 'cv': 155.5}},
        'front': {'file': UP + 'ef65a01d-image.png',
                  'cam': {'kind': 'front', 'D': 10.0, 'Z': 0.628, 'k': 2651.0, 'cu': 346.0, 'cv': 220.5},
                  'cut': [(60, 100, 142, 155), (552, 100, 640, 155)],       # mirrors: parts
                  'hide': [(130, 160, 225, 238), (470, 160, 565, 238)]},     # pop-ups: parts
        'rear': {'file': UP + '848703e0-image.png',
                 'cam': {'kind': 'rear', 'D': 10.0, 'Z': 0.656, 'k': 2590.0, 'cu': 305.0, 'cv': 222.5},
                 'cut': [(40, 110, 105, 155), (510, 110, 575, 155)]},
    },
    'front': 2.12, 'rear': -2.085, 'half_width': 0.86, 'height': 1.40,
    'plan': [(-1.7, 0.8125), (-1.9, 0.8), (-1.98, 0.78), (-2.04, 0.73), (-2.07, 0.66), (-2.085, 0.55)] + corner(0.80, 1.85, 2.12, 4.0, 0.45),
    # the nose at headlight height and up: through where both photos put the corner lamp ends: (0.74, 1.877), (0.66, 2.07); front u 105 / 125, side u 730 / 765
    'plan_bands': [(0.55, 1.6, corner(0.74, 1.877, 2.12, 4.0, 0.40))],
    'faces': 32000,
    # the glass, traced on the photos (pixels)
    'glass': {
        'side': [[(110, 114), (170, 85), (240, 56), (308, 53), (300, 118), (115, 119)],
                 [(324, 52), (436, 53), (491, 91), (519, 113), (519, 122), (316, 122)]],
        'front': [[(196, 39), (351, 32), (501, 39), (518, 135), (351, 131), (148, 135)]],
        'rear': [[(156, 38), (306, 32), (456, 38), (497, 123), (306, 125), (111, 123)]],
    },
    'arches': [(1.26, 0.33, 0.30), (-1.14, 0.33, 0.30)],
    'well_inner': 0.42,
    'axle_front': 1.26, 'axle_rear': -1.14,
    'track_front': 0.678, 'track_rear': 0.675,
    'wheel_r': 0.29,
    'wheel': {'width': 0.195, 'rim_r': 0.178, 'spokes': 8, 'spoke_w': (0.04, 0.032), 'spoke_t': 0.025,
              'dish': 0.03, 'hub_r': 0.055, 'calliper_deg': 25},
    'materials': {
        'rim': ((0.05, 0.05, 0.055), 0.6, 0.4, (0, 0, 0), 0.0),
        'hub': ((0.25, 0.25, 0.26), 0.9, 0.3, (0, 0, 0), 0.0),
        'calliper': ((0.08, 0.08, 0.085), 0.5, 0.5, (0, 0, 0), 0.0),
    },
    'patches': {'paint': (238, 238, 236), 'black': (14, 14, 15), 'glass': (18, 20, 24)},
    # windscreen and hatch glass: white glare in the photos isn't paint
    # (the glass is its own material now: no windscreen/hatch exception needed)
    'rules': lambda X, F, Z, nX, nF, nZ: {},
    'low_black': 0.5,                   # the panda's black lower half, where no photo reaches
}


def parts(P, S):
    for sx in (1, -1):
        # pop-up headlights, up (as in the front photo)
        P.box((0.53 * sx, -1.98, 0.70), (0.25, 0.17, 0.19), 'black', bevel=0.012)
        P.box((0.53 * sx, -2.068, 0.69), (0.20, 0.012, 0.135), 'chrome', bevel=0.004)
        P.box((0.53 * sx, -2.075, 0.69), (0.17, 0.012, 0.11), 'lens', bevel=0.004)
        # door mirrors
        P.box((0.765 * sx, -0.73, 0.93), (0.16, 0.09, 0.085), 'black', bevel=0.025)
