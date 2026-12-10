# SwiftUI vs Core Animation 120 Hz 同场景可复现基准测试（完整 Hard Fall + 200 尘土粒子）

[English (README.md)](README.md) | **中文版**

一个零外部依赖、单命令可编译复现的 macOS Release (`-O`) 性能实测仓库，灵感来源于 Mihaela Mihaljevic 的文章 [*Why I Am Moving Typetoon from SwiftUI to Core Animation*](https://aleahim.com/blog/typetoon-on-real-hardware-120hz-and-5k/)。

由于原文仅贴出了闭源商业应用的节选示意代码、未公开可复现工程，本仓库在 4 组方案中**1:1 完整还原了原文的 3 秒 “Hard Fall” 多段物理场景**：
- **50 个完全不同的 18 部件矢量角色**（各自独立几何轮廓、独立渐变配色，B1/B2/C 均各自持有 **50 张独立预渲染位图**，而非共用 1 张图）
- **5 种混合动作**（`Hard Fall` 0.9s 下落+压扁+阻尼弹跳、`Spin Bounce`、`Pulse Hop`、`Pendulum Swing`、`Shake Drop`）交替分布到 50 个角色上
- **200 颗落地尘土粒子**（每角色 4 颗，每次落地向外扩散并淡出）

> **核心问题**：在遵循 SwiftUI 正确运行时与渲染架构规范的前提下，面对完全一致的 120 Hz 多段物理 + 200 粒子负载，纯 SwiftUI 到底能跑到什么水平？它与 Core Animation 真正的底层天花板差距又在哪里？

---

## 一手实测结果（Apple M4 Pro · macOS 27.2.1 · ProMotion 120 Hz · `swiftc -O`）

4 组方案在同一个 **1280×800** 窗口中运行完全相同的 50 角色 Hard Fall + 200 尘土粒子，热身 0.8 秒后连续采样 **2.5 秒**，采用与原文一致的底层指标口径（`CADisplayLink` 帧率与最大帧间隔、`getrusage(RUSAGE_SELF)` 进程 CPU%、`TASK_VM_INFO phys_footprint` 物理内存，外加精确的 SwiftUI `body` 求值计数器）：

| 方案 | 实现方式（50 个不同角色 + 5 种混合动作 + 200 尘土） | 实测帧率 | 最大帧间隔 | 进程 CPU | 物理内存 (`phys_footprint`) | 2.5s 内 `body` 次数 |
| --- | --- | :---: | :---: | :---: | :---: | :---: |
| **A · 原文反模式 SwiftUI** | 50× 独立 `TimelineView` + 高频 `.environment` + 每帧重填 18 部件 `Canvas` + `.overlay { ForEach }` 200 尘土 | **39.7 fps** | **42.3 ms**（严重卡顿） | **102.9%**（单核打满） | **273.0 MB** | **12,400 次** |
| **B1 · 指南优化 SwiftUI（合批位图）** | 1× `TimelineView` + 1× 合批 `Canvas` + **50 张独立位图** + 同画布绘制 200 尘土 | **120.0 fps** | **8.3 ms**（0 丢帧！） | **13.8%**（CPU 降 87%） | 278.2 MB\* | **301 次**（每帧仅 1 次） |
| **B2 · 指南优化 SwiftUI（100% 纯矢量）** | 50× 静态 `Equatable` 18 部件纯矢量 `Canvas`（**0 位图！**）+ 50× `KeyframeAnimator`（5 种混合动作）+ 200 尘土 | **120.0 fps** | **8.3 ms**（0 丢帧！） | **20.7%**（CPU 降 80%） | **50.9 MB**（内存降 81%） | **15,750 次** |
| **C1 · Core Animation（位图）** | 50× `CALayer`（**50 张独立位图**，5 种混合 `CAAnimationGroup`）+ 200 尘土 `CALayer` | **120.0 fps** | **8.3 ms**（0 丢帧！） | **1.0%** | **63.8 MB** | **0 次** |
| **C2 · Core Animation（100% 纯矢量）** | **2,700 个矢量图层**（`CALayer(shadowPath)` + `CAGradientLayer` + `CAShapeLayer.mask`）+ 5 种混合 `CAAnimationGroup` + 200 尘土 | **119.2 fps** | 20.8 ms | **1.0%** | **36.6 MB** | **0 次** |

*\*注：B1 紧跟 A 运行，且 `Canvas(rendersAsynchronously: true)` 会为整张 1280×800@2x 画布分配异步 Metal 离屏缓冲；切换到 B2 后物理内存立刻回落到 **59.9 MB**。*

原始终端输出与环境信息见 [RESULTS.md](RESULTS.md)。

---

## 三条清晰结论

### 1. 两种正确设计的纯 SwiftUI 都能在完整 Hard Fall + 200 粒子下跑满 120.0 fps / 8.3 ms（零丢帧）
方案 A 崩到 **34.9 fps / 100.3% CPU / 276 MB**，主要由 4 条反模式导致（详见《SwiftUI 完全指南》——**暂未公开**）：
1. **在 120 Hz `TimelineView` 中逐帧写 `.environment(...)`**（见《SwiftUI 完全指南》2.4 节，**暂未公开**）；
2. **给 50 个角色分别挂独立 `TimelineView` 强拉 `body`**（见《SwiftUI 完全指南》3.4 / 4.3 节，**暂未公开**）；
3. **静态 18 部件矢量角色未做纹理预渲染缓存、每帧 CPU 重填 900 个多边形**（见《SwiftUI 完全指南》4.2 节，**暂未公开**）；
4. **在 120 Hz 刷新内用 `.overlay { ForEach }` 动态维护 200 个粒子 View 节点**（见《SwiftUI 完全指南》4.1 节，**暂未公开**）。

### 2. B1（单 `Canvas` 合批）与 B2（原生 `KeyframeAnimator`）呈现出清晰的取舍
- **B1（单 `Canvas` 合批）** 胜在 **CPU 更低（9.8%）**、**`body` 仅 300 次（每帧 1 次）**，把 250 个图元压成 1 个属性图节点；代价是全屏异步 `Canvas` 会占一块较大离屏 Metal 缓冲。
- **B2（原生 `KeyframeAnimator`）** 胜在 **内存极低（59.9 MB，逼近 Core Animation 的 45.5 MB）**，无需全屏离屏缓冲；但它也暴露出一个真实机制——`KeyframeAnimator` 的 `content` 闭包每帧都会被调用（50 角色 2.5 秒共 15,750 次），因此 CPU 占用为 **18.0%**。

### 3. 「9.8%–18% CPU vs 0.8% CPU」才是 SwiftUI 与 Core Animation 真正的底层天花板
即便纯 SwiftUI 已经稳定满帧 **120.0 fps / 8.3 ms 零丢帧**，**Core Animation（C 组）** 把整套 `CAAnimationGroup`（`CABasicAnimation` + `CASpringAnimation`）与 200 个尘土 Layer 一次性提交给系统独立进程 **Render Server**（`WindowServer` / `backboardd`），App 进程 CPU 仅 **0.8%**、内存 **45.5 MB**，且不受主线程阻塞影响。

**一句话总结**：按规范设计的纯 SwiftUI 在 50 角色多段物理 + 200 粒子场景下完全能满帧 **120.0 fps 零丢帧**；只有在追求 `< 1%` 进程 CPU、抗主线程阻塞或千级复杂粒子系统的专业动效引擎场景，才需要按边界原则下沉桥接 `CALayer` / `CAEmitterLayer` / Metal（见《SwiftUI 完全指南》5.7 节，**暂未公开**）。

---

## 一键本地复现

环境要求：macOS 14+ 与 Xcode 命令行工具（`xcrun swiftc`）：

```bash
git clone https://github.com/Yyilin001/SwiftUI-120Hz-Benchmark.git
cd SwiftUI-120Hz-Benchmark
./run_benchmark.sh
```

---

## 参考说明

- 本仓库实测所依据的架构优化准则整理自作者的 **《SwiftUI 完全指南》（暂未公开）**。
- 代码采用 [MIT License](LICENSE) 开源。
