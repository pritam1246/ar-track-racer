import Foundation
import simd

final class DragCar {
    var x: Float, z: Float
    var v: Float = 0, rpm: Float = 0.12
    var gear = 0
    var finished = false, launched = false, limiter = false
    var time: Float = .infinity
    var stun: Float = 0, wait: Float = 0, react: Float = 0
    var shifts: [String] = []
    let isPlayer: Bool
    var shiftAt: Float = frand(0.82, 0.92)
    var wheelSpin: Float = 0, pitch: Float = 0
    let color: V3
    init(x: Float, z: Float, player: Bool, color: V3) { self.x = x; self.z = z; isPlayer = player; self.color = color }
}

/// Straight-line drag race: start-light tree, reaction time, launch, gear shifts.
@MainActor final class DragSession {
    enum State { case tree, go, done }
    static let S: Float = 0.55
    let S = DragSession.S
    let len: Float = 2.6
    var W: Float { 0.7 * S }
    var carLen: Float { 0.32 * S }
    var vmax: Float { 3.0 * S }
    let GT: [Float] = [0.3, 0.5, 0.68, 0.85, 1.0]
    let REV: [Float] = [1.7, 1.1, 0.8, 0.6, 0.45]

    var hooks: Hooks
    var state = State.tree
    var t: Float = 0, goT: Float = 0, greenAt: Float = 2.3 + frand(0, 0.7)
    var lit = 0
    var jump = false
    var reaction: Float? = nil
    var doneT: Float = 0
    var resultsReady = false
    let P: DragCar, A: DragCar

    init(hooks: Hooks) {
        self.hooks = hooks
        let S = DragSession.S, W = 0.7 * S, cl = 0.32 * S
        P = DragCar(x: -W / 4, z: -cl * 0.6, player: true, color: V3(0.88, 0.11, 0.16))
        A = DragCar(x: W / 4, z: -cl * 0.6, player: false, color: V3(0.17, 0.48, 1))
        A.react = frand(0.18, 0.34)
    }

    func shift(_ c: DragCar) {
        guard c.launched, !c.finished, c.gear < 4 else { return }
        let r = c.rpm
        let q = r >= 0.78 && r <= 0.94 ? "perfect" : r > 0.94 ? "late" : r < 0.62 ? "early" : "good"
        c.gear += 1; c.shifts.append(q)
        if q == "perfect" { c.v *= 1.05 }
        if q == "early" { c.stun = 0.25 }
        if q == "late" { c.v *= 0.93; c.stun = 0.12 }
        c.rpm = clampf(c.v / (GT[c.gear] * vmax), 0.1, 1)
        if c.isPlayer {
            hooks.sfx(.shift); hooks.haptic(.light)
            hooks.toast(["perfect": "PERFECT SHIFT!", "late": "Late shift", "early": "Too early!"][q] ?? "Good shift")
        }
    }

    func update(dt: Float, gasHeld: Bool) {
        t += dt
        if state == .tree {
            let newLit = t > greenAt ? 4 : min(3, Int(max(0, t - 0.8) / 0.5) + (t > 0.8 ? 1 : 0))
            if newLit != lit { lit = newLit; if lit > 0 && lit < 4 { hooks.sfx(.beep) } }
            if !jump && gasHeld && t > 0.6 && lit < 4 { jump = true; hooks.toast("JUMP START! -0.6s"); hooks.haptic(.error) }
            if lit == 4 {
                state = .go; goT = t; hooks.sfx(.go); hooks.haptic(.medium)
                P.launched = true; A.launched = true
                if jump { P.stun = 0.6 }
                A.wait = A.react
            }
        }
        guard state != .tree else { return }
        let rt = t - goT
        if reaction == nil && gasHeld && !jump {
            reaction = rt
            if rt < 0.22 { P.v += 0.25 * vmax; hooks.toast("PERFECT LAUNCH!"); hooks.sfx(.turbo) }
        }
        for c in [P, A] {
            var gas: Bool
            if c.isPlayer { gas = gasHeld && state == .go }
            else {
                if c.wait > 0 { c.wait -= dt; gas = false } else { gas = true }
                if c.rpm >= c.shiftAt && c.gear < 4 { shift(c); c.shiftAt = Float.random(in: 0...1) < 0.15 ? frand(0.95, 0.99) : frand(0.8, 0.93) }
            }
            if c.finished { gas = false }
            if c.stun > 0 { c.stun -= dt; gas = false }
            let top = GT[c.gear] * vmax
            if gas {
                c.rpm += dt * REV[c.gear] * (1 - 0.25 * c.rpm)
                if c.rpm >= 1 { c.rpm = 0.975 + frand(0, 0.02); c.limiter = true } else { c.limiter = false }
                if c.limiter { c.v *= 1 - 0.5 * dt }
                else { c.v = max(c.v, c.rpm * top); c.v += (c.rpm * top - c.v) * min(1, dt * 4) }
            } else {
                c.v = max(0, c.v - vmax * (c.finished ? 0.8 : 0.25) * dt)
                c.rpm = clampf(c.v / top, 0.12, 1)
            }
            c.z += c.v * dt
            c.wheelSpin += c.v * dt / (0.11 * carLen)
            c.pitch = gas ? -clampf(0.06 - Float(c.gear) * 0.012, 0, 0.06) : 0
            if !c.finished && c.z >= len {
                c.finished = true
                c.time = t - goT + (c.isPlayer && jump ? 0.6 : 0)
                if c.isPlayer { hooks.sfx(A.finished ? .lose : .win) }
            }
            if gas && c.gear < 2 && Float.random(in: 0...1) < dt * 30 { hooks.burst(.smoke, V3(c.x, 0.003, c.z - carLen * 0.4), 1) }
        }
        if state == .go && P.finished && (A.finished || t - goT > P.time + 3) { state = .done; doneT = 0 }
        if state == .done { doneT += dt; if doneT > 1.2 && !resultsReady { resultsReady = true } }
    }

    func results() -> ResultsData {
        let win = P.time < A.time
        let perfect = P.shifts.filter { $0 == "perfect" }.count
        return ResultsData(title: win ? "You win! 🏆" : "You lose", medal: win ? .gold : .none,
                           sub: jump ? "Jump start: +0.6 s penalty." : "",
                           rows: [ResultRow(label: "Your time", value: fmtTime(P.time), me: true),
                                  ResultRow(label: "Rival time", value: A.time.isFinite ? fmtTime(A.time) : "—", me: false),
                                  ResultRow(label: "Reaction", value: reaction.map { String(format: "%.3f s", $0) } ?? "—", me: false),
                                  ResultRow(label: "Perfect shifts", value: "\(perfect) / 4", me: false)],
                           coins: 0)
    }
}
