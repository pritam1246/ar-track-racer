import AVFoundation
import Foundation

/// Values the real-time audio thread reads every sample.
final class SynthState {
    var k: Float = 0          // engine load 0…1.3
    var on = false
    var screech: Float = 0
}

/// Everything is synthesised (no sound files): engine + tyre screech run live, effects and music are
/// rendered into buffers once at start-up.
final class Audio {
    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var next = 0
    private let music = AVAudioPlayerNode()
    private var buffers: [SFX: AVAudioPCMBuffer] = [:]
    private var musicBuf: AVAudioPCMBuffer?
    private var musicPlaying = false
    let state = SynthState()
    var soundOn = true
    var musicOn = true
    private let sr: Double = 44100
    private let format: AVAudioFormat

    init() {
        format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        let st = state, sr = Float(self.sr)
        var ph1: Float = 0, ph2: Float = 0, lp: Float = 0, gain: Float = 0, sg: Float = 0
        var n1: Float = 0, n2: Float = 0, seed: UInt32 = 22222
        let src = AVAudioSourceNode(format: format) { _, _, frameCount, abl -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(abl)
            guard let out = list[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let k = st.k
            let f1 = 48 + k * 170, f2 = 24 + k * 85
            let cutoff = 380 + k * 1400
            let a = 1 - expf(-2 * .pi * cutoff / sr)
            let target: Float = st.on ? 0.06 + k * 0.1 : 0
            let sTarget = st.screech * 0.12
            for i in 0..<Int(frameCount) {
                ph1 += f1 / sr; if ph1 >= 1 { ph1 -= 1 }
                ph2 += f2 / sr; if ph2 >= 1 { ph2 -= 1 }
                let raw = (2 * ph1 - 1) * 0.6 + (ph2 < 0.5 ? 0.4 : -0.4)
                lp += (raw - lp) * a
                gain += (target - gain) * 0.0008
                seed = seed &* 1664525 &+ 1013904223
                let nz = Float(Int32(bitPattern: seed)) / Float(Int32.max)
                n1 += (nz - n1) * 0.45; n2 += (n1 - n2) * 0.45      // crude band-pass around 2-3 kHz
                sg += (sTarget - sg) * 0.002
                out[i] = lp * gain + (n1 - n2) * sg
            }
            return noErr
        }
        engine.attach(src)
        engine.connect(src, to: engine.mainMixerNode, format: format)
        for _ in 0..<5 {
            let p = AVAudioPlayerNode(); engine.attach(p); engine.connect(p, to: engine.mainMixerNode, format: format); players.append(p)
        }
        engine.attach(music); engine.connect(music, to: engine.mainMixerNode, format: format)
        music.volume = 0.8
        buildBuffers()
        try? engine.start()
    }

    func resume() { if !engine.isRunning { try? engine.start() } }

    // MARK: rendering helpers
    private func buffer(_ dur: Double, _ fill: (inout [Float]) -> Void) -> AVAudioPCMBuffer {
        let n = Int(dur * sr)
        var a = [Float](repeating: 0, count: n)
        fill(&a)
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        a.withUnsafeBufferPointer { src in b.floatChannelData![0].update(from: src.baseAddress!, count: n) }
        return b
    }
    private enum Wave { case sine, square, saw, tri }
    private func tone(_ a: inout [Float], _ f: Float, _ dur: Float, _ w: Wave = .square, _ vol: Float = 0.08, at: Float = 0, to f2: Float = 0) {
        let s0 = Int(at * Float(sr)), n = Int(dur * Float(sr))
        var ph: Float = 0
        for i in 0..<n where s0 + i < a.count {
            let k = Float(i) / Float(n)
            let fr = f2 > 0 ? f * powf(f2 / f, k) : f
            ph += fr / Float(sr); ph -= floor(ph)
            let v: Float
            switch w {
            case .sine: v = sin(2 * .pi * ph)
            case .square: v = ph < 0.5 ? 1 : -1
            case .saw: v = 2 * ph - 1
            case .tri: v = 4 * abs(ph - 0.5) - 1
            }
            a[s0 + i] += v * vol * expf(-5 * k)
        }
    }
    private func noise(_ a: inout [Float], _ dur: Float, _ vol: Float, smooth: Float = 0.3, at: Float = 0, highpass: Bool = false) {
        let s0 = Int(at * Float(sr)), n = Int(dur * Float(sr))
        var l: Float = 0
        for i in 0..<n where s0 + i < a.count {
            let k = Float(i) / Float(n), r = Float.random(in: -1...1)
            l += (r - l) * smooth
            a[s0 + i] += (highpass ? r - l : l) * vol * expf(-5 * k)
        }
    }

    private func buildBuffers() {
        buffers[.coin] = buffer(0.25) { tone(&$0, 988, 0.07, .square, 0.12); tone(&$0, 1319, 0.14, .square, 0.12, at: 0.06) }
        buffers[.beep] = buffer(0.2) { tone(&$0, 660, 0.18, .sine, 0.3) }
        buffers[.go] = buffer(0.45) { tone(&$0, 1320, 0.4, .sine, 0.32) }
        buffers[.boost] = buffer(0.6) { noise(&$0, 0.6, 0.5, smooth: 0.6); tone(&$0, 220, 0.5, .saw, 0.1, to: 660) }
        buffers[.crash] = buffer(0.4) { noise(&$0, 0.35, 0.9, smooth: 0.12); tone(&$0, 90, 0.25, .square, 0.2, to: 40) }
        buffers[.thud] = buffer(0.35) { noise(&$0, 0.3, 0.9, smooth: 0.05) }
        buffers[.bump] = buffer(0.15) { noise(&$0, 0.12, 0.4, smooth: 0.15) }
        buffers[.skid] = buffer(0.5) { noise(&$0, 0.5, 0.3, smooth: 0.8, highpass: true) }
        buffers[.jump] = buffer(0.3) { tone(&$0, 300, 0.25, .tri, 0.2, to: 800) }
        buffers[.land] = buffer(0.2) { noise(&$0, 0.15, 0.6, smooth: 0.08) }
        buffers[.click] = buffer(0.05) { tone(&$0, 1500, 0.03, .sine, 0.1) }
        buffers[.cp] = buffer(0.3) { tone(&$0, 880, 0.09, .square, 0.12); tone(&$0, 1175, 0.18, .square, 0.12, at: 0.08) }
        buffers[.repair] = buffer(0.35) { tone(&$0, 523, 0.1, .tri, 0.2); tone(&$0, 784, 0.2, .tri, 0.2, at: 0.1) }
        buffers[.turbo] = buffer(0.4) { tone(&$0, 400, 0.3, .saw, 0.12, to: 1200); noise(&$0, 0.35, 0.3, smooth: 0.7) }
        buffers[.shift] = buffer(0.1) { tone(&$0, 1800, 0.04, .square, 0.1); noise(&$0, 0.08, 0.2, highpass: true) }
        buffers[.win] = buffer(0.8) { b in for (i, f) in [523, 659, 784, 1047].enumerated() { tone(&b, Float(f), 0.25, .square, 0.12, at: Float(i) * 0.12) } }
        buffers[.lose] = buffer(0.9) { b in for (i, f) in [392, 330, 262].enumerated() { tone(&b, Float(f), 0.3, .tri, 0.2, at: Float(i) * 0.18) } }
        buffers[.out] = buffer(0.45) { tone(&$0, 300, 0.4, .saw, 0.14, to: 100) }
        // music: 32 eighth notes at 132 bpm, looped
        let step: Float = 60 / 132 / 2
        let bass: [Float] = [110, 110, 130.8, 110, 98, 98, 82.4, 98], arp: [Float] = [440, 523.3, 659.3, 523.3]
        musicBuf = buffer(Double(step * 32)) { b in
            for st in 0..<32 {
                let at = Float(st) * step
                tone(&b, bass[(st / 2) % 8], step * 0.9, .square, 0.05, at: at)
                noise(&b, 0.04, st % 2 == 1 ? 0.03 : 0.06, at: at, highpass: true)
                if st % 4 == 2 { tone(&b, arp[(st / 4) % 4], step * 1.5, .tri, 0.05, at: at) }
            }
        }
    }

    func play(_ s: SFX) {
        guard soundOn, let b = buffers[s] else { return }
        resume()
        let p = players[next]; next = (next + 1) % players.count
        p.scheduleBuffer(b, at: nil, options: .interrupts, completionHandler: nil)
        if !p.isPlaying { p.play() }
    }

    func setMusic(_ on: Bool) {
        let want = on && musicOn && soundOn
        guard want != musicPlaying, let b = musicBuf else { return }
        musicPlaying = want
        if want { resume(); music.scheduleBuffer(b, at: nil, options: .loops, completionHandler: nil); music.play() }
        else { music.stop() }
    }
}
