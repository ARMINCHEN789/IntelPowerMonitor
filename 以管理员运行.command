#!/bin/bash
# 以 root 在当前桌面会话启动 IntelPowerMonitor，直接进入实时数据。
# 注意：App 现在启动时会自己弹授权框，正常情况下双击 App 即可，不用这个脚本。
# 本脚本适合「已用 IPM_NO_AUTO_ELEVATION=1 关掉自动弹框」或想跳过引导的场景。
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
APP="$DIR/build/IntelPowerMonitor.app"
[ -d "$APP" ] || { echo "找不到 $APP，请先运行 make app"; read -r -p "按回车关闭…" _; exit 1; }

echo "即将以管理员身份启动：$APP"
echo "输入登录密码时不显示字符，属正常现象。"
echo
sudo launchctl asuser "$(stat -f %u /dev/console)" open -n "$APP"
echo "已提交启动请求。窗口里的「数据来源」应显示：内核驱动 IntelPowerMSR.kext · 实时 MSR"
sleep 2
