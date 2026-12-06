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

## Running the prototype

1. Open the folder in Godot 4.5 or newer.
2. Click ▶ (or press Cmd+B on a Mac, F5 elsewhere).

Until the phone controller is built, the keyboard stands in:

| Player | Steer | Throttle | Brake / reverse | Handbrake |
|---|---|---|---|---|
| 1 | A / D | W | S | Space |
| 2 (press **F2** to join) | ← / → | ↑ | ↓ | Enter |

Press **R** to reset everyone.

Ways to try a drift:

- **Handbrake entry:** at speed, steer and tap the handbrake, then stay on the throttle while turning into the corner.
- **Power-over:** full throttle at full lock, which spins into a donut.

Ease off the steering to straighten up. There's a cone circle for donuts and a slalom along the bottom, and cars can bump each other.

## Project layout

```
scenes/main.tscn              arena, cars layer, skid marks layer, camera, HUD
scripts/car.gd                DriftCar: drift physics, wheel sprites, smoke, skid marks
scripts/game.gd               players (add / input / remove), keyboard test players, bumping, walls
scripts/ground.gd             arena drawing (asphalt, kerbs, cones)
scripts/broadcast_camera.gd   camera that frames every car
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
- [ ] Phone controller web page (wheel slider, pedal sliders, handbrake, haptics)
- [ ] Relay server: room code and QR join, relaying phone inputs to the TV ~60×/s
- [ ] Web export of the TV game
- [ ] Lobby with names and colours; drift scoring rounds
- [ ] Tracks and lap timing
- [ ] Car garage: customisation saved on the phone
- [ ] Remote play
