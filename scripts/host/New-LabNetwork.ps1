#Requires -RunAsAdministrator
#Requires -Modules Hyper-V
<#
.SYNOPSIS
    Creates the lab network: a Hyper-V internal switch, with the host as its router (default) or NAT.

.DESCRIPTION
    1. Internal switch <SwitchName>; the host adapter vEthernet (<SwitchName>) gets the gateway address.
    2. Mode Routed (default, ADR-008): the lab is a normal routed network inside the home LAN.
       - No WinNAT (an existing NAT for the lab prefix is removed).
       - IPv4 forwarding on vEthernet (<SwitchName>) and on the uplink (<UplinkAlias>), so the host
         routes between 10.10.10.0/24 and the home LAN 192.168.178.0/24.
       - The FRITZ!Box needs a static route: 10.10.10.0/24 via the host's Wi-Fi address (reserved
         in the FRITZ!Box). Done in its web UI, not here. The FRITZ!Box also does the internet NAT
         for the lab, like a company's edge router.
    3. Mode Nat (fallback away from home, where that route doesn't exist): forwarding off, WinNAT
       for the lab prefix, as in the first version of ADR-003. The lab can reach out, but nothing
       outside the host can reach in.

    Safe to run twice, and to switch between the modes.

.EXAMPLE
    .\New-LabNetwork.ps1                 # routed, at home
.EXAMPLE
    .\New-LabNetwork.ps1 -Mode Nat       # away from home
#>
[CmdletBinding()]
param(
    [ValidateSet('Routed', 'Nat')]
    [string]$Mode = 'Routed',
    [string]$SwitchName = 'LAB',
    [string]$GatewayAddress = '10.10.10.1',
    [int]$PrefixLength = 24,
    [string]$LabPrefix = '10.10.10.0/24',
    [string]$UplinkAlias = 'Wi-Fi',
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

# Gateway address on the host adapter
$alias = "vEthernet ($SwitchName)"
if (Get-NetIPAddress -InterfaceAlias $alias -IPAddress $GatewayAddress -ErrorAction SilentlyContinue) {
    Write-Output "$alias already has $GatewayAddress."
}
else {
    New-NetIPAddress -InterfaceAlias $alias -IPAddress $GatewayAddress -PrefixLength $PrefixLength | Out-Null
    Write-Output "Set $GatewayAddress/$PrefixLength on $alias."
}

$ours = Get-NetNat -ErrorAction SilentlyContinue | Where-Object InternalIPInterfaceAddressPrefix -eq $LabPrefix

if ($Mode -eq 'Routed') {
    # 2. Routed: no NAT for the lab, the host forwards packets between the two networks
    if ($ours) {
        $ours | Remove-NetNat -Confirm:$false
        Write-Output "Removed NAT '$($ours.Name)' for $LabPrefix."
    }
    foreach ($nic in $alias, $UplinkAlias) {
        $ipif = Get-NetIPInterface -InterfaceAlias $nic -AddressFamily IPv4
        if ($ipif.Forwarding -eq 'Enabled') {
            Write-Output "IPv4 forwarding is already on for $nic."
        }
        else {
            Set-NetIPInterface -InterfaceAlias $nic -AddressFamily IPv4 -Forwarding Enabled
            Write-Output "Turned on IPv4 forwarding for $nic."
        }
    }
    $uplinkIp = (Get-NetIPAddress -InterfaceAlias $UplinkAlias -AddressFamily IPv4).IPAddress
    Write-Output "FRITZ!Box needs: IPv4 route $LabPrefix via $uplinkIp (and $uplinkIp reserved for this laptop)."
}
else {
    # 3. NAT fallback
    foreach ($nic in $alias, $UplinkAlias) {
        Set-NetIPInterface -InterfaceAlias $nic -AddressFamily IPv4 -Forwarding Disabled
    }
    Write-Output "IPv4 forwarding off for $alias and $UplinkAlias."
    $other = Get-NetNat -ErrorAction SilentlyContinue | Where-Object InternalIPInterfaceAddressPrefix -ne $LabPrefix
    if ($ours) {
        Write-Output "NAT for $LabPrefix already exists ('$($ours.Name)')."
    }
    elseif ($other) {
        $list = ($other | ForEach-Object { "$($_.Name) $($_.InternalIPInterfaceAddressPrefix)" }) -join ', '
        Write-Warning "Another NAT already exists: $list. WinNAT allows only one. Nothing was changed."
    }
    else {
        New-NetNat -Name $NatName -InternalIPInterfaceAddressPrefix $LabPrefix | Out-Null
        Write-Output "Created NAT '$NatName' for $LabPrefix."
    }
}
