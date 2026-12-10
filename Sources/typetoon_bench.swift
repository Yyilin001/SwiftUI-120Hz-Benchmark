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

// MARK: - 50 Distinct 18-Part Vector Characters (unique silhouette + palette per character)

struct VectorPart {
    let points: [CGPoint] // normalized 0..100
    let colorTop: NSColor
    let colorBottom: NSColor
}

let characterCatalog: [[VectorPart]] = (0..<50).map { charIdx in
    let baseHue = CGFloat((charIdx * 37) % 100) / 100.0
    let sides = 4 + (charIdx % 4) // 4..7 vertex polygons
    let angleOffset = Double(charIdx) * 0.23
    return (0..<18).map { i in
        let angle = angleOffset + Double(i) * (2.0 * .pi / 18.0)
        let rad = 14.0 + Double((i + charIdx) % 5) * 3.2
        let cx = 50.0 + cos(angle) * rad
        let cy = 50.0 + sin(angle) * rad
        let r = 13.0 + Double((i * 3 + charIdx) % 5) * 3.5
        let pts = (0..<sides).map { k -> CGPoint in
            let a = angle + Double(k) * (2.0 * .pi / Double(sides))
            return CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r)
        }
        let hue = (baseHue + CGFloat(i) * 0.025).truncatingRemainder(dividingBy: 1.0)
        return VectorPart(
            points: pts,
            colorTop: NSColor(calibratedHue: hue, saturation: 0.72, brightness: 0.96, alpha: 0.95),
            colorBottom: NSColor(calibratedHue: hue, saturation: 0.88, brightness: 0.60, alpha: 0.95)
        )
    }
}

func renderCharacterCGImage(parts: [VectorPart], side: CGFloat, scale: CGFloat) -> CGImage {
    let w = Int(side * scale)
    let h = Int(side * scale)
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.scaleBy(x: scale, y: scale)
    let step = side / 100.0
    for part in parts {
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

// MARK: - 5 Mixed Movement Kinds across the 50 Characters

enum MoveKind: Int, CaseIterable {
    case hardFall = 0
    case spinBounce = 1
    case pulseHop = 2
    case pendulumSwing = 3
    case shakeDrop = 4
}

struct AnimPose {
    var offsetX: CGFloat = 0.0
    var offsetY: CGFloat = 0.0
    var scaleX: CGFloat = 1.0
    var scaleY: CGFloat = 1.0
    var degrees: Double = 0.0
    var opacity: Double = 1.0
    var dustSpread: CGFloat = 0.0
    var dustAlpha: Double = 0.0

    static func evaluate(kind: MoveKind, at t: Double, phase: Double, side: CGFloat = 90.0) -> AnimPose {
        let local = (t + phase).truncatingRemainder(dividingBy: 3.0)
        let dropDist = side * 0.475
        switch kind {
        case .hardFall:
            if local < 0.9 {
                let u = local / 0.9
                return AnimPose(offsetY: -dropDist * CGFloat(1.0 - u * u), scaleX: CGFloat(1.0 - 0.06 * u), scaleY: CGFloat(1.0 + 0.08 * u), degrees: -6.0 * (1.0 - u), opacity: 0.85 + 0.15 * u)
            } else {
                let dt = local - 0.9
                let decay = exp(-2.2 * dt)
                let hop = abs(sin(dt * .pi * 2.4)) * Double(dropDist * 0.45) * decay
                let ring = cos(dt * 14.0) * exp(-4.5 * dt)
                return AnimPose(
                    offsetY: CGFloat(-hop),
                    scaleX: CGFloat(max(0.65, 1.0 + 0.55 * ring)),
                    scaleY: CGFloat(max(0.45, 1.0 - 0.55 * ring)),
                    degrees: sin(dt * 8.0) * 12.0 * decay,
                    opacity: 1.0,
                    dustSpread: CGFloat(min(dt, 0.75) * 32.0),
                    dustAlpha: max(0.0, 1.0 - dt / 0.75) * 0.55
                )
            }
        case .spinBounce:
            let s = sin(local * .pi * 2.0 / 1.5)
            return AnimPose(
                offsetY: CGFloat(-abs(s) * 28.0),
                scaleX: CGFloat(1.0 + 0.14 * s),
                scaleY: CGFloat(1.0 - 0.14 * s),
                degrees: (local / 3.0) * 360.0,
                opacity: 0.9 + 0.1 * abs(s),
                dustSpread: CGFloat((1.0 - abs(s)) * 22.0),
                dustAlpha: max(0.0, 0.35 - abs(s) * 0.35)
            )
        case .pulseHop:
            let p = sin(local * .pi * 2.0)
            let hop = abs(sin(local * .pi)) * 22.0
            return AnimPose(
                offsetY: CGFloat(-hop),
                scaleX: CGFloat(1.0 + 0.25 * p),
                scaleY: CGFloat(1.0 + 0.25 * p),
                degrees: p * 8.0,
                opacity: 0.75 + 0.25 * abs(p),
                dustSpread: CGFloat(abs(p) * 18.0),
                dustAlpha: max(0.0, 0.4 - hop / 40.0)
            )
        case .pendulumSwing:
            let sw = sin(local * .pi * 2.0 / 3.0)
            return AnimPose(
                offsetX: CGFloat(sw * 24.0),
                offsetY: CGFloat(-abs(sw) * 10.0),
                scaleX: 1.0,
                scaleY: 1.0,
                degrees: sw * 28.0,
                opacity: 1.0,
                dustSpread: CGFloat(abs(sw) * 16.0),
                dustAlpha: abs(sw) * 0.3
            )
        case .shakeDrop:
            if local < 0.6 {
                let sh = sin(local * 45.0) * 8.0
                return AnimPose(offsetX: CGFloat(sh), offsetY: -34.0, degrees: sh * 1.4, opacity: 1.0)
            } else {
                let dt = local - 0.6
                let decay = exp(-2.5 * dt)
                let ring = cos(dt * 12.0) * decay
                return AnimPose(
                    offsetY: CGFloat(-abs(sin(dt * 5.0)) * 16.0 * decay),
                    scaleX: CGFloat(1.0 + 0.35 * ring),
                    scaleY: CGFloat(1.0 - 0.35 * ring),
                    degrees: ring * 10.0,
                    opacity: 1.0,
                    dustSpread: CGFloat(min(dt, 0.7) * 28.0),
                    dustAlpha: max(0.0, 1.0 - dt / 0.7) * 0.5
                )
            }
        }
    }
}

final class BenchCounters {
    static var bodyRuns: Int = 0
}

// MARK: - Mode A: Anti-pattern SwiftUI (50 unique characters, 5 mixed moves, 50x Timeline + .environment + redrawn Canvas + 200 Dust)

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
    let parts: [VectorPart]
    let side: CGFloat

    var body: some View {
        let _ = { BenchCounters.bodyRuns += 1 }()
        Canvas { context, size in
            let step = min(size.width, size.height) / 100.0
            let alphaMod = 0.85 + 0.15 * abs(sin(written + painted))
            context.addFilter(.shadow(color: .black.opacity(0.25), radius: 2, y: 2))
            for part in parts {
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
                let kind = MoveKind(rawValue: idx % 5)!
                TimelineView(.animation) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    let pose = AnimPose.evaluate(kind: kind, at: t, phase: Double(idx) * 0.17, side: side)
                    BadCharacterCanvas(parts: characterCatalog[idx], side: side)
                        .environment(\.writtenVal, t)
                        .environment(\.paintedVal, Double(pose.offsetY))
                        .scaleEffect(x: pose.scaleX, y: pose.scaleY)
                        .rotationEffect(.degrees(pose.degrees))
                        .offset(x: pose.offsetX, y: pose.offsetY)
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

// MARK: - Mode B1: Optimized SwiftUI (1x Timeline + 1x Canvas + 50 UNIQUE Cached Textures + 5 Mixed Moves + 200 Dust)

struct ModeB1_SingleCanvasSwiftUI: View {
    let count = 50
    let side: CGFloat = 90
    let sprites: [Image]

    init() {
        // 50 distinct pre-rendered CGImages (one unique bitmap per character)
        self.sprites = characterCatalog.map { parts in
            let cg = renderCharacterCGImage(parts: parts, side: 90, scale: 2.0)
            return Image(decorative: cg, scale: 2.0)
        }
    }

    var body: some View {
        TimelineView(.animation) { timeline in
            let _ = { BenchCounters.bodyRuns += 1 }()
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas(rendersAsynchronously: true) { context, _ in
                let rect = CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
                for idx in 0..<count {
                    let col = idx % 10
                    let row = idx / 10
                    let cx = CGFloat(col) * 118 + 90
                    let cy = CGFloat(row) * 140 + 110
                    let kind = MoveKind(rawValue: idx % 5)!
                    let pose = AnimPose.evaluate(kind: kind, at: t, phase: Double(idx) * 0.17, side: side)
                    let resolved = context.resolve(sprites[idx])

                    context.drawLayer { layerCtx in
                        layerCtx.opacity = pose.opacity
                        layerCtx.translateBy(x: cx + pose.offsetX, y: cy + pose.offsetY)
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

// MARK: - Mode B2: Optimized SwiftUI (100% Pure Vector Equatable Canvas + 50x KeyframeAnimator + 5 Mixed Moves + 200 Dust, ZERO Bitmaps!)

struct PureVectorCharacterView: View, Equatable {
    let charIdx: Int
    let side: CGFloat
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.charIdx == rhs.charIdx && lhs.side == rhs.side }

    var body: some View {
        let parts = characterCatalog[charIdx]
        Canvas { context, size in
            let step = min(size.width, size.height) / 100.0
            context.addFilter(.shadow(color: .black.opacity(0.25), radius: 2, y: 2))
            for part in parts {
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
                        Gradient(colors: [Color(nsColor: part.colorTop), Color(nsColor: part.colorBottom)]),
                        startPoint: CGPoint(x: box.minX, y: box.minY),
                        endPoint: CGPoint(x: box.maxX, y: box.maxY)
                    )
                )
            }
        }
        .frame(width: side, height: side)
    }
}

struct KeyframeMixedCharacter: View {
    let charIdx: Int
    let side: CGFloat
    let kind: MoveKind
    let phaseDelay: Double
    @State private var started = false

    var body: some View {
        KeyframeAnimator(initialValue: AnimPose(), repeating: started) { v in
            let _ = { BenchCounters.bodyRuns += 1 }()
            ZStack {
                PureVectorCharacterView(charIdx: charIdx, side: side)
                    .equatable()
                    .scaleEffect(x: v.scaleX, y: v.scaleY)
                    .rotationEffect(.degrees(v.degrees))
                    .offset(x: v.offsetX, y: v.offsetY)
                    .opacity(v.opacity)

                Group {
                    Circle().fill(Color.gray.opacity(v.dustAlpha)).frame(width: 6, height: 6).offset(x: -(10 + v.dustSpread), y: side * 0.45)
                    Circle().fill(Color.gray.opacity(v.dustAlpha)).frame(width: 6, height: 6).offset(x: -(10 + v.dustSpread * 0.55), y: side * 0.45)
                    Circle().fill(Color.gray.opacity(v.dustAlpha)).frame(width: 6, height: 6).offset(x: 10 + v.dustSpread * 0.55, y: side * 0.45)
                    Circle().fill(Color.gray.opacity(v.dustAlpha)).frame(width: 6, height: 6).offset(x: 10 + v.dustSpread, y: side * 0.45)
                }
            }
        } keyframes: { _ in
            KeyframeTrack(\.offsetX) {
                switch kind {
                case .pendulumSwing:
                    CubicKeyframe(24.0, duration: 0.75)
                    CubicKeyframe(-24.0, duration: 1.5)
                    CubicKeyframe(0.0, duration: 0.75)
                case .shakeDrop:
                    LinearKeyframe(8.0, duration: 0.15)
                    LinearKeyframe(-8.0, duration: 0.15)
                    LinearKeyframe(8.0, duration: 0.15)
                    LinearKeyframe(0.0, duration: 0.15)
                    LinearKeyframe(0.0, duration: 2.4)
                default:
                    LinearKeyframe(0.0, duration: 3.0)
                }
            }
            KeyframeTrack(\.offsetY) {
                switch kind {
                case .hardFall, .shakeDrop:
                    CubicKeyframe(0.0, duration: 0.9)
                    SpringKeyframe(-19.2, duration: 0.35, spring: .smooth)
                    CubicKeyframe(0.0, duration: 0.35)
                    SpringKeyframe(-8.6, duration: 0.30, spring: .smooth)
                    CubicKeyframe(0.0, duration: 1.10)
                case .spinBounce, .pulseHop:
                    CubicKeyframe(-26.0, duration: 0.75)
                    CubicKeyframe(0.0, duration: 0.75)
                    CubicKeyframe(-26.0, duration: 0.75)
                    CubicKeyframe(0.0, duration: 0.75)
                case .pendulumSwing:
                    CubicKeyframe(-10.0, duration: 0.75)
                    CubicKeyframe(0.0, duration: 0.75)
                    CubicKeyframe(-10.0, duration: 0.75)
                    CubicKeyframe(0.0, duration: 0.75)
                }
            }
            KeyframeTrack(\.scaleX) {
                switch kind {
                case .hardFall, .shakeDrop:
                    LinearKeyframe(0.94, duration: 0.88)
                    SpringKeyframe(1.55, duration: 0.14, spring: .bouncy)
                    SpringKeyframe(1.0, duration: 1.98, spring: .bouncy(duration: 0.6, extraBounce: 0.3))
                case .pulseHop:
                    CubicKeyframe(1.25, duration: 0.75)
                    CubicKeyframe(0.82, duration: 0.75)
                    CubicKeyframe(1.25, duration: 0.75)
                    CubicKeyframe(1.0, duration: 0.75)
                default:
                    LinearKeyframe(1.0, duration: 3.0)
                }
            }
            KeyframeTrack(\.scaleY) {
                switch kind {
                case .hardFall, .shakeDrop:
                    LinearKeyframe(1.08, duration: 0.88)
                    SpringKeyframe(0.45, duration: 0.14, spring: .bouncy)
                    SpringKeyframe(1.0, duration: 1.98, spring: .bouncy(duration: 0.6, extraBounce: 0.3))
                case .pulseHop:
                    CubicKeyframe(1.25, duration: 0.75)
                    CubicKeyframe(0.82, duration: 0.75)
                    CubicKeyframe(1.25, duration: 0.75)
                    CubicKeyframe(1.0, duration: 0.75)
                default:
                    LinearKeyframe(1.0, duration: 3.0)
                }
            }
            KeyframeTrack(\.degrees) {
                switch kind {
                case .spinBounce:
                    LinearKeyframe(360.0, duration: 3.0)
                case .pendulumSwing:
                    CubicKeyframe(28.0, duration: 0.75)
                    CubicKeyframe(-28.0, duration: 1.5)
                    CubicKeyframe(0.0, duration: 0.75)
                default:
                    LinearKeyframe(0.0, duration: 0.9)
                    SpringKeyframe(10.0, duration: 0.35, spring: .bouncy)
                    SpringKeyframe(0.0, duration: 1.75, spring: .smooth)
                }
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

struct ModeB2_KeyframePureVectorSwiftUI: View {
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
                let kind = MoveKind(rawValue: idx % 5)!
                KeyframeMixedCharacter(charIdx: idx, side: side, kind: kind, phaseDelay: Double(idx % 10) * 0.04)
                    .position(x: x, y: y)
            }
        }
        .frame(width: 1280, height: 800)
    }
}

// MARK: - Mode C1/C2: Core Animation Baseline (Bitmap vs Exact Typetoon 2,700 Pure-Vector Layers + 5 Mixed Moves + 200 Dust)

final class CoreAnimationStageView: NSView {
    let usePureVectorLayers: Bool
    init(frame: NSRect, usePureVectorLayers: Bool) {
        self.usePureVectorLayers = usePureVectorLayers
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        setupLayers()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func setupLayers() {
        guard let root = layer else { return }
        let cycle: CFTimeInterval = 3.0
        let side: CGFloat = 90
        let step = side / 100.0

        for idx in 0..<50 {
            let col = idx % 10
            let row = idx / 10
            let x = CGFloat(col) * 118 + 90
            let y = 800 - (CGFloat(row) * 140 + 110)
            let timeOffset = CFTimeInterval(idx % 10) * 0.17
            let kind = MoveKind(rawValue: idx % 5)!

            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            l.position = CGPoint(x: x, y: y)
            if usePureVectorLayers {
                // Exact Typetoon vector layer tree: CALayer(shadowPath) + CAGradientLayer + CAShapeLayer mask
                for part in characterCatalog[idx] {
                    let path = CGMutablePath()
                    for (k, p) in part.points.enumerated() {
                        let pt = CGPoint(x: p.x * step, y: p.y * step)
                        if k == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                    }
                    path.closeSubpath()
                    let box = path.boundingBoxOfPath
                    guard !box.isNull else { continue }

                    let partLayer = CALayer()
                    partLayer.frame = CGRect(x: 0, y: 0, width: side, height: side)
                    partLayer.shadowPath = path
                    partLayer.shadowColor = NSColor.black.withAlphaComponent(0.25).cgColor
                    partLayer.shadowOpacity = 1
                    partLayer.shadowRadius = 2
                    partLayer.shadowOffset = CGSize(width: 0, height: -2)

                    let across = max(box.width, box.height)
                    let grad = CAGradientLayer()
                    grad.frame = CGRect(x: box.midX - across / 2, y: box.midY - across / 2, width: across, height: across)
                    grad.colors = [part.colorTop.cgColor, part.colorBottom.cgColor]
                    grad.startPoint = CGPoint(x: 0, y: 0)
                    grad.endPoint = CGPoint(x: 1, y: 1)

                    let mask = CAShapeLayer()
                    mask.frame = grad.bounds
                    var shift = CGAffineTransform(translationX: -grad.frame.minX, y: -grad.frame.minY)
                    mask.path = path.copy(using: &shift)
                    mask.fillColor = CGColor(gray: 0, alpha: 1)
                    grad.mask = mask

                    partLayer.sublayers = [grad]
                    l.addSublayer(partLayer)
                }
            } else {
                // 50 unique pre-rendered CGImages
                let cg = renderCharacterCGImage(parts: characterCatalog[idx], side: side, scale: 2.0)
                l.contents = cg
                l.contentsScale = 2.0
            }
            root.addSublayer(l)

            var anims: [CAAnimation] = []
            switch kind {
            case .hardFall, .shakeDrop:
                let drop = CABasicAnimation(keyPath: "transform.translation.y")
                drop.fromValue = 42.75; drop.toValue = 0.0; drop.beginTime = 0.0; drop.duration = 0.9
                drop.timingFunction = CAMediaTimingFunction(controlPoints: 1/3, 0, 2/3, 1/3)
                let hop = CASpringAnimation(keyPath: "transform.translation.y")
                hop.fromValue = 19.2; hop.toValue = 0.0; hop.mass = 1; hop.stiffness = 140; hop.damping = 10; hop.beginTime = 0.9; hop.duration = 2.1
                let sx = CASpringAnimation(keyPath: "transform.scale.x")
                sx.fromValue = 1.55; sx.toValue = 1.0; sx.mass = 1; sx.stiffness = 220; sx.damping = 12; sx.beginTime = 0.9; sx.duration = 2.1
                let sy = CASpringAnimation(keyPath: "transform.scale.y")
                sy.fromValue = 0.45; sy.toValue = 1.0; sy.mass = 1; sy.stiffness = 220; sy.damping = 12; sy.beginTime = 0.9; sy.duration = 2.1
                anims = [drop, hop, sx, sy]
            case .spinBounce:
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0; spin.toValue = 2.0 * Double.pi; spin.duration = cycle
                let bounce = CAKeyframeAnimation(keyPath: "transform.translation.y")
                bounce.values = [0, 26, 0, 26, 0]; bounce.duration = cycle
                anims = [spin, bounce]
            case .pulseHop:
                let pulse = CAKeyframeAnimation(keyPath: "transform.scale")
                pulse.values = [1.0, 1.25, 0.82, 1.25, 1.0]; pulse.duration = cycle
                let hop = CAKeyframeAnimation(keyPath: "transform.translation.y")
                hop.values = [0, 22, 0, 22, 0]; hop.duration = cycle
                anims = [pulse, hop]
            case .pendulumSwing:
                let swingX = CAKeyframeAnimation(keyPath: "transform.translation.x")
                swingX.values = [0, 24, 0, -24, 0]; swingX.duration = cycle
                let rot = CAKeyframeAnimation(keyPath: "transform.rotation.z")
                rot.values = [0, 0.49, 0, -0.49, 0]; rot.duration = cycle
                anims = [swingX, rot]
            }

            let group = CAAnimationGroup()
            group.animations = anims
            group.duration = cycle
            group.repeatCount = .infinity
            group.timeOffset = timeOffset
            l.add(group, forKey: "move")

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
                spread.fromValue = 0; spread.toValue = dir * 26.0 * mag; spread.beginTime = 0.9; spread.duration = 0.75
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [0.0, 0.0, 0.55, 0.0, 0.0]; fade.keyTimes = [0.0, 0.295, 0.30, 0.55, 1.0]; fade.duration = cycle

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
        window.title = "50 Unique Characters + 5 Mixed Movements + 200 Dust Benchmark"
        super.init()
    }

    @objc func onTick(_ link: CADisplayLink) {
        timestamps.append(link.timestamp)
    }

    func runAll() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        let cases: [(String, () -> NSView)] = [
            ("A_Bad_SwiftUI (50 Unique, 5 Moves, 50x Timeline + Env + Canvas)", { NSHostingView(rootView: ModeA_BadSwiftUI()) }),
            ("B1_Opt_SwiftUI (50 Unique Bitmaps, 5 Moves, 1x Batched Canvas)", { NSHostingView(rootView: ModeB1_SingleCanvasSwiftUI()) }),
            ("B2_Opt_SwiftUI_PureVector (0 Bitmaps, 5 Moves, 50x Keyframe)", { NSHostingView(rootView: ModeB2_KeyframePureVectorSwiftUI()) }),
            ("C1_CA_Bitmap (50 Unique Bitmaps, 5 Mixed CAAnimationGroups)", { CoreAnimationStageView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), usePureVectorLayers: false) }),
            ("C2_CA_PureVector (2700 Layers, 5 Mixed CAAnimationGroups)", { CoreAnimationStageView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), usePureVectorLayers: true) }),
        ]

        func runNext(_ idx: Int) {
            guard idx < cases.count else {
                print("\n=== BENCHMARK SUMMARY (macOS Release -O, 1280x800, 50 Unique 18-Poly Characters + 5 Mixed Moves + 200 Dust) ===")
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
