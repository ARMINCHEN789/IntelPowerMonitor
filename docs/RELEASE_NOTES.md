# IntelPowerMonitor 0.2.1（2026-12-16）

实时监控 Intel 客户端 CPU 的功耗、负载、频率与温度，评估笔记本 / 台式机的电源表现。
覆盖 **第 7 代 Core（Kaby Lake）→ 最新一代**，运行于 macOS（Hackintosh / OpenCore，x86_64）。
Xeon 等数据中心 CPU 不在支持范围。

> 本页同时提供英文说明，见 [English](#english)。

## 本次更新（0.2.1）

### 修复：混合架构 P/E 分组错乱

- 12 代（Alder Lake）及后续混合架构 CPU 的逐核页可能把 P/E 线程分组显示错：
  i7-12700H 真机上出现过「**19 个性能核线程 + 1 个能效核线程**」，
  正确应为 **6 个 P 核（12 线程）+ 8 个 E 核**。
- 原因：macOS 上逐核读取 CPUID.1AH（核心类型）依赖线程亲和，而线程亲和只是
  调度提示，读数可能返回「两种类型都有、数量合计恰好等于总线程数」的垃圾分组
  （如 19P+1E），恰好绕过原有的可信性检查。
- 修复：已知型号的期望 P 线程数表提前比对（12700H=12、13700H=12、13980HX=16 等），
  观察到的分组与表不符即强制回退启发式；未知型号要求 P 线程数为偶数
  （客户端混合架构 P 核均为 SMT 双线程）。`IPM_TOPOLOGY_P` 环境变量手动覆盖保留。

### 升级说明

- 本版本**仅改动用户态采样逻辑（`src/sampler.cpp`）**，
  `IntelPowerMSR.kext` 驱动完全未变（ABI `0x00020000`）。
- 已在用 0.2.0 驱动的用户：**只需替换 App**，无需更换驱动、无需重启。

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
| `IntelPowerMonitor-0.2.1-src.tar.gz` | 完整源码：核心库、CLI、kext 驱动、SwiftUI App、构建与安装脚本、文档 |
| `IntelPowerMonitor-0.2.1-macos-x86_64.zip` | 编译产物：`IntelPowerMonitor.app`、`IntelPowerMSR.kext`、`ipm-cli`、`libipmcore.a` |
| `SHA256SUMS` / `MANIFEST.txt` | 校验和与完整文件清单 |

## 安装（Hackintosh / OpenCore）

1. 把 `IntelPowerMSR.kext`（0.2.0 / 0.2.1 通用，驱动未变）放进 `EFI/OC/Kexts/`，
   在 `config.plist → Kernel → Add` 里加一条启用项
   （`BundlePath: IntelPowerMSR.kext`、`ExecutablePath: Contents/MacOS/IntelPowerMSR`、
   `PlistPath: Contents/Info.plist`、`Enabled: true`），重启。已在用 0.2.0 驱动可跳过。
2. 把 `IntelPowerMonitor.app` 拖进 `/Applications`。
3. 验证：`kmutil showloaded | grep -i intelpowermsr`，然后
   `ipm-cli --json -n 1`（12700H 上应为 `p_cores=6, e_cores=8, threads=20`）。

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
已在 i7-12700H 真机（OpenCore 引导）验证：P/E 分组恢复正确
（`p_cores=6 / e_cores=8 / threads=20`），逐核 IPC、频率、功耗读数正常。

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

## What's new in 0.2.1

### Fixed: hybrid P/E core grouping

- On 12th-gen (Alder Lake) and later hybrid parts, the per-core page could
  mis-group threads: an i7-12700H was observed showing **19 P-core threads +
  1 E-core thread** instead of the correct **6 P-cores (12 threads) + 8 E-cores**.
- Root cause: per-core CPUID.1AH (core type) reads on macOS rely on thread
  affinity, which is only a scheduling hint. Garbage splits where "both types
  are present and the counts sum to the thread total" (e.g. 19P+1E) slipped
  past the old plausibility check.
- Fix: the expected P-thread count for known CPU models is now checked first
  (12700H = 12, 13700H = 12, 13980HX = 16, etc.); a mismatch forces the
  heuristic fallback. Unknown models require an even P-thread count (every
  current hybrid client P core is SMT). The `IPM_TOPOLOGY_P` environment
  override is preserved.

### Upgrade notes

- This release **only changes user-space sampling (`src/sampler.cpp`)**;
  the `IntelPowerMSR.kext` driver is unchanged (ABI `0x00020000`).
- If you already run the 0.2.0 driver: **replace the app only** — no driver
  swap, no reboot needed.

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
| `IntelPowerMonitor-0.2.1-src.tar.gz` | Full source: core library, CLI, kext driver, SwiftUI app, build/install scripts, docs |
| `IntelPowerMonitor-0.2.1-macos-x86_64.zip` | Compiled app, kext, `ipm-cli`, `libipmcore.a` |
| `SHA256SUMS` / `MANIFEST.txt` | Checksums and full archive listing |

## Install (Hackintosh / OpenCore)

1. Copy `IntelPowerMSR.kext` (0.2.0 / 0.2.1 interchangeable — the driver is
   unchanged) to `EFI/OC/Kexts/` and add an enabled entry under
   `config.plist → Kernel → Add` (`BundlePath: IntelPowerMSR.kext`,
   `ExecutablePath: Contents/MacOS/IntelPowerMSR`, `PlistPath: Contents/Info.plist`,
   `Enabled: true`). Reboot. Skip if the 0.2.0 driver is already installed.
2. Put `IntelPowerMonitor.app` in `/Applications`.
3. Verify with `kmutil showloaded | grep -i intelpowermsr`, then
   `ipm-cli --json -n 1` (expect `p_cores=6, e_cores=8, threads=20` on a 12700H).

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
i7-12700H (OpenCore boot): the P/E grouping is correct again
(`p_cores=6 / e_cores=8 / threads=20`); per-core IPC, frequency and power read as before.

## Checksums

See `SHA256SUMS` in the assets above.

## Data sources

Intel PCM 202604 for the CPU table, RAPL MSR definitions and unit conversion,
C-state MSR mapping and domain availability; the Intel SDM for MSR/CPUID.

## License

BSD-3-Clause. See `LICENSE` in the source archive.
