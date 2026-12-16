# IntelPowerMonitor 0.2.1

> **项目简介**：实时监控基于 Intel 各平台 CPU 的功耗、负载、频率、温度等情况 ·
> 评估笔记本电脑、台式机上的电源信息。
> 当前版本覆盖 Intel 第 7 代 Core（Kaby Lake）→ 最新一代
> **客户端** CPU（笔记本 / 台式机）；Xeon 等数据中心 CPU 不在支持范围。

## 0.2.1 更新速览

- **修复混合架构 P/E 分组错乱**：12 代机型逐核页曾出现「19 个 P 线程 + 1 个 E 线程」
  （12700H 应为 6P/12 线程 + 8E）。macOS 逐核核心类型读数不可靠时，
  现在强制与已知型号表比对，不符即回退启发式分组。
- 仅用户态修复；kext 驱动未变（ABI 0x00020000），与 0.2.0 驱动直接配套，无需重启。

## 0.2.0 更新速览

- **IPC 进入内核驱动**：kext 0.2.0 通过固定性能计数器在内核里计算逐核 IPC，
  采样时临时启用、停止即恢复，普通用户免密码可用。
- **CPU 支持扩展到第 7 代 → 最新一代**，C-state 驻留率按 CPU 动态增减（移动平台含 C8/C9/C10）。
- **封装功耗计算修复**：纯 64 位整数运算 + sysctl 双调用缓存，
  修复 kext 被内核静默丢弃与 `pkg_mw=0` 两处关键缺陷。
- **瞬时频率钳制**：按 `TURBO_RATIO_LIMIT 0x1AD` 钳制，不再出现 8.7 GHz 幽灵频率。
- **App ↔ kext 版本握手**：版本不匹配明确报错；两者版本锁定同步发布（均为 0.2.0）。
- 逐核页移除 L2 字样；采样间隔 1/2/5 秒（默认 2 秒）；菜单栏常驻；主题跟随系统。

详细说明见 [docs/RELEASE_NOTES.md](docs/RELEASE_NOTES.md)。

| 真机总览（i7-12700H） | 真机逐核 IPC |
|:---:|:---:|
| [![总览 · 真机读数](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/08-overview-zh.png)](https://github.com/ARMINCHEN789/IntelPowerMonitor/blob/main/screenshots/08-overview-zh.png) | [![核心页 · 真机 IPC](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/09-percore-zh.png)](https://github.com/ARMINCHEN789/IntelPowerMonitor/blob/main/screenshots/09-percore-zh.png) |

| 中文仪表盘 | English UI |
|:---:|:---:|
| [![中文仪表盘](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/04-dashboard-zh.png)](https://github.com/ARMINCHEN789/IntelPowerMonitor/blob/main/screenshots/04-dashboard-zh.png) | [![English dashboard](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/05-dashboard-en.png)](https://github.com/ARMINCHEN789/IntelPowerMonitor/blob/main/screenshots/05-dashboard-en.png) |

*界面速览（点击看原图）· 08 / 09 为 **i7-12700H 真机实时读数**（kext 0.2.0 已加载）；
04–07 为离屏渲染的排版示例（`demo` 后端示例数据，不代表真机 MSR 读数）。*

## 界面预览

> v0.1.1 的界面在离线渲染环境下生成，数值来自 `demo` 后端，仅用于展示排版与解码链路；
> 真机读数需要 kext 加载，且现在**不需要密码**即可读取（写入 PL1 / PL2 仍需管理员）。

![中文仪表盘](screenshots/04-dashboard-zh.png)

*图 1 · 四张指标卡（封装功耗 / 核心频率 / 封装温度 / 利用率与能效，均带最低·平均·最高）
与四张曲线（功耗变化、CPU 频率、封装与核心温度、CPU 利用率与能效），
下图带参考虚线与彩色圆点图例。*

![中文 CPU 支持表](screenshots/06-cpu-table-zh.png)

*图 2 · CPU 支持表：13 条 CPUID 解析成固定列宽的表格，本机型号自动高亮并打「本机」标签，
RAPL 位掩码显示为 PKG / CORE / GT / SYS 芯片，支持搜索与复制 CSV / JSON。*

![English UI](screenshots/05-dashboard-en.png)

*图 3 · 独立的英文语言包（209 条键，与中文键集合强制一致），切换即时生效、互不干扰。*

### 0.1.0 时期的历史截图

以下三张来自 0.1.0，界面后来重做过，仅作留档：

![能耗域、功率限制、C-state 与混合架构拓扑](screenshots/01-energy-domains.png)

*RAPL 能耗域（PKG / PP0 / PP1 / SYS）、PL1 / PL2、C-state 驻留率、P/E 核拓扑、限频原因，
以及默认关闭的电源控制。*

![实时曲线与指标卡（0.1.0）](screenshots/02-live-charts.png)

![关于页（0.1.0）](screenshots/03-about.png)

---

面向 **Intel 第 12 代 Core（Alder Lake）→ 最新一代（Panther Lake / Wildcat Lake）** 客户端 CPU 的
**精细电源 / 能耗实时监控工具**：一个 IOKit 内核驱动、一个 C++ 核心库、一个命令行工具和一个 macOS
SwiftUI 实时 App。

监控内容全部来自 CPU 内部寄存器（MSR）与 CPUID，不是操作系统估算值：

| 类别 | 指标 | 主要寄存器 |
|---|---|---|
| 能耗 / 功率 | PKG 封装、PP0 核心、PP1 核显、SYS 平台域的瞬时瓦特与累计焦耳 | `0x606/0x610/0x611/0x614/0x639/0x641/0x64D` |
| 功率限制 | PL1 / PL2 / TDP / 最小最大功率、使能位 | `0x610`, `0x614` |
| 温度 | 封装温度、核心温度、TjMax、PROCHOT#/过热状态 | `0x19C`, `0x1A2`, `0x1B1` |
| 频率 / 电压 | 瞬时倍频、APERF/MPERF 有效频率、VID 电压、P/E 核分组均频 | `0x198`, `0x0E7`, `0x0E8` |
| C-state | PKG/Core C2/C3/C6/C7 驻留率 | `0x60D/0x3F8/0x3F9/0x3FA/0x3FC/0x3FD/0x3FE/0x630/0x631/0x632` |
| 限频原因 | 实时状态位 + 粘性日志位（PL1/PL2/热/VR/电流…） | `0x64F` |
| 拓扑 | P 核 / E 核 / LP-E 核线程分组 | `CPUID.1AH`, `CPUID.07H`, `CPUID.1FH` |

---

## 快速开始（不需要 root，先看效果）

```bash
cd IntelPowerMonitor
make                       # 构建核心库 + CLI + App + kext
make test                  # 36+ 项自检
./build/bin/ipm-cli -b demo -i 200 --json     # 模拟 MSR 数据（完整解码链路）
open build/IntelPowerMonitor.app              # 实时曲线 / 域卡片 / 拓扑 / 限频
bash scripts/verify.sh                        # 全量离线验证
```

> `demo` 后端**不读任何真实寄存器**，它模拟 MSR 值但复用与真机完全相同的解码/换算代码，
> 用来验证算法和界面。界面会明确标出「模拟数据」。

## App 图标

图标是**矢量代码生成**的，不是贴图：`scripts/make-icon.swift` 用 Core Graphics 直接绘制
10 种尺寸，再由 `iconutil` 打包成 `.icns`，因此 16px 菜单栏与 1024px Finder 都清晰。

设计：Intel 蓝对角渐变 squircle + 顶部玻璃高光 + 投影；倾斜的椭圆能量环
（既是 Intel 经典 swirl 的意象，也是实时功率环）；白色 CPU 芯片内一条示波器式功率脉冲；
`intel` 字标。≤128px 自动去掉引脚，≤64px 再去掉字标并加粗线条，保证小尺寸不糊。

| 变体 | 文件（`app/IntelPowerMonitor/Resources/`） | 说明 |
|---|---|---|
| brand（默认） | `AppIcon.icns` | 带 `intel` 字标 |
| minimal | `AppIcon-Minimal.icns` | 无字标、纯图形、芯片更大 |

1024 预览：`AppIcon-brand-preview.png` / `AppIcon-minimal-preview.png`。

```bash
make icon                                   # 从矢量源重新生成两套 icns
bash scripts/make-icon.sh brand             # 只生成某一套
IPM_ICON=minimal bash scripts/build-app.sh  # 用无字标变体构建 App
```

`Info.plist` 通过 `CFBundleIconFile = AppIcon` 声明，构建脚本把选中的 `.icns` 复制进
`Contents/Resources/`。字标为致敬式自绘，不是 Intel 官方 logo 资产；商标声明见文末许可。

## 真实硬件监控（三种后端）

| 后端 | 说明 | 前提条件 |
|---|---|---|
| `kext` | 本项目自带的 `IntelPowerMSR.kext`，直接读 MSR | root + 驱动已加载 |
| `pcm` | Intel 官方 PCM 的 `pcm-sensor-server` HTTP 端点 | 运行 `pcm-sensor-server`，默认 `http://127.0.0.1:9738` |
| `demo` | 模拟数据（需显式选择；不参与 auto 回退） | 无 |
| `auto` | 只尝试真实数据：kext → PCM；失败即报错并提示管理员权限 | 无 |

```bash
# 真机采样（kext 已加载时）
sudo ./build/bin/ipm-cli -b kext -i 100 --csv > power.csv
sudo ./build/bin/ipm-cli -b kext --info

# 走 Intel 官方 PCM
sudo ./pcm-sensor-server -d -l 127.0.0.1 -p 9738
./build/bin/ipm-cli -b pcm --pcm-url http://127.0.0.1:9738 -i 500 --json

# 完整 CPU 支持表
./build/bin/ipm-cli --list-cpus | python3 -m json.tool
```

App 顶部「后端」下拉框可实时切换；PCM 后端会额外出现 endpoint 输入框。

界面右上角的语言菜单可在「简体中文 / English」之间切换。两套语言包分别位于
`LanguagePack+Chinese.swift` 与 `LanguagePack+English.swift`，键集合必须一致；
切换会立即刷新界面、状态和错误提示，并持久化到 `IPM.AppLanguage`。
CSV 可在 App 的「导出 CSV」或 CLI `--csv` 得到，**42 列全量字段**（含累计焦耳、所有 C-state、拓扑、valid 位）。

## 可选控制平面（默认关闭）

只有显式开启后才允许写 MSR，且只开放三个寄存器：

```bash
sudo ./build/bin/ipm-cli -b kext --allow-writes --set-pl1 45 --set-pl2 90
sudo ./build/bin/ipm-cli -b kext --allow-writes --set-epp 128   # 0=性能 255=节能
```

App 里对应「电源控制」卡片，开启前弹二次确认。**写 PL1/PL2 可能触发不稳定或过热，
固件锁定 `0x610` bit 63 后写入会被忽略；重启后通常复位。**

---

## 架构

```
┌──────────────────────────────────────────────────────────────┐
│ IntelPowerMonitor.app (SwiftUI)    ipm-cli (C++)              │
│   曲线/域卡片/PL/拓扑/C-state/限频/CSV       JSON·CSV·自检      │
└───────────────────────────┬──────────────────────────────────┘
                            │ include/ipm.h (C ABI)
┌───────────────────────────▼──────────────────────────────────┐
│ libipmcore.a : CPUID 代际表 · MSR 位域 · RAPL 单位换算 ·       │
│ 32 位计数器回绕 · ΔE/Δt 功率 · 温度/频率/电压/C-state 解码     │
└───────┬──────────────────┬───────────────────┬───────────────┘
        │                  │                   │
┌───────▼──────┐  ┌────────▼────────┐  ┌──────▼───────────────┐
│ kext 后端    │  │ PCM 后端        │  │ demo 后端             │
│ IOKit 用户端 │  │ HTTP Prometheus │  │ 模拟 MSR 值           │
└───────┬──────┘  └────────┬────────┘  └───────────────────────┘
        │                  │
┌───────▼──────────────────────────────────────────────────────┐
│ IntelPowerMSR.kext : IOService + IOUserClient                 │
│   root 校验 + MSR 白名单 + 代际门控 + HWP 检测，防 #GP 崩溃      │
└──────────────────────────────────────────────────────────────┘
```

详细设计见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)，寄存器与公式见
[docs/MSR_REFERENCE.md](docs/MSR_REFERENCE.md)，CPU 支持矩阵见 [docs/CPU_SUPPORT.md](docs/CPU_SUPPORT.md)，
构建/安装/排错见 [docs/BUILD_INSTALL.md](docs/BUILD_INSTALL.md)。

---

## 数据来源（不是猜的）

- **Intel 官方 PCM**：`https://github.com/intel/pcm/releases`，release **202604**（tag `202604`），
  本地核对 master commit `8574a1fc1055bc39d3afc2d47ee9b322265df2d7`（2026-11-13）。
  CPU 型号常量取自 `src/cpucounters.h`，RAPL 域可用性取自 `src/cpucounters.h` 的
  `packageEnergyMetricsAvailable()` / `dramEnergyMetricsAvailable()` /
  `systemEnergyMetricAvailable()` / `ppEnergyMetricsAvailable()`，
  C-state MSR 映射取自 `src/cpucounters.cpp`，TPMI 逻辑取自 `initRAPLTPMI()`。
- **Intel® 64 and IA-32 Architectures SDM Vol. 3C / Vol. 4**：MSR 地址与位域。
- **Intel Power Gadget / RAPL 参考资料**：`https://wenku.csdn.net/doc/rqperz6s60`（RAPL 与功率换算背景）。

两个已核实、容易搞错的事实：

1. **客户端平台没有 DRAM RAPL 域**：PCM 的 `dramEnergyMetricsAvailable()` 只列服务器/HEDT 型号，
   ADL→WCL 全部不在列表里。本工具把 DRAM 域明确显示为 `N/A`，不伪造 0 W。
   需要「内存+平台」总能耗请用 **SYS/PLATFORM** 域（`0x64D`）。
2. **TPMI RAPL 只在服务器启用**：PCM `initRAPLTPMI()` 第一行就是
   `if (isServerCPU() == false) return false;`。因此本项目客户端全代一律走 **MSR RAPL**。

---

## 已验证状态（0.1.1）

在本机 ROG Zephyrus M16 GU603ZM / i7-12700H（Alder Lake, family 6 model 0x9A, macOS）上：

- `make all` 全量编译通过（核心库 / CLI / App / kext）。
- `ipm-cli --selftest`：**36 项检查，0 失败**。
- JSON/CSV 输出字段、CPU 表 JSON、kext 二进制符号（`kmod_info`、IOUserClient、KPI 未决符号）、
  App bundle 签名与依赖，全部由 `scripts/verify.sh` 校验通过。
- App 无界面冒烟测试：采样循环连续输出样本，进程稳定。
- 图标：`iconutil` 反解出完整 10 个尺寸；`NSWorkspace.icon(forFile:)` 回读到自绘图标
  （不是系统通用占位图标）；`IPM_ICON=minimal` 切换与还原均比对通过。
- kext 为 `Mach-O 64-bit kext bundle x86_64`，`plutil -lint` 通过，`nm -um` 无本地未决符号。

**未做的验证**：本会话没有加载 kext、没有以 root 读真实 MSR（需要明哥自己安装并重启）。
因此 `-b kext` 的真机读数尚未在实机验证；`demo`/`pcm` 路径与解码逻辑已验证。

---

## 已知限制（如实列出）

- **不支持服务器 CPU**：CPU 表（`src/cpu_db.cpp`）与驱动白名单 `isClientModel()` 只收录 13 个
  客户端 CPUID（`06_97H`～`06_D5H`），全部是 Desktop / Mobile 段；Xeon / 服务器平台的 CPUID
  不在表中，驱动会**直接拒绝任何 MSR 读取**（防止读不存在的寄存器触发 #GP 崩内核）。服务器专用的
  TPMI RAPL 接口与 DRAM RAPL 域同样未实现。因此 0.1.1 的适用范围是**笔记本电脑与台式机**，
  简介中不再包含「服务器」。
- **内核读 MSR 不是容错的**：`rdmsr64` 读不存在的 MSR 会 #GP 崩内核。驱动因此做了
  root 校验 + MSR 白名单 + CPU 代际门控 + HWP 检测；**未收录的 CPUID 一律拒绝读**。
  新 CPU 发布后需同时把型号加进 `src/cpu_db.cpp` 与 `isClientModel()`。
- **per-core MSR 依赖线程亲和性提示**：macOS 的 `thread_policy_set` 只是调度提示，
  不保证 `0x198/0x19C/0xE7/0xE8` 一定落在指定核上；封装级寄存器（RAPL/PL/限频）不受影响。
- **模拟器与真机不同**：`demo` 后端用合成值，仅验证解码链路。
- **macOS 26 起 kext 已被 DriverKit 取代**：本项目保留 kext 是因为 Hackintosh /
  OpenCore 场景仍需要直接 MSR 访问；未来可迁移 DriverKit + `IOUserClient` 的 PCIDriverKit 路径。
- **CPUID 拓扑**：P/E/LP-E 计数是「按逻辑 CPU 逐个读 CPUID.1AH」得到的线程数；
  macOS 在混合架构 Intel 上报告的 `hw.physicalcpu` 可能只覆盖 P 核，界面已分别标注。
- **PCM 后端指标名**依赖 `pcm-sensor-server` 的 Prometheus 输出，PCM 版本差异可能导致部分域为 N/A。

---

## 目录

```
include/          公共 C ABI (ipm.h) · MSR 定义 · CPU 表结构
src/              核心库、采样器、三后端、CLI、自检
driver/           IntelPowerMSR.kext 源码 + Info.plist + kmod 入口
app/              SwiftUI App 源码 + modulemap + Info.plist + AppIcon*.icns / 预览 PNG
scripts/          build-kext.sh / build-app.sh / make-icon.sh + make-icon.swift / install-*.sh / verify.sh
docs/             CPU 支持矩阵、MSR 参考、架构、构建安装
build/            编译产物（make clean 会删除）
Makefile         主构建（无需 cmake / CocoaPods / SPM）
CMakeLists.txt   给有 cmake 的环境备用
```

## 许可

BSD-3-Clause，见 [LICENSE](LICENSE)。Intel、PCM、Intel Power Gadget 为各自权利人的商标/产品；
本项目与 Intel 无隶属关系。
