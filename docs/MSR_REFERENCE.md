# MSR 参考表与换算公式

本文件是 `include/msr_defs.h`、`src/sampler.cpp` 与内核白名单的设计说明。
地址与位域依据 Intel® 64 and IA-32 Architectures SDM Vol. 3C / Vol. 4，
并由 Intel PCM 202604（`src/types.h`、`src/cpucounters.cpp`）交叉核对。

> **安全前提**：`rdmsr` 读一个不存在的 MSR 会触发 #GP，在内核里就是 panic。
> `IntelPowerMSR.kext` 只允许下表中的白名单地址，且只允许 12 代～WCL 的已知 CPUID；
> 用户态的域探测也被 CPU 支持表门控，绝不「靠读一下试试」来探测不存在的寄存器。

---

## 1. RAPL 功率 / 能量平面

### `MSR_RAPL_POWER_UNIT` = `0x606`（只读，封装级）

| 位 | 含义 | 换算 |
|---|---|---|
| `3:0` | PWR_UNIT | 功率单位 = `1 / 2^PWR_UNIT` W |
| `12:8` | ENERGY_UNIT | 能量单位 = `1 / 2^ENERGY_UNIT` J |
| `19:16` | TIME_UNIT | 时间单位 = `1 / 2^TIME_UNIT` s |

典型客户端 `0x606 = 0x000A0E03` → 能量单位 `1/2^14 = 61.035 µJ`，功率单位 `1/2^3 = 0.125 W`。
实现：`decodeRaplUnits()` in `src/sampler.cpp`。

### 能量状态寄存器（只读，`31:0` 有效）

| 域 | MSR | 客户端可用 |
|---|---|---|
| PKG 封装 | `0x611` | ✔ |
| PP0 核心 | `0x639` | ✔ |
| PP1 核显 / uncore | `0x641` | ✔ |
| DRAM | `0x619` | ✘ 服务器/HEDT 专用 |
| SYS / PLATFORM | `0x64D` | ✔（含内存、显示、SoC fabric） |

**32 位回绕计数器**：不能直接把一次读数当成总焦耳。本项目为每个域维护 `WrapExtender`：

```
raw = rdmsr(msr) & 0xFFFFFFFF
delta_units = (raw - prev_raw) mod 2^32          // 无符号 32 位回绕
joules     += delta_units * energyUnit           // 累计（wrap-extended）
power_W     = delta_units * energyUnit / Δt     // Δt = 本次与上次采样的墙钟差
```

第一次采样没有前值，功率为 0，从第二次开始有效。实现：`WrapExtender`、`MsrSampler::sample()`。

### `MSR_PKG_POWER_LIMIT` = `0x610`（读写）

| 位 | 含义 |
|---|---|
| `14:0` | PL1 功率限值（单位 = 功率单位） |
| `15` | PL1 使能 |
| `16` | PL1 clamp |
| `23:17` | PL1 时间窗口（编码值，见 SDM） |
| `46:32` | PL2 功率限值 |
| `47` | PL2 使能 |
| `48` | PL2 clamp |
| `55:49` | PL2 时间窗口 |
| `63` | 锁定位；置位后写入被忽略直到复位 |

```
PL1_W = (lim & 0x7FFF) * powerUnit
PL2_W = ((lim >> 32) & 0x7FFF) * powerUnit
pl1_enabled = (lim >> 15) & 1 ; pl2_enabled = (lim >> 47) & 1
```

写入只改 PL1/PL2 数值位，保留其它位（`ipm_api.cpp` → `MsrSampler::writePl1/writePl2`），
并默认禁止写入，需 `--allow-writes` / App 二次确认。

### `MSR_PKG_POWER_INFO` = `0x614`（只读）

| 位 | 含义 |
|---|---|
| `14:0` | Thermal Spec Power（TDP），功率单位 |
| `30:16` | Minimum Power |
| `46:32` | Maximum Power |
| `54:48` | Thermal Spec Time Window |

---

## 2. 限频原因

### `MSR_CORE_PERF_LIMIT_REASONS` = `0x64F`（低 16 位实时状态，高 16 位粘性日志）

Skylake+ 客户端位布局（不同代略有差异，本项目按此解码并同时输出原始值）：

| bit | 含义 | bit | 含义 |
|---|---|---|---|
| 0 | PROCHOT# | 8 | EDP / Other |
| 1 | Thermal | 9 | Core Power Limiting |
| 4 | Residency State Regulation / Graphics Driver | 10 | Package-Level PL1 |
| 5 | Autonomous Utilisation / RATL | 11 | Package-Level PL2 |
| 6 | VR Therm Alert | 12 | Max Turbo Limit |
| 7 | VR Therm Design Current | 13 | Turbo Transition Attenuation |

```
throttle_bits     = value & 0xFFFF
throttle_log_bits = (value >> 16) & 0xFFFF   // sticky，写 0 可清除
```

App 的「限频原因」卡片与 CLI 的 throttle 文本都来自这两组位。

---

## 3. 温度

| 寄存器 | 位 | 含义 |
|---|---|---|
| `IA32_THERM_STATUS` `0x19C` | `31` | 读数有效 |
| | `22:16` | Digital Readout = **低于 TjMax 的度数** |
| | `0/1` | 热状态 / 热状态日志 |
| | `2/3` | PROCHOT# 状态 / 日志 |
| | `4/5` | 临界温度状态 / 日志 |
| `MSR_TEMPERATURE_TARGET` `0x1A2` | `23:16` | TCC Activation Temperature = TjMax (°C) |
| | `27:24` | TCC Activation Offset |
| `MSR_PACKAGE_THERM_STATUS` `0x1B1` | `22:16` | 封装级 DTS 读数 |

```
core_temp_C  = TjMax - (0x19C >> 16 & 0x7F)
pkg_temp_C   = TjMax - (0x1B1 >> 16 & 0x7F)
TjMax        = (0x1A2 >> 16 & 0xFF)，无效时回退 100 °C
```

---

## 4. 频率 / 电压

| 寄存器 | 位 | 含义 |
|---|---|---|
| `IA32_PERF_STATUS` `0x198` | `15:8` | 当前核心倍频 |
| | `47:32` | Core VID |
| `IA32_PERF_CTL` `0x199` | `15:0` | 请求的倍频（可写） |
| `IA32_MPERF` `0x0E7` | `63:0` | 以 TSC 速率计数 |
| `IA32_APERF` `0x0E8` | `63:0` | 以实际核心时钟计数 |
| `MSR_TURBO_RATIO_LIMIT` `0x1AD` | — | 1C/2C/… 最大睿频倍频 |
| `MSR_HWP_REQUEST` `0x774` | `31:24` | Energy Performance Preference（0=性能，255=节能） |

```
freq_GHz        = BCLK(100 MHz) * ratio / 1000
effective_GHz   = TSC_GHz * ΔAPERF / ΔMPERF
voltage_V       = VID / 2^13          // VID 小数位 13
pcore/ecore_GHz = 按 CPUID.1AH 核心类型分组，对各逻辑 CPU 的 0x198 取平均
```

`0x774` 仅在 `CPUID.06H:EAX[7]`（HWP）置位时存在；内核白名单用该位做门控，
用户态 `probeDomains()` 也先查 CPU 支持表，避免在不支持 HWP 的机器上读它。

---

## 5. C-state 驻留

驻留计数寄存器以 TSC 速率累加，除以同一区间的 ΔMPERF 得到 0..1 的驻留率：

```
residency_i = ΔCStateCounter_i / ΔMPERF     (clamp 到 0..1)
```

| 域 | 计数器 |
|---|---|
| PKG C2/C3/C6/C7 | `0x60D` / `0x3F8` / `0x3F9` / `0x3FA` |
| PKG C8/C9/C10 | `0x630` / `0x631` / `0x632`（白名单放行，当前版本不单独出图） |
| Core C3/C6/C7 | `0x3FC` / `0x3FD` / `0x3FE` |

`MSR_PKG_CST_CONFIG_CONTROL` = `0x0E2` 用于判断是否允许深 C-state（仅探测）。

---

## 6. CPUID 叶

| 叶 | 用途 |
|---|---|
| `0x00` | 最大基本叶 + vendor（`GenuineIntel`） |
| `0x01` | family / model / stepping |
| `0x06` | `EAX[7]` HWP 支持、`EAX[0]` 温度传感器 |
| `0x07` | `EDX[15]` Hybrid Part |
| `0x0B` / `0x1F` | 扩展拓扑（v1 / v2） |
| `0x15` | TSC / 核心晶振频率比 |
| `0x16` | 标称 / 最大频率（MHz） |
| `0x1A` | `EAX[31:24]` 核心类型：`0x40`=P、`0x20`=E、`0x10`=LP-E |
| `0x80000002..04` | CPU brand string |

CPUID.1AH 需要在目标逻辑 CPU 上执行；macOS 用 `thread_policy_set` 亲和性提示绑定线程，
**这只是提示、不保证落核**（详见 README「已知限制」）。若结果所有逻辑 CPU 类型相同，
`probeTopology()` 会退回一个明确标注的启发式分组，而不是假装拿到了精确拓扑。

---

## 7. 内核白名单（`IntelPowerMSRUserClient.cpp`）

允许读：`0x010, 0x0E2, 0x0E7, 0x0E8, 0x198, 0x199, 0x19C, 0x1A2, 0x1AD, 0x1B1,
0x3F8/0x3F9/0x3FA/0x3FC/0x3FD/0x3FE, 0x60D/0x630/0x631/0x632,
0x606, 0x610, 0x611, 0x614, 0x639, 0x641, 0x64D, 0x64F`，以及仅在 HWP 存在时的 `0x774`。

允许写：`0x610`（PL1/PL2）、`0x199`（倍频请求）、`0x774`（EPP，需 HWP）。

明确拒绝：`0x618/0x619/0x61B/0x61C`（DRAM RAPL，客户端不存在）、任何其它地址、
任何非 `isClientModel()` 的 CPUID。编译期 `IPM_KEXT_ALLOW_ALL_READS` 仅为调试开关，
**打开后可能因读不存在 MSR 而 panic，不要在日常使用。**

IOUserClient selector（`driver/IntelPowerMSR/ipm_kext_abi.h`）：

| selector | 输入 | 输出 |
|---|---|---|
| `0` ReadMSR | `scalarInput[0]` = MSR 地址 | `scalarOutput[0..1]` = 64 位值低/高 32 位 |
| `1` WriteMSR | `[0]`=地址, `[1]`=低 32 位, `[2]`=高 32 位 | — |
| `2` Probe | — | `[0]` = ABI 版本, `[1]` = 保留 |

用户端在 `initWithTask()` 用 `clientHasPrivilege(..., kIOClientPrivilegeAdministrator)` 做 root 校验
（xnu 中 `is_io_service_open_extended` 传入的 `securityID` 实际是 `(void *)owningTask`）。
