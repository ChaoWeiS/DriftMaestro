"""Toyota Sprinter Trueno GT-APEX (AE86) hatch, traced from the owner's side, front and rear photos.
Real size 4.205 x 1.625 x 1.335 m, wheelbase 2.40. Panda two-tone: black below the side moulding
whatever the paint. Pop-up lights up, as in the front photo."""
from carbuild import rounded_rect, ellipse, poly
import math

UP = '/mnt/user-data/uploads/'

SPEC = {
    'photos': {'side': UP + 'd40f0b62-image.png', 'front': UP + 'ef65a01d-image.png', 'rear': UP + '848703e0-image.png'},
    'preview_colour': (0.85, 0.86, 0.87),
    'front': 2.165, 'rear': -2.09,
    'front_round': 0.25, 'rear_round': 0.22,
    'axle_front': 1.26, 'axle_rear': -1.14,
    'track_front': 0.678, 'track_rear': 0.675,
    'wheel_r': 0.29, 'arch_r': 0.325, 'well_inner': 0.42,
    'wheel': {'width': 0.195, 'rim_r': 0.178, 'spokes': 8, 'spoke_w': (0.04, 0.032), 'spoke_t': 0.025,
              'dish': 0.03, 'hub_r': 0.055, 'calliper_deg': 25},
    'materials': {
        'rim': ((0.05, 0.05, 0.055), 0.6, 0.4, (0, 0, 0), 0.0),
        'hub': ((0.25, 0.25, 0.26), 0.9, 0.3, (0, 0, 0), 0.0),
        'calliper': ((0.08, 0.08, 0.085), 0.5, 0.5, (0, 0, 0), 0.0),
        'fog': ((0.9, 0.7, 0.05), 0.0, 0.1, (0.9, 0.7, 0.05), 0.5),
    },
    'lower': 0.53,
    'width': [(2.165, 0.70), (2.15, 0.76), (2.10, 0.79), (2.0, 0.805), (1.0, 0.8125), (-1.0, 0.8125),
              (-1.9, 0.81), (-2.0, 0.80), (-2.07, 0.775), (-2.09, 0.72)],
    'flares': [(1.26, 0.012, 0.5), (-1.14, 0.012, 0.5)],
    'side_z': 0.55, 'tuck': 0.035, 'lean': 0.035, 'crease_drop': 0.07,
    'bottom': [(2.165, 0.33), (2.1, 0.31), (1.7, 0.27), (1.2, 0.22), (-0.9, 0.21), (-1.5, 0.25),
               (-1.9, 0.31), (-2.09, 0.34)],
    'belt': [(2.165, 0.58), (2.12, 0.615), (2.0, 0.645), (1.6, 0.715), (1.2, 0.77), (0.8, 0.83),
             (0.5, 0.846), (-0.5, 0.86), (-1.0, 0.895), (-1.5, 0.93), (-1.8, 0.935), (-1.95, 0.91),
             (-2.05, 0.85), (-2.09, 0.80)],
    'pillar': [(2.165, 0.0), (0.85, 0.80), (0.797, 0.90), (0.6, 1.13), (0.423, 1.305), (0.3, 1.322),
               (-0.5, 1.325), (-0.6, 1.31), (-1.0, 1.205), (-1.4, 1.09), (-1.70, 0.99), (-1.85, 0.9),
               (-2.09, 0.5)],
    'top': [(2.165, 0.60), (2.12, 0.632), (2.0, 0.665), (1.6, 0.76), (1.2, 0.84), (0.9, 0.91),
            (0.80, 0.935), (0.6, 1.15), (0.45, 1.31), (0.3, 1.345), (-0.2, 1.352), (-0.55, 1.34),
            (-0.7, 1.30), (-1.0, 1.215), (-1.4, 1.10), (-1.70, 1.005), (-1.78, 1.0), (-1.85, 0.975),
            (-1.95, 0.92), (-2.05, 0.86), (-2.09, 0.82)],
    'front_face': [(0.3, 2.13), (0.4, 2.16), (0.58, 2.165), (0.63, 2.15)],
    'rear_face': [(0.34, -2.06), (0.5, -2.085), (0.78, -2.09), (0.83, -2.07)],
    'tumble': 0.14,
    'cuts': [0.42, 0.797, -0.55, -0.47, -1.70],
    'windows': {
        'side': (-1.8, 0.82),
        'side_black': [(-0.556, -0.47)],
        'front': (0.42, 0.797, 0.945),
        'back': (-1.70, -0.55, 1.012),
        'quarter_cut': ((-1.66, 0.93), (-1.60, 1.02)),
    },
}


def parts(P, S, B):
    for sx in (1, -1):
        side = 'left' if sx > 0 else 'right'
        # pop-up headlights, up
        P.box((0.53 * sx, -2.02, 0.715), (0.25, 0.17, 0.19), 'black', bevel=0.012)
        P.box((0.53 * sx, -2.108, 0.705), (0.20, 0.012, 0.135), 'chrome', bevel=0.004)
        P.box((0.53 * sx, -2.115, 0.705), (0.17, 0.012, 0.11), 'lens', bevel=0.004)
        # indicators in the black nose panel, yellow fog lights in the bumper, corner markers
        P.panel('front', rounded_rect(0.525 * sx, 0.515, 0.15, 0.05, 0.006), 'amber', depth=0.006)
        P.panel('front', rounded_rect(0.455 * sx, 0.325, 0.165, 0.085, 0.012), 'fog', depth=0.035)
        P.panel(side, rounded_rect(2.0, 0.60, 0.10, 0.03, 0.006), 'amber', depth=0.004)
        # mirror on the door, its stalk
        P.box((0.765 * sx, -0.73, 0.93), (0.16, 0.09, 0.085), 'black', bevel=0.025)
        # rear lamps: red block with a bright square, amber at the outer end
        P.panel('rear', rounded_rect(0.41 * sx, 0.695, 0.42, 0.14, 0.01), 'tail_red', depth=0.012)
        P.panel('rear', rounded_rect(0.23 * sx, 0.695, 0.06, 0.06, 0.005), 'tail_light', depth=0.016)
        P.panel('rear', rounded_rect(0.675 * sx, 0.695, 0.09, 0.14, 0.01), 'amber', depth=0.012)
        P.panel(side, rounded_rect(-2.0, 0.70, 0.1, 0.12, 0.01), 'tail_red', depth=0.006)
        # shut lines and the side moulding on the colour split
        for (cf, cz, w, h) in ((0.81, 0.68, 0.006, 0.30), (-0.555, 0.70, 0.006, 0.32)):
            P.panel(side, rounded_rect(cf, cz, w, h, 0.002), 'trim', depth=0.0015, sink=0.004)
        P.panel(side, rounded_rect(0.0, 0.535, 3.9, 0.018, 0.005), 'trim', depth=0.004)
    P.panel('front', rounded_rect(0.0, 0.535, 1.60, 0.13, 0.01), 'black', depth=0.004)    # nose panel
    P.box((0.0, -2.165, 0.40), (1.64, 0.14, 0.17), 'black', bevel=0.03)                   # bumper
    P.box((0.0, -2.237, 0.36), (0.33, 0.012, 0.165), 'plate')
    P.panel('rear', rounded_rect(0.0, 0.695, 1.45, 0.19, 0.01), 'black', depth=0.006)     # lamp band
    P.panel('rear', rounded_rect(0.0, 0.69, 0.34, 0.165, 0.01), 'plate', depth=0.012)
    P.box((0.0, 2.115, 0.37), (1.64, 0.11, 0.19), 'black', bevel=0.03)
    P.box((0.0, 1.76, 1.005), (1.30, 0.11, 0.028), 'black', bevel=0.006)                  # hatch lip
    ex, ez = 0.45, 0.26
    P.loft([[(ex + 0.036 * math.cos(a), y, ez + 0.036 * math.sin(a)) for a in [2 * math.pi * k / 20 for k in range(20)]]
            for y in (1.95, 2.18)], 'chrome')
    P.loft([[(ex + 0.026 * math.cos(a), y, ez + 0.026 * math.sin(a)) for a in [2 * math.pi * k / 20 for k in range(20)]]
            for y in (2.1, 2.182)], 'mesh')
