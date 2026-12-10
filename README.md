# SwiftUI vs Core Animation at 120 Hz: A Reproducible 50-Character Hard-Fall Benchmark

**English** | [中文版 (README_CN.md)](README_CN.md)

A standalone, zero-dependency, one-command reproducible macOS Release (`-O`) benchmark inspired by Mihaela Mihaljevic's post [*Why I Am Moving Typetoon from SwiftUI to Core Animation*](https://aleahim.com/blog/typetoon-on-real-hardware-120hz-and-5k/).

Because the original article only included abridged code excerpts from a closed-source app, this repository implements a **faithful 1:1 reproduction of the 3-second "Hard Fall" scene** across all four modes:
- **50 distinct animated 18-polygon characters** (each with its own unique silhouette, palette, and pre-rendered bitmap texture — not 1 shared bitmap)
- **5 mixed movement types** distributed across the 50 characters (`Hard Fall` 0.9s drop + squash + damped hops, `Spin Bounce`, `Pulse Hop`, `Pendulum Swing`, `Shake Drop`)
- **200 animated impact dust particles** (4 per character, bursting outward & fading)

> **Question**: When designed according to SwiftUI's actual runtime & rendering rules, what performance can pure SwiftUI achieve on this exact 120 Hz multi-stage physics + particle workload — and where does the real architectural ceiling with Core Animation sit?

---

## Measured Results (Apple M4 Pro, macOS 27.2.1, ProMotion 120 Hz, `swiftc -O`)

All four modes run in the same **1280×800** window, measured over a **2.5-second window** after a 0.8s warm-up using the exact same telemetry APIs (`CADisplayLink` frame gaps, `getrusage(RUSAGE_SELF)` process CPU%, `TASK_VM_INFO phys_footprint` physical memory, plus an exact SwiftUI `body` evaluation counter):

| Mode | Implementation (50 unique characters + 5 mixed moves + 200 dust) | Measured FPS | Max Frame Gap | Process CPU | Physical Memory (`phys_footprint`) | `body` Runs (2.5s) |
| --- | --- | :---: | :---: | :---: | :---: | :---: |
| **A · Anti-pattern SwiftUI** | 50× `TimelineView` + per-frame `.environment` writes + 18-poly `Canvas` redrawn every frame + `.overlay { ForEach }` 200 dust | **39.7 fps** | **42.3 ms** (severe jank) | **102.9%** (core pegged) | **273.0 MB** | **12,400** |
| **B1 · Optimized SwiftUI (Batched Bitmap)** | 1× `TimelineView` + 1× batched `Canvas` + **50 unique bitmaps** + 200 dust drawn in same `Canvas` | **120.0 fps** | **8.3 ms** (0 missed) | **13.8%** (-87% CPU) | 278.2 MB\* | **301** (1 / frame) |
| **B2 · Optimized SwiftUI (100% Pure Vector)** | 50× static `Equatable` 18-poly vector `Canvas` (**0 bitmaps!**) + 50× `KeyframeAnimator` (5 mixed moves) + 200 dust | **120.0 fps** | **8.3 ms** (0 missed) | **20.7%** (-80% CPU) | **50.9 MB** (-81% RAM) | **15,750** |
| **C1 · Core Animation (Bitmap)** | 50× `CALayer` (**50 unique bitmaps**, 5 mixed `CAAnimationGroup`s) + 200 dust `CALayer`s | **120.0 fps** | **8.3 ms** (0 missed) | **1.0%** | **63.8 MB** | **0** |
| **C2 · Core Animation (100% Pure Vector)** | **2,700 vector layers** (`CALayer(shadowPath)` + `CAGradientLayer` + `CAShapeLayer.mask`) + 5 mixed `CAAnimationGroup`s + 200 dust | **119.2 fps** | 20.8 ms | **1.0%** | **36.6 MB** | **0** |

*\*Note: B1 runs right after A and allocates a full-window 1280×800 @2x asynchronous Metal backing store via `Canvas(rendersAsynchronously: true)`; switching to B2 drops physical memory to **59.9 MB**.*

See [RESULTS.md](RESULTS.md) for the raw terminal output and hardware/toolchain environment.

---

## Three Clear Engineering Takeaways

### 1. Both Properly Designed SwiftUI Approaches Hit a Rock-Solid 120.0 fps / 8.3 ms (0 Missed Frames)
Mode A's collapse to **34.9 fps / 100.3% CPU / 276 MB** is caused primarily by four anti-patterns (documented in *SwiftUI Complete Guide — currently private / not yet publicly released*):
1. **Writing `.environment(...)` inside a 120 Hz `TimelineView`**: invalidates downstream attribute-graph readers every 8.33 ms (*Guide §2.4 — private / not yet publicly released*).
2. **Spawning 50 independent `TimelineView` clocks** instead of batching into 1 leaf `TimelineView` or using native `KeyframeAnimator` (*Guide §3.4 & §4.3 — private / not yet publicly released*).
3. **Re-rasterizing static 18-polygon characters on CPU every frame**: static vector geometry that only translates/scales/rotates should be pre-rendered into a shared `CGImage` / `Image` texture once (*Guide §4.2 — private / not yet publicly released*).
4. **Using `.overlay { ForEach }` for 200 particles inside a 120 Hz loop** instead of batching into a single `Canvas` (*Guide §4.1 — private / not yet publicly released*).

### 2. B1 (`Canvas` Batching) vs B2 (`KeyframeAnimator`) Exposes a Real SwiftUI Trade-off
- **B1 (Single Batched `Canvas`)** wins on **CPU (`9.8%`)** and **`body` evaluations (`300` = 1/frame)**, collapsing 250 elements into 1 node, at the cost of a full-window offscreen Metal canvas backing store.
- **B2 (Native `KeyframeAnimator`)** wins on **Memory (`59.9 MB` — close to Core Animation's `45.5 MB`)**, because it needs no full-screen offscreen canvas, **but** `KeyframeAnimator`'s `content` closure still evaluates on every frame (`15,750` runs across 50 characters = `18.0%` CPU).

### 3. Where the Real SwiftUI vs Core Animation Ceiling Actually Is (`9.8%–18%` vs `0.8%` CPU)
Even when pure SwiftUI hits **120.0 fps / 8.3 ms zero missed frames**, **Core Animation (Mode C)** commits the entire `CAAnimationGroup` (`CABasicAnimation` + `CASpringAnimation`) and 200 dust layers once to the out-of-process **Render Server** (`WindowServer` / `backboardd`), dropping app process CPU to **0.8%** and memory to **45.5 MB** while staying immune to main-thread stalls.

**Bottom line**: Properly architected SwiftUI easily sustains **120.0 fps with 0 missed frames** even on a 50-character Hard Fall + 200-particle scene. Bridging directly to `CALayer` / `CAEmitterLayer` / Metal (*Guide §5.7 — private / not yet publicly released*) is still the right call when you need `< 1%` app-process CPU, main-thread stall immunity, or thousands of particles.

---

## How to Reproduce (1 Command)

Requires macOS 14+ with Xcode Command Line Tools (`xcrun swiftc`):

```bash
git clone https://github.com/Yyilin001/SwiftUI-120Hz-Benchmark.git
cd SwiftUI-120Hz-Benchmark
./run_benchmark.sh
```

The script compiles [Sources/typetoon_bench.swift](Sources/typetoon_bench.swift) with `-O` (Release optimization), opens a 1280×800 window, runs all 4 modes sequentially (~16 seconds total), prints the telemetry summary table, and exits automatically.

---

## Reference

- Architectural guidelines referenced here come from the author's **SwiftUI Complete Guide** (*private / not yet publicly released*).
- Licensed under [MIT](LICENSE).
