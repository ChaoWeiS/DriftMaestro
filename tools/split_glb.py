"""Split a huge single-mesh .glb into N smaller .glb files (by position along its longest axis) so
Blender can import and decimate them one at a time without running out of memory.

    python3 split_glb.py big.glb out_prefix N
writes out_prefix_0.glb ... out_prefix_{N-1}.glb, each with the same material and textures.
Handles the common case of one mesh with one triangle primitive (as AI model generators produce).
"""
import json, struct, sys
import numpy as np

src, prefix, n = sys.argv[1], sys.argv[2], int(sys.argv[3])
data = open(src, 'rb').read()
jlen = struct.unpack('<I', data[12:16])[0]
gj = json.loads(data[20:20 + jlen])
boff = 20 + jlen + 8
binc = data[boff:]

CT = {5126: np.float32, 5125: np.uint32, 5123: np.uint16, 5121: np.uint8}
NC = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4}

def acc(i):
    a = gj['accessors'][i]; bv = gj['bufferViews'][a['bufferView']]
    st = bv.get('byteOffset', 0) + a.get('byteOffset', 0)
    dt = CT[a['componentType']]; nc = NC[a['type']]
    arr = np.frombuffer(binc, dt, a['count'] * nc, st)
    return arr.reshape(-1, nc) if nc > 1 else arr

prim = gj['meshes'][0]['primitives'][0]
attrs = {k: acc(v) for k, v in prim['attributes'].items()}
tris = acc(prim['indices']).reshape(-1, 3)
pos = attrs['POSITION']
axis = int(np.argmax(pos.max(0) - pos.min(0)))
cent = pos[tris[:, 0], axis]
edges = np.quantile(cent, np.linspace(0, 1, n + 1))
images = [binc[gj['bufferViews'][im['bufferView']].get('byteOffset', 0):][:gj['bufferViews'][im['bufferView']]['byteLength']]
          for im in gj['images']]

for k in range(n):
    sel = (cent >= edges[k]) & ((cent < edges[k + 1]) if k < n - 1 else True)
    t = tris[sel]
    used, inv = np.unique(t, return_inverse=True)
    t = inv.reshape(-1, 3).astype(np.uint32)
    blobs, views, accs = [], [], []
    def add(b, target=None):
        off = sum(len(x) for x in blobs)
        blobs.append(b + b'\0' * (-len(b) % 4))
        v = {'buffer': 0, 'byteOffset': off, 'byteLength': len(b)}
        if target: v['target'] = target
        views.append(v); return len(views) - 1
    new_attrs = {}
    for name, arr in attrs.items():
        a = np.ascontiguousarray(arr[used]).astype(np.float32)
        acc_d = {'bufferView': add(a.tobytes(), 34962), 'componentType': 5126, 'count': len(a),
                 'type': {1: 'SCALAR', 2: 'VEC2', 3: 'VEC3', 4: 'VEC4'}[a.shape[1]]}
        if name == 'POSITION':
            acc_d['min'] = a.min(0).tolist(); acc_d['max'] = a.max(0).tolist()
        accs.append(acc_d); new_attrs[name] = len(accs) - 1
    accs.append({'bufferView': add(t.tobytes(), 34963), 'componentType': 5125, 'count': t.size, 'type': 'SCALAR'})
    idx = len(accs) - 1
    new_images = []
    for im, b in zip(gj['images'], images):
        d = dict(im); d['bufferView'] = add(bytes(b)); new_images.append(d)
    out = {'asset': {'version': '2.0'}, 'scene': 0, 'scenes': [{'nodes': [0]}],
           'nodes': [{'mesh': 0, 'name': 'part%d' % k}],
           'meshes': [{'primitives': [{'attributes': new_attrs, 'indices': idx, 'material': prim.get('material', 0)}]}],
           'materials': gj['materials'], 'textures': gj.get('textures', []), 'images': new_images,
           'samplers': gj.get('samplers', []), 'accessors': accs, 'bufferViews': views,
           'buffers': [{'byteLength': sum(len(x) for x in blobs)}]}
    js = json.dumps(out).encode(); js += b' ' * (-len(js) % 4)
    bn = b''.join(blobs)
    with open('%s_%d.glb' % (prefix, k), 'wb') as f:
        f.write(struct.pack('<III', 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(bn)))
        f.write(struct.pack('<II', len(js), 0x4E4F534A)); f.write(js)
        f.write(struct.pack('<II', len(bn), 0x004E4942)); f.write(bn)
    print('part', k, len(t), 'tris')
