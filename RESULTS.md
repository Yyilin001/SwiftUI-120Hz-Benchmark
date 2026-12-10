# Raw Benchmark Telemetry

## Test Environment
- **Hardware**: Apple M4 Pro (ProMotion 120 Hz)
- **OS**: macOS 27.2.1 (Build 26B131)
- **Compiler**: `Apple Swift version 6.4.2` (`xcrun swiftc -O` Release mode)
- **Window**: `1280 × 800` points
- **Scene**: 50 animated characters, each composed of 18 filled polygons with linear gradients + drop shadow, animating vertical bounce + squash/stretch scale + rotation + opacity simultaneously.
- **Sampling Window**: `0.6 s` warm-up + `2.5 s` measurement window per mode.

## Metrics Methodology
- **FPS & MaxGap**: Measured via `NSWindow.displayLink(target:selector:)` (`CADisplayLink`) timestamps on the main run loop.
- **Process CPU%**: `(delta(ru_utime + ru_stime) / wallElapsed) * 100.0` via `getrusage(RUSAGE_SELF)` (same process-local CPU metric used in the original Typetoon post; note that Core Animation's compositor work moves to the out-of-process `WindowServer`).
- **Physical Memory (`phys_footprint`)**: Mach `task_info(TASK_VM_INFO)` in MiB.
- **BodyRuns**: Exact count of SwiftUI `body` evaluations during the 2.5-second measurement window.

## Raw Output

```text
=== BENCHMARK SUMMARY (macOS Release -O, 1280x800, 50 Animated 18-Poly Characters) ===
A_Bad_SwiftUI (50x Timeline + Env + 18-poly Canvas + ForEach)  | FPS:  39.5 | MaxGap:  58.7 ms | CPU:  77.3% | PhysMem: 266.6 MB | BodyRuns: 9950
B1_Opt_SwiftUI (1x Timeline + 1x Canvas + Cached Texture)      | FPS: 117.6 | MaxGap:  20.4 ms | CPU:  10.7% | PhysMem: 289.7 MB | BodyRuns: 293
B2_Opt_SwiftUI (withAnimation + Cached Image, 0 Timeline)      | FPS: 120.0 | MaxGap:   8.3 ms | CPU:   9.3% | PhysMem:  50.6 MB | BodyRuns: 0
C_CoreAnimation (50x CALayer + CABasicAnimation)               | FPS: 120.0 | MaxGap:   8.3 ms | CPU:   0.7% | PhysMem:  49.5 MB | BodyRuns: 0
```
