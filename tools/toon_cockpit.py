"""Cockpit details for a car made by tools/toon_car.py: where the driver's eyes are, and the mirror
glass as parts of their own, so the game can show the view behind in them.

    python3 -I tools/toon_cockpit.py <id> [<id> ...]

Rewrites assets/models/cars/<id>/model.gltf (+ .bin) with Mirror_L / Mirror_R (and Mirror_C, the
one inside, where the model has it as its own material) split out of Body, each with UVs across
its glass (u: the driver's left to right as seen in the mirror, v: top to bottom), and adds
"cockpit" (the eye point, Godot's axes: +X left, +Y up, +Z forward) and "mirrors" (per mirror: its
centre, the way its glass faces, its width and height) to model.json. scripts/cockpit.gd shows
the view behind in that glass.

The steering wheel's place in each model was read off top-down renders of its cabin (the AE86,
R34, RX-7, Evo VI and 22B are right-hand drive, the NSX and Supra left-hand drive); the eye sits
behind it, at seat height plus a seated driver's eye height, under the roof lining (both found by
casting rays into the model).
"""
import bpy, bmesh, os, sys, json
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
BACK = {'supra': 0.66, 'rx7': 0.56}   # its wheel sits further forward of the seat
EYE_UP = 0.62            # above the seat cushion (a seated driver)
UP = {'supra': 0.71}     # its cushion is set low: the eye at the same height over the dash as the others
HEAD_ROOM = 0.10         # at least this far under the roof lining

args = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]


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
    mats = [m.name if m else '' for m in body.data.materials]

    # --- the eye
    wx, wy = WHEEL[car]
    ex, ey = wx, wy + BACK.get(car, EYE_BACK)
    hit = tree.ray_cast(Vector((ex, ey, 0.75)), Vector((0, 0, 1)))
    roof = hit[0].z if hit[0] else 1.3
    hit = tree.ray_cast(Vector((ex, ey, roof - 0.05)), Vector((0, 0, -1)))
    seat = hit[0].z if hit[0] else 0.45
    ez = min(roof - HEAD_ROOM, seat + UP.get(car, EYE_UP))
    eye = (ex, ey, ez)
    print(car, 'roof %.2f seat %.2f eye' % (roof, seat), [round(x, 3) for x in eye])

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
    allidx = set().union(*[s[1] for s in split]) if split else set()
    bm2 = bmesh.new(); bm2.from_mesh(body.data); bm2.faces.ensure_lookup_table()
    bmesh.ops.delete(bm2, geom=[f for f in bm2.faces if f.index in allidx], context='FACES')
    bm2.to_mesh(body.data); bm2.free(); bm.free()

    bpy.ops.export_scene.gltf(filepath=path, export_format='GLTF_SEPARATE', export_yup=True, export_apply=True)
    jp = os.path.join(d, 'model.json')
    j = json.load(open(jp)) if os.path.exists(jp) else {}
    j['cockpit'] = gd(eye)
    j['mirrors'] = info
    json.dump(j, open(jp, 'w'), indent=1)
    print(car, 'written')
