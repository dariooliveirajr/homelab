<#
.SYNOPSIS
    Installs AD DS on DC01 and creates the new forest lab.internal with DNS.

.DESCRIPTION
    Runs INSIDE DC01. From the host, over PowerShell Direct:

        $dsrm = Read-Host -AsSecureString 'DSRM password'
        Invoke-Command -VMName DC01 -Credential $cred -FilePath .\scripts\dc01\Install-LabForest.ps1 -ArgumentList $dsrm

    The server restarts by itself when the promotion is done, so the remote session
    ends with a connection error; that is expected. Afterwards, sign in as LAB\Administrator.
    Does nothing if the server is already a domain member.

.PARAMETER SafeModePassword
    Directory Services Restore Mode (DSRM) password: the local admin password used to
    start the DC in restore mode, for example for an authoritative restore.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [securestring]$SafeModePassword,

    [string]$DomainName = 'lab.internal',
    [string]$NetbiosName = 'LAB'
)

$ErrorActionPreference = 'Stop'

$cs = Get-CimInstance Win32_ComputerSystem
if ($cs.PartOfDomain) {
    Write-Output "$($cs.Name) is already a member of $($cs.Domain). Nothing was changed."
    return
}

$feature = Install-WindowsFeature -Name AD-Domain-Services -IncludeManagementTools
Write-Output "AD DS role installed: $($feature.Success) (restart needed: $($feature.RestartNeeded))."

Import-Module ADDSDeployment

Write-Output "Creating forest $DomainName ($NetbiosName). The server restarts when done."
Install-ADDSForest -DomainName $DomainName -DomainNetbiosName $NetbiosName -InstallDns `
    -SafeModeAdministratorPassword $SafeModePassword -Force
