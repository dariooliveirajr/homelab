<#
.SYNOPSIS
    Creates lab users from CSV rows and puts each one in its department's global group.

.DESCRIPTION
    Runs INSIDE DC01 as a domain admin, after New-LabADStructure.ps1. The CSV stays on the
    host: the host reads it and passes the rows in. From the host, over PowerShell Direct:

        $cred  = Get-Credential LAB\Administrator
        $users = Import-Csv .\scripts\dc01\lab-users.csv
        $pw    = Read-Host -AsSecureString 'Initial password for the lab users'
        Invoke-Command -VMName DC01 -Credential $cred -FilePath .\scripts\dc01\Import-LabUsers.ps1 -ArgumentList $users, $pw

    CSV columns: FirstName, LastName, Department, Title, ExtraGroups (optional, separated by ';').

    For each row:
      - SamAccountName first.last (lower case, at most 20 characters), UPN first.last@<domain>
      - created in OU=<Department>,OU=Users,OU=LAB, enabled, must change the password at first sign-in
      - added to GG_<Department> and to every group in ExtraGroups

    Users that already exist are not changed, only their group memberships are checked.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [object[]]$User,

    [Parameter(Mandatory, Position = 1)]
    [securestring]$InitialPassword,

    [string]$RootOU = 'LAB'
)

$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory

$domain = Get-ADDomain
$usersDn = "OU=Users,OU=$RootOU,$($domain.DistinguishedName)"

foreach ($row in $User) {
    $sam = ('{0}.{1}' -f $row.FirstName, $row.LastName).ToLower() -replace '[^a-z0-9.\-]', ''
    if ($sam.Length -gt 20) { $sam = $sam.Substring(0, 20) }

    if (Get-ADUser -Filter "SamAccountName -eq '$sam'") {
        Write-Output "User $sam already exists."
    }
    else {
        $params = @{
            Name                  = "$($row.FirstName) $($row.LastName)"
            GivenName             = $row.FirstName
            Surname               = $row.LastName
            DisplayName           = "$($row.FirstName) $($row.LastName)"
            SamAccountName        = $sam
            UserPrincipalName     = "$sam@$($domain.DNSRoot)"
            Department            = $row.Department
            Title                 = $row.Title
            Path                  = "OU=$($row.Department),$usersDn"
            AccountPassword       = $InitialPassword
            ChangePasswordAtLogon = $true
            Enabled               = $true
        }
        try {
            New-ADUser @params
        }
        catch {
            # New-ADUser creates the account before it sets the password. If the password is
            # rejected (complexity, length), the account is left behind disabled. Remove it, so a
            # rerun with a valid password creates it cleanly instead of skipping it as "exists".
            Get-ADUser -Filter "SamAccountName -eq '$sam'" | Remove-ADUser -Confirm:$false
            throw "Could not create $sam (removed the half-created account): $($_.Exception.Message)"
        }
        Write-Output "Created $sam in OU=$($row.Department)."
    }

    $groups = @("GG_$($row.Department)")
    if ($row.ExtraGroups) {
        $groups += $row.ExtraGroups -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    }
    foreach ($group in $groups) {
        if (Get-ADGroupMember -Identity $group | Where-Object SamAccountName -eq $sam) {
            Write-Output "  $sam is already in $group."
        }
        else {
            Add-ADGroupMember -Identity $group -Members $sam
            Write-Output "  Added $sam to $group."
        }
    }
}
