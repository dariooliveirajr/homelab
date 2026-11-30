<#
.SYNOPSIS
    Lets the helpdesk group reset passwords and unlock accounts for the users in OU=Users,OU=LAB.

.DESCRIPTION
    Runs INSIDE DC01 as a domain admin. From the host, over PowerShell Direct:

        $cred = Get-Credential LAB\Administrator
        Invoke-Command -VMName DC01 -Credential $cred -FilePath .\scripts\dc01\Grant-LabHelpdeskRights.ps1

    Grants GG_Helpdesk three rights on user objects below OU=Users (inherited, user objects only):
      - CA "Reset Password"           extended right: set a new password without knowing the old one
      - RP/WP on pwdLastSet           read/write: tick "must change password at next sign-in"
      - RP/WP on lockoutTime          read/write: unlock a locked-out account

    The same rights the "Delegation of Control" wizard in ADUC gives for "Reset user passwords and
    force password change at next logon", plus unlock. Helpdesk members get no other admin rights.

    Safe to run twice: dsacls merges a grant that is already there.
#>
[CmdletBinding()]
param(
    [string]$Group = 'GG_Helpdesk',
    [string]$RootOU = 'LAB'
)

$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory

$domain = Get-ADDomain
$target = "OU=Users,OU=$RootOU,$($domain.DistinguishedName)"
$principal = "$($domain.NetBIOSName)\$Group"

$grants = @(
    "${principal}:CA;Reset Password;user",
    "${principal}:RPWP;pwdLastSet;user",
    "${principal}:RPWP;lockoutTime;user"
)

foreach ($grant in $grants) {
    # /I:S = inherit to child objects only (not the OU itself); the last field limits it to user objects
    $result = dsacls.exe $target /I:S /G $grant
    if ($LASTEXITCODE -ne 0) {
        throw "dsacls failed for '$grant':`n$($result -join "`n")"
    }
    Write-Output "Granted $grant on $target."
}
