#!/bin/sh
# 路由器侧一键部署（在 OpenWrt 路由器上以 root 运行）
#   sh install.sh
# 覆盖安装，不会动已有的 /etc/xiaoai-power.conf
set -u

DIR=$(cd "$(dirname "$0")" && pwd)
MISSING=""

say() { echo "[install] $1"; }

# ---------- 1. 依赖检查 ----------
need() {
  command -v "$1" >/dev/null 2>&1 && return 0
  say "缺少 $1"
  MISSING="$MISSING $2"
}

need mosquitto_sub mosquitto-client-ssl
need etherwake etherwake
need curl curl
need nc busybox

if [ -n "$MISSING" ]; then
  say "请先执行： opkg update && opkg install$MISSING"
  say "（mosquitto 客户端若无法装 ssl 版，可装 mosquitto-client，并把 conf 里 BEMFA_PORT 改为 9501）"
  exit 1
fi

# ---------- 2. 安装脚本 ----------
say "安装 /usr/bin/xiaoai-power.sh"
install -m 0755 "$DIR/xiaoai-power.sh" /usr/bin/xiaoai-power.sh
say "安装 /usr/bin/xiaoai-status.sh"
install -m 0755 "$DIR/xiaoai-status.sh" /usr/bin/xiaoai-status.sh

say "安装 init.d 服务"
install -m 0755 "$DIR/init.d/xiaoai-power" /etc/init.d/xiaoai-power
install -m 0755 "$DIR/init.d/xiaoai-status" /etc/init.d/xiaoai-status

# ---------- 3. 配置文件 ----------
if [ -f /etc/xiaoai-power.conf ]; then
  say "已存在 /etc/xiaoai-power.conf，保留不动"
else
  install -m 0600 "$DIR/xiaoai-power.conf.example" /etc/xiaoai-power.conf
  say "已生成 /etc/xiaoai-power.conf，请先填写 BEMFA_KEY / BEMFA_TOPIC / PC_MAC / PC_IP"
  say "填完后再执行： /etc/init.d/xiaoai-power restart && /etc/init.d/xiaoai-status restart"
  SKIP_START=1
fi

# ---------- 4. 启动 ----------
if [ "${SKIP_START:-0}" = "0" ]; then
  /etc/init.d/xiaoai-power enable
  /etc/init.d/xiaoai-power restart
  /etc/init.d/xiaoai-status enable
  /etc/init.d/xiaoai-status restart
  sleep 3
  say "进程状态："
  ps w | grep -E '[x]iaoai|[m]osquitto_sub' | head -5
  say "查看日志： logread -e xiaoai-power  |  logread -e xiaoai-status"
fi

say "完成"
