# CPU 支持矩阵（12 代 → Panther Lake / Wildcat Lake）

型号 = `CPUID.01H:EAX` 的 `extended_model[19:16] << 4 | model[7:4]`，family 均为 6。
数据来源：Intel PCM 202604 `src/cpucounters.h` 的 CPU 常量表、`checkModel()` 折叠规则，
以及 Intel 公开 CPUID / datasheet。`ipm-cli --list-cpus` 输出同一张表的 JSON。

| Family:Model | 代号 | 世代 / 产品 | 微架构 | 形态 | 混合 | 备注 |
|---|---|---|---|---|---|---|
| `06_97H` | Alder Lake | 12th Gen Core | Golden Cove / Gracemont | 桌面 / 移动 | ✔ | ADL-S/H/P，首个 Intel 混合架构客户端 |
| `06_9AH` | Alder Lake | 12th Gen Core | Golden Cove / Gracemont | 桌面 / 移动 | ✔ | PCM `ADL_1`，`checkModel()` 折叠进 ADL |
| `06_B7H` | Raptor Lake | 13th / 14th Gen Core | Raptor Cove / Gracemont | 桌面 / HX | ✔ | RPL-S / HX / 14th Refresh（stepping 区分） |
| `06_BAH` | Raptor Lake | 13th / 14th Gen Core | Raptor Cove / Gracemont | 移动 P/H/U | ✔ | RPL-P/H/U 及 Refresh |
| `06_BFH` | Raptor Lake | 13th / 14th Gen Core | Raptor Cove / Gracemont | 桌面 Refresh | ✔ | PCM `RPL_2`，折叠进 RPL |
| `06_BEH` | Alder Lake-N / Raptor Lake-N | Core i3-N / Atom | Gracemont（纯 E 核） | 低功耗 | ✘ | PCM `RPL_3`，折叠进 RPL，沿用同一 MSR 布局 |
| `06_AAH` | Meteor Lake | Core Ultra Series 1 | Redwood Cove / Crestmont | 移动 U/H | ✔ | 首个 tile 化客户端，含 LP-E tile（CPUID.1AH `0x10`） |
| `06_ACH` | Meteor Lake | Core Ultra Series 1 | Redwood Cove / Crestmont | 移动 U/H | ✔ | Intel Core Ultra U/P/H datasheet 记录的第二个 MTL CPUID；PCM 只显式列 `0xAA`，本表补齐避免误判 |
| `06_BDH` | Lunar Lake | Core Ultra 200V | Lion Cove / Skymont | 移动 | ✔ | 封装内 LPDDR5X，SYS 域含封装内存 |
| `06_C5H` | Arrow Lake | Core Ultra 200H / 200U | Lion Cove / Skymont | 移动 H/U | ✔ | PCM `ARL` (197)。注：200U 实为 Redwood Cove/Crestmont 衍生 |
| `06_C6H` | Arrow Lake | Core Ultra 200S / 200HX | Lion Cove / Skymont | 桌面 / HX | ✔ | PCM `ARL_1` (198)，Linux 也用 0xC6 表示 ARL |
| `06_CCH` | Panther Lake | Core Ultra Series 3 | Cougar Cove / Darkmont | 移动 | ✔ | PCM `PTL` (204)，202604 版新增，含原生 PCIe 指标 |
| `06_D5H` | Wildcat Lake | Core Ultra（入门） | Cougar Cove / Darkmont | 移动入门 | ✔ | PCM `WCL` (213)，与 PTL 同在 202604 代码库 |

合计 **13 个 CPUID**。内核驱动 `isClientModel()` 与用户态 `src/cpu_db.cpp` 保持同一份清单；
未收录的 CPUID 走保守 generic 策略（只探测已知安全的域，kext 侧直接拒绝读 MSR）。

---

## RAPL 能耗域支持（按 Intel PCM 判定）

| 域 | MSR | 客户端 ADL→WCL | 判定依据 |
|---|---|---|---|
| PKG 封装能量 | `0x611` | ✔ | `packageEnergyMetricsAvailable()` 明确列出 ADL/RPL/MTL/LNL/ARL/PTL/WCL |
| PP0 核心能量 | `0x639` | ✔ | `ppEnergyMetricsAvailable()` = `packageEnergyMetricsAvailable() && hasClientMCCounters() && 单路`；`hasClientMCCounters()` 含上述全部客户端型号 |
| PP1 核显/uncore 能量 | `0x641` | ✔ | 同上（客户端 PP1 域） |
| SYS 平台能量 | `0x64D` | ✔ | `systemEnergyMetricAvailable()` 明确列出 ADL/RPL/MTL/LNL/ARL/PTL/WCL |
| DRAM 内存能量 | `0x619` | ✘ **N/A** | `dramEnergyMetricsAvailable()` 只列 JKT/CWF/IVT/HSX/BDX/KNL/SKX/ICX/SPR/EMR/GNR/GNR-D/SRF/GRR —— 全是服务器/HEDT |
| RAPL_POWER_UNIT | `0x606` | ✔ | 所有 RAPL 平台的单位寄存器 |
| PKG_POWER_LIMIT / INFO | `0x610` / `0x614` | ✔ | PL1/PL2/TDP 与功率范围 |

**结论**：客户端平台要监控「整机 / 内存」功耗，用 **SYS (`0x64D`)**，不是 DRAM。
本工具把 DRAM 卡片显示为 `N/A`，而不是给出误导性的 0 W。

## TPMI RAPL 的适用范围

Intel PCM 202604 `src/cpucounters.cpp`：

```cpp
bool PCM::initRAPLTPMI()
{
    if (safe_getenv("PCM_NO_TPMI_RAPL") == "1") return false;
    if (isServerCPU() == false) return false;   // 服务器专用
    ...
}
```

因此 **TPMI RAPL 只在服务器平台启用**，本项目支持的所有客户端 CPU 一律走 MSR RAPL。
CPU 表里的 `msr_rapl = 1` 标记就是这个事实（早期版本曾误标为 `tpmi_rapl`，已更正）。

## C-state 驻留 MSR（PCM 对 ADL→WCL 的统一映射）

`src/cpucounters.cpp` 的 `pkgCStateMsr` / `coreCStateMsr` 对
`ADL/RPL/MTL/LNL/ARL/PTL/WCL` 使用同一组：

- Package：`0x60D`(C2)、`0x3F8`(C3)、`0x3F9`(C6)、`0x3FA`(C7)、`0x630`(C8)、`0x631`(C9)、`0x632`(C10)
- Core：`0x3FC`(C3)、`0x3FD`(C6)、`0x3FE`(C7)

本工具对外暴露 PKG C2/C3/C6/C7 与 Core C3/C6/C7（0..1 驻留率），
C8/C9/C10 计数在内核白名单中放行但当前版本只在 C-state 探测时读取、不单独出图。

## 新增 CPU 的步骤

1. 从 Intel PCM 新版 `src/cpucounters.h` / `cpucounters.cpp` 取到新的 `PCM_*` 常量与域判定。
2. 在 `src/cpu_db.cpp` 增加 `CpuEntry`（型号、代号、域位、来源说明）。
3. 在 `driver/IntelPowerMSR/IntelPowerMSRUserClient.cpp` 的 `isClientModel()` 加入同一 CPUID。
4. 核对 C-state MSR 映射是否变化；若变化，同步 `include/msr_defs.h` 与内核白名单。
5. `make test && bash scripts/verify.sh`，并在真机上用 `-b kext --info` 确认域探测结果。
