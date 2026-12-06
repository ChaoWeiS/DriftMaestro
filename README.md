# DriftMaestro

A top-down, multiplayer car drifting game. The **TV is the broadcast screen**, showing the track and every car. Each player's **phone is their car's dashboard**: a steering wheel and pedals.

Built with **Godot 4.5**.

## The idea

**Phone controller (portrait)**

- The screen looks like the driver's view. A steering wheel sits half out of frame at the bottom, like seeing it in your peripheral vision.
- **Left thumb steers.** Drag left and right to turn the wheel. The angle sets how sharp the turn is; it's not a left/right button. Let go and the wheel self-centres like a real car.
- **Right thumb works the pedals.** The accelerator and brake are vertical sliders side by side, and pedal depth is how far down your thumb sits. The handbrake is slightly above them.
- The windscreen area shows your own car from above.

**TV (host)**

- Broadcast-style coverage of the track, showing every car.
- Later: cuts to close-ups and replays of big drifts.

**Planned**

- Personal cars: players keep a customised car (paint, decals, rims, tuning) on their phone, and it joins any race they enter.
- Same-room play first, then remote play.

## Running the prototype

1. Open the folder in Godot 4.5 or newer. It imports the assets on first open.
2. Press **F5**.

| Key | Action |
|---|---|
| W / ↑ | Throttle |
| S / ↓ | Brake (reverse when stopped) |
| A D / ← → | Steer |
| Space | Handbrake |
| R | Reset car |

Ways to try a drift:

- **Handbrake entry:** at speed, steer and tap Space, then stay on the throttle while turning into the corner.
- **Power-over:** full throttle at full lock, which spins into a donut.

Ease off the steering to straighten up and regain grip. There's a cone circle ahead of the start for donuts, and a slalom to the left.

## Project layout

```
assets/models/drift_car.glb       car, ~51k tris, real scale (4.45 m), wheels split out
assets/models/steering_wheel.glb  37 cm wheel for the phone dashboard, pivot at centre
assets/ui/pedal_*.png             brake and accelerator art for the phone UI
scenes/main.tscn                  test ground, broadcast camera, HUD
scenes/car.tscn                   car (script + model)
scripts/car.gd                    arcade drift physics, wheel animation, skid marks
scripts/broadcast_camera.gd       TV camera
scripts/main.gd                   cones + HUD
```

### Asset notes

- **Car:** the front faces **+Z** (Godot's model front). Its wheel nodes are `Wheel_FL`, `Wheel_FR`, `Wheel_RL` and `Wheel_RR`, each pivoting at its hub. Rotate around **Y** to steer and around **X** to spin. All four wheels share one rim mesh, so rims are easy to swap later.
- **Steering wheel:** its face points **+Z**. Rotate around **Z** to turn it.
- The car model looks like a real production car, badge included. Fine for prototyping; replace it with an original design before publishing.

## Driving model (`scripts/car.gd`)

- The car keeps its velocity in world space and rotates under it. Whenever the body turns faster than the tyres can pull the velocity round, a slip angle (the drift) appears.
- **Grip:** turning is capped at `max_grip_accel`, so overdoing it at speed understeers instead of spinning.
- **Drift:** starts on the handbrake, at a slip angle past `drift_slip_deg`, or on power-over (near-full throttle with heavy lock). Throttle keeps the rear loose; lifting off lets it bite back.
- **Controller-agnostic input:** call `set_inputs(steer, touching, throttle, brake, handbrake)`. The phone controller will feed this.
- Every number is exported, so you can tune it in the Inspector.

## Roadmap

- [ ] Phone controller app (portrait dashboard UI: wheel, pedals, haptics)
- [ ] Local networking: phones talk directly to the TV host over ENet/UDP, sending ~60 inputs/s and only the latest state
- [ ] Multiple cars, join screen with QR code
- [ ] Tracks, lap timing, drift scoring rules
- [ ] Car garage: customisation saved on the phone and sent to the host on join
- [ ] Broadcast camera director (multi-car framing, drift close-ups, replays)
- [ ] Remote play (client-side prediction)
