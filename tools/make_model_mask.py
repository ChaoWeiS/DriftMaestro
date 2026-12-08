"""Paint mask for a 3D car model (the 3D view's version of make_masks.py).

    python3 tools/make_model_mask.py assets/models/cars/<id>/model.glb [--hue 30-60 | --hue 345-15 | --hue white] [--sat 0.35]

Reads the model's base-colour texture straight out of the .glb, marks the body paint by colour
(same rules as make_masks.py) and writes, next to the model:
  paint_uv.png   white = paint, in the texture's own UV layout (so the shader can recolour it)
  model.json     {"paint_luma": typical brightness of the paint, linear light}
"""
import io, json, os, struct, sys
import numpy as np
from PIL import Image, ImageFilter

src = sys.argv[1]
args = sys.argv[2:]
hue, white = (30.0, 60.0), False
if '--hue' in args:
    spec = args[args.index('--hue') + 1]
    if spec == 'white':
        white = True
    else:
        a, b = spec.split('-'); hue = (float(a), float(b))
min_sat = float(args[args.index('--sat') + 1]) if '--sat' in args else 0.35

if src.endswith('.gltf'):
    gj = json.load(open(src)); binc = b''
else:
    data = open(src, 'rb').read()
    jlen = struct.unpack('<I', data[12:16])[0]
    gj = json.loads(data[20:20 + jlen])
    binc = data[20 + jlen + 8:]
# the base-colour image of the body's material (named Body..., else the first with a texture)
img_index = None
mats = gj.get('materials', [])
mats = sorted(mats, key=lambda m: 0 if m.get('name', '').lower().startswith('body') else 1)
for m in mats:
    t = m.get('pbrMetallicRoughness', {}).get('baseColorTexture')
    if t is not None:
        img_index = gj['textures'][t['index']]['source']; break
if img_index is None:
    sys.exit('no base colour texture in ' + src)
imgdef = gj['images'][img_index]
if 'uri' in imgdef:                    # a separate image file next to the .gltf
    im = Image.open(os.path.join(os.path.dirname(src), imgdef['uri'])).convert('RGB')
else:
    bv = gj['bufferViews'][imgdef['bufferView']]
    off = bv.get('byteOffset', 0)
    im = Image.open(io.BytesIO(binc[off:off + bv['byteLength']])).convert('RGB')
a = np.asarray(im).astype(np.float32) / 255.0
r, g, b = a[..., 0], a[..., 1], a[..., 2]
mx, mn = a.max(-1), a.min(-1)
sat = (mx - mn) / np.maximum(mx, 1e-6)
d = np.maximum(mx - mn, 1e-6)
h = np.where(mx == r, ((g - b) / d) % 6, np.where(mx == g, (b - r) / d + 2, (r - g) / d + 4)) * 60
if white:
    mask = np.clip((0.18 - sat) / 0.08, 0, 1) * np.clip((mx - 0.45) / 0.15, 0, 1)
else:
    lo, hi = hue
    if lo > hi:
        h = np.where(h < hi + 30, h + 360, h); hi += 360
    in_hue = np.clip(1 - np.maximum(lo - h, h - hi) / 8, 0, 1)
    mask = in_hue * np.clip((sat - min_sat) / 0.2, 0, 1) * np.clip((mx - 0.15) / 0.15, 0, 1)
mimg = Image.fromarray((mask * 255).astype(np.uint8))
if white:      # white paint picks up specks of dirt as "not paint": fill them in
    mimg = mimg.filter(ImageFilter.MedianFilter(7)).filter(ImageFilter.MaxFilter(5))
mimg = mimg.filter(ImageFilter.MaxFilter(3)).filter(ImageFilter.GaussianBlur(1))
out_dir = os.path.dirname(src)
mimg.resize((min(1024, mimg.width), min(1024, mimg.height)), Image.BILINEAR).save(os.path.join(out_dir, 'paint_uv.png'), optimize=True)
lin = np.where(a <= 0.04045, a / 12.92, ((a + 0.055) / 1.055) ** 2.4)
luma = (lin @ np.array([0.2126, 0.7152, 0.0722], np.float32))
sel = mask > 0.5
paint_luma = float(np.median(luma[sel])) if sel.any() else 0.5
json.dump({'paint_luma': round(paint_luma, 4)}, open(os.path.join(out_dir, 'model.json'), 'w'))
print(src, im.size, 'paint coverage %.2f' % float(sel.mean()), 'paint_luma', round(paint_luma, 4))
