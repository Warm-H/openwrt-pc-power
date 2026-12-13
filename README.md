# 小爱同学远程开关电脑

用语音「打开电脑 / 关闭电脑」控制台式机的开关机，并在米家或微信里看到电脑当前是否开机。

整套方案跑在一台 OpenWrt / ImmortalWrt 路由器上，**不需要云主机、不需要公网 IP、不需要内网穿透**。电脑关机断电到只剩网卡待机电，也能被唤醒。

> 本项目是个人自用方案的开源整理，**与小米公司、巴法云官方无任何关系**。
> 「小爱同学」「米家」「小米」是小米科技有限责任公司的商标，此处仅用于说明兼容性，不代表官方支持或认可。
> 在生产环境使用前请自行评估，风险自负。

## 原理

```mermaid
flowchart LR
    A["小爱同学<br/>语音指令"] --> B["米家 / 巴法云<br/>BEMFA_KEY + TOPIC"]
    B -->|MQTT 9501| C["路由器<br/>mosquitto_sub"]
    C -->|on| D["etherwake<br/>WoL 魔术包"]
    D --> E["电脑<br/>关机状态也能唤醒"]
    C -->|off| F["ssh user@PC<br/>shutdown /s"]
    F --> E
    E -->|sshd 应答| G["路由器<br/>状态探测"]
    G -->|HTTP 上报| B
    B --> H["米家状态 + 微信通知"]
```

三条独立链路：

- **开机**：纯二层广播，不经过电脑系统。只要网卡和主板还带电就能唤醒，是最可靠的一环。
- **关机**：必须电脑在线且 SSH 可达，本质是远程执行 `shutdown`。电脑已关机时这条会失败，属正常。
- **状态**：轮询电脑 22 端口的 SSH banner，只有返回 `SSH-*` 才算在线。不用 ping，是为了避免「网卡亮着但系统没起来」的误判。

设计上刻意分离了两条通道：控制走 MQTT 长连接，状态上报走 HTTP 接口。原因是巴法云同一个私钥只能维持一个 MQTT 连接，两个进程共用会互相踢下线。

## 目录

```
router/                      # 部署到路由器
├── xiaoai-power.sh          # 订阅控制主题 → WoL / SSH 关机
├── xiaoai-status.sh         # 探测在线状态 → 上报 + 推微信
├── xiaoai-power.conf.example
├── install.sh               # 一键部署，含依赖检查
└── init.d/
    ├── xiaoai-power         # procd 托管，START=95
    └── xiaoai-status        # procd 托管，START=96

windows/                     # 在电脑上以管理员运行
├── setup-openssh.bat        # 第一步：装 OpenSSH + 写入公钥 + 放行防火墙
├── setup-openwake.ps1
├── fix-firewall.bat         # 第二步：网络类别改专用 + 防火墙规则放宽
└── fix-network.ps1
```

## 快速开始

### 0. 巴法云准备

1. 注册巴法云（<https://cloud.bemfa.com>），在控制台创建一个 **MQTT 主题**，记下**私钥**和**主题名**。
2. 在巴法云控制台把该主题绑定到小爱同学，使其能被米家/小爱语音控制（具体界面以巴法云官方文档为准，各版本略有差异）。
3. 建议再建一个**状态主题**，用于在米家里显示电脑开/关机。

私钥相当于控制密码，不要提交到公开仓库。

### 1. 路由器侧

```sh
scp -r router root@<路由器IP>:/root/
ssh root@<路由器IP>
cd /root/router && sh install.sh
```

`install.sh` 会检查 `mosquitto_sub` / `etherwake` / `curl` / `nc`，缺什么直接给出 opkg 命令；已存在 `/etc/xiaoai-power.conf` 时不会覆盖。

首次部署会生成配置模板，填好后再启动：

```sh
vi /etc/xiaoai-power.conf
/etc/init.d/xiaoai-power enable && /etc/init.d/xiaoai-power restart
/etc/init.d/xiaoai-status enable && /etc/init.d/xiaoai-status restart
```

### 2. 生成路由器 → 电脑的免密密钥

```sh
# 路由器上
dropbearkey -t ed25519 -f /root/.ssh/id_ed25519    # 已存在则跳过
cat /root/.ssh/id_ed25519.pub
```

把这行公钥填进 `windows/setup-openwake.ps1` 顶部的 `$ROUTER_PUBKEY`。

### 3. Windows 侧

先改 `windows/setup-openwake.ps1` 顶部的两项：`$ROUTER_PUBKEY` 和 `$PC_MAC`（网卡 MAC，用 `-` 分隔）。

然后右键 `windows/setup-openssh.bat` → **以管理员身份运行**。它做四件事：

1. 安装 OpenSSH Server 可选组件（需联网，从 Windows Update 下载，可能要 1–3 分钟）
2. 设为开机自启并立即启动
3. 公钥写入 `C:\ProgramData\ssh\administrators_authorized_keys`
4. 防火墙放行 22 端口

> 第 3 步文件名是重点：管理员组账户只认 `ProgramData` 下这个文件，放进用户目录的 `~\.ssh\authorized_keys` 是**无效**的，很多人卡在这里。

接着右键 `windows/fix-firewall.bat` → **以管理员身份运行**：

1. 网络类别从「公用」改成「专用」
2. SSH 防火墙规则从「仅专用」放宽到「所有配置文件」
3. 确认网卡的 `*WakeOnMagicPacket` 注册表值为 1

> 这两步必须手动触发，因为安装系统组件和修改防火墙都要 UAC 提权。

### 4. 电脑侧必要设置

| 项目 | 位置 | 要求 |
|---|---|---|
| IP 固定 | 网络适配器 → IPv4 属性 | 设静态 IP，或在路由器做静态租约；必须与 conf 里的 `PC_IP` 一致 |
| 网络唤醒 | 设备管理器 → 网卡 → 电源管理 | 勾选「允许此设备唤醒计算机」「只允许幻数据包唤醒」 |
| 快速启动 | 控制面板 → 电源选项 → 选择电源按钮的功能 | **必须关闭**。开着时「关机」实为休眠，WoL 失效 |
| 休眠 | 同上 | 建议关闭；休眠文件存在时部分机型关机行为会变成休眠 |
| BIOS | 主板设置 | 开启 Wake on LAN / PCIe 设备唤醒；**关闭 ErP**（ErP 会在关机后切断网卡供电） |

## 配置项

| 变量 | 说明 |
|---|---|
| `BEMFA_KEY` | 巴法云私钥，**等同于控制密码** |
| `BEMFA_TOPIC` | 控制主题，小爱下发的语音指令走这里 |
| `STATUS_TOPIC` | 状态上报主题，米家据此显示开关状态 |
| `PC_MAC` | 网卡物理地址，WoL 靠它定位设备 |
| `PC_IP` | 电脑固定 IP，关机指令和状态探测都用它 |
| `PC_SSH_USER` | Windows 用户名，**必须在管理员组**，否则 `shutdown` 无权限 |
| `PC_SSH_KEY` | 路由器上的私钥路径 |
| `LAN_IF` | 内网桥接口，一般 `br-lan` |
| `SSH_TIMEOUT` | 关机指令超时秒数，超时判失败并推微信告警 |
| `PC_SSH_USER_LINUX` | 双系统时 Linux 侧用户名，Windows 失败后自动改按 `sudo -n poweroff` 尝试 |

## 验证

```sh
# 1. 订阅是否在线
logread -e xiaoai-power | tail -5

# 2. 模拟下发开机指令（只发 on，安全，不会关机）
curl -s -X POST https://apis.bemfa.com/va/postJsonMsg \
  -H 'Content-Type: application/json' \
  -d '{"uid":"<BEMFA_KEY>","topic":"<BEMFA_TOPIC>","type":1,"msg":"on"}'
# 期望日志：收到开机指令 -> 发送 WoL / 魔术包已连发 3 次

# 3. 状态探测
nc <PC_IP> 22 </dev/null | head -1
# 期望：SSH-2.0-OpenSSH_for_Windows_9.x

# 4. 免密关机通道（只验证登录，不会真的关机）
ssh -i /root/.ssh/id_ed25519 <PC_SSH_USER>@<PC_IP> whoami
```

最后实测一次完整流程：关机 → 等 10 秒 → 语音唤醒。

## 故障排查

### 状态一直显示「关机」，但电脑明明开着

按顺序查，这三处是最常见的：

1. **`PC_IP` 和电脑实际 IP 不一致**。重装系统、换网卡、DHCP 续租都可能让地址漂移。先 `ping` 确认。
2. **Windows 没装 OpenSSH Server**。`Get-Service sshd` 为空就是没装，状态探测和关机通道会同时失效。
3. **网卡被判定为「公用网络」**。Windows 在公用网络下默认拒绝所有入站连接，而 `OpenSSH-Server-In-TCP` 规则默认只对「专用网络」生效，于是 22 端口对外不可见。用 `Get-NetConnectionProfile` 看 `NetworkCategory`。

### 语音关机没反应

- `logread -e xiaoai-power` 有没有「收到关机指令」。没有 → MQTT 订阅断了，查 `mosquitto_sub` 进程是否在跑。
- 有指令但 `关机失败 rc=...` → SSH 不通，手动跑一次上面第 4 条验证。
- `rc=255` 多半是免密没配好或用户名不对；`rc=254` 是超时，电脑不在线。

### 关机后唤不醒

按概率排序：

1. 快速启动没关（`HiberbootEnabled` 应为 0）。
2. BIOS 里 Wake on LAN 没开，或 ErP 处于开启状态（关机后网卡断电）。
3. 网卡「关机连接速度」属性：部分 Realtek 网卡在 1000Mbps 下关机后掉链路，改成 10Mbps 反而更稳。
4. WoL 只在**有线网卡**上可靠，无线唤醒（WoWLAN）支持很差。

### MQTT 互相踢下线

同一个 `BEMFA_KEY` 只能有一个 MQTT 连接。`xiaoai-power.sh` 启动时会清理遗留的 `mosquitto_sub` 进程保证单实例；状态上报特意走 HTTP 接口而不复用 MQTT，就是为了避开这个冲突。

### 上报失败、日志里只有空的「上报失败:」

巴法云 HTTP 接口偶发返回空响应，脚本下一次探测会自动重试，通常不必处理。

## 安全提示

- `BEMFA_KEY` 泄露等于把电脑开关机权限交出去。别提交到公开仓库，别截图发群。
- 本方案默认路由器用密钥登录电脑，建议同时关闭路由器的 SSH 密码登录。
- 只在内网使用。若想外网控制，请走 VPN 或 Tailscale 之类的方案，不要把 22 端口直接暴露到公网。

## License

[MIT](LICENSE)
