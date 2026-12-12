"""Render top-down 2D sprites from a 3D car model.

Usage (Blender's Python, e.g. `pip install bpy` or run inside Blender):
    python render_sprites.py path/to/car.glb out_dir [--ppm 128]

The car .glb must follow the project convention:
  * metres, front facing Blender -Y (glTF/Godot +Z), up +Z
  * an object per wheel named Wheel_FL, Wheel_FR, Wheel_RL, Wheel_RR

Writes to out_dir:
  body.png    car body seen from above, front pointing right (+X), wheels hidden
  wheel.png   one wheel seen from above (tilted to show the rim on its top edge),
              rolling direction along +X; flip vertically for right-side wheels
  car.json    pixels-per-metre, sprite sizes and wheel offsets (metres, Godot 2D axes)
Run make_masks.py afterwards for the paint mask and drop shadow.
"""
import bpy, sys, math, json, os
from mathutils import Vector

args = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
src, out = args[0], args[1]
ppm = int(args[args.index('--ppm') + 1]) if '--ppm' in args else 128
WHEEL_TILT_DEG = 0
os.makedirs(out, exist_ok=True)

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src)
sc = bpy.context.scene
bpy.context.view_layer.update()

wheels = {n: bpy.data.objects[n] for n in ('Wheel_FL', 'Wheel_FR', 'Wheel_RL', 'Wheel_RR')}

# matte everything down: glossy reflections of an overhead light turn into
# white blotches that look wrong once the sprite rotates
for m in bpy.data.materials:
    if not m.use_nodes:
        continue
    for nd in m.node_tree.nodes:
        if nd.type == 'BSDF_PRINCIPLED':
            r = nd.inputs['Roughness']
            for link in list(r.links):
                m.node_tree.links.remove(link)
            r.default_value = 0.75
            nd.inputs['Specular IOR Level'].default_value = 0.15
            if 'Coat Weight' in nd.inputs:
                nd.inputs['Coat Weight'].default_value = 0.0
            mt = nd.inputs['Metallic']
            for link in list(mt.links):
                m.node_tree.links.remove(link)
            mt.default_value = 0.0
meshes = [o for o in sc.objects if o.type == 'MESH']

# photo-built cars (a paint_uv.png beside the model): flat "paint" parts take the texture's own
# paint colour, and bright paint (white cars) is rendered a little darker so the sprite keeps its
# shading under the recolour instead of clipping to flat white
_puv = os.path.join(os.path.dirname(src), 'paint_uv.png')
_col = os.path.join(os.path.dirname(src), 'body_col.jpg')
if os.path.exists(_puv) and os.path.exists(_col):
    import numpy as np
    from PIL import Image as _I
    _m = np.asarray(_I.open(_puv).convert('L')) > 128
    _c = np.asarray(_I.open(_col).convert('RGB').resize(_m.shape[::-1])).astype(np.float32) / 255
    _lin = np.where(_c <= 0.04045, _c / 12.92, ((_c + 0.055) / 1.055) ** 2.4)
    _med = np.median(_lin[_m], axis=0) if _m.any() else np.array([0.5, 0.5, 0.5])
    for m in bpy.data.materials:
        if m.name.split('.')[0] == 'paint' and m.use_nodes:
            for nd in m.node_tree.nodes:
                if nd.type == 'BSDF_PRINCIPLED':
                    nd.inputs['Base Color'].default_value = (*_med, 1)
    _l = float(_med @ np.array([0.2126, 0.7152, 0.0722]))
    sc.view_settings.exposure = min(0.0, math.log2(0.42 / max(_l, 1e-3)))
    print('paint colour', _med, 'exposure', sc.view_settings.exposure)
body_parts = [o for o in meshes if o.name not in wheels and not o.name.startswith('Brake_')]

def bounds(objs):
    pts = [o.matrix_world @ Vector(c) for o in objs for c in o.bound_box]
    return (Vector([min(p[i] for p in pts) for i in range(3)]),
            Vector([max(p[i] for p in pts) for i in range(3)]))

# ---- render setup: transparent, light from straight above so the baked
# shading looks right whichever way the sprite is rotated in game
sc.render.engine = 'CYCLES'
sc.cycles.samples = 48
sc.cycles.use_denoising = True
sc.cycles.device = 'CPU'
sc.render.film_transparent = True
sc.render.image_settings.file_format = 'PNG'
sc.render.image_settings.color_mode = 'RGBA'
sc.view_settings.view_transform = 'Standard'
w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
bg = w.node_tree.nodes['Background']; bg.inputs[0].default_value = (1, 1, 1, 1); bg.inputs[1].default_value = 0.55
sun = bpy.data.objects.new('sun', bpy.data.lights.new('sun', 'SUN'))
sun.data.energy = 2.2; sun.data.angle = math.radians(25)
sc.collection.objects.link(sun)                      # default orientation points straight down

cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam'))
cam.data.type = 'ORTHO'
sc.collection.objects.link(cam); sc.camera = cam
# camera looks down; image right = world -Y (the car's front), image up = world +X (car's left)
cam.rotation_euler = (0, 0, math.radians(-90))

def shoot(objs, path, margin=0.15):
    for o in meshes:
        o.hide_render = o not in objs
    mn, mx = bounds(objs)
    w_m = (mx.y - mn.y) + 2 * margin            # along car length -> image width
    h_m = (mx.x - mn.x) + 2 * margin            # across car -> image height
    # keep the car's origin at the image centre so rotation pivots correctly
    w_m = 2 * max(abs(mn.y), abs(mx.y)) + 2 * margin
    h_m = 2 * max(abs(mn.x), abs(mx.x)) + 2 * margin
    sc.render.resolution_x = int(round(w_m * ppm)); sc.render.resolution_y = int(round(h_m * ppm))
    cam.data.ortho_scale = max(w_m, h_m)
    cam.location = (0, 0, mx.z + 5)
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    return sc.render.resolution_x, sc.render.resolution_y

body_size = shoot(body_parts, os.path.join(out, 'body.png'))

# normal map of the body, same framing: which way each bit of surface faces, so the game can
# light the car from a fixed sun as it turns (and tilt the light for body roll).
# Image space: red = towards the front (image right), green = towards the car's left (image up),
# blue = straight up at the camera. Colour = normal * 0.5 + 0.5, no colour management.
nm = bpy.data.materials.new('normal_out'); nm.use_nodes = True
nt = nm.node_tree; nt.nodes.clear()
geo = nt.nodes.new('ShaderNodeNewGeometry')
vt = nt.nodes.new('ShaderNodeVectorTransform'); vt.vector_type = 'NORMAL'
vt.convert_from = 'WORLD'; vt.convert_to = 'CAMERA'
mul = nt.nodes.new('ShaderNodeVectorMath'); mul.operation = 'MULTIPLY_ADD'
mul.inputs[1].default_value = (0.5, 0.5, 0.5); mul.inputs[2].default_value = (0.5, 0.5, 0.5)
em = nt.nodes.new('ShaderNodeEmission'); em.inputs['Strength'].default_value = 1.0
outn = nt.nodes.new('ShaderNodeOutputMaterial')
nt.links.new(geo.outputs['Normal'], vt.inputs['Vector'])
nt.links.new(vt.outputs['Vector'], mul.inputs[0])
nt.links.new(mul.outputs['Vector'], em.inputs['Color'])
nt.links.new(em.outputs['Emission'], outn.inputs['Surface'])
bpy.context.view_layer.material_override = nm
saved_samples, saved_denoise = sc.cycles.samples, sc.cycles.use_denoising
sc.cycles.samples = 8; sc.cycles.use_denoising = False
sc.render.dither_intensity = 0.0
sc.view_settings.look = 'None'
saved_vt = sc.view_settings.view_transform
sc.view_settings.view_transform = 'Raw'          # store the numbers exactly, no display curve
saved_exp = sc.view_settings.exposure; sc.view_settings.exposure = 0.0
shoot(body_parts, os.path.join(out, 'normal.png'))
sc.view_settings.view_transform = saved_vt
sc.view_settings.exposure = saved_exp
bpy.context.view_layer.material_override = None
sc.cycles.samples, sc.cycles.use_denoising = saved_samples, saved_denoise

# paint mask, same framing: for a model with a paint_uv.png next to it (the photo-built cars),
# the textured surfaces show that mask, flat "paint" parts are white and everything else black.
# make_masks.py --rendered then uses it instead of guessing the paint by colour.
puv = os.path.join(os.path.dirname(src), 'paint_uv.png')
# flat-coloured models (tools/toon_car.py) have no paint_uv.png: their "paint" material is the mask
has_flat_paint = any(m.name.split('.')[0] == 'paint' for m in bpy.data.materials)
if os.path.exists(puv) or has_flat_paint:
    pimg = None
    if os.path.exists(puv):
        pimg = bpy.data.images.load(puv); pimg.colorspace_settings.name = 'Non-Color'
    def flat(name, v):
        m = bpy.data.materials.new(name); m.use_nodes = True; t = m.node_tree; t.nodes.clear()
        e = t.nodes.new('ShaderNodeEmission'); e.inputs['Color'].default_value = (v, v, v, 1)
        o = t.nodes.new('ShaderNodeOutputMaterial'); t.links.new(e.outputs[0], o.inputs['Surface'])
        return m
    black, white = flat('mask_black', 0.0), flat('mask_white', 1.0)
    tex_m = bpy.data.materials.new('mask_tex'); tex_m.use_nodes = True; t = tex_m.node_tree; t.nodes.clear()
    ti = t.nodes.new('ShaderNodeTexImage'); ti.image = pimg
    e = t.nodes.new('ShaderNodeEmission'); o = t.nodes.new('ShaderNodeOutputMaterial')
    t.links.new(ti.outputs['Color'], e.inputs['Color']); t.links.new(e.outputs[0], o.inputs['Surface'])
    for ob in body_parts:
        for slot in ob.material_slots:
            m = slot.material
            textured = pimg is not None and m and m.use_nodes and any(n.type == 'TEX_IMAGE' and n.image for n in m.node_tree.nodes)
            slot.material = tex_m if textured else (white if m and m.name.split('.')[0] == 'paint' else black)
    sc.cycles.samples = 8; sc.cycles.use_denoising = False
    sc.view_settings.view_transform = 'Raw'; sc.view_settings.exposure = 0.0
    shoot(body_parts, os.path.join(out, 'paint_mask_render.png'))
    sc.view_settings.view_transform = saved_vt

sc.view_settings.exposure = 0.0
sc.cycles.samples, sc.cycles.use_denoising = saved_samples, saved_denoise
# one wheel: a clean procedural tyre + rim matched to the model wheel's size,
# so the visible edge is perfectly straight (AI-made rims have wobbly lips)
wl = wheels['Wheel_FL']
saved = wl.matrix_world.copy()
mn, mx = bounds([wl])
radius = (mx.z - mn.z) / 2
width = mx.x - mn.x
import bmesh
def lathe(name, prof, colour, rough=0.8):
    bm = bmesh.new()
    vs = [bm.verts.new((x, 0, r)) for x, r in prof]
    es = [bm.edges.new((vs[i], vs[i + 1])) for i in range(len(vs) - 1)]
    bmesh.ops.spin(bm, geom=vs + es, cent=(0, 0, 0), axis=(1, 0, 0), angle=2 * math.pi, steps=64)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-6)
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    for poly in me.polygons: poly.use_smooth = True
    m = bpy.data.materials.new(name); m.use_nodes = True
    nd = m.node_tree.nodes['Principled BSDF']
    nd.inputs['Base Color'].default_value = (*colour, 1); nd.inputs['Roughness'].default_value = rough
    me.materials.append(m)
    ob = bpy.data.objects.new(name, me); sc.collection.objects.link(ob)
    return ob
h, R = width / 2, radius
tyre = lathe('CleanTyre', [(-h, R * 0.70), (-h, R * 0.92), (-h * 0.85, R), (h * 0.85, R), (h, R * 0.92), (h, R * 0.74)],
             (0.035, 0.035, 0.035))
rim = lathe('CleanRim', [(h + 0.017, 0.0), (h + 0.022, R * 0.66), (h + 0.022, R * 0.76), (h * 0.80, R * 0.76)],
            (0.72, 0.73, 0.76), 0.45)
clean = bpy.data.objects.new('CleanWheel', None); sc.collection.objects.link(clean)
tyre.parent = clean; rim.parent = clean
meshes += [tyre, rim]
# tilt the axle up a touch so a thin strip of rim shows from above; the rim
# ends up on the image's top edge = the car's left. Flip vertically for right-side wheels.
clean.rotation_euler = (0, -math.radians(WHEEL_TILT_DEG), 0)
bpy.context.view_layer.update()
wheel_size = shoot([tyre, rim], os.path.join(out, 'wheel.png'), margin=0.04)

# Godot 2D axes: x = forward (Blender -Y), y = car's right (Blender -X)
offsets = {n: [round(-saved_loc.y, 4), round(-saved_loc.x, 4)]
           for n, saved_loc in ((n, (saved if n == 'Wheel_FL' else o.matrix_world).to_translation())
                                for n, o in wheels.items())}
json.dump({'pixels_per_metre': ppm, 'body_px': body_size, 'wheel_px': wheel_size,
           'wheel_offsets_m': offsets}, open(os.path.join(out, 'car.json'), 'w'), indent=2)
print('DONE', body_size, wheel_size, offsets)
