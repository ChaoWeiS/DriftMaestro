"""Make the paint mask and drop shadow for a rendered body sprite.

Usage: python make_masks.py sprite_dir [--hue 30-60]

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
if '--hue' in sys.argv:
    a, b = sys.argv[sys.argv.index('--hue') + 1].split('-')
    hue = (float(a), float(b))

img = np.asarray(Image.open(os.path.join(d, 'body.png')).convert('RGBA')).astype(np.float32) / 255
rgb, alpha = img[..., :3], img[..., 3]
mx, mn = rgb.max(-1), rgb.min(-1)
sat = np.where(mx > 0, (mx - mn) / np.maximum(mx, 1e-6), 0)
# hue in degrees
r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
delta = np.maximum(mx - mn, 1e-6)
h = np.where(mx == r, ((g - b) / delta) % 6, np.where(mx == g, (b - r) / delta + 2, (r - g) / delta + 4)) * 60

in_hue = np.clip(1 - np.maximum(hue[0] - h, h - hue[1]) / 8, 0, 1)   # soft edges on the hue range
mask = in_hue * np.clip((sat - 0.35) / 0.2, 0, 1) * np.clip((mx - 0.15) / 0.15, 0, 1) * alpha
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
