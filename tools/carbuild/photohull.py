"""Build a car body straight from its photos: the body is the shape whose outline matches the side,
front and rear photos (each cut out of its background, then carved through a block of voxels with
the camera each photo was taken from), and the photos are projected back onto it as its texture.
A mask of the body-colour pixels lets the game repaint it (shaders/car_paint_3d.gdshader).

    python3 -I tools/carbuild/photohull.py <id> [--render dir] [--no-export]

The spec (tools/carbuild/specs/<id>_photo.py) gives the photos, their cameras (fitted from known
points: wheel centres, ground, roof, plate size), what to cut out of each outline (a wing, mirrors:
built as parts instead), the wheel arches, and the parts. Coordinates as build.py: car X across
(+ left), F forward, Z up; Blender (x, y, z) = (X, -F, Z).
"""
import os, sys, math, importlib.util
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..'))
sys.path.insert(0, HERE)


# --------------------------------------------------------------------------------------- cameras

def project(cam, X, F, Z):
    """Pixel (u, v) of car points for a photo's camera. Side photos see the car's right side (the
    nearer side for every point, as the car is symmetric); front/rear look along the car."""
    k = cam['kind']
    if k == 'side':
        d = cam['D'] - np.abs(X)
        u = cam['cu'] + cam['kx'] * (F - cam['F']) / d * cam.get('dir', 1)
        v = cam['cv'] - cam['ky'] * (Z - cam['Z']) / d
    elif k == 'front':
        d = cam['D'] - F
        u = cam['cu'] + cam['k'] * X / d          # facing the car: its left (+X) on the right
        v = cam['cv'] - cam['k'] * (Z - cam['Z']) / d
    else:
        d = cam['D'] + F
        u = cam['cu'] - cam['k'] * X / d
        v = cam['cv'] - cam['k'] * (Z - cam['Z']) / d
    return u, v


def load_mask(path, cam, cut):
    from rembg import remove, new_session
    cache = '/tmp/carbuild_masks/' + os.path.basename(path) + '.mask.png'
    if not os.path.exists(cache):
        os.makedirs(os.path.dirname(cache), exist_ok=True)
        m = remove(Image.open(path).convert('RGB'), session=new_session('isnet-general-use'), only_mask=True)
        m.save(cache)
    m = np.asarray(Image.open(cache)).astype(np.float32) / 255.0
    # the wall seen through the windows is not a hole in the car
    from scipy.ndimage import binary_fill_holes
    m = np.maximum(m, binary_fill_holes(m > 0.5).astype(np.float32))
    for (x0, y0, x1, y1) in cut:                       # wings, mirrors: added back as parts
        m[y0:y1, x0:x1] = 0
    if cam['kind'] != 'side':                          # the car is symmetric: average the halves
        H, W = m.shape
        cu = int(round(cam['cu']))
        fl = np.zeros_like(m)
        for x in range(W):
            xm = 2 * cu - x
            if 0 <= xm < W:
                fl[:, x] = m[:, xm]
            else:
                fl[:, x] = m[:, x]
        m = 0.5 * (m + fl)
    return m > 0.5


# ----------------------------------------------------------------------------------------- carve

def carve(S, step=0.01):
    xs = np.arange(-S['half_width'], S['half_width'] + 1e-6, step)
    fs = np.arange(S['rear'] - 0.12, S['front'] + 0.12 + 1e-6, step)
    zs = np.arange(0.0, S['height'] + 0.08, step)
    X, F, Z = np.meshgrid(xs, fs, zs, indexing='ij')
    inside = np.ones(X.shape, bool)
    for name in ('side', 'front', 'rear'):
        P = S['photos'][name]
        cam = P['cam']
        m = load_mask(P['file'], cam, P.get('cut', []))
        H, W = m.shape
        u, v = project(cam, X, F, Z)
        ui, vi = np.round(u).astype(np.int32), np.round(v).astype(np.int32)
        ok = (ui >= 0) & (ui < W) & (vi >= 0) & (vi < H)
        # outside the frame: the side photo may crop the car's ends (keep), the front and rear
        # photos only crop it at the bottom (keep); everywhere else outside is empty space
        if name == 'side':
            # past the left / right edge: the outline at the edge carries on (the near corners
            # of the bumpers are just out of frame)
            uc = np.clip(ui, 0, W - 1)
            okv = (vi >= 0) & (vi < H)
            keep = np.zeros(X.shape, bool)
            keep[okv] = m[vi[okv], uc[okv]]
            inside &= keep
            print('carved by', name, inside.sum())
            continue
        else:
            keep = vi >= H
        keep[ok] = m[vi[ok], ui[ok]]
        inside &= keep
        print('carved by', name, inside.sum())
    # the plan view has no photo: round the corners to the spec's outline
    if 'plan' in S:
        from build import curve
        W_ = curve(S['plan'])
        wf = np.array([W_(f) for f in fs])
        wlim = np.broadcast_to(wf[None, :, None], X.shape).copy()
        # from headlight height up the corners are cut further (where both photos put the
        # lamps' ends); the bumper below keeps the wider outline. Blended over 6 cm
        for (z0, z1, pts) in S.get('plan_bands', []):
            B_ = curve(pts)
            flo, fhi = min(p_[0] for p_ in pts), max(p_[0] for p_ in pts)
            wb = np.array([B_(f) if flo <= f <= fhi else 9.0 for f in fs])[None, :, None]   # only along its stretch
            zz = zs[None, None, :]
            s_ = np.clip(np.minimum((zz - (z0 - 0.06)) / 0.06, ((z1 + 0.06) - zz) / 0.06), 0, 1)
            wlim = np.minimum(wlim, wlim * (1 - s_) + np.minimum(wlim, wb) * s_)
        inside &= np.abs(X) <= wlim
    inside &= (F >= S['rear']) & (F <= S['front'])
    # wheel arches, carved with the rest: (axle, radius, centre height), outboard of well_inner
    for (fa, r, zc) in S['arches']:
        inside &= ~((np.abs(X) > S['well_inner']) & ((F - fa) ** 2 + (Z - zc) ** 2 < r * r))
    return inside, xs, fs, zs, step


def hull_mesh(inside, xs, fs, zs, step, target_faces):
    import trimesh
    from skimage import measure
    vol = np.pad(inside.astype(np.float32), 1)
    vol = gaussian(vol, 1.0)
    verts, faces, _, _ = measure.marching_cubes(vol, 0.5, spacing=(step, step, step))
    verts -= step                                       # the padding
    verts[:, 0] += xs[0]
    verts[:, 1] += fs[0]
    verts[:, 2] += zs[0]
    tm = trimesh.Trimesh(verts, faces, process=True)
    trimesh.smoothing.filter_taubin(tm, lamb=0.5, nu=-0.53, iterations=12)
    if not tm.is_watertight:
        trimesh.repair.fill_holes(tm)
    trimesh.repair.fix_normals(tm)                     # outward: the arch cutting needs it
    print('hull watertight', tm.is_watertight, 'volume %.2f' % tm.volume)
    return np.asarray(tm.vertices), np.asarray(tm.faces)


def gaussian(vol, s):
    from scipy.ndimage import gaussian_filter
    return gaussian_filter(vol, s)


# --------------------------------------------------------------------------------------- texture

def atlas(S, out_dir):
    """Side, front and rear photos side by side in one texture, plus flat patches for faces no
    photo sees (roof, bonnet top): body colour, and the spec's other finishes."""
    tiles = {}
    imgs = {n: Image.open(S['photos'][n]['file']).convert('RGB') for n in ('side', 'front', 'rear')}
    AW = 2048
    side = imgs['side']
    sh = int(side.height * AW / side.width)
    fw = AW // 2
    front, rear = imgs['front'], imgs['rear']
    fh = int(front.height * fw / front.width)
    rh = int(rear.height * fw / rear.width)
    AH = sh + max(fh, rh) + 96
    AH = 1 << (AH - 1).bit_length()                     # power of two
    at = Image.new('RGB', (AW, AH), (128, 128, 128))
    at.paste(side.resize((AW, sh), Image.LANCZOS), (0, 0))
    at.paste(front.resize((fw, fh), Image.LANCZOS), (0, sh))
    at.paste(rear.resize((fw, rh), Image.LANCZOS), (fw, sh))
    tiles['side'] = (0, 0, AW / side.width, AW, sh)
    tiles['front'] = (0, sh, fw / front.width, fw, fh)
    tiles['rear'] = (fw, sh, fw / rear.width, fw, rh)
    py = sh + max(fh, rh) + 16
    patches = {}
    x = 16
    for name, col in S['patches'].items():
        at.paste(Image.new('RGB', (64, 64), col), (x, py))
        patches[name] = ((x + 32) / AW, 1.0 - (py + 32) / AH)
        x += 96
    return at, tiles, patches, (AW, AH)


def paint_mask(at, S, patches, size):
    a = np.asarray(at).astype(np.float32) / 255.0
    mx, mn = a.max(axis=2), a.min(axis=2)
    sat = (mx - mn) / np.maximum(mx, 1e-3)
    lo, hi = S.get('paint_luma_range', (0.55, 1.01))
    m = ((mx >= lo) & (mx <= hi) & (sat < S.get('paint_sat', 0.18))).astype(np.float32)
    # the photos' background is not paint (only body faces sample the photo anyway)
    from scipy.ndimage import binary_opening, binary_closing
    m = binary_closing(binary_opening(m > 0.5, iterations=1), iterations=2).astype(np.float32)
    AW, AH = size
    for name, (pu, pv) in patches.items():
        x, y = int(pu * AW), int((1.0 - pv) * AH)
        m[y - 32:y + 32, x - 32:x + 32] = 1.0 if name == 'paint' else 0.0
    lin = np.where(a <= 0.04045, a / 12.92, ((a + 0.055) / 1.055) ** 2.4)
    l = (lin * [0.2126, 0.7152, 0.0722]).sum(axis=2)
    luma = float(np.median(l[m > 0.5]))
    return Image.fromarray((m * 255).astype(np.uint8)), luma


_frames = {}


def in_frame(P, cam, pts):
    if P['file'] not in _frames:
        _frames[P['file']] = Image.open(P['file']).size
    W, H = _frames[P['file']]
    X = pts[:, 0].copy()
    if cam['kind'] == 'side':
        X = -np.abs(X)
    u, v = project(cam, X, pts[:, 1], pts[:, 2])
    if not ((u >= 0) & (u < W) & (v >= 0) & (v < H)).all():
        return False
    for (x0, y0, x1, y1) in P.get('cut', []):         # a wing or mirror in the way
        if ((u >= x0) & (u < x1) & (v >= y0) & (v < y1)).any():
            return False
    return True


def face_uvs(S, V, Fc, N, tiles, patches, size):
    """Per face corner: which photo it takes its colour from, and where."""
    AW, AH = size
    cams = {n: S['photos'][n]['cam'] for n in ('side', 'front', 'rear')}
    uvs = []
    for fi, face in enumerate(Fc):
        n = N[fi]
        c = V[face].mean(axis=0)
        X, F, Z = c
        src = None
        override = S.get('face_rule') and S['face_rule'](X, F, Z, n)
        if override:
            src = override
        else:
            # toward each camera from this face
            score = {}
            for name, cam in cams.items():
                if name == 'side':
                    d = np.array([-1.0 if X <= 0 else 1.0, 0.0, 0.0])
                elif name == 'front':
                    d = np.array([0.0, cam['D'] - F, cam['Z'] - Z]); d /= np.linalg.norm(d)
                else:
                    d = np.array([0.0, -(cam['D'] + F), cam['Z'] - Z]); d /= np.linalg.norm(d)
                score[name] = float(np.dot(n, d))
            src = 'paint'
            if n[2] < S.get('top_nz', 1.01):
                for best in sorted(score, key=score.get, reverse=True):
                    if score[best] <= S.get('min_facing', 0.3):
                        break
                    if in_frame(S['photos'][best], cams[best], V[face]):
                        src = best
                        break
                else:
                    pass
                if src == 'paint' and Z < S.get('low_black', 0.3):
                    src = 'black'
        if src in patches:
            uvs.append([patches[src]] * len(face))
            continue
        x0, y0, sc, tw, th = tiles[src]
        cam = cams[src]
        row = []
        for vi in face:
            X, F, Z = V[vi]
            if src == 'side':
                X = -abs(X)
            u, v = project(cam, np.array(X), np.array(F), np.array(Z))
            px, py = x0 + float(u) * sc, y0 + float(v) * sc
            px = min(max(px, x0 + 1), x0 + tw - 2)
            py = min(max(py, y0 + 1), y0 + th - 2)
            row.append((px / AW, 1.0 - py / AH))
        uvs.append(row)
    return uvs


# ------------------------------------------------------------------------------------------ main

def cam_ray(cam, u, v):
    """Camera centre and the ray through pixel (u, v), in car coordinates (X, F, Z)."""
    k = cam['kind']
    if k == 'side':
        C = np.array([-cam['D'], cam['F'], cam['Z']])
        r = np.array([1.0, cam.get('dir', 1) * (u - cam['cu']) / cam['kx'], -(v - cam['cv']) / cam['ky']])
    elif k == 'front':
        C = np.array([0.0, cam['D'], cam['Z']])
        r = np.array([(u - cam['cu']) / cam['k'], -1.0, -(v - cam['cv']) / cam['k']])
    else:
        C = np.array([0.0, -cam['D'], cam['Z']])
        r = np.array([-(u - cam['cu']) / cam['k'], 1.0, -(v - cam['cv']) / cam['k']])
    return C, r


def make_glass(S, body, mats):
    import build
    """The windows: the body is cut along the glass outlines traced on each photo (planes through
    that photo's camera), the faces inside become tinted see-through glass, and a dark cabin shell
    sits just inside so the tint shows a dim interior rather than an empty shell."""
    import bpy, bmesh
    from matplotlib.path import Path
    G = S.get('glass')
    if not G:
        return
    me = body.data
    # cut the body along every outline edge (both sides for the side photo)
    bm = bmesh.new()
    bm.from_mesh(me)
    for name, polys in G.items():
        cam = S['photos'][name]['cam']
        for poly in polys:
            for a, b in zip(poly, poly[1:] + poly[:1]):
                C, r1 = cam_ray(cam, *a)
                _, r2 = cam_ray(cam, *b)
                n = np.cross(r1, r2)
                for sx in ((1, -1) if name == 'side' else (1,)):
                    co = (C[0] * sx, -C[1], C[2])
                    no = (n[0] * sx, -n[1], n[2])
                    bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=co, plane_no=no)
    # faces inside an outline, facing that photo's camera: glass
    if 'glass_tint' not in [m.name for m in me.materials]:
        me.materials.append(build.material('glass_tint', mats))
    gi = [m.name for m in me.materials].index('glass_tint')
    paths = {name: [Path(np.array(poly, float)) for poly in polys] for name, polys in G.items()}
    count = 0
    for f in bm.faces:
        c = f.calc_center_median()
        X, F, Z = c.x, -c.y, c.z
        nX, nF, nZ = f.normal.x, -f.normal.y, f.normal.z
        for name, pl in paths.items():
            cam = S['photos'][name]['cam']
            if name == 'side':
                if abs(nX) < 0.3:
                    continue
                u, v = project(cam, np.array(-abs(X)), np.array(F), np.array(Z))
            else:
                C, _ = cam_ray(cam, 0, 0)
                d = C - np.array([X, F, Z])
                if np.dot([nX, nF, nZ], d / np.linalg.norm(d)) < 0.2:
                    continue
                u, v = project(cam, np.array(X), np.array(F), np.array(Z))
            if any(p_.contains_point((float(u), float(v))) for p_ in pl):
                f.material_index = gi
                count += 1
                break
    bm.to_mesh(me)
    bm.free()
    # the cabin: the body pulled in 5 cm with the windows left open and turned inside out, so
    # through the glass you see a dark interior (floor, the far door, the roof lining) and, through
    # the far window, whatever is beyond the car
    cab = body.copy()
    cab.data = me.copy()
    cab.name = 'Cabin'
    bpy.context.scene.collection.objects.link(cab)
    bm = bmesh.new()
    bm.from_mesh(cab.data)
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.material_index == gi], context='FACES')
    bm.normal_update()
    for v in bm.verts:
        v.co -= v.normal * 0.05
    bmesh.ops.reverse_faces(bm, faces=bm.faces[:])
    bm.to_mesh(cab.data)
    bm.free()
    md = cab.modifiers.new('dec', 'DECIMATE')
    md.ratio = min(1.0, 5000 / max(len(cab.data.polygons), 1))
    bpy.context.view_layer.objects.active = cab
    bpy.ops.object.modifier_apply(modifier=md.name)
    cab.data.materials.clear()
    cab.data.materials.append(build.material('cabin', mats))
    for p in cab.data.polygons:
        p.material_index = 0
        p.use_smooth = True
    print('glass faces', count)


def bake(S, body, tmp, size=2048):
    """The body's texture, texel by texel: each one's point on the car is looked up in every
    photo that sees it, blended by how squarely that camera sees it (and never from outside the
    car's cut-out). Faces no photo sees well take the spec's flat finishes (rules)."""
    import bpy, cv2
    me = body.data
    bpy.ops.object.select_all(action='DESELECT')
    body.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.uv.smart_project(angle_limit=math.radians(60), island_margin=0.004)
    bpy.ops.object.mode_set(mode='OBJECT')
    me.calc_loop_triangles()
    uvl = me.uv_layers.active.data
    body_slots = [i for i, m in enumerate(me.materials) if m.name == 'body']
    pos, nor, pix = [], [], []
    loop_n = np.array([l.normal[:] for l in me.loops]) if hasattr(me.loops[0], 'normal') else None
    for t in me.loop_triangles:
        if t.material_index not in body_slots:
            continue
        uv = np.array([uvl[li].uv[:] for li in t.loops]) * size
        P = np.array([me.vertices[vi].co[:] for vi in t.vertices])
        Nn = np.array([me.loops[li].normal[:] for li in t.loops]) if t.use_smooth else np.repeat([t.normal[:]], 3, 0)
        x0, y0 = np.floor(uv.min(0)).astype(int)
        x1, y1 = np.ceil(uv.max(0)).astype(int)
        xs, ys = np.meshgrid(np.arange(x0 - 1, x1 + 2), np.arange(y0 - 1, y1 + 2))
        px, py = xs.ravel() + 0.5, ys.ravel() + 0.5
        (ax, ay), (bx, by), (cx, cy) = uv
        den = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy)
        if abs(den) < 1e-12:
            continue
        l0 = ((by - cy) * (px - cx) + (cx - bx) * (py - cy)) / den
        l1 = ((cy - ay) * (px - cx) + (ax - cx) * (py - cy)) / den
        l2 = 1 - l0 - l1
        e = -1e-4                                       # its own texels only (bleed fills seams)
        ok = (l0 >= e) & (l1 >= e) & (l2 >= e)
        if not ok.any():
            continue
        L = np.stack([l0[ok], l1[ok], l2[ok]], 1)
        pos.append(L @ P)
        nor.append(L @ Nn)
        pix.append(np.stack([xs.ravel()[ok], ys.ravel()[ok]], 1))
    pos = np.concatenate(pos)
    nor = np.concatenate(nor)
    nor /= np.maximum(np.linalg.norm(nor, axis=1, keepdims=True), 1e-9)
    pix = np.concatenate(pix)
    keep = (pix[:, 0] >= 0) & (pix[:, 0] < size) & (pix[:, 1] >= 0) & (pix[:, 1] < size)
    pos, nor, pix = pos[keep], nor[keep], pix[keep]
    X, F, Z = pos[:, 0], -pos[:, 1], pos[:, 2]
    nX, nF, nZ = nor[:, 0], -nor[:, 1], nor[:, 2]
    n = len(X)
    conf = np.zeros(n)                                  # how squarely the best photo sees each texel
    acc = np.zeros((n, 3))
    accm = np.zeros(n)
    wsum = np.zeros(n)
    power = S.get('blend_power', 2.5)
    for name in ('side', 'front', 'rear'):
        P = S['photos'][name]
        cam = P['cam']
        img = cv2.cvtColor(cv2.imread(P['file']), cv2.COLOR_BGR2RGB).astype(np.float32)
        H, W = img.shape[:2]
        mk = load_mask(P['file'], cam, []).astype(np.float32)
        mk = cv2.erode(mk, np.ones((5, 5), np.uint8))            # stay off the cut-out's edge
        for (x0, y0, x1, y1) in P.get('cut', []) + P.get('hide', []):   # not from this photo
            mk[y0:y1, x0:x1] = 0
        mk = cv2.GaussianBlur(mk, (0, 0), 2.0)
        pm = photo_paint_mask(img, S)
        if cam['kind'] == 'side':
            Xs, nXs = -np.abs(X), np.where(X > 0, -nX, nX)
            cpos = np.array([-cam['D'], cam['F'], cam['Z']])
        else:
            Xs, nXs = X, nX
            cpos = np.array([0.0, cam['D'] if cam['kind'] == 'front' else -cam['D'], cam['Z']])
        d = np.stack([cpos[0] - Xs, cpos[1] - F, cpos[2] - Z], 1)
        d /= np.linalg.norm(d, axis=1, keepdims=True)
        facing = nXs * d[:, 0] + nF * d[:, 1] + nZ * d[:, 2]
        u, v = project(cam, Xs, F, Z)
        col = sample(img, u, v).reshape(-1, 3)
        inside = sample(mk, u, v).reshape(-1)
        pmv = sample(pm, u, v).reshape(-1)
        w = np.clip((facing - 0.12) / 0.88, 0, 1) ** power * inside
        conf = np.maximum(conf, facing * inside)
        acc += col * w[:, None]
        accm += pmv * w
        wsum += w
    out = np.zeros((n, 3))
    outm = np.zeros(n)
    have = wsum > 1e-4
    out[have] = acc[have] / wsum[have, None]
    outm[have] = accm[have] / wsum[have]
    # where the photos barely reach, fade into the flat finishes; the spec's rules override
    patches = {k: np.array(v, float) for k, v in S['patches'].items()}
    # the body colour as the photos show it where they see it squarely: the flat finish matches
    good = (outm > 0.85) & (conf > 0.8) & have
    if good.sum() > 500:
        patches['paint'] = np.median(out[good], axis=0)
    # body colour seen at a glancing angle is smeared and full of reflections: clean it to the flat
    # colour (details, which aren't paint, keep the photo)
    c0, c1 = S.get('clean_facing', (0.4, 0.78))
    t = np.clip((conf - c0) / (c1 - c0), 0, 1)
    t = t * t * (3 - 2 * t)
    pa = np.clip(outm, 0, 1)[:, None]
    out = out * (1 - pa * (1 - t[:, None])) + patches['paint'] * (pa * (1 - t[:, None]))
    fade = np.clip(wsum / S.get('photo_min', 0.03), 0, 1)
    flat = np.where((Z < S.get('low_black', 0.3))[:, None], patches['black'], patches['paint'])
    flat_m = np.where(Z < S.get('low_black', 0.3), 0.0, 1.0)
    out = out * fade[:, None] + flat * (1 - fade[:, None])
    outm = outm * fade + flat_m * (1 - fade)
    well = np.zeros(n, bool)
    for (fa, r, zc) in S['arches']:
        well |= (np.abs(X) > S['well_inner'] - 0.02) & ((F - fa) ** 2 + (Z - zc) ** 2 < (r + 0.012) ** 2)
    out[well] = patches['black']
    outm[well] = 0.0
    for name, sel in S['rules'](X, F, Z, nX, nF, nZ).items():
        if name == 'nopaint':                       # keep the photo, but it's never body colour
            outm[sel] = 0.0
            continue
        out[sel] = patches[name]
        outm[sel] = 1.0 if name == 'paint' else 0.0
    tex = np.zeros((size, size, 3), np.float32)
    msk = np.zeros((size, size), np.float32)
    filled = np.zeros((size, size), np.uint8)
    yy = size - 1 - pix[:, 1]
    tex[yy, pix[:, 0]] = out
    msk[yy, pix[:, 0]] = outm
    filled[yy, pix[:, 0]] = 1
    # bleed the islands' colours outward so mipmaps don't pick up the gaps between them
    for _ in range(6):
        grow = cv2.dilate(filled, np.ones((3, 3), np.uint8)) & (1 - filled)
        if not grow.any():
            break
        k = np.ones((3, 3), np.float32)
        cnt = cv2.filter2D(filled.astype(np.float32), -1, k)
        for c in range(3):
            s_ = cv2.filter2D(tex[..., c] * filled, -1, k)
            tex[..., c] = np.where(grow > 0, s_ / np.maximum(cnt, 1), tex[..., c])
        s_ = cv2.filter2D(msk * filled, -1, k)
        msk = np.where(grow > 0, s_ / np.maximum(cnt, 1), msk)
        filled |= grow
    cv2.imwrite(tmp + '/body_col.jpg', cv2.cvtColor(np.clip(tex, 0, 255).astype(np.uint8), cv2.COLOR_RGB2BGR),
                [cv2.IMWRITE_JPEG_QUALITY, 88])
    cv2.imwrite(tmp + '/paint_uv.png', (np.clip(msk, 0, 1) * 255).astype(np.uint8))
    a = out[outm > 0.5] / 255.0
    lin = np.where(a <= 0.04045, a / 12.92, ((a + 0.055) / 1.055) ** 2.4)
    return float(np.median((lin * [0.2126, 0.7152, 0.0722]).sum(1))) if len(a) else 0.5


def sample(img, u, v):
    """Bilinear lookups of many points (cv2.remap wants a 2D map under 32767 a side)."""
    import cv2
    n = len(u)
    w = 4096
    h = (n + w - 1) // w
    mx = np.full(h * w, -10.0, np.float32)
    my = np.full(h * w, -10.0, np.float32)
    mx[:n], my[:n] = u, v
    r = cv2.remap(img, mx.reshape(h, w), my.reshape(h, w), cv2.INTER_LINEAR, borderMode=cv2.BORDER_CONSTANT, borderValue=0)
    return r.reshape(h * w, -1)[:n]


def photo_paint_mask(img, S):
    """1 where a photo's pixel is body paint: bright, colourless (white cars) or the spec's hue."""
    import cv2
    if 'paint_hsv' in S:                       # a coloured car: pixels near its paint's hue
        hsv = cv2.cvtColor(img.astype(np.uint8), cv2.COLOR_RGB2HSV).astype(np.float32)
        (h0, h1), smin, vmin = S['paint_hsv']
        h = hsv[..., 0]
        inh = ((h >= h0) & (h <= h1)) if h0 <= h1 else ((h >= h0) | (h <= h1))
        m = (inh & (hsv[..., 1] >= smin) & (hsv[..., 2] >= vmin)).astype(np.float32)
        m = cv2.morphologyEx(m, cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
        return cv2.GaussianBlur(m, (0, 0), 1.0)
    a = img / 255.0
    mx, mn = a.max(axis=2), a.min(axis=2)
    sat = (mx - mn) / np.maximum(mx, 1e-3)
    lo, hi = S.get('paint_luma_range', (0.55, 1.01))
    m = ((mx >= lo) & (mx <= hi) & (sat < S.get('paint_sat', 0.18))).astype(np.float32)
    m = cv2.morphologyEx(m, cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
    return cv2.GaussianBlur(m, (0, 0), 1.0)


def main():
    import bpy, bmesh
    from mathutils import Vector, Matrix
    import build
    argv = sys.argv[1:]
    car = argv[0]
    p = os.path.join(HERE, 'specs', car + '_photo.py')
    sp = importlib.util.spec_from_file_location('spec_' + car, p)
    mod = importlib.util.module_from_spec(sp)
    sys.modules['carbuild'] = build
    sp.loader.exec_module(mod)
    S = mod.SPEC
    bpy.ops.wm.read_factory_settings(use_empty=True)
    inside, xs, fs, zs, step = carve(S)
    V, Fc = hull_mesh(inside, xs, fs, zs, step, S.get('faces', 30000))
    print('hull', len(V), 'verts', len(Fc), 'faces')
    out_dir = os.path.join(ROOT, 'assets', 'models', 'cars', car)
    # Blender mesh
    me = bpy.data.meshes.new('Body')
    me.from_pydata([(x, -f, z) for x, f, z in V], [], [tuple(int(i) for i in t) for t in Fc])
    me.update()
    body = bpy.data.objects.new('Body', me)
    bpy.context.scene.collection.objects.link(body)
    # one clean closed surface (no stray inner layers where the hull touched itself)
    md = body.modifiers.new('remesh', 'REMESH')
    md.mode, md.voxel_size, md.use_smooth_shade = 'VOXEL', 0.009, True
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.modifier_apply(modifier=md.name)
    # down to a game-sized mesh (Blender's collapse keeps the shell closed for the arch cuts)
    target = S.get('faces', 30000)
    for _ in range(4):
        if len(me.polygons) <= target * 1.08:
            break
        md = body.modifiers.new('dec', 'DECIMATE')
        md.ratio = target / len(me.polygons)
        bpy.context.view_layer.objects.active = body
        bpy.ops.object.modifier_apply(modifier=md.name)
    bpy.context.view_layer.objects.active = body
    body.select_set(True)
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.mesh.normals_make_consistent(inside=False)   # faces outward, whatever the hull gave
    bpy.ops.object.mode_set(mode='OBJECT')
    print('body', len(me.polygons), 'faces')
    mats = dict(build.MATS)
    mats.update(S.get('materials', {}))
    # the body's material: its texture is baked from the photos once the shape is final
    tex_mat = bpy.data.materials.new('body')
    tex_mat.use_nodes = True
    nt = tex_mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == 'BSDF_PRINCIPLED')
    ti = nt.nodes.new('ShaderNodeTexImage')
    nt.links.new(ti.outputs['Color'], bsdf.inputs['Base Color'])
    bsdf.inputs['Roughness'].default_value = 0.5
    bsdf.inputs['Specular IOR Level'].default_value = 0.3
    me.materials.append(tex_mat)
    for p in me.polygons:
        p.use_smooth = True
    me.set_sharp_from_angle(angle=math.radians(S.get('smooth_deg', 80)))
    tmp = '/tmp/carbuild_%s' % car
    os.makedirs(tmp, exist_ok=True)
    make_glass(S, body, mats)
    luma = bake(S, body, tmp)
    ti.image = bpy.data.images.load(tmp + '/body_col.jpg')
    for p in me.polygons:
        p.use_smooth = True
    me.set_sharp_from_angle(angle=math.radians(S.get('smooth_deg', 80)))
    # parts (wing, mirrors...) and wheels, as build.py makes them
    parts = build.Parts(body, mats)
    mod.parts(parts, S)
    parts.finish(body)
    for (key, f, x) in (('FL', S['axle_front'], S['track_front']), ('FR', S['axle_front'], -S['track_front']),
                        ('RL', S['axle_rear'], S['track_rear']), ('RR', S['axle_rear'], -S['track_rear'])):
        build.make_wheel(S, mats, 'Wheel_' + key, x, f, x > 0)
    tris = sum(len(p.vertices) - 2 for o in bpy.context.scene.objects if o.type == 'MESH' for p in o.data.polygons)
    print('%s: %d triangles, paint luma %.3f' % (car, tris, luma))
    if '--render' in argv:
        import render
        S2 = dict(S)
        S2['photos'] = {n: S['photos'][n]['file'] for n in ('side', 'front', 'rear')}
        render.views(car, argv[argv.index('--render') + 1], S2, textured=True)
    if '--blend' in argv:
        bpy.ops.wm.save_as_mainfile(filepath='/tmp/carbuild_%s.blend' % car)
    if '--no-export' not in argv:
        for fn in os.listdir(out_dir):
            if fn.split('.')[-1] in ('jpg', 'png', 'glb', 'bin') or fn.endswith(('.jpg.import', '.png.import', '.glb.import')):
                os.remove(os.path.join(out_dir, fn))
        import shutil
        shutil.copy(tmp + '/paint_uv.png', out_dir + '/paint_uv.png')
        with open(os.path.join(out_dir, 'model.json'), 'w') as fh:
            fh.write('{"built": "tools/carbuild/photohull.py", "paint_luma": %.4f, "single_texture": false}\n' % luma)
        bpy.ops.object.select_all(action='DESELECT')
        for o in bpy.context.scene.objects:          # the car only: never a preview's floor, lamp, cameras
            if o.type == 'MESH' and (o.name in ('Body', 'Cabin') or o.name.startswith(('Wheel_', 'Brake_'))):
                o.select_set(True)
        bpy.ops.export_scene.gltf(filepath=os.path.join(out_dir, 'model.gltf'), export_format='GLTF_SEPARATE', use_selection=True,
                                  export_apply=True, export_yup=True, export_image_format='JPEG')
        print('saved', out_dir)


if __name__ == '__main__':
    main()
