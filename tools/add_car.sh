#!/usr/bin/env bash
# Add a car body to DriftMaestro from a 3D model.
#
#   tools/add_car.sh model.glb <id> "<Name>" [paint-hue-range] ["<blurb>"]
#   e.g.  tools/add_car.sh ~/cars/hatch.glb hatch "Hot Hatch" 200-240 "Small and nimble."
#
# The model must follow the project convention (see tools/render_sprites.py): metres, the car's
# front facing Blender -Y, up +Z, and one object per wheel named Wheel_FL, Wheel_FR, Wheel_RL,
# Wheel_RR. paint-hue-range picks out the body paint by colour (degrees: red ~0-20, orange 20-40,
# yellow 30-60, green 90-150, blue 200-250) so the game can repaint it in each player's colour.
#
# Writes assets/sprites/cars/<id>/ (body, wheel, paint mask, shadow, normal map, car.json) and
# adds the body to cars/cars.json. Needs Blender's Python module (pip install bpy), numpy, Pillow.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
model="$1"; id="$2"; name="$3"; hue="${4:-30-60}"; blurb="${5:-}"
out="$here/../assets/sprites/cars/$id"
python3 "$here/render_sprites.py" "$model" "$out"
python3 "$here/make_masks.py" "$out" --hue "$hue"
python3 - "$here/../cars/cars.json" "$id" "$name" "$blurb" <<'PY'
import json, sys
path, id_, name, blurb = sys.argv[1:5]
d = json.load(open(path))
bodies = [b for b in d.get('bodies', []) if b['id'] != id_]
bodies.append({'id': id_, 'name': name, 'blurb': blurb})
d['bodies'] = bodies
json.dump(d, open(path, 'w'), indent=1)
print('added body', id_, '-', len(bodies), 'bodies now')
PY
