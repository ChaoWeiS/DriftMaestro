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


def load_mask(path, cam, cut, soft=False):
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
    return m if soft else m > 0.5


# ----------------------------------------------------------------------------------------- carve

def carve(S, step=0.01):
    xs = np.arange(-S['half_width'], S['half_width'] + 1e-6, step)
    fs = np.arange(S['rear'] - 0.12, S['front'] + 0.12 + 1e-6, step)
    zs = np.arange(0.0, S['height'] + 0.08, step)
    X, F, Z = np.meshgrid(xs, fs, zs, indexing='ij')
    inside = np.ones(X.shape, bool)
    # the photos' own soft outline (rembg's alpha, sampled between pixels): the surface then sits
    # where each outline really is, between voxels, instead of on a 1 cm staircase
    softf = np.ones(X.shape, np.float32)
    for name in [n for n in ('side', 'front', 'rear') if n in S['photos']]:
        P = S['photos'][name]
        cam = P['cam']
        m = load_mask(P['file'], cam, P.get('cut', []))
        H, W = m.shape
        u, v = project(cam, X, F, Z)
        ms = load_mask(P['file'], cam, P.get('cut', []), soft=True).astype(np.float32)
        import cv2
        uu = (np.clip(u, 0, W - 1) if name == 'side' else u).astype(np.float32)
        val = np.empty(X.shape, np.float32)
        for k_ in range(X.shape[0]):                 # remap per X slice (cv2 is 2-D)
            val[k_] = cv2.remap(ms, uu[k_], v[k_].astype(np.float32), cv2.INTER_LINEAR,
                                borderMode=cv2.BORDER_CONSTANT, borderValue=-1)
        outside = val < 0                            # out of frame: as the boolean rule below
        if name == 'side':
            val[outside] = 0
        else:
            val[outside] = (v >= H)[outside].astype(np.float32)
        softf = np.minimum(softf, val)
        if name == 'side':
            side_soft = val.copy()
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
    if S.get('smooth_F') and 'side_soft' in locals():
        # the body's width at each (F, Z) comes from the front / rear outlines seen end-on, so
        # along the car (F) it carries their pixel noise as waves. Smooth it along F only (the
        # side outline, which holds the detail along F, is kept as it is)
        from scipy.ndimage import gaussian_filter1d
        fr = np.where(side_soft > 0.5, softf, 0)
        # the outer edge per (F, Z); holes inside the section (between the tyres, under the car)
        # are left exactly as the photos carve them
        inn = fr > 0.5
        absx = np.abs(X)
        e = np.where(inn, absx, 0).max(axis=0)
        has = inn.any(axis=0).astype(np.float32)
        sig = S['smooth_F'] / step
        es = gaussian_filter1d(e * has, sig, axis=0) / np.maximum(gaussian_filter1d(has, sig, axis=0), 1e-6)
        es = np.minimum(es, e + S.get('smooth_F_tol', 0.015)) * has       # never more than 1.5 cm past the photos
        wfield = np.clip(0.5 + (es[None] - absx) / step, 0, 1).astype(np.float32)
        band = absx >= (e - 0.04)[None]                                     # the outer 4 cm: the smoothed edge
        softf = np.where(band, np.minimum(side_soft, wfield), softf)
        inside = softf > 0.5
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
    if 'carve_keep' in S:                       # what the silhouettes can't show (the spec traces it)
        inside &= S['carve_keep'](X, F, Z)
    # recesses traced on a photo (side intakes): the outermost `depth` of the body inside the outline
    for (name, poly, depth) in S.get('pockets', []):
        from matplotlib.path import Path
        cam = S['photos'][name]['cam']
        u, v = project(cam, X, F, Z)
        inpoly = Path(np.array(poly, float)).contains_points(np.stack([u.ravel(), v.ravel()], 1)).reshape(X.shape)
        xmax = np.where(inside, np.abs(X), 0).max(axis=0)          # the body's half width per (F, Z)
        inside &= ~(inpoly & (np.abs(X) > xmax[None] - depth))
    # the field for the surface: the soft photo outline, with what the spec cuts (arches, plan,
    # fins, tunnel, pockets) taken away
    photo_in = softf > 0.5
    softf[photo_in & ~inside] = 0.0
    softf[~photo_in & inside] = 0.5001
    SMOOTH['field'] = (softf, inside.shape)
    return inside, xs, fs, zs, step


SMOOTH = {'sigma': 1.0, 'taubin': 12}


def hull_mesh(inside, xs, fs, zs, step, target_faces):
    import trimesh
    from skimage import measure
    fld = SMOOTH.get('field')
    if fld is not None and fld[1] == inside.shape:
        vol = np.pad(fld[0], 1)
    else:
        vol = np.pad(inside.astype(np.float32), 1)
    vol = gaussian(vol, SMOOTH['sigma'])
    verts, faces, _, _ = measure.marching_cubes(vol, 0.5, spacing=(step, step, step))
    verts -= step                                       # the padding
    verts[:, 0] += xs[0]
    verts[:, 1] += fs[0]
    verts[:, 2] += zs[0]
    tm = trimesh.Trimesh(verts, faces, process=True)
    trimesh.smoothing.filter_taubin(tm, lamb=0.5, nu=-0.53, iterations=SMOOTH['taubin'])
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


def make_glass(S, body, mats, sd=None, cabin=True):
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
    # cut the body along every outline edge (both sides for the side photo). Each edge's plane
    # (through the camera) cuts only the faces near that edge in the photo, so a densely traced
    # outline (a point every 2 px) gives an exact boundary without slicing the rest of the car.
    bm = bmesh.new()
    bm.from_mesh(me)
    CELL = 16.0
    for name, polys in G.items():
        cam = S['photos'][name]['cam']
        for sx in ((1, -1) if name == 'side' else (1,)):
            Cc, _ = cam_ray(cam, cam['cu'], cam['cv'])

            def uv_of(f):
                """The face's pixel box in this photo, or None when the photo can't see it."""
                c = f.calc_center_median()
                X, F, Z = c.x * sx, -c.y, c.z
                if name == 'side':
                    if X > 0.05:
                        return None                      # the other side of the car
                else:
                    d = Cc - np.array([X, F, Z])
                    if np.dot([f.normal.x * sx, -f.normal.y, f.normal.z], d) < 0:
                        return None                      # facing away from this camera
                P = np.array([(v.co.x * sx, -v.co.y, v.co.z) for v in f.verts])
                Xv = -np.abs(P[:, 0]) if name == 'side' else P[:, 0]
                u, v = project(cam, Xv, P[:, 1], P[:, 2])
                return u.min(), v.min(), u.max(), v.max()
            grid = {}

            def put(f):
                bb = uv_of(f)
                if bb is None:
                    return
                for i in range(int(bb[0] // CELL), int(bb[2] // CELL) + 1):
                    for j in range(int(bb[1] // CELL), int(bb[3] // CELL) + 1):
                        grid.setdefault((i, j), []).append((f, bb))
            for f in bm.faces:
                put(f)
            for poly in polys:
                # cut along every 4th traced point (8 px chords: within 0.2 px of any curve
                # tighter than 40 px radius); the glass test below uses every point
                cp = poly[::4]
                for a, b in zip(cp, cp[1:] + cp[:1]):
                    C, r1 = cam_ray(cam, *a)
                    _, r2 = cam_ray(cam, *b)
                    n = np.cross(r1, r2)
                    if np.linalg.norm(n) < 1e-12:
                        continue
                    sb = (min(a[0], b[0]) - 1, min(a[1], b[1]) - 1, max(a[0], b[0]) + 1, max(a[1], b[1]) + 1)
                    near = set()
                    for i in range(int(sb[0] // CELL), int(sb[2] // CELL) + 1):
                        for j in range(int(sb[1] // CELL), int(sb[3] // CELL) + 1):
                            for f, bb in grid.get((i, j), ()):
                                if f.is_valid and bb[0] <= sb[2] and bb[2] >= sb[0] and bb[1] <= sb[3] and bb[3] >= sb[1]:
                                    near.add(f)
                    if not near:
                        continue
                    near = list(near)
                    vs = list({v for f in near for v in f.verts})
                    es = list({e for f in near for e in f.edges})
                    res = bmesh.ops.bisect_plane(bm, geom=vs + es + near,
                                                 plane_co=(C[0] * sx, -C[1], C[2]), plane_no=(n[0] * sx, -n[1], n[2]))
                    for g_ in res['geom']:
                        if isinstance(g_, bmesh.types.BMFace) and g_.is_valid:
                            put(g_)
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
    if not cabin:
        print('glass faces', count)
        return
    if sd is not None:
        # a base model brings its own interior: everything well inside the photo hull is cabin
        ci = len(me.materials)
        me.materials.append(build.material('cabin', mats))
        C = np.array([p.center[:] for p in me.polygons])
        deep = sd(np.stack([C[:, 0], -C[:, 1], C[:, 2]], 1)) < -S.get('cabin_depth', 0.06)
        n_c = 0
        for p, d in zip(me.polygons, deep):
            if d and p.material_index != gi:
                p.material_index = ci
                n_c += 1
        print('glass faces', count, 'cabin faces', n_c)
        return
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
    if 'old' in me.uv_layers:                       # a base model: its own UVs stay in 'old'
        if 'photo' not in me.uv_layers:
            me.uv_layers.new(name='photo')
        me.uv_layers.active = me.uv_layers['photo']
    slots = [i for i, m in enumerate(me.materials) if m.name == 'body']
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='DESELECT')
    bpy.ops.object.mode_set(mode='OBJECT')
    for p_ in me.polygons:
        p_.select = p_.material_index in slots
    bpy.ops.object.mode_set(mode='EDIT')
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
    for name in [n for n in ('side', 'front', 'rear') if n in S['photos']]:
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


def base_glass(S, body, mats, HV, HF):
    """Glass for a base model (whose windows are open holes): the photo hull's window panes, cut
    along the traced outlines as for a hull body, moved in a centimetre and joined to the body.
    The base model's own interior (well inside the hull) turns dark cabin."""
    import bpy, bmesh
    import build
    hme = bpy.data.meshes.new('HullGlass')
    hme.from_pydata([(x, -f, z) for x, f, z in HV], [], [tuple(int(i) for i in t) for t in HF])
    hme.update()
    hull = bpy.data.objects.new('HullGlass', hme)
    bpy.context.scene.collection.objects.link(hull)
    for m in body.data.materials:
        hme.materials.append(m)
    md = hull.modifiers.new('dec', 'DECIMATE')
    md.ratio = min(1.0, 12000 / max(len(hme.polygons), 1))
    bpy.context.view_layer.objects.active = hull
    bpy.ops.object.modifier_apply(modifier=md.name)
    make_glass(S, hull, mats, cabin=False)
    gi = [m.name for m in hme.materials].index('glass_tint')
    bm = bmesh.new()
    bm.from_mesh(hme)
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.material_index != gi], context='FACES')
    bm.normal_update()
    for v in bm.verts:
        v.co -= v.normal * S.get('glass_inset', 0.025)
    bm.to_mesh(hme)
    bm.free()
    # keep only panes over the model's window openings: a pane with the model's painted skin just
    # behind it (the photo hull is a little fuller than the model) would float over the body
    from mathutils.bvhtree import BVHTree
    bmb = bmesh.new()
    bmb.from_mesh(body.data)
    bvh = BVHTree.FromBMesh(bmb)
    inner = S.get('_interior', set())
    bm = bmesh.new()
    bm.from_mesh(hme)
    from mathutils import Vector
    eyes = []
    for name in ('side', 'front', 'rear'):
        C, _ = cam_ray(S['photos'][name]['cam'], 0, 0)
        for sx in ((1, -1) if name == 'side' else (1,)):
            eyes.append(Vector((C[0] * sx, -C[1], C[2])))
    drop = []
    for f in bm.faces:
        c, n = f.calc_center_median(), f.normal
        if 'base_cut' in S and S['base_cut'](np.array(c.x), np.array(-c.y - 0.08), np.array(c.z)):
            drop.append(f)
            continue
        hit = bvh.ray_cast(c + n * 0.03, -n, 0.12)
        if hit[0] is not None and hit[2] not in inner:
            drop.append(f)
            continue
        # seen from its own photo's camera, a pane must have the car behind it (through the
        # opening); nothing behind means it sticks out past the model's outline
        if abs(n.x) > max(abs(n.y), abs(n.z)) * 0.8:
            e = eyes[0] if n.x < 0 else eyes[1]      # side camera on that side (X < 0 is eyes[0])
        elif -n.y > 0:
            e = eyes[2]                             # front (car front is -Y in Blender)
        else:
            e = eyes[3]
        d = c - e
        d.normalize()
        if bvh.ray_cast(c + d * 0.002, d, 4.0)[0] is None:
            drop.append(f)
    bmesh.ops.delete(bm, geom=drop, context='FACES')
    bm.to_mesh(hme)
    bm.free()
    bmb.free()
    print('panes: %d dropped over the body, %d kept' % (len(drop), len(hme.polygons)))
    for p in hme.polygons:
        p.use_smooth = True
    me = body.data
    if 'glass_tint' not in [m.name for m in me.materials]:
        me.materials.append(build.material('glass_tint', mats))
    # join (material slots by name)
    bpy.ops.object.select_all(action='DESELECT')
    hull.select_set(True)
    body.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.join()


def glass_test(S):
    """f(X, F, Z, nX, nF, nZ) -> True for a surface inside a traced glass outline, facing that photo."""
    from matplotlib.path import Path
    G = S.get('glass') or {}
    paths = {name: [Path(np.array(poly, float)) for poly in polys] for name, polys in G.items()}
    cams = {name: S['photos'][name]['cam'] for name in G}
    for k, (cam, polys) in enumerate(S.get('glass_extra', [])):   # outlines on other photos
        paths['x%d' % k] = [Path(np.array(poly, float)) for poly in polys]
        cams['x%d' % k] = cam
    def f(X, F, Z, nX, nF, nZ):
        for name, pl in paths.items():
            cam = cams[name]
            if cam['kind'] == 'side':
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
                return True
        return False
    return f


def hull_patch(S, body, mats):
    """Part of a base model replaced by the photo hull (S['base_hull_region'], already cut out of
    the model by base_cut), optionally with a slot cut through it (S['base_slot']: half width,
    height range, how far in). Its faces are always baked from the photos; the slot is black."""
    import bpy, bmesh
    import build
    T = S.get('base_tail')
    if T:
        # a tail block measured off the photos instead of the hull: sections along the car
        # (rounded at the top corners, narrowing upward), flat top, closed ends
        V, Fc = [], []
        fs_ = np.linspace(T['f1'], T['f0'], T.get('n', 14))
        nz, nr = 6, 6
        ring_n = None
        for f in fs_:
            w0 = float(np.interp(f, *zip(*sorted(T['half'])))) if True else 0
            top = float(np.interp(f, *zip(*sorted(T['top']))))
            zb = T['z0']
            ring = []
            r = T.get('r', 0.05)
            taper = T.get('taper', 0.05)
            def hw(z):
                return w0 - taper * (z - zb) / max(top - zb, 1e-3)
            # right side bottom to top, top corner arc, across, left side top to bottom
            for k in range(nz):
                z = zb + (top - r - zb) * k / (nz - 1)
                ring.append((hw(z), z))
            for k in range(1, nr):
                a = math.pi / 2 * k / nr
                ring.append((hw(top - r) - r + r * math.cos(a), top - r + r * math.sin(a)))
            ring.append((0.0, top + T.get('crown', 0.008)))
            for (x, z) in reversed(ring[:-1]):
                ring.append((-x, z))
            ring_n = len(ring)
            base = len(V)
            V += [(x, -f, z) for x, z in ring]
            if base:
                for k in range(ring_n):
                    a, b = base - ring_n + k, base - ring_n + (k + 1) % ring_n
                    Fc.append((a, b, base + (k + 1) % ring_n, base + k))
        Fc.append(tuple(range(ring_n)))
        Fc.append(tuple(range(len(V) - 1, len(V) - ring_n - 1, -1)))
        hme = bpy.data.meshes.new('HullPatch')
        hme.from_pydata(V, [], Fc)
        hme.update()
        hob = bpy.data.objects.new('HullPatch', hme)
        bpy.context.scene.collection.objects.link(hob)
        bpy.context.view_layer.objects.active = hob
        bm = bmesh.new(); bm.from_mesh(hme)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
        bmesh.ops.subdivide_edges(bm, edges=[e for e in bm.edges if e.calc_length() > 0.06], cuts=2, use_grid_fill=True)
        bm.to_mesh(hme); bm.free()
    else:
        HV, HF = S['_hull']
        hme = bpy.data.meshes.new('HullPatch')
        hme.from_pydata([(x, -f, z) for x, f, z in HV], [], [tuple(int(i) for i in t) for t in HF])
        hme.update()
        hob = bpy.data.objects.new('HullPatch', hme)
        bpy.context.scene.collection.objects.link(hob)
        bpy.context.view_layer.objects.active = hob
        md = hob.modifiers.new('dec', 'DECIMATE')
        md.ratio = min(1.0, 60000 / max(len(hme.polygons), 1))
        bpy.ops.object.modifier_apply(modifier=md.name)
    if 'base_hull_clamp' in S:
        for v in hme.vertices:
            t = float(S['base_hull_clamp'](np.array(v.co.x), np.array(-v.co.y)))
            if v.co.z > t:
                v.co.z = t
        hme.update()
    sl = S.get('base_slot')
    if sl:
        # the cutter: the slot's outline seen from behind (a long rectangle with round ends, like
        # the photos' opening) run from behind the car to the slot's inner end
        z0, z1 = sl['z']
        rr = (z1 - z0) / 2
        zc = (z0 + z1) / 2
        out = []
        for k in range(9):                                   # right end, bottom to top
            a = -math.pi / 2 + math.pi * k / 8
            out.append((sl['x'] - rr + rr * math.cos(a), zc + rr * math.sin(a)))
        for k in range(9):                                   # left end, top to bottom
            a = math.pi / 2 + math.pi * k / 8
            out.append((-sl['x'] + rr + rr * math.cos(a), zc + rr * math.sin(a)))
        bm = bmesh.new()
        ys = (-sl['f'], -(S['rear'] - 0.4))
        rings = [[bm.verts.new((x, y, z)) for x, z in out] for y in ys]
        n_ = len(out)
        for k in range(n_):
            bm.faces.new((rings[0][k], rings[0][(k + 1) % n_], rings[1][(k + 1) % n_], rings[1][k]))
        bm.faces.new(rings[0]); bm.faces.new(list(reversed(rings[1])))
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        cme = bpy.data.meshes.new('slot')
        bm.to_mesh(cme)
        bm.free()
        cob = bpy.data.objects.new('slot', cme)
        bpy.context.scene.collection.objects.link(cob)
        bo = hob.modifiers.new('slot', 'BOOLEAN')
        bo.operation, bo.object, bo.solver = 'DIFFERENCE', cob, 'EXACT'
        bpy.context.view_layer.objects.active = hob
        bpy.ops.object.modifier_apply(modifier=bo.name)
        bpy.data.objects.remove(cob, do_unlink=True)
    reg = S['base_hull_region']
    bm = bmesh.new()
    bm.from_mesh(hme)
    for co, no in S.get('base_hull_planes', []):
        bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=co, plane_no=no)
    drop = [f for f in bm.faces if not reg(np.array(f.calc_center_median().x), np.array(-f.calc_center_median().y),
                                             np.array(f.calc_center_median().z))]
    bmesh.ops.delete(bm, geom=drop, context='FACES')
    bm.normal_update()
    me = body.data
    names = [m.name for m in me.materials]
    if 'black' not in names:
        me.materials.append(build.material('black', mats))
        names.append('black')
    bi, ki = names.index('body'), names.index('black')
    nb = 0
    for f in bm.faces:
        c = f.calc_center_median()
        f.material_index = bi
        if sl and abs(c.x) < sl['x'] + 0.01 and sl['z'][0] - 0.01 < c.z < sl['z'][1] + 0.01 and -c.y > S['rear'] - 0.3:
            f.material_index = ki
            nb += 1
    hme.materials.clear()                      # (clearing resets the face indices: before they're set)
    for m in me.materials:
        hme.materials.append(m)
    bm.to_mesh(hme)
    bm.free()
    fp = hme.attributes.new('force_photo', 'INT', 'FACE')
    for i in range(len(hme.polygons)):
        fp.data[i].value = 1
    for p in hme.polygons:
        p.use_smooth = True
    if 'old' in me.uv_layers and 'old' not in hme.uv_layers:
        hme.uv_layers.new(name='old')
    bpy.ops.object.select_all(action='DESELECT')
    hob.select_set(True)
    body.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.join()
    print('hull patch: %d faces, %d in the slot' % (len(hme.polygons), nb))


def back_trace(S, body, mats):
    """A base model's back traced from photos (S['base_back']): the car's outline in each photo
    (rembg cut-out) carved out of a block behind F f_join, so its shape is exactly the photos'
    silhouettes; the tunnel under the spoiler (traced on the rear and side photos) cut through;
    marching cubes, smoothed; joined to the old model by pulling its front edge onto the old
    surface over the last few cm. Its faces are baked from those photos (force_photo)."""
    import bpy, bmesh
    from mathutils.bvhtree import BVHTree
    from mathutils import Vector
    from skimage import measure
    import trimesh
    B = S['base_back']
    st = 0.01
    xs = np.arange(-B['half_width'], B['half_width'] + 1e-6, st)
    fs = np.arange(B['f_min'], B['f_join'] + 0.06 + 1e-6, st)
    zs = np.arange(B['z_min'], B['z_max'] + 1e-6, st)
    X, F, Z = np.meshgrid(xs, fs, zs, indexing='ij')
    inside = np.ones(X.shape, bool)
    for name, P in B['photos'].items():
        m = load_mask(P['file'], P['cam'], P.get('cut', []))
        H, W = m.shape
        u, v = project(P['cam'], X, F, Z)
        ui, vi = np.round(u).astype(int), np.round(v).astype(int)
        ok = (ui >= 0) & (ui < W) & (vi >= 0) & (vi < H)
        hit = np.zeros(X.shape, bool)
        hit[ok] = m[vi[ok], ui[ok]]
        inside &= hit | (vi >= H)                  # out of the frame is empty, but below it
    if 'plan' in S:                                # no photo from above: the traced plan outline
        from build import curve
        sh = B.get('plan_shift', 0.0)
        W_ = curve(S['plan'])
        wf = np.array([W_(f - sh) for f in fs])
        wlim = np.broadcast_to(wf[None, :, None], X.shape).copy()
        for (z0, z1, pts) in S.get('plan_bands', []):
            B_ = curve(pts)
            flo, fhi = min(p_[0] for p_ in pts), max(p_[0] for p_ in pts)
            wb = np.array([B_(f - sh) if flo <= f - sh <= fhi else 9.0 for f in fs])[None, :, None]
            zz = zs[None, None, :]
            s_ = np.clip(np.minimum((zz - (z0 - 0.06)) / 0.06, ((z1 + 0.06) - zz) / 0.06), 0, 1)
            wlim = np.minimum(wlim, wlim * (1 - s_) + np.minimum(wlim, wb) * s_)
        inside &= np.abs(X) <= wlim
    if 'fin_limit' in B:                           # the near fin's top line, traced (perspective-
        w, zt = B['fin_limit'](X, F, Z)              # proof: the far fin shows higher in the photo)
        inside &= ~((w > 0.5) & (Z > zt))
    t = B.get('tunnel')
    if t:
        # its outline seen from behind: a long opening with round ends (traced on the rear photo)
        rr = (t['z1'] - t['z0']) / 2
        zc = (t['z0'] + t['z1']) / 2
        dx = np.maximum(np.abs(X) - (t['x'] - rr), 0)
        stad = dx ** 2 + (Z - zc) ** 2 <= rr ** 2
        inside &= ~(stad & (F < t['f_front']))
    vol = np.pad(inside.astype(np.float32), 1)
    vol = gaussian(vol, 0.8)
    verts, faces, _, _ = measure.marching_cubes(vol, 0.5, spacing=(st, st, st))
    verts -= st
    verts += [xs[0], fs[0], zs[0]]
    tm = trimesh.Trimesh(verts, faces, process=True)
    trimesh.smoothing.filter_taubin(tm, lamb=0.5, nu=-0.53, iterations=10)
    V = np.asarray(tm.vertices).copy()
    # the join: the front few cm pulled onto the old model's surface
    bvh = BVHTree.FromObject(body, bpy.context.evaluated_depsgraph_get())
    fj, blend = B['f_join'], B.get('blend', 0.15)
    for i, (x, f, z) in enumerate(V):
        w = np.clip((f - (fj - blend)) / blend, 0, 1)
        if w <= 0:
            continue
        loc, nrm, idx, dist = bvh.find_nearest(Vector((x, -f, z)), 0.3)
        if loc is None:
            continue
        V[i] = (1 - w) * V[i] + w * np.array([loc.x, -loc.y, loc.z])
    hme = bpy.data.meshes.new('Back')
    hme.from_pydata([(x, -f, z) for x, f, z in V], [], [tuple(int(i) for i in tr) for tr in np.asarray(tm.faces)])
    hme.update()
    hob = bpy.data.objects.new('Back', hme)
    bpy.context.scene.collection.objects.link(hob)
    bpy.context.view_layer.objects.active = hob
    md = hob.modifiers.new('dec', 'DECIMATE')
    md.ratio = min(1.0, B.get('faces', 9000) / max(len(hme.polygons), 1))
    bpy.ops.object.modifier_apply(modifier=md.name)
    bm = bmesh.new()
    bm.from_mesh(hme)
    bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=(0, -fj, 0), plane_no=(0, 1, 0))
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if -f.calc_center_median().y > fj], context='FACES')
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = body.data
    bi = [m.name for m in me.materials].index('body')
    hme.materials.clear()
    for m in me.materials:
        hme.materials.append(m)
    for f in bm.faces:
        f.material_index = bi
        f.smooth = True
    bm.to_mesh(hme)
    bm.free()
    fp = hme.attributes.new('force_photo', 'INT', 'FACE')
    for i in range(len(hme.polygons)):
        fp.data[i].value = 1
    if 'old' in me.uv_layers and 'old' not in hme.uv_layers:
        hme.uv_layers.new(name='old')
    bpy.ops.object.select_all(action='DESELECT')
    hob.select_set(True)
    body.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.join()
    print('back traced: %d faces' % len(hme.polygons))


def base_regions(S, body, mats):
    """For a base model: glass in its window openings (the open boundary loops above the waist),
    then which faces keep the old model's texture (front and sides in 'blend' mode, the interior
    always) and which are baked from the photos (the rest: slot 'body')."""
    import bpy, bmesh
    import build
    from mathutils.bvhtree import BVHTree
    me = body.data
    names = [m.name for m in me.materials]
    for n in ('oldbody', 'glass_tint'):
        if n not in names:
            me.materials.append(build.material(n, mats) if n == 'glass_tint' else bpy.data.materials.new(n))
            names.append(n)
    oi, gi, bi = names.index('oldbody'), names.index('glass_tint'), names.index('body')
    bm = bmesh.new()
    bm.from_mesh(me)
    # window openings: closed loops of boundary edges, long enough and high enough
    bnd = set(e for e in bm.edges if e.is_boundary)
    loops = []
    while bnd:
        e = bnd.pop()
        group = {e}
        stack = [e]
        while stack:
            x = stack.pop()
            for v in x.verts:
                for y in v.link_edges:
                    if y in bnd:
                        bnd.discard(y)
                        group.add(y)
                        stack.append(y)
        loops.append(group)
    zmin_w = S.get('window_z', 0.78)
    nfill = 0
    for g in loops:
        vs = set(v for e in g for v in e.verts)
        zs_ = [v.co.z for v in vs]
        per = sum(e.calc_length() for e in g)
        if per < S.get('window_perimeter', 0.9) or min(zs_) < zmin_w or len(vs) < 6:
            continue
        r = bmesh.ops.holes_fill(bm, edges=list(g), sides=0)
        for f in r['faces']:
            f.material_index = gi
            nfill += 1
        # one fan is fine for a pane; triangulate so the export keeps it flat-ish
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if f.material_index == gi and len(f.verts) > 4])
    bm.normal_update()
    bvh = BVHTree.FromBMesh(bm)
    from mathutils import Vector
    dirs = [Vector(d) for d in ((1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1))]
    dirs_all = dirs + [Vector((a, b, c)).normalized() for a in (-1, 1) for b in (-1, 1) for c in (-0.4, 1)]
    mode = S.get('base_texture', 'blend')
    wfun = S.get('photo_faces')
    gtest = glass_test(S)
    n_g = 0
    bm.faces.index_update()
    interior = set()
    S['_interior'] = interior
    n_old = n_in = 0
    fpl = bm.faces.layers.int.get('force_photo')
    ki = names.index('black') if 'black' in names else -1
    for f in bm.faces:
        if f.material_index == gi or f.material_index == ki:
            continue
        if fpl is not None and f[fpl]:
            f.material_index = bi
            continue
        c = f.calc_center_median()
        n = f.normal
        o = c + n * 0.004
        # enclosed on every side it faces (a spoiler over a rear window only covers some of them)
        inside_ = bvh.ray_cast(o, n, 6.0)[0] is not None and all(
            bvh.ray_cast(o, d, 6.0)[0] is not None for d in dirs_all if d.dot(n) > -0.1)
        if inside_:
            f.material_index = oi
            n_in += 1
            interior.add(f.index)
        elif gtest(c.x, -c.y, c.z, n.x, -n.y, n.z):
            f.material_index = gi                   # the model's own window faces
            n_g += 1
        elif mode == 'blend' and not wfun(c.x, -c.y, c.z, n.x, -n.y, n.z):
            f.material_index = oi
            n_old += 1
        else:
            f.material_index = bi
    # around the traced outlines (where the model's glass doesn't quite match the photo's): the
    # model's own window faces, known by their dark colour in its old texture, are glass too
    import cv2
    from matplotlib.path import Path
    otex = cv2.imread(os.path.join(os.path.dirname(S['base_model']), 'body_col.jpg'))
    ohsv = cv2.cvtColor(otex, cv2.COLOR_BGR2HSV)
    OH, OW = ohsv.shape[:2]
    uvl = bm.loops.layers.uv.get('old')
    grow = S.get('glass_grow', 40)
    outl = {name: [Path(np.array(poly, float)) for poly in polys] for name, polys in (S.get('glass') or {}).items()}
    n_dark = 0
    for f in bm.faces:
        if f.material_index == gi or f.index in interior or uvl is None:
            continue
        uu = sum(l[uvl].uv.x for l in f.loops) / len(f.loops)
        vv = sum(l[uvl].uv.y for l in f.loops) / len(f.loops)
        hh, ss, vv_ = ohsv[min(OH - 1, max(0, int((1 - vv % 1.0) * OH))), min(OW - 1, max(0, int((uu % 1.0) * OW)))]
        if vv_ > 85:
            continue
        c = f.calc_center_median(); n = f.normal
        X, F, Z, nX, nF, nZ = c.x, -c.y, c.z, n.x, -n.y, n.z
        hit = False
        for name, pl in outl.items():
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
            if any(p_.contains_point((float(u), float(v)), radius=grow) or p_.contains_point((float(u), float(v)), radius=-grow) for p_ in pl):
                hit = True
                break
        if hit:
            f.material_index = gi
            n_dark += 1
    print('base: %d more glass faces from the old texture' % n_dark)
    # tidy the glass edges: a face goes with the majority of its neighbours (a few passes), so the
    # panes' outlines follow the model's faces without a ragged fringe
    cand = [f for f in bm.faces if f.index not in interior and f.material_index != gi or f.material_index == gi]
    for _ in range(4):
        flips = []
        for f in cand:
            if f.index in interior:
                continue
            nb = [g for e in f.edges for g in e.link_faces if g is not f and g.index not in interior]
            if not nb:
                continue
            share = sum(1 for g in nb if g.material_index == gi) / len(nb)
            if f.material_index == gi and share < 0.34:
                flips.append((f, False))
            elif f.material_index != gi and share > 0.6:
                flips.append((f, True))
        for f, to_glass in flips:
            if to_glass:
                f.material_index = gi
            else:
                c = f.calc_center_median(); n = f.normal
                f.material_index = bi if (mode != 'blend' or wfun(c.x, -c.y, c.z, n.x, -n.y, n.z)) else oi
    bm.to_mesh(me)
    bm.free()
    if nfill < 60:
        # the model's windows are tunnels into its interior, not holes: panes from the photo hull,
        # set in a little, joined on after (they mustn't block the interior test above)
        base_glass(S, body, mats, *S['_hull'])
    print('base: %d of its own faces are glass' % n_g)
    print('base: %d window faces, %d interior and %d outside faces keep the old texture' % (nfill, n_in, n_old))


def base_atlas(S, body, tmp, luma_new):
    """Old texture (left half) and the photo bake (right half) in one image, with the old model's
    paint toned to the photo paint's brightness, so the game's one paint mask and one paint
    brightness fit both. UVs remapped into the halves; one material."""
    import bpy, cv2
    base = os.path.dirname(S['base_model'])
    old = cv2.cvtColor(cv2.imread(os.path.join(base, 'body_col.jpg')), cv2.COLOR_BGR2RGB).astype(np.float32) / 255
    new = cv2.cvtColor(cv2.imread(tmp + '/body_col.jpg'), cv2.COLOR_BGR2RGB).astype(np.float32) / 255
    H = new.shape[0]
    old = cv2.resize(old, (H, H), interpolation=cv2.INTER_AREA)
    om = cv2.resize(cv2.imread(os.path.join(base, 'paint_uv.png'), cv2.IMREAD_GRAYSCALE), (H, H)).astype(np.float32) / 255
    nm = cv2.imread(tmp + '/paint_uv.png', cv2.IMREAD_GRAYSCALE).astype(np.float32) / 255
    nm = cv2.resize(nm, (H, H))
    import json
    luma_old = float(json.load(open(os.path.join(base, 'model.json'))).get('paint_luma', 0.5))
    lin = np.where(old <= 0.04045, old / 12.92, ((old + 0.055) / 1.055) ** 2.4)
    l = (lin * [0.2126, 0.7152, 0.0722]).sum(2)
    grey = np.clip(l * (luma_new / max(luma_old, 1e-3)), 0, 1)[..., None].repeat(3, 2)
    lin = lin * (1 - om[..., None]) + grey * om[..., None]
    old = np.where(lin <= 0.0031308, lin * 12.92, 1.055 * np.power(lin, 1 / 2.4) - 0.055)
    atlas = np.concatenate([old, new], 1)
    mask = np.concatenate([om, nm], 1)
    cv2.imwrite(tmp + '/body_col.jpg', cv2.cvtColor((np.clip(atlas, 0, 1) * 255).astype(np.uint8), cv2.COLOR_RGB2BGR),
                [cv2.IMWRITE_JPEG_QUALITY, 88])
    cv2.imwrite(tmp + '/paint_uv.png', (np.clip(mask, 0, 1) * 255).astype(np.uint8))
    me = body.data
    names = [m.name for m in me.materials]
    oi, bi = names.index('oldbody'), names.index('body')
    uo, up = me.uv_layers['old'].data, me.uv_layers['photo'].data
    final = me.uv_layers.new(name='atlas')
    fd = final.data
    for p in me.polygons:
        for li in p.loop_indices:
            if p.material_index == bi:
                u, v = up[li].uv
                fd[li].uv = (0.5 + 0.5 * u, v)
            else:
                u, v = uo[li].uv
                fd[li].uv = (0.5 * (u % 1.0), v)
        if p.material_index == oi:
            p.material_index = bi
    for n in ('old', 'photo'):
        me.uv_layers.remove(me.uv_layers[n])
    me.uv_layers.active = me.uv_layers['atlas']
    print('base atlas', atlas.shape)


def load_base(S, inside, xs, fs, zs, step):
    """A body from an existing model (S['base_model'], a glTF with a 'Body' node): better shapes
    than the photo hull (panel lines, real bumpers, vents), but no photo texture. It's scaled and
    moved (per axis) until its surface lies on the photo hull, then baked from the photos like the
    hull would be. Faces well inside the hull (the old model's interior) become the dark cabin."""
    import bpy
    from scipy.ndimage import distance_transform_edt, map_coordinates
    from scipy.spatial import cKDTree
    from scipy.optimize import minimize
    from mathutils import Matrix
    bpy.ops.import_scene.gltf(filepath=S['base_model'])
    S['_base_wheels'] = [(o.matrix_world.translation.x, -o.matrix_world.translation.y, o.matrix_world.translation.z)
                         for o in bpy.context.scene.objects if o.name.startswith('Wheel_')]
    keep = [o for o in bpy.context.scene.objects if o.type == 'MESH' and o.name.split('.')[0] in S.get('base_nodes', ('Body',))]
    for o in list(bpy.context.scene.objects):
        if o not in keep:
            bpy.data.objects.remove(o, do_unlink=True)
    bpy.ops.object.select_all(action='DESELECT')
    for o in keep:
        o.parent = None
        o.select_set(True)
    bpy.context.view_layer.objects.active = keep[0]
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    if len(keep) > 1:
        bpy.ops.object.join()
    body = bpy.context.view_layer.objects.active
    body.name = 'Body'
    body.data.name = 'Body'
    body.data.materials.clear()
    if body.data.uv_layers:
        body.data.uv_layers[0].name = 'old'
        for extra in list(body.data.uv_layers)[1:]:
            body.data.uv_layers.remove(extra)
    for a in list(body.data.attributes):
        if a.name.startswith('Col') or a.name == 'color':
            body.data.attributes.remove(a)
    # merge the model's split vertices (seams), so the new smart UV and normals behave
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(body.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.0005)
    bm.to_mesh(body.data)
    bm.free()
    V = np.array([v.co[:] for v in body.data.vertices])
    P = np.stack([V[:, 0], -V[:, 1], V[:, 2]], 1)              # X, F, Z
    # signed distance to the photo hull (metres, + outside)
    sdf = (distance_transform_edt(~inside) - distance_transform_edt(inside)) * step
    org = np.array([xs[0], fs[0], zs[0]])
    def sd(Q):
        idx = ((Q - org) / step).T
        return map_coordinates(sdf, idx, order=1, mode='nearest')
    # the hull's surface points
    from skimage import measure
    hv, _, _, _ = measure.marching_cubes(np.pad(inside.astype(np.float32), 1), 0.5, spacing=(step,) * 3)
    hv = hv - step + org
    hv = hv[np.random.default_rng(0).choice(len(hv), min(len(hv), 30000), replace=False)]
    sub = P[np.random.default_rng(1).choice(len(P), min(len(P), 30000), replace=False)]
    # the old model's wheels (its Wheel_ nodes, read before they were dropped) put its axles and
    # wheel centre height; the photo spec has its own: lengthwise scale and shift from the two axles,
    # height from wheel centre and roof, width from the hull below the mirrors
    ow = S['_base_wheels']
    of = sorted(set(round(w[1], 3) for w in ow))
    oF_front, oF_rear = max(of), min(of)
    sF = (S['axle_front'] - S['axle_rear']) / (oF_front - oF_rear)
    tF = S['axle_front'] - oF_front * sF
    ozc = float(np.mean([w[2] for w in ow]))
    otop = P[:, 2].max()
    htop = hv[:, 2].max() if 'roof' not in S else S['roof']
    sZ = (htop - S['wheel_r']) / (otop - ozc)
    tZ = S['wheel_r'] - ozc * sZ
    band = lambda Q: Q[(Q[:, 2] > 0.35) & (Q[:, 2] < 0.75)]
    sX = np.percentile(np.abs(band(hv)[:, 0]), 99.5) / np.percentile(np.abs(band(P * [1, 1, sZ] + [0, 0, tZ])[:, 0]), 99.5)
    sX *= S.get('base_width', 1.0)
    x = np.array([sX, sF, sZ, 0.0, tF, tZ])
    def T(q, x):
        return q * x[:3] + x[3:]
    print('base fit scale %s shift %s, distance to the hull %.3f' % (np.round(x[:3], 3), np.round(x[3:], 3),
          np.abs(sd(T(sub, x))).mean()))
    Q = T(P, x)
    # anything of the old shape sticking out past the photos' silhouettes is pulled back onto the
    # hull (so the photo texture lands where the photo has it); dents and details inside stay
    gz = np.gradient(sdf, step)
    def grad(Qp):
        idx = ((Qp - org) / step).T
        g = np.stack([map_coordinates(gi_, idx, order=1, mode='nearest') for gi_ in gz], 1)
        return g / np.maximum(np.linalg.norm(g, axis=1, keepdims=True), 1e-6)
    lim = S.get('base_snap', 0.12)
    Q0 = Q.copy()
    for _ in range(3):
        d = sd(Q)
        m = (d > 0.002) & (d < lim)
        if 'base_snap_skip' in S:                # parts the photo hull doesn't have (a cut-out wing)
            m &= ~S['base_snap_skip'](Q0[:, 0], Q0[:, 1], Q0[:, 2])
        Q[m] -= grad(Q[m]) * d[m, None]
    # the pull is smoothed over the surface, so panels move together instead of crumpling
    D = Q - Q0
    E = np.array([e.vertices[:] for e in body.data.edges])
    deg = np.bincount(E.ravel(), minlength=len(Q)).astype(float)
    for _ in range(S.get('base_snap_smooth', 25)):
        acc = np.zeros_like(D)
        np.add.at(acc, E[:, 0], D[E[:, 1]])
        np.add.at(acc, E[:, 1], D[E[:, 0]])
        D = 0.5 * D + 0.5 * acc / np.maximum(deg, 1)[:, None]
    if 'photo_weight' in S:                       # only where the photo texture goes
        D *= S['photo_weight'](Q0[:, 1])[:, None]
    Q = Q0 + D
    print('base pulled onto the hull: mean %.3f m' % np.linalg.norm(D, axis=1).mean())
    if 'base_edit' in S:                          # the spec's own reshaping (an NSX's rear slot)
        Q = S['base_edit'](Q)
    for v, q in zip(body.data.vertices, Q):
        v.co = (q[0], -q[1], q[2])
    body.data.update()
    if 'base_cut' in S:                           # the spec rebuilds this part of the shape itself
        import bmesh as _b
        bm = _b.new()
        bm.from_mesh(body.data)
        for co, no in S.get('base_cut_planes', []):       # straight seams first
            _b.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=co, plane_no=no)
        cut = [f for f in bm.faces if S['base_cut'](np.array(f.calc_center_median().x), np.array(-f.calc_center_median().y),
                                                     np.array(f.calc_center_median().z))]
        _b.ops.delete(bm, geom=cut, context='FACES')
        bm.to_mesh(body.data)
        bm.free()
        print('base: cut %d faces for the spec to rebuild' % len(cut))
    body['inside_sdf'] = 1
    return body, sd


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
    SMOOTH['sigma'] = S.get('smooth_sigma', 1.0)
    SMOOTH['taubin'] = S.get('taubin_iter', 12)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    # a base model can be fitted to another photo set than the one its texture comes from
    inside, xs, fs, zs, step = carve(dict(S, photos=S['fit_photos']) if 'fit_photos' in S else S)
    out_dir = os.path.join(ROOT, 'assets', 'models', 'cars', car)
    sd = None
    if S.get('base_model'):
        if S.get('base_texture', 'blend') == 'blend':
            # the back from the photos (behind the rear wheels, facing back, or the very tail);
            # the old model's own texture for the front and sides
            ar, tail = S['axle_rear'], S['rear']
            S.setdefault('photo_faces', lambda X, F, Z, nX, nF, nZ: (F < ar - 0.3 and nF < -0.3) or F < tail + 0.16)
            S.setdefault('photo_weight', lambda F: np.clip((ar - 0.1 - F) / 0.4, 0.0, 1.0))
        body, sd = load_base(S, inside, xs, fs, zs, step)
        print('loaded base', flush=True)
        me = body.data
        # the glass panes come from the photos the glass outlines were traced on
        if 'fit_photos' in S:
            S['_hull'] = hull_mesh(*carve(S), 20000)
        else:
            S['_hull'] = hull_mesh(inside, xs, fs, zs, step, 20000)
        if 'base_hull_region' in S:
            hull_patch_pending = True
    else:
        V, Fc = hull_mesh(inside, xs, fs, zs, step, S.get('faces', 30000))
        print('hull', len(V), 'verts', len(Fc), 'faces')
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
    if sd is None:
        make_glass(S, body, mats)
        luma = bake(S, body, tmp)
    else:
        if 'base_hull_region' in S:
            hull_patch(S, body, mats)
        import time as _t; _t0 = _t.time()
        if 'base_back' in S:
            back_trace(S, body, mats)
        print('t back_trace %.0f s' % (_t.time() - _t0), flush=True)
        base_regions(S, body, mats)
        print('t regions %.0f s' % (_t.time() - _t0), flush=True)
        if 'base_back' in S and S['base_back'].get('bake_with_these'):
            Sb = dict(S)
            Sb['photos'] = S['base_back']['photos']
            Sb.pop('paint_hsv', None)
            Sb.update(S['base_back'].get('paint', {}))
            luma = bake(Sb, body, tmp)
        else:
            luma = bake(S, body, tmp)
        base_atlas(S, body, tmp, luma)
    ti.image = bpy.data.images.load(tmp + '/body_col.jpg')
    for p in me.polygons:
        p.use_smooth = True
    me.set_sharp_from_angle(angle=math.radians(S.get('smooth_deg', 80)))
    # parts (wing, mirrors...) and wheels, as build.py makes them
    parts = build.Parts(body, mats)
    if not S.get('base_model') or S.get('base_parts'):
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
            two = ', "double_sided": true' if S.get('double_sided') else ''
            fh.write('{"built": "tools/carbuild/photohull.py", "paint_luma": %.4f, "single_texture": false%s}\n' % (luma, two))
        bpy.ops.object.select_all(action='DESELECT')
        for o in bpy.context.scene.objects:          # the car only: never a preview's floor, lamp, cameras
            if o.type == 'MESH' and (o.name in ('Body', 'Cabin') or o.name.startswith(('Wheel_', 'Brake_'))):
                o.select_set(True)
        bpy.ops.export_scene.gltf(filepath=os.path.join(out_dir, 'model.gltf'), export_format='GLTF_SEPARATE', use_selection=True,
                                  export_apply=True, export_yup=True, export_image_format='JPEG')
        print('saved', out_dir)


if __name__ == '__main__':
    main()
