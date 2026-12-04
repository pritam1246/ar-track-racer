import RealityKit
import SwiftUI

// MARK: - colours

extension Color {
    static let accent = Color(red: 0.21, green: 0.82, blue: 1)
    static let gas = Color(red: 0.18, green: 0.82, blue: 0.48)
    static let brake = Color(red: 1, green: 0.3, blue: 0.37)
    static let warn = Color(red: 1, green: 0.69, blue: 0.13)
    static let gold = Color(red: 1, green: 0.79, blue: 0.24)
    static let silver = Color(red: 0.81, green: 0.85, blue: 0.89)
    static let bronze = Color(red: 0.85, green: 0.55, blue: 0.29)
    static let purple = Color(red: 0.71, green: 0.42, blue: 1)
    static let panel = Color(red: 0.055, green: 0.075, blue: 0.12).opacity(0.78)
    static let line = Color.white.opacity(0.14)
}
func medalColor(_ m: Medal) -> Color { m == .gold ? .gold : m == .silver ? .silver : m == .bronze ? .bronze : .brake }

// MARK: - AR view container

#if os(iOS)
struct ARContainer: UIViewRepresentable {
    let game: GameController
    func makeUIView(context: Context) -> ARView { game.arView }
    func updateUIView(_ uiView: ARView, context: Context) {}
}
#else
struct ARContainer: NSViewRepresentable {
    let game: GameController
    func makeNSView(context: Context) -> ARView { game.arView }
    func updateNSView(_ nsView: ARView, context: Context) {}
}
#endif

// MARK: - reusable pieces

/// A button that reports press / release (for GAS, BRAKE, steering and TRACE).
struct HoldButton<Label: View>: View {
    let onChange: (Bool) -> Void
    @ViewBuilder let label: (Bool) -> Label
    @State private var pressed = false
    var body: some View {
        label(pressed)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !pressed { pressed = true; onChange(true) } }
                .onEnded { _ in pressed = false; onChange(false) })
    }
}

struct Panel: ViewModifier {
    var radius: CGFloat = 14
    func body(content: Content) -> some View {
        content.background(Color.panel, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Color.line))
    }
}
extension View { func panel(_ r: CGFloat = 14) -> some View { modifier(Panel(radius: r)) } }

struct PillButton: View {
    let title: String
    var on = false
    var color: Color = .accent
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .heavy)).tracking(0.5)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .foregroundStyle(on ? Color.black : .white)
                .background(on ? color : Color.panel, in: Capsule())
                .overlay(Capsule().stroke(on ? .clear : Color.line))
        }.buttonStyle(.plain)
    }
}

struct BigButton: View {
    let title: String
    var primary = true
    var disabled = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 16, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 14)
                .foregroundStyle(primary ? Color.black : .white)
                .background(primary ? (disabled ? Color.gray.opacity(0.3) : .accent) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(primary ? .clear : Color.line))
        }.buttonStyle(.plain).disabled(disabled)
    }
}

// MARK: - root

struct ContentView: View {
    @StateObject private var game = GameController()

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ARContainer(game: game)
                    .ignoresSafeArea()
                    .simultaneousGesture(orbitGesture)
                    .onTapGesture(coordinateSpace: .local) { pt in game.tap(at: pt) }
                switch game.screen {
                case .landing: LandingView(game: game)
                case .menu: MenuView(game: game)
                case .trace: TraceHUD(game: game)
                case .mark: MarkHUD(game: game)
                case .place: PlaceHUD(game: game)
                case .race: RaceHUD(game: game, width: geo.size.width, height: geo.size.height)
                }
                if let sheet = game.sheet {
                    Color.black.opacity(0.45).ignoresSafeArea()
                    switch sheet {
                    case .pause: PauseView(game: game)
                    case .settings: SettingsView(game: game)
                    case .results: ResultsView(game: game)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var orbitGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { v in
                guard !game.isAR else { return }
                game.orbitDragging = true
                game.orbitTheta += Float(v.velocity.width) * 0.00006
                game.orbitPhi = clampf(game.orbitPhi - Float(v.velocity.height) * 0.00005, 0.25, 1.45)
            }
            .onEnded { _ in game.orbitDragging = false }
    }
}

// MARK: - landing + menu

struct LandingView: View {
    @ObservedObject var game: GameController
    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(red: 0.11, green: 0.16, blue: 0.28), Color(red: 0.04, green: 0.06, blue: 0.09)], center: .top, startRadius: 10, endRadius: 600).ignoresSafeArea()
            VStack(spacing: 10) {
                Image(systemName: "flag.checkered").font(.system(size: 48)).padding(18)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
                (Text("AR Track ") + Text("Racer").foregroundColor(.accent)).font(.system(size: 34, weight: .bold))
                Text("Trace a race track around your room, then race it in augmented reality.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 320).padding(.bottom, 16)
                BigButton(title: "Start AR", disabled: !game.arSupported) { game.startAR() }
                BigButton(title: "Play without AR", primary: false) { game.startPreview() }
                if !game.arSupported {
                    Text("AR needs a real iPhone (the Simulator has no camera). Use Play without AR here.")
                        .font(.footnote).foregroundStyle(Color.warn).multilineTextAlignment(.center).padding(.top, 6)
                }
            }.frame(maxWidth: 320).padding()
        }
    }
}

struct MenuView: View {
    @ObservedObject var game: GameController
    var body: some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Choose a mode").font(.title2.bold())
                    Text(game.menuSubtitle).font(.footnote).foregroundStyle(.secondary).padding(.bottom, 6)
                    if !game.isAR {
                        // track picker (Play without AR only)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 6)], alignment: .leading, spacing: 6) {
                            ForEach(PreviewTrack.allCases) { t in
                                PillButton(title: t.name, on: game.hasTrack && game.previewType == t) { game.pickTrack(t) }
                            }
                        }.padding(.bottom, 8)
                    }
                    ForEach(Mode.allCases) { m in
                        Button { game.choose(m) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: m.icon).font(.title3).frame(width: 42, height: 42).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(m.title).font(.headline)
                                    Text(m.desc).font(.caption).foregroundStyle(.secondary)
                                    if let r = game.record(for: m) { Text(r).font(.caption2.bold()).foregroundStyle(Color.accent) }
                                }
                                Spacer(minLength: 0)
                            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16))
                            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.line))
                        }.buttonStyle(.plain)
                    }
                    HStack {
                        if game.isAR { BigButton(title: game.hasTrack ? "New track" : "Trace a track", primary: false) { game.newTrack() } }
                        if game.hasTrack { BigButton(title: "Mark real objects", primary: false) { game.goMark() } }
                    }.padding(.top, 6)
                    HStack {
                        BigButton(title: "Settings", primary: false) { game.sheet = .settings }
                        BigButton(title: "Quit", primary: false) { game.quit() }
                    }
                }.padding(18).panel(22).padding(16).frame(maxWidth: 460)
            }.frame(maxWidth: .infinity)
        }
    }
}

// MARK: - top bar (status + chips + pause)

struct TopBar: View {
    @ObservedObject var game: GameController
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(game.status).font(.footnote).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .panel().opacity(game.statusShown ? 1 : 0).animation(.easeOut(duration: 0.4), value: game.statusShown)
            if game.isAR {
                VStack(alignment: .trailing, spacing: 6) {
                    chip(game.trackingOK ? "TRACKING" : "LOST", ok: game.trackingOK)
                    if game.anchored { chip("ANCHORED", ok: true) }
                }
            }
            Button { game.pause() } label: {
                Image(systemName: game.screen == .race ? "pause.fill" : "xmark").font(.system(size: 15, weight: .bold)).frame(width: 40, height: 40).panel(12)
            }.buttonStyle(.plain)
        }.padding(.horizontal, 12).padding(.top, 6)
    }
    func chip(_ t: String, ok: Bool) -> some View {
        HStack(spacing: 5) { Circle().fill(ok ? Color.gas : .brake).frame(width: 8, height: 8); Text(t).font(.system(size: 10, weight: .bold)) }
            .padding(.horizontal, 8).padding(.vertical, 5).background(Color.panel, in: Capsule()).overlay(Capsule().stroke(Color.line))
    }
}

// MARK: - trace / mark / place

struct TraceHUD: View {
    @ObservedObject var game: GameController
    var body: some View {
        VStack {
            TopBar(game: game)
            Spacer()
            HStack(alignment: .center) {
                VStack(spacing: 8) {
                    smallButton("Undo") { game.traceUndo() }
                    smallButton("Clear") { game.traceClear() }
                }
                Spacer()
                VStack(spacing: 4) {
                    HoldButton(onChange: { game.tracing = $0 }) { p in
                        Text("HOLD\nTO\nTRACE").font(.system(size: 13, weight: .black)).multilineTextAlignment(.center)
                            .foregroundStyle(p ? Color.black : .white)
                            .frame(width: 104, height: 104)
                            .background(p ? Color.accent : Color.accent.opacity(0.18), in: Circle())
                            .overlay(Circle().stroke(Color.accent, lineWidth: 3))
                            .scaleEffect(p ? 1.06 : 1)
                    }
                    Text(game.traceInfo).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(spacing: 8) {
                    smallButton(game.challengeText, color: .warn) { game.startChallenge() }
                    smallButton("Build ✓", color: .accent, disabled: !game.buildEnabled) { game.build() }
                }
            }.padding(.horizontal, 14).padding(.bottom, 14)
        }
    }
}

func smallButton(_ t: String, color: Color? = nil, disabled: Bool = false, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(t).font(.system(size: 14, weight: .bold)).frame(width: 96).padding(.vertical, 12)
            .foregroundStyle(color == nil ? Color.white : .black)
            .background(color ?? Color.panel, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(color == nil ? Color.line : .clear))
            .opacity(disabled ? 0.45 : 1)
    }.buttonStyle(.plain).disabled(disabled)
}

struct MarkHUD: View {
    @ObservedObject var game: GameController
    var body: some View {
        VStack {
            TopBar(game: game)
            Spacer()
            HStack {
                smallButton("Undo") { game.markUndo() }
                Spacer()
                Text("\(game.markCount) objects").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                smallButton("Done ✓", color: .accent) { game.markDone() }
            }.padding(14)
        }
    }
}

struct PlaceHUD: View {
    @ObservedObject var game: GameController
    var body: some View {
        VStack {
            TopBar(game: game)
            Spacer()
            HStack {
                smallButton("Back") { game.backToMenu() }
                Spacer()
                smallButton("Place ✓", color: .accent, disabled: !game.placeEnabled) { game.placeStrip() }
            }.padding(14)
        }
    }
}

// MARK: - race HUD + controls

struct RaceHUD: View {
    @ObservedObject var game: GameController
    let width: CGFloat, height: CGFloat
    private var b: CGFloat { min(max(54, min(width * 0.19, height * 0.22)), 92) }
    private var isDrag: Bool { game.mode == .drag }

    var body: some View {
        ZStack {
            VStack(spacing: 8) {
                TopBar(game: game)
                HStack(spacing: 6) {
                    ForEach(game.stats) { s in
                        VStack(spacing: 0) {
                            Text(s.label).font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).lineLimit(1)
                            Text(s.value).font(.system(size: s.big ? 22 : 17, weight: .bold)).monospacedDigit().foregroundStyle(s.big ? Color.warn : .white).lineLimit(1)
                        }.frame(maxWidth: .infinity).padding(.vertical, 5).panel(12)
                    }
                }.padding(.horizontal, 12)
                if isDrag { rpmGauge } else { subRow }
                Spacer()
                controls
            }
            Text(game.centerText).font(.system(size: 88, weight: .black)).shadow(radius: 12)
                .opacity(game.centerText.isEmpty ? 0 : 1).scaleEffect(game.centerText.isEmpty ? 0.9 : 1.05)
                .animation(.easeOut(duration: 0.25), value: game.centerText).allowsHitTesting(false)
            VStack {
                Text(game.toastText).font(.system(size: 14, weight: .heavy)).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color.black.opacity(0.8), in: Capsule()).overlay(Capsule().stroke(Color.line))
                    .opacity(game.toastShown ? 1 : 0).animation(.easeOut(duration: 0.25), value: game.toastShown)
                    .padding(.top, 150)
                Spacer()
            }.allowsHitTesting(false)
        }
    }

    private var subRow: some View {
        HStack(spacing: 6) {
            ForEach(game.medalTags) { m in
                Text(m.text).font(.system(size: 11, weight: .heavy)).foregroundStyle(medalColor(m.medal))
                    .padding(.horizontal, 8).padding(.vertical, 4).background(Color.panel, in: Capsule())
            }
            if game.mode == .surv { bar("HEALTH", k: game.health / 100, color: game.health > 50 ? .gas : game.health > 25 ? .warn : .brake).overlay(Capsule().stroke(game.hurtFlash ? Color.brake : .clear, lineWidth: 2)) }
            if game.drifting { bar("DRIFT", k: game.driftK, color: game.driftLevel == 3 ? .purple : game.driftLevel == 2 ? .warn : .accent) }
            if game.slipstream { tag("SLIPSTREAM", .purple) }
            if game.reversing { tag("REVERSE", .panel) }
            if game.offTrack { tag("OFF TRACK", .warn) }
            Spacer(minLength: 0)
        }.padding(.horizontal, 12).frame(height: 22)
    }
    private func bar(_ t: String, k: Float, color: Color) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Color.black.opacity(0.45))
            GeometryReader { g in Capsule().fill(color).frame(width: g.size.width * CGFloat(clampf(k, 0, 1))) }
            Text(t).font(.system(size: 9, weight: .black)).frame(maxWidth: .infinity)
        }.frame(width: 140, height: 14).overlay(Capsule().stroke(Color.line))
    }
    private func tag(_ t: String, _ c: Color) -> some View {
        Text(t).font(.system(size: 11, weight: .heavy)).padding(.horizontal, 8).padding(.vertical, 4).background(c, in: Capsule())
    }
    private var rpmGauge: some View {
        HStack(spacing: 10) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.5))
                    Rectangle().fill(Color.gas.opacity(0.35)).frame(width: g.size.width * 0.16).offset(x: g.size.width * 0.78)
                    Rectangle().fill(Color.brake.opacity(0.45)).frame(width: g.size.width * 0.04).offset(x: g.size.width * 0.96)
                    RoundedRectangle(cornerRadius: 4).fill(game.rpm > 0.94 ? Color.brake : game.rpm >= 0.78 ? Color.gas : .white)
                        .frame(width: g.size.width * CGFloat(game.rpm)).padding(3)
                }.clipShape(RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
            }.frame(height: 22)
            Text("\(game.gear)").font(.system(size: 24, weight: .black)).frame(width: 44, height: 44).panel(12)
        }.padding(.horizontal, 12)
    }

    private func pad<L: View>(_ onChange: @escaping (Bool) -> Void, w: CGFloat? = nil, h: CGFloat? = nil, fill: Color = .panel, active: Color = Color.white.opacity(0.28), stroke: Color = .line, @ViewBuilder _ label: @escaping () -> L) -> some View {
        HoldButton(onChange: onChange) { p in
            label().font(.system(size: max(10, b * 0.17), weight: .black))
                .frame(width: w ?? b, height: h ?? b)
                .background(p ? active : fill, in: RoundedRectangle(cornerRadius: b * 0.28))
                .overlay(RoundedRectangle(cornerRadius: b * 0.28).stroke(stroke))
                .scaleEffect(p ? 0.94 : 1)
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                if !isDrag { PillButton(title: "AUTO", on: game.autoOn) { game.toggleAuto() } }
                if !game.isAR && !isDrag { PillButton(title: "CAM", on: game.chaseCam) { game.chaseCam.toggle() } }
            }
            HStack(alignment: .bottom) {
                if isDrag {
                    Button { game.shift() } label: {
                        VStack(spacing: 2) { Text("SHIFT").font(.system(size: max(12, b * 0.2), weight: .black)); Text("in the green").font(.system(size: 9, weight: .bold)).opacity(0.75) }
                            .frame(width: b * 1.6, height: b * 1.35).foregroundStyle(.white)
                            .background(Color.gold.opacity(0.2), in: RoundedRectangle(cornerRadius: b * 0.28))
                            .overlay(RoundedRectangle(cornerRadius: b * 0.28).stroke(Color.gold))
                    }.buttonStyle(.plain)
                } else {
                    HStack(spacing: 10) {
                        pad(game.setLeft) { Image(systemName: "chevron.left").font(.system(size: b * 0.32, weight: .bold)) }
                        pad(game.setRight) { Image(systemName: "chevron.right").font(.system(size: b * 0.32, weight: .bold)) }
                    }
                }
                Spacer()
                HStack(alignment: .bottom, spacing: 10) {
                    if !isDrag {
                        pad(game.setBrake, fill: Color.brake.opacity(0.18), active: .brake, stroke: .brake) {
                            VStack(spacing: 1) { Text("BRAKE"); Text("drift · reverse").font(.system(size: max(8, b * 0.11), weight: .bold)).opacity(0.75) }
                        }
                    }
                    pad(game.setGas, h: b * 1.35, fill: Color.gas.opacity(0.22), active: .gas, stroke: .gas) { Text("GAS") }
                }
            }.padding(.horizontal, 14)
        }.padding(.bottom, 14)
    }
}

// MARK: - sheets

struct PauseView: View {
    @ObservedObject var game: GameController
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Paused").font(.title2.bold())
            Text(game.mode?.title ?? "").font(.footnote).foregroundStyle(.secondary).padding(.bottom, 6)
            BigButton(title: "Resume") { game.sheet = nil }
            BigButton(title: "Restart", primary: false) { game.restart() }
            BigButton(title: "Change mode", primary: false) { game.endToMenu() }
            BigButton(title: "Settings", primary: false) { game.sheet = .settings }
        }.padding(18).panel(22).padding(16).frame(maxWidth: 420)
    }
}

struct SettingsView: View {
    @ObservedObject var game: GameController
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings").font(.title2.bold()).padding(.bottom, 8)
            toggle("Sound effects", nil, $game.settings.sound)
            toggle("Music", "While racing", $game.settings.music)
            toggle("Vibration", nil, $game.settings.vibration)
            toggle("Tilt steering", "Tilt the phone left / right to steer", $game.settings.tilt)
            toggle("Ghost car", "Time Trial: race your best lap", $game.settings.ghost)
            HStack {
                VStack(alignment: .leading) { Text("Headlights"); Text("Auto turns them on in a dark room (AR)").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Picker("", selection: $game.settings.night) { Text("Auto").tag("auto"); Text("On").tag("on"); Text("Off").tag("off") }
                    .pickerStyle(.segmented).frame(width: 160)
            }.padding(.vertical, 10)
            BigButton(title: "Done") { game.sheet = game.screen == .race ? .pause : nil }.padding(.top, 10)
        }.padding(18).panel(22).padding(16).frame(maxWidth: 440)
    }
    private func toggle(_ t: String, _ sub: String?, _ b: Binding<Bool>) -> some View {
        Toggle(isOn: b) { VStack(alignment: .leading) { Text(t); if let sub { Text(sub).font(.caption).foregroundStyle(.secondary) } } }
            .tint(.accent).padding(.vertical, 8)
    }
}

struct ResultsView: View {
    @ObservedObject var game: GameController
    var body: some View {
        if let r = game.results {
            VStack(alignment: .leading, spacing: 6) {
                Text(r.title).font(.system(size: 28, weight: .bold)).foregroundStyle(r.medal == .none ? Color.brake : medalColor(r.medal))
                if !r.sub.isEmpty { Text(r.sub).font(.footnote).foregroundStyle(.secondary) }
                VStack(spacing: 4) {
                    ForEach(r.rows) { row in
                        HStack { Text(row.label); Spacer(); Text(row.value).bold().monospacedDigit() }
                            .font(.subheadline).padding(.horizontal, 10).padding(.vertical, 7)
                            .background(row.me ? Color.accent.opacity(0.14) : Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                    }
                }.padding(.top, 6)
                HStack {
                    BigButton(title: "Retry") { game.restart() }
                    BigButton(title: "Modes", primary: false) { game.endToMenu() }
                }.padding(.top, 10)
            }.padding(18).panel(22).padding(16).frame(maxWidth: 440)
        }
    }
}
