#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Enables Hyper-V on the Windows 10 Pro host.

.DESCRIPTION
    Turns on the Hyper-V platform, Hyper-V Manager and the Hyper-V PowerShell module.
    Safe to run twice. A restart is needed the first time.

.EXAMPLE
    .\Enable-LabHyperV.ps1
#>
[CmdletBinding()]
param()

$feature = Get-WindowsOptionalFeature -Online -FeatureName 'Microsoft-Hyper-V-All'

if ($feature.State -eq 'Enabled') {
    Write-Output 'Hyper-V is already enabled.'
    return
}

$result = Enable-WindowsOptionalFeature -Online -FeatureName 'Microsoft-Hyper-V-All' -All -NoRestart

if ($result.RestartNeeded) {
    Write-Output 'Hyper-V is enabled. Restart the computer to finish.'
}
else {
    Write-Output 'Hyper-V is enabled.'
}
