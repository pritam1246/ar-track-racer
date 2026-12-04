import Foundation
import simd

/// Designed layouts for "Play without AR": wider road, longer laps (same designs as the web version).
enum PreviewTrack: String, CaseIterable, Identifiable {
    case gp, fig8, hairpin, oval, serpent, random
    var id: String { rawValue }
    static let widthMul: Float = 1.6          // road is 60 % wider than in AR

    var name: String {
        switch self {
        case .gp: return "Grand Prix"
        case .fig8: return "Figure 8"
        case .hairpin: return "Hairpin Alley"
        case .oval: return "Speed Oval"
        case .serpent: return "Serpent"
        case .random: return "Random"
        }
    }
    /// target lap length in metres
    var length: Float {
        switch self {
        case .gp, .oval, .serpent: return 36
        case .fig8: return 34
        case .hairpin: return 38
        case .random: return 30
        }
    }

    func outline() -> [V2] {
        var pts: [V2] = []
        func line(_ x0: Float, _ z0: Float, _ x1: Float, _ z1: Float) {
            let d = hypotf(x1 - x0, z1 - z0), n = max(1, Int(ceil(d / 0.25)))
            for i in 0..<n { let k = Float(i) / Float(n); pts.append(V2(x0 + (x1 - x0) * k, z0 + (z1 - z0) * k)) }
        }
        func arc(_ cx: Float, _ cz: Float, _ r: Float, _ a0: Float, _ a1: Float) {
            let n = max(6, Int(ceil(abs(a1 - a0) * r / 0.25)))
            for i in 0..<n { let a = a0 + (a1 - a0) * Float(i) / Float(n); pts.append(V2(cx + r * cos(a), cz + r * sin(a))) }
        }
        let D = Float.pi / 180
        switch self {
        case .gp:          // long main straight, fast sweepers, a chicane and a tight final corner
            return [(0, 0), (14, 0), (16, 1.5), (16, 4), (13, 6), (10, 6), (9, 4.5), (7, 6), (4, 8), (1, 8), (-1, 6), (-1, 2)].map { V2($0.0, $0.1) }
        case .fig8:        // the road crosses itself in the middle
            for i in 0..<64 {
                let t = Float(i) / 64 * 2 * .pi, s = sin(t), c = cos(t), k = 1 + s * s
                pts.append(V2(7 * c / k, 7 * s * c / k))
            }
        case .hairpin:     // zig-zag of long straights joined by sharp U-turns
            line(0, 0, 12, 0); line(12, 0, 12, 2.2); line(12, 2.2, 2, 2.2); line(2, 2.2, 2, 4.4)
            line(2, 4.4, 12, 4.4); line(12, 4.4, 12, 6.6); line(12, 6.6, 0, 6.6); line(0, 6.6, 0, 0)
        case .oval:        // two long straights for top speed
            line(0, 0, 14, 0); arc(14, 4, 4, -90 * D, 90 * D); line(14, 8, 0, 8); arc(0, 4, 4, 90 * D, 270 * D)
        case .serpent:     // wiggling esses out and back
            var x: Float = 0
            while x < 14 { pts.append(V2(x, 1.2 * sin(x * .pi / 7))); x += 0.25 }
            arc(14, 2.25, 2.25, -90 * D, 90 * D)
            x = 14
            while x > 0 { pts.append(V2(x, 4.5 + sin(x * 2 * .pi / 7))); x -= 0.25 }
            arc(0, 2.25, 2.25, 90 * D, 270 * D)
        case .random:
            let n = 70, a = frand(0, 6), b = frand(0, 6)
            for i in 0..<n {
                let th = Float(i) / Float(n) * 2 * .pi
                let r = 1.5 + 0.45 * sin(2 * th + a) + 0.25 * cos(3 * th + b)
                pts.append(V2(cos(th) * r * 1.35, sin(th) * r))
            }
        }
        return pts
    }

    /// outline scaled to the design lap length and centred on the origin, then built as a track
    func build() -> Track? {
        let raw = outline()
        var per: Float = 0, c = V2.zero
        for i in 0..<raw.count { per += simd_distance(raw[i], raw[(i + 1) % raw.count]); c += raw[i] }
        c /= Float(raw.count)
        let k = length / per
        let t = Track.build(raw.map { ($0 - c) * k }, widthMul: PreviewTrack.widthMul)
        t?.name = name
        return t
    }
}
