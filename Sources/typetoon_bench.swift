import AppKit
import SwiftUI
import QuartzCore
import Darwin

// MARK: - Telemetry (same metrics as Typetoon post: phys_footprint + process CPU% + DisplayLink FPS)

func currentPhysFootprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let kerr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    guard kerr == KERN_SUCCESS else { return 0 }
    return Double(info.phys_footprint) / (1024.0 * 1024.0)
}

func currentProcessCPUTimeSec() -> Double {
    var ru = rusage()
    getrusage(RUSAGE_SELF, &ru)
    let user = Double(ru.ru_utime.tv_sec) + Double(ru.ru_utime.tv_usec) / 1_000_000.0
    let sys = Double(ru.ru_stime.tv_sec) + Double(ru.ru_stime.tv_usec) / 1_000_000.0
    return user + sys
}

// MARK: - 18-part Vector Fox Model (mirrors Typetoon's 18-polygon character)

struct VectorPart {
    let points: [CGPoint] // normalized 0..100
    let colorTop: NSColor
    let colorBottom: NSColor
}

let foxParts: [VectorPart] = (0..<18).map { i in
    let angle = Double(i) * (2.0 * .pi / 18.0)
    let cx = 50.0 + cos(angle) * 18.0
    let cy = 50.0 + sin(angle) * 18.0
    let r = 16.0 + Double(i % 4) * 5.0
    let pts = (0..<5).map { k -> CGPoint in
        let a = angle + Double(k) * (2.0 * .pi / 5.0)
        return CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r)
    }
    let hue = CGFloat((i * 17) % 100) / 100.0
    return VectorPart(
        points: pts,
        colorTop: NSColor(calibratedHue: hue, saturation: 0.75, brightness: 0.95, alpha: 0.95),
        colorBottom: NSColor(calibratedHue: hue, saturation: 0.85, brightness: 0.65, alpha: 0.95)
    )
}

func renderCharacterCGImage(side: CGFloat, scale: CGFloat) -> CGImage {
    let w = Int(side * scale)
    let h = Int(side * scale)
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.scaleBy(x: scale, y: scale)
    let step = side / 100.0
    for part in foxParts {
        ctx.saveGState()
        let path = CGMutablePath()
        for (idx, p) in part.points.enumerated() {
            let pt = CGPoint(x: p.x * step, y: p.y * step)
            if idx == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 3, color: NSColor.black.withAlphaComponent(0.25).cgColor)
        ctx.addPath(path)
        ctx.clip()
        let grad = CGGradient(
            colorsSpace: cs,
            colors: [part.colorTop.cgColor, part.colorBottom.cgColor] as CFArray,
            locations: [0, 1]
        )!
        let box = path.boundingBoxOfPath
        ctx.drawLinearGradient(grad, start: CGPoint(x: box.minX, y: box.minY), end: CGPoint(x: box.maxX, y: box.maxY), options: [])
        ctx.restoreGState()
    }
    return ctx.makeImage()!
}

// MARK: - Faithful 3-Second "Hard Fall" Physics (0.9s quadratic drop + impact squash +55%/-55% + 2.1s damped hops + dust)

struct HardFallPose {
    var offsetY: CGFloat = -42.75
    var scaleX: CGFloat = 1.0
    var scaleY: CGFloat = 1.0
    var degrees: Double = 0.0
    var opacity: Double = 1.0
    var dustSpread: CGFloat = 0.0
    var dustAlpha: Double = 0.0

    static func evaluate(at t: Double, phase: Double, side: CGFloat = 90.0) -> HardFallPose {
        let local = (t + phase).truncatingRemainder(dividingBy: 3.0)
        let dropDist = side * 0.475 // 42.75 pt for side=90 (matches Typetoon 0.475 * side)
        if local < 0.9 {
            let u = local / 0.9
            let y = -dropDist * CGFloat(1.0 - u * u)
            return HardFallPose(
                offsetY: y,
                scaleX: CGFloat(1.0 - 0.06 * u),
                scaleY: CGFloat(1.0 + 0.08 * u),
                degrees: -6.0 * (1.0 - u),
                opacity: 0.85 + 0.15 * u,
                dustSpread: 0,
                dustAlpha: 0
            )
        } else {
            let dt = local - 0.9 // 0 ..< 2.1s
            let decay = exp(-2.2 * dt)
            let hop = abs(sin(dt * .pi * 2.4)) * Double(dropDist * 0.45) * decay
            let ring = cos(dt * 14.0) * exp(-4.5 * dt)
            let sx = max(0.65, 1.0 + 0.55 * ring)
            let sy = max(0.45, 1.0 - 0.55 * ring)
            let rot = sin(dt * 8.0) * 12.0 * decay
            let dustLife = max(0.0, 1.0 - dt / 0.75)
            return HardFallPose(
                offsetY: CGFloat(-hop),
                scaleX: CGFloat(sx),
                scaleY: CGFloat(sy),
                degrees: rot,
                opacity: 1.0,
                dustSpread: CGFloat(min(dt, 0.75) * 32.0),
                dustAlpha: dustLife * 0.55
            )
        }
    }
}

final class BenchCounters {
    static var bodyRuns: Int = 0
}

// MARK: - Mode A: Typetoon 1.0 Anti-pattern SwiftUI
// - 50 individual TimelineViews running Hard Fall
// - Per-frame .environment writes
// - Redraws 18 polygons with gradients + shadow in SwiftUI.Canvas every frame
// - .overlay ForEach drawing 4 impact dust circles per character (200 dust views)

private struct WrittenEnvKey: EnvironmentKey { static let defaultValue: Double = 0 }
private struct PaintedEnvKey: EnvironmentKey { static let defaultValue: Double = 0 }
extension EnvironmentValues {
    var writtenVal: Double {
        get { self[WrittenEnvKey.self] }
        set { self[WrittenEnvKey.self] = newValue }
    }
    var paintedVal: Double {
        get { self[PaintedEnvKey.self] }
        set { self[PaintedEnvKey.self] = newValue }
    }
}

struct BadCharacterCanvas: View {
    @Environment(\.writtenVal) private var written
    @Environment(\.paintedVal) private var painted
    let side: CGFloat

    var body: some View {
        let _ = { BenchCounters.bodyRuns += 1 }()
        Canvas { context, size in
            let step = min(size.width, size.height) / 100.0
            let alphaMod = 0.85 + 0.15 * abs(sin(written + painted))
            context.addFilter(.shadow(color: .black.opacity(0.25), radius: 2, y: 2))
            for part in foxParts {
                var path = Path()
                for (idx, p) in part.points.enumerated() {
                    let pt = CGPoint(x: p.x * step, y: p.y * step)
                    if idx == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                path.closeSubpath()
                let box = path.boundingRect
                context.fill(
                    path,
                    with: .linearGradient(
                        Gradient(colors: [Color(nsColor: part.colorTop).opacity(alphaMod), Color(nsColor: part.colorBottom).opacity(alphaMod)]),
                        startPoint: CGPoint(x: box.minX, y: box.minY),
                        endPoint: CGPoint(x: box.maxX, y: box.maxY)
                    )
                )
            }
        }
        .frame(width: side, height: side)
    }
}

struct ModeA_BadSwiftUI: View {
    let count = 50
    let side: CGFloat = 90

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            ForEach(0..<count, id: \.self) { idx in
                let col = idx % 10
                let row = idx / 10
                let x = CGFloat(col) * 118 + 90
                let y = CGFloat(row) * 140 + 110
                TimelineView(.animation) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    let pose = HardFallPose.evaluate(at: t, phase: Double(idx) * 0.17, side: side)
                    BadCharacterCanvas(side: side)
                        .environment(\.writtenVal, t)
                        .environment(\.paintedVal, Double(pose.offsetY))
                        .scaleEffect(x: pose.scaleX, y: pose.scaleY)
                        .rotationEffect(.degrees(pose.degrees))
                        .offset(x: 0, y: pose.offsetY)
                        .opacity(pose.opacity)
                        .overlay {
                            ForEach(0..<4, id: \.self) { d in
                                let dir: CGFloat = d < 2 ? -1 : 1
                                let mag: CGFloat = (d == 0 || d == 3) ? 1.0 : 0.55
                                Circle()
                                    .fill(Color.gray.opacity(pose.dustAlpha))
                                    .frame(width: 6, height: 6)
                                    .offset(x: dir * (10 + pose.dustSpread * mag), y: side * 0.45)
                            }
                        }
                }
                .position(x: x, y: y)
            }
        }
        .frame(width: 1280, height: 800)
    }
}

// MARK: - Mode B1: Guide-Optimized Pure SwiftUI (Single TimelineView + Single Canvas + Cached Texture + 200 Dust)

struct ModeB1_SingleCanvasSwiftUI: View {
    let count = 50
    let side: CGFloat = 90
    let sprite: Image

    init() {
        let cg = renderCharacterCGImage(side: 90, scale: 2.0)
        self.sprite = Image(decorative: cg, scale: 2.0)
    }

    var body: some View {
        TimelineView(.animation) { timeline in
            let _ = { BenchCounters.bodyRuns += 1 }()
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas(rendersAsynchronously: true) { context, _ in
                let resolved = context.resolve(sprite)
                let rect = CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
                for idx in 0..<count {
                    let col = idx % 10
                    let row = idx / 10
                    let cx = CGFloat(col) * 118 + 90
                    let cy = CGFloat(row) * 140 + 110
                    let pose = HardFallPose.evaluate(at: t, phase: Double(idx) * 0.17, side: side)

                    context.drawLayer { layerCtx in
                        layerCtx.opacity = pose.opacity
                        layerCtx.translateBy(x: cx, y: cy + pose.offsetY)
                        layerCtx.rotate(by: .degrees(pose.degrees))
                        layerCtx.scaleBy(x: pose.scaleX, y: pose.scaleY)
                        layerCtx.draw(resolved, in: rect)
                    }
                    if pose.dustAlpha > 0.01 {
                        for d in 0..<4 {
                            let dir: CGFloat = d < 2 ? -1 : 1
                            let mag: CGFloat = (d == 0 || d == 3) ? 1.0 : 0.55
                            let dx = cx + dir * (10 + pose.dustSpread * mag) - 3
                            let dy = cy + side * 0.45 - 3
                            context.fill(
                                Path(ellipseIn: CGRect(x: dx, y: dy, width: 6, height: 6)),
                                with: .color(.gray.opacity(pose.dustAlpha))
                            )
                        }
                    }
                }
            }
        }
        .frame(width: 1280, height: 800)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Mode B2: Guide-Optimized Pure SwiftUI (Native KeyframeAnimator Hard Fall + Cached Image + 200 Dust, ZERO TimelineView)

struct KeyframeHardFallFox: View {
    let sprite: Image
    let side: CGFloat
    let phaseDelay: Double
    @State private var started = false

    var body: some View {
        KeyframeAnimator(initialValue: HardFallPose(), repeating: started) { v in
            let _ = { BenchCounters.bodyRuns += 1 }()
            ZStack {
                sprite
                    .resizable()
                    .frame(width: side, height: side)
                    .scaleEffect(x: v.scaleX, y: v.scaleY)
                    .rotationEffect(.degrees(v.degrees))
                    .offset(y: v.offsetY)
                    .opacity(v.opacity)

                // 4 impact dust circles driven by same KeyframeAnimator tracks (200 total)
                Group {
                    Circle().fill(Color.gray.opacity(v.dustAlpha)).frame(width: 6, height: 6).offset(x: -(10 + v.dustSpread), y: side * 0.45)
                    Circle().fill(Color.gray.opacity(v.dustAlpha)).frame(width: 6, height: 6).offset(x: -(10 + v.dustSpread * 0.55), y: side * 0.45)
                    Circle().fill(Color.gray.opacity(v.dustAlpha)).frame(width: 6, height: 6).offset(x: 10 + v.dustSpread * 0.55, y: side * 0.45)
                    Circle().fill(Color.gray.opacity(v.dustAlpha)).frame(width: 6, height: 6).offset(x: 10 + v.dustSpread, y: side * 0.45)
                }
            }
        } keyframes: { _ in
            // 0.9s quadratic drop -> 2.1s damped elastic hops (total 3.0s)
            KeyframeTrack(\.offsetY) {
                CubicKeyframe(0.0, duration: 0.9)
                SpringKeyframe(-19.2, duration: 0.35, spring: .smooth)
                CubicKeyframe(0.0, duration: 0.35)
                SpringKeyframe(-8.6, duration: 0.30, spring: .smooth)
                CubicKeyframe(0.0, duration: 0.30)
                SpringKeyframe(-3.2, duration: 0.25, spring: .smooth)
                CubicKeyframe(0.0, duration: 0.55)
            }
            // Impact squash (+55% X / -55% Y) at t = 0.9s then damped ring back to 1.0
            KeyframeTrack(\.scaleX) {
                LinearKeyframe(0.94, duration: 0.88)
                SpringKeyframe(1.55, duration: 0.14, spring: .bouncy)
                SpringKeyframe(1.0, duration: 1.98, spring: .bouncy(duration: 0.6, extraBounce: 0.3))
            }
            KeyframeTrack(\.scaleY) {
                LinearKeyframe(1.08, duration: 0.88)
                SpringKeyframe(0.45, duration: 0.14, spring: .bouncy)
                SpringKeyframe(1.0, duration: 1.98, spring: .bouncy(duration: 0.6, extraBounce: 0.3))
            }
            KeyframeTrack(\.degrees) {
                LinearKeyframe(0.0, duration: 0.9)
                SpringKeyframe(10.0, duration: 0.35, spring: .bouncy)
                SpringKeyframe(-6.0, duration: 0.45, spring: .bouncy)
                SpringKeyframe(0.0, duration: 1.30, spring: .smooth)
            }
            KeyframeTrack(\.dustSpread) {
                LinearKeyframe(0.0, duration: 0.9)
                CubicKeyframe(26.0, duration: 0.75)
                LinearKeyframe(0.0, duration: 1.35)
            }
            KeyframeTrack(\.dustAlpha) {
                LinearKeyframe(0.0, duration: 0.89)
                LinearKeyframe(0.55, duration: 0.02)
                CubicKeyframe(0.0, duration: 0.74)
                LinearKeyframe(0.0, duration: 1.35)
            }
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + phaseDelay) {
                started = true
            }
        }
    }
}

struct ModeB2_KeyframeSwiftUI: View {
    let count = 50
    let side: CGFloat = 90
    let sprite: Image

    init() {
        let cg = renderCharacterCGImage(side: 90, scale: 2.0)
        self.sprite = Image(decorative: cg, scale: 2.0)
    }

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            ForEach(0..<count, id: \.self) { idx in
                let col = idx % 10
                let row = idx / 10
                let x = CGFloat(col) * 118 + 90
                let y = CGFloat(row) * 140 + 110
                KeyframeHardFallFox(sprite: sprite, side: side, phaseDelay: Double(idx % 10) * 0.04)
                    .position(x: x, y: y)
            }
        }
        .frame(width: 1280, height: 800)
    }
}

// MARK: - Mode C: Core Animation Baseline (50x CALayer Hard Fall CAAnimationGroup + CASpringAnimation + 200 Dust Layers)

final class CoreAnimationStageView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        setupLayers()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func setupLayers() {
        guard let root = layer else { return }
        let cg = renderCharacterCGImage(side: 90, scale: 2.0)
        let cycle: CFTimeInterval = 3.0

        for idx in 0..<50 {
            let col = idx % 10
            let row = idx / 10
            let x = CGFloat(col) * 118 + 90
            let y = 800 - (CGFloat(row) * 140 + 110)
            let timeOffset = CFTimeInterval(idx % 10) * 0.17

            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: 90, height: 90)
            l.position = CGPoint(x: x, y: y)
            l.contents = cg
            l.contentsScale = 2.0
            root.addSublayer(l)

            // 0.9s cubic drop + damped hops (matches Typetoon Hard Fall)
            let drop = CABasicAnimation(keyPath: "transform.translation.y")
            drop.fromValue = 42.75
            drop.toValue = 0.0
            drop.beginTime = 0.0
            drop.duration = 0.9
            drop.timingFunction = CAMediaTimingFunction(controlPoints: 1/3, 0, 2/3, 1/3)

            let hop1 = CASpringAnimation(keyPath: "transform.translation.y")
            hop1.fromValue = 19.2
            hop1.toValue = 0.0
            hop1.mass = 1.0
            hop1.stiffness = 140.0
            hop1.damping = 10.0
            hop1.beginTime = 0.9
            hop1.duration = 2.1

            let squashX = CASpringAnimation(keyPath: "transform.scale.x")
            squashX.fromValue = 1.55
            squashX.toValue = 1.0
            squashX.mass = 1.0
            squashX.stiffness = 220.0
            squashX.damping = 12.0
            squashX.beginTime = 0.9
            squashX.duration = 2.1

            let squashY = CASpringAnimation(keyPath: "transform.scale.y")
            squashY.fromValue = 0.45
            squashY.toValue = 1.0
            squashY.mass = 1.0
            squashY.stiffness = 220.0
            squashY.damping = 12.0
            squashY.beginTime = 0.9
            squashY.duration = 2.1

            let rot = CASpringAnimation(keyPath: "transform.rotation.z")
            rot.fromValue = 10.0 * .pi / 180.0
            rot.toValue = 0.0
            rot.mass = 1.0
            rot.stiffness = 120.0
            rot.damping = 9.0
            rot.beginTime = 0.9
            rot.duration = 2.1

            let group = CAAnimationGroup()
            group.animations = [drop, hop1, squashX, squashY, rot]
            group.duration = cycle
            group.repeatCount = .infinity
            group.timeOffset = timeOffset
            l.add(group, forKey: "hardFall")

            // 4 dust CALayers per character (200 total)
            for d in 0..<4 {
                let dir: CGFloat = d < 2 ? -1 : 1
                let mag: CGFloat = (d == 0 || d == 3) ? 1.0 : 0.55
                let dust = CALayer()
                dust.bounds = CGRect(x: 0, y: 0, width: 6, height: 6)
                dust.cornerRadius = 3
                dust.backgroundColor = NSColor.gray.cgColor
                dust.opacity = 0
                dust.position = CGPoint(x: x + dir * 10, y: y - 40.5)
                root.addSublayer(dust)

                let spread = CABasicAnimation(keyPath: "transform.translation.x")
                spread.fromValue = 0
                spread.toValue = dir * 26.0 * mag
                spread.beginTime = 0.9
                spread.duration = 0.75

                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [0.0, 0.0, 0.55, 0.0, 0.0]
                fade.keyTimes = [0.0, 0.295, 0.30, 0.55, 1.0]
                fade.duration = cycle

                let dGroup = CAAnimationGroup()
                dGroup.animations = [spread, fade]
                dGroup.duration = cycle
                dGroup.repeatCount = .infinity
                dGroup.timeOffset = timeOffset
                dust.add(dGroup, forKey: "dust")
            }
        }
    }
}

// MARK: - Benchmark Runner

final class BenchRunner: NSObject {
    let window: NSWindow
    var displayLink: CADisplayLink?
    var timestamps: [CFTimeInterval] = []
    var results: [String] = []

    override init() {
        window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 1280, height: 800),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Typetoon Hard Fall 50-Character + 200-Dust Benchmark"
        super.init()
    }

    @objc func onTick(_ link: CADisplayLink) {
        timestamps.append(link.timestamp)
    }

    func runAll() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        let cases: [(String, () -> NSView)] = [
            ("A_Bad_SwiftUI (50x Timeline + Env + 18-poly Canvas + 200 Dust)", { NSHostingView(rootView: ModeA_BadSwiftUI()) }),
            ("B1_Opt_SwiftUI (1x Timeline + 1x Canvas + Texture + 200 Dust)", { NSHostingView(rootView: ModeB1_SingleCanvasSwiftUI()) }),
            ("B2_Opt_SwiftUI (50x KeyframeAnimator + Texture + 200 Dust)", { NSHostingView(rootView: ModeB2_KeyframeSwiftUI()) }),
            ("C_CoreAnimation (50x CAAnimationGroup + 200 Dust Layers)", { CoreAnimationStageView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800)) }),
        ]

        func runNext(_ idx: Int) {
            guard idx < cases.count else {
                print("\n=== BENCHMARK SUMMARY (macOS Release -O, 1280x800, 50 Hard-Fall 18-Poly Characters + 200 Dust) ===")
                for r in results { print(r) }
                fflush(stdout)
                exit(0)
            }

            let (name, factory) = cases[idx]
            BenchCounters.bodyRuns = 0
            window.contentView = factory()

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                self.timestamps.removeAll()
                BenchCounters.bodyRuns = 0
                let cpuStart = currentProcessCPUTimeSec()
                let wallStart = CACurrentMediaTime()

                let link = self.window.displayLink(target: self, selector: #selector(self.onTick(_:)))
                link.add(to: .main, forMode: .common)
                self.displayLink = link

                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    link.invalidate()
                    self.displayLink = nil
                    let wallElapsed = CACurrentMediaTime() - wallStart
                    let cpuElapsed = currentProcessCPUTimeSec() - cpuStart
                    let cpuPct = (cpuElapsed / wallElapsed) * 100.0
                    let memMB = currentPhysFootprintMB()
                    let bodyRuns = BenchCounters.bodyRuns

                    var fps = 0.0
                    var maxGapMs = 0.0
                    if self.timestamps.count >= 2 {
                        let span = self.timestamps.last! - self.timestamps.first!
                        fps = Double(self.timestamps.count - 1) / span
                        for i in 1..<self.timestamps.count {
                            let gap = (self.timestamps[i] - self.timestamps[i - 1]) * 1000.0
                            if gap > maxGapMs { maxGapMs = gap }
                        }
                    }

                    let line = String(
                        format: "%-64s | FPS: %5.1f | MaxGap: %5.1f ms | CPU: %5.1f%% | PhysMem: %5.1f MB | BodyRuns: %d",
                        (name as NSString).utf8String!, fps, maxGapMs, cpuPct, memMB, bodyRuns
                    )
                    self.results.append(line)
                    print(line)
                    fflush(stdout)
                    self.window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        runNext(idx + 1)
                    }
                }
            }
        }

        runNext(0)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let runner = BenchRunner()
DispatchQueue.main.async { runner.runAll() }
app.run()
