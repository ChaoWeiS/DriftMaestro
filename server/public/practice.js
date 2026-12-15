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
    const ctrl = data.points, n = ctrl.length, pts = [], alt = [];
    const open = !!data.open, zs = Array.isArray(data.z) && data.z.length === n ? data.z : null;
    const C = i => open ? ctrl[Math.max(0, Math.min(n - 1, i))] : ctrl[((i % n) + n) % n];
    for (let i = 0; i < (open ? n - 1 : n); i++) {
      const p0 = C(i - 1), p1 = ctrl[i], p2 = C(i + 1), p3 = C(i + 2);
      const steps = Math.max(2, Math.ceil(Math.hypot(p2[0] - p1[0], p2[1] - p1[1]) / STEP));
      for (let k = 0; k < steps; k++) {
        pts.push(catmull(p0, p1, p2, p3, k / steps));
        alt.push(zs ? zs[i] + (zs[(i + 1) % n] - zs[i]) * k / steps : 0);
      }
    }
    if (open) { pts.push(ctrl[n - 1]); alt.push(zs ? zs[n - 1] : 0); }
    const m = pts.length, normals = [], curv = [], cum = [], grade = [];
    // sample k steps from i: wraps on a loop, stops at the ends of an open road
    const at = (i, k) => open ? Math.max(0, Math.min(m - 1, i + k)) : (((i + k) % m) + m) % m;
    let length = 0;
    for (let i = 0; i < m; i++) {
      const a = pts[at(i, -1)], b = pts[i], c = pts[at(i, 1)];
      let tx = c[0] - a[0], ty = c[1] - a[1]; const l = Math.hypot(tx, ty) || 1; tx /= l; ty /= l;
      normals.push([ty, -tx]);
      cum.push(length);
      if (!(open && i === m - 1)) length += Math.hypot(c[0] - b[0], c[1] - b[1]);
      grade.push((alt[at(i, 1)] - alt[at(i, -1)]) / Math.max(0.01, Math.hypot(c[0] - a[0], c[1] - a[1])));
      const a2 = pts[at(i, -3)], c2 = pts[at(i, 3)];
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
    const t = { name: data.name || 'Track', width, walls, pts, normals, curv, cum, length, open, alt, grade,
      terrain: data.terrain || null, bounds: [x0 - g, y0 - g, x1 - x0 + 2 * g, y1 - y0 + 2 * g] };
    // point-to-point roads: start line a little way in (room for the grid), finish before the end (as track.gd)
    t.startDist = open ? 90 : 0;
    t.finishDist = open ? length - 3 : length;   // finish right at the tip of the road
    t.progress = i => (cum[i] - t.startDist) / Math.max(1, t.finishDist - t.startDist);
    t.poseAt = d => {
      d = open ? Math.max(0, Math.min(length - 0.01, d)) : ((d % length) + length) % length;
      let lo = 0, hi = m - 1;                          // binary search: the last sample at or before d
      while (lo < hi) { const mid = (lo + hi + 1) >> 1; if (cum[mid] <= d) lo = mid; else hi = mid - 1; }
      const i = Math.min(lo, open ? m - 2 : m - 1), j = (i + 1) % m, a = pts[i], b = pts[j];
      const seg = Math.hypot(b[0] - a[0], b[1] - a[1]) || 1, f = Math.min(1, Math.max(0, (d - cum[i]) / seg));
      return { x: a[0] + (b[0] - a[0]) * f, y: a[1] + (b[1] - a[1]) * f, r: Math.atan2(b[1] - a[1], b[0] - a[0]) };
    };
    t.gridSlot = k => {
      const row = Math.floor(k / 2), side = k % 2 === 0 ? -1 : 1, p = t.poseAt(t.startDist - 8 - row * 7.5);
      const lx = Math.sin(p.r), ly = -Math.cos(p.r), off = Math.min(3.4, width * 0.25) * side;
      return { x: p.x + lx * off, y: p.y + ly * off, r: p.r };
    };
    t.segDist = (x, y, i) => {
      if (open) i = Math.min(i, m - 2);
      const a = pts[i], b = pts[(i + 1) % m], dx = b[0] - a[0], dy = b[1] - a[1], L = dx * dx + dy * dy;
      const f = L ? Math.max(0, Math.min(1, ((x - a[0]) * dx + (y - a[1]) * dy) / L)) : 0;
      const cx = a[0] + dx * f, cy = a[1] + dy * f;
      return { d: Math.hypot(x - cx, y - cy), cx, cy };
    };
    t.nearest = (x, y, hint = -1, win = 30) => {
      let best = 0, bd = Infinity;
      const from = hint < 0 ? 0 : hint - win, count = hint < 0 ? m : win * 2 + 1;
      for (let k = 0; k < count; k++) {
        if (open && (from + k < 0 || from + k > m - 2)) continue;
        const i = (((from + k) % m) + m) % m, d = t.segDist(x, y, i).d;
        if (d < bd) { bd = d; best = i; }
      }
      return best;
    };
    // brake boards, as in track.gd
    const marks = [], sharp = curv.map(c => Math.abs(c) > CORNER);
    for (let e = 0; e < m; e++) {
      if (!sharp[e] || (open && e < 8)) continue;
      let entry = true;
      for (let k = 1; k < 8; k++) if (sharp[(e - k + m) % m]) { entry = false; break; }
      if (!entry) continue;
      let back = 0, k = e;
      while (back < 260) {
        if (open && k === 0) break;
        k = (k - 1 + m) % m; if (sharp[k]) break;
        back += Math.hypot(pts[(k + 1) % m][0] - pts[k][0], pts[(k + 1) % m][1] - pts[k][1]);
      }
      const side = curv[e] > 0 ? -1 : 1;
      for (const d of MARKS) {
        if (back < d + 10) continue;
        const p = t.poseAt(cum[e] - d), lx = Math.sin(p.r), ly = -Math.cos(p.r), o = side * (width / 2 + 2.8);
        marks.push([p.x + lx * o, p.y + ly * o, p.r, d]);
      }
    }
    t.marks = marks;
    t.wallDist = walls > 0 ? width / 2 + walls : 0;
    // guardrail distance per sample and side (as track.gd _compute_walls): shared halfway where
    // another stretch of road comes close, left out where it would fold over a tight corner
    t.wallL = new Float32Array(m); t.wallR = new Float32Array(m);
    if (t.wallDist > 0) {
      const wd = t.wallDist, hw = width / 2, cell = Math.max(wd, 10), grid = new Map(), far = 2.5 * wd + 10;
      const key = (x, y) => Math.floor(x / cell) + ',' + Math.floor(y / cell);
      pts.forEach(([x, y], j) => { const k = key(x, y); if (!grid.has(k)) grid.set(k, []); grid.get(k).push(j); });
      for (const side of [1, -1]) {
        const lim = new Float32Array(m);
        for (let i = 0; i < m; i++) {
          const px = pts[i][0] + normals[i][0] * side * wd, py = pts[i][1] + normals[i][1] * side * wd;
          const cx = Math.floor(px / cell), cy = Math.floor(py / cell);
          let nearOther = Infinity, nearAny = Infinity;
          for (let dx = -1; dx <= 1; dx++) for (let dy = -1; dy <= 1; dy++) {
            for (const j of grid.get((cx + dx) + ',' + (cy + dy)) || []) {
              const d = Math.hypot(px - pts[j][0], py - pts[j][1]);
              nearAny = Math.min(nearAny, d);
              let apart = Math.abs(cum[i] - cum[j]); if (!open) apart = Math.min(apart, length - apart);
              if (apart > far) nearOther = Math.min(nearOther, d);
            }
          }
          let l = wd;
          if (nearOther < wd) l = (wd + nearOther) / 2;
          if (l < hw + 0.5) l = 0;
          else if (nearAny < l - 0.3 && nearOther >= wd) {
            // inside a tight corner the rail would fold over itself: bring it in closer (as track.gd)
            let fit = 0;
            for (let tl = l - 0.5; tl >= hw + 0.6; tl -= 0.5) {
              const qx = pts[i][0] + normals[i][0] * side * tl, qy = pts[i][1] + normals[i][1] * side * tl;
              const qcx = Math.floor(qx / cell), qcy = Math.floor(qy / cell);
              let best = Infinity;
              for (let dx = -1; dx <= 1; dx++) for (let dy = -1; dy <= 1; dy++)
                for (const j of grid.get((qcx + dx) + ',' + (qcy + dy)) || []) best = Math.min(best, Math.hypot(qx - pts[j][0], qy - pts[j][1]));
              if (best >= tl - 0.3) { fit = tl; break; }
            }
            l = fit;
          }
          lim[i] = l;
        }
        const out = new Float32Array(m);
        for (let i = 0; i < m; i++) { let v = Infinity; for (let k = -2; k <= 2; k++) v = Math.min(v, lim[at(i, k)]); out[i] = v; }
        const bad = new Uint8Array(m);
        for (let i = 0; i < m; i++) {
          if (open && i === m - 1) continue;
          const j = at(i, 1), p0 = at(i, -1);
          const ax = pts[i][0] + normals[i][0] * side * out[i], ay = pts[i][1] + normals[i][1] * side * out[i];
          const bx = pts[j][0] + normals[j][0] * side * out[j], by = pts[j][1] + normals[j][1] * side * out[j];
          const tx = pts[j][0] - pts[p0][0], ty = pts[j][1] - pts[p0][1], sx = bx - ax, sy = by - ay;
          if (sx * tx + sy * ty <= 0.25 * Math.hypot(sx, sy) * Math.hypot(tx, ty)) { bad[i] = 1; bad[j] = 1; }
        }
        for (let i = 0; i < m; i++) if (bad[i]) out[i] = 0;
        if (side > 0) t.wallL = out; else t.wallR = out;
      }
    }
    return t;
  }
  return { build };
})();


// ------------------------------------------------------------------ car types, gearbox and tuning
// The same model as scripts/car.gd apply_tune(), from cars/cars.json (served at /cars/cars.json).
const CarModel = {
  span(pair, x, fallback) { return Array.isArray(pair) && pair.length > 1 ? pair[0] + (pair[1] - pair[0]) * x : fallback; },
  type(data, id) { const ts = (data && data.types) || []; return ts.find(t => t.id === id) || ts[0] || {}; },
  // everything the physics needs, from a car type and the player's sliders (0..1)
  resolve(data, typeId, tuneIn) {
    const c = (data && data.common) || {}, ty = CarModel.type(data, typeId);
    const tune = Object.assign({ gearing: 0.5, brakes: 0.5, downforce: 0.4, drive: 'rwd' }, ty.tune || {});
    for (const k of ['gearing', 'brakes', 'downforce'])
      if (tuneIn && typeof tuneIn[k] === 'number') tune[k] = Math.max(0, Math.min(1, tuneIn[k]));
    const drivetrains = c.drivetrains || {};
    if (tuneIn && drivetrains[tuneIn.drive]) tune.drive = tuneIn.drive;
    const dt = drivetrains[tune.drive] || {};
    const gripMul = CarModel.span(c.downforce_grip, tune.downforce, 1) * (ty.grip || 1);
    return {
      typeId: ty.id || 'street', name: ty.name || 'Street', tune,
      ratios: c.ratios || [3.4, 2.2, 1.6, 1.25, 1.0], wheelR: c.wheel_radius || 0.33, engineBrake: c.engine_brake == null ? 2.2 : c.engine_brake,
      finalDrive: CarModel.span(c.final_drive, tune.gearing, 5.6),
      power: (c.power || 0.75) * (ty.power || 1), traction: c.traction || 13.5, shiftTime: c.shift_time || 0.12,
      torque: c.torque || [[0, 1], [10000, 1]],
      brake: CarModel.span(c.brake_decel, tune.brakes, 24), brakeCurve: CarModel.span(c.brake_curve, tune.brakes, 1),
      gripMul, grip: 10 * gripMul, maxGripAccel: 11 * gripMul,
      drag: (c.air_drag || 0.0014) * CarModel.span(c.downforce_drag, tune.downforce, 1),
      driftGrip: ty.drift_grip || 1.4, driftSlip: ty.drift_slip || 11, oversteer: ty.oversteer || 1.35,
      maxDriftYaw: ty.max_drift_yaw || 2.4,
      drive: tune.drive, driveTraction: dt.traction || 1, poThrottle: dt.power_over_throttle == null ? 0.85 : dt.power_over_throttle,
      poSteer: dt.power_over_steer == null ? 0.5 : dt.power_over_steer, driftThrottleGrip: dt.drift_throttle_grip || 1,
      push: dt.push || 0, driveOversteer: dt.oversteer || 1,
      redline: ty.redline || 7500, idle: ty.idle || 900, cylinders: ty.cylinders || 4, soundTop: ty.sound_top || 3300, turbo: ty.turbo == null ? 0.7 : ty.turbo,
    };
  },
  torqueAt(spec, rpm) {
    const t = spec.torque;
    for (let i = 1; i < t.length; i++)
      if (rpm <= t[i][0]) return t[i - 1][1] + (t[i][1] - t[i - 1][1]) * (rpm - t[i - 1][0]) / Math.max(1, t[i][0] - t[i - 1][0]);
    return t[t.length - 1][1];
  },
  wheelRpm(spec, v, gear) { return Math.abs(v) * 60 / (2 * Math.PI * spec.wheelR) * spec.ratios[gear - 1] * spec.finalDrive; },
  // full-throttle push in a gear at a speed (m/s²), tyre-limited; 0 past the redline
  driveAccel(spec, v, gear, gm = 1) {
    const wr = CarModel.wheelRpm(spec, v, gear);
    if (wr >= spec.redline) return 0;
    return Math.min(spec.traction * (spec.driveTraction || 1) * gm * spec.gripMul, spec.power * CarModel.torqueAt(spec, Math.max(wr, spec.idle)) * spec.ratios[gear - 1] * spec.finalDrive);
  },
  resist(spec, v) { return (v > 0 ? 0.8 : 0) + spec.drag * v * v; },
  // lifting off slows the car through the gearbox: harder at high revs and in low gears (same as car.gd)
  engineBraking(spec, v, gear) {
    if (v < 2) return 0;
    const rev = Math.min(1.1, CarModel.wheelRpm(spec, v, gear) / spec.redline);
    return (spec.engineBrake || 0) * rev * spec.ratios[gear - 1] * spec.finalDrive / 4;
  },
  // a flat-out straight-line run: 0-100 km/h time and top speed (km/h)
  performance(spec) {
    let v = 0, t = 0, gear = 1, shift = 0, t100 = 0;
    const dt = 1 / 60;
    while (t < 60) {
      if (shift > 0) shift -= dt;
      const wr = CarModel.wheelRpm(spec, v, gear);
      if (shift <= 0 && gear < spec.ratios.length && wr > spec.redline - 250) { gear++; shift = spec.shiftTime; }
      const a = (shift > 0 ? 0 : CarModel.driveAccel(spec, v, gear)) - CarModel.resist(spec, v);
      v = Math.max(0, v + a * dt); t += dt;
      if (!t100 && v >= 100 / 3.6) t100 = t;
    }
    return { t100, top: v * 3.6 };
  },
};

class PracticeRace {
  constructor(trackData, laps, spec) {
    this.track = PracticeTrack.build(trackData);
    this.laps = this.track.open ? 1 : (trackData.laps > 0 ? trackData.laps : laps);   // point to point / very long: fixed
    this.spec = spec || CarModel.resolve(null, 'street', {});
    this.car = this.newCar();
    this.reset();
  }
  newCar() {
    return { x: 0, y: 0, r: 0, vx: 0, vy: 0, steer: 0, yaw: 0, drifting: false, slip: 0, speed: 0, grass: false,
      gear: 1, rpm: (this.spec && this.spec.idle) || 900, shift: 0 };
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
    const msg = { t: 'map', name: t.name, width: t.width, pts: flat, bounds: t.bounds, marks: t.marks, walls: t.wallDist };
    if (t.open) {
      const a = t.poseAt(t.startDist), b = t.poseAt(t.finishDist);
      Object.assign(msg, { open: true, start: [a.x, a.y, a.r], finish: [b.x, b.y, b.r] });
    }
    if (t.terrain) msg.terrain = t.terrain;
    if (t.wallDist > 0) {
      msg.wl = []; msg.wr = [];
      for (let i = 0; i < t.pts.length; i += 2) { msg.wl.push(Math.round(t.wallL[i] * 10) / 10); msg.wr.push(Math.round(t.wallR[i] * 10) / 10); }
    }
    return msg;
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
    const left = (c.x - sd.cx) * t.normals[idx][0] + (c.y - sd.cy) * t.normals[idx][1] >= 0;
    const lim = t.wallDist > 0 ? (left ? t.wallL : t.wallR)[idx] : 0;   // this spot's guardrail, that side
    if (lim > 0 && sd.d > lim - 1) {                         // bounce off the wall
      const ox = (c.x - sd.cx) / (sd.d || 1), oy = (c.y - sd.cy) / (sd.d || 1);
      c.x = sd.cx + ox * (lim - 1); c.y = sd.cy + oy * (lim - 1);
      this.glance(ox, oy);
    }
    const prev = this.idx; this.idx = idx;
    // hills: gravity along the road, projected onto the way the car points (as game.gd)
    const gr = t.grade[idx] || 0, n = t.normals[idx];
    c.slope = gr ? -9.81 * gr * (Math.cos(c.r) * -n[1] + Math.sin(c.r) * n[0]) : 0;
    if (this.state !== 2 || this.finishTime) return;
    if (t.open) {                                         // point to point: start line, checkpoints, finish
      const f = t.progress(idx);
      if (this.lapsDone < 0) { if (f >= 0) { this.lapsDone = 0; this.cp = 1; this.lapStart = this.raceTime; } }
      else if (this.cp === 1 && f > 0.33 && f < 0.6) this.cp = 2;
      else if (this.cp === 2 && f > 0.66) this.cp = 3;
      else if (this.cp === 3 && f >= 1) {
        this.lapsDone = 1; this.best = this.raceTime - this.lapStart;
        this.finishTime = this.raceTime; this.state = 3; this.stateTime = 0; this.saveRecords();
      }
      return;
    }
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
    const c = this.car, P = PracticeRace.TUNE, S = this.spec;
    if (this.state === 1) {   // on the grid: you can rev it
      c.vx = c.vy = c.yaw = c.speed = 0; c.drifting = false; c.gear = 1;
      this.settleRpm(dt, S.idle + inp.g * (S.redline * 0.92 - S.idle), inp.g);
      return;
    }
    const throttle = this.state === 3 ? 0 : inp.g, brake = this.state === 3 ? 0.4 : inp.b, hand = !!inp.h;
    const fx = Math.cos(c.r), fy = Math.sin(c.r), rx = -fy, ry = fx;      // forward, car's right
    let vl = c.vx * fx + c.vy * fy, vlat = c.vx * rx + c.vy * ry;
    c.speed = Math.hypot(c.vx, c.vy);
    const target = inp.s * P.maxSteer;
    if (inp.k) c.steer = moveToward(c.steer, target, P.steerSpeed * dt);
    else c.steer = moveToward(c.steer, 0, P.selfCentre * Math.min(2.5, Math.max(0.4, Math.abs(vl) / 10)) * dt);
    const gm = c.grass ? P.grassGrip : 1;
    // automatic gearbox (same rules as car.gd _update_gearbox)
    if (c.shift > 0) c.shift -= dt;
    const wr = CarModel.wheelRpm(S, vl, c.gear);
    if (c.shift <= 0) {
      // gentle on the gas: shift up early; floored: hold each gear to the redline
      const upAt = S.redline * 0.32 + (S.redline - 250 - S.redline * 0.32) * Math.min(1, throttle * 1.25);
      if (c.gear < S.ratios.length && wr > upAt) { c.gear++; c.shift = S.shiftTime; }
      else if (c.gear > 1 && (wr < S.redline * 0.17 ||
          (throttle > 0.9 && wr < S.redline * 0.6 && wr * S.ratios[c.gear - 2] / S.ratios[c.gear - 1] < S.redline - 700))) {
        c.gear--; c.shift = S.shiftTime * 0.6;          // coasting down, or kickdown when you floor it
      }
    }
    // engine speed: wheels in gear plus a flare when you press the gas (same as car.gd _engine_target)
    const wr2 = CarModel.wheelRpm(S, vl, c.gear);
    let rpmTarget = wr2 + throttle * (c.drifting ? 2600 : 1800) * Math.max(0.25, Math.min(1, 1 - wr2 / S.redline));
    if (c.gear === 1 && Math.abs(vl) < 6) rpmTarget = Math.max(rpmTarget, S.idle + throttle * 3800 * (1 - Math.abs(vl) / 6));
    this.settleRpm(dt, rpmTarget, throttle);
    let acc = 0;
    if (vl > -0.5 && c.shift <= 0) acc += throttle * CarModel.driveAccel(S, vl, c.gear, gm) * (c.grass ? P.grassEngine : 1);
    if (brake > 0) { if (vl > 0.5) acc -= Math.pow(brake, S.brakeCurve) * S.brake; else if (vl > -P.reverseMax) acc -= brake * P.reverseAccel; }
    if (hand) acc -= Math.sign(vl) * S.brake * 0.3;
    acc -= Math.sign(vl) * P.rolling + vl * Math.abs(vl) * S.drag;
    if (c.shift <= 0) acc -= (1 - throttle) * CarModel.engineBraking(S, vl, c.gear);
    acc += c.slope || 0;                                  // downhill helps, uphill drags
    if (c.grass) acc -= vl * P.grassDrag;
    let nl = vl + acc * dt;
    if (Math.sign(nl) !== Math.sign(vl) && throttle === 0 && brake === 0) nl = 0;
    vl = nl;
    const slip = Math.atan2(vlat, Math.max(Math.abs(vl), 0.5)); c.slip = slip * 180 / Math.PI;
    let ty = vl * Math.tan(c.steer) / P.wheelbase;
    let cap = S.maxGripAccel * gm / Math.max(Math.abs(vl), 1);
    // RWD (or AWD) breaks the rear loose on power at big lock; FWD can't, and pushes wide instead
    const powerOver = throttle > S.poThrottle && Math.abs(inp.s) > S.poSteer && vl > 8 && Math.abs(ty) > cap;
    cap *= 1 - S.push * throttle;
    if (!c.drifting && (Math.abs(c.slip) > S.driftSlip || (hand && c.speed > 4) || powerOver)) c.drifting = true;
    else if (c.drifting && Math.abs(c.slip) < P.regrip && !hand) c.drifting = false;
    let g = S.grip;
    if (hand) g = P.handGrip; else if (c.drifting) g = S.grip * 0.5 + (S.driftGrip * S.driftThrottleGrip - S.grip * 0.5) * throttle;
    g *= gm;
    const sb = Math.hypot(vl, vlat), lb = vlat;
    vlat *= Math.exp(-g * dt);
    vl += Math.abs(lb - vlat) * P.latToFwd * Math.sign(vl);
    const sa = Math.hypot(vl, vlat);
    if (sa > sb && sa > 0) { vl *= sb / sa; vlat *= sb / sa; }
    if (c.drifting) {
      ty = Math.max(-S.maxDriftYaw, Math.min(S.maxDriftYaw, ty * S.oversteer * S.driveOversteer * (hand ? 1.3 : 1)));
      c.yaw += (ty - c.yaw) * (1 - Math.exp(-3.5 * dt));
    } else {
      ty = Math.max(-cap, Math.min(cap, ty));
      c.yaw += (ty - c.yaw) * (1 - Math.exp(-12 * dt));
    }
    c.vx = fx * vl + rx * vlat; c.vy = fy * vl + ry * vlat;
    c.r -= c.yaw * dt;
    c.x += c.vx * dt; c.y += c.vy * dt;
    const b = this.track.bounds;                               // outer barrier
    if (c.x < b[0] + 1.5 || c.x > b[0] + b[2] - 1.5) { this.glance(c.x < b[0] + 1.5 ? -1 : 1, 0); c.x = Math.max(b[0] + 1.5, Math.min(b[0] + b[2] - 1.5, c.x)); }
    if (c.y < b[1] + 1.5 || c.y > b[1] + b[3] - 1.5) { this.glance(0, c.y < b[1] + 1.5 ? -1 : 1); c.y = Math.max(b[1] + 1.5, Math.min(b[1] + b[3] - 1.5, c.y)); }
  }
  // a wall (ox, oy = unit vector out through it): glance off and slide along (same as game.gd _glance)
  glance(ox, oy) {
    const c = this.car, vo = c.vx * ox + c.vy * oy;
    if (vo <= 0) return;
    c.impact = Math.max(c.impact || 0, vo);
    const ax = -oy, ay = ox;
    let va = c.vx * ax + c.vy * ay;
    va = Math.sign(va) * Math.max(0, Math.abs(va) - 0.35 * vo);
    c.vx = ax * va - ox * vo * 0.2; c.vy = ay * va - oy * vo * 0.2;
    const fx = Math.cos(c.r), fy = Math.sin(c.r);
    if (fx * ox + fy * oy > 0) {                       // nose into the wall: turn it to run along it
      const s = fx * ax + fy * ay >= 0 ? 1 : -1, lx = ax * s, ly = ay * s;
      const diff = Math.atan2(fx * ly - fy * lx, fx * lx + fy * ly);
      c.r += diff * Math.min(0.6, Math.max(0, 0.25 + vo * 0.04));
    }
    c.yaw *= 0.8;
  }
  takeImpact() { const v = this.car.impact || 0; this.car.impact = 0; return Math.round(v * 10) / 10; }
  settleRpm(dt, target, throttle) {
    const c = this.car, S = this.spec;
    target = Math.max(S.idle, Math.min(S.redline, target));
    c.rpm += (target - c.rpm) * (1 - Math.exp(-(target > c.rpm ? 16 : 8) * dt));   // quick to rise, slower to fall
    if (throttle > 0.5 && c.rpm > S.redline - 80) c.rpm -= Math.random() * 300;   // limiter
  }
  sliding() { return (this.car.drifting || false) && this.car.speed > 4; }
  // what the dashboard needs, in the same shape the TV sends
  worldEntry(colour, body) {
    const c = this.car;
    return ['me', c.x, c.y, c.r, c.vx, c.vy, -c.yaw, c.steer / PracticeRace.TUNE.maxSteer, colour, this.sliding() ? 1 : 0, body || 'ae86'];
  }
  feedback() {
    const c = this.car;
    return { t: 'fb', a: c.steer / PracticeRace.TUNE.maxSteer, d: c.drifting ? 1 : 0, v: Math.round(c.speed * 3.6),
      sl: Math.round(c.slip), st: this.state, cd: this.state === 1 ? Math.ceil(3 - this.stateTime) : 0,
      lap: Math.min(this.laps, Math.max(1, this.lapsDone + 1)), laps: this.laps, pos: 1, n: 1, fin: this.finishTime ? 1 : 0,
      hit: this.takeImpact(), og: c.grass ? 1 : 0,
      rpm: Math.round(c.rpm), gr: (c.vx * Math.cos(c.r) + c.vy * Math.sin(c.r)) < -0.5 ? -1 : c.gear };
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
  // (engine, gearbox, brakes and grip come from the car spec: CarModel.resolve)
  maxSteer: 38 * Math.PI / 180, steerSpeed: 5, selfCentre: 2.5, reverseMax: 9, reverseAccel: 6.5,
  rolling: 0.8, wheelbase: 2.4, handGrip: 0.5, regrip: 5,
  latToFwd: 0.35, grassGrip: 0.45, grassEngine: 0.6, grassDrag: 0.5,
};
function moveToward(v, to, d) { return Math.abs(to - v) <= d ? to : v + Math.sign(to - v) * d; }
const fmtTime = t => !t ? '–' : `${Math.floor(t / 60)}:${(t % 60).toFixed(2).padStart(5, '0')}`;
