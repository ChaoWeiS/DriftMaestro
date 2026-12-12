"""Build a real-time car model from a spec traced off photos (side, front, rear) and write it as
assets/models/cars/<id>/model.gltf in the layout view3d.gd expects:

    Body         every fixed part, plain materials; the one named "paint" takes the car's colour
    Wheel_XX     tyre + rim, centred on its node, spinning about x (FL FR RL RR)
    Brake_XX     disc + calliper: steers with the wheel, never spins

    python3 -I tools/carbuild/build.py <id> [--render dir] [--no-export]

Coordinates while building (Blender): x across the car (+ is the car's left), y = -forward (the
nose is at -y), z up, metres, ground at z = 0. The glTF exporter turns that into the game's +z
forward. A spec (tools/carbuild/specs/<id>.py) gives the body as curves along the car's length f
(forward, metres): half width, underside, belt line (top of the doors / wings / hood edge), the
glass's top edge at the side (A/C pillar and roof side) and the centre line's top (hood, roof,
deck); the body is lofted through cross sections made from them, cut for the wheels, and the
lights, grilles, plates, wing and mirrors are added as parts on its surface.
"""
import bpy, bmesh, math, os, sys, importlib.util
import mathutils
from mathutils import Vector, Matrix
from mathutils.bvhtree import BVHTree
import numpy as np
from scipy.interpolate import PchipInterpolator

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..'))

MATS = {
    # name: (base colour (linear), metallic, roughness, emission colour, emission strength)
    'paint':      ((0.6, 0.6, 0.6), 0.0, 0.28, (0, 0, 0), 0.0),      # view3d.gd: the car's colour
    'glass':      ((0.012, 0.014, 0.018), 0.0, 0.04, (0, 0, 0), 0.0),
    'trim':       ((0.02, 0.02, 0.022), 0.0, 0.35, (0, 0, 0), 0.0),   # gloss black trim, frames
    'black':      ((0.03, 0.03, 0.033), 0.0, 0.7, (0, 0, 0), 0.0),    # matt black plastic
    'mesh':       ((0.012, 0.012, 0.014), 0.2, 0.6, (0, 0, 0), 0.0),  # grilles, intakes
    'well':       ((0.008, 0.008, 0.009), 0.0, 0.9, (0, 0, 0), 0.0),  # wheel wells
    'carbon':     ((0.025, 0.025, 0.03), 0.3, 0.3, (0, 0, 0), 0.0),
    'chrome':     ((0.8, 0.8, 0.82), 1.0, 0.15, (0, 0, 0), 0.0),
    'lamp':       ((0.35, 0.36, 0.38), 1.0, 0.25, (0, 0, 0), 0.0),    # inside a headlight
    'lens':       ((0.75, 0.78, 0.8), 0.0, 0.05, (0.9, 0.92, 1.0), 0.4),
    'drl':        ((0.9, 0.93, 1.0), 0.0, 0.1, (0.9, 0.95, 1.0), 2.5),
    'tail_red':   ((0.55, 0.01, 0.01), 0.0, 0.18, (0.9, 0.03, 0.02), 0.6),
    'tail_dark':  ((0.18, 0.005, 0.005), 0.0, 0.25, (0, 0, 0), 0.0),
    'tail_light': ((0.95, 0.15, 0.1), 0.0, 0.15, (1.0, 0.1, 0.06), 1.8),
    'amber':      ((0.95, 0.42, 0.04), 0.0, 0.2, (0.9, 0.35, 0.02), 0.8),
    'amber_dark': ((0.35, 0.12, 0.01), 0.0, 0.2, (0, 0, 0), 0.0),
    'clear':      ((0.8, 0.82, 0.84), 0.3, 0.1, (0, 0, 0), 0.0),
    'smoke':      ((0.05, 0.02, 0.02), 0.3, 0.12, (0, 0, 0), 0.0),
    'plate':      ((0.9, 0.9, 0.88), 0.0, 0.5, (0, 0, 0), 0.0),
    'tyre':       ((0.025, 0.025, 0.027), 0.0, 0.85, (0, 0, 0), 0.0),
    'disc':       ((0.3, 0.3, 0.31), 1.0, 0.45, (0, 0, 0), 0.0),
    'cabin':      ((0.07, 0.07, 0.075), 0.0, 0.9, (0, 0, 0), 0.0),
    'glass_tint': ((0.05, 0.07, 0.08), 0.0, 0.04, (0, 0, 0), 0.0),     # see-through: build.material
}
ALPHA = {'glass_tint': 0.42}


def material(name, spec_mats):
    if name in bpy.data.materials:
        return bpy.data.materials[name]
    base, metal, rough, emit, strength = spec_mats.get(name) or MATS[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = next(n for n in m.node_tree.nodes if n.type == 'BSDF_PRINCIPLED')
    b.inputs['Base Color'].default_value = (*base, 1)
    b.inputs['Metallic'].default_value = metal
    b.inputs['Roughness'].default_value = rough
    em = b.inputs.get('Emission Color') or b.inputs.get('Emission')
    em.default_value = (*emit, 1)
    b.inputs['Emission Strength'].default_value = strength
    if name in ALPHA:                     # tinted glass: blended, exported as a glTF BLEND material
        b.inputs['Alpha'].default_value = ALPHA[name]
        if hasattr(m, 'surface_render_method'):
            m.surface_render_method = 'BLENDED'
        if hasattr(m, 'blend_method'):
            m.blend_method = 'BLEND'
    return m


def curve(pts):
    pts = sorted(pts)
    xs = np.array([p[0] for p in pts], float)
    ys = np.array([p[1] for p in pts], float)
    f = PchipInterpolator(xs, ys, extrapolate=True)
    lo, hi = xs[0], xs[-1]
    return lambda x: float(f(min(max(x, lo), hi)))


def smooth(e0, e1, x):
    t = min(max((x - e0) / (e1 - e0), 0.0), 1.0)
    return t * t * (3 - 2 * t)


def lerp(a, b, t):
    return a + (b - a) * t


def catmull(pts, closed=False, n=1):
    """Pass through every point, n extra points between each pair (Catmull-Rom)."""
    out = []
    m = len(pts)
    rng = range(m) if closed else range(m - 1)
    for i in rng:
        p0 = pts[(i - 1) % m] if closed or i > 0 else pts[i]
        p1, p2 = pts[i], pts[(i + 1) % m]
        p3 = pts[(i + 2) % m] if closed or i + 2 < m else pts[(i + 1) % m]
        out.append(p1)
        for k in range(1, n + 1):
            t = k / (n + 1)
            t2, t3 = t * t, t * t * t
            out.append(tuple(0.5 * ((2 * p1[j]) + (-p0[j] + p2[j]) * t + (2 * p0[j] - 5 * p1[j] + 4 * p2[j] - p3[j]) * t2
                                    + (-p0[j] + 3 * p1[j] - 3 * p2[j] + p3[j]) * t3) for j in range(len(p1))))
    if not closed:
        out.append(pts[-1])
    return out


# ---------------------------------------------------------------------------------------------- body

BAND_T = [0.0, 0.07, 0.3, 0.55, 0.8, 0.93, 1.0]          # side glass band, bottom to top
TOP_L = [0.93, 0.82, 0.66, 0.47, 0.28, 0.12, 0.0]         # top region, pillar to centre line
# region of each half-ring control segment (from the bottom centre up)
SEG_LOWER = 7          # P0..P7: 7 segments of lower body
SEG_BAND = len(BAND_T) - 1
SEG_TOP = len(TOP_L)


class Body:
    def __init__(self, S):
        self.S = S
        self.W = curve(S['width'])
        self.ZB = curve(S['bottom'])
        self.BELT = curve(S['belt'])
        self.ZA = curve(S['pillar'])
        self.ZC = curve(S['top'])
        self.front_tip = curve(S['front_face'])     # (height, f) of the nose's face
        self.rear_tip = curve(S['rear_face'])
        self.f0, self.f1 = S['rear'], S['front']
        self.tumble = S.get('tumble', 0.10)

    def half(self, f):
        S = self.S
        w = self.W(f)
        fl = 0.0                                 # wheel arch flare: bulges the middle of the side
        for (fa, amt, reach) in S.get('flares', []):
            fl += amt * math.exp(-((f - fa) / reach) ** 4)
        zb, zbelt, zc = self.ZB(f), self.BELT(f), self.ZC(f)
        zA = max(self.ZA(f), zbelt)
        hb = zA - zbelt
        s = smooth(0.0, 0.05, hb)
        if hb > 0.01:
            zc = max(zc, zA + 0.004)
        tuck = S.get('tuck', 0.04)               # the sill tucked in under the side
        lean = S.get('lean', 0.03)               # above the character line the side leans in
        zcr = max(zbelt - S.get('crease_drop', 0.12), lerp(zb, zbelt, 0.6))
        zmid = lerp(zb, zcr, S.get('side_z', 0.55))
        low = [
            (0.0, zb),
            (w - tuck - 0.11, zb),
            (w - tuck, zb + 0.022),
            (w - tuck * 0.35 + fl * 0.6, zb + 0.10),
            (w + fl, zmid),
            (w - 0.004 + fl * 0.85, zcr),
            (w - lean + fl * 0.25, zbelt - 0.028),
            (w - lean - 0.045, zbelt),
        ]
        w = w - lean + 0.03                       # what the glass band below measures from
        sh = S.get('shoulder', 0.085)            # how far in from the belt edge the glass starts
        lb = lerp(w - 0.13 - sh * 0.5, w - sh, s)
        la = lerp(w - 0.23 - sh * 0.5, w - sh - self.tumble * min(hb / 0.33, 1.0), s)
        band = []
        for t in BAND_T[1:]:
            lat = lerp(lb, la, t) + 0.012 * math.sin(math.pi * t) * s
            band.append((lat, zbelt + 0.006 * s + t * (hb - 0.006 * s)))
        top = []
        drop = zc - zA
        for l in TOP_L:
            top.append((la * l, zc - drop * l * l))
        return low + band + top                     # 8 + 6 + 7 = 21 points

    def tip_shift(self, f, z):
        """Slope the nose and tail faces: the stations near each end follow the face's line."""
        S = self.S
        fr, rr = S['front_round'], S['rear_round']
        if f > self.f1 - fr:
            a = self.f1 - fr
            return a + (f - a) * (self.front_tip(z) - a) / (self.f1 - a)
        if f < self.f0 + rr:
            a = self.f0 + rr
            return a + (f - a) * (self.rear_tip(z) - a) / (self.f0 - a)
        return f


def stations(S):
    f0, f1 = S['rear'], S['front']
    fs = set()
    for f in np.linspace(f0 + 0.25, f1 - 0.25, int((f1 - f0 - 0.5) / 0.035)):
        fs.add(round(float(f), 4))
    # rounding at the ends: denser, slowing into the face
    for k in range(1, 16):
        t = k / 16
        fs.add(round(f1 - 0.25 * (1 - math.sin(t * math.pi / 2)) ** 1.6, 4))
        fs.add(round(f0 + 0.25 * (1 - math.sin(t * math.pi / 2)) ** 1.6, 4))
    for f in S.get('cuts', []):
        fs.add(round(f, 4))
    fs.add(f0)
    fs.add(f1)
    return sorted(fs)


def build_body(S, mats):
    B = Body(S)
    fs = stations(S)
    nref = S.get('refine', 2)
    # half rings, refined; remember which control segment each refined point starts
    rings, seg_of = [], None
    for f in fs:
        h = B.half(f)
        r = catmull(h, n=nref)
        rings.append((f, r))
        if seg_of is None:
            seg_of = [i // (nref + 1) for i in range(len(r) - 1)]
    nh = len(rings[0][1])           # points in a half ring, centre to centre
    bm = bmesh.new()
    vrows = []
    for f, r in rings:
        row = []
        # full ring: right side (x<0) from top centre down to bottom centre, then left side up
        full = [(-p[0], p[1]) for p in reversed(r)] + [(p[0], p[1]) for p in r[1:-1]]
        for (x, z) in full:
            ff = B.tip_shift(f, z)
            row.append(bm.verts.new((x, -ff, z)))
        vrows.append(row)
    nfull = len(vrows[0])
    # segment index -> region for the half ring index i (0 = bottom centre)
    def region_of(i_half):
        sg = seg_of[i_half]
        if sg < SEG_LOWER:
            return ('low', sg)
        if sg < SEG_LOWER + SEG_BAND:
            return ('band', sg - SEG_LOWER)
        return ('top', sg - SEG_LOWER - SEG_BAND)
    # full ring index k (segment from k to k+1) -> half index
    def half_index(k):
        # right side: full[0] is top centre (half nh-1), full[nh-1] is bottom centre (half 0)
        if k < nh - 1:
            return (nh - 2) - k           # segment between half (nh-1-k) and (nh-2-k)
        return k - (nh - 1)
    mat_names = ['paint', 'glass', 'trim', 'well', 'black'] + ([S['hood'][2]] if 'hood' in S else [])
    MI = {n: i for i, n in enumerate(mat_names)}
    win = S['windows']
    faces = []
    for j in range(len(vrows) - 1):
        fa, fb = rings[j][0], rings[j + 1][0]
        fm = (fa + fb) / 2
        for k in range(nfull):
            a, b = vrows[j][k], vrows[j][(k + 1) % nfull]
            c, d = vrows[j + 1][(k + 1) % nfull], vrows[j + 1][k]
            f = bm.faces.new((a, b, c, d))      # outward winding is fixed later
            hi = half_index(k) if k < nfull - 1 or True else 0
            kind, sg = region_of(min(hi, len(seg_of) - 1))
            f.material_index = MI['paint']
            hb = max(B.ZA(fm), B.BELT(fm)) - B.BELT(fm)
            if kind == 'band' and hb > 0.012:
                in_glass = sg not in (0, SEG_BAND - 1)
                if any(lo <= fm <= hi_ for lo, hi_ in win.get('side_black', [])):
                    f.material_index = MI['trim']
                elif win['side'][0] <= fm <= win['side'][1]:
                    f.material_index = MI['glass'] if in_glass else MI['trim']
            elif kind == 'top':
                for (lo, hi_, zmin) in (win['front'], win['back']):
                    if lo <= fm <= hi_:
                        f.material_index = MI['glass'] if sg > 0 else MI['trim']
            faces.append(f)
    # end caps: a fan from the middle of each end ring
    for j, sign in ((0, 1), (len(vrows) - 1, -1)):
        row = vrows[j]
        cx = Vector((0, sum(v.co.y for v in row) / nfull, sum(v.co.z for v in row) / nfull))
        c = bm.verts.new(cx)
        for k in range(nfull):
            bm.faces.new((row[k], row[(k + 1) % nfull], c))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    # glass ends at clean lines: the cowl / deck heights, and the quarter window's slanted rear edge
    for (lo, hi_, zmin) in (win['front'], win['back']):
        bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=(0, 0, zmin), plane_no=(0, 0, 1))
    for f in bm.faces:
        c = f.calc_center_median()
        fm = -c.y
        for (lo, hi_, zmin) in (win['front'], win['back']):
            if lo <= fm <= hi_ and f.material_index in (MI['glass'], MI['trim']) and c.z < zmin and abs(c.x) < 0.8 \
                    and f.normal.z > 0.2:
                f.material_index = MI['paint']
    if 'quarter_cut' in win:
        (fa, za), (fb, zb) = win['quarter_cut']          # bottom and top of the rear edge
        d = Vector((0, -(fb - fa), zb - za)).normalized()
        n = Vector((0, d.z, -d.y))                         # in the y-z plane, square to the edge
        p0 = Vector((0, -fa, za))
        bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=p0, plane_no=n)
        fwd = Vector((0, -1, 0))
        sgn = 1 if n.dot(fwd) > 0 else -1
        for f in bm.faces:
            c = f.calc_center_median()
            if f.material_index in (MI['glass'], MI['trim']) and abs(f.normal.x) > 0.5 and -c.y < win['side_black'][0][0] + 0.01 \
                    and (c - p0).dot(n) * sgn < 0:
                f.material_index = MI['paint']
    if 'hood' in S:                      # a bonnet in its own finish (carbon), out to its shut lines
        h0, h1, hm, hw = S['hood']
        for sx in (1, -1):
            bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=(sx * hw, 0, 0), plane_no=(1, 0, 0))
        for f in bm.faces:
            c = f.calc_center_median()
            if f.material_index == MI['paint'] and h0 <= -c.y <= h1 and abs(c.x) < hw and f.normal.z > 0.35 \
                    and c.z > B.BELT(-c.y) - 0.03:
                f.material_index = MI[hm]
    if 'lower' in S:                     # two-tone: below this height the body is black plastic
        zs = S['lower']
        bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=(0, 0, zs), plane_no=(0, 0, 1))
        for f in bm.faces:
            if f.material_index == MI['paint'] and f.calc_center_median().z < zs:
                f.material_index = MI['black']
    me = bpy.data.meshes.new('Body')
    bm.to_mesh(me)
    bm.free()
    for n in mat_names:
        me.materials.append(material(n, mats))
    obj = bpy.data.objects.new('Body', me)
    bpy.context.scene.collection.objects.link(obj)
    for p in me.polygons:
        p.use_smooth = True
    return obj, B


def cut_arches(body, S, mats):
    cutters = []
    for (fa, r) in ((S['axle_front'], S['arch_r']), (S['axle_rear'], S['arch_r_rear'] if 'arch_r_rear' in S else S['arch_r'])):
        for side in (1, -1):
            bm = bmesh.new()
            bmesh.ops.create_cone(bm, cap_ends=True, segments=64, radius1=r, radius2=r, depth=0.9)
            bmesh.ops.rotate(bm, verts=bm.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(math.pi / 2, 3, 'Y'))
            bmesh.ops.translate(bm, verts=bm.verts, vec=(side * (S['well_inner'] + 0.45), -fa, S['wheel_r'] + S.get('arch_up', 0.0)))
            me = bpy.data.meshes.new('cut')
            bm.to_mesh(me)
            bm.free()
            me.materials.append(material('well', mats))
            o = bpy.data.objects.new('cut', me)
            bpy.context.scene.collection.objects.link(o)
            cutters.append(o)
    for o in cutters:
        m = body.modifiers.new('arch', 'BOOLEAN')
        m.operation = 'DIFFERENCE'
        m.solver = 'EXACT'
        m.object = o
        m.material_mode = 'TRANSFER'
        bpy.context.view_layer.objects.active = body
        bpy.ops.object.modifier_apply(modifier=m.name)
        bpy.data.objects.remove(o, do_unlink=True)


# --------------------------------------------------------------------------------------------- parts

class Parts:
    """Parts collected into one bmesh, each face with a material name."""

    def __init__(self, body, mats):
        self.bm = bmesh.new()
        self.names = []
        self.mats = mats
        dg = bpy.context.evaluated_depsgraph_get()
        self.bvh = BVHTree.FromObject(body, dg)

    def mi(self, name):
        if name not in self.names:
            self.names.append(name)
        return self.names.index(name)

    def add(self, part, mat, smooth_=False):
        i = self.mi(mat)
        me = bpy.data.meshes.new('tmp')
        part.to_mesh(me)
        part.free()
        nb = len(self.bm.faces)
        self.bm.from_mesh(me)
        bpy.data.meshes.remove(me)
        self.bm.faces.ensure_lookup_table()
        for k in range(nb, len(self.bm.faces)):
            self.bm.faces[k].material_index = i       # (a mesh with no materials keeps no indices)
            self.bm.faces[k].smooth = smooth_

    def hit(self, side, x, z, y=None):
        """Body surface seen from 'front', 'rear', 'left' (+x) or 'right': (point, normal)."""
        if side == 'front':
            o, d = Vector((x, -8, z)), Vector((0, 1, 0))
        elif side == 'rear':
            o, d = Vector((x, 8, z)), Vector((0, -1, 0))
        elif side == 'left':
            o, d = Vector((3, -y, z)), Vector((-1, 0, 0))
        elif side == 'right':
            o, d = Vector((-3, -y, z)), Vector((1, 0, 0))
        elif side == 'top':
            o, d = Vector((x, -y, 5)), Vector((0, 0, -1))
        p, n, _, _ = self.bvh.ray_cast(o, d)
        if p is None:
            return None, None
        if n.dot(d) > 0:
            n = -n
        return p, n

    def panel(self, side, outline, mat, depth=0.01, sink=0.02, bulge=0.0, along=0.6, smooth_=False):
        """A flat-faced part on the body: outline in the face's (x, z) (front/rear) or (f, z)
        (left/right), each point found on the surface; the part stands 'depth' proud of it."""
        d = {'front': Vector((0, -1, 0)), 'rear': Vector((0, 1, 0)), 'left': Vector((1, 0, 0)),
             'right': Vector((-1, 0, 0)), 'top': Vector((0, 0, 1))}[side]

        def at(u, v):
            if side in ('front', 'rear'):
                return self.hit(side, u, v)
            if side == 'top':
                return self.hit(side, u, None, y=v)
            return self.hit(side, None, v, y=u)
        cu = sum(u for u, _ in outline) / len(outline)
        cv = sum(v for _, v in outline) / len(outline)
        # rings from the outline in to the middle, each point found on the surface, so the part
        # follows the body's curve instead of cutting through it
        scales = (1.0, 0.75, 0.5, 0.25)
        bm = bmesh.new()
        rings = []
        for k, sc in enumerate(scales):
            ring = []
            for (u, v) in outline:
                p, n = at(cu + (u - cu) * sc, cv + (v - cv) * sc)
                if p is None:
                    bm.free()
                    return
                nn = (n * (1 - along) + d * along).normalized()
                lift = depth + bulge * (1 - sc * sc)
                ring.append((p, nn, lift))
            rings.append(ring)
        pc, nc = at(cu, cv)
        if pc is None:
            bm.free()
            return
        nn = (nc * (1 - along) + d * along).normalized()
        m = len(outline)
        vr = [[bm.verts.new(p + nn_ * lift) for (p, nn_, lift) in ring] for ring in rings]
        inner = [bm.verts.new(p - nn_ * sink) for (p, nn_, lift) in rings[0]]
        c = bm.verts.new(pc + nn * (depth + bulge))
        for j in range(len(vr) - 1):
            for k in range(m):
                bm.faces.new((vr[j][k], vr[j][(k + 1) % m], vr[j + 1][(k + 1) % m], vr[j + 1][k]))
        for k in range(m):
            bm.faces.new((vr[-1][k], vr[-1][(k + 1) % m], c))
            bm.faces.new((inner[k], inner[(k + 1) % m], vr[0][(k + 1) % m], vr[0][k]))
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        self.add(bm, mat, smooth_)

    def box(self, centre, size, mat, rot=None, bevel=0.0):
        bm = bmesh.new()
        bmesh.ops.create_cube(bm, size=1.0)
        bmesh.ops.scale(bm, vec=size, verts=bm.verts)
        if bevel:
            bmesh.ops.bevel(bm, geom=bm.edges[:] + bm.verts[:], offset=bevel, segments=3, affect='EDGES')
        if rot:
            bmesh.ops.rotate(bm, verts=bm.verts, cent=(0, 0, 0), matrix=rot)
        bmesh.ops.translate(bm, verts=bm.verts, vec=centre)
        self.add(bm, mat, smooth_=bevel >= 0.02)

    def prism(self, profile, x0, x1, mat, smooth_=False):
        """A shape drawn in side view (f, z) and stretched across from x0 to x1."""
        bm = bmesh.new()
        a = [bm.verts.new((x0, -f, z)) for f, z in profile]
        b = [bm.verts.new((x1, -f, z)) for f, z in profile]
        m = len(profile)
        for k in range(m):
            bm.faces.new((a[k], a[(k + 1) % m], b[(k + 1) % m], b[k]))
        bm.faces.new(a)
        bm.faces.new(list(reversed(b)))
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        self.add(bm, mat, smooth_)

    def loft(self, sections, mat, smooth_=True, cap=True):
        """Rings (lists of 3D points, same count) joined into a tube, capped at the ends."""
        bm = bmesh.new()
        rows = [[bm.verts.new(p) for p in s] for s in sections]
        m = len(rows[0])
        for j in range(len(rows) - 1):
            for k in range(m):
                bm.faces.new((rows[j][k], rows[j][(k + 1) % m], rows[j + 1][(k + 1) % m], rows[j + 1][k]))
        if cap:
            bm.faces.new(rows[0])
            bm.faces.new(list(reversed(rows[-1])))
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        self.add(bm, mat, smooth_)

    def finish(self, body):
        me = body.data
        names = [m.name for m in me.materials]
        for n in self.names:
            if n not in names:
                me.materials.append(material(n, self.mats))
                names.append(n)
        remap = [names.index(n) for n in self.names]
        for f in self.bm.faces:
            f.material_index = remap[f.material_index]
        tmp = bpy.data.meshes.new('parts')
        for m in me.materials:              # the same slots as the body, before the faces go in
            tmp.materials.append(m)
        self.bm.to_mesh(tmp)
        self.bm.free()
        po = bpy.data.objects.new('parts', tmp)
        bpy.context.scene.collection.objects.link(po)
        bpy.ops.object.select_all(action='DESELECT')
        po.select_set(True)
        body.select_set(True)
        bpy.context.view_layer.objects.active = body
        bpy.ops.object.join()


def rounded_rect(cx, cz, w, h, r, n=4, skew=0.0):
    """Outline of a rounded rectangle (centre, width, height, corner radius); skew leans the top."""
    pts = []
    r = min(r, w / 2 - 1e-4, h / 2 - 1e-4)
    for (qx, qz, a0) in ((1, 1, 0), (-1, 1, 90), (-1, -1, 180), (1, -1, 270)):
        ox, oz = cx + qx * (w / 2 - r), cz + qz * (h / 2 - r)
        for k in range(n + 1):
            a = math.radians(a0 + 90 * k / n)
            x, z = ox + r * math.cos(a), oz + r * math.sin(a)
            pts.append((x + skew * (z - cz), z))
    return pts


def ellipse(cx, cz, rx, rz, n=32):
    return [(cx + rx * math.cos(2 * math.pi * k / n), cz + rz * math.sin(2 * math.pi * k / n)) for k in range(n)]


def corner(x_out, f_out, f_tip, p=2.0, x_tip=0.0, n=10, sign=1):
    """Plan-view outline of a rounded nose (sign 1) or tail (-1): full width x_out back at f_out,
    curving in to x_tip at f_tip; p 2 is an ellipse, higher is squarer, lower more pointed."""
    pts = []
    for k in range(n + 1):
        t = k / n
        f = f_out + (f_tip - f_out) * t
        x = x_tip + (x_out - x_tip) * max(1 - t ** p, 0) ** (1 / p)
        pts.append((f, x))
    return pts


def poly(*pts, n=0):
    """A closed outline through the points, rounded with n extra points between each pair."""
    return catmull(list(pts), closed=True, n=n) if n else list(pts)


# --------------------------------------------------------------------------------------------- wheels

def make_wheel(S, mats, name, x, f, left):
    W = S['wheel']
    r, wid, rim_r = S['wheel_r'], W['width'], W['rim_r']
    out = 1 if left else -1
    bm = bmesh.new()
    # tyre: revolve a rounded section about x
    sec = []
    sw = rim_r + 0.005
    hx = wid / 2
    prof = [(sw, -hx + 0.01), (r - 0.03, -hx), (r - 0.004, -hx * 0.7), (r, -hx * 0.3), (r, hx * 0.3),
            (r - 0.004, hx * 0.7), (r - 0.03, hx), (sw, hx - 0.01)]
    seg = 48
    rows = []
    for (rr, xx) in prof:
        rows.append([bm.verts.new((xx * out, rr * math.cos(2 * math.pi * k / seg), rr * math.sin(2 * math.pi * k / seg))) for k in range(seg)])
    for j in range(len(rows) - 1):
        for k in range(seg):
            bm.faces.new((rows[j][k], rows[j][(k + 1) % seg], rows[j + 1][(k + 1) % seg], rows[j + 1][k]))
    tyre_faces = list(bm.faces)
    # rim barrel (seen through the spokes) and the outer lip
    lip_x = hx * out - 0.008 * out
    face_x = lip_x - W.get('dish', 0.03) * out
    barrel = []
    for (rr, xx) in ((rim_r + 0.006, lip_x), (rim_r, lip_x - 0.012 * out), (rim_r - 0.012, lip_x - 0.012 * out),
                     (rim_r - 0.012, -hx * out + 0.02 * out), (0.05, -hx * out + 0.03 * out)):
        barrel.append([bm.verts.new((xx, rr * math.cos(2 * math.pi * k / seg), rr * math.sin(2 * math.pi * k / seg))) for k in range(seg)])
    rim_faces = []
    for j in range(len(barrel) - 1):
        for k in range(seg):
            rim_faces.append(bm.faces.new((barrel[j][k], barrel[j][(k + 1) % seg], barrel[j + 1][(k + 1) % seg], barrel[j + 1][k])))
    # spokes: n tapered bars from the hub to the barrel (twins for a split spoke design)
    n = W['spokes']
    twin = W.get('twin', 0.0)
    hub_r = W.get('hub_r', 0.07)
    spoke_faces = []
    for k in range(n):
        for tw in ((-twin, twin) if twin else (0.0,)):
            a = 2 * math.pi * k / n + tw
            wr0, wr1 = W.get('spoke_w', (0.045, 0.03))
            th = W.get('spoke_t', 0.025)
            pts = []
            for (rr, ww, dx) in ((hub_r * 0.8, wr0, 0.0), (rim_r - 0.01, wr1, W.get('dish', 0.03) * 0.8)):
                for sgn in (-1, 1):
                    c, s_ = math.cos(a), math.sin(a)
                    py, pz = rr * c - sgn * ww / 2 * s_, rr * s_ + sgn * ww / 2 * c
                    pts.append((py, pz, dx))
            sb = bmesh.new()
            vs = []
            for (py, pz, dx) in pts:
                vs.append(sb.verts.new((face_x + dx * out, py, pz)))
            for (py, pz, dx) in pts:
                vs.append(sb.verts.new((face_x + dx * out - th * out, py, pz)))
            # 0,1 hub; 2,3 rim (front); 4..7 back
            for fc in ((0, 1, 3, 2), (4, 6, 7, 5), (0, 2, 6, 4), (1, 5, 7, 3), (0, 4, 5, 1), (2, 3, 7, 6)):
                sb.faces.new([vs[i] for i in fc])
            bmesh.ops.recalc_face_normals(sb, faces=sb.faces)
            me = bpy.data.meshes.new('t')
            sb.to_mesh(me)
            sb.free()
            nb = len(bm.faces)
            bm.from_mesh(me)
            bpy.data.meshes.remove(me)
            bm.faces.ensure_lookup_table()
            spoke_faces += [bm.faces[i] for i in range(nb, len(bm.faces))]
    # hub
    hb = bmesh.new()
    bmesh.ops.create_cone(hb, cap_ends=True, segments=24, radius1=hub_r, radius2=hub_r * 0.75, depth=0.03)
    bmesh.ops.rotate(hb, verts=hb.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(math.pi / 2 * out, 3, 'Y'))
    bmesh.ops.translate(hb, verts=hb.verts, vec=(face_x + 0.0 * out, 0, 0))
    me = bpy.data.meshes.new('t')
    hb.to_mesh(me)
    hb.free()
    nb = len(bm.faces)
    bm.from_mesh(me)
    bpy.data.meshes.remove(me)
    bm.faces.ensure_lookup_table()
    hub_faces = [bm.faces[i] for i in range(nb, len(bm.faces))]
    names = ['tyre', 'rim', 'hub']
    for fc in tyre_faces:
        fc.material_index = 0
        fc.smooth = True
    for fc in rim_faces + spoke_faces:
        fc.material_index = 1
    for fc in hub_faces:
        fc.material_index = 2
    bmesh.ops.recalc_face_normals(bm, faces=tyre_faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    me.materials.append(material('tyre', mats))
    me.materials.append(material('rim', mats))
    me.materials.append(material('hub', mats))
    o = bpy.data.objects.new(name, me)
    o.location = (x, -f, r)
    bpy.context.scene.collection.objects.link(o)
    # brake: disc + calliper, its own node (steers, doesn't spin)
    bb = bmesh.new()
    dr = rim_r - 0.04
    bmesh.ops.create_cone(bb, cap_ends=True, segments=32, radius1=dr, radius2=dr, depth=0.025)
    bmesh.ops.rotate(bb, verts=bb.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(math.pi / 2, 3, 'Y'))
    bmesh.ops.translate(bb, verts=bb.verts, vec=(face_x - 0.06 * out, 0, 0))
    for fc in bb.faces:
        fc.material_index = 0
    cb = bmesh.new()
    bmesh.ops.create_cube(cb, size=1.0)
    bmesh.ops.scale(cb, vec=(0.045, 0.055, 0.11), verts=cb.verts)
    bmesh.ops.bevel(cb, geom=cb.edges[:], offset=0.01, segments=1, affect='EDGES')
    ang = math.radians(W.get('calliper_deg', 20))            # angle above the forward direction
    rc = dr - 0.03
    bmesh.ops.rotate(cb, verts=cb.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(-ang, 3, 'X'))
    bmesh.ops.translate(cb, verts=cb.verts, vec=(face_x - 0.045 * out, -rc * math.cos(ang), rc * math.sin(ang)))
    me = bpy.data.meshes.new('t')
    cb.to_mesh(me)
    cb.free()
    nb = len(bb.faces)
    bb.from_mesh(me)
    bpy.data.meshes.remove(me)
    bb.faces.ensure_lookup_table()
    for i in range(nb, len(bb.faces)):
        bb.faces[i].material_index = 1
    me = bpy.data.meshes.new('Brake_' + name[6:])
    bb.to_mesh(me)
    bb.free()
    me.materials.append(material('disc', mats))
    me.materials.append(material('calliper', mats))
    ob = bpy.data.objects.new('Brake_' + name[6:], me)
    ob.location = (x, -f, r)
    bpy.context.scene.collection.objects.link(ob)
    return o, ob


# ---------------------------------------------------------------------------------------------- main

def load_spec(car):
    p = os.path.join(HERE, 'specs', car + '.py')
    sp = importlib.util.spec_from_file_location('spec_' + car, p)
    m = importlib.util.module_from_spec(sp)
    sys.modules['carbuild'] = sys.modules[__name__]
    sp.loader.exec_module(m)
    return m


def build(car):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    mod = load_spec(car)
    S = mod.SPEC
    mats = dict(MATS)
    mats.update(S.get('materials', {}))
    body, B = build_body(S, mats)
    cut_arches(body, S, mats)
    me = body.data
    me.set_sharp_from_angle(angle=math.radians(S.get('smooth_deg', 50)))
    parts = Parts(body, mats)
    mod.parts(parts, S, B)
    parts.finish(body)
    body.data.set_sharp_from_angle(angle=math.radians(S.get('smooth_deg', 50)))
    for (key, f, x) in (('FL', S['axle_front'], S['track_front']), ('FR', S['axle_front'], -S['track_front']),
                        ('RL', S['axle_rear'], S['track_rear']), ('RR', S['axle_rear'], -S['track_rear'])):
        make_wheel(S, mats, 'Wheel_' + key, x, f, x > 0)
    tris = sum(len(p.vertices) - 2 for o in bpy.context.scene.objects if o.type == 'MESH' for p in o.data.polygons)
    print('%s: %d triangles' % (car, tris))
    return S


def export(car):
    d = os.path.join(ROOT, 'assets', 'models', 'cars', car)
    os.makedirs(d, exist_ok=True)
    path = os.path.join(d, 'model.gltf')
    for fn in os.listdir(d):           # the old model's textures and masks: this one has none
        if fn.split('.')[-1] in ('jpg', 'png', 'glb', 'bin') or fn.endswith(('.jpg.import', '.png.import', '.glb.import')):
            os.remove(os.path.join(d, fn))
    with open(os.path.join(d, 'model.json'), 'w') as fh:
        fh.write('{"built": "tools/carbuild"}\n')
    bpy.ops.object.select_all(action='DESELECT')
    for o in bpy.context.scene.objects:              # the car only: never a preview's floor, lamp, cameras
        if o.type == 'MESH' and (o.name == 'Body' or o.name.startswith(('Wheel_', 'Brake_'))):
            o.select_set(True)
    bpy.ops.export_scene.gltf(filepath=path, export_format='GLTF_SEPARATE', export_apply=True, use_selection=True,
                              export_yup=True, export_texcoords=False)
    print('saved', path)


if __name__ == '__main__':
    argv = sys.argv[1:]
    car = argv[0]
    S = build(car)
    if '--render' in argv:
        sys.path.insert(0, HERE)
        import render
        render.views(car, argv[argv.index('--render') + 1], S)
    if '--blend' in argv:
        bpy.ops.wm.save_as_mainfile(filepath='/tmp/carbuild_%s.blend' % car)
    if '--no-export' not in argv:
        export(car)
