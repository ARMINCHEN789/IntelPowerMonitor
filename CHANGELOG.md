# Changelog

## 0.2.1 — 混合架构 P/E 分组纠错（2026-12-16）

- **修复**：12 代混合架构 CPU 逐核页 P/E 分组可能显示错误——i7-12700H 曾出现
  「19 个 P 线程 + 1 个 E 线程」（应为 6P/12 线程 + 8E）。macOS 逐核 CPUID.1AH
  读数依赖线程亲和（仅调度提示），可能返回部分正确的垃圾分组（两种类型都有、
  数量合计等于总线程数），恰好绕过原有的可信性检查。
- **加固**：已知型号的期望 P 线程数表提前计算，观察到的分组与表不符时强制
  回退启发式；未知型号要求 P 线程数为偶数（客户端混合架构 P 核均为 SMT 双线程）。
  `IPM_TOPOLOGY_P` 环境变量手动覆盖保留。
- 仅用户态改动（`src/sampler.cpp`），**kext 驱动未变（ABI 0x00020000）**，
  与 0.2.0 驱动配套，无需更换驱动、无需重启。
- 验证：自检 39/39 通过；i7-12700H 真机采样 p_cores=6 / e_cores=8 / threads=20。

## 0.2.0 — IPC 入核 + 功耗链路修复 + 第 7 代起全支持（2026-12-11）

- **IPC 进内核驱动**：IntelPowerMSR.kext 0.2.0 新增 PMC 模块，用固定计数器
  `0x309 / 0x30A` 在内核计算逐核 IPC（`kIPMSelectorPmcArm` selector）；
  采样时 arm、停止即 disarm 还原，只读、无 PMI、普通用户免密码。
  App（sampler `pmcArmAll/pmcDisarmAll` + ScopedAffinity）与 CLI/自检同步接入。
- **CPU 支持 7 代 → 最新**：`cpu_db` / `cpu_models.h` 增加 KBL/CML/ICL/TGL/RKL 条目，
  kext `isClientModel()` 白名单同步；桌面型号禁用 PKG C8-C10（`pkgDeepCStatesAllowed()`）。
- **C-state 动态化**：C ABI 增加 `cstate_valid` 位掩码与 `pkg_c8/c9/c10`，
  UI 按有效位动态生成驻留率行，状态栏摘要同步。
- **功耗修复（关键）**：pkg 功耗改纯 64 位整数 `mW = dE * (1e12 >> u) / dNs`
  ——此前 128 位除法引入 `___udivti3` 未定义符号，kext 开机链接失败被内核静默丢弃；
  修复 sysctl「探大小+取数据」双调用导致 `pkg_mw=0`（结果缓存 + 采样限流）。
  sysctl 文本格式只增不改，下游（ROG 控制中心）向后兼容。
- **频率钳制**：probe 读 `TURBO_RATIO_LIMIT 0x1AD` 取最大睿频比，
  钳制瞬时/有效/逐核频率，消除唤醒瞬间 8.7 GHz 幽灵读数。
- **版本握手**：App 连接 kext 先校验 `IPM_KEXT_VERSION`（0x00020000），
  不匹配报 `IPM_ERR_KEXT_ABI`；App 与 kext 版本锁定同步 0.2.0。
- **界面**：逐核页移除 L2 字样（无数据源不再展示占位）；采样间隔 1/2/5 秒默认 2 秒；
  菜单栏常驻；主题跟随系统。
- **验证**：自检 39/39 通过；i7-12700H 真机验证 kext 加载、逐核 IPC、
  频率 3.7–4.4 GHz、sysctl 功耗、第三方控制中心功耗显示。
- 新增真机截图 08（总览）/ 09（逐核 IPC）；RELEASE_NOTES.md 重写为 0.2.0 中英双语。

## 0.1.1 发布打包与中英发布说明（2026-12-08）

- 新增 `docs/RELEASE_NOTES.md`：GitHub Releases 说明改为**中英双语**（中文在前、英文在后），
  覆盖界面重排、文案纠错对照表、实时数据、免密码只读、独立语言包、CPU 支持表与其他改进。
  `scripts/package-release.sh` 不再内嵌说明文本，改为读取该文件并展开 `<!-- CHECKSUMS -->`
  标记填入实际校验和，说明的修改从此走仓库评审。
- 新增 4 张 v0.1.1 界面截图（`04`–`07`：中/英仪表盘、中/英 CPU 支持表，2× 离屏渲染）。
  README 首屏与「界面预览」改用新图，0.1.0 的三张旧图移到「历史截图」留档，旧图 URL 不变，
  已发布页面的图片不会失效。
- 二进制包内 `INSTALL.txt` 同步 0.1.1 语义：白名单 MSR 只读**不需要 sudo**，写入 PL1 / PL2 /
  HWP EPP 仍需 root，App 会自己申请管理员权限，且不再用模拟值顶替缺失读数。

## 0.1.1 续 3 — 仪表盘按参考图重排 + 文案纠错（2026-12-08）

把两张参考截图逐条核对后，按截图的**格式与文字**重做主界面，同时修正截图里写错的地方。

- **结构对齐**：4 张指标卡改为「标题 / 大数值 / 实时说明 / 最低·平均·最高」，右上角彩色圆点；
  4 张图表改为「标题 + 副标题 + 右上角数值胶囊 + 多序列曲线 + 左侧刻度 + 参考虚线 + 彩色图例」。
  `Charts.swift` 新增 `MultiLineChart` / `ChartSeries` / `LegendItem` / `ChartRefLine`。
- **文字对齐**：封装功耗 / 核心频率 / 封装温度；功耗变化 / CPU 频率 /
  封装与核心温度 / CPU 利用率与能效；图例统一为「封装总功耗、IA 核心、GT 核显、DRAM 内存」
  与「P 核平均、E 核平均、全核平均、单核峰值」；频率图副标题统一为
  「性能核 (P) 与能效核 (E) 频率 (GHz)」（参考图空态/有数据两版写法不一致）。
- **截图写错、按本项目规范改正**：
  - 温度图图例「封装总功耗」→「封装温度」（温度图里出现功耗是复制粘贴错误）；
  - `TjMax 100°C` /「距离 TjMax (100 °C) 温控余量」→「最高温度 100 °C · 红色虚线为上限」；
  - 「利用率与 IPC / IPC 1.15 · 内存 9.3 GB/s」→「利用率与能效」，值改用真实可算的
    C0 活动率，并明确标注「由 C-state 推算 · 无 IPC 计数器」——不编造后端没有的读数；
  - 底部状态栏「驱动: 未加载」→ 真实数据来源；`C8` → `C7`（本平台真实计数器）；
    删掉「内存读取/写入 6.20 / 3.10 GB/s」（kext 无该计数器）。
- 语言包 183 → **209** 条，中英键集合强制一致；`verify.sh` ALL CHECKS PASSED，
  中英两版离屏渲染确认无截断。

## 0.1.1 续 2 — 界面：温度文案与 CPU 支持表（2026-12-08）

- **温度文案**：`TjMax 100 °C` → `最高温度 100 °C`（英文 `Max 100 °C`），温度曲线脚注
  同步改为「核心 57.0 °C · 最高温度 100 °C」。TjMax 是 CPU 规格上限，直接当中文标签
  读起来像内部术语，和卡片里其他“人话”不一致。
- **CPU 支持表重做**：原来是直接把 JSON 原样贴在滚动区里，13 条记录全是 `{"family": 6,
  "model": "0x97"…}`。现在解析成 `CpuTableEntry` 并用固定列宽渲染：
  - 列：型号 ID／代号／代次／微架构／形态／混合／RAPL 域，表头与数据共用 `CpuCol` 宽度；
  - 斑马行 + 选中高亮 + **本机型号自动高亮并打「本机」标签**（打开就定位到自己的 CPU）；
  - RAPL 域从 `2039` 这种位掩码变成 `PKG CORE GT SYS` 四个芯片，有无一眼可辨；
  - 顶部搜索（型号/代号/代次/微架构/说明都能搜）+ 计数，底部固定「说明 + 数据来源」；
  - 「复制 CSV」「复制 JSON」两个出口，CSV 自动转义逗号与引号。
- 新增 `Sources/CpuTableSheet.swift`（`scripts/build-app.sh` 编译列表同步），语言包 168 → **183** 条。

## 0.1.1 续 — 免密码实时数据（驱动放开只读权限）（2026-12-08）

- **驱动**：`IntelPowerMSRUserClient` 不再拒绝非 root 客户端。白名单内的功耗／温度／
  频率 MSR 允许普通用户读取，`MSR 0x610 / 0x199 / 0x774` 的**写入仍然只允许 root**
  （非管理员调用返回 `kIOReturnNotPrivileged`）。定义 `IPM_KEXT_ROOT_ONLY` 可恢复旧的
  「仅 root 可打开」行为。驱动版本 0.1.0 → **0.1.1**。
- **提权路径**：改用 `launchctl asuser … <App 可执行文件>` 直接执行 Mach-O。此前用
  `open -n -a`，LaunchServices 会按登录用户重新拉起，授权成功也可能仍是普通用户；
  现在拿到的一定是 root。若重启后仍非 root，界面明确提示「提权未生效」。
- **无权限也能看清机器**：新增 `ipm_probe_cpu_info()`（仅 CPUID + sysctl），数据源
  打不开时界面仍显示真实 CPU 型号／代号／家族／核心数，不再卡在「检测中…／Family 0」。
- **控制面提示**：非 root 时在调参卡片里直接说明「读取不需要密码，改 PL1/PL2/HWP 需
  管理员权限」；写入被拒不再显示空错误串。
- 语言包 150 → **168** 条，中英键集合强制一致。

## 0.1.1 — 实时数据与中英文语言包（2026-12-08）

- **实时数据**：`auto` 后端不再静默回退到 demo；kext / Intel PCM 不可用时直接报错，
  不再把模拟值当成实时读数。
- **打开即实时**：检测到「驱动已就位、但当前账户不是 root」时，App **自动**弹出系统
  授权框并以管理员身份重启，直接进入实时数据，不需要用户去找按钮。授权框取消后保留
  重试入口（`IPM_NO_AUTO_ELEVATION=1` 可关闭自动弹窗）。
- **模拟数据不再是入口**：数据来源下拉只列「自动（优先实时）／内核驱动（实时）／
  Intel PCM（实时）」；提权横幅里那个把用户带到 demo 的「使用模拟数据」按钮已移除。
  demo 后端仅保留给测试（`IPM_FORCE_BACKEND=demo`），且会明确标注「非真实读数」。
- **错误信息本地化**：新增 `enum ipm_error_code` 与 `ipm_last_error_code()` /
  `ipm_active_backend()`。C 层不再把英文串直接抛到界面上，界面按错误码给出中文
  解释（驱动未加载 / 需要管理员权限 / 探针失败 / ABI 不匹配 / PCM 连不上 …），
  英文原文降为可复制的「技术细节」一行。CPU 头部改为显示本地化的实际后端名。
- **独立语言包**：新增 `Localization.swift`、`LanguagePack+Chinese.swift`、
  `LanguagePack+English.swift`。中文与英文各 **166** 条键，启动时强制校验键集合
  一致；切换语言即时刷新状态、错误提示与全部界面文案，不共享、不回退到另一语言。
- **简中适配**：按简体中文使用习惯重写术语（封装功耗、平台总功耗、有效频率、
  实时曲线、采样间隔、限频原因、粘性日志位等）。
- 版本号更新为 **0.1.1**（`VERSION`、`Info.plist`、CMake、`IPM_VERSION_STRING`）。
- 界面语言选择持久化到 `IPM.AppLanguage`；首次启动跟随系统首选语言；
  提权重启时通过 `--language=` 保持用户当前语言。
- 新增无头验证钩子 `IPM_DEBUG_UI=1`：把窗口即将显示的文案（语言、后端、状态、
  错误、提权提示）打到 stderr，便于在没有图形会话时校验汉化。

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
