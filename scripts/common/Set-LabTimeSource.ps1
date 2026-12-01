<#
.SYNOPSIS
    Sets a lab machine's time source the AD way: the PDC Emulator syncs from internet NTP servers,
    every other domain machine syncs from the domain hierarchy, and none uses Hyper-V's time.

.DESCRIPTION
    Runs INSIDE a domain-joined VM as a domain admin. From the host, over PowerShell Direct:

        $cred = Get-Credential LAB\Administrator
        Invoke-Command -VMName DC01 -Credential $cred -FilePath .\scripts\common\Set-LabTimeSource.ps1
        Invoke-Command -VMName FS01 -Credential $cred -FilePath .\scripts\common\Set-LabTimeSource.ps1

    1. Disables the "VM IC Time Synchronization Provider" in the guest's Windows Time service. That
       provider gives the VM the Hyper-V host's clock and otherwise wins over the domain. Microsoft
       recommends turning it off for virtual DCs; members follow the same rule here so the whole
       domain uses one chain. (The integration service on the host stays on, so a VM still gets a
       sane clock when it starts or resumes.)
    2. PDC Emulator (Win32_ComputerSystem.DomainRole 5): syncs from $NtpServer, announced as a
       reliable time source. Any other machine: /syncfromflags:domhier.
    3. Restarts the time service, forces a sync and prints the source.

    Safe to run twice.
#>
[CmdletBinding()]
param(
    [string]$NtpServer = 'pool.ntp.org,0x8 time.windows.com,0x8'
)

$ErrorActionPreference = 'Stop'

$vmic = 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\TimeProviders\VMICTimeProvider'
if (Test-Path $vmic) {
    Set-ItemProperty -Path $vmic -Name Enabled -Value 0
    Write-Output 'Hyper-V time provider (VMICTimeProvider) disabled.'
}

$role = (Get-CimInstance -ClassName Win32_ComputerSystem).DomainRole
if ($role -eq 5) {
    w32tm.exe /config /manualpeerlist:"$NtpServer" /syncfromflags:manual /reliable:yes /update | Out-Null
    Write-Output "PDC Emulator: syncs from $NtpServer, marked as a reliable time source."
}
else {
    w32tm.exe /config /syncfromflags:domhier /update | Out-Null
    Write-Output 'Domain member/DC: syncs from the domain hierarchy.'
}

Restart-Service -Name W32Time
Start-Sleep -Seconds 3
w32tm.exe /resync /force | Out-Null
Write-Output "Time source on $($env:COMPUTERNAME): $(w32tm.exe /query /source)"
