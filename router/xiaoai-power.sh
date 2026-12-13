#!/bin/sh
# 小爱同学语音开关机桥 + 多主题分发（支持 Windows / Ubuntu 双系统）
[ -f /etc/xiaoai-power.conf ] || exit 1
. /etc/xiaoai-power.conf

: "${SSH_TIMEOUT:=12}"
: "${PC_SSH_USER_LINUX:=$PC_SSH_USER}"

log() { logger -t xiaoai-power "$1"; echo "$(date '+%F %T') $1"; }

# 独立微信告警：只推微信，不动主题状态（否则会干扰米家的开关显示）
wechat_alert() {
  [ "$WECHAT_NOTIFY" = "1" ] || return 0
  (
    curl -s -m 10 -X POST https://apis.bemfa.com/vb/wechat/v1/wechatAlertJson \
      -H 'Content-Type: application/json; charset=utf-8' \
      -d "{\"uid\":\"$BEMFA_KEY\",\"device\":\"电脑\",\"message\":\"$1\",\"group\":\"pc\"}" \
      >/dev/null 2>&1
  ) &
}

[ -z "$BEMFA_KEY" ] || [ -z "$BEMFA_TOPIC" ] && { log "未配置 BEMFA_KEY/BEMFA_TOPIC，退出"; exit 1; }

wake() {
  log "收到开机指令 -> 发送 WoL 到 $PC_MAC"
  etherwake -i "$LAN_IF" "$PC_MAC" 2>&1
  sleep 1; etherwake -i "$LAN_IF" "$PC_MAC" 2>&1
  sleep 1; etherwake -i "$LAN_IF" "$PC_MAC" 2>&1
  log "魔术包已连发 3 次"
}

# 带超时执行远程命令，结果放 SSH_OUT / SSH_RC
# Dropbear 不支持 -o ConnectTimeout，只能自己掐表
ssh_run() {
  _u="$1"; _c="$2"
  rm -f /tmp/ssh_out
  ( ssh -q -y -i "$PC_SSH_KEY" -T "$_u@$PC_IP" "$_c" >/tmp/ssh_out 2>&1; echo "RC=$?" >>/tmp/ssh_out ) </dev/null >/dev/null 2>&1 &
  _p=$!
  _n=0
  while [ "$_n" -lt "$SSH_TIMEOUT" ]; do
    kill -0 "$_p" 2>/dev/null || break
    sleep 1
    _n=$((_n+1))
  done
  if kill -0 "$_p" 2>/dev/null; then
    kill -9 "$_p" 2>/dev/null
    SSH_OUT="timeout after ${SSH_TIMEOUT}s"
    SSH_RC=254
  else
    SSH_RC=$(sed -n 's/^RC=//p' /tmp/ssh_out 2>/dev/null)
    SSH_OUT=$(grep -v '^RC=' /tmp/ssh_out 2>/dev/null)
    [ -z "$SSH_RC" ] && SSH_RC=255
  fi
}

poweroff() {
  log "收到关机指令 -> SSH 通知 $PC_IP 关机"

  # 1) 先按 Windows 发
  ssh_run "$PC_SSH_USER" "shutdown /s /t 3"
  rc=$SSH_RC
  out=$SSH_OUT

  # 2) 失败则按 Linux 发（双系统：当前可能正在 Ubuntu 里）
  if [ "$rc" -ne 0 ]; then
    log "Windows 命令未成功(rc=$rc)，改按 Linux 尝试"
    ssh_run "$PC_SSH_USER_LINUX" "sudo -n poweroff"
    rc=$SSH_RC
    out=$SSH_OUT
  fi

  [ -n "$out" ] && log "ssh 输出: $out"
  if [ "$rc" -eq 0 ]; then
    log "关机指令已送达"
  else
    log "关机失败 rc=$rc"
    # 成功时状态探测会推「电脑已关机」，失败时没人知道，所以只在这里告警
    wechat_alert "关机失败 rc=$rc —— 电脑可能不在线，或当前系统没开 SSH · $(date '+%m-%d %H:%M')"
  fi
}

# 同一 MQTT 连接订阅多个主题，各主题在巴法云上才会显示在线
SUBS="-t $BEMFA_TOPIC"
[ -n "$STATUS_TOPIC" ] && SUBS="$SUBS -t $STATUS_TOPIC"

# 启动时清理上次遗留的订阅进程（clientID 相同会互踢，必须保证单实例）
SELF=$$
for p in /proc/[0-9]*; do
  pid=${p#/proc/}
  [ "$pid" = "$SELF" ] && continue
  kill -0 "$pid" 2>/dev/null || continue
  cmd=$(tr '\0' ' ' < /proc/$pid/cmdline 2>/dev/null) 2>/dev/null
  case "$cmd" in
    *mosquitto_sub*bemfa*) kill -9 "$pid" 2>/dev/null; log "清理遗留订阅进程 $pid" ;;
  esac
done

log "启动，订阅 $BEMFA_HOST:$BEMFA_PORT $SUBS"
while true; do
  mosquitto_sub -h "$BEMFA_HOST" -p "$BEMFA_PORT" -i "$BEMFA_KEY" $SUBS -v 2>&1 |
  while read -r topic payload; do
    case "$topic" in
      "$BEMFA_TOPIC")
        case "$payload" in
          on|ON|1)   wake ;;
          off|OFF|0) poweroff ;;
          *) log "收到未识别指令: $payload" ;;
        esac
        ;;
      "$STATUS_TOPIC")
        log "状态主题收到 [$payload]，仅用于上报，已忽略"
        ;;
      *)
        log "其他主题 $topic: $payload"
        ;;
    esac
  done
  log "MQTT 连接断开，5 秒后重连"
  sleep 5
done
