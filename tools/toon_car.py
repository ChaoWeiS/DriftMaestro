"""Bring one of LePoint_BAT's "TOON Japan" Sketchfab cars (CC BY 4.0) into the game's convention.

    python3 -I tools/toon_car.py <model.glb> <id> <length_m>

The source models are flat-coloured (no textures), with materials named Paint, Windows, Tire, Rims,
Disk, Caliper... and the wheels grouped under empties named "Front Left Wheel", "Front Right Wheel"
and "Rear Wheel(s)" (both rear wheels in one group). This script:
  - turns the car so its front faces Blender -Y, up +Z, and scales it uniformly to <length_m>
    (the real car's length; the toon proportions are kept), standing on z = 0 and centred on its
    length and width (as the other models)
  - makes Body (everything that isn't a wheel), Wheel_FL/FR/RL/RR (tyre, rim, disc: they spin) and
    Brake_FL/FR/RL/RR (callipers: steer, don't spin), each wheel's pivot at its centre
  - renames Paint to "paint" (view3d.gd paints it in the player's colour) and Windows to
    "glass_tint" (the game's light see-through tint)
Writes assets/models/cars/<id>/model.gltf (+ .bin) and model.json, replacing what was there.
"""
import bpy, bmesh, math, os, sys, json, shutil
from mathutils import Vector, Matrix

args = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
src, car, length = args[0], args[1], float(args[2])
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
sys.path.insert(0, os.path.join(ROOT, 'tools', 'carbuild'))
import build                                                  # the game's material set

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src)
sc = bpy.context.scene
bpy.context.view_layer.update()
meshes = [o for o in sc.objects if o.type == 'MESH']


def group(o):
    p = o.parent
    while p is not None:
        n = p.name.lower()
        if 'wheel' in n:
            return 'front_left' if 'front' in n and 'left' in n else 'front_right' if 'front' in n else 'rear'
        p = p.parent
    return None


def centre(objs):
    pts = [o.matrix_world @ v.co for o in objs for v in o.data.vertices]
    lo = Vector([min(p[i] for p in pts) for i in range(3)])
    hi = Vector([max(p[i] for p in pts) for i in range(3)])
    return (lo + hi) / 2, lo, hi


groups = {}
for o in meshes:
    groups.setdefault(group(o), []).append(o)
cf = (centre(groups['front_left'])[0] + centre(groups['front_right'])[0]) / 2
cr = centre(groups['rear'])[0]
fwd = (cf - cr); fwd.z = 0; fwd.normalize()
up = Vector((0, 0, 1))
# turn the car: forward -> -Y
ang = math.atan2(fwd.x, fwd.y)                     # angle of fwd from +Y, clockwise
rot = Matrix.Rotation(ang + math.pi, 4, 'Z')       # fwd -> -Y
for o in meshes:
    o.matrix_world = rot @ o.matrix_world
bpy.context.view_layer.update()
for o in meshes:                                   # bake transforms into the vertices
    o.data.transform(o.matrix_world)
    o.parent = None
    o.matrix_world = Matrix.Identity(4)
_, lo, hi = centre(meshes)
k = length / (hi.y - lo.y)
for o in meshes:
    o.data.transform(Matrix.Scale(k, 4))
_, lo, hi = centre(meshes)
shift = Vector((-(lo.x + hi.x) / 2, -(lo.y + hi.y) / 2, -lo.z))
for o in meshes:
    o.data.transform(Matrix.Translation(shift))
bpy.context.view_layer.update()

# materials: the game's names for paint and glass
mats = dict(build.MATS)
for m in bpy.data.materials:
    base = m.name.split('.')[0]
    if base == 'Paint':
        m.name = 'paint'
    elif base == 'Windows':
        m.name = 'glass_tint'
        b = m.node_tree.nodes.get('Principled BSDF')
        if b:
            b.inputs['Base Color'].default_value = (0.05, 0.07, 0.08, 1)
            b.inputs['Roughness'].default_value = 0.04
            b.inputs['Alpha'].default_value = build.ALPHA['glass_tint']
        m.surface_render_method = 'BLENDED' if hasattr(m, 'surface_render_method') else None
        m.blend_method = 'BLEND'


def join(objs, name):
    bpy.ops.object.select_all(action='DESELECT')
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    if len(objs) > 1:
        bpy.ops.object.join()
    o = bpy.context.view_layer.objects.active
    o.name = name; o.data.name = name
    return o


def split_side(o):
    """The rear group holds both rear wheels: split it into its left (+X... see below) and right."""
    bm = bmesh.new(); bm.from_mesh(o.data)
    left = bm.copy(); right = bm.copy()
    for b_, keep_left in ((left, True), (right, False)):
        drop = [f for f in b_.faces if (f.calc_center_median().x < 0) == keep_left]
        bmesh.ops.delete(b_, geom=drop, context='FACES')
    ol = o.copy(); ol.data = o.data.copy(); sc.collection.objects.link(ol)
    or_ = o.copy(); or_.data = o.data.copy(); sc.collection.objects.link(or_)
    left.to_mesh(ol.data); right.to_mesh(or_.data)
    bm.free(); left.free(); right.free()
    bpy.data.objects.remove(o)
    return ol, or_


def is_calliper(o):
    return any(s.material and s.material.name.split('.')[0].lower() == 'caliper' for s in o.material_slots)


# front facing -Y: the car's left is +X (Godot: front +Z, left +X; Blender -Y is glTF +Z)
wheel_sets = {'FL': [], 'FR': [], 'RL': [], 'RR': []}
brake_sets = {'FL': [], 'FR': [], 'RL': [], 'RR': []}
for key, objs in list(groups.items()):
    if key is None:
        continue
    for o in objs:
        parts = [o]
        if key == 'rear':
            parts = split_side(o)
        for p in parts:
            if not p.data.vertices:
                bpy.data.objects.remove(p); continue
            cx = centre([p])[0].x
            side = 'L' if cx > 0 else 'R'
            wk = ('F' if key.startswith('front') else 'R') + side
            (brake_sets if is_calliper(p) else wheel_sets)[wk].append(p)

body = join([o for o in groups[None]], 'Body')
for wk in ('FL', 'FR', 'RL', 'RR'):
    w = join(wheel_sets[wk], 'Wheel_' + wk)
    c, lo_, hi_ = centre([w])
    piv = Vector((c.x, c.y, c.z))
    w.data.transform(Matrix.Translation(-piv)); w.location = piv
    if brake_sets[wk]:
        b = join(brake_sets[wk], 'Brake_' + wk)
        b.data.transform(Matrix.Translation(-piv)); b.location = piv
    print(wk, 'centre', [round(x, 3) for x in piv], 'radius', round((hi_.z - lo_.z) / 2, 3))
for o in list(sc.objects):
    if o.type != 'MESH':
        bpy.data.objects.remove(o)
_, lo, hi = centre([o for o in sc.objects if o.type == 'MESH'])
print('size', [round(hi[i] - lo[i], 3) for i in range(3)])

out = os.path.join(ROOT, 'assets', 'models', 'cars', car)
if os.path.isdir(out):
    shutil.rmtree(out)
os.makedirs(out)
bpy.ops.export_scene.gltf(filepath=os.path.join(out, 'model.gltf'), export_format='GLTF_SEPARATE',
                          export_yup=True, export_apply=True)
json.dump({'built': 'tools/toon_car.py', 'source': 'LePoint_BAT TOON Japan (Sketchfab, CC BY 4.0)'},
          open(os.path.join(out, 'model.json'), 'w'))
print('wrote', out)
