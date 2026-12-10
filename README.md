# SwiftUI vs Core Animation at 120 Hz: A Reproducible 50-Character Benchmark

**English** | [中文版 (README_CN.md)](README_CN.md)

A standalone, zero-dependency, one-command reproducible macOS Release (`-O`) benchmark inspired by Mihaela Mihaljevic's post [*Why I Am Moving Typetoon from SwiftUI to Core Animation*](https://aleahim.com/blog/typetoon-on-real-hardware-120hz-and-5k/).

Because the original article only included abridged code excerpts from a closed-source app, this repository asks a concrete engineering question:

> **When designed according to SwiftUI's actual runtime & rendering rules, what performance can pure SwiftUI achieve on the exact same 50-character 18-polygon 120 Hz animation workload — and where does the real architectural boundary with Core Animation actually sit?**

---

## Measured Results (Apple M4 Pro, macOS 27.2.1, ProMotion 120 Hz, `swiftc -O`)

All four modes render the exact same **50 animated 18-polygon characters** (each polygon with linear gradients + drop shadow) in a **1280×800** window, measured over a **2.5-second window** after a 0.6s settle period using the exact same telemetry APIs (`CADisplayLink` frame gaps, `getrusage(RUSAGE_SELF)` process CPU%, `TASK_VM_INFO phys_footprint` physical memory, plus an exact SwiftUI `body` evaluation counter):

| Mode | Implementation | Measured FPS | Max Frame Gap | Process CPU | Physical Memory (`phys_footprint`) | `body` Runs (2.5s) |
| --- | --- | :---: | :---: | :---: | :---: | :---: |
| **A · Anti-pattern SwiftUI** | 50× `TimelineView` + per-frame `.environment` writes + 18-poly `Canvas` redrawn every frame + `.overlay { ForEach }` dust | **39.5 fps** | **58.7 ms** (severe jank) | **77.3%** | **266.6 MB** | **9,950** |
| **B1 · Optimized SwiftUI ①** | 1× `TimelineView` + 1× batched `Canvas` + pre-rendered character texture + dust drawn in same `Canvas` | **117.6 fps** | 20.4 ms | **10.7%** | 289.7 MB\* | **293** (1 / frame) |
| **B2 · Optimized SwiftUI ②** | Declarative `withAnimation(.repeatForever)` + pre-rendered `Image` (zero `TimelineView`) | **120.0 fps** | **8.3 ms** (0 missed) | **9.3%** | **50.6 MB** (-81%) | **0** |
| **C · Core Animation Baseline** | 50× `CALayer` + `CABasicAnimation` committed once to Render Server | **120.0 fps** | **8.3 ms** (0 missed) | **0.7%** | **49.5 MB** | **0** |

*\*Note: B1 runs immediately after A and allocates a 1280×800 @2x asynchronous Metal backing store via `Canvas(rendersAsynchronously: true)`; once switched to B2, physical memory drops cleanly to **50.6 MB**.*

See [RESULTS.md](RESULTS.md) for the raw terminal output and hardware/toolchain environment.

---

## Two Clear Engineering Takeaways

### 1. Properly Designed Pure SwiftUI Hits Solid 120.0 fps & 50 MB RAM
Four classic anti-patterns caused most of Mode A's collapse (documented in *SwiftUI Complete Guide — currently private / not yet publicly released*):
1. **Writing `.environment(...)` inside a 120 Hz `TimelineView`**: forces downstream readers across the attribute graph to invalidate every 8.33 ms (*Guide §2.4 — private / not yet publicly released*).
2. **Pulling 50 separate `TimelineView` clocks instead of declarative animations or a single leaf `TimelineView`**: turns simple transform/opacity animations into 9,950 `body` evaluations in 2.5 seconds (*Guide §3.4 & §4.3 — private / not yet publicly released*).
3. **Re-rasterizing static 18-polygon characters on CPU every frame (plus oversized offscreen buffers)**: static vector shapes that only translate/scale/rotate should be pre-rendered into a cached texture (`CGImage` / `Image`) rather than refilled 900 times per frame (*Guide §4.2 — private / not yet publicly released*).
4. **Using `.overlay { ForEach }` for dynamic particles inside a 120 Hz loop**: creates unnecessary attribute-graph nodes instead of batching into a single `Canvas` (*Guide §4.1 — private / not yet publicly released*).

Fixing these moves pure SwiftUI from **39.5 fps / 77.3% CPU / 266.6 MB / 9,950 `body` runs** to **120.0 fps / 8.3 ms max gap / 9.3% CPU / 50.6 MB / 0 `body` runs** — matching Core Animation on both frame rate and memory footprint.

### 2. Where the Real SwiftUI vs Core Animation Ceiling Actually Is (`9.3%` vs `0.7%` CPU)
Even when SwiftUI achieves **0 `body` evaluations**, **50.6 MB RAM**, and **120.0 fps**, there remains a genuine architectural difference between **B2 (9.3% process CPU)** and **C (0.7% process CPU)**:
- **SwiftUI animations** still compute per-frame interpolation inside the app process (on `com.apple.SwiftUI.AsyncRenderer` on iOS/iPadOS, and on the main thread on macOS).
- **Core Animation (`CALayer` / `CABasicAnimation` / `CAEmitterLayer`)** commits the animation description once and offloads frame stepping to the out-of-process **Render Server** (`WindowServer` / `backboardd`), keeping app process CPU under 1% and immune to main-thread stalls.

**Bottom line**: For 95% of UI and moderate animation workloads, properly architected SwiftUI hits a rock-solid 120 Hz with ~50 MB RAM. For dedicated motion/particle engines requiring <1% app CPU, main-thread stall immunity, or thousands of particles, bridging directly to `CALayer` / `CAEmitterLayer` / Metal (*Guide §5.7 — private / not yet publicly released*) is the right architectural choice.

---

## How to Reproduce (1 Command)

Requires macOS 14+ with Xcode Command Line Tools (`xcrun swiftc`):

```bash
git clone https://github.com/Yyilin001/SwiftUI-120Hz-Benchmark.git
cd SwiftUI-120Hz-Benchmark
./run_benchmark.sh
```

The script compiles [Sources/typetoon_bench.swift](Sources/typetoon_bench.swift) with `-O` (Release optimization), opens a 1280×800 benchmark window, runs all 4 modes sequentially (~15 seconds total), prints the telemetry summary table, and exits automatically.

---

## Reference

- Design principles referenced in this benchmark come from the author's **SwiftUI Complete Guide** (*private / not yet publicly released*).
- Licensed under [MIT](LICENSE).
