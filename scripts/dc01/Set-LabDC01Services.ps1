<#
.SYNOPSIS
    Configures DC01's core services: reverse DNS zone, DHCP and the AD Recycle Bin.

.DESCRIPTION
    Runs INSIDE DC01 as a domain admin. From the host, over PowerShell Direct:

        $cred = Get-Credential LAB\Administrator
        Invoke-Command -VMName DC01 -Credential $cred -FilePath .\scripts\dc01\Set-LabDC01Services.ps1

    1. Reverse lookup zone for 10.10.10.0/24 (AD-integrated) and a PTR record for DC01
    2. DHCP role: security groups, authorised in AD, scope 10.10.10.100-199 with
       router, DNS server and DNS domain options
    3. AD Recycle Bin (cannot be turned off again once enabled)

    Safe to run twice: each step checks first.
#>
[CmdletBinding()]
param(
    [string]$DnsDomain = 'lab.internal',
    [string]$NetworkId = '10.10.10.0/24',
    [string]$ScopeId = '10.10.10.0',
    [string]$ScopeName = 'LAB clients',
    [string]$ScopeStart = '10.10.10.100',
    [string]$ScopeEnd = '10.10.10.199',
    [string]$SubnetMask = '255.255.255.0',
    [string]$Router = '10.10.10.1',
    [string]$DnsServer = '10.10.10.10',
    [timespan]$LeaseDuration = '8.00:00:00'
)

$ErrorActionPreference = 'Stop'
$fqdn = "$($env:COMPUTERNAME).$DnsDomain".ToLower()

# 1. Reverse lookup zone + PTR for this DC
$reverseZone = '10.10.10.in-addr.arpa'
if (Get-DnsServerZone -Name $reverseZone -ErrorAction SilentlyContinue) {
    Write-Output "Reverse zone $reverseZone already exists."
}
else {
    Add-DnsServerPrimaryZone -NetworkId $NetworkId -ReplicationScope Forest
    Write-Output "Created AD-integrated reverse zone $reverseZone."
}

$hostOctet = $DnsServer.Split('.')[-1]
if (Get-DnsServerResourceRecord -ZoneName $reverseZone -Name $hostOctet -RRType Ptr -ErrorAction SilentlyContinue) {
    Write-Output "PTR record for $DnsServer already exists."
}
else {
    Add-DnsServerResourceRecordPtr -ZoneName $reverseZone -Name $hostOctet -PtrDomainName "$fqdn."
    Write-Output "Added PTR $DnsServer -> $fqdn."
}

# 2. DHCP
if (-not (Get-WindowsFeature -Name DHCP).Installed) {
    Install-WindowsFeature -Name DHCP -IncludeManagementTools | Out-Null
    Write-Output 'Installed the DHCP Server role.'
}

if (-not (Get-ADGroup -Filter "Name -eq 'DHCP Administrators'" -ErrorAction SilentlyContinue)) {
    Add-DhcpServerSecurityGroup
    Restart-Service -Name DHCPServer
    Write-Output 'Created the DHCP Administrators and DHCP Users groups.'
}

if (Get-DhcpServerInDC | Where-Object DnsName -eq $fqdn) {
    Write-Output "DHCP server $fqdn is already authorised in AD."
}
else {
    Add-DhcpServerInDC -DnsName $fqdn -IPAddress $DnsServer
    Write-Output "Authorised DHCP server $fqdn in AD."
}

# Tell Server Manager that the post-install configuration is done (hides its warning)
$smKey = 'HKLM:\SOFTWARE\Microsoft\ServerManager\Roles\12'
if (Test-Path $smKey) {
    Set-ItemProperty -Path $smKey -Name ConfigurationState -Value 2
}

if (Get-DhcpServerv4Scope -ScopeId $ScopeId -ErrorAction SilentlyContinue) {
    Write-Output "Scope $ScopeId already exists."
}
else {
    Add-DhcpServerv4Scope -Name $ScopeName -StartRange $ScopeStart -EndRange $ScopeEnd `
        -SubnetMask $SubnetMask -LeaseDuration $LeaseDuration -State Active
    Write-Output "Created scope $ScopeId ($ScopeStart-$ScopeEnd)."
}

Set-DhcpServerv4OptionValue -ScopeId $ScopeId -Router $Router -DnsServer $DnsServer -DnsDomain $DnsDomain
Write-Output "Scope options: router $Router, DNS $DnsServer, domain $DnsDomain."

# 3. AD Recycle Bin
$recycleBin = Get-ADOptionalFeature -Filter "Name -eq 'Recycle Bin Feature'"
if ($recycleBin.EnabledScopes.Count -gt 0) {
    Write-Output 'AD Recycle Bin is already enabled.'
}
else {
    Enable-ADOptionalFeature -Identity $recycleBin -Scope ForestOrConfigurationSet -Target $DnsDomain -Confirm:$false
    Write-Output 'Enabled the AD Recycle Bin.'
}
