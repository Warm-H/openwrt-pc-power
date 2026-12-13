#!/bin/sh
# 电脑在线状态 -> 巴法云 -> 米家 + 微信通知
[ -f /etc/xiaoai-power.conf ] || exit 1
. /etc/xiaoai-power.conf

log() { logger -t xiaoai-status "$1"; }

STATE_FILE="/tmp/xiaoai-status.state"
RESYNC_EVERY=10

# 只有电脑的 sshd 真正应答才算在线：读 SSH banner 做正向识别
probe() {
  banner=$(nc "$PC_IP" "$PC_SSH_PORT" </dev/null 2>/dev/null | head -1)
  case "$banner" in
    SSH-*) return 0 ;;
    *)     return 1 ;;
  esac
}

# 走 HTTP 接口上报，避免与订阅进程争抢同一个 MQTT clientID
# $1=on|off  $2=1 表示这次附带微信推送
publish() {
  st="$1"
  notify="$2"
  wem=""

  if [ "$notify" = "1" ] && [ "$WECHAT_NOTIFY" = "1" ]; then
    if [ "$st" = "on" ]; then
      wem="电脑已开机 · $(date '+%m-%d %H:%M')"
    elif [ "$NOTIFY_OFF_ONLY" != "1" ]; then
      wem="电脑已关机 · $(date '+%m-%d %H:%M')"
    fi
  fi

  if [ -n "$wem" ]; then
    body="{\"uid\":\"$BEMFA_KEY\",\"topic\":\"$STATUS_TOPIC\",\"type\":1,\"msg\":\"$st\",\"wemsg\":\"$wem\"}"
  else
    body="{\"uid\":\"$BEMFA_KEY\",\"topic\":\"$STATUS_TOPIC\",\"type\":1,\"msg\":\"$st\"}"
  fi

  resp=$(curl -s -m 10 -X POST https://apis.bemfa.com/va/postJsonMsg \
    -H 'Content-Type: application/json; charset=utf-8' -d "$body" 2>/dev/null)

  case "$resp" in
    *'"code":0'*) return 0 ;;
    *) log "上报失败: $resp"; return 1 ;;
  esac
}

[ -z "$STATUS_TOPIC" ] && { log "未配置 STATUS_TOPIC，退出"; exit 1; }

log "状态上报启动 topic=$STATUS_TOPIC 间隔=${PROBE_INTERVAL}s 微信=${WECHAT_NOTIFY}"
count=0
while true; do
  if probe; then cur="on"; else cur="off"; fi
  last=$(cat "$STATE_FILE" 2>/dev/null)

  if [ "$cur" != "$last" ]; then
    # 状态变化：上报 + 微信通知
    if publish "$cur" 1; then
      echo "$cur" > "$STATE_FILE"
      if [ "$cur" = "on" ]; then
        log "电脑上线，已推送微信"
      else
        log "电脑离线，已推送微信"
      fi
    fi
  elif [ $((count % RESYNC_EVERY)) -eq 0 ]; then
    # 定期重报兜底，不带微信，避免刷屏
    publish "$cur" 0 && echo "$cur" > "$STATE_FILE"
  fi

  count=$((count + 1))
  sleep "$PROBE_INTERVAL"
done
