"""Add detail parts to a real-time car model where the source model got them wrong (lights, plates,
diffusers, exhausts), placed on the body's own surface. Edits assets/models/cars/<id>/model.gltf.

    python3 -I tools/car_details.py <id> [--render out.png]

Each part in SPECS is looked for on the body from behind (rear parts, +y is the back here) or from
the front (-y), at (x, z) in metres (x across the car, z up), and sits just proud of the surface,
turned to face along it. Parts go into one "Details" mesh with plain materials (never repainted:
view3d.gd only paints surfaces that have the body's texture). No logos or lettering.
"""
import bpy, bmesh, math, os, sys
import mathutils
from mathutils.bvhtree import BVHTree

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))

MATS = {
    # name: (base colour, metallic, roughness, emission colour, emission strength)
    'tail_red':   ((0.62, 0.02, 0.02), 0.0, 0.25, (0.9, 0.03, 0.02), 0.7),
    'tail_dark':  ((0.25, 0.01, 0.01), 0.0, 0.35, (0, 0, 0), 0.0),
    'tail_light': ((0.95, 0.18, 0.12), 0.0, 0.2, (1.0, 0.12, 0.08), 1.6),
    'amber':      ((0.95, 0.45, 0.05), 0.0, 0.25, (0.9, 0.35, 0.02), 1.0),
    'clear':      ((0.85, 0.86, 0.88), 0.2, 0.15, (0, 0, 0), 0.0),
    'smoke':      ((0.05, 0.02, 0.02), 0.3, 0.12, (0, 0, 0), 0.0),     # smoked tail-light lens
    'plate':      ((0.92, 0.92, 0.9), 0.0, 0.5, (0, 0, 0), 0.0),
    'black':      ((0.035, 0.035, 0.04), 0.0, 0.6, (0, 0, 0), 0.0),
    'chrome':     ((0.85, 0.85, 0.88), 1.0, 0.18, (0, 0, 0), 0.0),
    'paint':      ((0.6, 0.6, 0.6), 0.0, 0.4, (0, 0, 0), 0.0),     # view3d.gd gives it the car's colour
}

# (kind, side, x, z, size..., material, depth); side 'rear' looks from +y, 'front' from -y.
# x: + is the car's left (the viewer's left, seen from behind). 'paint' parts cover something of
# the source model's in the car's own colour.
# kind: disc (r), rect (w, h), ring (rx, rz, thickness): an oval tube end (exhaust);
# box ('box', x, y, z, w, d, h, material): a block at a set place (wings, spoilers, stands);
# repaint (x0, x1, z0, z1): body faces facing that way with their middle in the box become plain
# paint in the body texture (and paint_uv.png), for something of the source's that shouldn't be there
SPECS = {
    # Skyline R34 GT-R: four round tail lights (inner ones amber in the middle), a third brake
    # light, clear reverse / red fog lights in the bumper either side of the plate, a black
    # diffuser and one big oval exhaust on the left (from the owner's reference photos)
    'r34': [
        ('repaint', 'rear', -0.22, 0.22, 0.79, 0.94),                    # the source's boot plate
        ('disc', 'rear', -0.69, 0.88, 0.128, 'tail_dark', 0.03),
        ('disc', 'rear', -0.69, 0.88, 0.116, 'tail_red', 0.045),
        ('disc', 'rear', -0.69, 0.88, 0.055, 'tail_light', 0.055),
        ('disc', 'rear', 0.69, 0.88, 0.128, 'tail_dark', 0.03),
        ('disc', 'rear', 0.69, 0.88, 0.116, 'tail_red', 0.045),
        ('disc', 'rear', 0.69, 0.88, 0.055, 'tail_light', 0.055),
        ('disc', 'rear', -0.45, 0.88, 0.106, 'tail_dark', 0.03),
        ('disc', 'rear', -0.45, 0.88, 0.095, 'tail_red', 0.045),
        ('disc', 'rear', -0.45, 0.88, 0.048, 'amber', 0.055),
        ('disc', 'rear', 0.45, 0.88, 0.106, 'tail_dark', 0.03),
        ('disc', 'rear', 0.45, 0.88, 0.095, 'tail_red', 0.045),
        ('disc', 'rear', 0.45, 0.88, 0.048, 'amber', 0.055),
        ('rect', 'rear', 0.0, 1.0, 0.19, 0.028, 'tail_red', 0.03),
        ('rect', 'rear', 0.29, 0.53, 0.17, 0.075, 'clear', 0.03),
        ('rect', 'rear', -0.29, 0.53, 0.17, 0.075, 'tail_red', 0.03),
        ('rect', 'rear', 0.0, 0.455, 0.36, 0.17, 'plate', 0.02),
        ('rect', 'rear', 0.55, 0.30, 0.36, 0.17, 'black', 0.05),
        ('rect', 'rear', 0.18, 0.30, 0.40, 0.17, 'black', 0.05),
        ('rect', 'rear', -0.22, 0.30, 0.40, 0.17, 'black', 0.05),
        ('rect', 'rear', -0.58, 0.30, 0.32, 0.17, 'black', 0.05),
        ('ring', 'rear', 0.43, 0.25, 0.13, 0.072, 0.022, 'chrome', 0.06),
        ('disc', 'rear', 0.43, 0.25, 0.10, 'black', 0.065),
    ],
    # AE86 Trueno: a black band across the back with the red lights in it (a small bright square
    # inside each), amber at the outer ends, the plate in the middle, a black bumper below and a
    # small round exhaust on the left
    'ae86': [
        ('rect', 'rear', 0.0, 0.865, 1.50, 0.175, 'black', 0.02),
        ('rect', 'rear', 0.47, 0.865, 0.36, 0.125, 'tail_red', 0.08),
        ('rect', 'rear', -0.47, 0.865, 0.36, 0.125, 'tail_red', 0.08),
        ('rect', 'rear', 0.40, 0.86, 0.07, 0.06, 'tail_light', 0.088),
        ('rect', 'rear', -0.40, 0.86, 0.07, 0.06, 'tail_light', 0.088),
        ('rect', 'rear', 0.69, 0.865, 0.11, 0.125, 'amber', 0.08),
        ('rect', 'rear', -0.69, 0.865, 0.11, 0.125, 'amber', 0.08),
        ('rect', 'rear', 0.0, 0.80, 0.30, 0.15, 'plate', 0.06),
        ('rect', 'rear', 0.52, 0.50, 0.40, 0.22, 'black', 0.04),
        ('rect', 'rear', 0.17, 0.50, 0.34, 0.22, 'black', 0.04),
        ('rect', 'rear', -0.17, 0.50, 0.34, 0.22, 'black', 0.04),
        ('rect', 'rear', -0.52, 0.50, 0.40, 0.22, 'black', 0.04),
        ('ring', 'rear', 0.42, 0.33, 0.048, 0.048, 0.012, 'chrome', 0.07),
        ('disc', 'rear', 0.42, 0.33, 0.036, 'black', 0.075),
    ],
    # NSX: the smoked full-width light bar (two square lights by the middle), a black wing on
    # stands across the back deck, the plate above a black lower bumper, two twin exhausts
    'nsx': [
        ('rect', 'rear', 0.0, 0.825, 1.64, 0.12, 'smoke', 0.03),
        ('rect', 'rear', 0.46, 0.825, 0.56, 0.085, 'tail_red', 0.05),
        ('rect', 'rear', -0.46, 0.825, 0.56, 0.085, 'tail_red', 0.05),
        ('rect', 'rear', 0.0, 0.825, 0.24, 0.085, 'tail_red', 0.05),
        ('rect', 'rear', 0.17, 0.825, 0.09, 0.075, 'tail_light', 0.058),
        ('rect', 'rear', -0.17, 0.825, 0.09, 0.075, 'tail_light', 0.058),
        ('rect', 'rear', 0.0, 0.58, 0.30, 0.15, 'plate', 0.04),
        ('rect', 'rear', 0.52, 0.42, 0.50, 0.15, 'black', 0.04),
        ('rect', 'rear', 0.0, 0.42, 0.56, 0.15, 'black', 0.04),
        ('rect', 'rear', -0.52, 0.42, 0.50, 0.15, 'black', 0.04),
        ('ring', 'rear', 0.62, 0.41, 0.042, 0.042, 0.01, 'chrome', 0.09),
        ('disc', 'rear', 0.62, 0.41, 0.032, 'black', 0.095),
        ('ring', 'rear', 0.52, 0.41, 0.042, 0.042, 0.01, 'chrome', 0.09),
        ('disc', 'rear', 0.52, 0.41, 0.032, 'black', 0.095),
        ('ring', 'rear', -0.52, 0.41, 0.042, 0.042, 0.01, 'chrome', 0.09),
        ('disc', 'rear', -0.52, 0.41, 0.032, 'black', 0.095),
        ('ring', 'rear', -0.62, 0.41, 0.042, 0.042, 0.01, 'chrome', 0.09),
        ('disc', 'rear', -0.62, 0.41, 0.032, 'black', 0.095),
        ('box', 0.0, 1.96, 1.06, 1.50, 0.24, 0.035, 'black'),
        ('box', 0.62, 1.97, 0.985, 0.04, 0.14, 0.13, 'black'),
        ('box', -0.62, 1.97, 0.985, 0.04, 0.14, 0.13, 'black'),
        ('box', 0.75, 1.96, 1.04, 0.012, 0.26, 0.09, 'black'),
        ('box', -0.75, 1.96, 1.04, 0.012, 0.26, 0.09, 'black'),
    ],
    # RX-7 (FD): smoked lenses at the top corners with three round lights in each (amber at the
    # outside), red reflector bars low on the bumper, the plate in the middle (its own model has
    # the exhaust)
    'rx7': [
        ('rect', 'rear', 0.61, 0.815, 0.42, 0.12, 'smoke', 0.035),
        ('rect', 'rear', -0.61, 0.815, 0.42, 0.12, 'smoke', 0.035),
        ('disc', 'rear', 0.77, 0.815, 0.038, 'amber', 0.055),
        ('disc', 'rear', 0.645, 0.815, 0.038, 'tail_red', 0.055),
        ('disc', 'rear', 0.52, 0.815, 0.038, 'tail_red', 0.055),
        ('disc', 'rear', -0.77, 0.815, 0.038, 'amber', 0.055),
        ('disc', 'rear', -0.645, 0.815, 0.038, 'tail_red', 0.055),
        ('disc', 'rear', -0.52, 0.815, 0.038, 'tail_red', 0.055),
        ('rect', 'rear', 0.60, 0.565, 0.22, 0.04, 'tail_red', 0.03),
        ('rect', 'rear', -0.60, 0.565, 0.22, 0.04, 'tail_red', 0.03),
        ('rect', 'rear', 0.0, 0.455, 0.30, 0.15, 'plate', 0.03),
    ],
    # Civic Type R (EK9 hatchback): tall tail lights at the corners (red, an amber band, a small
    # clear square), the plate in the middle of the hatch, a roof spoiler, an exhaust on the right
    'civic': [
        ('rect', 'rear', 0.71, 0.86, 0.19, 0.24, 'tail_red', 0.045),
        ('rect', 'rear', -0.71, 0.86, 0.19, 0.24, 'tail_red', 0.045),
        ('rect', 'rear', 0.71, 0.705, 0.19, 0.075, 'amber', 0.045),
        ('rect', 'rear', -0.71, 0.705, 0.19, 0.075, 'amber', 0.045),
        ('rect', 'rear', 0.66, 0.72, 0.06, 0.05, 'clear', 0.05),
        ('rect', 'rear', -0.66, 0.72, 0.06, 0.05, 'clear', 0.05),
        ('rect', 'rear', 0.0, 0.79, 0.30, 0.15, 'plate', 0.03),
        ('ring', 'rear', -0.42, 0.27, 0.055, 0.055, 0.013, 'chrome', 0.08),
        ('disc', 'rear', -0.42, 0.27, 0.042, 'black', 0.085),
        ('box', 0.0, 1.63, 1.405, 1.25, 0.26, 0.04, 'paint'),
        ('repaint', 'rear', -0.24, 0.24, 0.30, 0.52),                    # the source's second plate
    ],
}


def material(name):
    if name in bpy.data.materials:
        return bpy.data.materials[name]
    base, metal, rough, emit, strength = MATS[name]
    m = bpy.data.materials.new('detail_' + name)
    m.use_nodes = True
    b = next(n for n in m.node_tree.nodes if n.type == 'BSDF_PRINCIPLED')
    b.inputs['Base Color'].default_value = (*base, 1)
    b.inputs['Metallic'].default_value = metal
    b.inputs['Roughness'].default_value = rough
    em = b.inputs.get('Emission Color') or b.inputs.get('Emission')
    em.default_value = (*emit, 1)
    b.inputs['Emission Strength'].default_value = strength
    m.name = name
    return m


def place(bvh, M, Mi, side, x, z):
    """Where the body is at (x, z), seen from behind (side 'rear') or the front: point and normal."""
    y0, dy = (6.0, -1.0) if side == 'rear' else (-6.0, 1.0)
    o = Mi @ mathutils.Vector((x, y0, z))
    d = (Mi.to_3x3() @ mathutils.Vector((0, dy, 0))).normalized()
    hit, nrm, _, _ = bvh.ray_cast(o, d)
    if hit is None:
        return None, None
    n = (M.to_3x3() @ nrm).normalized()
    if n.y * (-dy) < 0:
        n = -n
    # lights and plates sit square to the car's length more than to every dent in the surface
    n = (n + mathutils.Vector((0, -dy, 0)) * 2.0).normalized()
    return M @ hit, n


def _repaint(car, body, boxes):
    """Turn the body faces in each box into plain paint, in the texture and in the paint mask."""
    from PIL import Image, ImageDraw
    import numpy as np
    d = os.path.join(ROOT, 'assets', 'models', 'cars', car)
    tex = Image.open(os.path.join(d, 'body_col.jpg')).convert('RGB')
    mask = Image.open(os.path.join(d, 'paint_uv.png')).convert('L')
    W, H = tex.size
    mw, mh = mask.size
    t = np.asarray(tex).astype(float)
    m = np.asarray(mask.resize((W, H))) > 128
    paint = tuple(int(v) for v in np.median(t[m], axis=0))      # the body colour as the texture has it
    dt, dm = ImageDraw.Draw(tex), ImageDraw.Draw(mask)
    M = body.matrix_world
    uv = body.data.uv_layers.active.data
    ys = [(M @ v.co).y for v in body.data.vertices]
    back, front = max(ys), min(ys)
    n = 0
    for f in body.data.polygons:
        c = M @ f.center
        nrm = (M.to_3x3() @ f.normal).normalized()
        for _, side, x0, x1, z0, z1 in boxes:
            # facing out, and on the outside of the car (not seats seen through the glass)
            facing = (nrm.y > 0.3 and c.y > back - 0.22) if side == 'rear' else (nrm.y < -0.3 and c.y < front + 0.22)
            if facing and x0 <= c.x <= x1 and z0 <= c.z <= z1:
                pts = [(uv[li].uv.x, 1.0 - uv[li].uv.y) for li in f.loop_indices]
                dt.polygon([(u * W, v * H) for u, v in pts], fill=paint)
                dm.polygon([(u * mw, v * mh) for u, v in pts], fill=255)
                n += 1
    tex.save(os.path.join(d, 'body_col.jpg'), quality=88)
    mask.save(os.path.join(d, 'paint_uv.png'))
    print('repainted %d body faces' % n)


def build(car):
    path = os.path.join(ROOT, 'assets', 'models', 'cars', car, 'model.gltf')
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=path)
    for o in [o for o in bpy.context.scene.objects if o.name.startswith('Details')]:
        bpy.data.objects.remove(o, do_unlink=True)      # running again replaces them
    body = next(o for o in bpy.context.scene.objects if o.type == 'MESH' and o.name == 'Body')
    bvh = BVHTree.FromObject(body, bpy.context.evaluated_depsgraph_get())
    M = body.matrix_world
    Mi = M.inverted()
    bm = bmesh.new()
    mats = []
    repaints = [sp for sp in SPECS[car] if sp[0] == 'repaint']
    if repaints:
        _repaint(car, body, repaints)
    for spec in SPECS[car]:
        kind, side = spec[0], spec[1]
        if kind == 'repaint':
            continue
        if kind == 'box':
            _, bx, by, bz, bw, bd, bh, mat = spec
            if mat not in mats:
                mats.append(mat)
            part = bmesh.new()
            bmesh.ops.create_cube(part, size=1.0)
            bmesh.ops.scale(part, vec=(bw, bd, bh), verts=part.verts)
            bmesh.ops.translate(part, vec=(bx, by, bz), verts=part.verts)
            for f in part.faces:
                f.material_index = mats.index(mat)
            tmp = bpy.data.meshes.new('tmp')
            part.to_mesh(tmp)
            part.free()
            bm.from_mesh(tmp)
            bpy.data.meshes.remove(tmp)
            continue
        x, z = spec[2], spec[3]
        mat, depth = spec[-2], spec[-1]
        p, n = place(bvh, M, Mi, side, x, z)
        if p is None:
            print('  nothing at', spec)
            continue
        if mat not in mats:
            mats.append(mat)
        mi = mats.index(mat)
        # build in a local frame: x across, y up, z out of the surface (the part's depth)
        part = bmesh.new()
        if kind == 'disc':
            bmesh.ops.create_cone(part, cap_ends=True, segments=40, radius1=spec[4], radius2=spec[4], depth=depth)
        elif kind == 'rect':
            bmesh.ops.create_cube(part, size=1.0)
            bmesh.ops.scale(part, vec=(spec[4], spec[5], depth), verts=part.verts)
        elif kind == 'ring':
            rx, rz, t = spec[4], spec[5], spec[6]
            seg = 40
            # an oval tube: outer and inner walls, front rim
            rings = []
            for (sx, sz, zz) in ((rx, rz, depth / 2), (rx - t, rz - t, depth / 2), (rx - t, rz - t, -depth / 2), (rx, rz, -depth / 2)):
                rings.append([part.verts.new((sx * math.cos(2 * math.pi * k / seg), sz * math.sin(2 * math.pi * k / seg), zz)) for k in range(seg)])
            for r in range(4):                       # front rim, inner wall, back rim, outer wall
                for k in range(seg):
                    a, b = rings[r][k], rings[r][(k + 1) % seg]
                    c, d = rings[(r + 1) % 4][(k + 1) % seg], rings[(r + 1) % 4][k]
                    part.faces.new((a, b, c, d))
        # local frame -> world: z along the normal, y as close to up as it can be
        zax = n
        xax = mathutils.Vector((0, 0, 1)).cross(zax).normalized()
        if xax.length < 0.5:
            xax = mathutils.Vector((1, 0, 0))
        yax = zax.cross(xax).normalized()
        R = mathutils.Matrix((xax, yax, zax)).transposed().to_4x4()
        T = mathutils.Matrix.Translation(p + n * (depth / 2 - 0.012))   # a little sunk in, no gaps
        bmesh.ops.transform(part, matrix=T @ R, verts=part.verts)
        for f in part.faces:
            f.material_index = mi
        tmp = bpy.data.meshes.new('tmp')
        part.to_mesh(tmp)
        part.free()
        bm.from_mesh(tmp)
        bpy.data.meshes.remove(tmp)
    me = bpy.data.meshes.new('Details')
    bm.to_mesh(me)
    bm.free()
    for mname in mats:
        me.materials.append(material(mname))
    for p in me.polygons:
        p.use_smooth = False
    obj = bpy.data.objects.new('Details', me)
    bpy.context.scene.collection.objects.link(obj)
    if body.parent:
        obj.parent = body.parent
        obj.matrix_world = mathutils.Matrix.Identity(4)
    print('details: %d parts, %d triangles' % (len(SPECS[car]), sum(len(p.vertices) - 2 for p in me.polygons)))
    return path


def export(path):
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.export_scene.gltf(filepath=path, export_format='GLTF_SEPARATE',
                              export_image_format='JPEG', export_jpeg_quality=88, export_apply=True)
    from PIL import Image
    for f in os.listdir(os.path.dirname(path)):
        if f.lower().endswith('.jpg'):
            p = os.path.join(os.path.dirname(path), f)
            Image.open(p).convert('RGB').save(p, quality=88, optimize=True)
    print('saved', path)


car = sys.argv[1]
p = build(car)
if '--check' not in sys.argv:
    export(p)
