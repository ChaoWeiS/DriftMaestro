"""Nissan Skyline GT-R (R34), traced from the owner's side, front and rear photos.
f: metres forward of the middle (front axle +1.376, rear -1.263, as the old model and the game
had them); z up; x across, + the car's left. Real size: 4.60 x 1.785 x 1.36 m."""
from carbuild import rounded_rect, ellipse, poly
import math

UP = '/mnt/user-data/uploads/'

SPEC = {
    'photos': {'side': UP + '0a6f3973-image.png', 'front': UP + '63c6add7-image.png', 'rear': UP + '9fd8bba3-image.png'},
    'preview_colour': (0.85, 0.86, 0.87),
    'front': 2.30, 'rear': -2.30,
    'front_round': 0.14, 'rear_round': 0.12,
    'axle_front': 1.376, 'axle_rear': -1.263,
    'track_front': 0.766, 'track_rear': 0.79,
    'wheel_r': 0.327, 'arch_r': 0.352, 'well_inner': 0.47,
    'wheel': {'width': 0.245, 'rim_r': 0.229, 'spokes': 6, 'spoke_w': (0.062, 0.045), 'spoke_t': 0.03,
              'dish': 0.04, 'hub_r': 0.065, 'calliper_deg': 15},
    'materials': {
        'rim': ((0.22, 0.22, 0.23), 0.9, 0.3, (0, 0, 0), 0.0),
        'hub': ((0.06, 0.06, 0.065), 0.9, 0.4, (0, 0, 0), 0.0),
        'calliper': ((0.55, 0.36, 0.06), 0.6, 0.35, (0, 0, 0), 0.0),
    },
    # plan view: half width along the car (flared a little over the wheels)
    'width': [(2.30, 0.79), (2.295, 0.82), (2.28, 0.842), (2.25, 0.855), (2.18, 0.861), (1.95, 0.862),
              (1.0, 0.862), (0.0, 0.86), (-1.0, 0.862), (-1.95, 0.862), (-2.18, 0.861), (-2.25, 0.856),
              (-2.28, 0.845), (-2.295, 0.825), (-2.30, 0.80)],
    'flares': [(1.376, 0.04, 0.56), (-1.263, 0.042, 0.62)],
    'tuck': 0.035, 'lean': 0.025, 'crease_drop': 0.16, 'side_z': 0.5,
    'bottom': [(2.30, 0.17), (2.25, 0.135), (2.1, 0.125), (1.75, 0.13), (1.2, 0.12), (0.8, 0.10),
               (-0.9, 0.10), (-1.4, 0.13), (-1.8, 0.17), (-2.1, 0.21), (-2.30, 0.25)],
    # top of the wings / doors / quarters, at the side
    'belt': [(2.30, 0.70), (2.26, 0.718), (2.21, 0.728), (2.04, 0.755), (1.87, 0.795), (1.69, 0.815),
             (1.52, 0.845), (1.35, 0.875), (1.21, 0.895), (1.07, 0.918), (0.93, 0.928), (0.80, 0.945),
             (0.65, 0.948), (0.0, 0.962), (-0.5, 0.982), (-0.94, 1.005),
             (-1.2, 1.035), (-1.46, 1.055), (-1.8, 1.062), (-2.1, 1.056), (-2.22, 1.04), (-2.27, 1.01),
             (-2.30, 0.97)],
    # top edge of the side glass: A pillar, roof side, C pillar (below the belt = none)
    'pillar': [(2.30, 0.0), (0.72, 0.88), (0.655, 0.95), (0.45, 1.115), (0.237, 1.272), (0.1, 1.295),
               (-0.6, 1.295), (-0.80, 1.28), (-1.0, 1.19), (-1.2, 1.115), (-1.40, 1.06), (-1.5, 1.0),
               (-2.30, 0.5)],
    # centre line: hood, windscreen, roof, rear screen, boot
    # centre line: bonnet (raised in the middle, above the wing tops), windscreen, roof, rear screen, boot
    'top': [(2.30, 0.71), (2.26, 0.728), (2.21, 0.738), (2.04, 0.79), (1.87, 0.835), (1.69, 0.86),
            (1.52, 0.885), (1.35, 0.905), (1.21, 0.925), (1.07, 0.94), (0.93, 0.955), (0.80, 0.965),
            (0.6, 1.09), (0.4, 1.215), (0.23, 1.315),
            (0.1, 1.352), (-0.2, 1.368), (-0.6, 1.356), (-0.8, 1.33), (-1.0, 1.255), (-1.2, 1.17),
            (-1.40, 1.075), (-1.48, 1.048), (-1.8, 1.045), (-2.1, 1.038), (-2.22, 1.03), (-2.27, 1.02),
            (-2.30, 0.98)],
    'hood': (0.80, 2.40, 'carbon', 0.70),
    'front_face': [(0.10, 2.26), (0.2, 2.30), (0.58, 2.30), (0.66, 2.29), (0.70, 2.275), (0.74, 2.245)],
    'rear_face': [(0.2, -2.27), (0.35, -2.30), (0.75, -2.30), (0.95, -2.285), (1.08, -2.25)],
    'tumble': 0.10, 'shoulder': 0.15,
    'cuts': [0.23, 0.80, -0.82, -1.46, -0.35, -0.476, 0.655],
    'windows': {
        'side': (-1.2, 0.75),
        'side_black': [(-0.476, -0.35)],          # B pillar
        'front': (0.23, 0.80, 0.975),             # windscreen: f range, above the cowl
        'back': (-1.46, -0.82, 1.085),
        'quarter_cut': ((-0.95, 1.0), (-0.685, 1.24)),
    },
}


def shrink(outline, d):
    cx = sum(p[0] for p in outline) / len(outline)
    cz = sum(p[1] for p in outline) / len(outline)
    out = []
    for x, z in outline:
        vx, vz = x - cx, z - cz
        l = math.hypot(vx, vz) or 1
        out.append((x - vx / l * d, z - vz / l * d))
    return out


def mirror_x(outline):
    return [(-x, z) for x, z in reversed(outline)]


def parts(P, S, B):
    # ---- front
    for sx in (1, -1):
        hl = poly((0.80 * sx, 0.725), (0.62 * sx, 0.722), (0.43 * sx, 0.712), (0.415 * sx, 0.67),
                  (0.425 * sx, 0.595), (0.6 * sx, 0.60), (0.785 * sx, 0.615), (0.808 * sx, 0.68), n=2)
        if sx < 0:
            hl = list(reversed(hl))
        P.panel('front', hl, 'trim', depth=0.006)
        P.panel('front', shrink(hl, 0.012), 'lamp', depth=0.008)
        for (cx, r) in ((0.69, 0.042), (0.51, 0.056)):
            P.panel('front', ellipse(cx * sx, 0.668, r, r, 24), 'chrome', depth=0.014)
            P.panel('front', ellipse(cx * sx, 0.668, r * 0.62, r * 0.62, 20), 'lens', depth=0.02)
        P.panel('front', rounded_rect(0.715 * sx, 0.495, 0.115, 0.07, 0.008), 'amber', depth=0.006)
        P.panel('front', rounded_rect(0.585 * sx, 0.495, 0.07, 0.06, 0.008), 'mesh', depth=0.003)
        P.panel('front', rounded_rect(0.59 * sx, 0.35, 0.24, 0.085, 0.015), 'mesh', depth=0.003)
        P.panel('front', rounded_rect(0.57 * sx, 0.205, 0.24, 0.045, 0.01), 'mesh', depth=0.003)
        # mirror on a short arm at the front of the door glass
        P.box((0.955 * sx, -0.50, 1.03), (0.13, 0.11, 0.095), 'trim', bevel=0.035)
        P.box((0.875 * sx, -0.53, 0.985), (0.08, 0.05, 0.035), 'trim')
        # door handle, wing marker
        side = 'left' if sx > 0 else 'right'
        P.panel(side, rounded_rect(-0.32, 0.835, 0.2, 0.032, 0.012), 'trim', depth=0.006)
        P.panel(side, rounded_rect(0.915, 0.71, 0.07, 0.025, 0.008), 'amber', depth=0.004)
        # shut lines: door front / back / bottom, side skirt, fuel flap
        for (cf, cz, w, h) in ((0.70, 0.62, 0.006, 0.62), (-0.53, 0.64, 0.006, 0.66), (0.09, 0.30, 1.24, 0.006),
                               (0.02, 0.215, 1.9, 0.005), (-1.66, 0.86, 0.006, 0.42)):
            P.panel(side, rounded_rect(cf, cz, w, h, 0.002), 'trim', depth=0.0015, sink=0.004)
        P.panel(side, rounded_rect(-1.62, 0.79, 0.2, 0.17, 0.02), 'paint', depth=0.003)
    P.panel('front', rounded_rect(0.0, 0.64, 0.70, 0.085, 0.02), 'mesh', depth=0.003)
    P.panel('front', rounded_rect(0.0, 0.375, 0.73, 0.19, 0.02), 'mesh', depth=0.003)
    P.panel('front', rounded_rect(0.0, 0.405, 0.37, 0.19, 0.01), 'plate', depth=0.012)
    P.box((0.0, -2.285, 0.115), (1.72, 0.12, 0.022), 'black')
    P.panel('top', rounded_rect(0.0, -1.62, 0.46, 0.07, 0.03), 'mesh', depth=0.004)   # bonnet duct
    # ---- rear (x + is the car's left = the viewer's left from behind)
    for sx in (1, -1):
        for (cx, cz, r, mid) in ((0.711, 0.87, 0.10, 'tail_light'), (0.504, 0.85, 0.08, 'amber')):
            P.panel('rear', ellipse(cx * sx, cz, r + 0.008, r + 0.008, 32), 'tail_dark', depth=0.008)
            P.panel('rear', ellipse(cx * sx, cz, r, r, 32), 'tail_red', depth=0.018, bulge=0.004)
            P.panel('rear', ellipse(cx * sx, cz, r * 0.48, r * 0.48, 24), mid, depth=0.024)
    P.panel('rear', rounded_rect(0.0, 1.0, 0.19, 0.026, 0.006), 'tail_red', depth=0.01)
    for sx in (1, -1):                       # boot lid shut lines
        P.panel('rear', rounded_rect(0.40 * sx, 0.87, 0.006, 0.26, 0.002), 'trim', depth=0.0015, sink=0.004)
    P.panel('rear', rounded_rect(0.0, 0.752, 0.78, 0.012, 0.004), 'chrome', depth=0.004)
    P.panel('rear', rounded_rect(0.285, 0.545, 0.17, 0.07, 0.01), 'clear', depth=0.01)
    P.panel('rear', rounded_rect(-0.285, 0.545, 0.17, 0.07, 0.01), 'tail_red', depth=0.01)
    P.panel('rear', rounded_rect(0.0, 0.47, 0.37, 0.18, 0.01), 'plate', depth=0.01)
    P.box((0.0, 2.235, 0.255), (1.40, 0.15, 0.17), 'black', bevel=0.01)
    # one big oval exhaust on the left
    ex, ez = 0.44, 0.30
    secs = []
    for y in (2.12, 2.345):
        secs.append([(ex + 0.13 * math.cos(a), y, ez + 0.07 * math.sin(a)) for a in [2 * math.pi * k / 32 for k in range(32)]])
    P.loft(secs, 'chrome')
    P.loft([[(ex + 0.105 * math.cos(a), y, ez + 0.05 * math.sin(a)) for a in [2 * math.pi * k / 32 for k in range(32)]]
            for y in (2.2, 2.348)], 'mesh')
    # big rear wing: two uprights, the plane, end plates
    for sx in (1, -1):
        P.prism([(-1.93, 1.05), (-2.08, 1.05), (-2.17, 1.275), (-2.05, 1.275)], 0.46 * sx - 0.012, 0.46 * sx + 0.012, 'carbon')
        P.box((0.872 * sx, 2.09, 1.28), (0.012, 0.42, 0.17), 'paint', bevel=0.004)
    foil = [(-1.90, 1.28), (-1.95, 1.30), (-2.07, 1.312), (-2.27, 1.305), (-2.28, 1.297), (-2.07, 1.277), (-1.95, 1.271)]
    P.prism(foil, -0.866, 0.866, 'paint', smooth_=True)
