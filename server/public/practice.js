"use strict";
// Practice on the phone alone (no TV): the same track maths, car physics and
// lap counting as the Godot game (scripts/track.gd, scripts/car.gd,
// scripts/game.gd), run right here. The phone page talks to it the way it
// talks to the TV: it gets the same "map", "w" (world) and "fb" (feedback)
// data, so the drawing and the dashboard are shared.

const PracticeTrack = (() => {
  const STEP = 2.0, CORNER = 1 / 45, MARKS = [200, 150, 100, 50];
  const catmull = (p0, p1, p2, p3, t) => {
    const t2 = t * t, t3 = t2 * t;
    return [0, 1].map(i => 0.5 * ((2 * p1[i]) + (-p0[i] + p2[i]) * t + (2 * p0[i] - 5 * p1[i] + 4 * p2[i] - p3[i]) * t2
      + (-p0[i] + 3 * p1[i] - 3 * p2[i] + p3[i]) * t3));
  };
  function build(data) {
    const ctrl = data.points, n = ctrl.length, pts = [];
    for (let i = 0; i < n; i++) {
      const p0 = ctrl[(i - 1 + n) % n], p1 = ctrl[i], p2 = ctrl[(i + 1) % n], p3 = ctrl[(i + 2) % n];
      const steps = Math.max(2, Math.ceil(Math.hypot(p2[0] - p1[0], p2[1] - p1[1]) / STEP));
      for (let k = 0; k < steps; k++) pts.push(catmull(p0, p1, p2, p3, k / steps));
    }
    const m = pts.length, normals = [], curv = [], cum = [];
    let length = 0;
    for (let i = 0; i < m; i++) {
      const a = pts[(i - 1 + m) % m], b = pts[i], c = pts[(i + 1) % m];
      let tx = c[0] - a[0], ty = c[1] - a[1]; const l = Math.hypot(tx, ty) || 1; tx /= l; ty /= l;
      normals.push([ty, -tx]);
      cum.push(length);
      length += Math.hypot(c[0] - b[0], c[1] - b[1]);
      const a2 = pts[(i - 3 + m) % m], c2 = pts[(i + 3) % m];
      let d1x = b[0] - a2[0], d1y = b[1] - a2[1], d2x = c2[0] - b[0], d2y = c2[1] - b[1];
      const l1 = Math.hypot(d1x, d1y) || 1, l2 = Math.hypot(d2x, d2y) || 1;
      d1x /= l1; d1y /= l1; d2x /= l2; d2y /= l2;
      const turn = Math.atan2(d1x * d2y - d1y * d2x, d1x * d2x + d1y * d2y);
      curv.push(-turn / Math.max(Math.hypot(c2[0] - a2[0], c2[1] - a2[1]) * 0.5, 0.01));
    }
    const width = Math.min(40, Math.max(6, +data.width || 14)), walls = Math.max(0, +data.walls || 0);
    let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
    for (const [x, y] of pts) { x0 = Math.min(x0, x); y0 = Math.min(y0, y); x1 = Math.max(x1, x); y1 = Math.max(y1, y); }
    const g = width / 2 + 30;
    const t = { name: data.name || 'Track', width, walls, pts, normals, curv, cum, length,
      bounds: [x0 - g, y0 - g, x1 - x0 + 2 * g, y1 - y0 + 2 * g] };
    t.poseAt = d => {
      d = ((d % length) + length) % length;
      let i = 0; while (i < m - 1 && cum[i + 1] <= d) i++;
      const j = (i + 1) % m, a = pts[i], b = pts[j];
      const seg = Math.hypot(b[0] - a[0], b[1] - a[1]) || 1, f = Math.min(1, Math.max(0, (d - cum[i]) / seg));
      return { x: a[0] + (b[0] - a[0]) * f, y: a[1] + (b[1] - a[1]) * f, r: Math.atan2(b[1] - a[1], b[0] - a[0]) };
    };
    t.gridSlot = k => {
      const row = Math.floor(k / 2), side = k % 2 === 0 ? -1 : 1, p = t.poseAt(-8 - row * 7.5);
      const lx = Math.sin(p.r), ly = -Math.cos(p.r), off = Math.min(3.4, width * 0.25) * side;
      return { x: p.x + lx * off, y: p.y + ly * off, r: p.r };
    };
    t.segDist = (x, y, i) => {
      const a = pts[i], b = pts[(i + 1) % m], dx = b[0] - a[0], dy = b[1] - a[1], L = dx * dx + dy * dy;
      const f = L ? Math.max(0, Math.min(1, ((x - a[0]) * dx + (y - a[1]) * dy) / L)) : 0;
      const cx = a[0] + dx * f, cy = a[1] + dy * f;
      return { d: Math.hypot(x - cx, y - cy), cx, cy };
    };
    t.nearest = (x, y, hint = -1, win = 30) => {
      let best = 0, bd = Infinity;
      const from = hint < 0 ? 0 : hint - win, count = hint < 0 ? m : win * 2 + 1;
      for (let k = 0; k < count; k++) {
        const i = (((from + k) % m) + m) % m, d = t.segDist(x, y, i).d;
        if (d < bd) { bd = d; best = i; }
      }
      return best;
    };
    // brake boards, as in track.gd
    const marks = [], sharp = curv.map(c => Math.abs(c) > CORNER);
    for (let e = 0; e < m; e++) {
      if (!sharp[e]) continue;
      let entry = true;
      for (let k = 1; k < 8; k++) if (sharp[(e - k + m) % m]) { entry = false; break; }
      if (!entry) continue;
      let back = 0, k = e;
      while (back < 260) { k = (k - 1 + m) % m; if (sharp[k]) break; back += Math.hypot(pts[(k + 1) % m][0] - pts[k][0], pts[(k + 1) % m][1] - pts[k][1]); }
      const side = curv[e] > 0 ? -1 : 1;
      for (const d of MARKS) {
        if (back < d + 10) continue;
        const p = t.poseAt(cum[e] - d), lx = Math.sin(p.r), ly = -Math.cos(p.r), o = side * (width / 2 + 2.8);
        marks.push([p.x + lx * o, p.y + ly * o, p.r, d]);
      }
    }
    t.marks = marks;
    t.wallDist = walls > 0 ? width / 2 + walls : 0;
    return t;
  }
  return { build };
})();


class PracticeRace {
  constructor(trackData, laps) {
    this.track = PracticeTrack.build(trackData);
    this.laps = laps;
    this.car = this.newCar();
    this.reset();
  }
  newCar() {
    return { x: 0, y: 0, r: 0, vx: 0, vy: 0, steer: 0, yaw: 0, drifting: false, slip: 0, speed: 0, grass: false };
  }
  reset() {
    const s = this.track.gridSlot(0), c = this.car;
    Object.assign(c, this.newCar(), { x: s.x, y: s.y, r: s.r });
    this.idx = this.track.nearest(s.x, s.y);
    this.cp = 3; this.lapsDone = -1; this.lapStart = 0; this.best = 0;
    this.state = 1; this.stateTime = 0; this.raceTime = 0; this.finishTime = 0; this.newRecord = null;
  }
  // map message for the phone's track drawing
  mapMsg() {
    const t = this.track, flat = [];
    for (let i = 0; i < t.pts.length; i += 2) flat.push(t.pts[i][0], t.pts[i][1]);
    return { t: 'map', name: t.name, width: t.width, pts: flat, bounds: t.bounds, marks: t.marks, walls: t.wallDist };
  }
  // one frame: inputs in, physics, laps
  update(dt, inp) {
    this.stateTime += dt;
    if (this.state === 1 && this.stateTime >= 3) { this.state = 2; this.stateTime = 0; this.raceTime = 0; this.lapStart = 0; }
    if (this.state === 2) this.raceTime += dt;
    const n = Math.max(1, Math.ceil(dt / (1 / 120))), h = dt / n;
    for (let i = 0; i < n; i++) { this.follow(); this.step(h, inp); }
  }
  follow() {
    const t = this.track, c = this.car, m = t.pts.length;
    let idx = t.nearest(c.x, c.y, this.idx, 30), sd = t.segDist(c.x, c.y, idx);
    if (sd.d > t.width * 2.5) { idx = t.nearest(c.x, c.y); sd = t.segDist(c.x, c.y, idx); }
    c.grass = sd.d > t.width / 2 + 0.4;
    if (t.wallDist > 0 && sd.d > t.wallDist - 1) {           // bounce off the wall
      const ox = (c.x - sd.cx) / (sd.d || 1), oy = (c.y - sd.cy) / (sd.d || 1);
      c.x = sd.cx + ox * (t.wallDist - 1); c.y = sd.cy + oy * (t.wallDist - 1);
      const vo = c.vx * ox + c.vy * oy;
      if (vo > 0) { c.vx -= ox * vo * 1.3; c.vy -= oy * vo * 1.3; c.vx *= 0.9; c.vy *= 0.9; c.yaw *= 0.6; }
    }
    const prev = this.idx; this.idx = idx;
    if (this.state !== 2 || this.finishTime) return;
    const f = idx / m;
    if (this.cp === 1 && f > 0.30 && f < 0.50) this.cp = 2;
    else if (this.cp === 2 && f > 0.63 && f < 0.85) this.cp = 3;
    else if (this.cp === 3 && prev / m > 0.8 && f < 0.2) {
      this.lapsDone++; this.cp = 1;
      if (this.lapsDone >= 1) { const lt = this.raceTime - this.lapStart; if (!this.best || lt < this.best) this.best = lt; }
      this.lapStart = this.raceTime;
      if (this.lapsDone >= this.laps) { this.finishTime = this.raceTime; this.state = 3; this.stateTime = 0; this.saveRecords(); }
    }
  }
  // car physics: a line-by-line port of scripts/car.gd step()
  step(dt, inp) {
    const c = this.car, P = PracticeRace.TUNE;
    if (this.state === 1) { c.vx = c.vy = c.yaw = c.speed = 0; c.drifting = false; return; }
    const throttle = this.state === 3 ? 0 : inp.g, brake = this.state === 3 ? 0.4 : inp.b, hand = !!inp.h;
    const fx = Math.cos(c.r), fy = Math.sin(c.r), rx = -fy, ry = fx;      // forward, car's right
    let vl = c.vx * fx + c.vy * fy, vlat = c.vx * rx + c.vy * ry;
    c.speed = Math.hypot(c.vx, c.vy);
    const target = inp.s * P.maxSteer;
    if (inp.k) c.steer = moveToward(c.steer, target, P.steerSpeed * dt);
    else c.steer = moveToward(c.steer, 0, P.selfCentre * Math.min(2.5, Math.max(0.4, Math.abs(vl) / 10)) * dt);
    const gm = c.grass ? P.grassGrip : 1;
    let acc = 0;
    if (vl > -0.5) acc += throttle * P.engine * (c.grass ? P.grassEngine : 1) * (1 - Math.min(1, Math.max(0, vl / P.maxSpeed)));
    if (brake > 0) { if (vl > 0.5) acc -= brake * P.brake; else if (vl > -P.reverseMax) acc -= brake * P.engine * 0.5; }
    if (hand) acc -= Math.sign(vl) * P.brake * 0.3;
    acc -= Math.sign(vl) * P.rolling + vl * Math.abs(vl) * P.drag;
    if (c.grass) acc -= vl * P.grassDrag;
    let nl = vl + acc * dt;
    if (Math.sign(nl) !== Math.sign(vl) && throttle === 0 && brake === 0) nl = 0;
    vl = nl;
    const slip = Math.atan2(vlat, Math.max(Math.abs(vl), 0.5)); c.slip = slip * 180 / Math.PI;
    let ty = vl * Math.tan(c.steer) / P.wheelbase;
    const cap = P.maxGripAccel * gm / Math.max(Math.abs(vl), 1);
    const powerOver = throttle > 0.85 && Math.abs(inp.s) > 0.5 && vl > 8 && Math.abs(ty) > cap;
    if (!c.drifting && (Math.abs(c.slip) > P.driftSlip || (hand && c.speed > 4) || powerOver)) c.drifting = true;
    else if (c.drifting && Math.abs(c.slip) < P.regrip && !hand) c.drifting = false;
    let g = P.grip;
    if (hand) g = P.handGrip; else if (c.drifting) g = P.grip * 0.5 + (P.driftGrip - P.grip * 0.5) * throttle;
    g *= gm;
    const sb = Math.hypot(vl, vlat), lb = vlat;
    vlat *= Math.exp(-g * dt);
    vl += Math.abs(lb - vlat) * P.latToFwd * Math.sign(vl);
    const sa = Math.hypot(vl, vlat);
    if (sa > sb && sa > 0) { vl *= sb / sa; vlat *= sb / sa; }
    if (c.drifting) {
      ty = Math.max(-P.maxDriftYaw, Math.min(P.maxDriftYaw, ty * P.oversteer * (hand ? 1.3 : 1)));
      c.yaw += (ty - c.yaw) * (1 - Math.exp(-3.5 * dt));
    } else {
      ty = Math.max(-cap, Math.min(cap, ty));
      c.yaw += (ty - c.yaw) * (1 - Math.exp(-12 * dt));
    }
    c.vx = fx * vl + rx * vlat; c.vy = fy * vl + ry * vlat;
    c.r -= c.yaw * dt;
    c.x += c.vx * dt; c.y += c.vy * dt;
    const b = this.track.bounds;                               // outer barrier
    if (c.x < b[0] + 1.5 || c.x > b[0] + b[2] - 1.5) { c.x = Math.max(b[0] + 1.5, Math.min(b[0] + b[2] - 1.5, c.x)); c.vx *= -0.4; }
    if (c.y < b[1] + 1.5 || c.y > b[1] + b[3] - 1.5) { c.y = Math.max(b[1] + 1.5, Math.min(b[1] + b[3] - 1.5, c.y)); c.vy *= -0.4; }
  }
  sliding() { return (this.car.drifting || false) && this.car.speed > 4; }
  // what the dashboard needs, in the same shape the TV sends
  worldEntry(colour) {
    const c = this.car;
    return ['me', c.x, c.y, c.r, c.vx, c.vy, -c.yaw, c.steer / PracticeRace.TUNE.maxSteer, colour, this.sliding() ? 1 : 0];
  }
  feedback() {
    const c = this.car;
    return { t: 'fb', a: c.steer / PracticeRace.TUNE.maxSteer, d: c.drifting ? 1 : 0, v: Math.round(c.speed * 3.6),
      sl: Math.round(c.slip), st: this.state, cd: this.state === 1 ? Math.ceil(3 - this.stateTime) : 0,
      lap: Math.min(this.laps, Math.max(1, this.lapsDone + 1)), laps: this.laps, pos: 1, n: 1, fin: this.finishTime ? 1 : 0 };
  }
  saveRecords() {
    let all = {};
    try { all = JSON.parse(localStorage.getItem('dm_records') || '{}'); } catch (e) {}
    const rec = all[this.track.name] || {}, key = 'race_' + this.laps;
    this.newRecord = { lap: false, race: false };
    if (this.best && (!rec.lap || this.best < rec.lap)) { rec.lap = this.best; this.newRecord.lap = true; }
    if (!rec[key] || this.finishTime < rec[key]) { rec[key] = this.finishTime; this.newRecord.race = true; }
    all[this.track.name] = rec;
    try { localStorage.setItem('dm_records', JSON.stringify(all)); } catch (e) {}
    this.records = rec;
  }
}
// same numbers as scripts/car.gd
PracticeRace.TUNE = {
  maxSteer: 38 * Math.PI / 180, steerSpeed: 5, selfCentre: 2.5, engine: 13, maxSpeed: 50, brake: 24, reverseMax: 9,
  rolling: 0.8, drag: 0.0035, wheelbase: 2.4, grip: 10, driftGrip: 1.4, handGrip: 0.5, driftSlip: 11, regrip: 5,
  oversteer: 1.35, latToFwd: 0.35, maxGripAccel: 11, maxDriftYaw: 2.4, grassGrip: 0.45, grassEngine: 0.6, grassDrag: 0.5,
};
function moveToward(v, to, d) { return Math.abs(to - v) <= d ? to : v + Math.sign(to - v) * d; }
const fmtTime = t => !t ? '–' : `${Math.floor(t / 60)}:${(t % 60).toFixed(2).padStart(5, '0')}`;
