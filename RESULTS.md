# Raw Benchmark Telemetry (5-Mode: Pure Vector + Bitmap, 50 Unique Characters + 5 Mixed Moves + 200 Dust)

## Test Environment
- **Hardware**: Apple M4 Pro (ProMotion 120 Hz)
- **OS**: macOS 27.2.1 (Build 26B131)
- **Compiler**: `Apple Swift version 6.4.2` (`xcrun swiftc -O` Release mode)
- **Window**: `1280 × 800` points
- **Scene**: 50 **distinct** 18-polygon characters running **5 mixed movement types** (`Hard Fall`, `Spin Bounce`, `Pulse Hop`, `Pendulum Swing`, `Shake Drop`) plus **200 animated impact dust particles**.
- **Modes**:
  - **A**: Anti-pattern SwiftUI (50× `TimelineView` + per-frame `.environment` + redrawn 18-poly `Canvas`)
  - **B1**: Optimized SwiftUI (1× batched `Canvas` + 50 unique pre-rendered bitmaps)
  - **B2**: Optimized SwiftUI (**100% pure vector**, 0 bitmaps: 50× static `Equatable` 18-poly `Canvas` + 50× `KeyframeAnimator`)
  - **C1**: Core Animation (50 unique pre-rendered bitmaps + 5 mixed `CAAnimationGroup`s)
  - **C2**: Core Animation (**100% pure vector**, 2,700 layers: `CALayer(shadowPath)` + `CAGradientLayer` + `CAShapeLayer.mask` + 5 mixed `CAAnimationGroup`s)

## Raw Output

```text
=== BENCHMARK SUMMARY (macOS Release -O, 1280x800, 50 Unique 18-Poly Characters + 5 Mixed Moves + 200 Dust) ===
A_Bad_SwiftUI (50 Unique, 5 Moves, 50x Timeline + Env + Canvas)  | FPS:  39.7 | MaxGap:  42.3 ms | CPU: 102.9% | PhysMem: 273.0 MB | BodyRuns: 12400
B1_Opt_SwiftUI (50 Unique Bitmaps, 5 Moves, 1x Batched Canvas)   | FPS: 120.0 | MaxGap:   8.3 ms | CPU:  13.8% | PhysMem: 278.2 MB | BodyRuns: 301
B2_Opt_SwiftUI_PureVector (0 Bitmaps, 5 Moves, 50x Keyframe)     | FPS: 120.0 | MaxGap:   8.3 ms | CPU:  20.7% | PhysMem:  50.9 MB | BodyRuns: 15750
C1_CA_Bitmap (50 Unique Bitmaps, 5 Mixed CAAnimationGroups)      | FPS: 120.0 | MaxGap:   8.3 ms | CPU:   1.0% | PhysMem:  63.8 MB | BodyRuns: 0
C2_CA_PureVector (2700 Layers, 5 Mixed CAAnimationGroups)        | FPS: 119.2 | MaxGap:  20.8 ms | CPU:   1.0% | PhysMem:  36.6 MB | BodyRuns: 0
```
