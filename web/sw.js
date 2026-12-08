// DriftMaestro service worker (3d branch): keeps the game's big files in this browser so the
// next visit starts from them instead of the internet.
//   index.wasm  (the Godot engine, ~40 MB)  kept until the engine version changes
//   index.pck?v=<build>  (the game data)    kept per build; older builds' copies are dropped
//   the page, index.js, icons               always fetched fresh (so updates show at once),
//                                           with the saved copy used when offline
// Only this folder's own files: the 3D preview at /3d/ is not touched by the main game's page.
const BUILD = '__BUILD__';
const ENGINE = '__ENGINE__';
const CACHE = 'driftmaestro-' + ENGINE;

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil((async () => {
  for (const k of await caches.keys()) {
    if (k.startsWith('driftmaestro-') && k !== CACHE) await caches.delete(k);   // old engine
  }
  await self.clients.claim();
})()));

self.addEventListener('fetch', (e) => {
  const req = e.request;
  const base = self.registration.scope;
  if (req.method !== 'GET' || !req.url.startsWith(base)) return;
  const rel = req.url.slice(base.length);
  if (rel.includes('/')) return;                     // a sub-folder (another build): not ours
  const path = rel.split('?')[0].split('#')[0];
  if (path === 'index.wasm') {
    e.respondWith(keep(req, 'index.wasm?engine=' + ENGINE, 'index.wasm?'));
  } else if (path === 'index.pck' && rel.includes('v=')) {
    e.respondWith(keep(req, rel, 'index.pck?'));
  } else if (path === '' || path === 'index.html' || path === 'index.js' || path.endsWith('.png')
             || path.endsWith('.ico') || path.endsWith('.svg')) {
    e.respondWith(fresh(req, path || 'index.html'));
  }
});

// Saved copy if we have it, else download once and save it (dropping older copies of the same file).
async function keep(req, key, family) {
  const cache = await caches.open(CACHE);
  const hit = await cache.match(key);
  if (hit) return hit;
  const res = await fetch(req);
  if (res.ok && res.status === 200) {
    for (const old of await cache.keys()) {
      const k = old.url.slice(self.registration.scope.length);
      if (k.startsWith(family) && k !== key) await cache.delete(old);
    }
    await cache.put(key, res.clone());
  }
  return res;
}

// The latest from the internet (saved for offline use), or the saved copy if there's no connection.
async function fresh(req, key) {
  const cache = await caches.open(CACHE);
  try {
    const res = await fetch(req, { cache: 'no-cache' });
    if (res.ok && res.status === 200) await cache.put(key, res.clone());
    return res;
  } catch (err) {
    const hit = await cache.match(key);
    if (hit) return hit;
    throw err;
  }
}
