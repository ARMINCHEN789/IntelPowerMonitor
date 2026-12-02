# Changelog

## 0.1.0 增量 — 窗口尺寸与自适应布局（2026-12-02，版本号未变）

- 默认窗口改为 **880×620**（面积约为原 1220×880 布局的一半），由 `AppDelegate`
  在启动时通过 AppKit 设定；不使用 autosave name，每次打开都是紧凑尺寸，
  会话内可自由拖拽放大。
- 窗口下限从 `1080×760` 放开到 `620×440`（原下限本身就阻止缩小）；根视图补
  `idealWidth/idealHeight` 与 `maxWidth/maxHeight: .infinity`，保证内容跟随窗口。
- 布局列数按可用宽度自适应（SwiftUI preference 取初值 +
  `NSWindow.didResizeNotification` 作为 resize 权威来源，只认主窗口）：
  - ≥1000pt：5 列 RAPL 域卡片、详情双栏（等同原大窗口布局）
  - 720–1000pt：4 概览卡片、2 图表、3 域卡片、详情单栏（默认尺寸）
  - <720pt：2 概览卡片、1 图表、2 域卡片、详情单栏
- 「CPU 支持矩阵」与「关于」弹窗改用 min/ideal 约束，不再写死尺寸，
  小窗口下不会被顶出屏幕。
- 新增 `scripts/package-release.sh`：生成源码包 / 二进制包 / SHA256SUMS /
  RELEASE_NOTES / MANIFEST，并硬断言 EFI 备份与 SMBIOS 数据绝不进入发布物。
- 新增 `.gitignore`，排除 `backup/`（含 OpenCore `config.plist`）、`build/`、`dist/`。
- 验证：`bash scripts/verify.sh` 六段全绿；实机回读窗口 frame `880×620`、
  `minSize 620×440`、`resizable=true`；模拟拖拽到 1300×900 后布局由
  `4·2·3·单栏` 切换为 `4·2·5·双栏`，采样循环持续出数。

## 0.1.0 增量 — App 图标（2026-12-02，版本号未变）

- 新增 `scripts/make-icon.swift` / `make-icon.sh`：Core Graphics 矢量绘制，
  直接输出 10 种尺寸 PNG，`iconutil` 打包成 `.icns`；不需要 Xcode 资源目录或外部图片工具。
- 两套变体：默认 `AppIcon.icns`（Intel 蓝 squircle + 能量环 + CPU 芯片 + 功率脉冲 +
  `intel` 字标），以及无字标的 `AppIcon-Minimal.icns`。1024 预览 PNG 一并保留在 Resources。
- 小尺寸自适应：≤128px 去掉芯片引脚，≤64px 再去掉字标并加粗线条。
- `Info.plist` 增加 `CFBundleIconFile`；`build-app.sh` 复制图标并支持
  `IPM_ICON=minimal` 切换，缺失图标时自动生成；`make icon` 提供手动重绘入口。
- `verify.sh` 增加图标校验（icns 反解 10 个尺寸 + plist 声明）；实测
  `NSWorkspace.icon(forFile:)` 回读到自绘图标，minimal/brand 切换比对通过。
- 修改前已备份 `Info.plist` / `build-app.sh` / `Makefile` 到 `backup/`。

## 0.1.0 — 初始版

首个可用版本：Intel 12 代（Alder Lake）→ 最新一代（Panther Lake / Wildcat Lake）客户端 CPU
的精细电源 / 能耗实时监控。

### 内核驱动 `IntelPowerMSR.kext`

- `IOService` + `IOUserClient`，`IOResources` 匹配，C ABI selector 0/1/2（读 / 写 / probe）。
- `initWithTask()` 做 root 校验（`kIOClientPrivilegeAdministrator`）。
- MSR 白名单 + 13 个已核对 CPUID 的代际门控 + HWP（`CPUID.06H:EAX[7]`）检测，
  防止读不存在的 MSR 触发 #GP 内核崩溃。
- 客户端 DRAM RAPL (`0x618/0x619/0x61B/0x61C`) 明确拒绝；写入仅开放
  `0x610`(PL1/PL2) / `0x199` / `0x774`(EPP)，且默认关闭。
- `kmod_info.c` 显式提供 `_kmod_info`，无需 Xcode 工程即可编译，可被 OpenCore 注入。
- 实测编译产物：`Mach-O 64-bit kext bundle x86_64`，`plutil -lint` 通过，
  `nm -um` 无本地未决符号（全部为 KPI 动态解析）。

### 核心库 / CLI

- 13 个 CPUID 的内置支持表，来源 Intel PCM 202604（commit `8574a1f`）。
- RAPL 单位换算、32 位能量计数器回绕、`ΔE/Δt` 功率、累计焦耳。
- PL1/PL2/TDP、DTS 温度 / TjMax、瞬时与 APERF/MPERF 有效频率、VID 电压、
  P/E/LP-E 分组均频、PKG/Core C-state 驻留率、`0x64F` 实时 + 粘性限频位。
- `valid` 域位图：不可用域显示 `N/A`，不伪造 0 W。
- 三后端：`kext`（真实 MSR）/ `pcm`（pcm-sensor-server HTTP）/ `demo`（模拟 MSR，同一解码管线），
  AUTO 逐级回退并记录原因。
- `ipm-cli`：JSON（42 字段）/ CSV（42 列）/ 文本 / `--info` / `--list-cpus` / `--selftest` /
  可选写入（`--allow-writes --set-pl1|--set-pl2|--set-epp`）。
- 36 项自检全部通过。

### macOS App

- SwiftUI，部署目标 macOS 12.0（自绘 Path 曲线，不依赖 macOS 13 Charts 框架）。
- 实时曲线：封装功率 / 频率 / 温度 / 封装 C6 驻留。
- 5 个 RAPL 域卡片、PL1·PL2·TDP、混合架构拓扑、C-state 驻留条、限频原因、
  CPU 支持表、关于面板。
- 后端 / 采样间隔切换、CSV 导出（最近 360 点）、可选电源控制（写入前二次确认）。
- `IPM_DEBUG_DUMP=1` 无界面冒烟钩子，供离线验证采样循环。

### 构建 / 验证 / 文档

- Makefile 主构建（无需 cmake / KDK / SPM），CMakeLists 备用。
- `scripts/build-kext.sh`、`build-app.sh`、`install-kext.sh`（dry-run 默认 + 备份）、
  `install-app.sh`、`verify.sh`（六段式全量离线验证）。
- README + CPU 支持矩阵 + MSR 参考与公式 + 架构 + 构建安装 + 本 CHANGELOG。

### 已核实并修正的两处事实

1. 客户端平台没有 DRAM RAPL 域（PCM `dramEnergyMetricsAvailable()` 只列服务器/HEDT）。
2. TPMI RAPL 只在服务器启用（PCM `initRAPLTPMI()` 的 `isServerCPU()` 判断）；
   早期内部标记 `tpmi_rapl` 已更正为 `msr_rapl`，JSON 字段同步改为 `msr_rapl`。

### 未在本版完成 / 待实机验证

- 没有加载 kext、没有以 root 读真实 MSR；`-b kext` 的真机读数需安装后自行验证。
- per-core MSR 依赖 macOS 线程亲和性提示，不保证精确落核。
- macOS 26 起 kext 被 DriverKit 取代；未来可评估迁移路径。
- 新 CPU 发布后需按 `docs/CPU_SUPPORT.md` 扩展 CPUID 表与内核白名单。
