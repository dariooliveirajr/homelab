<#
.SYNOPSIS
    Sets a lab server's name, static IPv4 address, DNS servers and time zone.

.DESCRIPTION
    Runs INSIDE the guest. From the host, send it over PowerShell Direct (VMBus,
    so changing the IP does not cut the session):

        $cred = Get-Credential Administrator
        Invoke-Command -VMName DC01 -Credential $cred -FilePath .\scripts\common\Set-LabServerIdentity.ps1 `
            -ArgumentList 'DC01', '10.10.10.10'

    A rename needs a restart afterwards: Restart-VM DC01 (on the host).
    Safe to run twice.

    DNS servers default to public resolvers, which is right only for the first DC before it
    has DNS. Every other machine must use the DC, so pass it as the third argument:

        Invoke-Command -VMName FS01 -Credential $local -FilePath .\scripts\common\Set-LabServerIdentity.ps1 `
            -ArgumentList 'FS01', '10.10.10.11', '10.10.10.10'

.EXAMPLE
    .\Set-LabServerIdentity.ps1 -NewName DC01 -IPAddress 10.10.10.10
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
    [string]$NewName,

    [Parameter(Mandatory, Position = 1)]
    [ipaddress]$IPAddress,

    [Parameter(Position = 2)]
    [string[]]$DnsServers = @('1.1.1.1', '8.8.8.8'),

    [int]$PrefixLength = 24,
    [ipaddress]$Gateway = '10.10.10.1',
    [string]$TimeZone = 'W. Europe Standard Time'
)

$ErrorActionPreference = 'Stop'

$adapter = Get-NetAdapter | Where-Object Status -eq 'Up' | Select-Object -First 1
if (-not $adapter) { throw 'No connected network adapter found.' }
$index = $adapter.ifIndex

# Static IPv4 address and default gateway
$current = Get-NetIPAddress -InterfaceIndex $index -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object PrefixOrigin -eq 'Manual'

if ($current.IPAddress -eq $IPAddress.IPAddressToString) {
    Write-Output "$($adapter.Name) already has $IPAddress."
}
else {
    Set-NetIPInterface -InterfaceIndex $index -Dhcp Disabled
    Get-NetIPAddress -InterfaceIndex $index -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Remove-NetIPAddress -Confirm:$false
    Get-NetRoute -InterfaceIndex $index -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
        Remove-NetRoute -Confirm:$false
    New-NetIPAddress -InterfaceIndex $index -IPAddress $IPAddress.IPAddressToString `
        -PrefixLength $PrefixLength -DefaultGateway $Gateway.IPAddressToString | Out-Null
    Write-Output "Set $IPAddress/$PrefixLength, gateway $Gateway on $($adapter.Name)."
}

Set-DnsClientServerAddress -InterfaceIndex $index -ServerAddresses $DnsServers
Write-Output "DNS servers: $($DnsServers -join ', ')."

Set-TimeZone -Id $TimeZone
Write-Output "Time zone: $TimeZone."

if ($env:COMPUTERNAME -eq $NewName) {
    Write-Output "Computer name is already $NewName."
}
else {
    Rename-Computer -NewName $NewName -Force
    Write-Output "Renamed $env:COMPUTERNAME to $NewName. Restart the VM to finish (on the host: Restart-VM $NewName)."
}
