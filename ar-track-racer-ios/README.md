# AR Track Racer — iOS (native)

Native iPhone version of the AR racing game: **Swift + SwiftUI + ARKit + RealityKit**.
Same gameplay as the web version (v2): you steer, plus drift, reverse, 5 modes, AI rivals, items and ghost car.

## Requirements
- A Mac with **Xcode 16 or newer** (free, from the Mac App Store)
- An **iPhone XS or newer on iOS 18+** (ARKit needs the A12 chip or later), plus a cable
- A free **Apple ID** (no paid developer account needed to run on your own phone)

## Run it on your iPhone
1. Open `ARTrackRacer.xcodeproj` in Xcode.
2. Click the **ARTrackRacer** project (blue icon, top left) → **Signing & Capabilities**:
   - **Team:** choose your Apple ID ("Personal Team"). Use *Add Account…* if it isn't listed.
   - **Bundle Identifier:** change `com.example.ARTrackRacer` to something unique, e.g. `com.yourname.ARTrackRacer`.
3. Plug in your iPhone and pick it in the device menu at the top of Xcode.
   On first use, the iPhone asks you to **trust the computer** and turn on **Developer Mode**
   (Settings → Privacy & Security → Developer Mode → On, then restart).
4. Press **▶ Run**. The first time, iOS blocks the app: go to Settings → General →
   **VPN & Device Management** → your Apple ID → **Trust**. Then run again.
5. Allow camera access when asked.

Free-account apps expire after 7 days; just press Run again to reinstall.

**Simulator:** the app runs, but only in "Play without AR" mode (the Simulator has no camera / ARKit).
Tested in the iOS 27.2 Simulator: menus, pause, Survival, Elimination (with AI rivals, ramp, coins) and Drag Race all render and run.

**Demo / recording shortcut:** launch with the argument `-demo race` (or `tt`, `cp`, `surv`, `drag`; add `-chase` for the chase camera)
to jump straight into that mode with auto-drive on (add `-track gp|fig8|hairpin|oval|serpent|random` to pick the track), e.g. for a screen recording:
`xcrun simctl launch booted com.example.ARTrackRacer -demo race -track fig8 -chase`
In Xcode: Product → Scheme → Edit Scheme → Run → Arguments.

**Play without AR** has a wider road (80 cm instead of 50 cm) and a track picker with 6 layouts of 30–38 m:
Grand Prix, Figure 8, Hairpin Alley, Speed Oval, Serpent and Random (designs in `Core/PreviewTracks.swift`).
No walls: cars can drive off the track onto the "grass" (slower, dusty, OFF TRACK tag); stray too far and the car is put back on the track. Braking cancels a boost. Solid obstacles stop the car without bouncing.

## Project layout
| Folder | What's inside |
|---|---|
| `Core/` | Platform-independent game logic: curve maths, track building, car physics, AI, game modes, drag race |
| `Render/` | RealityKit scene: textures drawn in code, track meshes, car model, items, particles, skid marks |
| `App/` | SwiftUI screens and controls, the AR controller, synthesised audio, haptics, tilt steering |

## iOS-specific extras over the web version
- **ARKit plane + estimated-plane raycasts:** the floor is found much faster, even on plain floors
- **Apple's coaching overlay:** the standard "move your phone" animation while looking for the floor
- **People occlusion:** on supported iPhones, your feet and hands appear *in front of* the cars
- **Real ARAnchors:** the track and drag strip are pinned to the world and refined by ARKit
- **Grounding shadows:** cars cast shadows onto the real floor
- **Taptic Engine haptics** and **CoreMotion tilt steering**
- **Light estimation:** headlights switch on automatically in a dark room

## How it maps to the web version (for the report)
| Web (WebXR / three.js) | iOS (ARKit / RealityKit) |
|---|---|
| `hit-test` + feature points | `ARView.raycast` (existing plane → estimated plane) + floor-height fallback |
| `anchors` | `ARAnchor` + `AnchorEntity(anchor:)` |
| three.js meshes / canvas textures | `MeshDescriptor` meshes, `CGContext` textures → `TextureResource` |
| shadow-catcher plane | `GroundingShadowComponent` |
| Web Audio API | `AVAudioEngine` (`AVAudioSourceNode` engine synth + pre-rendered effects) |
| `navigator.vibrate` | `UIImpactFeedbackGenerator` |
| `deviceorientation` | `CMMotionManager` |
| DOM overlay | SwiftUI overlay |
