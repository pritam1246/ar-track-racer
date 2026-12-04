import Foundation
import simd

/// Tightest turning radius, in car lengths.
let RMIN: Float = 0.45

struct Controls {
    var throttle: Float = 0
    var brake = false
    var steer: Float = 0          // + = left
    var noDrift = true
    static let none = Controls()
}

enum CarEvent { case crash(Float), scrape, miniturbo(Float), land, reset }

final class Car {
    // where the car is
    var s: Float = 0, d: Float = 0, x: Float = 0, z: Float = 0, yaw: Float = 0, tyaw: Float = 0
    var idx = 0
    var along: Float = 0, k: Float = 0, psi: Float = 0
    // how it moves
    var v: Float = 0, steer: Float = 0
    var boostT: Float = 0, spinT: Float = 0, oilT: Float = 0, stunT: Float = 0
    var air: Float = 0, airLen: Float = 1, airPeak: Float = 0, airH: Float = 0
    var drift = false
    var driftT: Float = 0, slip: Float = 0, slipVis: Float = 0, roll: Float = 0, pitch: Float = 0
    var curb = false, offTrack = false
    var lostT: Float = 0
    var hitCool: Float = 0
    var health: Float = 100
    var events: [CarEvent] = []
    var topMul: Float = 1, lane: Float = 0
    // race
    var laps = 0
    var lastLapAt: Float = 0
    var lapTimes: [Float] = []
    var out = false, finished = false
    var finishAt: Float = 0
    var slipstream = false
    var skill: Float = 1, wait: Float = 0
    var isPlayer = false, isGhost = false
    var name = ""
    var color = V3(0.88, 0.11, 0.16)
    // pose for rendering
    var yawW: Float = 0, y: Float = 0, wheelSpin: Float = 0
    var visible = true
    var hideIn: Float = 0
    var lastSkid: (V3, V3)?
}

/// The car has a real position + heading on the floor, like an RC car. It does NOT follow the
/// track by itself. The track only tells us progress (s), offset (d) and where the barriers are.
enum Physics {
    static func place(_ c: Car, _ T: Track, s: Float, d: Float) {
        let sm = T.sample(s)
        let p = sm.p + V2(-sm.t.y, sm.t.x) * d
        c.x = p.x; c.z = p.y; c.yaw = sm.yaw; c.tyaw = sm.yaw
        c.s = s; c.d = d; c.psi = 0; c.k = sm.k; c.idx = sm.i
        c.along = simd_dot(V2(c.x, c.z) - T.frames[c.idx].p, T.frames[c.idx].t)
    }

    /// move sideways to a new offset, keeping progress and heading
    static func shift(_ c: Car, _ T: Track, _ nd: Float) {
        let f = T.frames[c.idx]
        c.x += f.r.x * (nd - c.d); c.z += f.r.y * (nd - c.d); c.d = nd
    }

    /// find where the car is relative to the track (only searches near the last position,
    /// so overlapping parts of a track are never confused)
    static func project(_ c: Car, _ T: Track) {
        let N = T.N
        let W = Int(ceil((abs(c.v) * 0.06 + 0.08) / T.ds)) + 2
        let q = V2(c.x, c.z)
        var best = Float.infinity, bi = c.idx
        for j in -W...W {
            let i = ((c.idx + j) % N + N) % N
            let dd = simd_length_squared(T.frames[i].p - q)
            if dd < best { best = dd; bi = i }
        }
        let f = T.frames[bi]
        let rel = q - f.p
        let along = simd_dot(rel, f.t)
        var di = bi - c.idx
        di = ((di + N / 2) % N + N) % N - N / 2
        c.s += Float(di) * T.ds + (along - c.along)
        c.idx = bi; c.along = along
        c.d = simd_dot(rel, f.r); c.k = f.k
        c.tyaw = atan2(f.t.x, f.t.y); c.psi = wrapAngle(c.yaw - c.tyaw)
    }

    static func step(_ c: Car, _ ctl: Controls, _ dt: Float, _ T: Track) {
        let max0 = T.maxSpeed
        let top = max0 * c.topMul * (c.boostT > 0 ? 1.5 : 1) * (c.slipstream ? 1.12 : 1)
        var throttle = ctl.throttle, steerIn = ctl.steer
        let brake = ctl.brake
        if c.stunT > 0 { c.stunT -= dt; throttle = 0 }
        if c.spinT > 0 { steerIn = 0 }
        let wasDrift = c.drift
        c.drift = !ctl.noDrift && brake && c.air <= 0 && c.v > 0.45 * max0 && abs(c.steer) > 0.25

        if brake && c.boostT > 0 { c.boostT = 0 }          // braking always cancels a boost (no walls to stop you!)
        // gas / brake / drift / reverse
        if c.boostT > 0 { c.v += max0 * 2.4 * dt; c.boostT -= dt }
        else if c.drift { c.v -= max0 * 0.22 * dt }
        else if brake { c.v += (c.v > 0.03 ? -max0 * 1.9 : -max0 * 0.8) * dt }      // brake, then reverse once stopped
        else if throttle > 0 { c.v += (c.v < 0 ? max0 * 2.2 : max0 * 1.05 * throttle) * dt }
        else { c.v = c.v > 0 ? max(0, c.v - max0 * 0.35 * dt) : min(0, c.v + max0 * 0.35 * dt) }
        if c.v > top { c.v = max(top, c.v - max0 * 1.6 * dt) }
        if c.v < -max0 * 0.35 { c.v = -max0 * 0.35 }
        let pitchT = clampf(-(throttle - (brake ? 1 : 0)) * 0.035, -0.05, 0.05)
        c.pitch += (pitchT - c.pitch) * min(1, dt * 5)

        // drift -> mini-turbo
        if c.drift { c.driftT += dt * (c.v / max0) }
        else if wasDrift {
            if c.driftT > 0.45 {
                c.boostT = max(c.boostT, min(1.3, 0.35 + c.driftT * 0.55))
                c.events.append(.miniturbo(c.driftT))
            }
            c.driftT = 0
        }

        // steering, limited by tyre grip (reversing steers the "wrong" way, like a real car)
        c.steer += (steerIn - c.steer) * min(1, dt * 9)
        let av = max(abs(c.v), 0.02)
        let want = c.steer * c.v / (T.carLen * RMIN)
        let grip = T.gripA * (c.drift ? 1.55 : 1) * (c.oilT > 0 ? 0.2 : 1)
        let maxYaw = grip / av
        c.slip = c.v > 0.3 * max0 ? clampf((abs(want) - maxYaw) / maxYaw, 0, 1) : 0
        var yawRate = clampf(want, -maxYaw, maxYaw)
        if c.air > 0 || c.spinT > 0 { yawRate = 0 }
        if c.oilT > 0 { c.oilT -= dt }

        // move in the real world
        c.yaw += yawRate * dt
        let fx = sin(c.yaw), fz = cos(c.yaw)
        c.x += fx * c.v * dt; c.z += fz * c.v * dt
        project(c, T)

        // jump
        if c.air > 0 {
            c.air -= abs(c.v) * dt
            let ph = 1 - max(0, c.air) / c.airLen
            c.airH = 4 * c.airPeak * ph * (1 - ph)
            if c.air <= 0 { c.airH = 0; c.events.append(.land) }
        }

        // NO walls: the car may leave the track. Curbs rumble; off the track is "grass" (slow + draggy).
        // Wander far away and the car is put back on the track after a moment.
        let half = T.carW * 0.5, edge = T.w / 2 + T.cw, ad = abs(c.d)
        c.curb = ad > T.w / 2 - half * 0.6 && ad <= edge + half * 0.5
        c.offTrack = ad > edge + half * 0.5
        if c.air <= 0 {
            if c.curb { c.v -= c.v * 0.5 * dt }
            if c.offTrack {
                let lim = max0 * 0.45                                   // grass top speed
                if c.v > lim { c.v = max(lim, c.v - max0 * 1.4 * dt) }
                if c.v < -lim { c.v = min(-lim, c.v + max0 * 1.4 * dt) }
                c.v -= c.v * 0.6 * dt                                   // extra rolling drag on grass
            }
        }
        let lost = ad > edge + max(0.6 * T.S, 3 * T.w)
        c.lostT = lost ? c.lostT + dt : 0
        if c.lostT > 1.5 {                                              // too far away: back onto the track
            c.lostT = 0
            let keepS = c.s
            place(c, T, s: keepS, d: 0); c.s = keepS; c.v = 0; c.boostT = 0
            c.events.append(.reset)
        }
        if c.hitCool > 0 { c.hitCool -= dt }
        if c.spinT > 0 { c.spinT -= dt }
    }

    /// AI driver: pure-pursuit steering toward a racing line that cuts to the inside of corners,
    /// speed from the pre-computed ideal speed line, and lane changes to dodge hazards.
    static func ai(_ c: Car, skill: Float, _ T: Track, items: [Item]?) -> Controls {
        let look = max(T.carLen * 2.2, abs(c.v) * 0.35)
        let ka = T.sample(c.s + look * 1.3).k
        let cut = clampf(abs(ka) * T.w * 0.4, 0, 1)
        var target = c.lane * (1 - cut) - (ka >= 0 ? 1 : -1) * T.laneMax * 0.85 * cut
        if let items {
            for it in items where it.active && it.hazard {
                let ds = T.wrapS(it.s - c.s)
                if ds > 0 && ds < look * 2.4 && abs(it.d - target) < it.r + T.carW * 0.75 {
                    target = it.d >= 0 ? it.d - it.r - T.carW * 0.8 : it.d + it.r + T.carW * 0.8
                }
            }
        }
        target = clampf(target, -T.laneMax, T.laneMax)
        let la = max(T.carLen * 1.4, abs(c.v) * 0.28)
        let aim = T.world(c.s + la, target).pos
        let dx = aim.x - c.x, dz = aim.z - c.z
        let dist = max(1e-3, sqrtf(dx * dx + dz * dz))
        let ang = wrapAngle(atan2(dx, dz) - c.yaw)
        let steer = clampf(2 * sin(ang) / dist * T.carLen * RMIN * 1.15, -1, 1)
        var vt = T.vlineAt(c.s + T.carLen * 0.6) * skill
        if abs(ang) > 0.3 { vt *= clampf(1.25 - abs(ang), 0.35, 1) }
        return Controls(throttle: c.v < vt ? 1 : 0, brake: c.v > vt * 1.08, steer: steer, noDrift: true)
    }

    /// Off-screen lap by the AI: used to set the medal times for this exact track.
    static func simulateRefLap(_ T: Track) -> Float {
        let c = Car()
        place(c, T, s: -T.carLen * 0.8, d: 0)
        let dt: Float = 1.0 / 60.0
        var t: Float = 0, t1: Float = 0
        for _ in 0..<(60 * 180) {
            c.events.removeAll(keepingCapacity: true)
            step(c, ai(c, skill: 1, T, items: nil), dt, T)
            t += dt
            if t1 == 0 && c.s >= T.L { t1 = t }
            if t1 > 0 && c.s >= 2 * T.L { return t - t1 }
        }
        return T.L / (T.maxSpeed * 0.6)
    }
}
