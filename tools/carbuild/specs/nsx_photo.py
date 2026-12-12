"""Honda NSX (NA1, NSX-R wheels and spoiler) built straight from the owner's photos (photohull.py).
Real size 4.43 x 1.81 x 1.17 m, wheelbase 2.53. The side photo shows the car's left side, nose
to the left (dir -1). Front / rear placed by the dealer plate (0.33 m) and lip / roof heights.
Red paint: the paint mask is by hue."""
import math, os
from carbuild import corner
import numpy as np

UP = '/mnt/user-data/uploads/'



# the near rear fin's top, traced on the side photo (the owner's yellow line: x 63-378,
# y 160-185 in bae0744e), put through the side camera at the fin (|X| 0.75): (F, Z)
FIN_TOP = [(-2.032, 0.887), (-1.928, 0.881), (-1.764, 0.867), (-1.617, 0.848), (-1.482, 0.825),
           (-1.363, 0.819), (-1.143, 0.817)]


def fin_top(F):
    f, z = zip(*FIN_TOP)
    return np.interp(F, f, z, left=z[0], right=z[-1])


def _fin_limit(X, F, Z, x0=0.56, x1=0.66, f_end=-1.10):
    """How far a point sits above the fin line, faded in across |X| x0-x1 (the band between the
    fins keeps the silhouette's height) and only behind f_end."""
    w = np.clip((np.abs(X) - x0) / (x1 - x0), 0, 1) * (F < f_end)
    return w, fin_top(F)


def _old_fins(Q):
    # the old model's rear fins brought down onto the traced fin line
    X, F, Z = Q[:, 0], Q[:, 1], Q[:, 2]
    w, zt = _fin_limit(X, F, Z)
    Q = Q.copy()
    Q[:, 2] = np.where(Z > zt, Z - (Z - zt) * w, Z)
    return Q


def _rear_cut(X, F, Z):
    """The old model's back (behind the rear wheel arches): cut away, modelled in parts()."""
    return F < -1.55


SPEC = {
    'base_cut': _rear_cut,
    'base_edit': _old_fins,
    'base_cut_planes': [((0, 1.55, 0), (0, 1, 0))],
    # the back traced from the grey car's photos: its outline in the side and rear photos carved
    # out of a block (no guessed shapes), the tunnel under the spoiler cut through, the photos
    # baked on. Cameras from the photos themselves: side - wheelbase 2.53 m = 910 px (axles at
    # x 338 / 1248), ground y 478; rear - the 330 mm plate = 188 px at the tail, the tyres' outer
    # edges (1.81 m) = 923 px 0.78 m further on: 7.2 m away, k 4068; the band's top (0.878 m) at
    # y 137 and the tyre bottoms at y 590 give the camera height.
    'base_back': {
        'photos': {
            'side': {'file': UP + 'bae0744e-image.png',
                     'cam': {'kind': 'side', 'dir': 1, 'D': 10.0, 'F': 0.009, 'Z': 0.633, 'kx': 3276.0, 'ky': 3276.0,
                             'cu': 786.0, 'cv': 250.0},
                     },
            'rear': {'file': UP + '792c9daf-image.png',
                     'cam': {'kind': 'rear', 'D': 9.21, 'Z': 0.779, 'k': 4068.0, 'cu': 546.5, 'cv': 192.9}},
        },
        'half_width': 0.95, 'f_min': -2.3, 'f_join': -1.55,
        # the plan outline traced earlier (red car's photos, its tail at F -2.215) moved onto this
        # car's tail (side photo: the bumper's back at x 22, F -2.113)
        'plan_shift': 0.10, 'z_min': 0.22, 'z_max': 1.15, 'blend': 0.15,
        # the opening under the spoiler, traced: rear photo x 240-853, y 148-192 (band underside to
        # the lip) at the tail; side photo: the near fin's flat top ends at x 195 (F -1.632)
        'tunnel': {'x': 0.5425, 'z0': 0.781, 'z1': 0.858, 'f_front': -1.632},
        'fin_limit': _fin_limit,
        'bake_with_these': True,
        'paint': {'paint_luma_range': (0.30, 1.01), 'paint_sat': 0.3},
    },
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
    'wheel_r': 0.287,                    # the grey car's side photo: 103 px at 360 px/m
    'wheel': {'width': 0.235, 'rim_r': 0.218, 'spokes': 7, 'spoke_w': (0.045, 0.034), 'spoke_t': 0.028,
              'dish': 0.035, 'hub_r': 0.06, 'calliper_deg': 20},
    'materials': {
        'rim': ((0.55, 0.56, 0.58), 0.9, 0.28, (0, 0, 0), 0.0),       # silver 7-spoke, as photographed
        'hub': ((0.08, 0.08, 0.09), 0.9, 0.35, (0, 0, 0), 0.0),
        'calliper': ((0.15, 0.15, 0.16), 0.6, 0.4, (0, 0, 0), 0.0),
    },
    'paint_hsv': ((170, 10), 120, 95),         # (the dark red tail lights stay red)
    'patches': {'paint': (200, 14, 18), 'black': (12, 12, 14), 'glass': (18, 20, 24)},
    # the black canopy roof and the glass engine cover behind it
    'rules': lambda X, F, Z, nX, nF, nZ: {'black': (((Z > 0.98) & (F < 0.32) & (F > -1.85)) | ((Z > 1.08) & (F < 0.62))) & (nZ > 0.12) & (np.abs(X) < 0.72)},
}


def _ring(f, wb, wt, zb, zt, r, rb=0.02, n=5):
    """A cross-section of the back at F = f: sides from wb (bottom) to wt (top), top corners of
    radius r, bottom corners rb. Same point count for every ring."""
    pts = []
    def side(z):
        return wb + (wt - wb) * (z - zb) / max(zt - zb, 1e-6)
    for k in range(n + 1):                                  # bottom right corner
        a = -math.pi / 2 + math.pi / 2 * k / n
        pts.append((side(zb + rb) - rb + rb * math.cos(a), zb + rb + rb * math.sin(a)))
    for k in range(n + 1):                                  # top right corner
        a = math.pi / 2 * k / n
        pts.append((wt - r + r * math.cos(a), zt - r + r * math.sin(a)))
    half = pts[:]
    left = [(-x, z) for x, z in reversed(half)]
    ring = half + left
    return [(x, -f, z) for x, z in ring]


def _cut(bm, cutter):
    """bm minus cutter (both bmesh), Blender's exact boolean."""
    import bpy
    me, ce = bpy.data.meshes.new('a'), bpy.data.meshes.new('c')
    bm.to_mesh(me); cutter.to_mesh(ce); cutter.free()
    ob, co = bpy.data.objects.new('a', me), bpy.data.objects.new('c', ce)
    bpy.context.scene.collection.objects.link(ob); bpy.context.scene.collection.objects.link(co)
    md = ob.modifiers.new('b', 'BOOLEAN'); md.operation, md.object, md.solver = 'DIFFERENCE', co, 'EXACT'
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.modifier_apply(modifier=md.name)
    import bmesh
    out = bmesh.new(); out.from_mesh(ob.data)
    bpy.data.objects.remove(ob); bpy.data.objects.remove(co)
    return out


def _loft_bm(sections):
    import bmesh
    bm = bmesh.new()
    rows = [[bm.verts.new(p) for p in s] for s in sections]
    m = len(rows[0])
    for j in range(len(rows) - 1):
        for k in range(m):
            bm.faces.new((rows[j][k], rows[j][(k + 1) % m], rows[j + 1][(k + 1) % m], rows[j + 1][k]))
    bm.faces.new(rows[0]); bm.faces.new(list(reversed(rows[-1])))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def _nsx_back(P):
    """The NSX's back, modelled by hand from the grey car's photos (side bae0744e: wheelbase
    2.53 m = 910 px, ground y 478; rear 792c9daf: the 330 mm plate = 188 px, the top at 0.88 m):
      top flat at 0.883 m back to the tail face at F -2.01 (0.78 m behind the rear axle), level
      with the rear wings; under its 2 cm band an open slot +-0.551 m, 0.784-0.855 m, ends round;
      the light bar 0.657-0.775 across, corner lamps to +-0.72 wrapping up to the band; the bumper
      below, its back 0.10 m further out (F -2.11), its top sloping down to 0.57 m, bottom 0.364 m;
      the plate low on it; black below with the quad exhausts at +-0.47 / +-0.54, 0.29 m."""
    import bmesh
    from mathutils import Matrix
    # upper body: F -1.60 (joins the old sides) to the tail face
    up = [(-1.56, 0.875, 0.80, 0.895, 0.20), (-1.60, 0.87, 0.80, 0.892, 0.20), (-1.70, 0.86, 0.79, 0.886, 0.18), (-1.80, 0.84, 0.78, 0.883, 0.16),
          (-1.90, 0.81, 0.76, 0.883, 0.14), (-1.96, 0.775, 0.735, 0.883, 0.13), (-2.005, 0.74, 0.705, 0.883, 0.12)]
    bm = _loft_bm([_ring(f, wb, wt, 0.60, zt, r) for f, wb, wt, zt, r in up])
    # the slot: a long opening with round ends, 25 cm deep
    z0, z1, hx = 0.784, 0.855, 0.551
    rr, zc = (z1 - z0) / 2, (z0 + z1) / 2
    out = []
    for k in range(9):
        a = -math.pi / 2 + math.pi * k / 8
        out.append((hx - rr + rr * math.cos(a), zc + rr * math.sin(a)))
    for k in range(9):
        a = math.pi / 2 + math.pi * k / 8
        out.append((-hx + rr + rr * math.cos(a), zc + rr * math.sin(a)))
    cutter = _loft_bm([[(x, 1.75, z) for x, z in out], [(x, 2.4, z) for x, z in out]])
    bm = _cut(bm, cutter)
    P.add(bm, 'paint', smooth_=True)
    # the slot's inside, dark
    P.box((0, 1.76, zc), (2 * hx, 0.01, z1 - z0 + 0.01), 'black')
    P.box((0, 1.88, z0 + 0.002), (2 * hx - 0.04, 0.25, 0.004), 'black')
    P.box((0, 1.88, z1 - 0.002), (2 * hx - 0.04, 0.25, 0.004), 'black')
    # lights on the tail face (F -2.005 -> y 2.005), as the photo has them: one dark red lens
    # right across under the slot, the pale reversing lamps either side of the red centre panel,
    # and the corner lamps filling each corner from the slot's end up to the band, following the
    # round corner (bright red over amber)
    y = 2.009
    P.box((0, y, 0.716), (2 * hx + 0.02, 0.008, 0.118), 'tail_dark')
    P.box((0, y + 0.001, 0.716), (0.21, 0.008, 0.112), 'tail_dark')           # centre panel (the H)
    for xe in (-0.107, 0.107):
        P.box((xe, y + 0.002, 0.716), (0.006, 0.006, 0.112), 'chrome')        # its edges
    P.box((0, y + 0.002, 0.722), (0.05, 0.004, 0.035), 'chrome')
    for sx in (1, -1):
        P.box((0.162 * sx, y + 0.001, 0.718), (0.085, 0.008, 0.075), 'clear')    # reversing lamps (pale)
        wt, zt, rc = 0.705, 0.883, 0.12
        cx, cz = wt - rc, zt - rc
        outline = [(hx + 0.004, 0.657), (hx + 0.004, zt - 0.03)]
        for k in range(9):
            a = math.pi / 2 - math.pi / 2 * k / 8
            outline.append((cx + (rc - 0.012) * math.cos(a), cz + (rc - 0.012) * math.sin(a)))
        outline.append((wt - 0.012, 0.657))
        for mat, lo, hi in (('tail_red', 0.74, 1.0), ('amber_dark', 0.0, 0.74)):
            pts = []
            for x, z in outline:
                pts.append((x, min(max(z, lo), hi)))
            bm2 = bmesh.new()
            vs = [bm2.verts.new((x * sx, y + 0.001, z)) for x, z in pts]
            vs2 = [bm2.verts.new((x * sx, y - 0.006, z)) for x, z in pts]
            try:
                bm2.faces.new(vs if sx > 0 else list(reversed(vs)))
                bm2.faces.new(list(reversed(vs2)) if sx > 0 else vs2)
            except ValueError:
                pass
            bmesh.ops.remove_doubles(bm2, verts=bm2.verts, dist=1e-4)
            bmesh.ops.recalc_face_normals(bm2, faces=bm2.faces)
            P.add(bm2, mat)
    P.box((0, y + 0.001, 0.7795), (2 * hx, 0.008, 0.008), 'chrome')            # the lip under the slot
    # bumper: its back 0.10 m further out, top sloping down from the light bar
    bp = [(-1.56, 0.878, 0.66, 0.05), (-1.60, 0.875, 0.66, 0.05), (-1.75, 0.87, 0.66, 0.05), (-1.90, 0.85, 0.66, 0.05), (-2.0, 0.83, 0.66, 0.05),
          (-2.06, 0.81, 0.615, 0.05), (-2.10, 0.78, 0.58, 0.05), (-2.115, 0.74, 0.565, 0.04)]
    P.add(_loft_bm([_ring(f, w, w - 0.012, 0.364, zt, r, rb=0.05) for f, w, zt, r in bp]), 'paint', smooth_=True)
    # the plate, low on the bumper (330 x 165 mm)
    P.box((0, 2.12, 0.418), (0.33, 0.012, 0.165), 'trim')
    # below: black, with the lower corner pieces in body colour and the quad exhausts
    P.box((0, 1.92, 0.29), (1.48, 0.34, 0.15), 'black')
    for sx in (1, -1):
        P.box((0.70 * sx, 2.02, 0.325), (0.20, 0.16, 0.11), 'paint', bevel=0.02)
        for x in (0.47, 0.537):
            t = bmesh.new()
            bmesh.ops.create_cone(t, cap_ends=True, segments=16, radius1=0.03, radius2=0.03, depth=0.24)
            bmesh.ops.rotate(t, verts=t.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(math.pi / 2, 3, 'X'))
            bmesh.ops.translate(t, verts=t.verts, vec=(x * sx, 2.02, 0.289))
            P.add(t, 'chrome', smooth_=True)
            P.box((x * sx, 2.141, 0.289), (0.04, 0.004, 0.04), 'black')


def parts(P, S):
    if S.get('base_model'):
        return                                  # the back is traced (base_back)
    for sx in (1, -1):
        # door mirrors in body colour, where the side (F 0.52, Z 0.80) and front photos have them
        P.box((0.93 * sx, -0.52, 0.81), (0.15, 0.10, 0.12), 'paint', bevel=0.035)
        P.box((0.84 * sx, -0.55, 0.78), (0.07, 0.05, 0.035), 'black')


# the old model is fitted to the grey car's photos (the ones the back is traced from)
SPEC['fit_photos'] = SPEC['base_back']['photos']
# and pulled onto those photos' outlines all round, not just at the back
SPEC['photo_weight'] = lambda F: np.ones_like(F)
# the rear side window traced on the grey car's side photo: its bottom edge runs straight from
# (361, 170) to (537, 186), up the B pillar to (617, 86) - where the old model had opaque panel
SPEC['glass_extra'] = [(SPEC['base_back']['photos']['side']['cam'], [[(361, 170), (617, 86), (537, 186)]])]
