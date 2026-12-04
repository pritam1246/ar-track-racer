# AR Track Racer — demo

Single-player AR racing game for Android. You trace a loop on the real floor with your phone,
a race track is generated along it, and you drive a car around it.

**Tech:** WebXR (ARCore under the hood) + three.js, single `index.html`, runs in Chrome on Android, no app install.

## Phone requirements
- Android phone on the [ARCore supported devices list](https://developers.google.com/ar/devices)
- **Google Play Services for AR** installed/updated from the Play Store
- **Chrome** (latest)
- The page must be opened over **HTTPS** (WebXR rule)

## Getting it on the phone

### Option A: free HTTPS hosting (recommended for the demo)
**GitHub Pages:** create a public repo, upload `index.html`, then go to Settings → Pages →
Deploy from branch `main` / root. Open `https://<user>.github.io/<repo>/` on the phone.

**Netlify Drop:** go to https://app.netlify.com/drop, drag the `ar-track-racer` folder in,
sign in to keep the site, and open the `https://….netlify.app` URL on the phone.

### Option B: from your Mac over Wi-Fi (no hosting)
1. On the Mac, in this folder: `python3 -m http.server 8000`
2. Get the Mac's IP: `ipconfig getifaddr en0` (for example 192.168.1.23)
3. On the phone (same Wi-Fi), open `chrome://flags/#unsafely-treat-insecure-origin-as-secure`,
   enter `http://192.168.1.23:8000`, set it to **Enabled**, and relaunch Chrome
4. Open `http://192.168.1.23:8000`

Note: three.js loads from a CDN, so the phone needs internet access either way.

## How to play
1. **Start AR** and allow camera access
2. Point at the floor and sweep slowly until the white ring appears
3. Hold **TRACE** and walk the phone around your loop, or tap the screen to drop points.
   End near where you started. 2–8 m loops work best on the floor; ~1–2 m on a table.
4. Tap **Build ✓**. The track animates in, then a 3-2-1 countdown starts.
5. Hold **GAS** to drive, **BRAKE** to slow down, ◀ ▶ to change lane.
   **AUTO** makes the car drive itself so you can walk around it.
   **RETRACE** lets you draw a new track.

The **ANCHORED** chip means the track is pinned to an ARCore anchor. ARCore keeps correcting
the anchor's position, so the track stays locked to the floor even as you walk around.

## Demo tips (good tracking)
- Bright room, **textured floor** (rug, wood, tiles). Avoid glossy white or plain black floors.
- Move slowly for the first 3–5 seconds so ARCore can map the surface.
- If you see "Tracking lost", point back at the floor and it recovers.
- "Preview without AR" on the start screen works on any laptop as a backup demo
  (arrow keys/WASD to drive, CAM button for chase camera).

## How it works (for the report)
| Step | API / technique |
|---|---|
| Surface detection | WebXR `hit-test`: ARCore planes first, feature points as a fast fallback, then an aim-ray vs. the remembered floor height so tracing never stalls on plain floors |
| Tracing | Hit points sampled every 7 cm while TRACE is held |
| Track generation | Hook at start/end trimmed → closed Catmull-Rom spline (shape kept, only hand jitter smoothed) → each road/curb edge built as an offset line, with inside-corner folds collapsed to a clean apex → start line placed mid longest straight |
| Auto scale | Track width & car size scale with loop length (table vs room) |
| World locking | WebXR `anchors` (ARCore anchor) at the track centre, re-read every frame |
| Grounding | Shadow-catcher plane so the car casts shadows on the real floor |
| Car motion | Arc-length parameter along the spline + lateral lane offset, clamped inside tight corners; body yaw eases through sharp turns (no physics engine) |
| UI | WebXR `dom-overlay` for HTML controls on top of the camera feed |
