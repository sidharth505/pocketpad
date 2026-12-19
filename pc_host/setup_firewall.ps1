<#
.SYNOPSIS
    Configures Windows Defender Firewall inbound rules for PocketPad.
.DESCRIPTION
    Allows inbound UDP 55550 (Discovery), UDP 55551 (Input), and TCP 55552 (HTTP/WebSocket)
    on Domain, Private, and Public network profiles so phones over Wi-Fi or USB tethering can connect.
#>

$ErrorActionPreference = "Stop"

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Error "Please run this script in an elevated PowerShell (Run as Administrator)."
    exit 1
}

$rules = @(
    @{ Name = "PocketPad UDP Discovery (55550)"; Protocol = "UDP"; Port = 55550 },
    @{ Name = "PocketPad UDP Input (55551)";     Protocol = "UDP"; Port = 55551 },
    @{ Name = "PocketPad HTTP/WS (55552)";       Protocol = "TCP"; Port = 55552 }
)

foreach ($rule in $rules) {
    $existing = Get-NetFirewallRule -DisplayName $rule.Name -ErrorAction SilentlyContinue
    if ($existing) {
        Remove-NetFirewallRule -DisplayName $rule.Name
    }
    New-NetFirewallRule `
        -DisplayName $rule.Name `
        -Direction Inbound `
        -Action Allow `
        -Protocol $rule.Protocol `
        -LocalPort $rule.Port `
        -Profile Any `
        -Description "Allow PocketPad phone controller traffic on $($rule.Protocol) port $($rule.Port)." | Out-Null

    Write-Host "[OK] Added rule: $($rule.Name)" -ForegroundColor Green
}

Write-Host "PocketPad firewall rules configured successfully." -ForegroundColor Cyan
