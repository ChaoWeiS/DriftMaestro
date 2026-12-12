"""Nissan Skyline GT-R (R34) built straight from the owner's photos (tools/carbuild/photohull.py).
Cameras fitted to known points: wheel centres and ground (side), plate size, roof and mirror
widths (front, rear); see the notes by each."""
import math, os
import numpy as np

UP = '/mnt/user-data/uploads/'

SPEC = {
    # the shape from the earlier real-time model (panel lines, bumpers, vents), fitted to the photos
    'base_snap_skip': lambda X, F, Z: (F < -1.55) & (Z > 0.95),       # the wing
    'base_model': os.path.join(os.path.dirname(__file__), '..', 'base', 'r34', 'model.gltf'),
    'photos': {
        # 1535x556, the car's right side. Fitted to the wheel centres, tyre tops and bottoms,
        # roof and bumper tips (residuals < 8 px): 10.9 m away, image stretched 5 % across
        'side': {'file': UP + '0a6f3973-image.png',
                 'cam': {'kind': 'side', 'D': 10.863, 'F': 0.003, 'Z': 0.676, 'kx': 3580.9, 'ky': 3414.3,
                         'cu': 767.5, 'cv': 278.0},
                 'cut': [(0, 0, 240, 148)]},                       # the wing: a part
        # 1465x930: plate (0.33 m) and roof / mirror widths put it 4.9 m ahead of the bumper
        'front': {'file': UP + '63c6add7-image.png',
                  'cam': {'kind': 'front', 'D': 7.23, 'Z': 0.62, 'k': 4280.0, 'cu': 735.0, 'cv': 465.0},
                  'cut': [(0, 170, 238, 292), (1228, 170, 1465, 292)]},      # mirrors
        # 1376x957: plate size; same distance as the front shot
        'rear': {'file': UP + '9fd8bba3-image.png',
                 'cam': {'kind': 'rear', 'D': 7.23, 'Z': 0.80, 'k': 3966.0, 'cu': 693.0, 'cv': 478.0},
                 'cut': [(0, 0, 1376, 128), (0, 250, 205, 300), (1171, 250, 1376, 300)]},
    },
    'front': 2.30, 'rear': -2.30, 'half_width': 0.95, 'height': 1.42,
    # top view (no photo): chamfered corners through the one point where both photos agree a
    # lamp ends: headlight outer end (0.76, 2.06) (front photo u 108, side u 1497), tail light
    # outer end (0.76, -2.05) (rear photo u 110, side u 40)
    'plan': [(2.30, 0.40), (2.24, 0.58), (2.16, 0.69), (2.06, 0.76), (1.96, 0.81), (1.85, 0.85),
             (1.7, 0.885), (1.5, 0.90), (-1.55, 0.90), (-1.7, 0.89), (-1.85, 0.86), (-1.95, 0.815),
             (-2.05, 0.76), (-2.15, 0.69), (-2.24, 0.58), (-2.30, 0.42)],
    'faces': 36000,
    # the glass, traced on the photos (pixels): side windows (both, B pillar between), windscreen, rear screen
    'glass': {
        'side': [[(423, 163), (447, 147), (500, 107), (560, 80), (633, 70), (780, 77), (860, 90), (930, 140),
                  (1007, 200), (700, 189), (447, 177)]],
        'front': [[(389, 56), (745, 44), (1107, 56), (1170, 120), (1210, 200), (1228, 252), (745, 248), (240, 252),
                   (262, 200), (305, 120)]],
        'rear': [[(310, 125), (700, 118), (1085, 125), (1120, 190), (1145, 268), (700, 268), (280, 268), (280, 190)]],
    },
    # wheel arches as the side photo has them: (axle, radius, centre height)
    'arches': [(1.36, 0.372, 0.35), (-1.263, 0.36, 0.33)],
    'well_inner': 0.47,
    'axle_front': 1.376, 'axle_rear': -1.263,
    'track_front': 0.775, 'track_rear': 0.79,
    'wheel_r': 0.327,
    'wheel': {'width': 0.245, 'rim_r': 0.229, 'spokes': 6, 'spoke_w': (0.062, 0.045), 'spoke_t': 0.03,
              'dish': 0.04, 'hub_r': 0.065, 'calliper_deg': 15},
    'materials': {
        'rim': ((0.22, 0.22, 0.23), 0.9, 0.3, (0, 0, 0), 0.0),
        'hub': ((0.06, 0.06, 0.065), 0.9, 0.4, (0, 0, 0), 0.0),
        'calliper': ((0.55, 0.36, 0.06), 0.6, 0.35, (0, 0, 0), 0.0),
    },
    # flat colours for faces no photo sees well (roof, boot lid top, bonnet top)
    'patches': {'paint': (236, 237, 238), 'carbon': (28, 28, 31), 'black': (8, 8, 9), 'glass': (18, 20, 24)},
    'rules': lambda *a: rules(*a),
    'preview_colour': (0.85, 0.86, 0.87),
}


def rules(X, F, Z, nX, nF, nZ):
    """Texels that take a flat finish instead of the photos (arrays in, masks out)."""
    return {
        # the carbon bonnet: on top, ahead of the windscreen, above the headlights
        'carbon': (F > 0.82) & (F < 2.26) & (np.abs(X) < 0.72) & (nZ > 0.5) & (Z > 0.745),
        # the rear screen: the rear photo has the wing across it
        'glass': (F > -1.48) & (F < -0.78) & (Z > 1.06) & (np.abs(X) < 0.64) & (nZ > 0.3),
    }


def parts(P, S):
    # mirrors on short arms at the front of the door glass (cut out of the front photo's outline)
    for sx in (1, -1):
        P.box((0.955 * sx, -0.50, 1.03), (0.13, 0.11, 0.095), 'trim', bevel=0.035)
        P.box((0.875 * sx, -0.53, 0.985), (0.08, 0.05, 0.035), 'trim')
    # the wing: uprights, plane, end plates (cut out of the side and rear outlines)
    for sx in (1, -1):
        P.prism([(-1.93, 1.03), (-2.08, 1.03), (-2.17, 1.275), (-2.05, 1.275)], 0.46 * sx - 0.012, 0.46 * sx + 0.012, 'carbon')
        P.box((0.872 * sx, 2.09, 1.28), (0.012, 0.42, 0.17), 'paint', bevel=0.004)
    foil = [(-1.90, 1.28), (-1.95, 1.30), (-2.07, 1.312), (-2.27, 1.305), (-2.28, 1.297), (-2.07, 1.277), (-1.95, 1.271)]
    P.prism(foil, -0.866, 0.866, 'paint', smooth_=True)
