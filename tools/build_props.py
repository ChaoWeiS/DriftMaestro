"""Scenery props for the tracks: trees, bushes and rocks, for the 3D view and the top-down view.

    python3 -I tools/build_props.py            (Blender's bpy module; run from the repo root)

Sources (art_source/props):
  camgame_props.glb  CamGame-Noah's race forest set (one shared texture atlas)
  gray_rocks.glb     six grey rocks in one mesh (split into separate rocks here)

Makes
  assets/models/props/props.gltf (+ .bin)              every kind as <kind>_near and <kind>_far meshes,
                                                      in metres, base at y = 0, centred on its trunk/middle,
                                                      coloured per face from the full model (no textures)
  assets/props2d/<kind>.png, <kind>_shadow.png        top-down pictures of each kind at 8 headings (a strip),
                                                      lit by the 2D sun, and its shadow on the ground
  assets/props2d/props.json                           per kind: width, height, frames, picture rects (metres)
"""
import bpy, bmesh, json, math, os, sys
import mathutils
from PIL import Image

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
SRC = os.path.join(ROOT, 'art_source', 'props')
OUT3D = os.path.join(ROOT, 'assets', 'models', 'props')
OUT2D = os.path.join(ROOT, 'assets', 'props2d')
PX_PER_M = 20            # top-down picture resolution

# kind: (source object, real height in metres, near triangles, far triangles (0 = none))
CAMGAME = {
    'pine':       ('pine', 13.0, 1100, 90),
    'oak':        ('oak', 9.5, 1300, 110),
    'bare':       ('bare', 8.0, 700, 70),
    'bush':       ('bush', 1.5, 350, 0),
    'bush2':      ('bush2', 1.1, 260, 0),
    'flowerbush': ('flowerbush', 1.0, 260, 0),
    'stump':      ('stump', 0.7, 200, 0),
    'log':        ('log', 0.9, 200, 0),
    'boulder':    ('boulder', 1.6, 300, 40),
    'rockpile':   ('rockpile', 5.5, 1200, 120),
}
ROCK_HEIGHT = 1.2
FOLIAGE = {'pine', 'oak', 'bare', 'bush', 'bush2', 'flowerbush'}
FOLIAGE_TINT = (0.8, 0.96, 0.7)   # the set's leaves are rather autumn-yellow for a mountain road
FOLIAGE_GAIN = 1.8                # the 3D leaves a little brighter (unlit by the texture's baked light)         # the grey rocks (scaled again per placement)
ROCK_TRIS = (320, 40)


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def tris(o):
    return sum(len(p.vertices) - 2 for p in o.data.polygons)


def decimate(o, target):
    t = tris(o)
    if target <= 0 or t <= target:
        return
    # a few passes: one big collapse leaves holes in thin leaves
    for _ in range(8):
        before = tris(o)
        if before <= target * 1.05:
            break
        m = o.modifiers.new('d', 'DECIMATE')
        m.ratio = max(target / before, 0.35)
        m.use_collapse_triangulate = True
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.modifier_apply(modifier='d')
        if tris(o) > before * 0.97:
            break           # can't go lower (loose bits): keep what it got to
    print('    %s: %d -> %d tris' % (o.name, t, tris(o)), flush=True)


def normalise(o, height):
    """Apply transforms, put the base at z=0 and the middle at x=y=0, scale to `height` metres."""
    bpy.context.view_layer.objects.active = o
    o.select_set(True)
    o.parent = None
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    vs = [v.co for v in o.data.vertices]
    mn = mathutils.Vector([min(v[k] for v in vs) for k in range(3)])
    mx = mathutils.Vector([max(v[k] for v in vs) for k in range(3)])
    s = height / (mx.z - mn.z)
    # centre on the lowest part (the trunk or the base), not the bounding box: trees lean
    low = [v for v in vs if v.z < mn.z + (mx.z - mn.z) * 0.08]
    cx = sum(v.x for v in low) / len(low)
    cy = sum(v.y for v in low) / len(low)
    for v in o.data.vertices:
        v.co = mathutils.Vector(((v.co.x - cx) * s, (v.co.y - cy) * s, (v.co.z - mn.z) * s))
    o.location = (0, 0, 0)
    o.select_set(False)


def base_image(o):
    """The object's base colour texture as an RGBA float array (rows from the bottom)."""
    import numpy as np
    m = o.material_slots[0].material
    bsdf = next(nd for nd in m.node_tree.nodes if nd.type == 'BSDF_PRINCIPLED')
    link = bsdf.inputs['Base Color'].links[0]
    nd = link.from_node
    while nd.type != 'TEX_IMAGE':
        nd = next(l.from_node for inp in nd.inputs for l in inp.links)
    img = nd.image
    if img.name not in _images:
        _images[img.name] = np.array(img.pixels[:], dtype=np.float32).reshape(img.size[1], img.size[0], 4)
    return _images[img.name]


_images = {}


def bake_colours(lo, hi, tint=(1, 1, 1)):
    """Colour each face of the light mesh from the full model's texture (no texture needed then:
    decimating ruins the shared atlas's UVs)."""
    from mathutils.bvhtree import BVHTree
    from mathutils.interpolate import poly_3d_calc
    pix = base_image(hi)
    h, w = pix.shape[:2]
    dg = bpy.context.evaluated_depsgraph_get()
    bvh = BVHTree.FromObject(hi, dg)
    hm = hi.data
    uvl = hm.uv_layers.active.data
    attr = lo.data.color_attributes.new('Col', 'BYTE_COLOR', 'CORNER')
    for poly in lo.data.polygons:
        vs = [lo.data.vertices[k].co for k in poly.vertices]
        c = poly.center
        samples = [c] + [(c * 2 + v) / 3 for v in vs]
        acc = [0.0, 0.0, 0.0]
        for q in samples:
            loc, nrm, fi, dist = bvh.find_nearest(q)
            if fi is None:
                continue
            hp = hm.polygons[fi]
            wts = poly_3d_calc([hm.vertices[k].co for k in hp.vertices], loc)
            u = sum(wt * uvl[li].uv.x for wt, li in zip(wts, hp.loop_indices))
            v = sum(wt * uvl[li].uv.y for wt, li in zip(wts, hp.loop_indices))
            px = pix[min(h - 1, max(0, int((v % 1.0) * h))), min(w - 1, max(0, int((u % 1.0) * w)))]
            for k in range(3):        # texture pixels are sRGB; the colour attribute wants linear
                c = float(px[k])
                acc[k] += c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
        col = tuple(acc[k] / len(samples) * tint[k] for k in range(3)) + (1.0,)
        for li in poly.loop_indices:
            attr.data[li].color = col


def vc_material():
    m = bpy.data.materials.new('props_vc')
    m.use_nodes = True
    nt = m.node_tree
    bsdf = next(nd for nd in nt.nodes if nd.type == 'BSDF_PRINCIPLED')
    ca = nt.nodes.new('ShaderNodeVertexColor')
    ca.layer_name = 'Col'
    nt.links.new(ca.outputs['Color'], bsdf.inputs['Base Color'])
    bsdf.inputs['Metallic'].default_value = 0.0
    bsdf.inputs['Roughness'].default_value = 0.95
    return m


def light_copy(o, name, target):
    n = copy(o, name)
    decimate(n, target)
    leafy = name.rsplit('_', 1)[0] in FOLIAGE
    bake_colours(n, o, tuple(f * FOLIAGE_GAIN for f in FOLIAGE_TINT) if leafy else (1.15, 1.15, 1.15))
    for p in n.data.polygons:
        p.use_smooth = False
    return n


def copy(o, name):
    c = o.copy()
    c.data = o.data.copy()
    c.name = name
    c.data.name = name
    bpy.context.scene.collection.objects.link(c)
    return c


def build():
    os.makedirs(OUT3D, exist_ok=True)
    os.makedirs(OUT2D, exist_ok=True)
    reset()
    bpy.ops.import_scene.gltf(filepath=os.path.join(SRC, 'camgame_props.glb'))
    src = {o.name: o for o in bpy.context.scene.objects if o.type == 'MESH'}
    keep = []
    full = {}             # kind -> the full model (for the top-down pictures)
    heights = {}
    for kind, (name, h, near, far) in CAMGAME.items():
        o = src[name]
        normalise(o, h)
        keep.append(light_copy(o, kind + '_near', near))
        if far:
            keep.append(light_copy(o, kind + '_far', far))
        full[kind] = o
        heights[kind] = h
    # the grey rocks: one mesh of six, split by loose parts
    bpy.ops.import_scene.gltf(filepath=os.path.join(SRC, 'gray_rocks.glb'))
    g = [o for o in bpy.context.selected_objects if o.type == 'MESH'][0]
    bpy.context.view_layer.objects.active = g
    bpy.ops.object.select_all(action='DESELECT')
    g.select_set(True)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.mesh.separate(type='LOOSE')
    bpy.ops.object.mode_set(mode='OBJECT')
    loose = [o for o in bpy.context.selected_objects if o.type == 'MESH']
    # a rock can be several loose shells: join the shells whose boxes overlap into one rock
    # (the six sit in a 3 x 2 grid standing up in x/z)
    def box(o):
        vs = [o.matrix_world @ v.co for v in o.data.vertices]
        return [min(v.x for v in vs), min(v.z for v in vs), max(v.x for v in vs), max(v.z for v in vs)]
    groups = []
    for o in sorted(loose, key=lambda o: -len(o.data.vertices)):
        b = box(o)
        for gr in groups:
            g0 = gr['box']
            if b[0] < g0[2] and b[2] > g0[0] and b[1] < g0[3] and b[3] > g0[1]:
                gr['objs'].append(o)
                gr['box'] = [min(b[0], g0[0]), min(b[1], g0[1]), max(b[2], g0[2]), max(b[3], g0[3])]
                break
        else:
            groups.append({'box': b, 'objs': [o]})
    parts = []
    for gr in groups:
        if sum(len(o.data.vertices) for o in gr['objs']) < 200:
            for o in gr['objs']:
                bpy.data.objects.remove(o, do_unlink=True)
            continue
        bpy.ops.object.select_all(action='DESELECT')
        for o in gr['objs']:
            o.select_set(True)
        bpy.context.view_layer.objects.active = gr['objs'][0]
        if len(gr['objs']) > 1:
            bpy.ops.object.join()
        parts.append(bpy.context.view_layer.objects.active)
    parts.sort(key=lambda o: (-round(box(o)[1], 1), box(o)[0]))
    # the source is upright already (glTF y-up -> Blender z-up); each loose part is one rock
    for k, o in enumerate(parts):
        kind = 'rock%d' % (k + 1)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.origin_set(type='ORIGIN_GEOMETRY')
        normalise(o, ROCK_HEIGHT)
        keep.append(light_copy(o, kind + '_near', ROCK_TRIS[0]))
        keep.append(light_copy(o, kind + '_far', ROCK_TRIS[1]))
        full[kind] = o
        heights[kind] = ROCK_HEIGHT
    print('rocks:', len(parts), flush=True)
    # drop everything else
    for o in list(bpy.context.scene.objects):
        if o not in keep and o not in full.values():
            bpy.data.objects.remove(o, do_unlink=True)
    vc = vc_material()
    for o in keep:
        o.data.materials.clear()
        o.data.materials.append(vc)
        print('  %-16s %5d tris' % (o.name, tris(o)))
    return keep, full, heights


def export(keep):
    for f in os.listdir(OUT3D):
        os.remove(os.path.join(OUT3D, f))
    bpy.ops.object.select_all(action='DESELECT')
    for o in keep:
        o.select_set(True)
    path = os.path.join(OUT3D, 'props.gltf')
    bpy.ops.export_scene.gltf(filepath=path, export_format='GLTF_SEPARATE', use_selection=True,
                              export_materials='EXPORT', export_apply=True)


FRAMES = 8                # each prop pictured turned to 8 headings (placements use only these)
SUN = (-0.5, -0.42, 0.76)  # car.gd SUN: 2D axes (x right, y down), z up
SHADOW_ALPHA = 140         # darkest shadow, as the cars' drop shadows (assets/sprites/cars/*/shadow.png)
BODY_PX, SHADOW_PX = 20, 8 # pixels per metre


def top_down(full, heights):
    """Pictures from straight above for the top-down view. Each kind is turned to each of FRAMES
    headings first and then lit by the one sun, so the lit side and the shadow always face the
    same way on screen. Two strips per kind: the prop itself (<kind>.png) and its shadow on the
    ground (<kind>_shadow.png, drawn under everything)."""
    from PIL import ImageFilter
    sc = bpy.context.scene
    for o in sc.objects:
        o.hide_render = True
    sc.render.engine = 'CYCLES'
    sc.cycles.device = 'CPU'
    sc.cycles.use_denoising = False
    sc.render.use_persistent_data = True
    sc.render.film_transparent = True
    sc.view_settings.view_transform = 'Standard'
    w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
    w.node_tree.nodes['Background'].inputs[0].default_value = (0.62, 0.66, 0.72, 1)
    w.node_tree.nodes['Background'].inputs[1].default_value = 0.55
    sun = bpy.data.objects.new('sun', bpy.data.lights.new('sun', 'SUN'))
    sc.collection.objects.link(sun)
    sun.data.energy = 3.2
    sun.data.angle = math.radians(4.0)
    to_sun = mathutils.Vector((SUN[0], -SUN[1], SUN[2])).normalized()     # Blender y = -2D y
    sun.rotation_euler = (-to_sun).to_track_quat('-Z', 'Y').to_euler()
    bpy.ops.mesh.primitive_plane_add(size=400)
    ground = bpy.context.active_object
    ground.is_shadow_catcher = True
    cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam'))
    sc.collection.objects.link(cam)
    sc.camera = cam
    cam.data.type = 'ORTHO'
    cam.rotation_euler = (0, 0, 0)          # looking down, image up = +y (2D up)
    # a shadow lands this far from the point above it, per metre of height (in 2D axes)
    lean = (-SUN[0] / SUN[2], -SUN[1] / SUN[2])

    def shoot(rect, px_per_m, path):
        """Render the 2D-axes rect [x, y, w, h] (metres, y down) to path."""
        x, y, rw, rh = rect
        px_w = max(8, int(round(rw * px_per_m))); px_h = max(8, int(round(rh * px_per_m)))
        sc.render.resolution_x, sc.render.resolution_y = px_w, px_h
        cam.data.ortho_scale = max(rw, rh)
        cam.location = (x + rw / 2, -(y + rh / 2), 60.0)
        sc.render.filepath = path
        bpy.ops.render.render(write_still=True)
        return Image.open(path).convert('RGBA')

    info = {}
    tmp = '/tmp/build_props_frame.png'
    for kind, o in full.items():
        o.hide_render = False
        o.rotation_mode = 'XYZ'             # imported glTF objects turn by quaternion otherwise
        vs = [o.matrix_world @ v.co for v in o.data.vertices]
        r = max(math.hypot(v.x, v.y) for v in vs) * 1.03    # any heading fits in this circle
        top = max(v.z for v in vs)
        body = [-r, -r, 2 * r, 2 * r]
        sx, sy = lean[0] * top, lean[1] * top
        shadow = [-r + min(0, sx), -r + min(0, sy), 2 * r + abs(sx), 2 * r + abs(sy)]
        big = max(body[2], body[3])
        bpx = min(BODY_PX, 240 / big)                       # keep pictures a sensible size
        spx = min(SHADOW_PX, 160 / max(shadow[2], shadow[3]))
        bodies, shadows = [], []
        for f in range(FRAMES):
            o.rotation_euler = (0, 0, f * 2 * math.pi / FRAMES)
            # the prop itself: lit, self-shadowed, no ground
            ground.hide_render = True
            o.visible_camera = True
            sc.cycles.samples = 24
            bodies.append(shoot(body, bpx, tmp))
            # its shadow: the ground catches it, the prop itself unseen
            ground.hide_render = False
            o.visible_camera = False
            sc.cycles.samples = 12
            im = shoot(shadow, spx, tmp)
            a = im.split()[3].filter(ImageFilter.GaussianBlur(1.2))
            a = a.point(lambda v: min(255, int(v * SHADOW_ALPHA / 255 * 1.25)))
            sh = Image.new('RGBA', im.size, (0, 0, 0, 0)); sh.putalpha(a)
            shadows.append(sh)
        o.rotation_euler = (0, 0, 0)
        o.visible_camera = True
        o.hide_render = True
        for frames, suffix in ((bodies, ''), (shadows, '_shadow')):
            fw, fh = frames[0].size
            strip = Image.new('RGBA', (fw * FRAMES, fh), (0, 0, 0, 0))
            for k, im in enumerate(frames):
                strip.paste(im, (k * fw, 0))
            if suffix == '' and kind in FOLIAGE:
                # the same tint as the 3D models' leaves (pixels are sRGB here: tint^(1/2.2))
                rr, gg, bb, aa = strip.split()
                rr, gg, bb = [ch.point(lambda v, f=f: min(255, int(v * f ** (1 / 2.2)))) for ch, f in zip((rr, gg, bb), FOLIAGE_TINT)]
                strip = Image.merge('RGBA', (rr, gg, bb, aa))
            strip.save(os.path.join(OUT2D, kind + suffix + '.png'))
        info[kind] = {'size': round(2 * r, 3), 'height': heights[kind], 'frames': FRAMES,
                      'body': [round(v, 3) for v in body], 'shadow': [round(v, 3) for v in shadow]}
        print('pictured', kind, flush=True)
    with open(os.path.join(OUT2D, 'props.json'), 'w') as f:
        json.dump(info, f, indent=1)


keep, full, heights = build()
export(keep)
if '--no-pictures' not in sys.argv:
    top_down(full, heights)
