# IntelPowerMonitor 0.1.1

实时监控 Intel 客户端 CPU 的功耗、负载、频率与温度，评估笔记本 / 台式机的电源表现。
覆盖 **第 12 代 Core（Alder Lake）→ 最新一代（Panther Lake / Wildcat Lake）**，
运行于 macOS（Hackintosh / OpenCore，x86_64）。Xeon 等数据中心 CPU 不在支持范围。

> 本页同时提供英文说明，见 [English](#english)。

## 本次更新

### 1. 界面：按参考图重排仪表盘

- **4 张指标卡**统一为「标题 → 大数值 + 单位 → 实时说明 → 最低 · 平均 · 最高」，
  右上角带颜色圆点与对应曲线同色：封装功耗（W）、核心频率（GHz）、封装温度（°C）、
  利用率与能效（%）。
- **4 张曲线图**统一为「标题 + 副标题 + 右上角数值胶囊 + 多序列曲线 + 左侧刻度 +
  参考虚线 + 彩色圆点图例」：功耗变化、CPU 频率、封装与核心温度、CPU 利用率与能效。
- 温度图的刻度固定为 0–100 °C，并以红色虚线标出**最高温度**（TjMax）上限；
  频率图固定为 2.0–5.7 GHz 区间，避免曲线被压扁。
- 底部状态栏改为真实读数：数据来源后端、累计能耗、DRAM、封装 C2/C3/C6/C7 驻留、
  CPUID、最高温度。

### 2. 文案纠错（不再照抄界面上写错的地方）

| 原写法 | 现在 | 原因 |
|---|---|---|
| `TjMax 100 °C` /「距离 TjMax 温控余量」 | **最高温度 100 °C** ·「温控余量 52 °C」 | TjMax 是规格术语，不像人话 |
| 温度图图例「封装总功耗」 | **封装温度** | 温度图里出现功耗是复制粘贴错误 |
| 「利用率与 IPC · IPC 1.15 · 内存 9.3 GB/s」 | **利用率与能效** ·「C0 活动率（由 C-state 推算）」 | 后端没有 IPC / 内存带宽计数器，不能编造读数 |
| 状态栏「驱动: 未加载」 | 真实数据来源 + 后端名 | 状态栏不能与顶部自相矛盾 |
| 状态栏 `C8` | `C7` | 本平台真实存在的计数器是 C7 |

### 3. 实时数据：不允许再悄悄回退模拟值

- `auto` 后端不再静默落到 demo：kext 与 Intel PCM 都不可用时直接报错，
  不再把模拟值当成实时读数显示。
- 数据来源下拉只列「自动（优先实时）/ 内核驱动（实时）/ Intel PCM（实时）」；
  demo 仅保留给测试（`IPM_FORCE_BACKEND=demo`），且界面会明确标注为非真实读数。
- 检测到「驱动已就位、但当前账户不是 root」时，App **自动**弹出系统授权框并以管理员
  身份重启，打开即实时；取消后保留重试入口（`IPM_NO_AUTO_ELEVATION=1` 可关闭）。

### 4. 免密码读取（驱动 0.1.1）

`IntelPowerMSRUserClient` 不再拒绝非 root 客户端：白名单内的功耗 / 温度 / 频率 MSR
允许普通用户读取；`MSR 0x610 / 0x199 / 0x774` 的**写入仍然只允许 root**
（非管理员返回 `kIOReturnNotPrivileged`）。定义 `IPM_KEXT_ROOT_ONLY` 可恢复旧的
「仅 root 可打开」行为。

### 5. 独立的中文 / 英文语言包

- 新增 `Localization.swift`、`LanguagePack+Chinese.swift`、`LanguagePack+English.swift`，
  中文与英文各 **209** 条键，启动时强制校验键集合完全一致，切换语言即时刷新全部文案，
  两份字典互不共享、不回退。
- 简体中文按本地使用习惯重写术语：封装功耗、平台总功耗、有效频率、实时曲线、
  采样间隔、限频原因、粘性日志位、温控余量等。
- 语言选择持久化到 `IPM.AppLanguage`，首次启动跟随系统首选语言，提权重启时用
  `--language=` 保持用户当前语言。

### 6. CPU 支持列表重做

原来的列表是把 JSON 原样贴进滚动区（13 条全是 `{"family": 6, "model": "0x97"…}`）。
现在是真正的表格：

- 列：型号 ID / 代号 / 代次 / 微架构 / 形态 / 混合 / RAPL 域，表头与数据共用固定列宽；
- 斑马行 + 选中高亮 + **本机型号自动高亮并打「本机」标签**，打开就定位到自己的 CPU；
- RAPL 域从 `2039` 这样的位掩码变成 `PKG  CORE  GT  SYS` 四个芯片标签，有无一眼可辨；
- 顶部搜索（型号 / 代号 / 代次 / 微架构 / 说明都能搜）+ 计数，底部固定说明与数据来源；
- 「复制 CSV」「复制 JSON」两个出口，CSV 自动转义逗号与引号。

### 7. 其他改进

- **错误信息本地化**：新增 `enum ipm_error_code` 与 `ipm_last_error_code()` /
  `ipm_active_backend()`，C 层不再把英文串直接抛到界面；界面按错误码给出中文解释
  （驱动未加载 / 需要管理员权限 / 探针失败 / ABI 不匹配 / PCM 连不上 …），
  英文原文降为可复制的「技术细节」一行。
- **无权限也能看清机器**：新增 `ipm_probe_cpu_info()`（仅 CPUID + sysctl），数据源
  打不开时仍显示真实 CPU 型号 / 代号 / 家族 / 核心数，不再卡在「检测中… / Family 0」。
- **提权路径修正**：改用 `launchctl asuser … <App 可执行文件>` 直接执行 Mach-O；
  原先 `open -n -a` 会被 LaunchServices 按登录用户重新拉起，授权成功也仍是普通用户。
- **测试钩子**：`IPM_DEBUG_UI=1`（打印窗口即将显示的文案）、`IPM_FORCE_BACKEND`、
  `--language=`，便于无图形会话校验。
- 版本号统一为 **0.1.1**（`VERSION`、两份 `Info.plist`、CMake、`IPM_VERSION_STRING`）。

## 界面截图

截图在离线渲染环境下取自 v0.1.1 界面，数值为 `demo` 后端生成的**示例数据**，
仅用于展示排版与解码链路，不代表真机 MSR 读数。

| 中文界面 |
|:---:|
| ![中文仪表盘](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/04-dashboard-zh.png) |
| ![中文 CPU 支持表](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/06-cpu-table-zh.png) |

| English UI |
|:---:|
| ![English dashboard](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/05-dashboard-en.png) |
| ![English CPU support table](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/07-cpu-table-en.png) |

## 下载

| 文件 | 内容 |
|---|---|
| `IntelPowerMonitor-0.1.1-src.tar.gz` | 完整源码：核心库、CLI、kext 驱动、SwiftUI App、构建与安装脚本、文档 |
| `IntelPowerMonitor-0.1.1-macos-x86_64.zip` | 编译产物：`IntelPowerMonitor.app`、`IntelPowerMSR.kext`、`ipm-cli`、`libipmcore.a` |
| `SHA256SUMS` / `MANIFEST.txt` | 校验和与完整文件清单 |

## 安装（Hackintosh / OpenCore）

1. 把 `IntelPowerMSR.kext` 放进 `EFI/OC/Kexts/`，在 `config.plist → Kernel → Add`
   里加一条启用项（`BundlePath: IntelPowerMSR.kext`、
   `ExecutablePath: Contents/MacOS/IntelPowerMSR`、`PlistPath: Contents/Info.plist`、
   `Enabled: true`），重启。
2. 把 `IntelPowerMonitor.app` 拖进 `/Applications`。
3. 验证：`kmutil showloaded | grep -i intelpowermsr`，然后 `ipm-cli -b kext --info`。

**不要把 kext 装进 `/Library/Extensions`。** OpenCore 在启动时把它注入内核集合，
这条路径不需要签名；走 L/E 则要求签名、`root:wheel`、重建内核缓存与用户批准，
未签名的 kext 会被拒绝。完整步骤与回滚见 `docs/BUILD_INSTALL.md`。

## 已知限制

- kext 的 IOUserClient 已放开只读，但**写入**（PL1 / PL2 / HWP EPP）仍然要求 root；
  界面在没有管理员权限时会明确提示，而不是给一个空错误。
- 客户端 CPU 没有 DRAM RAPL 域，界面如实显示 N/A，不编造数字；平台能耗取自
  SYS / PLATFORM `0x64D`。TPMI RAPL 只有服务器才有，本项目全程使用 MSR RAPL。
- 逐核 MSR 依赖 macOS 的线程亲和提示，不是硬绑定；封装级寄存器不受影响。
- 图标里的 `intel` 字样是手绘致敬，不是 Intel 官方素材；本项目与 Intel 无关。

## 验证状态

`make all` + `bash scripts/verify.sh`：从零重建、36 项自检、JSON / CSV 结构、
13 条 CPU 表、kext 的 Mach-O / `kmod_info` / KPI 符号、App bundle / 签名 / 图标，
以及实时采样循环冒烟测试，全部通过（ALL CHECKS PASSED）。
真机 MSR 读数需要 kext 在重启后加载，属于目标机器上的验证，不在 CI 里跑。

## 校验和

<!-- CHECKSUMS -->

## 数据来源

- Intel PCM（Performance Counter Monitor）202604，commit `8574a1f`：CPU 型号表、
  RAPL MSR 定义与单位换算、C-state MSR 映射、域可用性规则。
- Intel 64 and IA-32 Architectures Software Developer's Manual（MSR / CPUID）。
- Intel Power Gadget / RAPL 相关资料。

## 许可证

BSD-3-Clause，见源码包内 `LICENSE`。

---

# English

Real-time monitoring of Intel **client** CPU power, load, frequency and temperature,
and power information for laptops and desktops. Covers **12th Gen Core (Alder Lake)
through Panther Lake / Wildcat Lake** on macOS (Hackintosh / OpenCore, x86_64).
Xeon / data-center CPUs are not supported.

## What's new in 0.1.1

### UI rebuilt around one consistent card language

- Four metric cards now share one structure — title, large value with unit, live
  detail line, then **min · avg · max** — each with a colored dot matching its curve:
  package power (W), core frequency (GHz), package temperature (°C),
  utilization & efficiency (%).
- Four charts share one structure — title, subtitle, value pill in the header,
  multi-series curve, left-side ticks, dashed reference line, colored dot legend:
  power breakdown, CPU frequency, package & core temperature, CPU utilization.
- The temperature chart is pinned to 0–100 °C with a red dashed **max temperature**
  (TjMax) line; the frequency chart uses a fixed 2.0–5.7 GHz window so the curves
  stay readable.
- The status bar now reports real values: serving backend, accumulated energy, DRAM,
  package C2/C3/C6/C7 residency, CPUID and max temperature.

### Wording corrected

| Was | Now | Why |
|---|---|---|
| `TjMax 100 °C` / "headroom to TjMax" | **Max temperature 100 °C** / "headroom 52 °C" | TjMax is a spec term, not UI copy |
| Temperature-chart legend "Package power" | **Package temp** | Copy-paste error in a temperature chart |
| "Utilization & IPC · IPC 1.15 · RAM 9.3 GB/s" | **Utilization & efficiency** · "C0 activity (derived from C-states)" | The backend has no IPC or memory-bandwidth counter — never invent readings |
| Status bar "Driver: not loaded" | Real data source + backend name | The status bar must not contradict the header |
| Status bar `C8` | `C7` | C7 is the counter that actually exists on this platform |

### Live data only

- The `auto` backend no longer falls back to demo silently: if neither the kext nor
  Intel PCM is reachable the app reports an error instead of showing simulated values.
- The source picker lists only "Auto (live first) / Kernel driver (live) / Intel PCM
  (live)". Demo survives for tests only (`IPM_FORCE_BACKEND=demo`) and is clearly
  labeled as non-real.
- When the driver is loaded but the process is not root, the app **automatically**
  asks for administrator rights and relaunches itself, so it opens straight into live
  data. Cancelling keeps a retry entry point (`IPM_NO_AUTO_ELEVATION=1` disables it).

### Password-free reads (driver 0.1.1)

`IntelPowerMSRUserClient` accepts non-root clients now: whitelisted power,
temperature and frequency MSRs are readable by normal users, while writes to
`0x610 / 0x199 / 0x774` still require root (`kIOReturnNotPrivileged` otherwise).
Define `IPM_KEXT_ROOT_ONLY` to restore the old root-only behaviour.

### Separate Chinese and English language packs

- `Localization.swift` plus one dictionary per language, **209 keys each**, with a
  startup assertion that both key sets are identical. Switching language refreshes
  every string immediately; neither pack falls back to the other.
- Simplified Chinese terminology rewritten for local usage (package power, platform
  power, effective frequency, sampling interval, throttle reasons, sticky log bits,
  thermal headroom …).
- The choice persists in `IPM.AppLanguage`; first launch follows the system language,
  and the elevation relaunch passes `--language=` so the UI keeps the user's choice.

### CPU support list rebuilt

The old list dumped raw JSON into a scroll area. It is now a real table: model ID,
codename, generation, microarchitecture, segment, hybrid, RAPL domains — fixed column
widths shared by header and rows, zebra striping, the **current CPU highlighted and
tagged "this machine"**, RAPL bitmasks decoded into `PKG CORE GT SYS` chips, search
across every field, and CSV / JSON copy buttons.

### Other improvements

- **Localized errors**: new `enum ipm_error_code` with `ipm_last_error_code()` and
  `ipm_active_backend()`; the UI maps codes to explanations and demotes the English
  string to a copyable "technical details" line.
- **Machine identification without permission**: `ipm_probe_cpu_info()` (CPUID +
  sysctl only) means the real CPU model, codename, family and core counts are shown
  even when no data source opens.
- **Elevation fixed**: relaunch now goes through `launchctl asuser … <Mach-O>`;
  `open -n -a` let LaunchServices restart the app as the logged-in user, so the
  privileged instance was not actually root.
- **Test hooks**: `IPM_DEBUG_UI=1`, `IPM_FORCE_BACKEND`, `--language=`.
- Version bumped to **0.1.1** everywhere (`VERSION`, both `Info.plist` files, CMake,
  `IPM_VERSION_STRING`).

## Screenshots

Rendered offscreen from the v0.1.1 UI. The numbers come from the `demo` backend and are
**illustrative only** — they exercise the layout and the decode pipeline, not real
MSR readings.

| Chinese UI | English UI |
|:---:|:---:|
| ![Chinese dashboard](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/04-dashboard-zh.png) | ![English dashboard](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/05-dashboard-en.png) |
| ![CPU support table (zh)](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/06-cpu-table-zh.png) | ![CPU support table (en)](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/07-cpu-table-en.png) |

## Downloads

| File | Contents |
|---|---|
| `IntelPowerMonitor-0.1.1-src.tar.gz` | Full source: core library, CLI, kext driver, SwiftUI app, build/install scripts, docs |
| `IntelPowerMonitor-0.1.1-macos-x86_64.zip` | Compiled app, kext, `ipm-cli`, `libipmcore.a` |
| `SHA256SUMS` / `MANIFEST.txt` | Checksums and full archive listing |

## Install (Hackintosh / OpenCore)

1. Copy `IntelPowerMSR.kext` to `EFI/OC/Kexts/` and add an enabled entry under
   `config.plist → Kernel → Add` (`BundlePath: IntelPowerMSR.kext`,
   `ExecutablePath: Contents/MacOS/IntelPowerMSR`, `PlistPath: Contents/Info.plist`,
   `Enabled: true`). Reboot.
2. Put `IntelPowerMonitor.app` in `/Applications`.
3. Verify with `kmutil showloaded | grep -i intelpowermsr` and `ipm-cli -b kext --info`.

**Do not install the kext into `/Library/Extensions`.** OpenCore injects it into the
kernel collection at boot, which needs no signature; the L/E path would demand a
signature, `root:wheel`, a kernel-cache rebuild and user approval, and an unsigned
kext is rejected there. See `docs/BUILD_INSTALL.md` for rollback.

## Known limitations

- Reads are open to non-root now, but **writes** (PL1 / PL2 / HWP EPP) still require
  root; the UI says so instead of showing an empty error string.
- Client CPUs have no DRAM RAPL domain: it is reported as N/A rather than faked.
  Platform energy comes from SYS / PLATFORM `0x64D`; TPMI RAPL is server-only.
- Per-core MSRs rely on macOS thread-affinity hints, not hard binding; package-level
  registers are unaffected.
- The `intel` wordmark in the icon is a hand-drawn homage, not an Intel asset. This
  project is not affiliated with or endorsed by Intel.

## Verification

`make all` followed by `bash scripts/verify.sh`: clean rebuild, 36 self-tests,
JSON/CSV schemas, the 13-entry CPU table, kext Mach-O / `kmod_info` / KPI symbols,
app bundle / signature / icon, and a live sampling-loop smoke test — ALL CHECKS PASSED.
Real MSR readings need the kext loaded after a reboot and are verified on the target
machine, not in CI.

## Checksums (SHA-256)

See `SHA256SUMS` in the assets above.

## Data sources

Intel PCM 202604 (commit `8574a1f`) for the CPU table, RAPL MSR definitions and unit
conversion, C-state MSR mapping and domain availability; the Intel SDM for MSR/CPUID;
Intel Power Gadget / RAPL references.

## License

BSD-3-Clause. See `LICENSE` in the source archive.
