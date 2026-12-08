"""A real-time version of a car model for the 3D view: few polygons, one clean texture per part.

    python3 tools/make_realtime_car.py prepped.glb assets/models/cars/<id>/model.gltf [--faces 45000] [--tex 2048]

Input: a car already in the project convention (tools/prep_model.py: metres, nose to -Y, a body
object and Wheel_FL/FR/RL/RR with their origins at the wheel centres), however many polygons.
Each part gets a lighter copy (edge-collapse decimation), new UVs, and its colours baked from the
detailed original onto a fresh texture (so decimation can't smear the texture the way it does when
the old UVs are kept). Writes a .glb with the same object names; run make_model_mask.py on it next.
"""
import bpy, sys, os, math

a = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
def opt(name, default):
    if name in a:
        i = a.index(name); v = a[i + 1]; del a[i:i + 2]; return v
    return default
faces = int(opt('--faces', 45000)); tex = int(opt('--tex', 2048))
UV_ANGLE = float(opt('--uv-angle', 66))   # raise (up to 89) for bumpy meshes that unwrap into crumbs
REMESH = float(opt('--remesh', 0))   # >0: rebuild the body as a clean shell of this voxel size (m) first
UV_BOX = '--uv-box' in a   # six flat projections instead of an unwrap (for meshes too ragged to unwrap)
if UV_BOX: a.remove('--uv-box')
src, out = a[0], a[1]

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src)
sc = bpy.context.scene
sc.render.engine = 'CYCLES'
sc.cycles.device = 'CPU'
sc.cycles.samples = 1
sc.render.bake.use_selected_to_active = True
sc.render.bake.use_pass_direct = False
sc.render.bake.use_pass_indirect = False
sc.render.bake.use_pass_color = True
sc.render.bake.margin = 8

def face_outwards(ob):
    """Turn every triangle to face away from the car's centre line (a car is roughly a rounded
    box): ragged AI meshes have triangles facing inwards, which a game draws as holes."""
    import bmesh
    from mathutils import Vector
    me = ob.data
    bm = bmesh.new(); bm.from_mesh(me)
    zs = [v.co.z for v in bm.verts]
    mid_z = (min(zs) + max(zs)) * 0.5
    flip = []
    for f in bm.faces:
        c = f.calc_center_median()
        out = Vector((c.x, 0.0, (c.z - mid_z) * 1.6))      # away from the line along the car
        if out.length < 1e-4 or f.normal.dot(out) < 0.0:
            flip.append(f)
    bmesh.ops.reverse_faces(bm, faces=flip)
    bm.to_mesh(me); bm.free(); me.update()
    print('  faced outwards:', len(flip), 'flipped')


def drop_hidden(ob):
    """Delete the triangles nobody can see: inner layers of the body that the flat projections
    would otherwise paint over the outside (the specks). A triangle is kept if a line from it
    reaches the open air in any of a few directions (its own facing, up, sideways, ends)."""
    import bmesh
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    me = ob.data
    bm = bmesh.new(); bm.from_mesh(me)
    bm.faces.ensure_lookup_table()
    tree = BVHTree.FromBMesh(bm)
    dirs = [Vector((0, 0, 1)), Vector((1, 0, 0)), Vector((-1, 0, 0)), Vector((0, 1, 0)), Vector((0, -1, 0)),
            Vector((0.7, 0, 0.7)), Vector((-0.7, 0, 0.7)), Vector((0, 0.7, 0.7)), Vector((0, -0.7, 0.7))]
    hidden = []
    for f in bm.faces:
        c = f.calc_center_median()
        seen = False
        for d in [f.normal] + dirs:
            if d.length < 1e-6:
                continue
            hit = tree.ray_cast(c + d * 0.01, d, 10.0)
            if hit[0] is None:
                seen = True
                break
        if not seen:
            hidden.append(f)
    bmesh.ops.delete(bm, geom=hidden, context='FACES')
    bm.to_mesh(me); bm.free(); me.update()
    print('  hidden triangles removed:', len(hidden))


def box_uvs(ob):
    """Each face projected flat from the side it faces most (top, two sides, front, back,
    underneath); the six views packed into one texture: top across the top half, the rest below."""
    me = ob.data
    uv = me.uv_layers.active.data
    # (axis to drop, the two kept axes, cell x, cell y, cell w, cell h)
    cells = {('z', 1): (0, 1, 0.0, 0.5, 0.5, 0.5),  ('x', 1): (1, 2, 0.5, 0.75, 0.5, 0.25),
             ('x', -1): (1, 2, 0.5, 0.5, 0.5, 0.25), ('y', 1): (0, 2, 0.0, 0.0, 0.33, 0.5),
             ('y', -1): (0, 2, 0.33, 0.0, 0.33, 0.5), ('z', -1): (0, 1, 0.66, 0.0, 0.34, 0.5)}
    groups = {k: [] for k in cells}
    for f in me.polygons:
        n = f.normal
        ax = max(range(3), key=lambda i: abs(n[i]))
        groups[('xyz'[ax], 1 if n[ax] > 0 else -1)].append(f)
    for key, faces in groups.items():
        if not faces:
            continue
        i, j, cx, cy, cw, ch = cells[key]
        pts = [me.vertices[v].co for f in faces for v in f.vertices]
        lo_i = min(p[i] for p in pts); hi_i = max(p[i] for p in pts)
        lo_j = min(p[j] for p in pts); hi_j = max(p[j] for p in pts)
        sc_ = min((cw - 0.01) / max(hi_i - lo_i, 1e-6), (ch - 0.01) / max(hi_j - lo_j, 1e-6))
        for f in faces:
            for li, v in zip(f.loop_indices, f.vertices):
                p = me.vertices[v].co
                uv[li].uv = (cx + 0.005 + (p[i] - lo_i) * sc_, cy + 0.005 + (p[j] - lo_j) * sc_)


parts = [o for o in sc.objects if o.type == 'MESH']
lows = []
for hi in parts:
    is_wheel = hi.name.startswith('Wheel_')
    target = 2500 if is_wheel else faces
    size = tex // 4 if is_wheel else tex
    # the light copy
    lo = hi.copy(); lo.data = hi.data.copy(); lo.name = hi.name + '_rt'
    sc.collection.objects.link(lo)
    if REMESH > 0 and not is_wheel:
        # ragged meshes (stitched chunks, long slivers) fold over themselves when decimated:
        # rebuild the surface as one clean closed shell first; the colours still come from hi
        m = lo.modifiers.new('rm', 'REMESH'); m.mode = 'VOXEL'; m.voxel_size = REMESH
        m.adaptivity = 0.0
        with bpy.context.temp_override(object=lo, active_object=lo, selected_objects=[lo]):
            bpy.ops.object.modifier_apply(modifier='rm')
        print('  remeshed:', len(lo.data.polygons), 'faces')
    n = len(lo.data.polygons)
    if n > target:
        # AI meshes are split along every texture seam, which stops decimation at the seams: weld
        # them first (the texture is re-baked onto new UVs anyway)
        bpy.ops.object.select_all(action='DESELECT')
        lo.select_set(True); bpy.context.view_layer.objects.active = lo
        bpy.ops.object.mode_set(mode='EDIT')
        bpy.ops.mesh.select_all(action='SELECT')
        bpy.ops.mesh.remove_doubles(threshold=0.0005)
        bpy.ops.object.mode_set(mode='OBJECT')
        for _ in range(3):                  # repeat if a pass falls short of the target
            cur = len(lo.data.polygons)
            if cur <= target * 1.1:
                break
            m = lo.modifiers.new('dec', 'DECIMATE'); m.ratio = target / cur
            with bpy.context.temp_override(object=lo, active_object=lo, selected_objects=[lo]):
                bpy.ops.object.modifier_apply(modifier='dec')
    # the imported mesh carries stored shading normals that no longer fit once it's been reduced
    # (or once triangles are turned round): drop them and shade from the geometry instead
    bpy.ops.object.select_all(action='DESELECT')
    lo.select_set(True); bpy.context.view_layer.objects.active = lo
    if lo.data.has_custom_normals:
        bpy.ops.mesh.customdata_custom_splitnormals_clear()
    if hasattr(bpy.ops.object, 'shade_smooth_by_angle'):
        bpy.ops.object.shade_smooth_by_angle(angle=math.radians(40))
    else:
        bpy.ops.object.shade_smooth()
    # fresh UVs on the light copy
    while lo.data.uv_layers:
        lo.data.uv_layers.remove(lo.data.uv_layers[0])
    lo.data.uv_layers.new(name='UVMap')
    bpy.ops.object.select_all(action='DESELECT')
    lo.select_set(True); bpy.context.view_layer.objects.active = lo
    if UV_BOX and not is_wheel:
        face_outwards(lo)
        drop_hidden(lo)
        box_uvs(lo)
    else:
        bpy.ops.object.mode_set(mode='EDIT')
        bpy.ops.mesh.select_all(action='SELECT')
        # AI meshes often have neighbouring triangles facing opposite ways; the unwrap would treat
        # every such edge as a fold and cut the texture into crumbs
        bpy.ops.mesh.normals_make_consistent(inside=False)
        bpy.ops.uv.smart_project(angle_limit=math.radians(UV_ANGLE), island_margin=0.004)
        bpy.ops.object.mode_set(mode='OBJECT')
    # one material with a new texture to bake into
    img = bpy.data.images.new(lo.name + '_col', size, size)
    mat = bpy.data.materials.new(lo.name + '_mat'); mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes['Principled BSDF']
    bsdf.inputs['Roughness'].default_value = 0.45 if not is_wheel else 0.8
    tn = nt.nodes.new('ShaderNodeTexImage'); tn.image = img
    nt.links.new(tn.outputs['Color'], bsdf.inputs['Base Color'])
    nt.nodes.active = tn
    lo.data.materials.clear(); lo.data.materials.append(mat)
    # bake the detailed part's colours onto it
    bpy.ops.object.select_all(action='DESELECT')
    hi.select_set(True); lo.select_set(True); bpy.context.view_layer.objects.active = lo
    sc.render.bake.cage_extrusion = 0.06
    sc.render.bake.max_ray_distance = 0.35          # heavy decimation moves the surface further
    bpy.ops.object.bake(type='DIFFUSE')
    img.pack()
    lows.append((hi, lo))
    print('part', hi.name, n, '->', len(lo.data.polygons), 'faces,', size, 'px')

# keep only the light copies, under the original names
for hi, lo in lows:
    name = hi.name
    bpy.data.objects.remove(hi)
    lo.name = name
# .gltf with the textures as separate .jpg files next to it (Godot imports those reliably)
for o in bpy.data.objects:
    for slot in o.material_slots:
        for n in slot.material.node_tree.nodes if slot.material and slot.material.use_nodes else []:
            if n.type == 'TEX_IMAGE' and n.image:
                n.image.name = o.name.lower() + '_col'
bpy.ops.export_scene.gltf(filepath=out, export_format='GLTF_SEPARATE' if out.endswith('.gltf') else 'GLB',
                          export_image_format='JPEG', export_jpeg_quality=88, export_apply=True)
# re-save the textures plainly: Blender's JPEGs carry extra comment blocks that Godot can't read
try:
    from PIL import Image
    for f in os.listdir(os.path.dirname(out) or '.'):
        if f.endswith('.jpg'):
            p = os.path.join(os.path.dirname(out), f)
            Image.open(p).convert('RGB').save(p, quality=88, optimize=True)
except ImportError:
    print('Pillow missing: textures left as Blender wrote them')
print('WROTE', out, os.path.getsize(out) // 1024, 'KB')
