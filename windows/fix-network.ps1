$ErrorActionPreference = 'Continue'
Start-Transcript -Path (Join-Path $PSScriptRoot 'fix-network.log') -Force | Out-Null

Write-Output "=== 1. Set network category to Private ==="
$prof = Get-NetConnectionProfile | Where-Object { $_.IPv4Connectivity -ne 'Disconnected' }
$prof | Select-Object Name, InterfaceAlias, NetworkCategory | Format-Table -AutoSize
foreach ($p in $prof) {
    if ($p.NetworkCategory -ne 'Private') {
        Set-NetConnectionProfile -InterfaceIndex $p.InterfaceIndex -NetworkCategory Private
        Write-Output "set $($p.InterfaceAlias) -> Private"
    }
}
Get-NetConnectionProfile | Select-Object InterfaceAlias, NetworkCategory | Format-Table -AutoSize

Write-Output "=== 2. Firewall rule allow on all profiles ==="
Set-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -Profile Any -Enabled True
Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' |
    Select-Object DisplayName, Enabled, Profile, Direction, Action | Format-List

Write-Output "=== 3. Wake on Magic Packet registry ==="
$base = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4D36E972-E325-11CE-BFC1-08002BE10318}'
Get-ChildItem $base -ErrorAction SilentlyContinue | ForEach-Object {
    $p = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
    if ($p.DriverDesc -like '*Realtek*2.5GbE*') {
        Set-ItemProperty -Path $_.PSPath -Name '*WakeOnMagicPacket' -Value '1' -Type String -Force
        Write-Output "$($_.PSChildName): *WakeOnMagicPacket = $((Get-ItemProperty $_.PSPath).'*WakeOnMagicPacket')"
    }
}

Write-Output "=== 4. sshd listening ==="
Get-NetTCPConnection -LocalPort 22 -State Listen -ErrorAction SilentlyContinue |
    Select-Object LocalAddress, LocalPort, State | Format-Table -AutoSize
Get-Service sshd | Select-Object Name, Status, StartType | Format-List

Write-Output "=== DONE ==="
Stop-Transcript | Out-Null
