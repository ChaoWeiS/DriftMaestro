"""Preview renders of a built car (Cycles, CPU): side, front, rear (orthographic, to hold against
the photos), and the game's chase view and a front three-quarter view. A sheet puts the photos
and the renders side by side."""
import bpy, math, os
from mathutils import Vector


def _setup(colour):
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'
    sc.cycles.device = 'CPU'
    sc.cycles.samples = 24
    sc.cycles.use_denoising = True
    sc.render.film_transparent = False
    sc.view_settings.view_transform = 'AgX'
    w = bpy.data.worlds.new('w')
    sc.world = w
    w.use_nodes = True
    nt = w.node_tree
    bg = nt.nodes['Background']
    sky = nt.nodes.new('ShaderNodeTexSky') if False else None
    grad = nt.nodes.new('ShaderNodeTexGradient')
    tc = nt.nodes.new('ShaderNodeTexCoord')
    sep = nt.nodes.new('ShaderNodeSeparateXYZ')
    ramp = nt.nodes.new('ShaderNodeValToRGB')
    nt.links.new(tc.outputs['Generated'], sep.inputs[0])
    nt.links.new(sep.outputs['Z'], ramp.inputs[0])
    ramp.color_ramp.elements[0].position = 0.45
    ramp.color_ramp.elements[0].color = (0.25, 0.25, 0.27, 1)
    ramp.color_ramp.elements[1].position = 0.75
    ramp.color_ramp.elements[1].color = (0.9, 0.92, 0.95, 1)
    nt.links.new(ramp.outputs[0], bg.inputs['Color'])
    bg.inputs['Strength'].default_value = 0.55
    sun = bpy.data.lights.new('sun', 'SUN')
    sun.energy = 4.5
    sun.angle = math.radians(8)
    so = bpy.data.objects.new('sun', sun)
    so.rotation_euler = (math.radians(50), math.radians(10), math.radians(-40))
    bpy.context.scene.collection.objects.link(so)
    # floor
    me = bpy.data.meshes.new('floor')
    me.from_pydata([(-30, -30, 0), (30, -30, 0), (30, 30, 0), (-30, 30, 0)], [], [(0, 1, 2, 3)])
    fl = bpy.data.objects.new('floor', me)
    m = bpy.data.materials.new('floor')
    m.use_nodes = True
    b = next(n for n in m.node_tree.nodes if n.type == 'BSDF_PRINCIPLED')
    b.inputs['Base Color'].default_value = (0.35, 0.35, 0.36, 1)
    b.inputs['Roughness'].default_value = 0.8
    me.materials.append(m)
    bpy.context.scene.collection.objects.link(fl)
    if 'paint' in bpy.data.materials:
        b = next(n for n in bpy.data.materials['paint'].node_tree.nodes if n.type == 'BSDF_PRINCIPLED')
        b.inputs['Base Color'].default_value = (*colour, 1)
        b.inputs['Coat Weight'].default_value = 0.6
    return fl


def _cam(name, loc, look, ortho=None, lens=40):
    c = bpy.data.cameras.new(name)
    if ortho:
        c.type = 'ORTHO'
        c.ortho_scale = ortho
    else:
        c.lens = lens
    o = bpy.data.objects.new(name, c)
    o.location = loc
    d = Vector(look) - Vector(loc)
    o.rotation_euler = d.to_track_quat('-Z', 'Y').to_euler()
    bpy.context.scene.collection.objects.link(o)
    return o


def views(car, out, S, textured=False):
    os.makedirs(out, exist_ok=True)
    _setup(S.get('preview_colour', (0.02, 0.07, 0.32)))
    sc = bpy.context.scene
    shots = [
        ('side', (-12, 0, 0.7), (0, 0, 0.7), 5.2, (960, 400)),
        ('front', (0, -8.4, 1.0), (0, 0, 0.64), None, (640, 480)),
        ('rear', (0, 8.4, 1.0), (0, 0, 0.66), None, (640, 480)),
        ('chase', (1.6, 6.3, 2.0), (0, 0, 0.7), None, (960, 540)),
        ('front34', (-3.6, -4.6, 1.3), (0, 0, 0.6), None, (960, 540)),
    ]
    files = {}
    fl = bpy.data.objects['floor']
    for name, loc, look, ortho, res in shots:
        sc.render.film_transparent = bool(ortho) or name in ('front', 'rear')
        fl.hide_render = bool(ortho) or name in ('front', 'rear')
        cam = _cam(name, loc, look, ortho, lens=95 if name in ('front', 'rear') else 40)
        sc.camera = cam
        sc.render.resolution_x, sc.render.resolution_y = res
        p = os.path.join(out, '%s_%s.png' % (car, name))
        sc.render.filepath = p
        bpy.ops.render.render(write_still=True)
        files[name] = p
    sheet(car, out, files, S)


def sheet(car, out, files, S):
    from PIL import Image
    rows = []
    photos = S.get('photos', {})
    for name in ('side', 'front', 'rear'):
        r = Image.open(files[name])
        bgc = Image.new('RGBA', r.size, (150, 152, 158, 255))
        r = Image.alpha_composite(bgc, r.convert('RGBA')).convert('RGB')
        if name in photos and os.path.exists(photos[name]):
            ph = Image.open(photos[name]).convert('RGB')
            h = r.height
            ph = ph.resize((int(ph.width * h / ph.height), h))
            row = Image.new('RGB', (ph.width + r.width + 10, h), (255, 255, 255))
            row.paste(ph, (0, 0))
            row.paste(r, (ph.width + 10, 0))
        else:
            row = r
        rows.append(row)
    for name in ('chase', 'front34'):
        rows.append(Image.open(files[name]).convert('RGB'))
    W = max(r.width for r in rows)
    H = sum(r.height for r in rows) + 10 * len(rows)
    im = Image.new('RGB', (W, H), (255, 255, 255))
    y = 0
    for r in rows:
        im.paste(r, (0, y))
        y += r.height + 10
    im.save(os.path.join(out, '%s_sheet.jpg' % car), quality=85)
    print('sheet', os.path.join(out, '%s_sheet.jpg' % car))
