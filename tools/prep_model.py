"""Turn a one-piece car model (e.g. from an AI model generator) into the project convention that
render_sprites.py expects: metres, front facing Blender -Y, up +Z, sitting on z=0, centred, with
the four wheels cut out into objects Wheel_FL, Wheel_FR, Wheel_RL, Wheel_RR.

    python3 prep_model.py out.glb --front -x --length 4.405 --wheel-radius 0.305 in.glb [in2.glb ...]

--front         which axis the car's nose points along in the source model (+x, -x, +y, -y)
--length        real bumper-to-bumper length in metres (the model is scaled to it)
--wheel-radius  real tyre radius in metres (used to cut the wheels out)
--faces         decimate to about this many faces (default: keep all; collapsing edges smears
                AI-model textures, so prefer --planar)
--planar DEG    instead, merge only nearly flat triangles (within DEG degrees) and never across a
                texture seam: much smaller and the paint stays clean (try 2)
Several inputs are joined (use split_glb.py first for models too big to import in one go).
"""
import bpy, bmesh, sys, math
from mathutils import Vector, Matrix

a = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
def opt(name, default=None):
    if name in a:
        i = a.index(name); v = a[i + 1]; del a[i:i + 2]; return v
    return default
front = opt('--front', '-y'); length = float(opt('--length')); R = float(opt('--wheel-radius'))
faces = int(opt('--faces', 10**9)); planar = opt('--planar')
out, inputs = a[0], a[1:]

bpy.ops.wm.read_factory_settings(use_empty=True)
total = 0; parts = []
for f in inputs:
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=f)
    new = [o for o in bpy.data.objects if o not in before and o.type == 'MESH']
    for o in new:
        n = len(o.data.polygons)
        # decimate each part as it comes in, keeping peak memory low
        parts.append(o); total += n
        bpy.context.view_layer.objects.active = o
        if planar:
            m = o.modifiers.new('dec', 'DECIMATE'); m.decimate_type = 'DISSOLVE'
            m.angle_limit = math.radians(float(planar)); m.delimit = {'UV', 'SEAM', 'MATERIAL'}
            with bpy.context.temp_override(object=o, active_object=o):
                bpy.ops.object.modifier_apply(modifier='dec')
            m = o.modifiers.new('tri', 'TRIANGULATE')
            with bpy.context.temp_override(object=o, active_object=o):
                bpy.ops.object.modifier_apply(modifier='tri')
        elif n > faces / max(1, len(inputs)):
            m = o.modifiers.new('dec', 'DECIMATE'); m.ratio = (faces / len(inputs)) / n
            with bpy.context.temp_override(object=o, active_object=o):
                bpy.ops.object.modifier_apply(modifier='dec')
print('imported', total, 'faces ->', sum(len(o.data.polygons) for o in parts))

# bake every object's transform into its mesh, then join into one
for o in parts:
    o.data.transform(o.matrix_world); o.parent = None; o.matrix_world = Matrix.Identity(4)
bpy.ops.object.select_all(action='DESELECT')
for o in parts: o.select_set(True)
bpy.context.view_layer.objects.active = parts[0]
if len(parts) > 1:
    with bpy.context.temp_override(active_object=parts[0], selected_editable_objects=parts):
        bpy.ops.object.join()
car = parts[0]
for o in list(bpy.data.objects):
    if o is not car: bpy.data.objects.remove(o)

# orient: nose to -Y
rot = {'-y': 0, '+y': math.pi, '-x': math.pi / 2, '+x': -math.pi / 2}[front]
me = car.data
me.transform(Matrix.Rotation(rot, 4, 'Z'))
vs = [v.co for v in me.vertices]
mn = Vector([min(v[i] for v in vs) for i in range(3)]); mx = Vector([max(v[i] for v in vs) for i in range(3)])
s = length / (mx.y - mn.y)
me.transform(Matrix.Scale(s, 4) @ Matrix.Translation(Vector(((-(mn.x + mx.x) / 2), -(mn.y + mx.y) / 2, -mn.z))))
me.update()
vs = [v.co.copy() for v in me.vertices]
mx = Vector([max(v[i] for v in vs) for i in range(3)])
print('scaled x%.3f -> %.3f x %.3f x %.3f m' % (s, 2 * mx.x, 2 * mx.y, mx.z))

# find each tyre's contact patch: the lowest vertices in each corner
corners = {'Wheel_FL': (1, -1), 'Wheel_FR': (-1, -1), 'Wheel_RL': (1, 1), 'Wheel_RR': (-1, 1)}  # (sign x, sign y)
low = [v for v in vs if v.z < 0.025]
centres = {}
for name, (sx, sy) in corners.items():
    pts = [v for v in low if v.x * sx > 0.25 and v.y * sy > 0.4]
    cx = sum(p.x for p in pts) / len(pts); cy = sum(p.y for p in pts) / len(pts)
    centres[name] = Vector((cx, cy, R))
# make it symmetric (the model's halves are never exactly equal)
fy = (centres['Wheel_FL'].y + centres['Wheel_FR'].y) / 2; ry = (centres['Wheel_RL'].y + centres['Wheel_RR'].y) / 2
fx = (centres['Wheel_FL'].x - centres['Wheel_FR'].x) / 2; rx = (centres['Wheel_RL'].x - centres['Wheel_RR'].x) / 2
centres = {'Wheel_FL': Vector((fx, fy, R)), 'Wheel_FR': Vector((-fx, fy, R)),
           'Wheel_RL': Vector((rx, ry, R)), 'Wheel_RR': Vector((-rx, ry, R))}
print('wheelbase %.3f m, track front %.3f rear %.3f' % (ry - fy, 2 * fx, 2 * rx))

# cut each wheel out: faces inside the tyre's circle (side view) and in its outer slice across the car
bm = bmesh.new(); bm.from_mesh(me)
bm.faces.ensure_lookup_table()
groups = {n: [] for n in centres}
for f in bm.faces:
    c = f.calc_center_median()
    for n, w in centres.items():
        if math.hypot(c.y - w.y, c.z - w.z) < R * 1.02 and abs(c.x) > abs(w.x) - 0.16 and c.x * w.x > 0:
            groups[n].append(f); break
for n, fs in groups.items():
    b2 = bm.copy(); b2.faces.ensure_lookup_table()
    idx = {f.index for f in fs}
    bmesh.ops.delete(b2, geom=[f for f in b2.faces if f.index not in idx], context='FACES')
    m2 = bpy.data.meshes.new(n); b2.to_mesh(m2); b2.free()
    for mat in me.materials: m2.materials.append(mat)
    ob = bpy.data.objects.new(n, m2); bpy.context.scene.collection.objects.link(ob)
    # wheel object's origin at the wheel centre (render_sprites reads its location)
    m2.transform(Matrix.Translation(-centres[n])); ob.location = centres[n]
    print(n, len(fs), 'faces at', [round(x, 3) for x in centres[n]])
bmesh.ops.delete(bm, geom=[f for fs in groups.values() for f in fs], context='FACES')
bm.to_mesh(me); bm.free()
car.name = 'Body'
bpy.ops.export_scene.gltf(filepath=out, export_format='GLB')
print('WROTE', out)
