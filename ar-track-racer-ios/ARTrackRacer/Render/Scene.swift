import Foundation
import Metal
import RealityKit
import simd
#if canImport(UIKit)
import UIKit
typealias PColor = UIColor
#else
import AppKit
typealias PColor = NSColor
#endif

// MARK: - materials

@MainActor enum Look {
    static func color(_ c: V3) -> PColor { PColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1) }
    static func texture(_ img: CGImage) -> TextureResource {
        var opts = TextureResource.CreateOptions(semantic: .color)
        opts.mipmapsMode = .allocateAndGenerateAll
        return try! TextureResource(image: img, options: opts)
    }
    static let wrapSampler: MaterialParameters.Texture.Sampler = {
        let d = MTLSamplerDescriptor()
        d.sAddressMode = .repeat; d.tAddressMode = .repeat
        d.minFilter = .linear; d.magFilter = .linear; d.mipFilter = .linear; d.maxAnisotropy = 8
        return MaterialParameters.Texture.Sampler(d)
    }()
    static func pbr(_ c: V3, rough: Float = 0.6, metal: Float = 0, tex: TextureResource? = nil, wrap: Bool = false,
                    emissive: V3? = nil, emissiveK: Float = 1, opacity: Float? = nil, twoSided: Bool = false) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        if let tex {
            var t = MaterialParameters.Texture(tex)
            if wrap { t.sampler = wrapSampler }
            m.baseColor = .init(tint: .white, texture: t)
        } else {
            m.baseColor = .init(tint: color(c))
        }
        m.roughness = .init(floatLiteral: rough)
        m.metallic = .init(floatLiteral: metal)
        if let e = emissive { m.emissiveColor = .init(color: color(e)); m.emissiveIntensity = emissiveK }
        if let o = opacity { m.blending = .transparent(opacity: .init(floatLiteral: o)) }
        if twoSided { m.faceCulling = .none }
        return m
    }
    static func unlit(_ c: V3, opacity: Float? = nil) -> UnlitMaterial {
        var m = UnlitMaterial(color: color(c))
        if let o = opacity { m.blending = .transparent(opacity: .init(floatLiteral: o)) }
        return m
    }
    // shared textures, built once
    static let road = texture(Tex.road())
    static let curb = texture(Tex.curb())
    static let checker = texture(Tex.checker())
    static let startBanner = texture(Tex.banner("START · FINISH"))
    static let finishBanner = texture(Tex.banner("FINISH"))
    static let cpBanner = texture(Tex.banner("CHECKPOINT", bg: 0x0a7ea8))
    static let boost = texture(Tex.boost())
    static let hazard = texture(Tex.stripes(0xffcc1a, 0x1a1a1a))
    static let pillar = texture(Tex.stripes(0xff3c50, 0xffffff))
    static let cross = texture(Tex.cross())
}

@MainActor func model(_ mesh: MeshResource, _ mat: any RealityKit.Material, at p: V3 = .zero, shadow: Bool = true) -> ModelEntity {
    let e = ModelEntity(mesh: mesh, materials: [mat])
    e.position = p
    if shadow { e.components.set(GroundingShadowComponent(castsShadow: true)) }
    return e
}
@inline(__always) func yawQ(_ a: Float) -> simd_quatf { simd_quatf(angle: a, axis: V3(0, 1, 0)) }

// MARK: - meshes

@MainActor enum Mesh {
    /// flat ribbon between two edge lines, with the same "later sections a hair higher" layering as the web version
    static func strip(_ frames: [Frame], _ A: [V2], _ B: [V2], from: Int, to: Int, y: Float, vScale: Float) -> MeshResource {
        var pos: [V3] = [], nrm: [V3] = [], uv: [SIMD2<Float>] = [], idx: [UInt32] = []
        let count = to - from + 1
        pos.reserveCapacity(count * 2)
        for i in from...to {
            let f = frames[i], yy = y + f.s * LAYER
            pos.append(V3(A[i].x, yy, A[i].y)); pos.append(V3(B[i].x, yy, B[i].y))
            nrm.append(V3(0, 1, 0)); nrm.append(V3(0, 1, 0))
            uv.append(SIMD2(0, f.s * vScale)); uv.append(SIMD2(1, f.s * vScale))
        }
        for q in 0..<(count - 1) {
            let k = UInt32(q * 2)
            idx += [k, k + 1, k + 2, k + 1, k + 3, k + 2]
        }
        var d = MeshDescriptor(name: "strip")
        d.positions = MeshBuffers.Positions(pos)
        d.normals = MeshBuffers.Normals(nrm)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        d.primitives = .triangles(idx)
        return try! MeshResource.generate(from: [d])
    }
    /// wedge ramp: rises from 0 at the front (-z) to h at the back (+z)
    static func ramp(length: Float, width: Float, height h: Float) -> MeshResource {
        let l = length, w = width / 2
        let p: [V3] = [V3(-w, 0, -l), V3(w, 0, -l), V3(w, h, l), V3(-w, h, l),     // slope
                       V3(-w, 0, l), V3(w, 0, l), V3(w, h, l), V3(-w, h, l),       // back
                       V3(-w, 0, -l), V3(-w, 0, l), V3(-w, h, l),                  // left side
                       V3(w, 0, -l), V3(w, h, l), V3(w, 0, l)]                     // right side
        let uv: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 2), SIMD2(0, 2), SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 0.3), SIMD2(0, 0.3),
                                  SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 0.3), SIMD2(0, 0), SIMD2(1, 0.3), SIMD2(1, 0)]
        let idx: [UInt32] = [0, 2, 1, 0, 3, 2, 4, 5, 6, 4, 6, 7, 8, 9, 10, 11, 12, 13]
        var d = MeshDescriptor(name: "ramp")
        d.positions = MeshBuffers.Positions(p)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        d.primitives = .triangles(idx)
        return try! MeshResource.generate(from: [d])
    }
    /// irregular flat blob (oil slick)
    static func blob(radius r: Float) -> MeshResource {
        var p: [V3] = [V3(0, 0, 0)], idx: [UInt32] = []
        let n = 28, ph = Float.random(in: 0...6)
        for i in 0..<n {
            let a = Float(i) / Float(n) * 2 * .pi
            let rr = r * (1 + 0.18 * sin(a * 3 + ph) + 0.1 * cos(a * 5))
            p.append(V3(cos(a) * rr, 0, sin(a) * rr))
        }
        for i in 0..<n { idx += [0, UInt32(1 + (i + 1) % n), UInt32(1 + i)] }
        var d = MeshDescriptor(name: "blob")
        d.positions = MeshBuffers.Positions(p)
        d.primitives = .triangles(idx)
        return try! MeshResource.generate(from: [d])
    }
}

// MARK: - car

@MainActor final class CarRig {
    let root = Entity()
    let body = Entity()
    var wheels: [(pivot: Entity, spin: Entity)] = []
    var lamp: SpotLight?
    private var heads: [ModelEntity] = []
    private var night = false

    init(color: V3, length: Float, ghost: Bool = false, headlight: Bool = false) {
        let op: Float? = ghost ? 0.35 : nil
        func M(_ c: V3, rough: Float = 0.5, metal: Float = 0) -> any RealityKit.Material {
            ghost ? Look.unlit(V3(0.5, 0.85, 1), opacity: 0.35) : Look.pbr(c, rough: rough, metal: metal)
        }
        let paint = M(color, rough: 0.28, metal: 0.5), dark = M(V3(0.08, 0.09, 0.11)), glass = M(V3(0.1, 0.15, 0.21), rough: 0.08, metal: 0.7)
        let white = M(V3(1, 1, 1), rough: 0.4)
        let head = ghost ? M(V3(1, 1, 1)) : Look.pbr(V3(1, 1, 1), emissive: V3(1, 0.95, 0.77), emissiveK: 2)
        let tail = ghost ? M(V3(1, 0, 0)) : Look.pbr(V3(0.33, 0, 0), emissive: V3(1, 0.1, 0.1), emissiveK: 1.6)
        _ = op
        let sh = !ghost
        func box(_ s: V3, _ m: any RealityKit.Material, _ p: V3) { body.addChild(model(.generateBox(size: s, cornerRadius: min(s.x, s.y, s.z) * 0.2), m, at: p, shadow: sh)) }
        box(V3(0.46, 0.12, 1), paint, V3(0, 0.17, 0))
        box(V3(0.44, 0.05, 0.34), paint, V3(0, 0.245, 0.28))
        box(V3(0.36, 0.12, 0.42), glass, V3(0, 0.29, -0.06))
        box(V3(0.3, 0.02, 0.36), paint, V3(0, 0.355, -0.06))
        box(V3(0.07, 0.004, 1.001), white, V3(-0.07, 0.232, 0))
        box(V3(0.07, 0.004, 1.001), white, V3(0.07, 0.232, 0))
        box(V3(0.52, 0.025, 0.12), dark, V3(0, 0.35, -0.45))
        box(V3(0.03, 0.1, 0.05), dark, V3(-0.16, 0.28, -0.45))
        box(V3(0.03, 0.1, 0.05), dark, V3(0.16, 0.28, -0.45))
        box(V3(0.48, 0.05, 0.06), dark, V3(0, 0.12, 0.5))
        for x: Float in [-0.15, 0.15] {
            let h = model(.generateBox(size: V3(0.1, 0.035, 0.02)), head, at: V3(x, 0.19, 0.505), shadow: false)
            heads.append(h); body.addChild(h)
            body.addChild(model(.generateBox(size: V3(0.1, 0.035, 0.02)), tail, at: V3(x, 0.2, -0.505), shadow: false))
        }
        let tire = MeshResource.generateCylinder(height: 0.09, radius: 0.11)
        let rim = MeshResource.generateCylinder(height: 0.094, radius: 0.06)
        let rimM = M(V3(0.79, 0.81, 0.84), rough: 0.25, metal: 0.9)
        for (x, z) in [(Float(-0.25), Float(0.31)), (0.25, 0.31), (-0.25, -0.31), (0.25, -0.31)] {
            let pivot = Entity(); pivot.position = V3(x, 0.11, z)
            let spin = Entity()
            let axle = simd_quatf(angle: .pi / 2, axis: V3(0, 0, 1))
            let t = model(tire, dark, shadow: sh); t.orientation = axle
            let r = model(rim, rimM, shadow: false); r.orientation = axle
            let sp = model(.generateBox(size: V3(0.096, 0.1, 0.02)), dark, shadow: false)
            spin.addChild(t); spin.addChild(r); spin.addChild(sp)
            pivot.addChild(spin); body.addChild(pivot)
            wheels.append((pivot, spin))
        }
        body.scale = V3(repeating: length)
        root.addChild(body)
        if headlight {
            let l = SpotLight()
            l.light.color = PColor(red: 1, green: 0.95, blue: 0.8, alpha: 1)
            l.light.intensity = 0
            l.light.innerAngleInDegrees = 25; l.light.outerAngleInDegrees = 45
            l.light.attenuationRadius = length * 8
            l.position = V3(0, length * 0.2, length * 0.5)
            l.look(at: V3(0, 0, length * 4), from: l.position, relativeTo: root)
            root.addChild(l); lamp = l
        }
    }

    func apply(x: Float, y: Float, z: Float, yaw: Float, roll: Float, pitch: Float, spin: Float, steer: Float) {
        root.position = V3(x, y, z)
        root.orientation = yawQ(yaw)
        body.orientation = simd_quatf(angle: roll, axis: V3(0, 0, 1)) * simd_quatf(angle: pitch, axis: V3(1, 0, 0))
        for (i, w) in wheels.enumerated() {
            w.spin.orientation = simd_quatf(angle: spin, axis: V3(1, 0, 0))
            w.pivot.orientation = i < 2 ? yawQ(steer * 0.45) : simd_quatf()
        }
    }

    func setNight(_ on: Bool) {
        guard on != night else { return }
        night = on
        lamp?.light.intensity = on ? 6000 : 0
        for h in heads { h.model?.materials = [Look.pbr(V3(1, 1, 1), emissive: V3(1, 0.95, 0.77), emissiveK: on ? 6 : 2)] }
    }
}

// MARK: - gate

@MainActor func makeGate(width w: Float, S: Float, banner: TextureResource, postColor: V3 = V3(0.95, 0.95, 0.96)) -> (Entity, [ModelEntity]) {
    let g = Entity()
    let gw = w + 0.05 * S, gh = 0.42 * S
    var posts: [ModelEntity] = []
    for sx: Float in [-1, 1] {
        let p = model(.generateBox(size: V3(0.025 * S, gh, 0.025 * S)), Look.pbr(postColor, rough: 0.4, metal: 0.3), at: V3(sx * gw / 2, gh / 2, 0))
        g.addChild(p); posts.append(p)
    }
    let bw = gw + 0.03 * S, bh = 0.085 * S
    let mat = Look.pbr(V3(1, 1, 1), tex: banner, emissive: V3(0.15, 0.15, 0.15), twoSided: true)
    let front = model(.generatePlane(width: bw, height: bh), mat, at: V3(0, gh, 0.006 * S))
    let back = model(.generatePlane(width: bw, height: bh), mat, at: V3(0, gh, -0.006 * S))
    back.orientation = yawQ(.pi)
    g.addChild(front); g.addChild(back)
    g.addChild(model(.generateBox(size: V3(bw, bh, 0.008 * S)), Look.pbr(postColor), at: V3(0, gh, 0)))
    return (g, posts)
}

// MARK: - circuit scenery

@MainActor final class TrackView {
    let root = Entity()
    private(set) var chunks: [Entity] = []
    private(set) var props: [Entity] = []

    init(_ T: Track) {
        let N = T.N, nChunks = 14
        let roadM = Look.pbr(V3(1, 1, 1), rough: 0.85, tex: Look.road, wrap: true, twoSided: true)
        let curbM = Look.pbr(V3(1, 1, 1), rough: 0.6, tex: Look.curb, wrap: true, twoSided: true)
        for c in 0..<nChunks {
            let a = c * N / nChunks, b = min(N, (c + 1) * N / nChunks)
            let ch = Entity()
            ch.addChild(model(Mesh.strip(T.frames, T.edgeL, T.edgeR, from: a, to: b, y: 0.0022, vScale: 1 / (T.w * 2)), roadM, shadow: false))
            ch.addChild(model(Mesh.strip(T.frames, T.edgeLo, T.edgeL, from: a, to: b, y: 0.0018, vScale: 1 / (T.cw * 3)), curbM, shadow: false))
            ch.addChild(model(Mesh.strip(T.frames, T.edgeR, T.edgeRo, from: a, to: b, y: 0.0018, vScale: 1 / (T.cw * 3)), curbM, shadow: false))
            ch.isEnabled = false
            root.addChild(ch); chunks.append(ch)
        }
        let f0 = T.frames[0], yaw0 = atan2(f0.t.x, f0.t.y)
        let line = model(.generatePlane(width: T.w, depth: T.w * 0.16), Look.pbr(V3(1, 1, 1), rough: 0.7, tex: Look.checker), at: V3(f0.p.x, 0.0027 + T.L * LAYER, f0.p.y), shadow: false)
        line.orientation = yawQ(yaw0)
        root.addChild(line); props.append(line)
        let (gate, _) = makeGate(width: T.w + 2 * T.cw, S: T.S, banner: Look.startBanner)
        gate.position = V3(f0.p.x, 0, f0.p.y); gate.orientation = yawQ(yaw0)
        root.addChild(gate); props.append(gate)
        let coneM = Look.pbr(V3(1, 0.48, 0.1), rough: 0.5)
        let coneMesh = MeshResource.generateCone(height: 0.065 * T.S, radius: 0.022 * T.S)
        for p in T.decorCones {
            let c = Entity(); c.position = V3(p.x, 0, p.y)
            c.addChild(model(coneMesh, coneM, at: V3(0, 0.0325 * T.S, 0)))
            c.addChild(model(.generateBox(size: V3(0.05 * T.S, 0.006 * T.S, 0.05 * T.S)), coneM, at: V3(0, 0.003 * T.S, 0)))
            root.addChild(c); props.append(c)
        }
        for p in props { p.scale = V3(repeating: 0.001) }
        // sun with shadows on the virtual track
        let sun = DirectionalLight()
        sun.light.intensity = 2500
        sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: T.ext * 4, depthBias: 1)
        let c3 = V3(T.center.x, 0, T.center.y)
        sun.look(at: c3, from: c3 + V3(T.ext * 0.5, T.ext * 1.6, T.ext * 0.35), relativeTo: nil)
        root.addChild(sun)
    }

    /// k 0…1: build-in animation (road draws itself, then props pop up)
    func reveal(_ k: Float) {
        let shown = Int((1 - pow(1 - k, 3)) * Float(chunks.count) + 0.999)
        for (i, c) in chunks.enumerated() { c.isEnabled = i < shown }
        for (i, p) in props.enumerated() {
            let kk = clampf((k - 0.35 - Float(i) / Float(max(1, props.count)) * 0.4) / 0.25, 0, 1)
            p.scale = V3(repeating: max(0.001, easeBack(kk)))
        }
    }
}

func easeBack(_ k: Float) -> Float { let c: Float = 1.7; return 1 + (c + 1) * pow(k - 1, 3) + c * pow(k - 1, 2) }

// MARK: - effects (particles + skid marks)

@MainActor final class Effects {
    struct P { var e: ModelEntity; var vel = V3.zero; var age: Float = 0; var life: Float = 0; var size: Float = 0; var grow: Float = 0; var g: Float = 0; var on = false }
    private var ps: [P] = []
    private var skids: [ModelEntity] = []
    private var skidIdx = 0
    let root = Entity()
    private let mats: [FXKind: [UnlitMaterial]]
    private let spec: [FXKind: (size: Float, life: Float, grow: Float, g: Float, spread: Float, up: Float)] = [
        .smoke: (0.03, 0.9, 2.2, -0.05, 0.05, 0.12), .dust: (0.03, 0.8, 1.6, 0, 0.35, 0.15), .spark: (0.008, 0.35, 0, 2.5, 0.9, 0.5),
        .gold: (0.012, 0.5, 0, 1.2, 0.5, 0.6), .flame: (0.02, 0.25, -0.5, 0, 0.08, 0.02), .exhaust: (0.012, 0.5, 1.5, -0.03, 0.03, 0.04),
        .confetti: (0.012, 2.5, 0, 0.35, 0.9, 1.4)]

    init() {
        mats = [.smoke: [Look.unlit(V3(0.78, 0.78, 0.8), opacity: 0.8)], .dust: [Look.unlit(V3(0.62, 0.56, 0.48), opacity: 0.8)],
                .spark: [Look.unlit(V3(1, 0.8, 0.25))], .gold: [Look.unlit(V3(1, 0.82, 0.2))], .flame: [Look.unlit(V3(0.75, 0.45, 1))],
                .exhaust: [Look.unlit(V3(0.55, 0.55, 0.6), opacity: 0.7)],
                .confetti: [V3(1, 0.3, 0.3), V3(0.3, 0.8, 1), V3(1, 0.85, 0.2), V3(0.4, 1, 0.5), V3(0.8, 0.4, 1)].map { Look.unlit($0) }]
        let sphere = MeshResource.generateSphere(radius: 1)
        for _ in 0..<180 {
            let e = ModelEntity(mesh: sphere, materials: [mats[.smoke]![0]])
            e.isEnabled = false; root.addChild(e); ps.append(P(e: e))
        }
        let plane = MeshResource.generatePlane(width: 1, depth: 1)
        let skidM = Look.unlit(V3(0.04, 0.04, 0.04), opacity: 0.5)
        for _ in 0..<320 {
            let e = ModelEntity(mesh: plane, materials: [skidM]); e.isEnabled = false; root.addChild(e); skids.append(e)
        }
    }

    func burst(_ kind: FXKind, at p: V3, n: Int, S: Float) {
        guard let sp = spec[kind], let ms = mats[kind] else { return }
        for _ in 0..<n {
            guard let i = ps.firstIndex(where: { !$0.on }) else { return }
            ps[i].on = true; ps[i].age = 0
            ps[i].life = sp.life * frand(0.7, 1.2); ps[i].size = sp.size * S * frand(0.7, 1.3)
            ps[i].grow = sp.grow; ps[i].g = sp.g * S
            ps[i].vel = V3(frand(-1, 1) * sp.spread * S, (sp.up + frand(0, 0.5) * sp.up) * S, frand(-1, 1) * sp.spread * S)
            ps[i].e.position = p
            ps[i].e.model?.materials = [ms.randomElement()!]
            ps[i].e.isEnabled = true
        }
    }

    func skid(_ a: V3, _ b: V3, width: Float) {
        let d = b - a, len = sqrtf(d.x * d.x + d.z * d.z)
        if len < 1e-4 { return }
        let e = skids[skidIdx]; skidIdx = (skidIdx + 1) % skids.count
        e.position = V3((a.x + b.x) / 2, max(a.y, b.y) + 0.0006, (a.z + b.z) / 2)
        e.orientation = yawQ(atan2(d.x, d.z))
        e.scale = V3(width, 1, len)
        e.isEnabled = true
    }

    func update(_ dt: Float) {
        for i in ps.indices where ps[i].on {
            ps[i].age += dt
            if ps[i].age >= ps[i].life { ps[i].on = false; ps[i].e.isEnabled = false; continue }
            ps[i].vel.y -= ps[i].g * dt
            var p = ps[i].e.position + ps[i].vel * dt
            if p.y < 0 { p.y = 0; ps[i].vel = V3(ps[i].vel.x * 0.5, 0, ps[i].vel.z * 0.5) }
            ps[i].e.position = p
            let k = ps[i].age / ps[i].life
            ps[i].e.scale = V3(repeating: ps[i].size * max(0.05, (1 + ps[i].grow * k) * (1 - k * 0.85)))
        }
    }

    func clear() {
        for i in ps.indices { ps[i].on = false; ps[i].e.isEnabled = false }
        for s in skids { s.isEnabled = false }
        skidIdx = 0
    }
}

// MARK: - circuit race renderer

@MainActor final class RaceRenderer {
    let root = Entity()
    let fx = Effects()
    private var rigs: [ObjectIdentifier: CarRig] = [:]
    private var itemEnts: [ObjectIdentifier: (e: Entity, rock: Entity?, shadow: ModelEntity?, spin: Entity?, boostTex: Bool)] = [:]
    private var gates: [(e: Entity, posts: [ModelEntity])] = []
    private var ghost: CarRig?
    private var markEnts: [Entity] = []
    private var lastGateStyle = ""
    let T: Track

    init(track: Track) {
        T = track
        root.addChild(fx.root)
    }

    func start(_ s: GameSession) {
        clear()
        for c in s.cars {
            let r = CarRig(color: c.color, length: T.carLen, headlight: c.isPlayer)
            rigs[ObjectIdentifier(c)] = r; root.addChild(r.root)
        }
        if s.hasGhost { let g = CarRig(color: V3(0.5, 0.85, 1), length: T.carLen, ghost: true); g.root.isEnabled = false; ghost = g; root.addChild(g.root) }
        if let cp = s.cp {
            for g in cp.gates {
                let (e, posts) = makeGate(width: T.w + 2 * T.cw, S: T.S * 0.85, banner: Look.cpBanner, postColor: V3(0.2, 0.8, 1))
                e.position = g.pos; e.orientation = yawQ(g.yaw)
                root.addChild(e); gates.append((e, posts))
            }
        }
    }

    func clear() {
        for r in rigs.values { r.root.removeFromParent() }
        rigs = [:]
        for i in itemEnts.values { i.e.removeFromParent() }
        itemEnts = [:]
        for g in gates { g.e.removeFromParent() }
        gates = []; lastGateStyle = ""
        ghost?.root.removeFromParent(); ghost = nil
        fx.clear()
    }

    func rig(for c: Car) -> CarRig? { rigs[ObjectIdentifier(c)] }

    /// real-object markers are part of the scenery, shown in every mode
    func setMarks(_ marks: [Mark]) {
        for m in markEnts { m.removeFromParent() }
        markEnts = marks.map { mk in
            let e = Entity()
            let w = T.world(mk.s, mk.d)
            e.position = w.pos
            let mat = Look.pbr(V3(1, 1, 1), tex: Look.pillar, wrap: true, opacity: 0.8, twoSided: true)
            e.addChild(model(.generateCylinder(height: 0.22 * T.S, radius: mk.r), mat, at: V3(0, 0.11 * T.S, 0), shadow: false))
            e.addChild(model(.generateCylinder(height: 0.004, radius: mk.r * 1.15), Look.unlit(V3(1, 0.24, 0.31)), at: V3(0, 0.003, 0), shadow: false))
            root.addChild(e)
            return e
        }
    }

    private func makeItem(_ it: Item) -> (Entity, Entity?, ModelEntity?, Entity?, Bool) {
        let e = Entity(), S = T.S
        var rock: Entity? = nil, shadow: ModelEntity? = nil, spin: Entity? = nil, isBoost = false
        switch it.type {
        case .coin:
            let m = model(.generateCylinder(height: it.r * 0.25, radius: it.r), Look.pbr(V3(1, 0.79, 0.24), rough: 0.25, metal: 0.9, emissive: V3(0.42, 0.29, 0), emissiveK: 0.6))
            m.orientation = simd_quatf(angle: .pi / 2, axis: V3(1, 0, 0))
            let holder = Entity(); holder.position = V3(0, it.r * 1.4, 0); holder.addChild(m)
            e.addChild(holder); spin = holder
        case .boost:
            let m = model(.generatePlane(width: T.w * 0.42, depth: T.carLen), Look.pbr(V3(1, 1, 1), tex: Look.boost, emissive: V3(0.2, 0.8, 1), emissiveK: 0.6), at: V3(0, 0.0012, 0), shadow: false)
            e.addChild(m); isBoost = true
        case .oil:
            e.addChild(model(Mesh.blob(radius: it.r * 1.2), Look.pbr(V3(0.05, 0.05, 0.07), rough: 0.05, metal: 0.6, twoSided: true), at: V3(0, 0.0013, 0), shadow: false))
        case .cone:
            let cm = Look.pbr(V3(1, 0.48, 0.1), rough: 0.5)
            e.addChild(model(.generateCone(height: it.r * 3, radius: it.r * 1.05), cm, at: V3(0, it.r * 1.5, 0)))
            e.addChild(model(.generateCylinder(height: it.r * 0.5, radius: it.r * 0.72), Look.pbr(V3(1, 1, 1)), at: V3(0, it.r * 1.45, 0)))
            e.addChild(model(.generateBox(size: V3(it.r * 2.3, it.r * 0.2, it.r * 2.3)), cm, at: V3(0, it.r * 0.1, 0)))
        case .repair:
            let holder = Entity(); holder.position = V3(0, it.r * 1.5, 0)
            holder.addChild(model(.generateBox(size: V3(repeating: it.r * 1.6)), Look.pbr(V3(1, 1, 1), tex: Look.cross, emissive: V3(0.05, 0.3, 0.14), emissiveK: 0.5)))
            e.addChild(holder); spin = holder
        case .ramp:
            e.addChild(model(Mesh.ramp(length: it.len, width: it.r * 2, height: 0.05 * S), Look.pbr(V3(1, 1, 1), rough: 0.6, tex: Look.hazard, wrap: true, twoSided: true), at: V3(0, 0.002, 0)))
        case .rock:
            let r = model(.generateSphere(radius: it.r * 1.1), Look.pbr(V3(0.47, 0.44, 0.42), rough: 0.95))
            r.scale = V3(1, 0.8, 1.1)
            let holder = Entity(); holder.addChild(r); e.addChild(holder); rock = holder
            let sh = model(.generateCylinder(height: 0.002, radius: it.r * 1.3), Look.unlit(V3(0, 0, 0), opacity: 0.4), at: V3(0, 0.003, 0), shadow: false)
            e.addChild(sh); shadow = sh
        case .pillar:
            break        // the marker is already part of the scenery
        }
        e.position = it.pos; e.orientation = yawQ(it.yaw)
        e.scale = V3(repeating: 0.001)
        return (e, rock, shadow, spin, isBoost)
    }

    func sync(_ s: GameSession, dt: Float, night: Bool) {
        // cars
        for c in s.cars {
            guard let r = rigs[ObjectIdentifier(c)] else { continue }
            r.root.isEnabled = c.visible && (s.state != .reveal || s.revealK > 0.75)
            r.apply(x: c.x, y: c.y, z: c.z, yaw: c.yawW, roll: c.roll, pitch: c.pitch + (c.air > 0 ? -0.12 : 0), spin: c.wheelSpin, steer: c.steer)
            r.setNight(night)
        }
        if let g = ghost {
            g.root.isEnabled = s.ghostPose.visible
            if s.ghostPose.visible { g.root.position = s.ghostPose.pos; g.root.orientation = yawQ(s.ghostPose.yaw) }
        }
        // items
        var live = Set<ObjectIdentifier>()
        for it in s.items {
            let key = ObjectIdentifier(it)
            live.insert(key)
            if it.type == .pillar { continue }
            if itemEnts[key] == nil { let m = makeItem(it); itemEnts[key] = (m.0, m.1, m.2, m.3, m.4); root.addChild(m.0) }
            guard let ent = itemEnts[key] else { continue }
            let popK: Float = s.state == .reveal ? max(0, s.revealK - 0.5) * 2 : it.pop
            ent.e.isEnabled = it.visible
            if it.fly != nil {
                ent.e.position = it.flyPos
                ent.e.orientation = yawQ(it.yaw) * simd_quatf(angle: it.flyRot, axis: simd_normalize(V3(1, 0, 0.6)))
                ent.e.scale = V3(repeating: 1)
            } else {
                ent.e.position = it.pos; ent.e.orientation = yawQ(it.yaw)
                ent.e.scale = V3(repeating: max(0.001, easeBack(min(1, popK))))
            }
            if let sp = ent.spin { sp.orientation = yawQ(it.t * 3); sp.position.y = it.r * (1.4 + 0.25 * sin(it.t * 4)) }
            if let rock = ent.rock { rock.position.y = it.fall > 0 || it.rockY > 0 ? it.rockY : it.r * 0.9 }
            if let sh = ent.shadow { let k = it.fall > 0 ? it.shadowK : 1; sh.scale = V3(repeating: 0.4 + 0.6 * k) }
        }
        for (k, v) in itemEnts where !live.contains(k) { v.e.removeFromParent(); itemEnts[k] = nil }
        // checkpoint gates
        if let cp = s.cp {
            let next = cp.passed % cp.n, style = "\(next)-\(cp.gold)"
            if style != lastGateStyle {
                lastGateStyle = style
                for (i, g) in gates.enumerated() {
                    let col = i == next ? (i == cp.gold ? V3(1, 0.79, 0.24) : V3(0.21, 0.82, 1)) : V3(0.34, 0.38, 0.43)
                    for p in g.posts { p.model?.materials = [Look.pbr(col, emissive: col, emissiveK: i == next ? 0.8 : 0.1)] }
                    g.e.scale = V3(repeating: i == next ? 1 : 0.8)
                }
            }
        }
        fx.update(dt)
    }
}

// MARK: - drag strip

@MainActor final class DragView {
    let root = Entity()
    let fx = Effects()
    private var lights: [ModelEntity] = []
    private var lit = -1
    let player: CarRig, rival: CarRig

    init(_ d: DragSession) {
        let S = d.S, W = d.W, cw = 0.06 * S, total = d.len + 0.6 + 0.5
        let roadM = Look.pbr(V3(1, 1, 1), rough: 0.85, tex: Look.road, wrap: true, twoSided: true)
        // road strip with repeated texture: build as a strip mesh so UVs repeat along the length
        func flatStrip(_ x0: Float, _ x1: Float, y: Float, vScale: Float, _ m: any RealityKit.Material) -> ModelEntity {
            let frames = [Frame(p: V2(0, -0.5), t: V2(0, 1), r: V2(-1, 0), s: 0, k: 0), Frame(p: V2(0, total - 0.5), t: V2(0, 1), r: V2(-1, 0), s: total, k: 0)]
            let A = frames.map { V2(x0, $0.p.y) }, B = frames.map { V2(x1, $0.p.y) }
            return model(Mesh.strip(frames, A, B, from: 0, to: 1, y: y, vScale: vScale), m, shadow: false)
        }
        root.addChild(flatStrip(W / 2, -W / 2, y: 0.002, vScale: 1 / (W * 1.2), roadM))
        let curbM = Look.pbr(V3(1, 1, 1), rough: 0.6, tex: Look.curb, wrap: true, twoSided: true)
        root.addChild(flatStrip(-W / 2, -W / 2 - cw, y: 0.0018, vScale: 1 / (cw * 3), curbM))
        root.addChild(flatStrip(W / 2 + cw, W / 2, y: 0.0018, vScale: 1 / (cw * 3), curbM))
        for z in [Float(0), d.len] {
            root.addChild(model(.generatePlane(width: W, depth: W * 0.12), Look.pbr(V3(1, 1, 1), tex: Look.checker), at: V3(0, 0.0026, z), shadow: false))
        }
        let (fin, _) = makeGate(width: W + 2 * cw, S: S, banner: Look.finishBanner)
        fin.position = V3(0, 0, d.len); root.addChild(fin)
        let tree = Entity(); tree.position = V3(-(W / 2 + cw + 0.05 * S), 0, -0.05)
        tree.addChild(model(.generateBox(size: V3(0.02 * S, 0.5 * S, 0.02 * S)), Look.pbr(V3(0.13, 0.16, 0.19)), at: V3(0, 0.25 * S, 0)))
        for y: Float in [0.44, 0.37, 0.3, 0.2] {
            let b = model(.generateSphere(radius: 0.025 * S), Look.pbr(V3(0.13, 0.13, 0.13)), at: V3(0, y * S, 0.015 * S), shadow: false)
            tree.addChild(b); lights.append(b)
        }
        root.addChild(tree)
        let sun = DirectionalLight()
        sun.light.intensity = 2500
        sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: 6, depthBias: 1)
        sun.look(at: V3(0, 0, d.len / 2), from: V3(1, 2.5, d.len / 2 - 0.5), relativeTo: nil)
        root.addChild(sun)
        player = CarRig(color: d.P.color, length: d.carLen, headlight: true)
        rival = CarRig(color: d.A.color, length: d.carLen)
        root.addChild(player.root); root.addChild(rival.root)
        root.addChild(fx.root)
    }

    func sync(_ d: DragSession, dt: Float, night: Bool) {
        let newLit = d.state == .tree ? d.lit : 4
        if newLit != lit {
            lit = newLit
            for (i, b) in lights.enumerated() {
                let on = i < 3 ? (i < min(lit, 3) && lit < 4) : lit == 4
                let col = i < 3 ? V3(1, 0.69, 0.13) : V3(0.18, 0.82, 0.48)
                b.model?.materials = [on ? Look.pbr(col, emissive: col, emissiveK: 3) : Look.pbr(V3(0.13, 0.13, 0.13))]
            }
        }
        for (c, r) in [(d.P, player), (d.A, rival)] {
            r.apply(x: c.x, y: 0.0024, z: c.z, yaw: 0, roll: 0, pitch: c.pitch, spin: c.wheelSpin, steer: 0)
            r.setNight(night)
        }
        fx.update(dt)
    }
}
