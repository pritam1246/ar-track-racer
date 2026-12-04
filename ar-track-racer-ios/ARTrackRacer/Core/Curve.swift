import Foundation
import simd

/// 2-D point on the floor: x = world x, y = world z.
typealias V2 = SIMD2<Float>
typealias V3 = SIMD3<Float>

@inline(__always) func cross2(_ a: V2, _ b: V2) -> Float { a.x * b.y - a.y * b.x }
@inline(__always) func clampf(_ x: Float, _ a: Float, _ b: Float) -> Float { min(b, max(a, x)) }
@inline(__always) func wrapAngle(_ a: Float) -> Float { atan2(sin(a), cos(a)) }
@inline(__always) func frand(_ a: Float, _ b: Float) -> Float { Float.random(in: a...b) }
func fmtTime(_ s: Float) -> String {
    if !s.isFinite { return "—" }
    if s >= 60 {
        let m = Int(s / 60), r = s - Float(m) * 60
        return String(format: "%d:%05.2f", m, r)
    }
    return String(format: "%.2f", s)
}

/// Closed centripetal Catmull-Rom spline through the points (same maths as three.js CatmullRomCurve3),
/// with an arc-length table so points can be taken at even spacing.
struct ClosedCurve {
    let pts: [V2]
    private(set) var arc: [Float] = []
    private let M: Int

    init(_ pts: [V2]) {
        self.pts = pts
        M = max(400, pts.count * 24)
        var acc: Float = 0
        var last = ClosedCurve.eval(pts, 0)
        var table = [Float](repeating: 0, count: M + 1)
        for j in 1...M {
            let p = ClosedCurve.eval(pts, Float(j) / Float(M))
            acc += simd_length(p - last)
            table[j] = acc
            last = p
        }
        arc = table
    }

    var length: Float { arc[M] }

    static func eval(_ pts: [V2], _ t: Float) -> V2 {
        let l = pts.count
        let p = Float(l) * t
        let ip = Int(floor(p))
        let w = p - Float(ip)
        let p0 = pts[((ip - 1) % l + l) % l], p1 = pts[(ip % l + l) % l]
        let p2 = pts[((ip + 1) % l + l) % l], p3 = pts[((ip + 2) % l + l) % l]
        var dt0 = powf(simd_length_squared(p1 - p0), 0.25)
        var dt1 = powf(simd_length_squared(p2 - p1), 0.25)
        var dt2 = powf(simd_length_squared(p3 - p2), 0.25)
        if dt1 < 1e-4 { dt1 = 1 }
        if dt0 < 1e-4 { dt0 = dt1 }
        if dt2 < 1e-4 { dt2 = dt1 }
        let a1: V2 = (p1 - p0) / dt0
        let a2: V2 = (p2 - p0) / (dt0 + dt1)
        let a3: V2 = (p2 - p1) / dt1
        let b1: V2 = (p3 - p1) / (dt1 + dt2)
        let b2: V2 = (p3 - p2) / dt2
        let t1: V2 = (a1 - a2 + a3) * dt1
        let t2: V2 = (a3 - b1 + b2) * dt1
        let c2: V2 = -3 * p1 + 3 * p2 - 2 * t1 - t2
        let c3: V2 = 2 * p1 - 2 * p2 + t1 + t2
        let w2 = w * w, w3 = w2 * w
        return p1 + t1 * w + c2 * w2 + c3 * w3
    }

    /// curve parameter t for an arc-length fraction u
    func param(u: Float) -> Float {
        let target = clampf(u, 0, 1) * length
        var lo = 0, hi = M
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if arc[mid] <= target { lo = mid } else { hi = mid }
        }
        let seg = arc[hi] - arc[lo]
        let f = seg > 0 ? (target - arc[lo]) / seg : 0
        return (Float(lo) + f) / Float(M)
    }

    func point(u: Float) -> V2 { ClosedCurve.eval(pts, param(u: u)) }

    func tangent(u: Float) -> V2 {
        let t = param(u: u), d: Float = 0.0001
        let a = ClosedCurve.eval(pts, max(0, t - d)), b = ClosedCurve.eval(pts, min(1, t + d))
        let v = b - a
        let n = simd_length(v)
        return n > 0 ? v / n : V2(0, 1)
    }

    func spacedPoints(_ n: Int) -> [V2] { (0...n).map { point(u: Float($0) / Float(n)) } }
}
