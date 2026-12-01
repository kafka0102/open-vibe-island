# OpenIslandApp 运行时 CPU 占用调查与优化方案

调查日期：2026-12-01  
调查分支：`issue-5-open-vibe-island`  
调查方法：对当前运行中的 `OpenIslandApp` 进程进行 `ps` / `sample` 实时堆栈采样，并结合 `Sources/OpenIslandApp/`、`Sources/OpenIslandCore/`、`Sources/OpenIslandHooks/` 全量源码静态审计。

---

## 1. 摘要与核心结论

通过现场堆栈采样与源码全量审计，确认 `OpenIslandApp` 高 CPU 占用并非单一 Bug，而是由 **1 个正在直接烧满多核的 P0 级 IO/JSON 解析死循环陷阱** 叠加 **5 类系统性后台轮询、主线程事件级联、UI 离屏重绘与 Hook 子进程风暴** 共同导致。

| 优先级 | 问题模块 | 触发条件 | 实测 / 预估影响 | 核心源码位置 | 优化方向 |
|---|---|---|---|---|---|
| **P0** | `CodexUsageLoader` 全量历史扫描与并发叠加 | `~/.codex/sessions` 存在且近期 rollout 无非空 `rate_limits` | **实测 276% CPU**（3 条后台线程各占 90%–96%）、**1.2 GB 峰值内存** | `Sources/OpenIslandCore/CodexUsage.swift:70-236`<br>`Sources/OpenIslandApp/HookInstallationCoordinator.swift:969-982, 1409-1420`<br>`Sources/OpenIslandApp/AppModel.swift:1144-1147` | 单飞去重 + `(size, mtime)` 负缓存 + 目录日期剪枝 + `FileHandle` 逆序尾部读 + 字节预过滤 |
| **P0** | `isResolvingInitialLiveSessions` 永久卡死 2 秒全量对账 | 存在活跃会话，且 Ghostty 或 Terminal.app 的 AppleScript 不可用/被拒/超时 | 每 **2 秒** 触发 `ps` + 串行 `N×lsof` + **4×`osascript`** + `tmux`/`wezterm`/`kaku` 子进程风暴 | `Sources/OpenIslandApp/ProcessMonitoringCoordinator.swift:51-190, 250, 317-323`<br>`Sources/OpenIslandApp/TerminalSessionAttachmentProbe.swift:64-70, 288-290, 1131-1259`<br>`Sources/OpenIslandApp/ActiveAgentProcessDiscovery.swift:58-269`<br>`Sources/OpenIslandApp/TerminalJumpTargetResolver.swift:46-134` | 启动探测重试上限与退避 + Probe/Jump 共享一次采样快照 + 批量 `lsof`/原生 `libproc` |
| **P1** | `IslandPanelView` / `UnifiedBars` / `AppearanceSettingsPane` 持续渲染与图元重建 | 展开态有运行中会话 / 折叠态有运行或等待会话 / 打开过外观设置页 | 15 FPS 整行 Metal `.drawingGroup()` 重绘；常驻透明大窗 60–120 Hz 合成；4 Hz 空转重绘 | `Sources/OpenIslandApp/Views/IslandPanelView.swift:81-91, 233-235, 1950-1987`<br>`Sources/OpenIslandApp/Views/UnifiedBars.swift:61-134, 165-208`<br>`Sources/OpenIslandApp/Views/V6NotchContent.swift:169-186, 338-356`<br>`Sources/OpenIslandApp/Views/AppearanceSettingsPane.swift:15, 175-250` | 将脉动动画与整行 `.drawingGroup()` 隔离；`UnifiedBars` 状态未变跳过 `needsLayout`；隐藏态卸载动画视图 |
| **P1** | `AppModel.applyTrackedEvent` 主线程同步 I/O 级联 & Codex 10s 目录树枚举 | 任意 Agent 事件到达；Codex.app 运行期间 | 每次事件 3 次 `@Observable` 写 + `@MainActor` `queue.sync` 文件读取 + 无视可见性重算窗口 + 5 份全量落盘 | `Sources/OpenIslandApp/AppModel.swift:50-56, 1538-1620`<br>`Sources/OpenIslandApp/SessionDiscoveryCoordinator.swift:422-481, 524-538`<br>`Sources/OpenIslandCore/CodexSessionTracking.swift:229-256, 437-471, 685-687, 1576-1870`<br>`Sources/OpenIslandApp/OverlayUICoordinator.swift:302-310` | 合并 `SessionState` 批量写入；异步化 `CodexRolloutWatcher.sync`；按需落盘与布局；消除 `O(N²)` 行切分 |
| **P2** | 主线程常驻唤醒（20 Hz 鼠标监听、2s `NSWorkspace`、5s Claude Usage）与 SwiftUI 放大器 | 全天候运行时 | 每 2s XPC 查运行应用；20 Hz  cursor 唤醒枚举 `NSScreen.screens`；5s 无条件 `@Observable` 刷新并触发 `Markdown` 重解析 | `Sources/OpenIslandApp/OverlayPanelController.swift:213-270, 373-382, 852-965`<br>`Sources/OpenIslandApp/ProcessMonitoringCoordinator.swift:52, 72-83, 1468-1472`<br>`Sources/OpenIslandApp/HookInstallationCoordinator.swift:942-967, 1396-1407`<br>`Sources/OpenIslandApp/Views/IslandPanelView.swift:137-144, 894-911, 1276, 1779-1785` | `NSWorkspace` 通知替代 2s 轮询；缓存屏幕/刘海几何；`!=` 守卫与文件变更监听；缓存 `MarkdownContent` |
| **P3** | `OpenIslandHooks` 外部 CLI 进程频繁派生 | Agent 高频触发 `PreToolUse` / `PostToolUse` | 每次 Hook 事件拉起 `tty`/`ps`/`osascript`（iTerm/Terminal）或高达 32 次 `ps` + `pgrep` + SQLite（Warp） | `Sources/OpenIslandHooks/OpenIslandHooksCLI.swift:78-149`<br>`Sources/OpenIslandCore/ClaudeHooks.swift:947-1051, 1294-1400`<br>`Sources/OpenIslandCore/WarpProcessResolver.swift:39-130` | 仅在 `SessionStart`/`UserPromptSubmit` 解析终端定位；单次 `ps` 或 `proc_pidinfo` 替代逐级父进程查询 |

---

## 2. 现场采样证据（Live Runtime Profiling Evidence）

2026-12-01 对本机正在运行的 `/Applications/Open Island 2.app/Contents/MacOS/OpenIslandApp`（PID `72963`，版本 `0.1.0 (1087)`，macOS 26.6.2 ARM64，已运行 `21:03:22`）采集现场指标：

1. **进程总资源占用（`ps -eo pid,pcpu,pmem,etime,comm`）：**
   ```text
   72963 276.2  1.8    21:03:22 /Applications/Open Island 2.app/Contents/MacOS/OpenIslandApp
   ```
2. **线程级 CPU 分布（`ps -M 72963`）：**
   - 3 个后台协作线程池工作线程（`PRI 37T`、`STAT R`）长期满核运行：分别占用 **95.5%**（`UTIME 4:08.94`）、**96.0%**（`UTIME 2:22.01`）、**90.6%**（`UTIME 0:36.97`）。
   - 主线程（`PRI 46T`）瞬时为 `0.1%`，但累计 CPU 时间已达 `STIME 1:25.17`、`UTIME 2:23.60`。
3. **CPU 堆栈采样（`sample 72963 2 1`，2 秒 / 1ms 采样，总计 1534 samples）：**
   - 内存占用：Physical footprint **667.8 MB**，峰值 **1.2 GB**。
   - **两条协作线程 `Thread_10465838` 与 `Thread_10485769`（均为 `com.apple.root.utility-qos.cooperative`）各自 1534/1534（100%）样本全部卡在完全相同的调用栈上，且正在并发重复扫描：**
     ```text
     HookInstallationCoordinator.refreshCodexUsageState() (HookInstallationCoordinator.swift:912 / 975)
       -> CodexUsageLoader.load(fromRootURL:fileManager:) (CodexUsage.swift:112)
         -> StringProtocol.enumerateLines(invoking:)
           -> CodexUsageLoader.loadLatestSnapshot(from:modifiedAt:) (CodexUsage.swift:130)
             -> CodexUsageLoader.snapshot(from:filePath:fallbackTimestamp:) (CodexUsage.swift:149)
               -> CodexUsageLoader.jsonObject(for:) (CodexUsage.swift:219-221)
                 -> -[_NSJSONReader parseData:options:error:] / StringProtocol.data(using:)
     ```
   - **采样栈顶热点（`Sort by top of stack`）：**
     - `newJSONString` (686)、`__CFToUTF8` (590)、`_StringBreadcrumbs.init(_:)` (473)、`String.UTF16View._nativeGetIndex(for:)` (426)、`String.UTF16View._nativeCopy` (414)、`__CFFromUTF8` (403)、`-[NSString _getBlockStart:end:...]` (198)、`read` (194)、`validateUTF8(_:)` (117)。
     - 这直接印证了 Swift `String` 桥接至 `NSString.enumerateLines`（UTF-16 索引转换开销）后再转回 UTF-8 `Data` 喂给 `JSONSerialization` 的巨大 CPU 浪费。
   - **主线程活跃样本（5/1534）：**
     - 全部落在 `ProcessMonitoringCoordinator.startMonitoringIfNeeded()` (`ProcessMonitoringCoordinator.swift:174`) → `isCodexDesktopAppRunning()` (`:1418`) → `-[NSRunningApplication bundleIdentifier]` → LaunchServices 同步 XPC（`_LSCopyApplicationInformation` / `xpc_connection_send_message_with_reply_sync`）。
4. **本地数据规模与格式核验：**
   - `~/.codex/sessions` 总大小 **11 GB**，包含 **9,647** 个 `rollout-*.jsonl` 文件（单文件最大达 **49 MB**）。
   - 抽检 2026-11-30 至 2026-12-01 最新 20 个 `rollout-*.jsonl` 文件，其中 `rate_limits` 结构为：
     ```json
     "rate_limits":{"limit_id":"codex","limit_name":null,"primary":null,"secondary":null,...}
     ```
     且整个 2026-11 / 2026-12 目录中 `"used_percent"` 匹配数为 **0**。

---

## 3. 根因逐项分析（按严重程度排序）

### 原因 1 [P0 — 实测 276% CPU 与 1.2GB 峰值内存的直接元凶]：`CodexUsageLoader.load()` 无上限全量扫描 + 整文件读取/逐行 JSON 解析 + 并发任务叠加

**核心位置：**
- `Sources/OpenIslandCore/CodexUsage.swift:70-121, 123-142, 144-174, 218-236`
- `Sources/OpenIslandApp/HookInstallationCoordinator.swift:969-982, 1409-1420`
- `Sources/OpenIslandApp/AppModel.swift:650-656, 1144-1147`

**叠加放大的 6 个缺陷：**
1. **启动双发 + 周期重叠并发：** 只要 `~/.codex/sessions` 存在即默认开启监控（`AppModel.swift:653-655`）。启动时 `AppModel.swift:1145` 先调用一次 `hooks.refreshCodexUsageState()`，紧接着 `:1146` 调用 `hooks.startCodexUsageMonitoringIfNeeded()`，其循环在首次 `sleep(120s)` 前**立刻**再调用一次 `refreshCodexUsageState()`（`HookInstallationCoordinator.swift:1415-1418`）。此外 `refreshCodexUsageState()` 无任何在途任务去重或取消机制——当单次全量扫描耗时超过 120 秒时，每过 120 秒就会再叠起一条新的 `Task.detached(priority: .utility)` 线程并发扫描同一批文件（现场采样即观测到 2~3 条线程同时以 ~95% CPU 跑同一函数）。
2. **无剪枝遍历整个目录树：** `CodexUsageLoader.load`（`CodexUsage.swift:75-101`）使用 `fileManager.enumerator(at: rootURL, ...)` 遍历并 `stat` `~/.codex/sessions` 下全部 9,647 个文件，无日期目录剪枝，也无文件上限与 `(path, size, mtime)` 缓存。
3. **无兜底的回退死扫（Exhaustive Fallback）：** `CodexUsage.swift:111-118` 按修改时间降序逐个扫描文件，直到找到含非空 `windows` 的快照才返回。当新版 Codex CLI / App 写入的 `token_count` 事件中 `rate_limits.primary == null && secondary == null` 时，`windows.isEmpty`（`:160-165`）返回 `nil`，迫使逻辑**逐一读完历史全部 11 GB / 9,647 个文件**，且每次返回 `nil` 后下一轮周期又重头再来。
4. **整文件读入内存 + 三重编码往返 + 全行 JSON 解析：** `loadLatestSnapshot`（`:124-139`）调用 `String(contentsOf: fileURL, encoding: .utf8)` 把整份 15–80+ MB 文件一口气读入内存（`CodexSessionTracking.swift:525-529` 注释亦记录真实 rollout 可达 80+ MB）；`contents.enumerateLines` 触发 Swift `String` 到 `NSString` 的 UTF-16 Breadcrumbs 与索引计算；随后对**每一行**（包括巨型工具输出/Diff/上下文行）都执行 `line.data(using: .utf8)`（`:219`）和 `JSONSerialization.jsonObject`（`:220`）以及 `[String: Any]` 动态桥接（`:221`），完全没有预先过滤 `"token_count"` 或从文件末尾逆向读取。
5. **逐行创建 `ISO8601DateFormatter()`：** `CodexUsageLoader.timestamp(from:)`（`CodexUsage.swift:233`）每次命中都会实例化新的 `ISO8601DateFormatter`。
6. **无条件触发 `@Observable` 写：** `HookInstallationCoordinator.swift:977` 直接赋值 `self.codexUsageSnapshot = snapshot`，未判断 `!=`。
7. **运行时关闭开关无法立即停止轮询：** `AppModel.showCodexUsage.didSet`（`AppModel.swift:293-298`）此前只写 `UserDefaults`，未取消已启动的 `codexUsageMonitorTask` / 在途扫描任务，导致用户在设置中关闭“显示 Codex 用量”后，若未重启进程，后台 120s 轮询仍会继续消耗 CPU。

---

### 原因 2 [P0 — 子进程风暴陷阱]：`isResolvingInitialLiveSessions` 永久卡在 2 秒全量轮询，引发 `ps` + `N×lsof` + `4×osascript` + `tmux` 重复风暴

**触发链与核心位置：**
1. `AppModel.startIfNeeded()`（`AppModel.swift:1123`）置 `isResolvingInitialLiveSessions = true`。
2. `ProcessMonitoringCoordinator.startMonitoringIfNeeded()`（`ProcessMonitoringCoordinator.swift:108-190`）主循环每 2 秒唤醒一次（`codexAppRunningProbeInterval = 2` `:52`；`monitoringWakeInterval` 取 `min(2, pollInterval)` `:72-83, :187`）。
3. 只要 `isResolvingInitialLiveSessions == true`，`shouldPerformFullMonitorReconcile` 恒返回 `true`（`:92-94`），`monitoringPollInterval` 固定为 `startupPollInterval = 2s`（`:51, :65-67`），而非正常的 `activePollInterval = 60s`（`:53`）或 `idlePollInterval = 300s`（`:54`）。
4. `isResolvingInitialLiveSessions` 仅在 `sessions.isEmpty`（`:250`）或 `resolutionReport.isAuthoritative == true`（`:317, :323`）时清零。
5. `resolutionReport.isAuthoritative` 要求 `ghosttyAvailability.isAuthoritative && terminalAvailability.isAuthoritative && itermAvailability.isAuthoritative` 同时为真（`TerminalSessionAttachmentProbe.swift:288-290`）。
6. 当 **Ghostty 或 Terminal.app 正在运行**，但 AppleScript 失败或超时（如 Automation TCC 权限未授、Ghostty 版本未带 AppleScript 字典、或超过 1 秒超时）时，`ghosttySnapshotAvailability()` / `terminalSnapshotAvailability()` 返回 `.unavailable(appIsRunning: true)`（`TerminalSessionAttachmentProbe.swift:1131, 1144`），其 `isAuthoritative` 为 **`false`**（`:64-70`）。
7. **后果：** 只要存在任意存活会话且 Ghostty/Terminal AppleScript 不可用，`isResolvingInitialLiveSessions` 将**永远保持 `true`**，导致以下整套重型子进程管线每 **2 秒** 执行一次：
   - `ActiveAgentProcessDiscovery.discover()`（`ActiveAgentProcessDiscovery.swift:58-266`）：
     - 派生 `1× /bin/ps -Ao pid=,ppid=,tty=,command=`（`:269`）。
     - **串行逐 PID 派生 `/usr/sbin/lsof -a -p <pid> -Fn`**（覆盖 `codex`/`claude`/`cursor-agent`/`opencode`/`gemini`/`kimi`/`grok`/`agy`/`pi`/`omp`，`:133-476, :680-682`），每个超时 200ms（`:6`）且额外创建 `.utility` reader 任务（`:979`）。
     - 对所有未匹配终端的 TTY 进程（如 `tmux` 下运行），**按进程逐个无缓存**调用 `resolveTmuxInfo`（`:170, :318, :353, :420, :489`），每个进程派生 `tmux list-panes -a`（`:1081`）+ `tmux list-clients`（`:1113`）+ 可选 `/usr/bin/which tmux`（`:1028`）。
     - `firstUUID(in:)` 每次调用重新编译 `NSRegularExpression`（`:707-720`）。
   - `TerminalSessionAttachmentProbe`（`ProcessMonitoringCoordinator.swift:144-145`）：对 Ghostty 和 Terminal.app 各派生 1 次 `/usr/bin/osascript`（1s 超时，`TerminalSessionAttachmentProbe.swift:1170-1259, 1323`）。
   - `TerminalJumpTargetResolver.resolveJumpTargets`（`ProcessMonitoringCoordinator.swift:146`、`TerminalJumpTargetResolver.swift:46-134`）**在同一轮 tick 内重复查询**：
     - 只要存在带 `terminalTTY` 或 `tmuxTarget` 的会话（几乎所有 CLI 会话），即使未运行 tmux 也会再派生 `tmux list-panes -a`（`:69-80, :313`）及 `/usr/bin/which tmux`（`:352`）。
     - **第二次**向 Ghostty 派生 `/usr/bin/osascript`（3s 超时，`:83-98, :677-726, :811`）。
     - **第二次**向 Terminal.app 派生 `/usr/bin/osascript`（3s 超时，`:120-131, :728-774, :811`）。
     - 对 Kaku/WezTerm（`:101-117`），在 `for session in weztermFamilySessions` 循环内部派生 `kaku/wezterm cli list --format json`（每会话一次而非每应用一次）。
   - **启动期主线程阻塞 + 双重运行：** `AppModel.applyStartupDiscoveryPayload`（`AppModel.swift:1744-1745`）在 `@MainActor` 上**同步**调用 `monitoring.reconcileSessionAttachments()`（传入 `nil` 参数，在主线程直接阻塞执行上述全套进程/AppleScript 探测），随后立即调用 `monitoring.startMonitoringIfNeeded()`，由于 `nextFullReconcileAt = Date.distantPast`（`ProcessMonitoringCoordinator.swift:118`），第 0 秒再立即跑第二遍。

---

### 原因 3 [P1 — 持续 GPU/CPU 渲染与合成开销]：展开态 15 FPS `.drawingGroup()` 整行重绘 + 折叠态常驻透明大窗无限动画 + 设置页后台动画泄漏

1. **展开态 15 FPS `TimelineView` + 动态模糊半径阴影穿透整行 `.drawingGroup()`（Metal 离屏光栅化）：**
   - `IslandSessionStateIndicator.animatedDot`（`AppModelTypes.swift:60, 81-84`）为默认样式，在 `presence == .running || isActionable` 时返回 `1.0 / 15.0`（15 FPS）。
   - `IslandSessionRow` 在 `model.notchStatus == .opened && !isActionable` 时对**整行**（约 520–540pt × 80–150pt @2x）套用 `.drawingGroup()`（`Views/IslandPanelView.swift:81-91, 611, 653, 703, 1323`）。
   - 行内 `statusIndicator`（`IslandPanelView.swift:1950-1960, 1980-1987`）嵌套 15 FPS `TimelineView`，每帧驱动 9×9 圆点的 `.scaleEffect(1 + pulse * 0.18)` 与**动态半径高斯阴影** `.shadow(color: ..., radius: 4 + pulse * 3)`。因为 `.drawingGroup()` 把整行压平为单张 Metal 离屏纹理，小小圆点每帧跳动都会迫使整行重新光栅化（`N_running × 15` 次/秒全行重绘）。即使在 `isActionable` 行关闭了 `.drawingGroup()`，15 FPS `TimelineView` + 动态阴影仍持续运行，且审批/提问卡片不会自动收起（`IslandSurface.swift:18-21`）。此外每个活跃 Claude 子代理还各自多挂一个 1 Hz `TimelineView`（`IslandPanelView.swift:1435-1439`）。
2. **折叠态常驻全尺寸透明 `.statusBar` 面板 + `UnifiedBars` 无条件重建图层：**
   - `NotchPanel` 永远处于 `orderFrontRegardless()`（从不 `orderOut`），透明（`isOpaque = false, backgroundColor = .clear`），层级为 `.statusBar`，且窗口尺寸永远保持为**完全展开时的面板大小**（`OverlayPanelController.swift:126-130, 140, 489-512`）。
   - `v6ClosedSurface(resolvedClosedPill)` 永不卸载，展开时仅设为 `.opacity(0)`（`IslandPanelView.swift:233-235`）。
   - 只要任意会话处于 `.running` 或 `.waiting`：`UnifiedBars.LayerView`（`Views/UnifiedBars.swift:165-208`）给 3 个 `CAShapeLayer` 挂上 `repeatCount = .infinity` 的缩放/透明度关键帧动画；`islandRightSlot == .agents` 时 `AgentsGridWaitingTile`（`Views/V6NotchContent.swift:169-186`）运行 `repeatForever` 动画——即使面板已展开、该图层被设为 `opacity(0)` 依然以屏幕刷新率（60–120 Hz）驱动 WindowServer 合成。
   - 更严重的是 `UnifiedBars.LayerView.update(mode:tint:)`（`Views/UnifiedBars.swift:61-63, 88-97, 99-134`）**完全不检查 `mode`/`tint` 是否变化**，每次调用无条件执行 `needsLayout = true`，触发 `layout()` → `configureLayers()` 重新分配 3 个 `CGPath`、`removeAllAnimations()` 并重新添加 `CAKeyframeAnimation`。因此 `IslandPanelView` 的任意重算都会重置波形动画。
3. **外观设置页（`AppearanceSettingsPane`）关闭后动画仍在后台空转：**
   - `AppearanceSettingsPane` 所在的 `Window(id: "settings")` 关闭时仅通过 `orderOut(nil)` 隐藏（`OpenIslandApp.swift:79-83, 99-101`）。
   - 一旦用户访问过 Appearance 标签页，`previewStage` 内的 `TimelineView(.periodic(from: .now, by: 0.25))`（4 Hz，`AppearanceSettingsPane.swift:175-184`）会把未曾被读取的 `now: context.date` 传入 `IslandPreviewPill`（`V6NotchContent.swift:338-356`），每 250ms 触发一次 `UnifiedBars` 路径销毁重建；同时默认开启的 `previewAutoCycle`（`AppearanceSettingsPane.swift:15, 212-214, 236-250`）每 2 秒触发带动画的状态切换，重绘含 3 分支 `ViewThatFits` 与 `.shadow(radius: 22)` 的完整预览列表（`:918-957`）。

---

### 原因 4 [P1 — 主线程事件级联与 Codex 周期扫描]：`AppModel.applyTrackedEvent` 触发同步 `@MainActor` 文件 I/O 与三重状态写；Codex 10s 全树枚举与 `O(N²)` 行解析

1. **`AppModel.applyTrackedEvent` 事件风暴放大器（`AppModel.swift:1538-1620`）：**
   每次来自任何工具（Claude/Codex/Cursor/OpenCode/Gemini/Pi/Grok/Antigravity）的桥接事件在 `@MainActor` 上依次引发：
   - **最多 3 次 `state` 写入：** `state.apply(event)`（`:1568`）→ `monitoring.markSessionAttached(for:)`（`:1571`，调用计算属性 `state` 的 `mutating` 方法必定触发 `didSet`）→ `monitoring.markSessionProcessAlive(for:)`（`:1572`）。每次 `state.didSet`（`:50-56`）都会清空 `_cachedSessionBuckets` 并派发 `bridgeServer.updateStateSnapshot(state)`。纯 `.sessionHeartbeat`（`:1543-1546`）也会修改 `lastHeartbeatAt`（`SessionState.swift:253-266`）引发 UI 无效刷新。
   - **阻塞 `@MainActor` 的同步文件 I/O：** `discovery.refreshCodexRolloutTracking()`（`AppModel.swift:1575` → `SessionDiscoveryCoordinator.swift:427-445`）每 15s 在 `@MainActor` 同步扫描 `~/.codex/archived_sessions` 并逐个正则匹配文件名（`CodexSessionTracking.swift:229-256`），且随后调用 `codexRolloutWatcher.sync(targets:)`——其内部通过 **`queue.sync`**（`CodexSessionTracking.swift:1594`）并**无条件执行 `pollLocked()`**（`:1642`），在主线程等待打开/读取/JSON 解析所有被追踪的 Codex rollout 文件，**即便触发事件来自 Claude/OpenCode 或来自 `CodexRolloutWatcher` 自身**。
   - **无视可见性的窗口重算：** `OverlayUICoordinator.refreshOverlayPlacementIfVisible()`（`OverlayUICoordinator.swift:302-310`）实际上**未检查面板是否打开**，哪怕 `notchStatus == .closed` 也执行 `reposition()`：扫描 `NSScreen.screens` 两次、主线程运行 `NSString.boundingRect` 计算高度（`OverlayPanelController.swift:606`）、必要时调用 `panel.setFrame(..., display: true)`（`:175`），并无条件覆盖非 `Equatable` 的 `@Observable overlayPlacementDiagnostics`（被 `AppModel.activeAppearanceProfile` 读取，`AppModel.swift:386`）。
   - **5 份注册表全量落盘：** `:1577-1581` 每次事件均取消并重排全部 5 个注册表（Codex/Claude/OpenCode/Cursor/Pi）的 250ms 防抖写盘任务（`SessionDiscoveryCoordinator.swift:524-538`）。
2. **Codex.app 运行期高频目录与文件扫描：**
   - 2 秒监控循环在 `isCodexDesktopAppRunning()` 为真时触发 `onCodexAppMaintenanceTick`（`ProcessMonitoringCoordinator.swift:174-177`、`SessionDiscoveryCoordinator.swift:422-481`）。
   - 每 **10 秒** 调用 `rediscoverCodexAppSessionsIfNeeded()`（`:468-481`）遍历整个 `~/.codex/sessions` 目录树并 `stat` 全部 `rollout-*.jsonl`——即便 `codexAppServer.isConnected == true` 也照常执行（尽管注释 `:465-466` 写着仅作为 app-server 不可用时的 fallback）。
   - 每 **3 秒** `CodexRolloutWatcher` 定时器（`CodexSessionTracking.swift:1576-1643`）读取活跃会话增量内容；增量行切分采用 `while` 循环内的 **`buffer.removeSubrange(...newlineIndex)`**（`CodexSessionTracking.swift:685-687, 1715-1717`），在多行批量读取时呈 `O(N²)` 复杂度（同样写法存在于 `ClaudeTranscriptDiscovery.swift:234-236`、`BridgeServer.swift:2835-2837`、`BridgeTransport.swift:351-353`），且每行解析重新创建 `ISO8601DateFormatter()`（`CodexSessionTracking.swift:764, 1862-1870`；`ClaudeTranscriptDiscovery.swift:120`）。

---

### 原因 5 [P2 — 常驻主线程唤醒与 SwiftUI 重绘放大器]

1. **全天候 20 Hz 全局 `.mouseMoved` 监听（`OverlayPanelController.swift:234-270, 892-927`）：**
   全局 + 本地 `.mouseMoved` 监听器永不停止，以 0.05s（20 Hz）节流，每次在已经是主线程的回调中仍多包一层 `Task { @MainActor in ... }`（`:905, 913`）；`handleMouseMoved` 在面板已展开时仍无条件调用 `isPointInClosedSurfaceArea`（`:251`），每次枚举 `NSScreen.screens` 并计算 `screen.notchSize`（`:213-227, 373-382, 467-477, 522-530, 951-965`）。
2. **全天候 2 秒 `@MainActor` XPC 轮询（`ProcessMonitoringCoordinator.swift:52, 72-83, 113-189, 1468-1472`）：**
   即使 0 会话完全空闲（`idlePollInterval = 300s`），由于 `codexAppRunningProbeInterval = 2s`，主线程仍每 2 秒被唤醒一次，遍历 `NSWorkspace.shared.runningApplications`（经现场采样确认每次访问 `bundleIdentifier` 会触发同步 LaunchServices XPC），并两次读取 `state.sessions`（每次读取均分配并 `localizedStandardCompare` 排序数组，`SessionState.swift:10-18`）。
3. **无条件 5 秒 Claude Usage 轮询与 `@Observable` 写（`HookInstallationCoordinator.swift:942-967, 1396-1407`、`AppModel.swift:1142-1143`）：**
   启动时同样调用两次（`:1142` + 循环首轮），此后无论是否安装 Claude Code 均每 5 秒在后台读取 `~/.claude/settings.json` 与 `/tmp/open-island2-rl.json` / `/tmp/vibe-island-rl.json`（`ClaudeStatusLineInstallationManager.swift:114-156`、`ClaudeUsage.swift:41-133`），并**无 `!=` 守卫直接赋值** `claudeStatusLineStatus` 与 `claudeUsageSnapshot`（`HookInstallationCoordinator.swift:958-959`），导致观测者（`IslandPanelView`、`SetupSettingsPane`）每 5 秒被强制刷新一次。
4. **`IslandPanelView.body` 重绘放大器：**
   - `targetOverlayScreen` 在单次 `body` 求值中被调用 **5–8 次**（`IslandPanelView.swift:137-144`），每次线性扫描 `NSScreen.screens` 并调用 `CGDisplayCreateUUIDFromDisplayID` + `CFUUIDCreateString`（`OverlayDisplayConfiguration.swift:236-249`）。
   - `IslandSessionRow` 将 `@State replyText` 放在行视图自身（`:1276`），且 `body` 内直接执行 `Markdown(completionMessageText)`（`:1779-1785`），导致每次悬停（`@State isHighlighted` `:1329`）、每次按键输入回复、每 5s Claude Usage 刷新、每 30s `TimelineView`（`:553`）都在主线程重新解析整段 Markdown。
   - `adaptiveUsageSummaryView` 在刘海屏上实例化两次（`splitUsageProviders`），每次构造 6 分支 `ViewThatFits` 并于每分支内重复 `new DateComponentsFormatter()`（`:894-911, 1069-1178`）。
   - `NotchHostingView.layout()` 每次布局递归遍历全部 `NSView` 子树（`OverlayPanelController.swift:852-873`）。

---

### 原因 6 [P3 — 外部子进程 CPU]：`OpenIslandHooks` 单次 Hook 事件的子进程开销

- **位置：** `Sources/OpenIslandHooks/OpenIslandHooksCLI.swift:78-149`、`Sources/OpenIslandCore/ClaudeHooks.swift:947-1051, 1294-1400`、`Sources/OpenIslandCore/CodexHooks.swift:544-638`、`Sources/OpenIslandCore/WarpProcessResolver.swift:39-130`、`Sources/OpenIslandCore/WarpSQLiteReader.swift:349-386`。
- **机制：** 虽然计入短生命周期子进程而非 `OpenIslandApp` PID，但在 Agent 密集调用工具（每秒多次 `PreToolUse` / `PostToolUse`）时会导致整机高负载：
  - 每次 Hook 均先派生 `/usr/bin/tty`（管道 stdin 下失败）再回退 `/bin/ps -p <ppid> -o tty=`。
  - 在 **iTerm / Terminal.app** 下，每次 Hook 都会派生 `/usr/bin/osascript`（仅 Ghostty 限制在 `SessionStart`/`UserPromptSubmit`）。
  - 在 **Warp** 下，每次 Hook 在 `WarpProcessResolver.resolveCurrentPaneContext()` 向上遍历最多 16 层父 PID，每层派生 **2 次 `/bin/ps`**（最多 32 次 `ps`）+ 1 次 `/usr/bin/pgrep` + 打开查询 Warp SQLite 数据库。

---

### 已核实排除的非问题项（Verified Non-Issues）

- **Socket / IPC 事件循环无忙等（Busy-Spin）：** `BridgeServer`（`BridgeServer.swift:159-309`）、`LocalBridgeClient`（`LocalBridgeClient.swift:51-160`）基于非阻塞 `AF_UNIX` + `DispatchSourceRead`，正确处理 `EAGAIN`/`EOF`；`CodexAppServerClient`（`CodexAppServer.swift:161-182, 298-328`）在 `data.isEmpty` 时置 `readabilityHandler = nil`，无 EOF 空转；`WatchHTTPEndpoint` 默认关闭（`watchNotificationEnabled = false`）。
- **Git 分支解析已缓存：** `WorkspaceNameResolver.gitBranch`（`WorkspaceNameResolver.swift:48-91`）使用 `TimedCache(ttl: 30)`。
- **未使用的重型图形 API：** 代码库中未使用 `CADisplayLink`、`CVDisplayLink`、`NSVisualEffectView`、`.blur(...)`、`CGWindowListCopyWindowInfo`；`AXUIElement` 仅用于显式启用的测试 Harness（`HarnessArtifactRecorder.swift:412-613`），生产环境不运行。

---

## 4. 分阶段优化方案

### Phase 0：立即止血（消除 276% CPU、1.2 GB 内存与 2s 子进程风暴）

1. **重构 `CodexUsageLoader` 与 `HookInstallationCoordinator.refreshCodexUsageState()`：**
   - **单飞任务与去重：** 在 `HookInstallationCoordinator` 中保存 `codexUsageRefreshTask: Task<Void, Never>?`，若已有扫描在进行则跳过（或取消前序后再启动）；移除 `AppModel.swift:1145` 与 `startCodexUsageMonitoringIfNeeded()` 之间的启动双调；仅在 `snapshot != self.codexUsageSnapshot` 时更新 `@Observable` 属性。
   - **目录日期剪枝与扫描上限：** 按 `~/.codex/sessions/YYYY/MM/DD` 目录名降序遍历（而非 `FileManager.enumerator` 一股脑枚举 9,647 个文件），优先只扫描最近 1~3 天（或最多前 20 个最新修改的 `rollout-*.jsonl` 文件），彻底避免因新格式 `rate_limits.primary == null` 回退扫描 11 GB 历史档案。
   - **正/负结果缓存：** 基于 `(filePath, fileSize, modifiedAt)` 维护内存缓存——若文件未变化，无论上次是否解析出快照（包括明确无 `rate_limits` 窗口的“负结果”），均直接命中缓存不重读。
   - **逆序尾部流式读取 + 字节级预过滤：** 用 `FileHandle` 从文件末尾以 64 KB 分块逆向读入（`seekToOffset` + `readData`），逐行在原始 UTF-8 `Data` 上先做字节子串匹配（包含 `"token_count"` 且包含 `"used_percent"`，排除 `"primary":null,"secondary":null`），命中后才调用 `JSONDecoder` / `JSONSerialization`；一经找到最新一条有效快照立即 `return`；将 `ISO8601DateFormatter` 提升为线程安全的静态复用实例（或手写轻量 ISO8601 解析）。
2. **解除 `isResolvingInitialLiveSessions` 2 秒死锁并消除重复探测：**
   - **收敛启动期快速轮询：** 在 `ProcessMonitoringCoordinator` 中为启动解析设置硬上限（如最多 3 次或启动后 10 秒内），且当 `TerminalSessionAttachmentProbe` 返回 `.unavailable(appIsRunning: true)`（TCC 未授权或版本不支持 AppleScript）时不再无限期卡在 `startupPollInterval = 2s`，改按退避周期（如 60s）或仅在收到应用激活/hook 事件时重试。
   - **合并重复探测：** 让 `TerminalSessionAttachmentProbe` 与 `TerminalJumpTargetResolver` 在单次对账周期内共享同一份 Ghostty / Terminal.app / tmux 快照，消除重复的 `osascript` 与 `tmux list-panes`；`kaku`/`wezterm cli list` 按应用每次仅执行 1 次而非按 session 循环执行。
   - **批量化 / 原生替代 `lsof`：** 将逐 PID 串行 `lsof -a -p <pid>` 改为单次批量调用 `lsof -a -p pid1,pid2,... -Fn`（或使用 Darwin `libproc` 的 `proc_pidinfo` / `PROC_PIDVNODEPATHINFO` 直接获取进程 CWD，零子进程开销）；将 `ActiveAgentProcessDiscovery.firstUUID(in:)` 的 `NSRegularExpression` 提升为 `static let`。
   - **清理启动同步阻塞：** 移除 `AppModel.applyStartupDiscoveryPayload` 中 `@MainActor` 同步 `reconcileSessionAttachments()`，统一由后台协调器异步执行一次并正确初始化 `nextFullReconcileAt`。

### Phase 1：核心后台与主线程架构解耦

1. **收敛 `AppModel.applyTrackedEvent` 级联开销：**
   - **合并 `SessionState` 写入：** 将 `state.apply(event)`、`markSessionAttached`、`markSessionProcessAlive` 合并为单次状态更新，确保 `state.didSet`、`_cachedSessionBuckets` 失效及 `bridgeServer.updateStateSnapshot` 每事件至多触发一次；对纯 `.sessionHeartbeat` 更新避免触发面板重布局。
   - **异步化 `CodexRolloutWatcher.sync`：** 禁止在 `@MainActor` 通过 `queue.sync` 阻塞读盘；非 Codex 工具事件以及 `CodexRolloutWatcher` 自身上报的事件不再回流触发 `pollLocked()`；仅在监控目标集合实际变化时再增量扫描。
   - **修复可见性判断与按需落盘：** `OverlayUICoordinator.refreshOverlayPlacementIfVisible()` 在 `notchStatus == .closed` 时跳过展开态面板高度计算（`boundingRect`）、`panel.setFrame` 与全屏幕诊断；使 `OverlayDisplayDiagnostics` 遵循 `Equatable` 避免无效通知；为 5 个会话注册表增加脏标记，只编码落盘发生变更的注册表。
2. **优化 Codex.app 后台维护与通用行解析器：**
   - 遵循代码注释意图：当 `codexAppServer.isConnected == true` 时跳过或将 `rediscoverCodexAppSessionsIfNeeded()` 降频至 60–120s，且仅扫描当天/昨天日期目录。
   - 将 `CodexArchivedSessionIndex.archivedSessionIDs()` 移出 `@MainActor`，基于目录 `mtime` 缓存，并用纯字符串前后缀判断替代逐文件名正则匹配。
   - 修复 `CodexSessionTracking.swift`、`ClaudeTranscriptDiscovery.swift`、`BridgeServer.swift`、`BridgeTransport.swift` 中循环 `buffer.removeSubrange` 的 `O(N²)` 行切分，改为单遍扫描换行符切片并在循环结束后统一 `removeFirst(consumed)`。

### Phase 2：UI 渲染、动画与事件循环优化

1. **消除持续离屏光栅化与隐形动画：**
   - **拆分 `.drawingGroup()` 与脉冲点：** 将 `.drawingGroup()` 从整行 `IslandSessionRow` 移除（或仅包裹静态背景），并取消 15 FPS `TimelineView` + 动态 `.shadow(radius:)`；改为固定圆点或直接由 CoreAnimation 驱动独立小图层的轻量化透明度呼吸动画。
   - **修复 `UnifiedBars` 无效重绘并停用不可见动画：** 在 `UnifiedBars.LayerView.update(mode:tint:)` 开头加入 `guard mode != currentMode || tint != currentTint else { return }`；在 `notchStatus == .opened`（隐藏态）时条件卸载 `v6ClosedSurface` 与 `AgentsGridWaitingTile`（或显式暂停其 `CALayer` 动画），而非以 `.opacity(0)` 在后台空跑 60–120 Hz 动画；考虑空闲/折叠态下将 `NotchPanel` 尺寸收紧为实际显示区域。
   - **收紧 `AppearanceSettingsPane` 生命周期：** 删除 `IslandPreviewPill` 外层未读取 `now` 的 4 Hz `TimelineView`；监听 Settings 窗口可见性（`onDisappear` / `NSWindow.didChangeOcclusionStateNotification` / `willCloseNotification`），窗口隐藏（`orderOut`）后立即停止 `previewAutoCycle` 任务。
2. **消除常驻主线程轮询与 SwiftUI 重绘放大器：**
   - **事件驱动替代 2s `NSWorkspace` 轮询：** 通过 `NSWorkspace.shared.notificationCenter` 监听 `didLaunchApplicationNotification` 与 `didTerminateApplicationNotification` 维护 Codex.app 运行状态，使 `ProcessMonitoringCoordinator` 在无会话空闲期真正进入 300s 休眠。
   - **缓存屏幕与刘海几何：** 仅在启动及 `NSApplication.didChangeScreenParametersNotification` 时计算并缓存 `targetOverlayScreen` 与 `closedSurfaceRect`，彻底消除 20 Hz `.mouseMoved` 与每次 `IslandPanelView.body` 中 5–8 次 `NSScreen.screens` + `CGDisplayCreateUUIDFromDisplayID` 查询；去掉 `.mouseMoved` 回调里多余的 `Task { @MainActor }` 包装并在 `.opened` 时提前返回。
   - **优化 Claude Usage 与 `IslandSessionRow`：** 为 `claudeStatusLineStatus` / `claudeUsageSnapshot` 增加 `!=` 赋值守卫，并用 `DispatchSourceFileSystemObject` 或先比对文件 `mtime` 替代无条件 5s 全量读取 `~/.claude/settings.json`；将 `ReplyTextField` 的 `@State replyText` 下沉至独立子视图并缓存 `MarkdownContent`，复用静态 `DateComponentsFormatter`。

### Phase 3：外部 Hook CLI 优化

- 对高频事件（`PreToolUse`、`PostToolUse` 等）参考现有 Ghostty 策略，仅在 `SessionStart` / `UserPromptSubmit` 执行重型 `osascript`（iTerm/Terminal）与 Warp 终端上下文解析，后续事件沿用会话缓存或在进程侧通过单次 `ps` / `proc_pidinfo` 快速提取父链。

---

## 5. 验证与量化验收标准

在实施上述各阶段改动后，建议通过以下手段进行前后对比验收：

1. **进程与线程基线对比（`ps` / `sample`）：**
   - 在本机同等数据规模下（`~/.codex/sessions` ~11 GB / 9,647 文件，最新 rollout `rate_limits.primary == null`）：
     - `ps -eo pid,pcpu,pmem,rss,comm`：静置空闲（0 活跃会话）CPU 应从 **276.2%** 降至 **< 1%–2%**；物理内存稳定在 **< 100 MB**（消除 1.2 GB 峰值）。
     - `ps -M <pid>`：不存在长期处于 `STAT R` 且占用 > 5% CPU 的后台线程。
     - `sample <pid> 5 1`：无 `CodexUsageLoader` 堆栈热点，空闲期主线程无每 2 秒一次的 `_LSCopyApplicationInformation` XPC 唤醒。
2. **场景化功耗测试：**
   - **折叠态 + 有运行中会话：** 确认 `UnifiedBars` 无重复 `configureLayers()` 路径重建；
   - **展开态 + 列表含多条运行中会话 + 输入回复：** 确认无 15 FPS 全行重绘，打字无 `Markdown` 全量重解析；
   - **关闭 Settings 窗口：** 确认 `AppearanceSettingsPane` 的 `previewAutoCycle` 与预览定时器完全停止。
3. **单元测试补齐（`swift test`）：**
   - 为 `CodexUsageLoader` 补充测试：逆序尾部解析正确性、`(size, mtime)` 正/负缓存命中、`rate_limits.primary == null` 时在扫描上限内快速收敛；
   - 为 `ProcessMonitoringCoordinator` 补充测试：Ghostty/Terminal `.unavailable(appIsRunning: true)` 不应永久锁定在 2 秒轮询。
