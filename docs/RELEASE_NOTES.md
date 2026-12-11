# IntelPowerMonitor 0.2.0

实时监控 Intel 客户端 CPU 的功耗、负载、频率与温度，评估笔记本 / 台式机的电源表现。
覆盖 **第 7 代 Core（Kaby Lake）→ 最新一代**，运行于 macOS（Hackintosh / OpenCore，x86_64）。
Xeon 等数据中心 CPU 不在支持范围。

> 本页同时提供英文说明，见 [English](#english)。

## 本次更新（0.2.0）

### 1. IPC 进入内核驱动（免密码、按需启用）

- `IntelPowerMSR.kext 0.2.0` 通过两个架构固定计数器
  （`INST_RETIRED.ANY 0x309` / `CPU_CLK_UNHALTED.CORE 0x30A`）在内核里直接计算
  **IPC（每周期指令数）**，App 与 CLI 都能读到逐核 IPC。
- 计数器**只在采样期间临时启用**（PMC arm），停止采样立即恢复系统原状；
  全程只读、不产生 PMI 中断、不写入任何 CPU 行为配置。
- 普通用户即可使用，**不需要 sudo**。

### 2. CPU 支持扩展：第 7 代 → 最新一代

- CPU 数据库覆盖 Kaby Lake / Coffee Lake / Comet Lake / Ice Lake / Tiger Lake /
  Rocket Lake 到 12 代及以后的混合架构，按型号给出正确的拓扑与 MSR 支持集。
- kext 白名单同步扩展；桌面型号按规则禁用 PKG C8/C9/C10（移动平台才启用）。

### 3. C-state 驻留率按 CPU 动态增减

- kext 返回 `cstate_valid` 有效位掩码，界面按本机真实支持的 C-state
  动态生成驻留率行；移动平台自动多出 **PKG C8 / C9 / C10**。
- 不支持的项不再显示误导性的 0%，而是直接不出现。

### 4. 封装功耗计算修复（本版最重要的修复）

- 功耗换算改为**纯 64 位整数运算**。此前一版使用 128 位除法，编译产物引用了内核
  不导出的 `___udivti3`，开机时 kext 链接失败被静默丢弃，导致 App 与依赖 sysctl 的
  第三方工具（如 ROG 控制中心）全部拿不到数据。
- 修复 sysctl 处理器「探大小 + 取数据」双调用导致的 `pkg_mw=0`：
  加入结果缓存与采样限流，两次调用返回一致的真实读数。
- sysctl 文本格式**只增不改**（`tctl=... pkg_mw=...` 永远保留，新增诊断字段），
  老的下游消费者无需改动即可继续解析。

### 5. 瞬时频率钳制（不再出现幽灵频率）

- 唤醒瞬间 `IA32_PERF_STATUS` 会读出垃圾比率（例如 8.7 GHz）。
  现在从 `TURBO_RATIO_LIMIT 0x1AD` 读取本机最大睿频比并钳制瞬时频率 / 有效频率 /
  逐核频率，显示始终落在物理可能的范围内。

### 6. App ↔ kext 版本握手

- kext 内嵌 ABI 版本号（`IPM_KEXT_VERSION`），App 连接时先校验，
  版本不匹配直接报「驱动版本不匹配」，不会崩溃、不会显示假数据。
- **App 与 kext 版本号锁定同步发布（均为 0.2.0）**，升级请两个一起换。

### 7. 界面与使用体验

- 逐核页只显示 **IPC**，移除尚无数据源的 L2 字样，界面更干净。
- 采样间隔 1 / 2 / 5 秒可选，默认 2 秒；菜单栏常驻显示关键读数。
- 界面主题跟随系统深浅色；中英文语言包实时切换。

## 界面截图

截图 08 / 09 取自 **i7-12700H 真机实时读数**（kext 已加载，非模拟数据）；
04–07 为离线渲染的排版示例（demo 后端）。

| 中文界面 |
|:---:|
| ![总览 · 真机读数](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/08-overview-zh.png) |
| ![核心页 · 真机 IPC](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/09-percore-zh.png) |
| ![中文仪表盘](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/04-dashboard-zh.png) |

| English UI |
|:---:|
| ![English dashboard](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/05-dashboard-en.png) |

## 下载

| 文件 | 内容 |
|---|---|
| `IntelPowerMonitor-0.2.0-src.tar.gz` | 完整源码：核心库、CLI、kext 驱动、SwiftUI App、构建与安装脚本、文档 |
| `IntelPowerMonitor-0.2.0-macos-x86_64.zip` | 编译产物：`IntelPowerMonitor.app`、`IntelPowerMSR.kext`、`ipm-cli`、`libipmcore.a` |
| `SHA256SUMS` / `MANIFEST.txt` | 校验和与完整文件清单 |

## 安装（Hackintosh / OpenCore）

1. 把 `IntelPowerMSR.kext`（**必须 0.2.0**，与 App 配套）放进 `EFI/OC/Kexts/`，
   在 `config.plist → Kernel → Add` 里加一条启用项
   （`BundlePath: IntelPowerMSR.kext`、`ExecutablePath: Contents/MacOS/IntelPowerMSR`、
   `PlistPath: Contents/Info.plist`、`Enabled: true`），重启。
2. 把 `IntelPowerMonitor.app` 拖进 `/Applications`。
3. 验证：`kmutil showloaded | grep -i intelpowermsr`，然后 `ipm-cli -b kext --info`。

**不要把 kext 装进 `/Library/Extensions`。** OpenCore 在启动时把它注入内核集合，
这条路径不需要签名；走 L/E 则要求签名、`root:wheel`、重建内核缓存与用户批准，
未签名的 kext 会被拒绝。完整步骤与回滚见 `docs/BUILD_INSTALL.md`。

## 已知限制

- 读取（功耗 / 温度 / 频率 / IPC / C-state）**不需要密码**；
  **写入**（PL1 / PL2 / HWP EPP）仍然要求 root，界面在无管理员权限时明确提示。
- 客户端 CPU 没有 DRAM RAPL 域，界面如实显示 N/A；平台能耗取自 SYS / PLATFORM `0x64D`。
- 逐核 MSR 依赖 macOS 的线程亲和提示，不是硬绑定；封装级寄存器不受影响。
- L2 命中率需要更多计数器，当前版本不提供（界面已移除该字样）。
- 图标里的 `intel` 字样是手绘致敬，不是 Intel 官方素材；本项目与 Intel 无关。

## 验证状态

`make all` + `bash scripts/verify.sh` 全部自检通过（39 项）。
已在 i7-12700H 真机（OpenCore 引导）完成实地验证：kext 0.2.0 开机加载、
逐核 IPC 正常、瞬时频率稳定在 3.7–4.4 GHz、sysctl 封装功耗读数正确、
依赖 sysctl 的第三方控制中心功耗显示正常。

## 校验和

<!-- CHECKSUMS -->

## 数据来源

- Intel PCM（Performance Counter Monitor）202604：CPU 型号表、RAPL MSR 定义与单位换算、
  C-state MSR 映射、域可用性规则。
- Intel 64 and IA-32 Architectures Software Developer's Manual（MSR / CPUID）。
- Intel Power Gadget / RAPL 相关资料。

## 许可证

BSD-3-Clause，见源码包内 `LICENSE`。

---

# English

Real-time monitoring of Intel **client** CPU power, load, frequency and temperature.
Covers **7th Gen Core (Kaby Lake) through the latest generations** on macOS
(Hackintosh / OpenCore, x86_64). Xeon / data-center CPUs are not supported.

## What's new in 0.2.0

### 1. IPC moves into the kernel driver (password-free, on demand)

- `IntelPowerMSR.kext 0.2.0` computes **IPC (instructions per cycle) in the kernel**
  from the two architectural fixed counters (`INST_RETIRED.ANY 0x309` /
  `CPU_CLK_UNHALTED.CORE 0x30A`); the app and CLI both expose per-core IPC.
- Counters are **armed only while sampling** and restored immediately on stop.
  Strictly read-only: no PMIs, no CPU behaviour configuration is touched.
- Works as a normal user, **no sudo required**.

### 2. CPU support extended: 7th gen → latest

- The CPU database now spans Kaby Lake / Coffee Lake / Comet Lake / Ice Lake /
  Tiger Lake / Rocket Lake through 12th-gen-and-later hybrid parts, with correct
  topology and MSR support sets per model.
- The kext whitelist is extended accordingly; desktop models disable PKG C8/C9/C10
  (mobile only).

### 3. C-state residency adapts to the CPU

- The kext reports a `cstate_valid` bitmask; the UI builds the residency rows from
  what this CPU actually supports. Mobile parts automatically gain
  **PKG C8 / C9 / C10**.
- Unsupported states no longer show a misleading 0% — they simply don't appear.

### 4. Package power math fixed (the important one)

- Power conversion is now **pure 64-bit integer arithmetic**. A previous build used
  a 128-bit division, which emitted a call to `___udivti3` — a symbol the kernel
  does not export — so the kext failed to link at boot and was silently dropped,
  leaving both this app and sysctl-based third-party tools (e.g. ROG control
  centers) without data.
- Fixed the `pkg_mw=0` caused by the sysctl handler's "probe size + return data"
  double call: results are now cached and sampling rate-limited, so both calls
  return the same real reading.
- The sysctl text format is **additive only** (`tctl=... pkg_mw=...` stay forever;
  new diagnostic fields may appear), so existing downstream consumers keep working.

### 5. Instantaneous frequency clamping (no more ghost frequencies)

- Right after wake, `IA32_PERF_STATUS` can return garbage ratios (e.g. 8.7 GHz).
  The maximum turbo ratio is now read from `TURBO_RATIO_LIMIT 0x1AD` and applied as
  a clamp to instant / effective / per-core frequency, keeping everything within
  physically possible range.

### 6. App ↔ kext version handshake

- The kext embeds an ABI version (`IPM_KEXT_VERSION`); the app verifies it on
  connect and reports a clean "driver version mismatch" error instead of crashing
  or showing fake data.
- **App and kext versions are locked together (both 0.2.0)** — upgrade them as a pair.

### 7. UI and experience

- The per-core page shows **IPC only**; the L2 label (no data source yet) is removed.
- Sampling interval 1 / 2 / 5 s (default 2 s); menu-bar resident readouts.
- Theme follows the system appearance; Chinese / English packs switch live.

## Screenshots

Screenshots 08 / 09 are **real i7-12700H readings** (kext loaded, not simulated);
04–07 are offscreen-rendered layout samples (demo backend).

| Chinese UI |
|:---:|
| ![Overview · real readings](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/08-overview-zh.png) |
| ![Per-core · real IPC](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/09-percore-zh.png) |
| ![Chinese dashboard](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/04-dashboard-zh.png) |

| English UI |
|:---:|
| ![English dashboard](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/05-dashboard-en.png) |

## Downloads

| File | Contents |
|---|---|
| `IntelPowerMonitor-0.2.0-src.tar.gz` | Full source: core library, CLI, kext driver, SwiftUI app, build/install scripts, docs |
| `IntelPowerMonitor-0.2.0-macos-x86_64.zip` | Compiled app, kext, `ipm-cli`, `libipmcore.a` |
| `SHA256SUMS` / `MANIFEST.txt` | Checksums and full archive listing |

## Install (Hackintosh / OpenCore)

1. Copy `IntelPowerMSR.kext` (**must be 0.2.0**, paired with the app) to
   `EFI/OC/Kexts/` and add an enabled entry under `config.plist → Kernel → Add`
   (`BundlePath: IntelPowerMSR.kext`, `ExecutablePath: Contents/MacOS/IntelPowerMSR`,
   `PlistPath: Contents/Info.plist`, `Enabled: true`). Reboot.
2. Put `IntelPowerMonitor.app` in `/Applications`.
3. Verify with `kmutil showloaded | grep -i intelpowermsr` and `ipm-cli -b kext --info`.

**Do not install the kext into `/Library/Extensions`.** OpenCore injects it into the
kernel collection at boot, which needs no signature; the L/E path would demand a
signature, `root:wheel`, a kernel-cache rebuild and user approval. See
`docs/BUILD_INSTALL.md` for rollback.

## Known limitations

- Reads (power / temperature / frequency / IPC / C-states) need **no password**;
  **writes** (PL1 / PL2 / HWP EPP) still require root, and the UI says so.
- Client CPUs have no DRAM RAPL domain: reported as N/A rather than faked.
- Per-core MSRs rely on macOS thread-affinity hints, not hard binding.
- L2 hit rate needs more counters and is not provided (the label was removed).
- The `intel` wordmark in the icon is a hand-drawn homage, not an Intel asset.

## Verification

`make all` + `bash scripts/verify.sh` — all 39 self-checks pass. Field-verified on an
i7-12700H (OpenCore boot): kext 0.2.0 loads at boot, per-core IPC works, instant
frequency stays within 3.7–4.4 GHz, sysctl package power reads correctly, and a
sysctl-based third-party control center displays power properly.

## Checksums

See `SHA256SUMS` in the assets above.

## Data sources

Intel PCM 202604 for the CPU table, RAPL MSR definitions and unit conversion,
C-state MSR mapping and domain availability; the Intel SDM for MSR/CPUID.

## License

BSD-3-Clause. See `LICENSE` in the source archive.
