"""Tidy a real-time car model's wheels (assets/models/cars/<id>/model.gltf), in place.

    python3 -I tools/fix_wheels.py <id> [--brakes] [--check]   (--check: report, don't save)

- Each Wheel_XX keeps only the wheel: triangles reaching past the tyre (bits of the wheel arch the
  simplification step joined on) are dropped. The tyre's radius is the wheel's height (it stands on
  the ground at z = 0).
- --brakes: brake callipers (yellow/red/orange, read from the wheel's texture) move out of the
  wheel into Brake_XX, at the same pivot: view3d.gd steers them with the wheel but doesn't spin them.
"""
import bpy, bmesh, colorsys, math, os, sys
import numpy as np

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
car = sys.argv[1]
brakes = '--brakes' in sys.argv
path = os.path.join(ROOT, 'assets', 'models', 'cars', car, 'model.gltf')

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=path)


def texture_of(o):
    m = o.material_slots[0].material
    for nd in m.node_tree.nodes:
        if nd.type == 'TEX_IMAGE' and nd.image:
            im = nd.image
            return np.array(im.pixels[:], dtype=np.float32).reshape(im.size[1], im.size[0], 4)
    return None


def is_calliper(rgb):
    h, s, v = colorsys.rgb_to_hsv(*rgb)
    return s > 0.45 and v > 0.3 and (h < 0.17 or h > 0.93)       # yellow, orange, red


for o in [o for o in bpy.context.scene.objects if o.type == 'MESH' and o.name.startswith('Wheel_')]:
    M = o.matrix_world
    org = M.translation.copy()
    r_max = org.z * 1.06 + 0.01
    bm = bmesh.new()
    bm.from_mesh(o.data)
    far = [f for f in bm.faces if any(math.hypot((M @ v.co - org).y, (M @ v.co - org).z) > r_max for v in f.verts)]
    bmesh.ops.delete(bm, geom=far, context='FACES')
    bm.faces.index_update()
    pix = texture_of(o) if brakes else None
    picked = []
    if pix is not None:
        h, w = pix.shape[:2]
        uv = bm.loops.layers.uv.active
        for f in bm.faces:
            u = sum(l[uv].uv.x for l in f.loops) / len(f.loops)
            v = sum(l[uv].uv.y for l in f.loops) / len(f.loops)
            px = pix[min(h - 1, max(0, int((v % 1.0) * h))), min(w - 1, max(0, int((u % 1.0) * w)))]
            if is_calliper(px[:3]):
                picked.append(f.index)
    bm.to_mesh(o.data)
    bm.free()
    print('%s: dropped %d stray triangles' % (o.name, len(far)), flush=True)
    if picked:
        idx = set(picked)
        for p in o.data.polygons:
            p.select = p.index in idx
        bpy.ops.object.select_all(action='DESELECT')
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.mode_set(mode='EDIT')
        bpy.ops.mesh.select_mode(type='FACE')
        bpy.ops.object.mode_set(mode='OBJECT')
        for p in o.data.polygons:
            p.select = p.index in idx
        bpy.ops.object.mode_set(mode='EDIT')
        bpy.ops.mesh.separate(type='SELECTED')
        bpy.ops.object.mode_set(mode='OBJECT')
        new = [x for x in bpy.context.selected_objects if x != o][0]
        new.name = 'Brake_' + o.name[6:]
        new.data.name = new.name
        print('  %s: %d calliper triangles' % (new.name, len(new.data.polygons)), flush=True)

if '--check' in sys.argv:
    sys.exit(0)                     # look only
bpy.ops.object.select_all(action='SELECT')
bpy.ops.export_scene.gltf(filepath=path, export_format='GLTF_SEPARATE',
                          export_image_format='JPEG', export_jpeg_quality=88, export_apply=True)
from PIL import Image
for f in os.listdir(os.path.dirname(path)):
    if f.lower().endswith('.jpg'):
        p = os.path.join(os.path.dirname(path), f)
        Image.open(p).convert('RGB').save(p, quality=88, optimize=True)
print('saved', path)
