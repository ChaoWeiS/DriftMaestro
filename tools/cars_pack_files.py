"""Write the list of files for the WebCars export preset (cars.pck): every model and texture under
assets/models/cars. Run from the repo root before exporting it (tools/ci_build.sh does)."""
import os, re

files = []
for root, _, names in os.walk('assets/models/cars'):
    for n in sorted(names):
        if n.lower().endswith(('.gltf', '.glb', '.jpg', '.jpeg', '.png', '.webp')):
            files.append('res://' + os.path.join(root, n).replace(os.sep, '/'))
files.sort()
p = 'export_presets.cfg'
s = open(p, encoding='utf-8').read()
start = s.index('name="WebCars"')
end = s.find('[preset.', start)
end = len(s) if end < 0 else end
block = s[start:end]
lst = 'export_files=PackedStringArray(%s)' % ', '.join('"%s"' % f for f in files)
block = re.sub(r'export_files=PackedStringArray\(.*?\)', lambda m: lst, block, count=1, flags=re.S)
open(p, 'w', encoding='utf-8').write(s[:start] + block + s[end:])
print('cars.pck: %d files' % len(files))
