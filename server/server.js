// DriftMaestro relay server.
//
// Runs on the PC next to the TV. It
//   * serves the phone controller page (and the car sprites it draws),
//   * hands the TV game a room code + QR code,
//   * passes each phone's inputs to the game and the game's feedback back.
//
//   cd server && npm install && npm start
//
// Messages (JSON over WebSocket at /ws):
//   game  -> server  {t:"host", code?}              claim a room (code = keep the old one after a reconnect)
//   server -> game   {t:"room", code, url}
//   phone -> server  {t:"join", room, name}
//   server -> phone  {t:"joined", id}               server -> game {t:"join", id, name, car, tune}
//   phone -> server  {t:"in", s, k, g, b, h}         steer -1..1 (+left), touching, gas, brake, handbrake
//   server -> game   {t:"in", id, s, k, g, b, h}
//   game  -> server  {t:..., id, ...}                anything with an id is passed to that phone
//                                                    (assign colour, map, feedback for haptics/wheel)
//   game  -> server  {t:..., (no id)}                passed to every phone (world snapshot)
//   server -> game   {t:"leave", id}                 server -> phones {t:"host_gone"}

const http = require('http');
const fs = require('fs');
const path = require('path');
const os = require('os');
const { WebSocketServer } = require('ws');
const QRCode = require('qrcode');

const PORT = Number(process.env.PORT) || 8080;
// Version shown on the TV and at /health: "v<number of commits>", the same number the game build shows.
// From git when the history is here; otherwise asked from GitHub; otherwise the short commit id.
const COMMIT = process.env.RENDER_GIT_COMMIT || '';
let VERSION = COMMIT ? COMMIT.slice(0, 7) : 'local';
try {
  const n = require('child_process').execSync('git rev-list --count HEAD', { cwd: __dirname, stdio: ['ignore', 'pipe', 'ignore'] })
    .toString().trim();
  const shallow = require('child_process').execSync('git rev-parse --is-shallow-repository', { cwd: __dirname, stdio: ['ignore', 'pipe', 'ignore'] })
    .toString().trim();
  if (/^\d+$/.test(n) && shallow === 'false') VERSION = 'v' + n;
} catch (e) { /* no git here */ }
if (!VERSION.startsWith('v') && COMMIT) {
  // GitHub: one commit per page, so the last page number is the commit count
  require('https').get({
    host: 'api.github.com', path: `/repos/ChaoWeiS/DriftMaestro/commits?sha=${COMMIT}&per_page=1`,
    headers: { 'User-Agent': 'driftmaestro-relay' },
  }, r => {
    const m = /[?&]page=(\d+)>; rel="last"/.exec(r.headers.link || '');
    if (m) VERSION = 'v' + m[1];
    r.resume();
  }).on('error', () => {});
}
const PUBLIC = path.join(__dirname, 'public');
const ASSETS = path.join(__dirname, '..', 'assets');
const TRACKS = path.join(__dirname, '..', 'tracks');
const STATIC_DIRS = {
  '/tracks/': TRACKS,
  '/cars/': path.join(__dirname, '..', 'cars'),
  '/audio/': path.join(ASSETS, 'audio'),
  '/car/': path.join(ASSETS, 'sprites', 'cars'),      // /car/<body>/body.png ...
  '/ui/': path.join(ASSETS, 'ui'),
  '/props/': path.join(ASSETS, 'props2d'),            // trees and rocks from above (tools/build_props.py)
  '/': PUBLIC,
};
const MIME = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.css': 'text/css',
  '.png': 'image/png', '.woff2': 'font/woff2', '.wav': 'audio/wav', '.mp3': 'audio/mpeg', '.svg': 'image/svg+xml', '.json': 'application/json',
};
const CODE_CHARS = 'ABCDEFGHJKLMNPQRSTUVWXYZ';   // no I/O to avoid mix-ups with 1/0

// ------------------------------------------------------------------ helpers
function lanAddress() {
  const skip = /vEthernet|WSL|VirtualBox|VMware|Hyper-V|Loopback|docker|utun|tailscale|zerotier/i;
  const candidates = [];
  for (const [name, addrs] of Object.entries(os.networkInterfaces())) {
    for (const a of addrs || []) {
      if (a.family === 'IPv4' && !a.internal) candidates.push({ name, address: a.address });
    }
  }
  const good = candidates.filter(c => !skip.test(c.name));
  const pick = (good.length ? good : candidates)
    .sort((x, y) => rank(x.address) - rank(y.address))[0];
  return pick ? pick.address : 'localhost';
}
function rank(ip) {   // prefer typical home-router ranges
  if (ip.startsWith('192.168.')) return 0;
  if (ip.startsWith('10.')) return 1;
  if (/^172\.(1[6-9]|2\d|3[01])\./.test(ip)) return 2;
  return 3;
}
const HOST_IP = process.argv[2] || process.env.HOST_IP || lanAddress();
// Where phones should open the page. Hosted online (e.g. Render) this is the
// public https address; on a home PC it is the PC's Wi-Fi address.
const PUBLIC_URL = (process.env.PUBLIC_URL || '').replace(/\/+$/, '');
const LAN_URL = `http://${HOST_IP}:${PORT}`;
function baseUrlFor(req) {
  if (PUBLIC_URL) return PUBLIC_URL;
  const host = String(req.headers['x-forwarded-host'] || req.headers.host || '');
  if (!host || /^(localhost|127\.|\[::1\])/.test(host)) return LAN_URL;   // game on this PC
  const proto = String(req.headers['x-forwarded-proto'] || 'http').split(',')[0].trim();
  return `${proto}://${host}`;
}
const joinUrl = (code, base) => `${base || (rooms.get(code) || {}).base || LAN_URL}/?r=${code}`;

function newCode() {
  for (;;) {
    let c = '';
    for (let i = 0; i < 4; i++) c += CODE_CHARS[Math.floor(Math.random() * CODE_CHARS.length)];
    if (!rooms.has(c)) return c;
  }
}
const num = (v, lo, hi) => {
  const n = Number(v);
  return Number.isFinite(n) ? Math.min(hi, Math.max(lo, n)) : 0;
};
function send(ws, obj) {
  if (ws && ws.readyState === 1) ws.send(typeof obj === 'string' ? obj : JSON.stringify(obj));
}

// ------------------------------------------------------------------ http
const server = http.createServer(async (req, res) => {
  // the web version of the game runs on another site (GitHub Pages) and loads the QR from here
  res.setHeader('Access-Control-Allow-Origin', '*');
  if (req.method === 'OPTIONS') {
    res.writeHead(204, { 'Access-Control-Allow-Methods': 'GET', 'Access-Control-Allow-Headers': '*' });
    return res.end();
  }
  const url = new URL(req.url, 'http://x');
  let p = decodeURIComponent(url.pathname);

  const qr = p.match(/^\/qr\/([A-Z]{4})\.png$/);
  if (qr) {
    try {
      const png = await QRCode.toBuffer(joinUrl(qr[1]), { margin: 1, scale: 8, errorCorrectionLevel: 'M' });
      res.writeHead(200, { 'Content-Type': 'image/png', 'Cache-Control': 'no-store' });
      return res.end(png);
    } catch (e) {
      res.writeHead(500); return res.end('qr failed');
    }
  }
  if (p === '/health') {
    res.writeHead(200, { 'Content-Type': 'text/plain' });
    return res.end('ok ' + VERSION);
  }
  if (p === '/info') {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    return res.end(JSON.stringify({ version: VERSION, ip: HOST_IP, port: PORT, rooms: [...rooms.keys()] }));
  }
  if (p === '/tracks/index.json') {   // the built-in tracks, for practising on a phone
    try {
      const list = fs.readdirSync(TRACKS).filter(f => f.endsWith('.json')).sort().map(f => {
        const t = JSON.parse(fs.readFileSync(path.join(TRACKS, f), 'utf8'));
        return { file: f, name: t.name || f, walls: !!t.walls, open: !!t.open, laps: t.laps | 0 };
      });
      res.writeHead(200, { 'Content-Type': 'application/json' });
      return res.end(JSON.stringify(list));
    } catch (e) { res.writeHead(500); return res.end('[]'); }
  }
  if (p === '/' || p === '/play' || p === '/play/') p = '/index.html';   // /play: race on the phone alone

  for (const [prefix, dir] of Object.entries(STATIC_DIRS)) {
    if (!p.startsWith(prefix)) continue;
    const file = path.resolve(dir, '.' + p.slice(prefix.length - 1));
    if (!file.startsWith(dir + path.sep)) break;          // no ../ escapes
    return fs.readFile(file, (err, data) => {
      if (err) { res.writeHead(404); return res.end('not found'); }
      res.writeHead(200, {
        'Content-Type': MIME[path.extname(file)] || 'application/octet-stream',
        'Cache-Control': 'no-cache',
      });
      res.end(data);
    });
  }
  res.writeHead(404); res.end('not found');
});

// ------------------------------------------------------------------ rooms
// code -> { host: ws|null, phones: Map<id, ws>, next: number, empty_since }
const rooms = new Map();

const wss = new WebSocketServer({ server, path: '/ws', perMessageDeflate: false, maxPayload: 1024 * 1024 });   // a track with its scenery can be ~300 KB

wss.on('connection', (ws, req) => {
  ws.base = baseUrlFor(req);
  ws.role = null;      // "host" | "phone"
  ws.room = null;
  ws.id = null;
  ws.isAlive = true;
  ws.on('pong', () => { ws.isAlive = true; });

  ws.on('message', raw => {
    let m;
    try { m = JSON.parse(raw); } catch { return; }
    if (!m || typeof m.t !== 'string') return;

    // ---- not identified yet
    if (!ws.role) {
      if (m.t === 'host') {
        let code = typeof m.code === 'string' && /^[A-Z]{4}$/.test(m.code) ? m.code : null;
        let room = code && rooms.get(code);
        if (room && room.host && room.host.readyState === 1) { code = null; room = null; } // taken
        if (!code) code = newCode();
        if (!room) { room = { host: null, phones: new Map(), next: 1 }; rooms.set(code, room); }
        room.host = ws; room.empty_since = null; room.base = ws.base;
        ws.role = 'host'; ws.room = code;
        // single player: the QR opens the phone straight into the TV's chosen mode
        const solo = m.solo === 'wheel' || m.solo === 'tilt' ? m.solo : null;
        const url = joinUrl(code) + (solo ? '&solo=' + solo : '');
        // the QR travels inside the message, so the game needs no extra download
        // (a browser game on another site can't always fetch images from here)
        QRCode.toBuffer(url, { margin: 1, scale: 8, errorCorrectionLevel: 'M' })
          .then(png => send(ws, { t: 'room', code, url, ver: VERSION, qr: png.toString('base64') }))
          .catch(() => send(ws, { t: 'room', code, url, ver: VERSION }));
        // phones that waited through a game restart: announce them again
        for (const [id, phone] of room.phones) send(ws, { t: 'join', id, name: phone.name, car: phone.car, tune: phone.tune });
        for (const phone of room.phones.values()) send(phone, { t: 'host_back' });
        console.log(`[${code}] game connected`);
      } else if (m.t === 'join') {
        const code = String(m.room || '').toUpperCase().trim();
        const room = rooms.get(code);
        if (!room) return send(ws, { t: 'error', msg: 'No game with that code' });
        if (room.phones.size >= 16) return send(ws, { t: 'error', msg: 'Game is full' });
        const name = String(m.name || '').replace(/[^\p{L}\p{N} _.\-!?']/gu, '').trim().slice(0, 14) || 'Driver';
        const id = 'p' + room.next++;
        ws.role = 'phone'; ws.room = code; ws.id = id; ws.name = name;
        // the car they built in the garage: a type id and three 0..1 sliders
        ws.car = /^[a-z0-9_]{1,16}$/.test(String(m.car || '')) ? String(m.car) : 'street';
        const t = m.tune && typeof m.tune === 'object' ? m.tune : {};
        ws.tune = {};
        for (const k of ['gearing', 'brakes', 'downforce']) if (typeof t[k] === 'number') ws.tune[k] = num(t[k], 0, 1);
        if (['rwd', 'fwd', 'awd'].includes(t.drive)) ws.tune.drive = t.drive;
        if (/^[a-z0-9_]{1,24}$/.test(String(t.body || ''))) ws.tune.body = String(t.body);
        if (/^#[0-9a-fA-F]{6}$/.test(String(t.color || ''))) ws.tune.color = String(t.color).toLowerCase();   // chosen paint
        room.phones.set(id, ws);
        send(ws, { t: 'joined', id, code });
        send(room.host, { t: 'join', id, name, car: ws.car, tune: ws.tune });
        console.log(`[${code}] ${name} joined as ${id} (${room.phones.size} players)`);
      }
      return;
    }

    const room = rooms.get(ws.room);
    if (!room) return;

    if (ws.role === 'phone') {
      if (m.t === 'start') { send(room.host, { t: 'start', id: ws.id }); return; }   // a driver's "Start race"
      if (m.t === 'in') {
        // forward straight away, sanitised; this is the hot path (~60/s per phone)
        send(room.host, `{"t":"in","id":"${ws.id}","s":${num(m.s, -1, 1).toFixed(3)},"k":${m.k ? 1 : 0},` +
          `"g":${num(m.g, 0, 1).toFixed(3)},"b":${num(m.b, 0, 1).toFixed(3)},"h":${m.h ? 1 : 0}}`);
      }
      return;
    }

    // host -> every phone (e.g. the world snapshot for the surround view)
    if (ws.role === 'host' && m.id === undefined) {
      const text = raw.toString();
      for (const phone of room.phones.values()) send(phone, text);
      return;
    }
    // host -> one phone
    if (ws.role === 'host' && typeof m.id === 'string') {
      const phone = room.phones.get(m.id);
      if (phone) {
        if (m.t === 'kick') phone.close(4000, 'removed');
        else send(phone, raw.toString());
      }
    }
  });

  ws.on('close', () => {
    const room = rooms.get(ws.room);
    if (!room) return;
    if (ws.role === 'phone') {
      room.phones.delete(ws.id);
      send(room.host, { t: 'leave', id: ws.id });
      console.log(`[${ws.room}] ${ws.name} left`);
    } else if (ws.role === 'host' && room.host === ws) {
      room.host = null;
      room.empty_since = Date.now();
      for (const phone of room.phones.values()) send(phone, { t: 'host_gone' });
      console.log(`[${ws.room}] game disconnected (room kept for 10 min)`);
    }
  });
});

// drop dead connections and rooms the game never came back to
setInterval(() => {
  for (const ws of wss.clients) {
    if (!ws.isAlive) { ws.terminate(); continue; }
    ws.isAlive = false;
    ws.ping();
  }
  for (const [code, room] of rooms) {
    if (!room.host && room.empty_since && Date.now() - room.empty_since > 10 * 60 * 1000) {
      for (const phone of room.phones.values()) phone.close(4001, 'game ended');
      rooms.delete(code);
    }
  }
}, 5000);

server.listen(PORT, '0.0.0.0', () => {
  if (process.env.RENDER || PUBLIC_URL) {
    console.log(`DriftMaestro relay listening on ${PORT}${PUBLIC_URL ? ' (' + PUBLIC_URL + ')' : ''}`);
    return;
  }
  console.log('');
  console.log('  DriftMaestro server running');
  console.log(`  Phones join at:  http://${HOST_IP}:${PORT}`);
  console.log(`  Game connects to: ws://127.0.0.1:${PORT}/ws`);
  console.log('');
  console.log('  Phones must be on the same Wi-Fi as this PC. If they cannot load the page,');
  console.log('  allow Node.js through Windows Firewall (Private networks).');
  console.log('  Wrong address? Start with:  npm start -- 192.168.x.x');
  console.log('');
});
