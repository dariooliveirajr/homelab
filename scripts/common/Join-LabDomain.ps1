<#
.SYNOPSIS
    Joins a lab server to the domain, with its computer account created directly in the right OU.

.DESCRIPTION
    Runs INSIDE the guest, signed in with the guest's LOCAL Administrator. The domain credential is
    passed in as an argument. From the host, over PowerShell Direct:

        $local = Get-Credential Administrator        # the VM's local Administrator
        $cred  = Get-Credential LAB\Administrator    # a domain admin
        Invoke-Command -VMName FS01 -Credential $local -FilePath .\scripts\common\Join-LabDomain.ps1 -ArgumentList $cred, 'FS01'
        Restart-VM FS01 -Force

    Before joining, it checks that the guest can find a DC through DNS (the SRV record), because
    that's the most common reason a join fails.

    Safe to run twice: does nothing if the machine is already in the domain.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [pscredential]$Credential,

    # The name this server must have before it joins; stops a join under a leftover random name
    [Parameter(Position = 1)]
    [string]$ExpectedName,

    [string]$DomainName = 'lab.internal',
    [string]$OUPath = 'OU=Servers,OU=LAB,DC=lab,DC=internal'
)

$ErrorActionPreference = 'Stop'

$computer = Get-CimInstance -ClassName Win32_ComputerSystem
if ($computer.PartOfDomain) {
    Write-Output "$($computer.Name) is already a member of $($computer.Domain)."
    return
}

# A rename only takes effect after a restart. Joining before that registers the OLD name in AD.
$nameKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName'
$active = (Get-ItemProperty "$nameKey\ActiveComputerName").ComputerName
$pending = (Get-ItemProperty "$nameKey\ComputerName").ComputerName
if ($active -ne $pending) {
    throw "A rename from $active to $pending is waiting for a restart. Restart the VM first, then join."
}
if ($ExpectedName -and $active -ne $ExpectedName) {
    throw "This computer is called $active, not $ExpectedName. Run Set-LabServerIdentity.ps1 and restart first."
}

$srv = "_ldap._tcp.dc._msdcs.$DomainName"
try {
    $dc = Resolve-DnsName -Name $srv -Type SRV -DnsOnly | Where-Object Type -eq 'SRV' | Select-Object -First 1
}
catch {
    throw "Can't resolve $srv. Is this machine's DNS server the DC (10.10.10.10)? $($_.Exception.Message)"
}
Write-Output "Found domain controller $($dc.NameTarget) for $DomainName."

Add-Computer -DomainName $DomainName -OUPath $OUPath -Credential $Credential -Force
Write-Output "Joined $($computer.Name) to $DomainName in $OUPath. Restart the VM to finish (on the host: Restart-VM $($computer.Name) -Force)."
