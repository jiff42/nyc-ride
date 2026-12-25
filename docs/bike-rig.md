# Bike and rider: rig and audio requirements

The code in `game/core` finds these nodes and bones by name, so names and pivots must match. Everything is in metres, **-Z forward, +Y up, +X the rider's right**. All animation is procedural (IK in code); no animation clips are needed.

## Bike: `bike_city.glb`
A flat-bar city or hybrid bike. Flat bars keep the hands and brake levers in view in first person. Origin: on the ground, halfway between the wheel contact points.

| Node | Pivot (node origin) and axes | Moves |
|---|---|---|
| `Frame` | bike origin | no. Frame, seatpost, saddle, rack, stays, rear mudguard, chainstay |
| `Steer` (parent of all below up to `WheelFront`) | centre of the head tube, **local +Y along the steering axis**, pointing up and back | rotates about local Y |
| `Fork`, `Handlebar` | under `Steer` | no |
| `BrakeLeverL`, `BrakeLeverR` | at the lever hinge, local Y along the hinge | up to 20 degrees |
| `BellLever` (optional) | hinge | small |
| `ComputerScreen` | under `Steer`; a flat quad, own material, UV 0..1 upright towards the rider, about 5 x 4 cm | shows live speed |
| `GripL`, `GripR` (empties) | centre of the grip tube, local X along the tube outwards | hand targets |
| `WheelFront` | at the axle, under `Steer` | spins about local X |
| `WheelRear` | at the axle, with the cassette | spins about local X |
| `Crank` | bottom bracket centre, both arms and chainring; **right arm points straight forward (-Z) at rest** | spins about local X |
| `PedalL`, `PedalR` | under `Crank`, at the pedal spindle, platform level at rest | counter-rotate about X |
| `Chain` | bike origin; own material, U along the chain's length | texture scrolls |
| `SaddleTop` (empty) | where the sit bones rest | hip target |
| `LightFront` (under `Steer`), `LightRear` (empties) | at the lenses, -Z / +Z out | light sources |

Sizes: wheel radius with tyre 0.34; wheelbase 1.03 to 1.07; bottom bracket height 0.28; crank arm 0.17; left to right pedal centres about 0.29 apart; saddle top 0.93 to 0.97 high; grips about 1.02 to 1.06 high and 0.58 apart. Real round tyres and spokes (spokes may be alpha-tested), cables, chainring teeth or a convincing normal map. No visible brand.

Budget: LOD0 25k triangles, LOD1 8k, LOD2 2k. At most 5 materials. The recolourable paint must be one separate material named `Paint` with a neutral light albedo. Wheels must be separate from the frame in LOD0 and LOD1.

## Rider: `rider_*.glb`
Adult, 1.72 to 1.80 m, one skinned skeleton, casual city clothes and helmet. T-pose or A-pose rest, feet on the origin, facing -Z.

- Bone names (Godot humanoid profile): `Hips, Spine, Chest, UpperChest, Neck, Head, LeftShoulder, LeftUpperArm, LeftLowerArm, LeftHand, LeftUpperLeg, LeftLowerLeg, LeftFoot, LeftToes`, and the same with `Right`. Fingers: `LeftThumbMetacarpal/Proximal/Distal`, `LeftIndexProximal/Intermediate/Distal`, and the same for `Middle`, `Ring`, `Little`.
- Fingers matter: the hands fill the lower part of the first-person view. If the source has no finger bones, model the hands already gripping a 32 mm tube along the palm.
- **`Head` mesh separate from `Body`** (face, hair, helmet, glasses in `Head`; neck, torso, arms, hands, legs in `Body`), same skeleton. The head is hidden in first person.
- Upper leg + lower leg 0.84 to 0.92 m; arm (shoulder to wrist) 0.52 to 0.58 m. Weights must survive 120 degrees of knee bend and 100 degrees of hip bend without collapsing.
- Budget: LOD0 25k triangles, LOD1 8k, LOD2 2.5k. Textures 2K for LOD0 at most. At most 4 materials.

## Bicycle audio
Mono WAV or OGG, 44.1 or 48 kHz, dry, peaks near -3 dBFS, loops cut to be seamless and at least 4 s unless noted. Put them in `assets/audio/bike/`.

| Id | Content |
|---|---|
| `freewheel_click` | 3 to 6 single ratchet clicks as separate files (the code repeats them at the wheel's real rate) |
| `chain_loop` | chain under light load at about 80 rpm |
| `pedal_creak` | 3 or more soft effort sounds for sprinting |
| `tyre_asphalt`, `tyre_concrete`, `tyre_cobble`, `tyre_gravel`, `tyre_grass`, `tyre_wet` | rolling loops, steady speed |
| `shift` | 3 or more single derailleur shifts |
| `brake_rub`, `brake_squeal_wet` | loops |
| `bell` | 2 or more single dings with full decay |
| `seam`, `kerb`, `manhole` | 3 or more single bumps each |
| `splash` | 3 or more single puddle passes |
| `wind_loop` | wind in the ears, at least 10 s |
| `skid`, `impact` | tyre slide loop, 2 or more light collisions |

Anything missing falls back to synthesised sound.
