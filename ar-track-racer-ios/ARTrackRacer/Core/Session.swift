import Foundation
import simd

enum Mode: String, CaseIterable, Identifiable {
    case tt, race, cp, surv, drag
    var id: String { rawValue }
    var title: String { ["Time Trial", "Elimination", "Checkpoint Rush", "Survival", "Drag Race"][Mode.allCases.firstIndex(of: self)!] }
    var icon: String { ["stopwatch", "flag.checkered", "flag.fill", "mountain.2.fill", "light.beacon.max.fill"][Mode.allCases.firstIndex(of: self)!] }
    var desc: String {
        switch self {
        case .tt: return "3 laps against the clock and your own ghost. Earn gold, silver or bronze."
        case .race: return "Race 3 rivals. Last place at the end of each lap is knocked out."
        case .cp: return "Reach each checkpoint before time runs out. Gold flags give double time if you walk next to them."
        case .surv: return "Falling rocks, oil and barriers. Grab repair kits. How far can you go?"
        case .drag: return "Straight-line duel. Nail the launch and shift in the green. No tracing needed."
        }
    }
}

enum SFX: CaseIterable { case coin, beep, go, boost, crash, thud, bump, skid, jump, land, click, cp, repair, turbo, shift, win, lose, out }
enum Haptic { case light, medium, heavy, success, error }
enum FXKind { case smoke, dust, spark, gold, flame, exhaust, confetti }

/// How the game talks to sound, vibration, the HUD and visual effects.
struct Hooks {
    var sfx: @MainActor (SFX) -> Void = { _ in }
    var haptic: @MainActor (Haptic) -> Void = { _ in }
    var toast: @MainActor (String) -> Void = { _ in }
    var center: @MainActor (String) -> Void = { _ in }
    var burst: @MainActor (FXKind, V3, Int) -> Void = { _, _, _ in }
    var skid: @MainActor (V3, V3, Float) -> Void = { _, _, _ in }
    var hurt: @MainActor () -> Void = {}
}

struct InputState {
    var gas = false, brake = false, left = false, right = false
    var gasDownAt: Double = -9
    var tilt: Float? = nil
}

enum Medal: String { case gold, silver, bronze, none }
struct ResultRow: Identifiable { let id = UUID(); let label: String; let value: String; let me: Bool }
struct ResultsData { var title: String; var medal: Medal; var sub: String; var rows: [ResultRow]; var coins: Int }

enum ItemType { case coin, boost, oil, cone, repair, ramp, rock, pillar }

final class Item {
    let type: ItemType
    var s: Float, d: Float, r: Float, len: Float
    let hazard: Bool, playerOnly: Bool
    var active = true
    var respawn: Float = 0, t: Float = 0, pop: Float = 0
    var cool: [ObjectIdentifier: Float] = [:]
    var temp = false
    var fall: Float = 0, fall0: Float = 0, life: Float = 0
    var pos = V3.zero, yaw: Float = 0
    var fly: V3? = nil, flyPos = V3.zero, flyRot: Float = 0
    var visible = true, removed = false
    var rockY: Float = 0, shadowK: Float = 0

    init(_ type: ItemType, s: Float, d: Float, T: Track, r: Float? = nil) {
        self.type = type; self.s = s; self.d = d
        let S = T.S
        switch type {
        case .coin: self.r = 0.03 * S; len = 0.03 * S; hazard = false; playerOnly = true
        case .boost: self.r = T.w * 0.21; len = T.carLen * 0.5; hazard = false; playerOnly = false
        case .oil: self.r = 0.06 * S; len = 0.06 * S; hazard = true; playerOnly = false
        case .cone: self.r = 0.03 * S; len = 0.03 * S; hazard = true; playerOnly = false
        case .repair: self.r = 0.035 * S; len = 0.035 * S; hazard = false; playerOnly = true
        case .ramp: self.r = T.w * 0.25; len = T.carLen * 0.55; hazard = false; playerOnly = false
        case .rock: self.r = 0.05 * S; len = 0.05 * S; hazard = true; playerOnly = false
        case .pillar: self.r = r ?? 0.06 * S; len = r ?? 0.06 * S; hazard = true; playerOnly = false
        }
        let w = T.world(s, d); pos = w.pos; yaw = w.yaw; flyPos = pos
    }
}

struct Gate { var s: Float; var pos: V3; var yaw: Float }
struct CheckpointState { var n = 4; var passed = 0; var left: Float = 0; var gates: [Gate] = []; var gold = -1 }

/// One race on a traced circuit (Time Trial, Elimination, Checkpoint Rush, Survival).
@MainActor final class GameSession {
    enum State { case reveal, count, go, done }
    let T: Track
    let mode: Mode
    let isAR: Bool
    var hooks: Hooks
    var state: State
    var t: Float = 0, clock: Float = 0
    var cars: [Car] = []
    let P = Car()
    var items: [Item] = []
    var laps = 3
    var auto = false, autoUsed = false
    var coins = 0, elim = 0
    var startWindow: Float = 0
    var doneT: Float = 0
    var endReason = ""
    var resultsReady = false
    var rec: [GhostSample] = []
    var recT: Float = 0
    var ghostIdx = 0
    var hasGhost = false
    var ghostPose: (pos: V3, yaw: Float, visible: Bool) = (.zero, 0, false)
    var cp: CheckpointState?
    var survSpawn: Float = 2, survRepair: Float = 12
    var lastBeep = 0
    var lastBump: Float = -9
    var revealK: Float = 0
    private var goCleared = false

    init(track: Track, mode: Mode, isAR: Bool, auto: Bool, ghost: Bool, hooks: Hooks) {
        T = track; self.mode = mode; self.isAR = isAR; self.hooks = hooks
        self.auto = auto; autoUsed = auto
        state = track.revealed ? .count : .reveal
        P.isPlayer = true; P.name = "You"
        cars = [P]
        laps = (mode == .tt || mode == .race) ? 3 : Int.max
        if mode == .race {
            let rivals: [(V3, String, Float)] = [(V3(0.17, 0.48, 1), "Blue", 0.9), (V3(1, 0.76, 0.1), "Yellow", 0.94), (V3(0.14, 0.76, 0.42), "Green", 0.975)]
            for (col, name, skill) in rivals {
                let a = Car(); a.color = col; a.name = name; a.skill = skill; a.wait = frand(0.12, 0.4); cars.append(a)
            }
            let order = [cars[1], cars[2], cars[3], P]
            for (i, c) in order.enumerated() {
                let row = Float(i / 2), col: Float = i % 2 == 1 ? 1 : -1
                Physics.place(c, track, s: -track.carLen * (0.8 + row * 1.5), d: col * track.laneMax * 0.55)
                c.lane = c.d * 0.5
            }
        } else {
            Physics.place(P, track, s: -track.carLen * 0.8, d: 0)
        }
        placeItems()
        hasGhost = mode == .tt && ghost && track.ghost != nil
        if mode == .cp { setupCheckpoints() }
        for c in cars { pose(c, 0) }
    }

    // MARK: items
    @discardableResult
    func addItem(_ type: ItemType, _ s: Float, _ d: Float, r: Float? = nil, temp: Bool = false, fall: Float = 0) -> Item {
        let it = Item(type, s: s, d: d, T: T, r: r)
        it.temp = temp
        if fall > 0 { it.fall = fall; it.fall0 = fall; it.life = 6; it.pop = 1 }
        items.append(it)
        return it
    }

    private func placeItems() {
        let S = T.S, L = T.L, lane = T.laneMax
        func okS(_ s: Float) -> Bool { let u = T.u(s); return u > 1.1 * S && u < L - 0.5 * S }
        func free(_ s: Float, _ d: Float) -> Bool { items.allSatisfy { abs(T.wrapS($0.s - s)) > 0.22 * S || abs($0.d - d) > 0.1 * S } }
        func add(_ type: ItemType, _ s: Float, _ d: Float) { if okS(s) && free(s, d) { addItem(type, s, d) } }
        if mode != .surv {
            for st in T.straights where st.len > 1.1 * S { add(.boost, st.s0 + st.len * 0.28, Float([-1, 0, 1].randomElement()!) * lane * 0.45) }
            if mode != .cp, let st = T.straights.first, st.len > 1.3 * S { add(.ramp, st.s0 + st.len * 0.62, 0) }
            let rows = max(3, Int((L / (2.2 * S)).rounded()))
            for r in 0..<rows {
                let s0 = L * (Float(r) + 0.35) / Float(rows), ph = frand(0, 6)
                for j in 0..<5 { add(.coin, s0 + Float(j) * 0.13 * S, sin(ph + Float(j) * 0.6) * lane * 0.6) }
            }
        }
        if mode == .race || mode == .cp {
            for c in T.corners.shuffled().prefix(mode == .race ? 2 : 1) { add(.oil, c.s - 0.55 * S, frand(-0.5, 0.5) * lane) }
            if let st = T.straights.count > 1 ? T.straights[1] : T.straights.first, st.len > 1.1 * S {
                for j in 0..<3 {
                    let s = st.s0 + st.len * 0.45 + Float(j) * 0.38 * S
                    if s < st.s1 - 0.15 * S { add(.cone, s, (j % 2 == 1 ? 1 : -1) * lane * 0.55) }
                }
            }
        }
        for mk in T.marks { addItem(.pillar, mk.s, mk.d, r: mk.r) }
    }

    private func setupCheckpoints() {
        var c = CheckpointState()
        c.left = T.refLap * 0.62 + 2.5
        for i in 0..<c.n {
            let s = T.L * (Float(i) + 0.5) / Float(c.n)
            let w = T.world(s, 0)
            c.gates.append(Gate(s: s, pos: w.pos, yaw: w.yaw))
        }
        cp = c
        pickGold()
    }
    private func pickGold() { if cp != nil { cp!.gold = isAR ? Int.random(in: 0..<cp!.n) : -1 } }

    private func overlaps(_ c: Car, _ it: Item) -> Bool {
        abs(T.wrapS(it.s - c.s)) < T.carLen * 0.45 + it.len && abs(it.d - c.d) < T.carW * 0.5 + it.r
    }

    /// Push the car out of a solid obstacle by exactly how far it overlaps (no bounce, no jump):
    /// head-on -> the car stops against it; brushing its side -> the car slides past.
    private func blockAt(_ c: Car, _ it: Item) {
        let ds = T.wrapS(it.s - c.s), dd = it.d - c.d
        let penS = T.carLen * 0.45 + it.len - abs(ds), penD = T.carW * 0.5 + it.r - abs(dd)
        guard penS > 0 && penD > 0 else { return }
        let f = T.frames[c.idx]
        if penS < penD {
            let sg: Float = ds >= 0 ? 1 : -1                               // obstacle ahead (+) or behind (-)
            c.x -= f.t.x * (penS + 0.001) * sg; c.z -= f.t.y * (penS + 0.001) * sg
            Physics.project(c, T)
            if c.v * sg > 0 { c.v = 0 }                                     // stop moving into it
        } else {
            Physics.shift(c, T, c.d - (dd >= 0 ? 1 : -1) * (penD + 0.001))  // tiny sideways nudge only
            c.v *= 0.97
        }
    }

    private func damage(_ c: Car, _ n: Float) {
        guard mode == .surv && c.isPlayer else { return }
        c.health = max(0, c.health - n); hooks.hurt()
    }

    private func carPos(_ c: Car) -> V3 { V3(c.x, c.y, c.z) }

    private func hitItem(_ c: Car, _ it: Item) {
        let isP = c.isPlayer
        switch it.type {
        case .coin:
            coins += 1; hooks.sfx(.coin); hooks.burst(.gold, it.pos, 8)
            it.active = false; it.visible = false; it.respawn = it.temp ? 0 : 10; if it.temp { it.life = 0.01 }
        case .boost:
            c.boostT = max(c.boostT, 1.1); if isP { hooks.sfx(.boost); hooks.haptic(.medium) }
        case .oil:
            if c.air > 0 { break }
            c.oilT = 1.1; c.spinT = 0.8; c.v *= 0.75
            if isP { hooks.sfx(.skid); hooks.haptic(.heavy); hooks.toast("Oil slick!") }
        case .cone:
            if c.air > 0 { break }
            c.v *= 0.45; damage(c, 12)
            it.active = false; it.respawn = it.temp ? 0 : 6; if it.temp { it.life = 2 }
            it.fly = V3(frand(-0.4, 0.4) * T.S, 1.6 * T.S, frand(-0.4, 0.4) * T.S); it.flyPos = it.pos
            hooks.burst(.spark, carPos(c), 10)
            if isP { hooks.sfx(.crash); hooks.haptic(.heavy) }
        case .repair:
            c.health = min(100, c.health + 35); hooks.sfx(.repair); hooks.toast("+35 health")
            it.active = false; it.visible = false; it.respawn = it.temp ? 0 : 14; if it.temp { it.life = 0.01 }
        case .ramp:
            if c.air > 0 || c.v < 0.25 * T.maxSpeed { break }
            c.airLen = clampf(c.v * 0.5, 0.25 * T.S, 1.2 * T.S); c.air = c.airLen
            c.airPeak = 0.06 * T.S + 0.12 * T.S * (c.v / T.maxSpeed)
            if isP { hooks.sfx(.jump); hooks.toast("AIR!") }
        case .rock, .pillar:
            if c.air > 0 { break }
            blockAt(c, it)                         // stop against it (no bounce); steer around or reverse
            damage(c, it.type == .rock ? 25 : 15)
            hooks.burst(.spark, carPos(c), 14)
            if isP { hooks.sfx(.crash); hooks.haptic(.heavy) }
        }
    }

    private func updateItems(_ dt: Float) {
        var n = items.count - 1
        while n >= 0 {
            let it = items[n]
            it.t += dt
            if it.pop < 1 && state != .reveal { it.pop = min(1, it.pop + dt * 3) }
            if var v = it.fly {
                v.y -= 9.8 * T.S * dt
                it.flyPos += v * dt; it.flyRot += dt * 9; it.fly = v
                if it.flyPos.y < -0.2 { it.fly = nil; it.visible = false }
            }
            if it.type == .rock && it.fall > 0 {
                it.fall -= dt
                let k = 1 - max(0, it.fall) / it.fall0
                it.rockY = it.r + (1 - k * k) * 0.9 * T.S; it.shadowK = k
                if it.fall <= 0 {
                    it.rockY = it.r * 0.9
                    hooks.burst(.dust, it.pos, 14)
                    if abs(T.wrapS(it.s - P.s)) < T.carLen * 1.5 { hooks.sfx(.thud); hooks.haptic(.medium) }
                    for c in cars where !c.out && overlaps(c, it) { hitItem(c, it) }
                }
                n -= 1; continue
            }
            if it.life > 0 { it.life -= dt; if it.life <= 0 { it.removed = true; items.remove(at: n); n -= 1; continue } }
            if it.temp && T.wrapS(it.s - P.s) < -1.2 * T.S { it.removed = true; items.remove(at: n); n -= 1; continue }
            if !it.active {
                if it.respawn > 0 {
                    it.respawn -= dt
                    if it.respawn <= 0 { it.active = true; it.visible = true; it.pop = 0; it.fly = nil; it.flyPos = it.pos; it.flyRot = 0 }
                }
                n -= 1; continue
            }
            for c in cars {
                if c.out || (it.playerOnly && !c.isPlayer) { continue }
                if !overlaps(c, it) { continue }
                // solid obstacles block every frame (the 1 s cool-down below only limits damage / sound)
                if (it.type == .pillar || (it.type == .rock && it.fall <= 0)) && c.air <= 0 { blockAt(c, it) }
                let key = ObjectIdentifier(c)
                if clock - (it.cool[key] ?? -9) < 1 { continue }
                it.cool[key] = clock
                hitItem(c, it)
                if !it.active { break }
            }
            n -= 1
        }
    }

    // MARK: per-frame
    func positionOf(_ c: Car) -> Int {
        func key(_ x: Car) -> Float { x.out ? -1e6 + x.s : x.finished ? 1e6 - x.finishAt : x.s }
        let ranked = cars.sorted { key($0) > key($1) }
        return (ranked.firstIndex { $0 === c } ?? 0) + 1
    }

    private func playerControl(_ input: InputState) -> Controls {
        if auto { return Physics.ai(P, skill: 0.96, T, items: items) }
        var steer: Float = (input.left ? 1 : 0) - (input.right ? 1 : 0)
        if steer == 0, let tl = input.tilt { steer = tl }
        return Controls(throttle: input.gas ? 1 : 0, brake: input.brake, steer: steer, noDrift: false)
    }

    func update(dt: Float, input: InputState, now: Double, camPos: V3?) {
        t += dt
        switch state {
        case .reveal:
            revealK = min(1, t / 1.6)
            if revealK > 0.75 { let d = 1 - (revealK - 0.75) / 0.25; for c in cars { pose(c, 0); c.y += d * d * 0.35 * T.S } }
            if revealK >= 1 { T.revealed = true; state = .count; t = 0 }
            return
        case .count:
            revealK = 1
            let n = 3 - Int(t)
            if n != lastBeep && n > 0 { lastBeep = n; hooks.sfx(.beep) }
            hooks.center(n > 0 ? "\(n)" : "GO!")
            if t >= 3 {
                state = .go; clock = 0; lastBeep = 0; hooks.sfx(.go); hooks.haptic(.medium)
                if input.gas && !auto {
                    if now - input.gasDownAt < 0.45 { P.boostT = 1; hooks.toast("PERFECT START!"); hooks.sfx(.turbo) }
                    else { P.stunT = 0.6; hooks.toast("Wheelspin! Too early") }
                } else { startWindow = 0.3 }
            }
            updateItems(dt)
            for c in cars { pose(c, dt) }
            return
        case .go, .done:
            break
        }
        clock += dt
        if state == .go && clock > 0.7 && !goCleared { goCleared = true; hooks.center("") }      // hide "GO!"
        if startWindow > 0 {
            startWindow -= dt
            if input.gas && !auto { startWindow = 0; P.boostT = 0.5; hooks.toast("Good start!") }
        }
        let ctlP = playerControl(input)
        for c in cars where !c.out {
            let ctl: Controls
            if c.isPlayer && state == .go { ctl = ctlP }
            else if c.finished || state == .done { ctl = Physics.ai(c, skill: 0.55, T, items: items) }
            else if c.wait > 0 { c.wait -= dt; ctl = .none }
            else { ctl = Physics.ai(c, skill: c.skill, T, items: items) }
            c.events.removeAll(keepingCapacity: true)
            Physics.step(c, ctl, dt, T)
            for e in c.events { carEvent(c, e) }
        }
        carCollisions()
        if !P.out {
            P.slipstream = P.v > 0.4 * T.maxSpeed && cars.contains { c in
                guard c !== P && !c.out else { return false }
                let ds = T.wrapS(c.s - P.s)
                return ds > T.carLen * 0.8 && ds < T.carLen * 4.5 && abs(c.d - P.d) < T.carW * 0.8
            }
        }
        updateItems(dt)
        if state == .go { lapLogic(); modeLogic(dt, camPos: camPos) }
        ghostUpdate(dt)
        for c in cars {
            if c.out { if c.hideIn > 0 { c.hideIn -= dt; if c.hideIn <= 0 { c.visible = false } }; continue }
            pose(c, dt); carFx(c, dt)
        }
        if state == .done { doneT += dt; if doneT > 1.6 && !resultsReady { resultsReady = true } }
    }

    private func carEvent(_ c: Car, _ e: CarEvent) {
        let isP = c.isPlayer
        switch e {
        case .crash(let imp):
            hooks.burst(.spark, carPos(c), 6 + Int(imp * 12))
            if isP { hooks.sfx(.crash); hooks.haptic(imp > 0.6 ? .heavy : .medium); damage(c, (imp * 22).rounded()) }
        case .scrape:
            if Float.random(in: 0...1) < 0.3 { hooks.burst(.spark, carPos(c), 1) }
        case .miniturbo(let lv):
            if isP { hooks.sfx(.turbo); hooks.haptic(.medium); hooks.toast(lv > 1.1 ? "SUPER MINI-TURBO!" : "MINI-TURBO!") }
        case .land:
            hooks.burst(.dust, carPos(c), 8); if isP { hooks.sfx(.land); hooks.haptic(.light) }
        case .reset:
            hooks.burst(.smoke, carPos(c), 12); if isP { hooks.toast("Back on track!"); hooks.sfx(.bump); hooks.haptic(.medium) }
        }
        if isP && c.curb && c.v > 0.3 * T.maxSpeed && Float.random(in: 0...1) < 0.08 { hooks.haptic(.light) }
    }

    private func carCollisions() {
        let cs = cars.filter { !$0.out && $0.air <= 0 }
        guard cs.count > 1 else { return }
        for i in 0..<cs.count {
            for j in (i + 1)..<cs.count {
                let a = cs[i], b = cs[j]
                let ds = T.wrapS(b.s - a.s), dd = b.d - a.d
                if abs(ds) > T.carLen * 0.92 || abs(dd) > T.carW * 0.98 { continue }
                let push = (T.carW * 0.98 - abs(dd)) * 0.5 * (dd >= 0 ? 1 : -1)
                Physics.shift(a, T, a.d - push); Physics.shift(b, T, b.d + push)
                let back = ds > 0 ? a : b, front = ds > 0 ? b : a
                if back.v > front.v { let tv = (back.v + front.v) / 2; back.v = tv * 0.96; front.v = max(front.v, tv) }
                if (a.isPlayer || b.isPlayer) && clock - lastBump > 0.4 {
                    lastBump = clock; hooks.sfx(.bump); hooks.haptic(.light); hooks.burst(.spark, carPos(a), 4)
                }
            }
        }
    }

    private func lapLogic() {
        for c in cars where !c.out {
            let done = max(0, Int(floor(c.s / T.L)))
            if done <= c.laps { continue }
            c.laps = done
            let lt = clock - c.lastLapAt
            c.lastLapAt = clock; c.lapTimes.append(lt)
            if c.isPlayer { onPlayerLap(lt) }
            if c.laps >= laps && !c.finished {
                c.finished = true; c.finishAt = clock
                if c.isPlayer { endRace("finish") }
                else if mode == .race && !P.out { endRace("finish") }
            }
        }
    }

    private func onPlayerLap(_ lt: Float) {
        let best = P.lapTimes.min() ?? lt
        if mode == .tt {
            let isBest = lt == best
            if isBest && rec.count > 10 && (T.ghost == nil || lt < T.ghost!.time) { T.ghost = GhostLap(time: lt, rec: rec) }
            hooks.toast("Lap \(P.laps): \(fmtTime(lt))" + (isBest && P.laps > 1 ? "  ★ BEST" : ""))
            hooks.haptic(isBest ? .success : .light)
        } else if mode == .race {
            hooks.toast("Lap \(P.laps) · P\(positionOf(P))")
        }
        rec = []; recT = 0; ghostIdx = 0
    }

    private func eliminate(_ c: Car) {
        c.out = true; c.hideIn = 0.4
        hooks.burst(.smoke, carPos(c), 25); hooks.sfx(.out)
        hooks.toast(c.isPlayer ? "You were eliminated!" : "\(c.name) is eliminated")
        if c.isPlayer { endRace("elim") }
    }

    private func modeLogic(_ dt: Float, camPos: V3?) {
        switch mode {
        case .race:
            let active = cars.filter { !$0.out }
            let leader = active.map { $0.laps }.max() ?? 0
            if leader > elim && leader < laps && active.count > 2 {
                elim = leader
                if let last = active.min(by: { $0.s < $1.s }) { eliminate(last) }
            }
        case .cp:
            guard var c = cp else { return }
            c.left -= dt
            let target = (Float(c.passed) + 0.5) * T.L / Float(c.n)
            if P.s >= target {
                let idx = c.passed % c.n, lap = c.passed / c.n
                var bonus = (T.refLap / Float(c.n)) * max(0.55, 1.25 - 0.08 * Float(lap))
                if idx == c.gold {
                    if let cam = camPos, simd_distance(cam, c.gates[idx].pos) < 1.4 { bonus *= 2; hooks.toast("WALK BONUS ×2!") }
                    else { hooks.toast("Gold flag: walk next to it for ×2") }
                } else { hooks.toast(String(format: "+%.1fs", bonus)) }
                c.left += bonus; c.passed += 1; hooks.sfx(.cp); hooks.haptic(.light)
                cp = c
                if c.passed % c.n == 0 { pickGold() }
                c = cp!
            }
            if c.left <= 0 { c.left = 0; cp = c; endRace("time"); return }
            cp = c
        case .surv:
            survSpawn -= dt; survRepair -= dt
            if survSpawn <= 0 {
                survSpawn = max(0.7, 2.1 - clock * 0.02)
                let S = T.S, lane = T.laneMax, ahead = P.s + max(P.v, 0.3 * T.maxSpeed) * 1.3
                switch [ItemType.cone, .cone, .oil, .rock, .rock, .coin].randomElement()! {
                case .rock: addItem(.rock, ahead + 0.2 * S, clampf(P.d + frand(-0.6, 0.6) * lane * 0.7, -lane, lane), temp: true, fall: 1.3)
                case .coin:
                    let s0 = ahead + frand(0.5, 1.5) * S, d0 = frand(-1, 1) * lane * 0.6
                    for j in 0..<4 { addItem(.coin, s0 + Float(j) * 0.13 * S, d0, temp: true) }
                case let ty: addItem(ty, ahead + frand(0.6, 1.6) * S, frand(-1, 1) * lane * 0.85, temp: true)
                }
            }
            if survRepair <= 0 && P.health < 85 { survRepair = 12; addItem(.repair, P.s + 2.5 * T.S, frand(-1, 1) * T.laneMax * 0.6, temp: true) }
            if P.health <= 0 { endRace("wreck") }
        default: break
        }
    }

    private func ghostUpdate(_ dt: Float) {
        recT += dt
        if state == .go && recT >= 1.0 / 30.0 {
            recT = 0
            rec.append(GhostSample(t: clock - P.lastLapAt, x: P.x, z: P.z, u: T.u(P.s), a: P.yaw + P.slipVis, h: P.airH))
        }
        guard hasGhost, let g = T.ghost, state == .go, g.rec.count > 2 else { ghostPose.visible = false; return }
        let tg = clock - P.lastLapAt
        while ghostIdx < g.rec.count - 2 && g.rec[ghostIdx + 1].t <= tg { ghostIdx += 1 }
        let a = g.rec[ghostIdx], b = g.rec[ghostIdx + 1]
        if tg > g.rec[g.rec.count - 1].t { ghostPose.visible = false; return }
        let k = clampf((tg - a.t) / max(1e-3, b.t - a.t), 0, 1)
        let da = wrapAngle(b.a - a.a)
        ghostPose = (V3(a.x + (b.x - a.x) * k, 0.0026 + a.u * LAYER + a.h, a.z + (b.z - a.z) * k), a.a + da * k, true)
    }

    func endRace(_ reason: String) {
        if state == .done { return }
        state = .done; doneT = 0; endReason = reason; resultsReady = false
        let good = reason == "finish" && (mode != .race || positionOf(P) == 1)
        if good {
            hooks.sfx(.win)
            hooks.burst(.confetti, T.world(P.s, 0).pos, 90)
        } else { hooks.sfx(reason == "finish" ? .cp : .lose) }
        hooks.center(["finish": "FINISH", "elim": "OUT", "time": "TIME UP"][reason] ?? "WRECKED")
    }

    // MARK: pose + effects
    func pose(_ c: Car, _ dt: Float) {
        c.y = 0.0024 + T.u(c.s) * LAYER + c.airH
        let want: Float = c.drift ? c.steer * 0.55 : c.slip * (c.steer >= 0 ? 1 : -1) * 0.3
        c.slipVis += (want - c.slipVis) * min(1, dt * 6)
        let spin: Float = c.spinT > 0 ? (1 - c.spinT / 0.8) * 2 * .pi : 0
        c.yawW = c.yaw + c.slipVis + spin
        let latA = c.steer * c.v * abs(c.v) / (T.carLen * RMIN) / T.gripA
        c.roll += (clampf(latA * 0.08, -0.12, 0.12) - c.roll) * min(1, dt * 6)
        c.wheelSpin += c.v * dt / (0.11 * T.carLen)
    }

    private func carFx(_ c: Car, _ dt: Float) {
        let cl = T.carLen, cy = cos(c.yawW), sy = sin(c.yawW)
        func wheel(_ lx: Float, _ lz: Float) -> V3 { V3(c.x + lx * cy + lz * sy, c.y, c.z - lx * sy + lz * cy) }
        let rw0 = wheel(-0.25 * cl, -0.31 * cl), rw1 = wheel(0.25 * cl, -0.31 * cl)
        let sliding = c.air <= 0 && (c.drift || c.slip > 0.25 || c.spinT > 0)
        if sliding {
            if let (a0, a1) = c.lastSkid { hooks.skid(a0, rw0, cl * 0.09); hooks.skid(a1, rw1, cl * 0.09) }
            c.lastSkid = (rw0, rw1)
            if Float.random(in: 0...1) < dt * 40 { hooks.burst(.smoke, Bool.random() ? rw0 : rw1, 1) }
        } else { c.lastSkid = nil }
        if c.offTrack && c.air <= 0 && abs(c.v) > 0.12 * T.maxSpeed && Float.random(in: 0...1) < dt * 30 { hooks.burst(.dust, Bool.random() ? rw0 : rw1, 1) }
        if c.boostT > 0 && Float.random(in: 0...1) < dt * 50 { hooks.burst(.flame, wheel(0, -0.52 * cl), 1) }
        else if c.isPlayer && abs(c.v) < 0.3 * T.maxSpeed && Float.random(in: 0...1) < dt * 6 { hooks.burst(.exhaust, wheel(0.12 * cl, -0.52 * cl), 1) }
    }

    // MARK: results
    func medal(for best: Float) -> Medal {
        let r = T.refLap
        return best <= r * 1.12 ? .gold : best <= r * 1.3 ? .silver : best <= r * 1.55 ? .bronze : .none
    }

    func results(totalCoins: Int) -> ResultsData {
        var rows: [ResultRow] = []
        var title = "Finished", medal = Medal.none, sub = ""
        switch mode {
        case .tt:
            let best = P.lapTimes.min()
            let m = best.map { self.medal(for: $0) } ?? .none
            medal = m
            title = m == .none ? "No medal" : "\(m.rawValue.capitalized) medal!"
            for (i, lt) in P.lapTimes.enumerated() { rows.append(ResultRow(label: "Lap \(i + 1)", value: fmtTime(lt), me: lt == best)) }
            rows.append(ResultRow(label: "Total", value: fmtTime(P.lapTimes.reduce(0, +)), me: false))
            rows.append(ResultRow(label: "Gold / Silver / Bronze", value: "\(fmtTime(T.refLap * 1.12)) / \(fmtTime(T.refLap * 1.3)) / \(fmtTime(T.refLap * 1.55))", me: false))
            if let b = best, b < (T.records["tt"] ?? .infinity) { T.records["tt"] = b; sub = "New best lap on this track!" }
        case .race:
            let pos = positionOf(P)
            if endReason == "elim" { title = "Eliminated"; sub = "Knocked out after lap \(P.laps)." }
            else {
                title = pos == 1 ? "You win! 🏆" : ["", "1st", "2nd", "3rd", "4th"][pos] + " place"
                medal = pos == 1 ? .gold : pos == 2 ? .silver : .bronze
                if Float(pos) < (T.records["race"] ?? 99) { T.records["race"] = Float(pos) }
            }
            for c in cars.sorted(by: { positionOf($0) < positionOf($1) }) {
                rows.append(ResultRow(label: "\(positionOf(c)). \(c.name)", value: c.out ? "OUT" : c.finished ? fmtTime(c.finishAt) : "lap \(c.laps + 1)", me: c.isPlayer))
            }
        case .cp:
            let n = cp?.passed ?? 0
            title = "\(n) checkpoints"; medal = n >= 8 ? .gold : n >= 5 ? .silver : .bronze
            rows.append(ResultRow(label: "Time survived", value: fmtTime(clock), me: false))
            rows.append(ResultRow(label: "Laps", value: "\(n / (cp?.n ?? 4))", me: false))
            if Float(n) > (T.records["cp"] ?? -1) { T.records["cp"] = Float(n); sub = "New record on this track!" }
        case .surv:
            title = String(format: "%.1f m", P.s); medal = P.s > 3 * T.L ? .gold : P.s > 1.5 * T.L ? .silver : .bronze
            rows.append(ResultRow(label: "Time survived", value: fmtTime(clock), me: false))
            rows.append(ResultRow(label: "Laps", value: String(format: "%.1f", P.s / T.L), me: false))
            if P.s > (T.records["surv"] ?? -1) { T.records["surv"] = P.s; sub = "New record on this track!" }
        case .drag: break
        }
        rows.append(ResultRow(label: "Coins", value: "+\(coins)  (total \(totalCoins))", me: false))
        if autoUsed || auto { sub += (sub.isEmpty ? "" : " ") + "(auto-drive was used)" }
        return ResultsData(title: title, medal: medal, sub: sub, rows: rows, coins: coins)
    }
}
