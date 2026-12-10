# SwiftUI vs Core Animation 120 Hz 同场景可复现基准测试

[English (README.md)](README.md) | **中文版**

一个零外部依赖、单命令可编译复现的 macOS Release (`-O`) 性能实测仓库，灵感来源于 Mihaela Mihaljevic 的文章 [*Why I Am Moving Typetoon from SwiftUI to Core Animation*](https://aleahim.com/blog/typetoon-on-real-hardware-120hz-and-5k/)。

由于原文仅贴出了闭源商业应用的节选示意代码、未公开可复现工程，本仓库直接回答一个核心工程问题：

> **在遵循 SwiftUI 正确运行时与渲染架构规范的前提下，同样面对“50 个 18 部件矢量角色 120 Hz 同屏动画”场景，纯 SwiftUI 到底能跑到什么水平？它与 Core Animation 真正的底层天花板差距又在哪里？**

---

## 一手实测结果（Apple M4 Pro · macOS 27.2.1 · ProMotion 120 Hz · `swiftc -O`）

4 组方案在同一个 **1280×800** 窗口中运行完全相同的 **50 个 18 多边形渐变+阴影角色动画**，热身 0.6 秒后连续采样 **2.5 秒**，采用与原文完全一致的底层指标口径（`CADisplayLink` 帧率与最大帧间隔、`getrusage(RUSAGE_SELF)` 进程 CPU%、`TASK_VM_INFO phys_footprint` 物理内存，外加精确的 SwiftUI `body` 求值计数器）：

| 方案 | 实现方式 | 实测帧率 | 最大帧间隔 | 进程 CPU | 物理内存 (`phys_footprint`) | 2.5s 内 `body` 次数 |
| --- | --- | :---: | :---: | :---: | :---: | :---: |
| **A · 原文反模式 SwiftUI** | 50× 独立 `TimelineView` + 高频 `.environment` 写入 + 每帧重填 18 部件 `Canvas` + `.overlay { ForEach }` 尘土 | **39.5 fps** | **58.7 ms**（严重卡顿） | **77.3%** | **266.6 MB** | **9,950 次** |
| **B1 · 指南优化 SwiftUI ①** | 1× `TimelineView` + 1× 合批 `Canvas` + 预渲染角色纹理 + 同画布绘制尘土 | **117.6 fps** | 20.4 ms | **10.7%** | 289.7 MB\* | **293 次**（每帧仅 1 次） |
| **B2 · 指南优化 SwiftUI ②** | 声明式 `withAnimation(.repeatForever)` + 预渲染 `Image`（零 `TimelineView`） | **120.0 fps**（满帧！） | **8.3 ms**（0 丢帧！） | **9.3%** | **50.6 MB**（暴降 81%） | **0 次** |
| **C · Core Animation 基线** | 50× `CALayer` + `CABasicAnimation` 一次性提交至 Render Server | **120.0 fps** | **8.3 ms**（0 丢帧！） | **0.7%** | **49.5 MB** | **0 次** |

*\*注：B1 紧跟 A 运行，且 `Canvas(rendersAsynchronously: true)` 会为整张 1280×800@2x 画布分配异步 Metal 离屏缓冲；切换到 B2 后物理内存立刻回落到 **50.6 MB**。*

原始终端输出与环境信息见 [RESULTS.md](RESULTS.md)。

---

## 核心工程结论

### 1. 正确设计的纯 SwiftUI 可以满帧 120.0 fps、50.6 MB 内存（与 Core Animation 基本打平）
方案 A 出现严重掉帧与内存飙升，主要源于踩中了 4 条高频反模式（详见《SwiftUI 完全指南》——**暂未公开**）：
1. **在 120 Hz `TimelineView` 中逐帧写 `.environment(...)`**：强迫下游所有读取环境的属性图节点每 8.33 ms 标脏重算（见《SwiftUI 完全指南》2.4 节，**暂未公开**）。
2. **给 50 个角色分别挂 `TimelineView` 强拉 `body`**：把常规位移/缩放/旋转/透明度动画退化为 2.5 秒内 9,950 次 `body` 重算（见《SwiftUI 完全指南》3.4 / 4.3 节，**暂未公开**）。
3. **静态 18 部件角色未做纹理缓存、每帧 CPU 重填 900 个多边形（叠加离屏缓冲）**：几何不变、仅做整体变换的矢量角色应预渲染为缓存纹理（`CGImage` / `Image`），避免每帧重绘与超大离屏显存开销（见《SwiftUI 完全指南》4.2 节，**暂未公开**）。
4. **在 120 Hz 循环内用 `.overlay { ForEach }` 画粒子**：高频增删属性图节点，应合并进单个 `Canvas`（见《SwiftUI 完全指南》4.1 节，**暂未公开**）。

修正这 4 点后，纯 SwiftUI 从 **39.5 fps / 77.3% CPU / 266.6 MB / 9,950 次 `body`** 直接跃升至 **120.0 fps / 8.3 ms 零丢帧 / 9.3% CPU / 50.6 MB / 0 次 `body`**。

### 2. 「9.3% CPU vs 0.7% CPU」才是 SwiftUI 与 Core Animation 真正的底层天花板
即便纯 SwiftUI 已经做到 **0 次 `body`**、**50.6 MB 内存** 与 **120.0 fps 满帧**，B2（9.3% CPU）与 C（0.7% CPU）之间依然存在真实的框架架构差异：
- **SwiftUI 动画**的逐帧插值计算仍发生在 **App 进程内**（iOS/iPadOS 在 `com.apple.SwiftUI.AsyncRenderer` 线程，macOS 在主线程）；
- **Core Animation（`CALayer` / `CABasicAnimation` / `CAEmitterLayer`）** 一次提交动画参数后，由系统独立进程 **Render Server**（`WindowServer` / `backboardd`）接管逐帧合成，App 进程 CPU 降至 `< 1%` 且不受主线程短暂卡顿影响。

**结论**：常规 UI 与中等规模动效按规范用纯 SwiftUI 即可轻松满帧 120 Hz；只有在追求 `< 1%` 主线程占用、抗主线程阻塞或千级粒子系统的专业动效引擎场景，才应按边界原则下沉桥接 `CALayer` / `CAEmitterLayer` / Metal（见《SwiftUI 完全指南》5.7 节，**暂未公开**）。

---

## 一键本地复现

环境要求：macOS 14+ 与 Xcode 命令行工具（`xcrun swiftc`）：

```bash
git clone https://github.com/Yyilin001/SwiftUI-120Hz-Benchmark.git
cd SwiftUI-120Hz-Benchmark
./run_benchmark.sh
```

脚本会以 `-O` Release 优化编译 [Sources/typetoon_bench.swift](Sources/typetoon_bench.swift)，打开 1280×800 实测窗口，自动按序跑完 4 组实验（全程约 15 秒）并输出汇总数据。

---

## 参考说明

- 本仓库实测所依据的架构优化准则整理自作者的 **《SwiftUI 完全指南》（暂未公开）**。
- 代码采用 [MIT License](LICENSE) 开源。
