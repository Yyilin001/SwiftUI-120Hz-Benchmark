# Raw Benchmark Telemetry (50 Unique Characters + 5 Mixed Movements + 200 Dust)

## Test Environment
- **Hardware**: Apple M4 Pro (ProMotion 120 Hz)
- **OS**: macOS 27.2.1 (Build 26B131)
- **Compiler**: `Apple Swift version 6.4.2` (`xcrun swiftc -O` Release mode)
- **Window**: `1280 × 800` points
- **Scene**: 50 **distinct** 18-polygon characters (50 separate pre-rendered bitmaps in B1/B2/C, not 1 shared texture) running **5 mixed movement types** (`Hard Fall`, `Spin Bounce`, `Pulse Hop`, `Pendulum Swing`, `Shake Drop`) plus **200 animated impact dust particles**.
- **Sampling Window**: `0.8 s` warm-up + `2.5 s` measurement window per mode.

## Raw Output

```text
=== BENCHMARK SUMMARY (macOS Release -O, 1280x800, 50 Unique 18-Poly Characters + 5 Mixed Moves + 200 Dust) ===
A_Bad_SwiftUI (50 Unique, 5 Moves, 50x Timeline + Env + Canvas)  | FPS:  41.3 | MaxGap:  42.2 ms | CPU: 103.4% | PhysMem: 269.5 MB | BodyRuns: 12300
B1_Opt_SwiftUI (50 Unique Bitmaps, 5 Moves, 1x Batched Canvas)   | FPS: 120.0 | MaxGap:   8.3 ms | CPU:  14.8% | PhysMem: 289.6 MB | BodyRuns: 301
B2_Opt_SwiftUI (50 Unique Bitmaps, 5 Moves, 50x KeyframeAnim)    | FPS: 120.0 | MaxGap:   8.3 ms | CPU:  25.2% | PhysMem:  59.7 MB | BodyRuns: 15700
C_CoreAnimation (50 Unique Bitmaps, 5 Mixed CAAnimationGroups)   | FPS: 120.0 | MaxGap:   8.3 ms | CPU:   1.2% | PhysMem:  54.4 MB | BodyRuns: 0
```
