# AR Track Racer

A single-player AR car racing game for phones. Trace a loop on your floor, a race track appears along it, and you race an RC-style car around it in augmented reality.

**Play it:** https://hilarious-bunny-aa09ab.netlify.app/ (no install)
- **Android:** Chrome on an ARCore phone (WebXR).
- **iPhone:** Safari, via Variant Launch (App Clip).
- **Any device:** "Play without AR" mode with 5 preset tracks.

## Folders

| Folder | What it is |
|---|---|
| [`ar-track-racer/`](ar-track-racer/) | The web game (one self-contained `index.html`, WebXR + three.js) and a printable QR `poster.html` |
| [`ar-track-racer-ios/`](ar-track-racer-ios/) | Native iOS port (Swift, ARKit, RealityKit) |
| [`ar-track-racer-v1-backup/`](ar-track-racer-v1-backup/) | The original overnight demo |

## Modes

Time Trial (ghost and medals), Elimination, Checkpoint Rush, Survival and Drag Race. Items include boost, ramps, coins, oil, cones and repairs. There are no walls: cars can run wide onto the grass.

Each folder's README has the details and the setup steps.
