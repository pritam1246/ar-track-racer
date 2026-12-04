import Combine
import Foundation
import RealityKit
import simd
import SwiftUI
#if os(iOS)
import ARKit
#endif

struct Settings: Codable, Equatable {
    var sound = true, music = true, vibration = true, tilt = false, ghost = true
    var night = "auto"          // auto / on / off
}
struct StatItem: Identifiable { let id: String; let label: String; var value: String; var big = false }
struct MedalTag: Identifiable { let id: String; let text: String; let medal: Medal }

/// Owns the AR view, the 3-D scene and the current race, and publishes everything the UI shows.
@MainActor final class GameController: ObservableObject {
    enum Screen { case landing, menu, trace, mark, place, race }
    enum Sheet { case pause, settings, results }

    // UI state
    @Published var screen: Screen = .landing
    @Published var sheet: Sheet?
    @Published var status = ""
    @Published var statusShown = false
    @Published var stats: [StatItem] = []
    @Published var medalTags: [MedalTag] = []
    @Published var toastText = ""
    @Published var toastShown = false
    @Published var centerText = ""
    @Published var health: Float = 100
    @Published var hurtFlash = false
    @Published var driftK: Float = 0
    @Published var driftLevel = 0
    @Published var drifting = false
    @Published var slipstream = false
    @Published var reversing = false
    @Published var offTrack = false
    @Published var rpm: Float = 0
    @Published var gear = 1
    @Published var results: ResultsData?
    @Published var traceInfo = "0 points · 0.0 m"
    @Published var buildEnabled = false
    @Published var challengeText = "⏱ 20s"
    @Published var markCount = 0
    @Published var placeEnabled = false
    @Published var trackingOK = true
    @Published var anchored = false
    @Published var autoOn = false
    @Published var chaseCam = false
    @Published var mode: Mode?
    @Published var totalCoins = UserDefaults.standard.integer(forKey: "arr_coins")
    @Published var settings: Settings {
        didSet { saveSettings(); applySettings() }
    }
    @Published private(set) var isAR = false
    let arSupported: Bool

    // scene
    let arView: ARView
    private let worldAnchor = AnchorEntity(world: .zero)
    private var trackAnchor: AnchorEntity?
    private var dragAnchor: AnchorEntity?
    private let trackRoot = Entity()
    private let dragRoot = Entity()
    private var previewCam: PerspectiveCamera?
    private var ground: ModelEntity?
    private let reticle = Entity()
    private var dots: [ModelEntity] = []
    #if os(iOS)
    private var arAnchors: [String: ARAnchor] = [:]
    private var coaching: ARCoachingOverlayView?
    #endif

    // game
    private(set) var track: Track?
    private var trackView: TrackView?
    private var renderer: RaceRenderer?
    private var session: GameSession?
    private var drag: DragSession?
    private var dragView: DragView?
    private var dragOrigin: float4x4?
    private var hooks = Hooks()
    private var input = InputState()
    private let audio = Audio()
    private let haptics = Haptics()
    private let tilt = Tilt()
    private var updateSub: Cancellable?

    // AR tracing
    private var tracePts: [V3] = []
    var tracing = false
    private var hit: V3?
    private var floorY: Float?
    private var camPos = V3.zero, camFwd = V3(0, 0, -1)
    private var challenge: Float?
    private var scanStart = Date()
    private var scanHinted = false
    private var lum: Float = 1000

    // preview camera
    var orbitTheta: Float = 0.8, orbitPhi: Float = 1.0, orbitR: Float = 5
    private var orbitIdle: Float = 0
    var orbitDragging = false { didSet { orbitIdle = 0 } }

    private var hudT: Float = 0
    private var toastToken = 0
    private var revealShown: Float = -1

    init() {
        if let d = UserDefaults.standard.data(forKey: "arr_settings"), let s = try? JSONDecoder().decode(Settings.self, from: d) { settings = s }
        else { settings = Settings() }
        #if os(iOS)
        arView = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        arSupported = ARWorldTrackingConfiguration.isSupported
        #else
        arView = ARView(frame: .zero)
        arSupported = false
        #endif
        arView.environment.background = .color(PColor(red: 0.04, green: 0.06, blue: 0.09, alpha: 1))
        arView.scene.addAnchor(worldAnchor)
        // reticle: white disc + cyan dot, follows the floor under the screen centre
        reticle.addChild(model(.generateCylinder(height: 0.002, radius: 0.07), Look.unlit(V3(1, 1, 1), opacity: 0.85), shadow: false))
        reticle.addChild(model(.generateCylinder(height: 0.004, radius: 0.015), Look.unlit(V3(0.21, 0.82, 1)), shadow: false))
        let arrow = model(.generateBox(size: V3(0.02, 0.004, 0.1)), Look.unlit(V3(1, 0.79, 0.24)), at: V3(0, 0.003, 0.13), shadow: false)
        arrow.name = "arrow"; reticle.addChild(arrow)
        reticle.isEnabled = false
        worldAnchor.addChild(reticle)
        let dotMesh = MeshResource.generateSphere(radius: 0.014), dotMat = Look.unlit(V3(0.21, 0.82, 1))
        for _ in 0..<600 { let d = ModelEntity(mesh: dotMesh, materials: [dotMat]); d.isEnabled = false; worldAnchor.addChild(d); dots.append(d) }
        dragRoot.isEnabled = false
        setupHooks()
        applySettings()
        updateSub = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] e in
            MainActor.assumeIsolated { self?.tick(Float(min(e.deltaTime, 0.05))) }
        }
        // testing aid: launch with "-demo <tt|race|cp|surv|drag>" to jump straight into a mode with auto-drive
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-demo"), i + 1 < args.count, let m = Mode(rawValue: args[i + 1]) {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 600_000_000)
                self.startPreview(); self.autoOn = true; self.chaseCam = args.contains("-chase")
                if let j = args.firstIndex(of: "-track"), j + 1 < args.count, let t = PreviewTrack(rawValue: args[j + 1]) { self.previewType = t }
                self.choose(m)
            }
        }
    }

    // MARK: settings
    private func saveSettings() { if let d = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(d, forKey: "arr_settings") } }
    private func applySettings() {
        audio.soundOn = settings.sound; audio.musicOn = settings.music
        haptics.enabled = settings.vibration
        if settings.tilt { tilt.start() } else { tilt.stop() }
    }

    private func setupHooks() {
        hooks.sfx = { [weak self] in self?.audio.play($0) }
        hooks.haptic = { [weak self] in self?.haptics.play($0) }
        hooks.toast = { [weak self] in self?.toast($0) }
        hooks.center = { [weak self] in self?.centerText = $0 }
        hooks.burst = { [weak self] k, p, n in
            guard let self else { return }
            if self.mode == .drag { self.dragView?.fx.burst(k, at: p, n: n, S: DragSession.S) }
            else if let T = self.track { self.renderer?.fx.burst(k, at: p, n: n, S: T.S) }
        }
        hooks.skid = { [weak self] a, b, w in self?.renderer?.fx.skid(a, b, width: w) }
        hooks.hurt = { [weak self] in
            self?.hurtFlash = true
            Task { @MainActor in try? await Task.sleep(nanoseconds: 200_000_000); self?.hurtFlash = false }
        }
    }

    // MARK: messages
    func toast(_ t: String) {
        toastText = t; toastShown = true; toastToken += 1
        let tok = toastToken
        Task { @MainActor in try? await Task.sleep(nanoseconds: 1_800_000_000); if self.toastToken == tok { self.toastShown = false } }
    }
    func setStatus(_ t: String, fadeAfter: Double = 0) {
        status = t; statusShown = !t.isEmpty
        if fadeAfter > 0 {
            let cur = t
            Task { @MainActor in try? await Task.sleep(nanoseconds: UInt64(fadeAfter * 1e9)); if self.status == cur { self.statusShown = false } }
        }
    }

    // MARK: start
    func startAR() {
        #if os(iOS)
        guard arSupported else { return }
        isAR = true
        arView.cameraMode = .ar
        arView.environment.background = .cameraFeed()
        let cfg = ARWorldTrackingConfiguration()
        cfg.planeDetection = [.horizontal]
        cfg.environmentTexturing = .automatic
        cfg.isLightEstimationEnabled = true
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) { cfg.frameSemantics.insert(.personSegmentationWithDepth) }
        arView.session.run(cfg)
        let co = ARCoachingOverlayView()
        co.session = arView.session; co.goal = .horizontalPlane; co.activatesAutomatically = true
        co.autoresizingMask = [.flexibleWidth, .flexibleHeight]; co.frame = arView.bounds
        arView.addSubview(co); coaching = co
        audio.resume()
        screen = .menu
        #endif
    }

    func startPreview() {
        isAR = false
        arView.environment.background = .color(PColor(red: 0.85, green: 0.88, blue: 0.92, alpha: 1))
        let g = model(.generatePlane(width: 80, depth: 80), Look.pbr(V3(0.75, 0.78, 0.82), rough: 1), at: V3(0, -0.001, 0), shadow: false)
        worldAnchor.addChild(g); ground = g
        let cam = PerspectiveCamera(); cam.camera.fieldOfViewInDegrees = 60
        worldAnchor.addChild(cam); previewCam = cam
        audio.resume()
        screen = .menu
    }

    // MARK: anchors
    private func makeAnchor(_ m: float4x4, name: String) -> AnchorEntity {
        #if os(iOS)
        if isAR {
            if let old = arAnchors[name] { arView.session.remove(anchor: old) }
            let a = ARAnchor(name: name, transform: m)
            arView.session.add(anchor: a); arAnchors[name] = a
            let e = AnchorEntity(anchor: a)
            arView.scene.addAnchor(e)
            return e
        }
        #endif
        let e = AnchorEntity(world: m)
        arView.scene.addAnchor(e)
        return e
    }

    // MARK: track
    private func installTrack(_ T: Track, at m: float4x4) {
        removeTrack()
        track = T
        let tv = TrackView(T), rr = RaceRenderer(track: T)
        trackRoot.addChild(tv.root); trackRoot.addChild(rr.root)
        trackView = tv; renderer = rr; revealShown = -1
        let a = makeAnchor(m, name: "track")
        a.addChild(trackRoot); trackAnchor = a
        if !isAR { orbitR = T.ext * 1.9 / min(1, aspect * 1.3) }
    }
    private func removeTrack() {
        session = nil
        renderer?.clear()
        trackView?.root.removeFromParent(); renderer?.root.removeFromParent()
        trackView = nil; renderer = nil; track = nil
        trackRoot.removeFromParent()
        trackAnchor?.removeFromParent(); trackAnchor = nil
    }
    private var aspect: Float { let b = arView.bounds; return b.height > 0 ? Float(b.width / b.height) : 0.6 }

    @Published var previewType: PreviewTrack = .gp
    func buildPreviewTrack(_ type: PreviewTrack? = nil) {
        if let type { previewType = type }
        guard let T = previewType.build() else { return }
        installTrack(T, at: matrix_identity_float4x4)
        orbitR = T.ext * 1.7 / min(1, aspect * 1.3)
    }
    func pickTrack(_ t: PreviewTrack) { audio.play(.click); buildPreviewTrack(t) }

    private func buildFromTrace() {
        guard tracePts.count >= 4 else { return }
        let ys = tracePts.map { $0.y }.sorted(), y = ys[ys.count / 2]
        var c = tracePts.reduce(V3.zero, +) / Float(tracePts.count); c.y = y
        let local = tracePts.map { V2($0.x - c.x, $0.z - c.z) }
        let wasChallenge = challenge != nil
        challenge = nil; challengeText = "⏱ 20s"
        guard let T = Track.build(local) else { toast("Trace a bigger loop"); return }
        var m = matrix_identity_float4x4; m.columns.3 = SIMD4(c.x, c.y, c.z, 1)
        installTrack(T, at: m)
        tracePts = []; updateDots()
        if wasChallenge {
            var turn: Float = 0
            for f in T.frames { turn += abs(f.k) * T.ds }
            let score = Int((T.L * 10 * (1 + turn / (2 * .pi) * 0.5)).rounded())
            let best = UserDefaults.standard.integer(forKey: "arr_tracescore")
            if score > best { UserDefaults.standard.set(score, forKey: "arr_tracescore") }
            toast("Track score \(score)" + (score > best ? " ★ NEW BEST" : " (best \(best))"))
        }
        if let m = pendingMode { pendingMode = nil; startRace(m) } else { screen = .menu }
    }
    private var pendingMode: Mode?

    // MARK: menu actions
    func choose(_ m: Mode) {
        audio.play(.click)
        if m == .drag { startDrag(); return }
        if track == nil {
            pendingMode = m
            if isAR { goTrace() } else { buildPreviewTrack(); startRace(m) }
            return
        }
        startRace(m)
    }
    func goTrace() {
        tracePts = []; challenge = nil; scanStart = Date(); scanHinted = false
        screen = .trace
        setStatus(isAR ? "Point at the floor and move slowly until the ring appears…" : "")
    }
    func newTrack() {
        pendingMode = nil
        if isAR { removeTrack(); anchored = false; goTrace() }
        else { buildPreviewTrack(); toast("New track generated") }
    }
    func goMark() {
        guard track != nil else { return }
        renderer?.clear(); session = nil
        trackView?.reveal(1)
        screen = .mark; markCount = track?.marks.count ?? 0
        setStatus(isAR ? "Tap the track next to a real object (shoe, bottle, box). The car will have to drive around it." : "Tap the track to place obstacles.")
    }
    func markUndo() { if track?.marks.popLast() != nil { renderer?.setMarks(track!.marks); markCount = track!.marks.count } }
    func markDone() { screen = .menu }
    func traceUndo() { tracePts.removeLast(min(8, tracePts.count)); updateDots() }
    func traceClear() { tracePts = []; challenge = nil; challengeText = "⏱ 20s"; updateDots() }
    func build() { buildFromTrace() }
    func startChallenge() { tracePts = []; challenge = 20; updateDots(); toast("20 seconds: trace the longest, twistiest loop you can!"); audio.play(.beep) }
    func placeStrip() {
        guard let h = hit else { return }
        let yaw = atan2(camFwd.x, camFwd.z)
        var m = float4x4(yawQ(yaw)); m.columns.3 = SIMD4(h.x, h.y, h.z, 1)
        dragOrigin = m
        startDrag()
    }
    func backToMenu() { tracing = false; challenge = nil; screen = .menu }
    func quit() {
        #if os(iOS)
        coaching?.removeFromSuperview()
        arView.session.pause()
        #endif
        endToMenu(); removeTrack(); dragAnchor?.removeFromParent(); dragAnchor = nil; dragOrigin = nil
        previewCam?.removeFromParent(); previewCam = nil; ground?.removeFromParent(); ground = nil
        #if os(iOS)
        arView.cameraMode = .nonAR
        #endif
        arView.environment.background = .color(PColor(red: 0.04, green: 0.06, blue: 0.09, alpha: 1))
        isAR = false; screen = .landing
    }

    // MARK: races
    func startRace(_ m: Mode) {
        sheet = nil; results = nil
        if m == .drag { startDrag(); return }
        guard let T = track, let rr = renderer else { return }
        mode = m
        dragRoot.isEnabled = false; trackRoot.isEnabled = true
        drag = nil
        let s = GameSession(track: T, mode: m, isAR: isAR, auto: autoOn, ghost: settings.ghost, hooks: hooks)
        session = s
        rr.start(s); rr.setMarks(T.marks)
        screen = .race
        configureHud(m)
    }
    func restart() { if let m = mode { startRace(m) } }

    func startDrag() {
        sheet = nil; results = nil; mode = .drag
        if dragOrigin == nil {
            if isAR { screen = .place; scanStart = Date(); scanHinted = false
                setStatus("Stand where the strip should START, aim at the floor, then tap Place. The strip runs away from you."); return }
            var m = matrix_identity_float4x4; m.columns.3 = SIMD4(0, 0, -1.2, 1); dragOrigin = m
        }
        session = nil; renderer?.clear()
        trackRoot.isEnabled = false
        if dragAnchor == nil, let m = dragOrigin {
            let a = makeAnchor(m, name: "drag"); a.addChild(dragRoot); dragAnchor = a
        }
        dragView?.root.removeFromParent()
        let d = DragSession(hooks: hooks)
        let v = DragView(d)
        dragRoot.addChild(v.root); dragRoot.isEnabled = true
        drag = d; dragView = v
        screen = .race
        configureHud(.drag)
        setStatus("Wait for green, then GAS. Tap SHIFT when the needle is in the green zone.", fadeAfter: 4.5)
    }

    func endToMenu() {
        sheet = nil; results = nil
        session = nil; drag = nil; mode = nil
        renderer?.clear()
        dragView?.root.removeFromParent(); dragView = nil
        dragRoot.isEnabled = false; trackRoot.isEnabled = true
        trackView?.reveal(track?.revealed == true ? 1 : 0)
        centerText = ""
        audio.setMusic(false)
        screen = .menu
    }
    func pause() {
        if screen == .race { sheet = .pause } else if [.trace, .mark, .place].contains(screen) { backToMenu() }
    }
    func toggleAuto() {
        autoOn.toggle()
        session?.auto = autoOn; if autoOn { session?.autoUsed = true }
        toast(autoOn ? "Auto-drive ON" : "Auto-drive OFF")
    }

    // MARK: input
    func setGas(_ on: Bool) { if on && !input.gas { input.gasDownAt = Date().timeIntervalSinceReferenceDate }; input.gas = on }
    func setBrake(_ on: Bool) { input.brake = on }
    func setLeft(_ on: Bool) { input.left = on }
    func setRight(_ on: Bool) { input.right = on }
    func shift() { if let d = drag { d.shift(d.P) } }

    func tap(at pt: CGPoint) {
        switch screen {
        case .trace:
            if let h = hit, trackingOK { addTracePoint(h, minGap: 0.02) }
        case .mark:
            guard let T = track else { return }
            var local: V3?
            if isAR, let h = hit { local = trackRoot.convert(position: h, from: nil) }
            else if !isAR, let ray = arView.ray(through: pt), ray.direction.y < -1e-3 {
                let t = -ray.origin.y / ray.direction.y
                local = ray.origin + ray.direction * t
            }
            guard let p = local else { return }
            let (s, d) = T.nearest(p.x, p.z)
            if abs(d) > T.w / 2 + T.cw * 2 { toast("Tap on the track"); return }
            T.marks.append(Mark(s: s, d: clampf(d, -T.w / 2, T.w / 2), r: 0.06 * T.S))
            renderer?.setMarks(T.marks); markCount = T.marks.count
            audio.play(.click); haptics.play(.light)
        default: break
        }
    }

    private func addTracePoint(_ p: V3, minGap: Float) {
        guard tracePts.count < dots.count else { return }
        if let last = tracePts.last, simd_distance(last, p) <= minGap { return }
        tracePts.append(p)
        if !tracing { haptics.play(.light) }
        updateDots()
    }
    private func updateDots() {
        for (i, d) in dots.enumerated() {
            if i < tracePts.count { d.position = tracePts[i] + V3(0, 0.004, 0); d.isEnabled = true } else if d.isEnabled { d.isEnabled = false } else { break }
        }
        var len: Float = 0
        for i in stride(from: 1, to: tracePts.count, by: 1) { len += simd_distance(tracePts[i], tracePts[i - 1]) }
        traceInfo = "\(tracePts.count) points · " + String(format: "%.1f m", len)
        buildEnabled = tracePts.count >= 4
    }

    // MARK: AR per-frame
    private func arFrame() {
        #if os(iOS)
        guard isAR, let frame = arView.session.currentFrame else { return }
        let ct = arView.cameraTransform
        camPos = ct.translation
        let fwd = -ct.matrix.columns.2
        camFwd = simd_normalize(V3(fwd.x, fwd.y, fwd.z))
        if case .normal = frame.camera.trackingState { trackingOK = true } else { trackingOK = false }
        if let le = frame.lightEstimate { lum += (Float(le.ambientIntensity) - lum) * 0.03 }
        anchored = trackAnchor?.isAnchored ?? false
        guard [.trace, .mark, .place].contains(screen) else { reticle.isEnabled = false; return }
        hit = nil
        let pt = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        let results = arView.raycast(from: pt, allowing: .existingPlaneGeometry, alignment: .horizontal)
            + arView.raycast(from: pt, allowing: .estimatedPlane, alignment: .horizontal)
        for r in results {
            let p = r.worldTransform.columns.3
            if camPos.y - p.y > 0.15 {
                hit = V3(p.x, p.y, p.z)
                floorY = floorY.map { $0 + (p.y - $0) * 0.15 } ?? p.y
                break
            }
        }
        if hit == nil, let fy = floorY, camFwd.y < -0.12 {      // plain floor: aim ray vs. the remembered floor height
            let t = (fy - camPos.y) / camFwd.y
            if t > 0 && t < 6 { hit = camPos + camFwd * t }
        }
        if let h = hit {
            reticle.position = h
            reticle.orientation = yawQ(atan2(camFwd.x, camFwd.z))
            if screen == .trace && status.hasPrefix("Point at the floor") {
                setStatus("Hold TRACE and walk the phone along your track (or tap the screen to drop points). Come back near the start to close the loop.")
            }
        }
        reticle.isEnabled = hit != nil && trackingOK
        reticle.findEntity(named: "arrow")?.isEnabled = screen == .place
        placeEnabled = hit != nil
        if hit == nil && !scanHinted && Date().timeIntervalSince(scanStart) > 8 {
            scanHinted = true
            setStatus("Still looking… Plain floors are hard for AR: move slowly, or put a rug / newspaper / shoes in view.")
        }
        #endif
    }

    // MARK: main loop
    private func tick(_ dt: Float) {
        arFrame()
        let now = Date().timeIntervalSinceReferenceDate
        if screen == .trace {
            if tracing, let h = hit, trackingOK { addTracePoint(h, minGap: 0.07) }
            if var c = challenge {
                c -= dt; challenge = c
                challengeText = String(format: "⏱ %.1f", max(0, c))
                if c <= 0 { if tracePts.count >= 4 { buildFromTrace() } else { challenge = nil; challengeText = "⏱ 20s"; toast("Too short — try again") } }
            }
            let pulse = 1 + sin(Float(now) * 5) * 0.08
            reticle.scale = V3(repeating: tracing ? 1.25 : pulse)
        }
        input.tilt = settings.tilt ? tilt.value : nil
        let paused = sheet == .pause
        let night = settings.night == "on" || (settings.night == "auto" && isAR && lum < 250)
        if let s = session, !paused {
            s.update(dt: dt, input: input, now: now, camPos: isAR ? trackRoot.convert(position: camPos, from: nil) : nil)
            let rk = s.state == .reveal ? s.revealK : 1
            if rk != revealShown { trackView?.reveal(rk); revealShown = rk }
            renderer?.sync(s, dt: dt, night: night)
            if s.resultsReady && results == nil && sheet == nil {
                totalCoins += s.coins; UserDefaults.standard.set(totalCoins, forKey: "arr_coins")
                results = s.results(totalCoins: totalCoins); sheet = .results
            }
        }
        if let d = drag, let v = dragView, !paused {
            d.update(dt: dt, gasHeld: input.gas)
            v.sync(d, dt: dt, night: night)
            if d.resultsReady && results == nil && sheet == nil {
                if d.P.time < d.A.time, let p = Optional(v.player.root.position) { v.fx.burst(.confetti, at: p, n: 80, S: DragSession.S) }
                results = d.results(); sheet = .results
            }
        }
        if !isAR { updatePreviewCam(dt) }
        updateAudio(paused: paused)
        hudT += dt
        if hudT > 0.1 { hudT = 0; updateHud() }
    }

    private func updateAudio(paused: Bool) {
        var k: Float = 0, on = false, screech: Float = 0, music = false
        if screen == .race && !paused {
            if let d = drag { k = d.P.rpm; on = true; music = d.state == .go }
            else if let s = session, let T = track {
                k = min(1.3, abs(s.P.v) / T.maxSpeed); on = s.state != .reveal; music = s.state == .go
                if s.P.air <= 0 { screech = max(s.P.drift ? 0.7 : 0, s.P.slip, s.P.spinT > 0 ? 0.8 : 0) }
            }
        }
        audio.state.k = k; audio.state.on = on && settings.sound; audio.state.screech = settings.sound ? screech : 0
        audio.setMusic(music)
    }

    private func updatePreviewCam(_ dt: Float) {
        guard let cam = previewCam else { return }
        if let d = drag {
            let p = dragRoot.convert(position: V3(d.P.x, 0, d.P.z), to: nil)
            let want = V3(p.x - d.W * 1.6, d.carLen * 2.2, p.z - d.carLen * 4)
            cam.position += (want - cam.position) * min(1, dt * 4)
            cam.look(at: V3(p.x, 0, p.z + d.carLen * 3), from: cam.position, relativeTo: nil)
            return
        }
        guard let T = track else { cam.look(at: .zero, from: V3(3, 3, 3), relativeTo: nil); return }
        if chaseCam, let s = session {
            let P = s.P, f = V3(sin(P.yawW), 0, cos(P.yawW)), c = V3(P.x, P.y, P.z)
            let want = c - f * T.carLen * 4.5 + V3(0, T.carLen * 2, 0)
            cam.position += (want - cam.position) * min(1, dt * 5)
            cam.look(at: c + f * T.carLen * 2, from: cam.position, relativeTo: nil)
            return
        }
        orbitIdle += dt
        if !orbitDragging && orbitIdle > 3 && screen != .mark { orbitTheta += dt * 0.06 }
        let c = V3(T.center.x, 0, T.center.y)
        let from = c + V3(orbitR * sin(orbitPhi) * cos(orbitTheta), orbitR * cos(orbitPhi), orbitR * sin(orbitPhi) * sin(orbitTheta))
        cam.look(at: c, from: from, relativeTo: nil)
    }

    // MARK: HUD
    private func configureHud(_ m: Mode) {
        switch m {
        case .tt: stats = [StatItem(id: "lap", label: "LAP", value: "1/3"), StatItem(id: "time", label: "LAP TIME", value: "0.00"), StatItem(id: "best", label: "BEST", value: "–"), StatItem(id: "spd", label: "KM/H", value: "0")]
        case .race: stats = [StatItem(id: "pos", label: "POS", value: "4/4"), StatItem(id: "lap", label: "LAP", value: "1/3"), StatItem(id: "time", label: "TIME", value: "0.00"), StatItem(id: "spd", label: "KM/H", value: "0")]
        case .cp: stats = [StatItem(id: "left", label: "TIME LEFT", value: "0.0", big: true), StatItem(id: "cps", label: "CHECKPOINTS", value: "0"), StatItem(id: "spd", label: "KM/H", value: "0")]
        case .surv: stats = [StatItem(id: "dist", label: "DISTANCE", value: "0.0 m"), StatItem(id: "time", label: "TIME", value: "0.00"), StatItem(id: "coins", label: "COINS", value: "0"), StatItem(id: "spd", label: "KM/H", value: "0")]
        case .drag: stats = [StatItem(id: "time", label: "TIME", value: "0.00"), StatItem(id: "react", label: "REACTION", value: "–"), StatItem(id: "spd", label: "KM/H", value: "0")]
        }
        if m == .tt, let T = track {
            medalTags = [("gold", 1.12, Medal.gold), ("silver", 1.3, .silver), ("bronze", 1.55, .bronze)].map { MedalTag(id: $0.0, text: fmtTime(T.refLap * $0.1), medal: $0.2) }
        } else { medalTags = [] }
        health = 100; centerText = ""
        switch m {
        case .tt: setStatus("Steer with ◀ ▶ — the car will NOT turn by itself. Hold BRAKE while turning fast to drift.", fadeAfter: 5)
        case .race: setStatus("Last place at the end of each lap is out. Tuck in behind a rival to slipstream.", fadeAfter: 5)
        case .cp: setStatus("Reach the next checkpoint before the clock hits zero.", fadeAfter: 5)
        case .surv: setStatus("Dodge everything. Repair kits restore health.", fadeAfter: 5)
        case .drag: break
        }
    }
    private func setStat(_ id: String, _ v: String) { if let i = stats.firstIndex(where: { $0.id == id }), stats[i].value != v { stats[i].value = v } }
    private func kmh(_ v: Float, _ carLen: Float) -> String { "\(Int((abs(v) / carLen * 4.5 * 3.6).rounded()))" }

    private func updateHud() {
        guard screen == .race else { return }
        if let d = drag {
            setStat("time", d.state == .tree ? "0.00" : fmtTime(d.P.finished ? d.P.time : d.t - d.goT))
            setStat("react", d.reaction.map { String(format: "%.3f", $0) } ?? "–")
            setStat("spd", kmh(d.P.v, d.carLen))
            rpm = d.P.rpm; gear = d.P.gear + 1
            return
        }
        guard let s = session, let T = track else { return }
        let P = s.P, go = s.state == .go || s.state == .done
        switch s.mode {
        case .tt:
            setStat("lap", "\(min(P.laps + 1, 3))/3"); setStat("time", go ? fmtTime(s.clock - P.lastLapAt) : "0.00")
            setStat("best", P.lapTimes.min().map(fmtTime) ?? (T.records["tt"].map(fmtTime) ?? "–"))
        case .race:
            setStat("pos", "\(s.positionOf(P))/\(s.cars.filter { !$0.out }.count)"); setStat("lap", "\(min(P.laps + 1, 3))/3"); setStat("time", fmtTime(s.clock))
        case .cp:
            setStat("left", String(format: "%.1f", s.cp?.left ?? 0)); setStat("cps", "\(s.cp?.passed ?? 0)")
        case .surv:
            setStat("dist", String(format: "%.1f m", P.s)); setStat("time", fmtTime(s.clock)); setStat("coins", "\(s.coins)"); health = P.health
        case .drag: break
        }
        setStat("spd", kmh(P.v, T.carLen))
        drifting = P.drift; driftK = clampf(P.driftT / 1.3, 0, 1); driftLevel = P.driftT > 1.1 ? 3 : P.driftT > 0.45 ? 2 : 1
        slipstream = P.slipstream; reversing = P.v < -0.02; offTrack = P.offTrack
    }

    // MARK: menu text
    func record(for m: Mode) -> String? {
        guard let T = track, let r = T.records[m.rawValue] else { return nil }
        switch m {
        case .tt: return "Best lap \(fmtTime(r))"
        case .race: return "Best finish: P\(Int(r))"
        case .cp: return "Record: \(Int(r)) checkpoints"
        case .surv: return String(format: "Record: %.1f m", r)
        case .drag: return nil
        }
    }
    var menuSubtitle: String {
        if let T = track { return (T.name.map { "Track: \($0) · " } ?? "Track: ") + String(format: "%.1f m · %d corners · Coins: %d", T.L, T.corners.count, totalCoins) }
        if !isAR { return "Pick a track, then a mode. Coins: \(totalCoins)" }
        return "No track yet: you'll trace one first. Coins: \(totalCoins)"
    }
    var hasTrack: Bool { track != nil }
}
