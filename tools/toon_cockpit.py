"""Cockpit details for a car made by tools/toon_car.py: where the driver's eyes are, and the mirror
glass as parts of their own, so the game can show the view behind in them.

    python3 -I tools/toon_cockpit.py <id> [<id> ...]

Rewrites assets/models/cars/<id>/model.gltf (+ .bin) with Mirror_L / Mirror_R (and Mirror_C, the
one inside, where the model has it as its own material) split out of Body, each with UVs across
its glass (u: the driver's left to right as seen in the mirror, v: top to bottom), and adds
"cockpit" (the eye point, Godot's axes: +X left, +Y up, +Z forward) and "mirrors" (per mirror: its
centre, the way its glass faces, its width and height) to model.json. scripts/cockpit.gd shows
the view behind in that glass.

The steering wheel is cut out as its own part too (SteeringWheel, its pivot at the wheel's centre;
"steering": {"axis": the column's direction towards the driver} in model.json), so the game can
turn it with the car's steering: found by looking from the eye towards the wheel (rays), taking
the nearest things there and fitting a disc to them (its centre, face and size), then taking the
small faces on that disc.

The steering wheel's place in each model was read off top-down renders of its cabin (the AE86,
R34, RX-7, Evo VI and 22B are right-hand drive, the NSX and Supra left-hand drive); the eye sits
behind it, at seat height plus a seated driver's eye height, under the roof lining (both found by
casting rays into the model).
"""
import bpy, bmesh, os, sys, json, math
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))

# steering wheel centre (Blender x, y: front is -y, the car's left is +x), from the cabin renders
WHEEL = {
    'ae86': (-0.34, -0.41), 'nsx': (0.375, -0.49), 'r34': (-0.375, -0.225), 'rx7': (-0.39, -0.175),
    'supra': (0.32, -0.47), 'evo6': (-0.34, -0.36), 'impreza': (-0.36, -0.30),
}
# what the mirror glass is made of in each model (the RX-7's is painted: its inset face)
GLASS = {'ae86': 'Mirrors', 'evo6': 'Mirrors', 'impreza': 'Mirrors', 'r34': 'Chrome', 'supra': 'Chrome',
         'nsx': 'Black', 'rx7': 'paint'}
EYE_BACK = 0.50          # eyes this far behind the wheel's centre
# where the steering wheel is along the car, to aim the search (the Supra's sits further back than
# its seat's place in the top view suggested: found without)
WHEEL_Y = {'ae86': -0.41, 'nsx': -0.49, 'r34': -0.225, 'rx7': -0.175, 'supra': None, 'evo6': -0.36, 'impreza': -0.30}
BACK = {'supra': 0.66, 'rx7': 0.56}   # its wheel sits further forward of the seat
EYE_UP = 0.74            # above the seat cushion (a seated driver, sat up to see the road over the dash)
UP = {'supra': 0.83}
FIT_UP = {'supra': 0.71}
RIM = {'ae86': 0.07}
RIM_AREA = {'ae86': 0.015}  # and its rim is a few big faces     # its rim stands further out from what the search sees (its spokes)     # its cushion is set low: the eye at the same height over the dash as the others
HEAD_ROOM = 0.05         # at least this far under the roof lining
# The eye's height as used in the game, which leans the driver 0.2 m forward (view3d.gd COCKPIT_LEAN),
# where most roofs slope down: the lowest height that sees the road from 14 deg below level through
# the windscreen, plus 3 cm, but at least 8 cm under the roof there (rays cast from the leant-in eye).
EYE_Z = {'ae86': 1.10, 'nsx': 0.95, 'r34': 1.17, 'rx7': 1.05, 'supra': 1.07, 'evo6': 1.19, 'impreza': 1.16}

args = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]


def fit_inside_mirror(tree, bm, mats, guess):
    """The inside mirror's face, measured: rays straight forward from the driver's side on a 5 mm
    grid round the first guess; the face is the patch of hits around the middle that lies in one
    plane (one material, each hit within 1 cm of its neighbour's depth), starting from the hit
    nearest the driver. The quad goes over that patch, inset a
    little so the housing's rim still shows round the glass."""
    lo, hi = guess
    cx, cz, cy = (lo.x + hi.x) / 2, (lo.z + hi.z) / 2, (lo.y + hi.y) / 2
    step = 0.005
    nx, nz = int(0.45 / step), int(0.24 / step)
    grid = {}
    for i in range(-nx // 2, nx // 2 + 1):
        for k in range(-nz // 2, nz // 2 + 1):
            o = Vector((cx + i * step, cy + 0.35, cz + k * step))
            hit = tree.ray_cast(o, Vector((0, -1, 0)), 0.5)
            if hit[0] is None or abs(hit[0].y - cy) > 0.08 or hit[1].y < 0.3:
                continue
            if 'glass' in mats[bm.faces[hit[2]].material_index].lower():
                continue
            grid[(i, k)] = (hit[0].y, bm.faces[hit[2]].material_index)
    if not grid:
        return guess
    start = min(grid, key=lambda q: q[0] ** 2 + q[1] ** 2)     # the hit nearest the middle
    seen = {start}; todo = [start]
    while todo:
        q = todo.pop()
        for d in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            r = (q[0] + d[0], q[1] + d[1])
            # one material, one surface (the face, not the housing's sides or what's behind)
            if r in grid and r not in seen and grid[r][1] == grid[q][1] and abs(grid[r][0] - grid[q][0]) < 0.01:
                seen.add(r); todo.append(r)
    xs = [cx + q[0] * step for q in seen]; zs = [cz + q[1] * step for q in seen]
    if len(seen) < 20 or max(xs) - min(xs) > 0.4 or max(zs) - min(zs) > 0.2:
        return guess
    ins = 0.08 * min(max(xs) - min(xs), max(zs) - min(zs))
    # the face's plane (most mirrors are turned towards the driver): depth = a + b x + c z
    A = np.array([[1.0, cx + q[0] * step, cz + q[1] * step] for q in seen])
    plane = np.linalg.lstsq(A, np.array([grid[q][0] for q in seen]), rcond=None)[0]
    print('  inside mirror face: %d cells, %.3f x %.3f m, turned %.0f deg' % (len(seen), max(xs) - min(xs),
          max(zs) - min(zs), math.degrees(math.atan(plane[1]))))
    y = max(grid[q][0] for q in seen)
    return (Vector((min(xs) + ins, y - 0.01, min(zs) + ins)), Vector((max(xs) - ins, y, max(zs) - ins)), plane)


def gd(v):
    """Blender (x, y, z) -> Godot (x, y, z): the model's front (-y) is Godot's +Z."""
    return [round(v[0], 4), round(v[2], 4), round(-v[1], 4)]


for car in args:
    d = os.path.join(ROOT, 'assets', 'models', 'cars', car)
    path = os.path.join(d, 'model.gltf')
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=path)
    sc = bpy.context.scene
    body = sc.objects['Body']
    if any(o.name.startswith('Mirror_') for o in sc.objects):
        print(car, 'already done'); continue
    bm = bmesh.new(); bm.from_mesh(body.data); bm.transform(body.matrix_world); bm.normal_update()
    tree = BVHTree.FromBMesh(bm)
    bm.faces.ensure_lookup_table()
    mats = [m.name if m else '' for m in body.data.materials]

    # --- the eye
    wx, wy = WHEEL[car]
    ex, ey = wx, wy + BACK.get(car, EYE_BACK)
    hit = tree.ray_cast(Vector((ex, ey, 0.75)), Vector((0, 0, 1)))
    roof = hit[0].z if hit[0] else 1.3
    hit = tree.ray_cast(Vector((ex, ey, roof - 0.05)), Vector((0, 0, -1)))
    seat = hit[0].z if hit[0] else 0.45
    ez = EYE_Z.get(car, min(roof - HEAD_ROOM, seat + UP.get(car, EYE_UP)))
    # where the steering wheel search looks from: a lower, seated eye (from up high the pillars and
    # dash crowd in front of the wheel)
    fz = min(roof - 0.10, seat + FIT_UP.get(car, 0.62))
    eye = (ex, ey, ez)
    print(car, 'roof %.2f seat %.2f eye' % (roof, seat), [round(x, 3) for x in eye])

    # --- the steering wheel: rays from the eye over the area in front and below, the nearest hits
    #     around the wheel's place, a disc fitted to them (refitted to the points close to it)
    hits = []
    for yaw in np.arange(-40, 40.1, 0.7):
        for pit in np.arange(-70, 0, 0.7):
            yr, pr = math.radians(yaw), math.radians(pit)
            dv = Vector((math.sin(yr) * math.cos(pr), -math.cos(yr) * math.cos(pr), math.sin(pr)))
            loc, nrm, idx, dist = tree.ray_cast(Vector((ex, ey, fz)), dv, 1.2)
            if loc is None or mats[bm.faces[idx].material_index] in ('glass_tint', 'paint'):
                continue
            hits.append((loc.x, loc.y, loc.z, dist))
    H = np.array(hits)
    ok = (np.abs(H[:, 0] - ex) < 0.25) & (H[:, 2] < fz - 0.05) & (H[:, 2] > fz - 0.75) & (H[:, 1] < ey - 0.15)
    if WHEEL_Y.get(car) is not None:
        ok &= np.abs(H[:, 1] - WHEEL_Y[car]) < 0.16
    S_ = H[ok]
    S_ = S_[S_[:, 3] < np.percentile(S_[:, 3], 2) + 0.12][:, :3]
    wc = S_.mean(0); wn = np.array([0, 0.85, 0.5]); wn /= np.linalg.norm(wn)
    for _ in range(6):
        v = S_ - wc; a = v @ wn; rad = np.linalg.norm(v - np.outer(a, wn), axis=1)
        Q = S_[(rad < 0.24) & (np.abs(a) < 0.05)]
        wc = Q.mean(0)
        wn = np.linalg.svd(Q - wc)[2][2]
        if wn[1] < 0:
            wn = -wn                      # towards the driver
    v = S_ - wc; a = v @ wn; rad = np.linalg.norm(v - np.outer(a, wn), axis=1)
    wr = float(min(np.percentile(rad[(rad < 0.24) & (np.abs(a) < 0.05)], 97), 0.23))
    # take the small faces on that disc; then its turning centre and axis from the wheel itself
    # (the rays see more of its top than its bottom, so their middle sits high): its column is the
    # direction it's thinnest in, its centre the middle of its extent across that; and again from
    # there (the first disc can sit tilted on a wheel with a big hub)
    for _pass in range(3):
        wheel_faces = set()
        for f in bm.faces:
            if mats[f.material_index] in ('glass_tint', 'paint') or f.calc_area() > RIM_AREA.get(car, 0.004):
                continue
            v = np.array(f.calc_center_median()) - wc; a = v @ wn; rad = np.linalg.norm(v - a * wn)
            if rad < wr + RIM.get(car, 0.03) and -0.05 < a < 0.06 and (a > -0.025 or rad < 0.4 * wr):
                wheel_faces.add(f.index)
        # drop long faces that only start on the wheel (a dash edge running past it)
        wheel_faces = {i for i in wheel_faces
                       if max(np.linalg.norm(np.array(v.co) - wc) for v in bm.faces[i].verts) < wr + 0.07}
        if not wheel_faces:
            break
        V = np.array(list({tuple(v.co) for i in wheel_faces for v in bm.faces[i].verts}))
        c0 = V.mean(0)
        axes = np.linalg.svd(V - c0)[2]
        wn = axes[2] if axes[2][1] > 0 else -axes[2]
        u_, v_ = axes[0], axes[1]
        pu, pv = (V - c0) @ u_, (V - c0) @ v_
        wc = c0 + u_ * (pu.max() + pu.min()) / 2 + v_ * (pv.max() + pv.min()) / 2
    print(car, 'steering wheel', np.round(wc, 3), 'axis', np.round(wn, 3), 'r %.3f' % wr, len(wheel_faces), 'faces')

    # --- the mirror glass: rear-facing faces of the given material out on the mirror heads
    #     (and inside, above the windscreen, for the one in the cabin)
    groups = {'L': [], 'R': [], 'C': []}
    for f in bm.faces:
        m = mats[f.material_index]
        c = f.calc_center_median(); n = f.normal
        if n.y < 0.45:
            continue
        if m == GLASS[car] and abs(c.x) > 0.72 and -0.9 < c.y < -0.1 and 0.6 < c.z < 1.3:
            groups['L' if c.x > 0 else 'R'].append(f)
        elif m == 'Mirrors' and abs(c.x) < 0.15 and -0.6 < c.y < 0.1 and c.z > 0.95:
            groups['C'].append(f)          # the one inside (only the models that made its glass a part)
    if GLASS[car] == 'paint':
        # painted glass: the housing's rim faces backwards too; the glass is the flat inset behind it
        for k in ('L', 'R'):
            fs = groups[k]
            if not fs:
                continue
            back = max(f.calc_center_median().y for f in fs)
            groups[k] = [f for f in fs if f.normal.y > 0.85 and f.calc_center_median().y < back - 0.004]
    # most models don't make the inside mirror's glass a material of its own: find its face (the
    # flat side towards the driver of the dark block under the roof, middle of the windscreen) and
    # lay a glass quad just in front of it
    quad_c = None
    if not groups['C']:
        cand = []
        for f in bm.faces:
            c = f.calc_center_median(); n = f.normal
            if mats[f.material_index] in ('Black', 'Chrome', 'Interior') and n.y > 0.6 \
                    and abs(c.x) < 0.25 and -1.0 < c.y < 0.1 and c.z > 0.85 and c.z > roof - 0.35:
                cand.append(f)
        # its face: the biggest group of faces of one material in one plane (2 cm slices across
        # the car) that is the size of a mirror
        slices = {}
        for f in cand:
            slices.setdefault((f.material_index, round(f.calc_center_median().y * 50)), []).append(f)
        for fs in sorted(slices.values(), key=lambda fs: -sum(f.calc_area() for f in fs)):
            if sum(f.calc_area() for f in fs) < 0.0025:
                break
            pts = [v.co for f in fs for v in f.verts]
            lo = Vector([min(p[i] for p in pts) for i in range(3)]); hi = Vector([max(p[i] for p in pts) for i in range(3)])
            if 0.08 < hi.x - lo.x < 0.45 and 0.02 < hi.z - lo.z < 0.15:
                # widen it to the whole mirror: the faces round it in the same plane and height
                same = [f for f in cand if abs(f.calc_center_median().y - (lo.y + hi.y) / 2) < 0.03
                        and lo.z - 0.01 < f.calc_center_median().z < hi.z + 0.01]
                xs_ = [v.co.x for f in same for v in f.verts]
                if xs_ and max(xs_) - min(xs_) < 0.32:
                    lo.x, hi.x = min(lo.x, min(xs_)), max(hi.x, max(xs_))
                quad_c = (lo, hi)
                break
    if quad_c:
        quad_c = fit_inside_mirror(tree, bm, mats, quad_c)
    info = {}
    split = []
    for k, fs in groups.items():
        if not fs:
            continue
        pts = [v.co for f in fs for v in f.verts]
        lo = Vector([min(p[i] for p in pts) for i in range(3)]); hi = Vector([max(p[i] for p in pts) for i in range(3)])
        nrm = sum((f.normal * f.calc_area() for f in fs), Vector()).normalized()
        info[k] = {'centre': gd((lo + hi) / 2), 'normal': gd(nrm), 'size': [round(hi.x - lo.x, 3), round(hi.z - lo.z, 3)]}
        split.append((k, {f.index for f in fs}, lo, hi))
        print(car, 'mirror', k, len(fs), 'faces', info[k])

    if quad_c:
        lo, hi = quad_c[0], quad_c[1]
        pl = quad_c[2] if len(quad_c) > 2 else (hi.y, 0.0, 0.0)
        yy = lambda x, z: float(pl[0] + pl[1] * x + pl[2] * z) + 0.004     # on the face, just proud of it
        me = bpy.data.meshes.new('Mirror_C')
        me.from_pydata([(x, yy(x, z), z) for x, z in ((hi.x, lo.z), (lo.x, lo.z), (lo.x, hi.z), (hi.x, hi.z))],
                       [], [(0, 1, 2, 3)])
        uvl = me.uv_layers.new()
        for li, uv in enumerate([(0, 0), (1, 0), (1, 1), (0, 1)]):
            uvl.data[li].uv = uv
        me.update()
        mid_ = Vector(((lo.x + hi.x) / 2, yy((lo.x + hi.x) / 2, (lo.z + hi.z) / 2), (lo.z + hi.z) / 2))
        info['C'] = {'centre': gd(mid_), 'normal': gd(Vector((-pl[1], 1.0, -pl[2])).normalized()),
                     'size': [round(hi.x - lo.x, 3), round(hi.z - lo.z, 3)]}
        print(car, 'mirror C (quad)', info['C'])
        mq = bpy.data.materials.new('mirror_glass'); mq.use_nodes = True
        me.materials.append(mq)
        sc.collection.objects.link(bpy.data.objects.new('Mirror_C', me))

    # --- cut the glass out of Body into its own parts, UVs across the glass
    for k, idx, lo, hi in split:
        nb = bmesh.new(); nb.from_mesh(body.data); nb.transform(body.matrix_world)
        nb.faces.ensure_lookup_table()
        bmesh.ops.delete(nb, geom=[f for f in nb.faces if f.index not in idx], context='FACES')
        uv = nb.loops.layers.uv.verify()
        for f in nb.faces:
            for l in f.loops:
                # seen in the mirror, the driver's left is on the right: u runs from +x to -x
                l[uv].uv = ((hi.x - l.vert.co.x) / max(hi.x - lo.x, 1e-4), (l.vert.co.z - lo.z) / max(hi.z - lo.z, 1e-4))
        me = bpy.data.meshes.new('Mirror_' + k)
        nb.to_mesh(me); nb.free()
        m = bpy.data.materials.new('mirror_glass')
        m.use_nodes = True
        m.node_tree.nodes['Principled BSDF'].inputs['Base Color'].default_value = (0.55, 0.6, 0.65, 1)
        m.node_tree.nodes['Principled BSDF'].inputs['Metallic'].default_value = 1.0
        m.node_tree.nodes['Principled BSDF'].inputs['Roughness'].default_value = 0.05
        me.materials.append(m)
        o = bpy.data.objects.new('Mirror_' + k, me)
        sc.collection.objects.link(o)
    if wheel_faces:
        nb = bmesh.new(); nb.from_mesh(body.data); nb.transform(body.matrix_world)
        nb.faces.ensure_lookup_table()
        bmesh.ops.delete(nb, geom=[f for f in nb.faces if f.index not in wheel_faces], context='FACES')
        bmesh.ops.translate(nb, verts=nb.verts, vec=Vector(-wc))
        me = bpy.data.meshes.new('SteeringWheel')
        nb.to_mesh(me); nb.free()
        for m in body.data.materials:
            me.materials.append(m)
        o = bpy.data.objects.new('SteeringWheel', me)
        o.location = Vector(wc)
        sc.collection.objects.link(o)
    allidx = set().union(*[s[1] for s in split]) if split else set()
    allidx |= wheel_faces
    bm2 = bmesh.new(); bm2.from_mesh(body.data); bm2.faces.ensure_lookup_table()
    bmesh.ops.delete(bm2, geom=[f for f in bm2.faces if f.index in allidx], context='FACES')
    bm2.to_mesh(body.data); bm2.free(); bm.free()

    bpy.ops.export_scene.gltf(filepath=path, export_format='GLTF_SEPARATE', export_yup=True, export_apply=True)
    jp = os.path.join(d, 'model.json')
    j = json.load(open(jp)) if os.path.exists(jp) else {}
    j['cockpit'] = gd(eye)
    j['mirrors'] = info
    if wheel_faces:
        j['steering'] = {'axis': gd(wn), 'radius': round(wr, 3)}
    json.dump(j, open(jp, 'w'), indent=1)
    print(car, 'written')
