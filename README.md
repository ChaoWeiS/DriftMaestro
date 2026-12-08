# DriftMaestro

A top-down multiplayer car drifting game for parties. The **TV is the broadcast screen**: one arena with everyone's car on it. Each player's **phone is their car's dashboard**, with a steering wheel and pedals. Joining should be as easy as scanning a QR code, with nothing to install.

Built with **Godot 4.5** in 2D, using the Compatibility renderer so it can run in a web browser.

## The idea

**Phone controller (portrait)**

- The screen looks like the driver's view. A steering wheel sits half out of frame at the bottom, like seeing it in your peripheral vision.
- **Left thumb steers.** Slide your finger left and right to turn the wheel. How far you slide sets the wheel's angle, and the car's front wheels follow it like a real car. Lift your finger and the wheel self-centres.
- **Right thumb works the pedals.** The accelerator and brake are vertical sliders side by side, and pedal depth is how far down your thumb sits. The handbrake is slightly above them.

**TV (host)**

- Top-down view of the arena. The camera keeps every car in frame, zooming out as they spread apart.

**Planned**

- Personal cars: paint and decals saved on the phone, so they join any race you enter.
- Many players at once, in the same room first and remote later.

## Menu

The TV opens on a start menu:

- **Single player:** pick a track, the laps and walls, then race against the clock on this screen. Drive with the keyboard (WASD or the arrow keys, Space for the handbrake) or a gamepad (left stick, right trigger for gas, left trigger for brake, A/B for the handbrake). Your best lap and race time on each track are saved as records. After a race: **Race again**, **Change track** or **Menu**. R restarts.
- **Multiplayer:** pick a track, then the lobby opens with the QR code and room code for phones. The online connection is only made here.
- **Track editor:** draw your own tracks. **Drive it!** takes the track straight into single player.

**Menu** (or Esc) in the game goes back to the start menu. Phones in a multiplayer game wait, and rejoin automatically when the lobby opens again.

## Racing

Pick a track with ◀ ▶ at the bottom of the TV, set the laps with − / +, and press **Start race**. Cars line up on the grid for a 3-2-1 countdown.

- **Win:** first to finish the laps. Everyone else then has 30 seconds to finish.
- **Grass:** you can cut across, but it's slow and slippery.
- **Walls:** Hairpin Circuit, Sweeper Ring, Switchbacks and Twin Straights have concrete walls a few metres beyond the grass, so a spin can't send you miles away. Switch them on or off with the **Walls** button. Figure 8 has none, because walls would block its crossover.
- **Checkpoints:** laps only count if you go all the way round.
- **Brake boards:** 200, 150, 100 and 50 m boards stand on the outside before each corner, as many as fit on the straight leading into it.
- **TV camera:** it looks ahead of the cars, so they sit towards the back of the screen with the road ahead revealed, and it zooms out the faster they go.
- **Between races:** everyone drives freely, and new players can join at any time.

The phone shows your position, the lap number, the countdown and where you finished. Keyboard shortcuts: **F5** start/stop the race, **[ ]** change track.

### Tracks

| Track | Style |
|---|---|
| Hairpin Circuit | Classic: hairpins and esses, about 0.8 km |
| Sweeper Ring | Classic: long flowing corners, about 0.8 km |
| Figure 8 | Arcade: crosses itself in the middle, about 0.7 km |
| Switchbacks | Arcade: touge-style hairpins up, fast road back, about 1.1 km |
| Twin Straights | GP-style: two long straights, about 2.4 km |

### Track editor

Press **Track editor** on the TV. It edits the current track, or starts a new one with *New*.

- **Click** empty space to add a point.
- **Drag** a point to move it.
- **Right-click** a point to delete it.
- **Right-drag** to pan, **wheel** to zoom, **Ctrl+Z** to undo.
- The **green point** is the start line, and the arrow shows the race direction. *Reverse* flips the direction, and *Move start* shifts the start line along.
- **Drive it!** saves the track and loads it straight away.

Tracks you save stay in that browser or PC. To add one to the game for everyone, press **Copy JSON** and paste it into a new file in `tracks/`. Track files are simple:

```json
{"name": "My track", "width": 18, "walls": 6, "points": [[0, 0], [80, 0], [120, 40], ...]}
```

They form a closed loop through the points, in metres, with the start line at the first point. `walls` is optional: it puts walls that many metres beyond each edge of the road (the editor has a slider for it). `python tools/track_preview.py tracks/*.json` draws previews and warns about corners that are too tight or parts of a track that overlap.

## Playing in a browser (no install)

**TV:** open **https://chaoweis.github.io/DriftMaestro/**, press F11 for full screen, then scan the QR code with phones.

**3D preview:** the `3d` branch (an experiment, kept apart so the live game can't break) is published at
**https://chaoweis.github.io/DriftMaestro/3d/**. Every push to `main` or `3d` builds both.

GitHub builds and publishes this page automatically on every push to `main` (`.github/workflows/build.yml`). It connects to the hosted server. To use a different server, add `?server=wss://...` to the address.

Each build also produces a Windows `.exe`, which you can download from the run's *Artifacts* on the Actions tab.

## Running it

You need **Godot 4.5+** and **Node.js** (LTS, from nodejs.org).

The game connects to the hosted server (`driftmaestro-relay.onrender.com`) by default, so you can skip step 1 and just press ▶. Step 1 is for running your own server on the PC, which gives the lowest lag; then set **Project Settings → driftmaestro/server_url** to `ws://127.0.0.1:8080/ws`.

1. **Start the server (optional).** On the PC that runs the game, open a terminal in the project folder:
   ```
   cd server
   npm install      # first time only
   npm start
   ```
   If Windows Firewall asks, allow Node.js on **Private networks**.
2. **Start the game.** Open the project in Godot and press ▶. The TV shows a QR code and a 4-letter room code in the top right.
3. **Join from phones.** Scan the QR code, or open the address shown on the TV and type the code. Phones must be on the same Wi-Fi as the PC.

Each phone gets its own car and colour. Players can join or leave at any time, and up to 16 can play at once.

**The ☰ menu** on the phone has **Full screen**, **Switch Wheel/Tilt**, **Calibrate tilt** and **Leave game**. The page also blocks browser pinch and double-tap zoom, which two thumbs on the screen could otherwise trigger.

**Two ways to play.** Pick one when joining, and switch any time from the ☰ menu:

- **Wheel:** hold the phone upright and turn the on-screen wheel with your thumb. Details below.
- **Tilt:** hold the phone sideways like a steering wheel and tilt it to steer, about 40° for full lock. The gas is under your right thumb, and the brake with the handbrake above it is under your left. The view stays level with the real horizon as you tilt. When you join with Tilt (or choose **Calibrate tilt** in the menu), a quick 3-tap setup asks you to hold the phone level, then turn it fully left, then fully right. That sets your centre and how far you like to turn, and handles phones whose sensors read the other way round. Tilt only works on the online (https) game, because phone browsers only share the motion sensor with secure pages.

**Wheel mode (hold it upright):**

- **Left side: steering.** Circle your thumb around the wheel to turn it, up to ¾ of a turn each way. Let go and it self-centres with the car.
- **Right side: pedals.** How hard you press depends on where your thumb sits on the pedal: near the top is gentle, the bottom is flat out. The shading fills down to your thumb, and the pedal sinks with it.
- **Handbrake:** the button above the pedals.
- **Surround view:** the top of the screen is a high camera over your car. It shows the track and every car around you, including anyone coming up behind you, and zooms out with speed. Your car always points straight up the screen while the world turns around it.
- **Feedback:** speed, a DRIFT badge, and your race position and lap.

**Keyboard test players** (no phone needed):

| Key | Player |
|---|---|
| F1 | adds or removes player 1: WASD to drive, Space for handbrake |
| F2 | adds or removes player 2: arrow keys to drive, Enter for handbrake |

R resets everyone. Tab hides the join panel.

Ways to try a drift:

- **Handbrake entry:** at speed, steer and hold the handbrake briefly, then stay on the gas while turning into the corner.
- **Power-over:** full gas at full lock, which spins into a donut.

Straighten up to regain grip.

### Hosting the server online (Render, free)

Use this to play anywhere without running the server yourself, and to let phones on mobile data or other networks join. It's the same setup as Race2Jesus.

1. **Create the server.** On [render.com](https://render.com), choose **New → Blueprint** and pick this repo. `render.yaml` creates a free web service called `driftmaestro-relay` in the Singapore region. You get an address like `https://driftmaestro-relay.onrender.com`.
2. **Point the game at it.** This is already the default (`wss://driftmaestro-relay.onrender.com/ws` in `scripts/net_host.gd`). If your service has a different name, set **Project Settings → driftmaestro/server_url**.
3. **Join as usual.** Press ▶. The QR code now points phones to the online address.

**How it behaves:**

- **Sleep after idle.** A free Render service sleeps after about 15 minutes with no players. The first connection after that takes up to a minute, and the TV shows "Waking up the online server" meanwhile.
- **Auto-deploy.** Every push to `main` updates the hosted server.
- **Lag.** Inputs travel phone → Render (Singapore) → game PC. That's still quick in Singapore, but a local server on the same Wi-Fi is the snappiest option.

**If the phone page won't load (local server):**

- Check the address the server prints. If it shows the wrong network, restart the server with your PC's Wi-Fi IP:
  ```
  npm start -- 192.168.1.23
  ```
- Allow Node.js through Windows Firewall.
- Some guest or office Wi-Fi networks block devices from talking to each other.

## Project layout

```
scenes/main.tscn              arena, cars layer, skid marks layer, camera, HUD
scripts/car.gd                DriftCar: drift physics, wheel sprites, smoke, skid marks
scripts/game.gd               modes, players, race flow (lobby/countdown/race/results), laps, grass, bumping
scripts/start_menu.gd         the TV start menu (single / multi / editor) with track cards
scripts/records.gd            single-player records per track
scripts/ground.gd             track drawing (asphalt, kerbs, start line, grid)
scripts/track.gd              Track: spline through points, nearest point, grid slots, file load/save
scripts/track_editor.gd       the TV track editor
tracks/*.json                 built-in tracks
scripts/broadcast_camera.gd   camera that frames every car
scripts/net_host.gd           connects to the server: room code + QR, phone players in, feedback out
server/server.js              relay server: serves the phone page, room codes, passes inputs (~60/s/phone)
server/public/index.html      the phone controller (wheel, pedals, handbrake, surround view)
render.yaml                   one-click online hosting of the server on Render
.github/workflows/build.yml   web build -> GitHub Pages (+ Windows .exe) on every push
export_presets.cfg            Godot export settings (Web, Windows)
shaders/car_paint.gdshader    repaints the car any colour using the paint mask
assets/sprites/car/           body, wheel, paint mask, shadow (+ car.json)
assets/ui/                    pedal art for the phone controller
art_source/                   3D source models (ignored by Godot)
tools/                        Blender + Python scripts that make the sprites
```

### Hooking up a controller

`game.gd` is the only thing a controller talks to:

```gdscript
add_player(id, name, color)          # returns the DriftCar
set_player_input(id, steer, touching, throttle, brake, handbrake)
remove_player(id)
```

- `steer` runs from −1 (full right) to +1 (full left) and is the steering-wheel position.
- `touching` is whether a finger is on the wheel. When false, the wheel self-centres.

### Making car sprites from a 3D model

The car model needs to be in metres, with its front facing −Y in Blender and wheels named `Wheel_FL`, `Wheel_FR`, `Wheel_RL` and `Wheel_RR`.

```
pip install bpy pillow numpy
python tools/render_sprites.py art_source/drift_car.glb out/
python tools/make_masks.py out/
```

Then copy `out/*` into `assets/sprites/car/` and update the constants at the top of `scripts/car.gd` from `car.json`.

The body is rendered from straight above with matte materials, so its lighting looks right at any rotation. The wheel is a clean tyre and rim that show a thin rim edge from above, mirrored on the right-hand side.

> The current car model looks like a real production car. Fine for prototyping; swap in an original design before publishing.

## Driving model (`scripts/car.gd`)

- The car keeps its velocity in world space and rotates under it. Whenever the body turns faster than the tyres can pull the velocity round, a slip angle (the drift) appears.
- **Grip:** turning is capped at `max_grip_accel`, so overdoing it at speed understeers instead of spinning.
- **Drift:** starts on the handbrake, at a slip angle past `drift_slip_deg`, or on power-over. Throttle keeps the rear loose; lifting off lets it bite back.
- Every number is exported, so you can tune it in the Inspector.

## Roadmap

- [x] 2D sprites, recolourable paint, multi-car arena
- [x] Phone controller web page (wheel slider, pedal sliders, handbrake, haptics)
- [x] Relay server: room code and QR join, relaying phone inputs to the TV ~60×/s
- [ ] Web export of the TV game
- [x] Tracks, lap racing, track editor
- [ ] Lobby with names and colours; drift scoring rounds
- [ ] Car garage: customisation saved on the phone
- [ ] Remote play

## Single player

- **On the TV:** Single player → pick a track → Controls: *Keyboard / gamepad* or *Phone*. With Phone, scan the QR; the phone picks Wheel or Tilt before joining, and the race starts once it's in. Any other phone that scans gets "single player is full".
- **Phone only (no TV):** on the phone's join page tap *No TV? Practice on this phone*, pick a track and laps, and race on the phone itself in Wheel or Tilt mode. Lap and race records are kept on the phone.

## Cars, tuning and sound

- **Garage (phone):** after joining (or picking a practice track) you choose Wheel or Tilt, then a car type (Street, Drifter, Racer) and tune it: *Drive* (FWD / RWD / AWD, each handles differently), *Gearing* (acceleration ↔ top speed), *Brakes* (smooth ↔ strong) and *Downforce* (speed ↔ grip). A dyno graph shows the pull in each gear, with 0–100 km/h and top speed. Everything is saved on the phone; the TV drives your car with your tune.
- The car model (types, gearbox, torque curve, tuning ranges) lives in `cars/cars.json`, shared by the TV (`scripts/car.gd`) and phone practice (`server/public/practice.js`).
- **Engine sound:** loops cut from a real dyno recording (`assets/audio/source/dyno_turbo.mp3`) by `tools/make_engine_from_recording.py`, pitched to the engine speed and crossfaded, smooth at low revs and raspy near the redline. The phone plays its own car; the TV plays it in keyboard/gamepad single player. Mute from the phone's ☰ menu.
- **Rev counter:** bottom-right on the phone, and on the TV in single player. Font: Exo 2 (SIL OFL).

## Car bodies (the look)

Bodies are separate from handling: any body can be a Street, Drifter or Racer. Each body is a folder
`assets/sprites/cars/<id>/` made from a 3D model by:

    tools/add_car.sh model.glb <id> "<Name>" [paint-hue-range] ["<blurb>"]

The model needs metres, the front facing Blender -Y, up +Z, and wheel objects named Wheel_FL/FR/RL/RR.
One-piece models (e.g. from an AI model generator) are converted first: `tools/prep_model.py out.glb
--front -x --length 4.405 --wheel-radius 0.305 in.glb` turns the nose to -Y, scales the car to its
real length and cuts the four wheels out. A model too big to import (millions of faces) is split
with `tools/split_glb.py` first; reduce each part with a planar decimate that keeps texture seams
(collapsing edges smears AI textures into speckle). `make_masks.py` takes `--hue 345-15` for reds,
`--hue white`, `--sat` for pale paint and `--no-windscreen` when glass and paint look alike.
The script renders the body, wheel, paint mask, shadow and a normal map. The TV lights each car from a
fixed sun with the normal map (highlights stay put as the car turns), and leans the body in corners,
dives it under braking and squats it on power; the phone uses the same lighting. With two or more
bodies the phone garage shows a body picker.
