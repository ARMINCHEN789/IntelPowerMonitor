# 构建、安装与排错

## 环境要求

- macOS 12.0+（App 与 CLI 的部署目标），x86_64 Intel 平台。
- Xcode 或 Command Line Tools：`clang++`、`swiftc`、`xcrun`、`plutil`、`codesign`、`nm`、`otool`。
- **不需要** cmake（Makefile 是主构建）、不需要 KDK、不需要 SwiftPM、不需要 CocoaPods。
- 编译 kext 需要 `Kernel.framework` 头文件（Xcode 自带）；
  可选 `MacKernelSDK`（`MACKERNELSDK=/path/to/MacKernelSDK`），与 RogControl 项目的做法一致。

本机实测环境：Xcode 26.6 / macOS 26.5 SDK / ROG Zephyrus M16 GU603ZM (i7-12700H, 0x9A)。

## 构建

```bash
cd IntelPowerMonitor
make                # 全部：核心库 + CLI + App + kext
make core           # 只构建 build/lib/libipmcore.a
make cli            # 只构建 build/bin/ipm-cli
make app            # 只构建 build/IntelPowerMonitor.app
make kext           # 只构建 build/IntelPowerMSR.kext
make icon           # 从矢量源重新生成 AppIcon.icns（brand + minimal 两套）
make test           # 36+ 项自检
make clean          # 删除 build/（不影响源码）

# 有 cmake 的环境也可以：
cmake -S . -B build-cmake -DCMAKE_BUILD_TYPE=Release && cmake --build build-cmake
```

产物：

```
build/lib/libipmcore.a
build/bin/ipm-cli
build/IntelPowerMonitor.app
build/IntelPowerMSR.kext
```

**全量离线验证**（推荐，从零重建并逐项检查）：

```bash
bash scripts/verify.sh
```

它检查：编译、自检、JSON 42 字段、CSV 42 列、CPU 表 13 代、kext plist / Mach-O /
`kmod_info` / IOUserClient / KPI 未决符号、App plist / 签名 / IOKit 链接、
App 图标（icns 反解 10 个尺寸 + `CFBundleIconFile` 声明）、
以及 App 采样循环（无界面冒烟测试）。

## 安装 App 与 CLI（可选，dry-run 默认）

```bash
bash scripts/install-app.sh                 # 只打印将做什么
sudo bash scripts/install-app.sh --apply    # 安装到 /Applications 与 /usr/local/bin
```

脚本会把已有的 `/Applications/IntelPowerMonitor.app`、`/usr/local/bin/ipm-cli`
**移动**到 `backup/`（带时间戳），不删除任何东西。

也可以不安装，直接：

```bash
open build/IntelPowerMonitor.app
./build/bin/ipm-cli --version
```

## 安装 kext（真实 MSR 读数，需要 root）

### 先看诊断（不写系统目录）

```bash
bash scripts/install-kext.sh
```

`kmutil print-diagnostics` 对本地构建产物报「ownership (501:20) / Bad code signature」
是**正常的**：build/ 里的 kext 属于当前用户且未签名。`--apply` 会修成 `root:wheel`
并做 ad-hoc 签名。

### 路线 A：OpenCore / Hackintosh（推荐，明哥的 GU603ZM 场景）

```bash
# 1. 把 kext 拷进 EFI 分区（路径按你自己的 EFI 挂载点调整）
cp -R build/IntelPowerMSR.kext /Volumes/EFI/EFI/OC/Kexts/

# 2. 用 OpenCore Configurator / ProperTree 在 config.plist -> Kernel -> Add 增加一项：
#    BundlePath        = IntelPowerMSR.kext
#    Enabled           = true
#    ExecutablePath    = Contents/MacOS/IntelPowerMSR
#    PlistPath         = Contents/Info.plist
#    MinKernel / MaxKernel 按需
# 3. 重启，验证
kmutil showloaded | grep -i IntelPowerMSR
sudo ./build/bin/ipm-cli -b kext --info
```

> 安装脚本**故意不改 EFI、不改 config.plist**。OpenCore 注入的 kext 由 bootloader 加载，
> 不需要 `/Library/Extensions` 的缓存重建，也不吃 SIP 的第三方 kext 审批。

### 路线 B：`/Library/Extensions` + `kmutil`

```bash
sudo bash scripts/install-kext.sh --apply
sudo kmutil load -p /Library/Extensions/IntelPowerMSR.kext   # 立即加载（可能仍需审批）
sudo kmutil rebuild
# 重启后验证
kmutil showloaded | grep -i IntelPowerMSR
```

在 SIP 开启 / 「安全性与隐私 → 允许」未批准 / 没有 Developer ID 内核驱动签名的系统上，
`kmutil load` 可能被拒绝。可选做法：Recovery 里把安全策略降为 *Reduced Security* 并勾选
「允许第三方内核扩展」，或直接使用路线 A。

### 卸载 / 回滚

```bash
sudo bash scripts/install-kext.sh --remove      # 移回 backup/，不删除
ls backup/                                      # 历史版本都在这里
```

## root 与权限

`IntelPowerMSRUserClient` 在 `initWithTask()` 里检查
`kIOClientPrivilegeAdministrator`。因此：

```bash
sudo ./build/bin/ipm-cli -b kext -i 100 --csv > power.csv   # 需要 sudo
sudo ./build/bin/ipm-cli -b kext --allow-writes --set-pl1 45
```

App 若要以 kext 后端读真实数据，需要 root。0.1.1 起 `auto` 不再静默回退模拟数据；
权限不足时界面会给出「以管理员权限重新启动」按钮，等效于：

```bash
sudo open build/IntelPowerMonitor.app   # 或 sudo 直接运行 .app/Contents/MacOS/IntelPowerMonitor
```

不想给 App root 就用 **PCM 后端**（`pcm-sensor-server` 以 root 运行，App 走 HTTP），
或显式选择「模拟数据」只看界面。

## CLI 速查

```bash
./build/bin/ipm-cli --help
./build/bin/ipm-cli -b demo -i 200 --json
./build/bin/ipm-cli -b demo -i 100 -n 10 --csv
./build/bin/ipm-cli -b demo --info
./build/bin/ipm-cli --list-cpus | python3 -m json.tool
./build/bin/ipm-cli --selftest

# Intel PCM 官方后端
sudo ./pcm-sensor-server -d -l 127.0.0.1 -p 9738
./build/bin/ipm-cli -b pcm --pcm-url http://127.0.0.1:9738 -i 500 --json

# 真机
sudo ./build/bin/ipm-cli -b kext -t 60 -i 100 --csv > power.csv
```

JSON 为 newline-delimited（每行一个完整样本），CSV 42 列，两者都含
`valid` 位图 —— 用它可以判断某个域是真 0 W 还是不可用。

## App 使用

- 顶部「后端」下拉：自动 / 内核驱动 / Intel PCM / 模拟数据；PCM 后端会出现 endpoint 输入框。
- 「间隔」：100 / 250 / 500 / 1000 ms。
- 「导出 CSV」：保存最近 360 个采样点，字段与 CLI CSV 对齐。
- 「CPU 支持表」：内置 13 代矩阵 JSON，可复制。
- 仪表卡 / 曲线 / 域卡片 / PL1·PL2 / 混合拓扑 / C-state / 限频原因 / 电源控制。
- 任何域不可用显示为 `N/A` 并灰化；模拟后端会显示红色「模拟数据」标签。

## 排错

| 现象 | 原因 / 处理 |
|---|---|
| `ipm-cli -b kext` 报 "kext is not loaded" | 驱动没加载。检查 `kmutil showloaded \| grep IntelPowerMSR`；用 OpenCore 注入或 `kmutil load`。0.1.1 的 AUTO 不再回退 demo，而是报错 |
| `IOServiceOpen failed: ... not privileged` | 没用 root。加 `sudo`；或改用 PCM 后端 |
| `kext ABI mismatch` | 驱动与库版本不一致，重新 `make kext` 并重装驱动 |
| 所有功率都是 0 / 界面显示模拟数据 | 正在用 demo 后端；AUTO 的回退原因在 `--info` 的 Status 行 |
| `kmutil print-diagnostics` 报 ownership / signature | 本地构建产物属主不对且未签名；`--apply` 会修成 `root:wheel` + ad-hoc 签名；若仍被 SIP 拦，走 OpenCore 路线 |
| DRAM 域显示 N/A | **正常**：客户端 CPU 没有 DRAM RAPL 域，用 SYS (`0x64D`) 看平台总能耗 |
| 温度/频率明显不对 | 检查 `0x1A2` TjMax 是否读到；per-core 寄存器依赖线程亲和性提示，不保证精确落核 |
| PL1/PL2 写入无效 | `0x610` bit 63 可能被固件锁定；或没加 `--allow-writes`；或后端不是 kext |
| 新 CPU 显示全部拒绝 | CPUID 未收录。按 `docs/CPU_SUPPORT.md` 末节把型号加进 `cpu_db.cpp` 与 `isClientModel()` |
| `swiftc` 报 macOS 版本 API 不可用 | App 部署目标是 12.0；若改了代码用了 13+ API，需要相应提高 `MINVER` |
| 编译 kext 找不到内核头文件 | 设置 `MACKERNELSDK=/path/to/MacKernelSDK`，或确认 Xcode 的 `Kernel.framework/Headers` 存在 |

## 文件安全说明

- `make clean` 只删除 `build/`。
- 安装脚本默认 dry-run；`--apply` 前不会写系统目录。
- 已有 kext / App / CLI 一律 `mv` 到 `backup/`（带时间戳），不做 `rm -rf`。
- 脚本从不触碰 EFI 分区、`config.plist`、TCC 数据库、用户目录。
