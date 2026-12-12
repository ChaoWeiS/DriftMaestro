"""Make the paint mask and drop shadow for a rendered body sprite.

Usage: python make_masks.py sprite_dir [--hue 30-60 | --hue 345-15 | --hue white] [--sat 0.35] [--no-windscreen]
(a range that wraps past 360 works for reds; "white" picks bright unsaturated paint)

Reads body.png, writes:
  paint_mask.png  white where the body paint is (found by hue), used by the
                  recolour shader to repaint the car any colour in game
  shadow.png      soft blurred silhouette for the drop shadow
and adds "paint_luma" (typical brightness of the paint) to car.json.
"""
import sys, json, os, colorsys
import numpy as np
from PIL import Image, ImageFilter

d = sys.argv[1]
hue = (30, 60)
white = False
min_sat = float(sys.argv[sys.argv.index('--sat') + 1]) if '--sat' in sys.argv else 0.35   # pale paint: lower
if '--hue' in sys.argv:
    spec = sys.argv[sys.argv.index('--hue') + 1]
    if spec == 'white':
        white = True
    else:
        a, b = spec.split('-')
        hue = (float(a), float(b))

img = np.asarray(Image.open(os.path.join(d, 'body.png')).convert('RGBA')).astype(np.float32) / 255
rgb, alpha = img[..., :3], img[..., 3]
mx, mn = rgb.max(-1), rgb.min(-1)
sat = np.where(mx > 0, (mx - mn) / np.maximum(mx, 1e-6), 0)
# hue in degrees
r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
delta = np.maximum(mx - mn, 1e-6)
h = np.where(mx == r, ((g - b) / delta) % 6, np.where(mx == g, (b - r) / delta + 2, (r - g) / delta + 4)) * 60

if white:
    mask = np.clip((0.18 - sat) / 0.08, 0, 1) * np.clip((mx - 0.45) / 0.15, 0, 1) * alpha
else:
    lo, hi = hue
    if lo > hi:                                   # wraps through 0 (reds)
        h = np.where(h < hi + 30, h + 360, h); hi += 360
    in_hue = np.clip(1 - np.maximum(lo - h, h - hi) / 8, 0, 1)   # soft edges on the hue range
    mask = in_hue * np.clip((sat - min_sat) / 0.2, 0, 1) * np.clip((mx - 0.15) / 0.15, 0, 1) * alpha
if '--rendered' in sys.argv and os.path.exists(os.path.join(d, 'paint_mask_render.png')):
    # render_sprites.py drew the model's own paint mask: use it, not the colour guess
    pm = np.asarray(Image.open(os.path.join(d, 'paint_mask_render.png')).convert('RGBA')).astype(np.float32) / 255
    mask = pm[..., 0] * alpha
    os.remove(os.path.join(d, 'paint_mask_render.png'))
if '--no-windscreen' in sys.argv and os.path.exists(os.path.join(d, 'normal.png')):
    # leave out steeply forward-sloping surface (the windscreen) when glass and paint look alike;
    # works on a normal map that has had its blue flipped or not (only x is used)
    nx = np.asarray(Image.open(os.path.join(d, 'normal.png')).convert('RGB')).astype(np.float32)[..., 0] / 127.5 - 1
    mask = mask * np.clip((0.55 - nx) / 0.12, 0, 1)
mask_img = Image.fromarray((mask * 255).astype(np.uint8)).filter(ImageFilter.MedianFilter(3))
mask_img.save(os.path.join(d, 'paint_mask.png'))

luma = (0.299 * r + 0.587 * g + 0.114 * b)
paint_luma = float(np.median(luma[mask > 0.8])) if (mask > 0.8).any() else 0.6

sil = Image.fromarray((alpha * 255).astype(np.uint8))
pad = 24
canvas = Image.new('L', (sil.width + pad * 2, sil.height + pad * 2), 0)
canvas.paste(sil, (pad, pad))
blur = canvas.filter(ImageFilter.GaussianBlur(10))
shadow = Image.merge('RGBA', [Image.new('L', blur.size, 0)] * 3 + [blur.point(lambda v: int(v * 0.55))])
shadow.save(os.path.join(d, 'shadow.png'))

# normal map from render_sprites.py: Blender's camera space counts "towards the camera" as -z;
# flip blue once so it reads the usual way (blue = facing up)
meta_path = os.path.join(d, 'car.json')
_meta = json.load(open(meta_path))
npath = os.path.join(d, 'normal.png')
if os.path.exists(npath) and not _meta.get('normal_map'):
    n = np.asarray(Image.open(npath).convert('RGBA')).copy()
    n[..., 2] = 255 - n[..., 2]
    Image.fromarray(n).save(npath)
    _meta['normal_map'] = 'x forward (image right), y = car left (image up), z up; colour = n*0.5+0.5'
    json.dump(_meta, open(meta_path, 'w'), indent=2)

meta = json.load(open(meta_path))
meta['paint_luma'] = round(paint_luma, 4)
meta['paint_coverage'] = round(float((mask > 0.5).sum() / max((alpha > 0.5).sum(), 1)), 3)
json.dump(meta, open(meta_path, 'w'), indent=2)
print('paint_luma', meta['paint_luma'], 'coverage', meta['paint_coverage'])
