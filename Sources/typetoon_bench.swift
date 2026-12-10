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

// Pre-rendered character CGImage (used by Optimized SwiftUI B1 & B2)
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

// Pose math identical across all modes
struct Pose {
    let offsetY: CGFloat
    let scaleX: CGFloat
    let scaleY: CGFloat
    let degrees: Double
    let opacity: Double
    let dustCount: Int

    static func evaluate(at t: Double, phase: Double) -> Pose {
        let local = (t + phase).truncatingRemainder(dividingBy: 3.0)
        let s = sin(local * .pi * 2.0 / 3.0)
        let c = cos(local * .pi * 2.0 / 3.0)
        return Pose(
            offsetY: CGFloat(s * 24.0),
            scaleX: CGFloat(1.0 + 0.18 * c),
            scaleY: CGFloat(1.0 - 0.18 * c),
            degrees: s * 14.0,
            opacity: 0.75 + 0.25 * abs(c),
            dustCount: 4
        )
    }
}

// Global body counter for measurement
final class BenchCounters {
    static var bodyRuns: Int = 0
}

// MARK: - Mode A: Typetoon 1.0 Anti-pattern SwiftUI
// - 50 individual TimelineViews
// - Per-frame .environment writes
// - Redraws 18 polygons with gradients + shadow in SwiftUI.Canvas every frame
// - .overlay ForEach dust circles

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
                    let pose = Pose.evaluate(at: t, phase: Double(idx) * 0.17)
                    BadCharacterCanvas(side: side)
                        .environment(\.writtenVal, t)
                        .environment(\.paintedVal, Double(pose.offsetY))
                        .scaleEffect(x: pose.scaleX, y: pose.scaleY)
                        .rotationEffect(.degrees(pose.degrees))
                        .offset(x: 0, y: pose.offsetY)
                        .opacity(pose.opacity)
                        .overlay {
                            ForEach(0..<pose.dustCount, id: \.self) { d in
                                Circle()
                                    .fill(Color.gray.opacity(0.35))
                                    .frame(width: 6, height: 6)
                                    .offset(x: CGFloat(d - 2) * 10, y: side * 0.45)
                            }
                        }
                }
                .position(x: x, y: y)
            }
        }
        .frame(width: 1280, height: 800)
    }
}

// MARK: - Mode B1: Guide-Optimized Pure SwiftUI (Single TimelineView + Single Canvas + Pre-rendered Texture)
// - 1 TimelineView (leaf) + 1 Canvas node for ALL 50 characters + ALL 200 dust particles
// - Static 18-part fox pre-rendered once to CGImage (resolved once inside Canvas)
// - Zero .environment writes, zero ForEach nodes, 1 body per frame total!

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
                    let pose = Pose.evaluate(at: t, phase: Double(idx) * 0.17)

                    context.drawLayer { layerCtx in
                        layerCtx.opacity = pose.opacity
                        layerCtx.translateBy(x: cx, y: cy + pose.offsetY)
                        layerCtx.rotate(by: .degrees(pose.degrees))
                        layerCtx.scaleBy(x: pose.scaleX, y: pose.scaleY)
                        layerCtx.draw(resolved, in: rect)
                    }
                    // Dust drawn directly in same Canvas (0 View nodes!)
                    for d in 0..<pose.dustCount {
                        let dx = cx + CGFloat(d - 2) * 10 - 3
                        let dy = cy + pose.offsetY + side * 0.45 - 3
                        context.fill(Path(ellipseIn: CGRect(x: dx, y: dy, width: 6, height: 6)), with: .color(.gray.opacity(0.35)))
                    }
                }
            }
        }
        .frame(width: 1280, height: 800)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Mode B2: Guide-Optimized Pure SwiftUI (Declarative withAnimation + Pre-rendered Image, ZERO TimelineView, ZERO per-frame body!)

struct AnimatedDeclarativeFox: View {
    let sprite: Image
    let side: CGFloat
    let delay: Double
    @State private var active = false

    var body: some View {
        let _ = { BenchCounters.bodyRuns += 1 }()
        sprite
            .resizable()
            .frame(width: side, height: side)
            .scaleEffect(x: active ? 1.18 : 0.82, y: active ? 0.82 : 1.18)
            .rotationEffect(.degrees(active ? 14 : -14))
            .offset(y: active ? 24 : -24)
            .opacity(active ? 1.0 : 0.75)
            .onAppear {
                withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true).delay(delay)) {
                    active = true
                }
            }
    }
}

struct ModeB2_DeclarativeSwiftUI: View {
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
                AnimatedDeclarativeFox(sprite: sprite, side: side, delay: Double(idx % 10) * 0.12)
                    .position(x: x, y: y)
            }
        }
        .frame(width: 1280, height: 800)
    }
}

// MARK: - Mode C: Core Animation Baseline (50 CALayers + CABasicAnimation pushed once to Render Server)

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
        for idx in 0..<50 {
            let col = idx % 10
            let row = idx / 10
            let x = CGFloat(col) * 118 + 90
            let y = 800 - (CGFloat(row) * 140 + 110)

            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: 90, height: 90)
            l.position = CGPoint(x: x, y: y)
            l.contents = cg
            l.contentsScale = 2.0
            root.addSublayer(l)

            let move = CABasicAnimation(keyPath: "position.y")
            move.fromValue = y - 24
            move.toValue = y + 24
            move.duration = 1.5
            move.autoreverses = true
            move.repeatCount = .infinity
            move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            l.add(move, forKey: "move")

            let rot = CABasicAnimation(keyPath: "transform.rotation.z")
            rot.fromValue = -14.0 * .pi / 180.0
            rot.toValue = 14.0 * .pi / 180.0
            rot.duration = 1.5
            rot.autoreverses = true
            rot.repeatCount = .infinity
            rot.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            l.add(rot, forKey: "rot")

            let sx = CABasicAnimation(keyPath: "transform.scale.x")
            sx.fromValue = 0.82
            sx.toValue = 1.18
            sx.duration = 1.5
            sx.autoreverses = true
            sx.repeatCount = .infinity
            l.add(sx, forKey: "sx")

            let op = CABasicAnimation(keyPath: "opacity")
            op.fromValue = 0.75
            op.toValue = 1.0
            op.duration = 1.5
            op.autoreverses = true
            op.repeatCount = .infinity
            l.add(op, forKey: "op")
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
        window.title = "Typetoon 50-Character Benchmark"
        super.init()
    }

    @objc func onTick(_ link: CADisplayLink) {
        timestamps.append(link.timestamp)
    }

    func runAll() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        let cases: [(String, () -> NSView)] = [
            ("A_Bad_SwiftUI (50x Timeline + Env + 18-poly Canvas + ForEach)", { NSHostingView(rootView: ModeA_BadSwiftUI()) }),
            ("B1_Opt_SwiftUI (1x Timeline + 1x Canvas + Cached Texture)", { NSHostingView(rootView: ModeB1_SingleCanvasSwiftUI()) }),
            ("B2_Opt_SwiftUI (withAnimation + Cached Image, 0 Timeline)", { NSHostingView(rootView: ModeB2_DeclarativeSwiftUI()) }),
            ("C_CoreAnimation (50x CALayer + CABasicAnimation)", { CoreAnimationStageView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800)) }),
        ]

        func runNext(_ idx: Int) {
            guard idx < cases.count else {
                print("\n=== BENCHMARK SUMMARY (macOS Release -O, 1280x800, 50 Animated 18-Poly Characters) ===")
                for r in results { print(r) }
                fflush(stdout)
                exit(0)
            }

            let (name, factory) = cases[idx]
            BenchCounters.bodyRuns = 0
            window.contentView = factory()

            // 0.6s settle warm-up
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                self.timestamps.removeAll()
                BenchCounters.bodyRuns = 0
                let cpuStart = currentProcessCPUTimeSec()
                let wallStart = CACurrentMediaTime()

                let link = self.window.displayLink(target: self, selector: #selector(self.onTick(_:)))
                link.add(to: .main, forMode: .common)
                self.displayLink = link

                // 2.5s measurement window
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
                        format: "%-62s | FPS: %5.1f | MaxGap: %5.1f ms | CPU: %5.1f%% | PhysMem: %5.1f MB | BodyRuns: %d",
                        (name as NSString).utf8String!, fps, maxGapMs, cpuPct, memMB, bodyRuns
                    )
                    self.results.append(line)
                    print(line)
                    fflush(stdout)
                    // Clear view between cases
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
