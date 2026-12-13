# ============================================================
#  Windows 侧配置：按你的环境修改下面两项
# ============================================================

# 路由器的 SSH 公钥（在路由器上执行 cat /root/.ssh/id_ed25519.pub 得到）
$ROUTER_PUBKEY = 'ssh-ed25519 AAAA...把这里换成你的公钥... openwrt-router'

# 电脑网卡 MAC，用 - 分隔（Get-NetAdapter 里看，必须是当前在用的那块网卡）
$PC_MAC = 'AA-BB-CC-DD-EE-FF'

# ============================================================
#  以下不用修改
# ============================================================

$ErrorActionPreference = 'Continue'
Start-Transcript -Path (Join-Path $PSScriptRoot 'setup-openwake.log') -Force | Out-Null

$nic = Get-NetAdapter | Where-Object { $_.MacAddress -eq $PC_MAC } | Select-Object -First 1
if (-not $nic) {
    Write-Output "!! 没找到 MAC 为 $PC_MAC 的网卡，请先修正脚本顶部的 `$PC_MAC"
    Write-Output "!! 当前可用网卡："
    Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } |
        Select-Object Name, MacAddress, InterfaceDescription | Format-Table -AutoSize
    Stop-Transcript | Out-Null
    exit 1
}
Write-Output "=== adapter: $($nic.Name) / $($nic.MacAddress) ==="

Write-Output "=== 1. Install OpenSSH Server ==="
$cap = Get-WindowsCapability -Online -Name 'OpenSSH.Server*'
Write-Output "capability: $($cap.Name) state=$($cap.State)"
if ($cap.State -ne 'Installed') {
    Add-WindowsCapability -Online -Name $cap.Name | Out-Null
    Write-Output "installed."
} else {
    Write-Output "already installed."
}

Write-Output "=== 2. Enable and start sshd ==="
Set-Service -Name sshd -StartupType Automatic
Start-Service sshd
Get-Service sshd | Select-Object Name, Status, StartType | Format-List

Write-Output "=== 3. authorized_keys for administrators ==="
# 注意：管理员组账户走的是 ProgramData 下的这个文件，
# 用户目录 ~\.ssh\authorized_keys 对管理员组无效
$f = 'C:\ProgramData\ssh\administrators_authorized_keys'
if (-not (Test-Path $f)) { New-Item -Path $f -ItemType File -Force | Out-Null }
$cur = @(Get-Content $f -ErrorAction SilentlyContinue)
if ($cur -notcontains $ROUTER_PUBKEY) { Add-Content -Path $f -Value $ROUTER_PUBKEY -Encoding ascii }
icacls $f /inheritance:r | Out-Null
icacls $f /grant "Administrators:F" "SYSTEM:F" | Out-Null
Write-Output "key file content:"
Get-Content $f

Write-Output "=== 4. Firewall rule for 22 ==="
if (-not (Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -DisplayName 'OpenSSH Server (sshd)' -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 | Out-Null
    Write-Output "rule created."
} else {
    Write-Output "rule already exists."
}

Write-Output "=== 5. Wake on LAN settings ==="
try {
    Set-NetAdapterPowerManagement -Name $nic.Name -WakeOnMagicPacket Enabled -ErrorAction Stop
    Write-Output "WakeOnMagicPacket enabled."
} catch {
    Write-Output "Set-NetAdapterPowerManagement: $($_.Exception.Message)"
}

Write-Output "=== 6. Show current IP ==="
Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object { $_.InterfaceIndex -eq $nic.ifIndex } |
    Select-Object InterfaceAlias, IPAddress, PrefixLength | Format-Table -AutoSize

Write-Output "=== 7. sshd listening check ==="
Get-NetTCPConnection -LocalPort 22 -State Listen -ErrorAction SilentlyContinue |
    Select-Object LocalAddress, LocalPort, State | Format-Table -AutoSize

Write-Output "=== DONE ==="
Stop-Transcript | Out-Null
