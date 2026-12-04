# AR Track Racer — v2

Single-player AR racing game for Android. You trace a loop on the real floor with your phone,
a race track is generated along it, and you race it with five game modes.

**Tech:** WebXR (ARCore under the hood) + three.js, all in **one self-contained file, `index.html`**
(screens + game logic). Runs in Chrome on Android, no app install. Keeping it to one file means it
also works when opened directly and can't break from a missing second file.

## Phone requirements
- Android phone on the [ARCore supported devices list](https://developers.google.com/ar/devices)
- **Google Play Services for AR** installed/updated
- **Chrome**, page opened over **HTTPS**
- "Play without AR" works on any laptop or phone as a backup

## Controls
| Button | Action |
|---|---|
| ◀ ▶ | **Steer.** The car does NOT turn by itself; you steer it through every corner |
| GAS | Accelerate |
| BRAKE | Brake. **Hold while turning at speed = drift.** Hold when stopped = **reverse** |
| AUTO | Self-driving (for demos; noted on the results screen) |
| ❚❚ | Pause → resume / restart / change mode / settings |
| SHIFT (drag race) | Change gear; tap when the needle is in the green |

Laptop: arrow keys / WASD, Space = shift.

## Game modes
| Mode | Goal |
|---|---|
| ⏱ **Time Trial** | 3 laps. Race your best lap's **ghost car**. Gold / silver / bronze medal times are worked out for each track by simulating an ideal lap |
| 🏁 **Elimination** | You vs 3 AI rivals. Last place at the end of each lap is knocked out |
| 🚩 **Checkpoint Rush** | Reach each checkpoint before the timer runs out; the time bonus shrinks every lap. In AR, **gold flags give ×2 time if you physically walk next to them** |
| 🪨 **Survival** | Falling rocks (shadow warns you), oil, barriers. Repair kits restore health. Go as far as you can |
| 🚦 **Drag Race** | Straight strip placed on your floor. Start-light tree, reaction time, launch timing, shift in the green. No tracing needed |

## Driving skills
- **Corners have a real speed limit:** tyre grip limits how fast the car can turn. Too fast and you slide wide into the barrier
- **Drift → mini-turbo:** hold BRAKE while steering at speed; the longer the drift, the bigger the boost when you let go (meter turns orange, then purple)
- **Perfect start:** press GAS just before "GO!" (too early = wheelspin)
- **Slipstream:** tuck in behind a rival for extra top speed
- **Reverse:** hold BRAKE when stopped to back away from a wall

## On the track
Boost pads ⚡ · ramps (jumps) · coins 🪙 · oil slicks · cone slalom · repair kits (Survival) · falling rocks (Survival).
Items are placed automatically from the track shape: boosts and ramps on straights, oil before sharp corners.

## AR features
- **Trace your track** by walking the phone around the room (or tap to drop points)
- **⏱ 20 s trace challenge:** draw the longest, twistiest track you can; scored when built
- **Mark real objects:** from the mode menu, tap the track next to a real shoe / bottle / box; it becomes a solid obstacle
- **Headlights:** turn on automatically in a dark room (WebXR light estimation), or force on/off in Settings
- **World-locked:** the track and drag strip are pinned to ARCore anchors so they stay put as you walk around

## How it works (for the report)
| Step | API / technique |
|---|---|
| Surface detection | WebXR `hit-test`: ARCore planes first, feature points as a fast fallback, then an aim ray against the remembered floor height so tracing never stalls on plain floors |
| Track generation | Start/end hook trimmed → closed Catmull-Rom spline (shape kept, only hand jitter smoothed) → each road/curb edge built as an offset line, inside-corner folds collapsed to a clean apex → start line placed mid longest straight |
| Car physics | Real 2-D position + heading (bicycle-style steering). Turn rate limited by a tyre-grip budget (lateral acceleration), drift raises grip for rotation. Car is projected onto the track centre line each frame to get progress `s` and offset `d` |
| Off-track | No walls: beyond the curbs the car is on "grass" (45 % top speed, extra drag, dust, OFF TRACK tag). Further than ~3 road-widths away for 1.5 s and it is put back on the track. Lap progress only advances along the track, so cutting across doesn't count |
| AI drivers | Pure-pursuit steering toward a racing line that cuts to the inside of corners; target speed from a pre-computed speed profile (grip limit + braking distance); obstacle avoidance by shifting lane |
| Medal times | A full AI lap is simulated off-screen when the track is built |
| Ghost car | Best lap recorded at 30 Hz and replayed |
| World locking | WebXR `anchors` at the track centre / drag-strip start, re-read every frame |
| Lighting | Shadow-catcher plane (car shadows on the real floor); WebXR `light-estimation` for night mode |
| UI | WebXR `dom-overlay` for HTML menus and controls on top of the camera |
| Audio | All synthesised with the Web Audio API (engine, tyre screech, effects, music loop), no sound files |

## Demo tips
- Bright room, **textured floor** (rug, wood, tiles); plain shiny floors are slow to detect
- Trace a loop with at least one **long straight**, so you get boost pads and a jump ramp
- Use AUTO in a race while you walk around and explain the features
- v1 (simple demo version) is kept in the `ar-track-racer-v1-backup` folder next to this one

## iPhone AR (Variant Launch) + fest poster
iPhone Safari has no WebXR, so iPhones get AR through **Variant Launch**: the visitor taps
**Start AR**, Apple shows an **App Clip card**, they tap **Open**, and the game reopens with AR.
Nothing is installed permanently and nobody signs in. Android is unchanged (Chrome's own WebXR).

**Setup (once):**
1. In the Launch admin (https://launchar.app/projects) create a project.
2. Authorise your **exact** Netlify domain, e.g. `hilarious-bunny-aa09ab.netlify.app`.
3. Copy the project's SDK key and paste it into `index.html` → `window.VLAUNCH_KEY = '...'` (near the top).
4. Re-upload the folder to Netlify.

Free plan: 3,000 views/month. The SDK only loads on iPhones / iPads.
Without a key, iPhones get a clear message and **Play without AR** (3D mode).
Preview the iPhone screen on a computer with `index.html?iostest`.

**Poster:** open `poster.html` (needs internet once for the QR library), check the link in the box
at the top, then **Print / save as PDF** (A4). Use `poster.html?url=https://your-site.netlify.app/`
to pre-fill a different link.
