import Foundation
import simd

/// Height added per metre of track so later sections draw on top where a track overlaps itself.
let LAYER: Float = 4e-5

struct Frame { var p: V2; var t: V2; var r: V2; var s: Float; var k: Float }   // r = right-hand side, k > 0 = turning left
struct TrackSample { var p: V2; var t: V2; var k: Float; var yaw: Float; var i: Int; var u: Float }
struct Straight { var s0: Float; var s1: Float; var len: Float }
struct Corner { var s: Float; var k: Float }
struct Mark { var s: Float; var d: Float; var r: Float }
struct GhostSample { var t: Float; var x: Float; var z: Float; var u: Float; var a: Float; var h: Float }
struct GhostLap { var time: Float; var rec: [GhostSample] }

/// Geometry helpers that turn a hand-traced loop into a clean track.
enum TrackMath {
    static let spacing: Float = 0.06

    static func resample(_ pts: [V2], spacing: Float = spacing) -> [V2] {
        let c = ClosedCurve(pts)
        let n = max(24, Int((c.length / spacing).rounded()))
        var sp = c.spacedPoints(n)
        sp.removeLast()
        return sp
    }

    static func smoothPass(_ sp: [V2], k: Float = 0.5) -> [V2] {
        let n = sp.count
        return (0..<n).map { i in
            let a = sp[(i - 1 + n) % n], p = sp[i], b = sp[(i + 1) % n]
            return p + ((a + b) * 0.5 - p) * k
        }
    }

    static func radiusAt(_ sp: [V2], _ i: Int, _ win: Int) -> Float {
        let n = sp.count
        let a = sp[((i - win) % n + n) % n], p = sp[i], b = sp[(i + win) % n]
        let ab = simd_length(b - a), ap = simd_length(p - a), pb = simd_length(b - p)
        let cr = abs(cross2(p - a, b - a))
        return cr < 1e-9 ? .infinity : (ab * ap * pb) / (2 * cr)
    }

    /// Remove the "hook" where the trace overshoots or misses the start point.
    static func closeLoop(_ input: [V2]) -> [V2] {
        let n = input.count
        if n < 10 { return input }
        var best = n - 1, bd = Float.infinity
        for i in Int(Float(n) * 0.6)..<n {
            let d = simd_distance(input[i], input[0])
            if d < bd { bd = d; best = i }
        }
        let pts = Array(input[0...best])
        let m = pts.count, end = pts[m - 1]
        var first = 0, fd = simd_distance(pts[0], end)
        let lim = Int(Float(m) * 0.15)
        if lim > 1 {
            for i in 1..<lim {
                let d = simd_distance(pts[i], end)
                if d < fd { fd = d; first = i }
            }
        }
        return Array(pts[first...])
    }

    /// Start/finish goes in the middle of the longest straight.
    static func rotateToStraightest(_ sp: [V2]) -> [V2] {
        let n = sp.count, win = max(2, Int((0.15 / spacing).rounded()))
        let curvy = (0..<n).map { radiusAt(sp, $0, win) < 0.8 }
        if !curvy.contains(true) { return sp }
        var dist = [Int](repeating: Int.max, count: n)
        var d = Int.max / 2
        for k in 0..<(2 * n) { let i = k % n; d = curvy[i] ? 0 : d + 1; dist[i] = min(dist[i], d) }
        d = Int.max / 2
        for k in stride(from: 2 * n - 1, through: 0, by: -1) { let i = k % n; d = curvy[i] ? 0 : d + 1; dist[i] = min(dist[i], d) }
        var best = 0
        for i in 1..<n where dist[i] > dist[best] { best = i }
        return Array(sp[best...] + sp[..<best])
    }

    static func segInt(_ a: V2, _ b: V2, _ c: V2, _ d: V2) -> V2? {
        let r1 = b - a, r2 = d - c
        let den = cross2(r1, r2)
        if abs(den) < 1e-12 { return nil }
        let t = cross2(c - a, r2) / den, u = cross2(c - a, r1) / den
        return (t >= 0 && t <= 1 && u >= 0 && u <= 1) ? a + r1 * t : nil
    }

    /// One road edge as an offset of the centre line. On the inside of a corner tighter than the
    /// road is wide, the offset would loop backwards; such folds are collapsed to a clean apex.
    static func edgeLine(_ frames: [Frame], _ off: Float) -> [V2] {
        let n = frames.count
        var E = frames.map { $0.p + $0.r * off }
        let ds = frames[1].s - frames[0].s
        let W = Int(ceil((2.5 * abs(off) + 0.05) / ds)), lim = abs(off) * 0.97
        var bad = [Bool](repeating: false, count: n)
        for j in 0..<n {
            for q in max(0, j - W)...min(n - 1, j + W) where simd_length_squared(E[j] - frames[q].p) < lim * lim {
                bad[j] = true; break
            }
            if j < n - 1 && simd_dot(E[j + 1] - E[j], frames[j].t) < 0 { bad[j] = true; bad[j + 1] = true }
        }
        var i = 0
        while i < n - 1 {
            if !bad[i] { i += 1; continue }
            let a = i
            while i < n - 1 && bad[i] { i += 1 }
            let b = i
            var X: V2? = nil, k0 = a, m0 = b
            var grow = 0
            while grow < 160 && X == nil {
                var ka = 0
                while ka <= grow && X == nil {
                    let k = a - ka, m = b + (grow - ka)
                    if k >= 1 && m <= n - 2, let hit = segInt(E[k - 1], E[k], E[m], E[m + 1]) { X = hit; k0 = k; m0 = m }
                    ka += 1
                }
                grow += 1
            }
            let P = X ?? (E[a] + E[b]) * 0.5
            for j in k0...m0 { E[j] = P }
            i = max(i, m0 + 1)
        }
        return E
    }
}

/// A finished circuit: centre line frames, road edges, analysis for the AI and item placement.
final class Track {
    let frames: [Frame]
    let N: Int
    let L, S, ds, w, cw, carLen, carW, maxSpeed, gripA, laneMax: Float
    let edgeLo, edgeL, edgeR, edgeRo: [V2]
    let straights: [Straight]
    let corners: [Corner]
    let vline: [Float]
    let center: V2
    let ext: Float
    let decorCones: [V2]
    var refLap: Float = 10
    var revealed = false
    var ghost: GhostLap?
    var records: [String: Float] = [:]
    var marks: [Mark] = []

    var name: String?

    /// widthMul > 1 makes a wider road (used by "Play without AR")
    static func build(_ raw: [V2], widthMul: Float = 1) -> Track? {
        guard let t = Track(raw: raw, widthMul: widthMul) else { return nil }
        t.refLap = Physics.simulateRefLap(t)
        return t
    }

    private init?(raw: [V2], widthMul: Float) {
        var pts: [V2] = []
        for p in raw { if let l = pts.last, simd_distance(p, l) <= 0.03 { continue }; pts.append(p) }
        pts = TrackMath.closeLoop(pts)
        if pts.count > 4, simd_distance(pts[0], pts[pts.count - 1]) < 0.05 { pts.removeLast() }
        guard pts.count >= 3 else { return nil }
        var sp = TrackMath.resample(pts)
        for _ in 0..<2 { sp = TrackMath.smoothPass(sp) }
        sp = TrackMath.rotateToStraightest(sp)

        let curve = ClosedCurve(sp)
        let L = curve.length
        guard L >= 0.8 else { return nil }
        let S = clampf(L / 9, 0.25, 1)
        let w = 0.5 * S * widthMul, cw = 0.07 * S, carLen = 0.32 * S, carW = 0.46 * carLen
        let N = min(4000, max(300, Int(ceil(L / 0.015))))
        let ds = L / Float(N)

        var frames: [Frame] = []
        frames.reserveCapacity(N + 1)
        var lo = V2(repeating: .infinity), hi = V2(repeating: -.infinity)
        for i in 0...N {
            let u = min(Float(i) / Float(N), 1)
            let p = curve.point(u: u), t = curve.tangent(u: u)
            lo = simd_min(lo, p); hi = simd_max(hi, p)
            frames.append(Frame(p: p, t: t, r: V2(-t.y, t.x), s: Float(i) * ds, k: 0))
        }
        let kw = 3
        for i in 0...N {
            let a = frames[(i - kw + N) % N].t, b = frames[(i + kw) % N].t
            let d = wrapAngle(atan2(b.x, b.y) - atan2(a.x, a.y))
            frames[i].k = d / (2 * Float(kw) * ds)
        }

        var eLo = TrackMath.edgeLine(frames, -w / 2 - cw), eL = TrackMath.edgeLine(frames, -w / 2)
        var eR = TrackMath.edgeLine(frames, w / 2), eRo = TrackMath.edgeLine(frames, w / 2 + cw)
        for i in 0...N {
            let f = frames[i]
            func lat(_ e: V2) -> Float { simd_dot(e - f.p, f.r) }
            if lat(eLo[i]) > lat(eL[i]) { eLo[i] = eL[i] }
            if lat(eRo[i]) < lat(eR[i]) { eRo[i] = eR[i] }
            if lat(eL[i]) > lat(eR[i]) { let m = (eL[i] + eR[i]) * 0.5; eL[i] = m; eR[i] = m }
        }

        // decorative cones just outside the track
        var cones: [V2] = []
        let nCones = max(6, Int((L / (0.9 * S)).rounded())), clear = w / 2 + cw + 0.035 * S
        for k in 1..<nCones {
            let f = frames[Int((Float(k) / Float(nCones) * Float(N)).rounded())]
            if f.s < 0.6 * S || L - f.s < 0.4 * S { continue }
            let pos = f.p + f.r * (Float(k % 2 == 1 ? 1 : -1) * (clear + 0.02 * S))
            var ok = true
            for j in stride(from: 0, to: N, by: 4) where simd_distance(frames[j].p, pos) < clear { ok = false; break }
            if ok { cones.append(pos) }
        }

        // straights, corners and the ideal speed line for the AI
        let maxSpeed = 2.2 * S, gripA = 2.0 * S
        var straights: [Straight] = []
        var run = -1
        for i in 0...N {
            let st = i < N && abs(frames[i].k) < 1.5 / S
            if st && run < 0 { run = i }
            if !st && run >= 0 {
                let len = Float(i - run) * ds
                if len > 0.7 * S { straights.append(Straight(s0: Float(run) * ds, s1: Float(i) * ds, len: len)) }
                run = -1
            }
        }
        straights.sort { $0.len > $1.len }
        var corners: [Corner] = []
        for i in 1..<N {
            let k = abs(frames[i].k)
            if k > 2.2 / S && k >= abs(frames[i - 1].k) && k >= abs(frames[i + 1].k) {
                let s = Float(i) * ds
                if corners.isEmpty || s - corners[corners.count - 1].s > 0.5 * S { corners.append(Corner(s: s, k: frames[i].k)) }
            }
        }
        var vline = [Float](repeating: 0, count: N + 1)
        for i in 0...N {
            let R = max(1 / max(abs(frames[i].k), 1e-4), carLen * 0.62)
            vline[i] = min(maxSpeed, sqrtf(gripA * 0.8 * R))
        }
        let dec = maxSpeed * 1.3
        for _ in 0..<2 {
            vline[N] = min(vline[N], vline[0])
            for i in stride(from: N - 1, through: 0, by: -1) { vline[i] = min(vline[i], sqrtf(vline[i + 1] * vline[i + 1] + 2 * dec * ds)) }
            vline[N] = vline[0]
        }

        self.frames = frames; self.N = N; self.L = L; self.S = S; self.ds = ds
        self.w = w; self.cw = cw; self.carLen = carLen; self.carW = carW
        self.maxSpeed = maxSpeed; self.gripA = gripA; self.laneMax = w / 2 - carW * 0.5 - 0.01 * S
        self.edgeLo = eLo; self.edgeL = eL; self.edgeR = eR; self.edgeRo = eRo
        self.straights = straights; self.corners = corners; self.vline = vline
        self.center = (lo + hi) * 0.5
        self.ext = max(hi.x - lo.x, hi.y - lo.y) / 2 + w + 0.3 * S
        self.decorCones = cones
    }

    func u(_ s: Float) -> Float { var u = s.truncatingRemainder(dividingBy: L); if u < 0 { u += L }; return u }
    func wrapS(_ x: Float) -> Float {
        var y = (x + L / 2).truncatingRemainder(dividingBy: L)
        if y < 0 { y += L }
        return y - L / 2
    }
    func sample(_ s: Float) -> TrackSample {
        let uu = u(s)
        let f = uu / L * Float(N)
        var i = Int(f); if i >= N { i = N - 1 }
        let a = f - Float(i)
        let A = frames[i], B = frames[i + 1]
        let p = A.p + (B.p - A.p) * a
        var t = A.t + (B.t - A.t) * a
        let n = simd_length(t); t = n > 0 ? t / n : A.t
        return TrackSample(p: p, t: t, k: A.k + (B.k - A.k) * a, yaw: atan2(t.x, t.y), i: i, u: uu)
    }
    /// track coordinates (s along, d sideways, + = right) -> local 3-D position + heading
    func world(_ s: Float, _ d: Float) -> (pos: V3, yaw: Float) {
        let sm = sample(s)
        let p = sm.p + V2(-sm.t.y, sm.t.x) * d
        return (V3(p.x, sm.u * LAYER, p.y), sm.yaw)
    }
    func vlineAt(_ s: Float) -> Float { vline[min(N, Int((u(s) / L * Float(N)).rounded()))] }
    func nearest(_ x: Float, _ z: Float) -> (s: Float, d: Float) {
        var best = Float.infinity, bi = 0
        let q = V2(x, z)
        for i in 0..<N { let dd = simd_length_squared(frames[i].p - q); if dd < best { best = dd; bi = i } }
        let f = frames[bi]
        return (f.s, simd_dot(q - f.p, f.r))
    }
}
