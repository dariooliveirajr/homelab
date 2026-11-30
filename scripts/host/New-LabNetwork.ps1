#Requires -RunAsAdministrator
#Requires -Modules Hyper-V
<#
.SYNOPSIS
    Creates the lab network: a Hyper-V internal switch with NAT on the host.

.DESCRIPTION
    Creates the internal switch, gives the host adapter vEthernet (<SwitchName>) the
    gateway address, and adds a WinNAT network so the VMs reach the internet through
    the host's Wi-Fi. Safe to run twice. See ADR-003.

.EXAMPLE
    .\New-LabNetwork.ps1
#>
[CmdletBinding()]
param(
    [string]$SwitchName = 'LAB',
    [string]$GatewayAddress = '10.10.10.1',
    [int]$PrefixLength = 24,
    [string]$NatPrefix = '10.10.10.0/24',
    [string]$NatName = 'LabNAT'
)

$ErrorActionPreference = 'Stop'

# 1. Internal switch
if (Get-VMSwitch -Name $SwitchName -ErrorAction SilentlyContinue) {
    Write-Output "Switch '$SwitchName' already exists."
}
else {
    New-VMSwitch -Name $SwitchName -SwitchType Internal | Out-Null
    Write-Output "Created internal switch '$SwitchName'."
}

# 2. Gateway address on the host adapter
$alias = "vEthernet ($SwitchName)"
if (Get-NetIPAddress -InterfaceAlias $alias -IPAddress $GatewayAddress -ErrorAction SilentlyContinue) {
    Write-Output "$alias already has $GatewayAddress."
}
else {
    New-NetIPAddress -InterfaceAlias $alias -IPAddress $GatewayAddress -PrefixLength $PrefixLength | Out-Null
    Write-Output "Set $GatewayAddress/$PrefixLength on $alias."
}

# 3. NAT (WinNAT supports one internal prefix per host, see ADR-003)
$existing = @(Get-NetNat -ErrorAction SilentlyContinue)
$ours = $existing | Where-Object InternalIPInterfaceAddressPrefix -eq $NatPrefix

if ($ours) {
    Write-Output "NAT for $NatPrefix already exists ('$($ours.Name)')."
}
elseif ($existing.Count -gt 0) {
    $list = ($existing | ForEach-Object { "$($_.Name) $($_.InternalIPInterfaceAddressPrefix)" }) -join ', '
    Write-Warning "Another NAT already exists: $list. Nothing was changed. Check what created it before removing it."
}
else {
    New-NetNat -Name $NatName -InternalIPInterfaceAddressPrefix $NatPrefix | Out-Null
    Write-Output "Created NAT '$NatName' for $NatPrefix."
}
