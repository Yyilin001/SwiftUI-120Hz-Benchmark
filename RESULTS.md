# Raw Benchmark Telemetry (Faithful Hard Fall + 200 Dust Particles)

## Test Environment
- **Hardware**: Apple M4 Pro (ProMotion 120 Hz)
- **OS**: macOS 27.2.1 (Build 26B131)
- **Compiler**: `Apple Swift version 6.4.2` (`xcrun swiftc -O` Release mode)
- **Window**: `1280 × 800` points
- **Scene**: 50 animated 18-polygon characters (linear gradients + drop shadow) running a faithful 3.0s multi-stage **Hard Fall** (0.9s quadratic drop + impact squash `+55% X / -55% Y` + 2.1s damped elastic hops + rotation wobble) plus **200 animated impact dust particles** (4 per character).
- **Sampling Window**: `0.8 s` warm-up + `2.5 s` measurement window per mode.

## Raw Output

```text
=== BENCHMARK SUMMARY (macOS Release -O, 1280x800, 50 Hard-Fall 18-Poly Characters + 200 Dust) ===
A_Bad_SwiftUI (50x Timeline + Env + 18-poly Canvas + 200 Dust)   | FPS:  34.9 | MaxGap:  87.9 ms | CPU: 100.3% | PhysMem: 276.0 MB | BodyRuns: 12400
B1_Opt_SwiftUI (1x Timeline + 1x Canvas + Texture + 200 Dust)    | FPS: 120.0 | MaxGap:   8.3 ms | CPU:   9.8% | PhysMem: 289.3 MB | BodyRuns: 300
B2_Opt_SwiftUI (50x KeyframeAnimator + Texture + 200 Dust)       | FPS: 120.0 | MaxGap:   8.3 ms | CPU:  18.0% | PhysMem:  59.9 MB | BodyRuns: 15750
C_CoreAnimation (50x CAAnimationGroup + 200 Dust Layers)         | FPS: 120.0 | MaxGap:   8.3 ms | CPU:   0.8% | PhysMem:  45.5 MB | BodyRuns: 0
```
