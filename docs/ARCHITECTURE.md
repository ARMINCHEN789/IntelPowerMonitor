# 架构与设计说明

## 1. 为什么是 kext 而不是纯用户态

RAPL、PL1/PL2、DTS 温度、APERF/MPERF 都在 MSR 里，macOS 没有公开的
「读任意 MSR」用户态 API。Intel Power Gadget 时代靠自家 `MSRDriver.kext`；
Intel PCM 在 macOS 上也用 `PcmMsrDriver`。本项目同一思路：一个最小 IOKit
内核扩展只做「受控的寄存器读写」，所有解码逻辑留在用户态，便于调试和验证。

```
用户态进程 (ipm-cli / App)
   │  IOServiceMatching("IntelPowerMSR") → IOServiceOpen(type=0)
   │  IOConnectCallScalarMethod(selector 0/1/2)
   ▼
IntelPowerMSRUserClient : IOUserClient
   ├─ initWithTask: clientHasPrivilege(root) 校验
   ├─ externalMethod: MSR 地址白名单 + CPU 代际门控 + HWP 检测
   └─ rdmsr64 / wrmsr64 (i386/proc_reg.h)
```

`Info.plist` 用 `IOResources` + `IOResourceMatch=IOKit` 触发匹配，
`IOUserClientClass = IntelPowerMSRUserClient`，`OSBundleLibraries` 只依赖
`com.apple.kpi.{bsd,iokit,libkern,mach,unsupported}` 12.0。
`kmod_info.c` 用 `KMOD_EXPLICIT_DECL` 提供 `_kmod_info`，这样不依赖 Xcode 工程、
也能被 OpenCore kernel collection 注入。

### 安全设计（最重要的一条）

内核里 `rdmsr` 读不存在的 MSR → #GP → kernel panic。因此：

1. **root 校验**：`initWithTask()` 拒绝非 root 连接。
2. **地址白名单**：只有 `docs/MSR_REFERENCE.md` 列出的寄存器可读写。
3. **CPU 代际门控**：`isClientModel()` 只放行 12 代～WCL 的 13 个已核对 CPUID；
   未来/未收录型号一律拒绝，避免在新平台上猜寄存器。
4. **HWP 门控**：`0x774` 只在 `CPUID.06H:EAX[7]` 置位时才允许访问。
5. **用户态也不乱探测**：`MsrSampler::probeDomains()` 先查 CPU 支持表的
   `domains` 位图，只有声明支持的域才发起 MSR 读。
6. **写入默认关闭**：`ipm_allow_writes()` 必须显式调用，且只暴露 PL1/PL2/EPP。

## 2. 核心库 `libipmcore.a`

| 文件 | 职责 |
|---|---|
| `src/cpu_db.cpp` | 13 代 CPUID 表、域位图、代号/微架构/来源说明 |
| `src/backend.h/.cpp` | `MsrAccess` 抽象、CPUID 探测、拓扑（`probeHost`） |
| `src/backend_kext.cpp` | IOKit 用户端，`IOConnectCallScalarMethod` |
| `src/backend_pcm.cpp` | 抓取 `pcm-sensor-server` 的 Prometheus 文本并解析指标 |
| `src/backend_demo.cpp` | 模拟 MSR 值 + 核心类型提示，复用同一解码管线 |
| `src/sampler.cpp/.h` | **全部解码逻辑**：单位换算、回绕、功率、温度、频率、电压、C-state、限频、拓扑分组 |
| `src/ipm_api.cpp` | C ABI、AUTO 后端回退链、CPU 表 JSON |
| `src/selftest.cpp` | 36 项单元 + 全链路自检 |
| `src/cli_main.cpp` | CLI：JSON / CSV / 文本 / info / list-cpus / 写入 |

`ipm.h` 是纯 C ABI（`extern "C"`），Swift 通过
`app/IntelPowerMonitor/IPMCore/module.modulemap` 直接 `import IPMCore`，
不需要 ObjC bridging header，也不需要 Xcode 工程。

### 采样管线（每次 tick）

```
probeHost()                      CPUID: brand/family/model/hybrid/TSC/nominal MHz
   ↓
access->open()                   kext / PCM / demo
   ↓
read 0x606                       → RaplUnits (J/unit, W/unit, s/unit)
read 0x1A2                       → TjMax
   ↓
probeDomains()                   按 CPU 支持表门控，逐域读一次确认可读
probeTopology()                  CPUID.1AH 逐逻辑 CPU 分类 P/E/LP-E
   ↓
sample():
  read 5 个 energy MSR          → WrapExtender → 累计焦耳 + ΔE/Δt 瓦特
  read 0x610/0x614              → PL1/PL2/TDP/min/max/使能位
  read 0x19C/0x1B1              → TjMax - DTS = 温度
  read 0x198/0xE7/0xE8          → 瞬时频率 / 有效频率 / VID 电压
  read 10 个 C-state MSR        → Δcounter / ΔMPERF = 驻留率
  read 0x64F                    → 实时 + 粘性限频位
  fill topology / valid         → 各域有效性位图
```

`valid` 位图让 UI 把真正不可用的域显示为 `N/A`（例如客户端 DRAM RAPL），
而不是填 0 冒充数据。

### 后端选择（0.1.1）

```
auto  → kext（真实 MSR）→ PCM（HTTP）
        两者都失败 → 返回错误，不创建任何模拟数据源
demo  → 仅在用户显式选择时创建，或测试脚本设置 IPM_FORCE_BACKEND=demo
```

失败原因都进 `status` / `ipm_last_error`，App 据此提示输入管理员密码重新启动，
不会再静默把模拟数据当成实时读数。

### 语言包（0.1.1）

- `Localization.swift`：语言枚举、`LText`、键集合一致性校验。
- `LanguagePack+Chinese.swift`：简体中文 150 条。
- `LanguagePack+English.swift`：英文 150 条。
- 两包互不合并、互不回退；切换后状态与错误横幅通过 `LText` 重新解析，立即更新。

## 3. App（SwiftUI）

- `AppMain.swift`：`@main` App + `AppDelegate`，窗口最小 1080×760。
- `MonitorEngine.swift`：`ObservableObject`，持有 `ipm_handle`；
  `DispatchSourceTimer` 在专用队列采样，结果回主线程更新 `@Published`。
  提供 CSV 导出（`NSSavePanel`）、后端/间隔切换、写入控制、CPU 表 JSON。
- `Charts.swift`：自己画的 `Path` 折线图 + 渐变填充，不依赖 macOS 13 的 Charts 框架，
  因此部署目标是 **macOS 12.0**。`MultiLineChart` 支持多序列、左侧刻度、虚线参考线
  （PL1 / 最高温度）与彩色圆点图例；`MetricCard` 是「标题 / 大数值 / 实时说明 /
  最低·平均·最高」四行结构，`ChartCard` 带副标题、右上角数值胶囊和底部图例。
- `ContentView.swift`：4 张仪表卡（封装功耗、核心频率、封装温度、利用率与能效）、
  4 张多序列实时曲线（功耗变化 / CPU 频率 / 封装与核心温度 / CPU 利用率与能效）、
  5 个 RAPL 域卡片、PL1/PL2/TDP、混合架构拓扑、C-state 驻留条、限频原因、
  电源控制、底部真实状态栏与关于面板。
  C0 活动率由封装 C2/C3/C6/C7 驻留率推算（`1 − Σ驻留`），界面明确标注「由 C-state 推算」
  与「无 IPC 计数器」——本平台的 kext 后端不提供 IPC / 内存带宽计数器，不编造读数。
- `CpuTableSheet.swift`：CPU 支持表。把 `ipm_cpu_table_json()` 解成 `Decodable` 结构，
  用固定列宽渲染成真表格（斑马行、本机型号高亮、搜索、RAPL 域芯片、底部说明区），
  支持整表复制 CSV/JSON。列宽集中在 `CpuCol`，表头与行共用，避免错位。

无界面冒烟钩子：设置环境变量 `IPM_DEBUG_DUMP=1` 时，每个样本往 stdout 打一行，
`scripts/verify.sh` 用它验证 App 采样循环确实在跑。

## 4. 构建系统

- **Makefile（主）**：只依赖 Xcode Command Line Tools / `clang++` / `swiftc`，
  不需要 cmake、CocoaPods、SwiftPM 或 KDK。
  `make all` = `libipmcore.a` + `ipm-cli` + `IntelPowerMonitor.app` + `IntelPowerMSR.kext`。
  统一 `-mmacosx-version-min=12.0`。
- **CMakeLists.txt（备）**：给装了 cmake 的环境使用，产出同一批目标。
- `scripts/build-kext.sh`：优先 MacKernelSDK（`MACKERNELSDK=` 或 `build/MacKernelSDK`），
  否则回退 Xcode 自带 `Kernel.framework/Headers`；链接 SDK 里的 `libkmodc++/libkmod`，
  不需要 KDK。本机 Xcode 26.6 / macOS 26.5 SDK 实测可编译出 kext bundle。
- `scripts/build-app.sh`：`swiftc -parse-as-library -O` 编译 4 个 Swift 文件，
  链接静态库 + IOKit/CoreFoundation/SwiftUI/AppKit，产物做 ad-hoc 签名。

## 5. 验证策略

`scripts/verify.sh` 是「从零重建 → 自检 → 输出 schema → kext 符号 → app bundle →
App 采样循环」的六段式离线验证，不加载 kext、不写系统目录、不需要 root。

自检覆盖：RAPL 单位换算、32 位回绕、功率差分、PL1/PL2/TDP 位域、DTS 温度、
VID 电压、APERF/MPERF 有效频率、DRAM 域 N/A、throttle 位、C-state 归一化、
完整 demo 解码链路以及 13 代 CPU 表的一致性。

## 6. 已知取舍

- kext 在 macOS 26 起已被 DriverKit 取代；本项目保留 kext 是因为 Hackintosh/OpenCore
  场景需要直接 MSR 访问，DriverKit 没有通用 MSR API。
- `rdmsr64` 在调用线程所在的 CPU 上执行；per-core 寄存器依赖 macOS 线程亲和性提示，
  不保证精确落核，封装级寄存器不受影响。
- kext 只放行已知 CPUID；新平台需按 `docs/CPU_SUPPORT.md` 的步骤扩展。
- PCM 后端的指标名随 `pcm-sensor-server` 版本可能变化，缺失的域按 N/A 处理。
