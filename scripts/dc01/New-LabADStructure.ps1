<#
.SYNOPSIS
    Creates the lab's OU tree and security groups (AGDLP), and sends new computers to OU=Computers.

.DESCRIPTION
    Runs INSIDE DC01 as a domain admin. From the host, over PowerShell Direct:

        $cred = Get-Credential LAB\Administrator
        Invoke-Command -VMName DC01 -Credential $cred -FilePath .\scripts\dc01\New-LabADStructure.ps1

    OU tree (all protected from accidental deletion):

        OU=LAB
          OU=Users      one child OU per department
          OU=Groups
          OU=Computers  new domain-joined computers land here (redircmp)
          OU=Servers
          OU=Admins

    Groups, all in OU=Groups:
        GG_<Department>   global, holds the users of a department
        GG_Helpdesk       global, gets password-reset rights later in M2
        DL_<Department>_RW
        DL_Public_RO, DL_Public_RW
                          domain local, get permissions on FS01's shares (M3)

    Nesting (AGDLP): GG_<Department> -> DL_<Department>_RW and DL_Public_RO; GG_IT -> DL_Public_RW.

    Safe to run twice: each step checks first.
#>
[CmdletBinding()]
param(
    [string[]]$Department = @('IT', 'Sales', 'Finance', 'HR'),
    [string]$RootOU = 'LAB'
)

$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory

$domainDn = (Get-ADDomain).DistinguishedName
$rootDn = "OU=$RootOU,$domainDn"

function Add-LabOU {
    param([string]$Name, [string]$Path)
    $dn = "OU=$Name,$Path"
    if (Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$dn'") {
        Write-Output "OU $dn already exists."
    }
    else {
        New-ADOrganizationalUnit -Name $Name -Path $Path -ProtectedFromAccidentalDeletion $true
        Write-Output "Created OU $dn."
    }
}

function Add-LabGroup {
    param([string]$Name, [string]$Scope, [string]$Path, [string]$Description)
    if (Get-ADGroup -Filter "Name -eq '$Name'") {
        Write-Output "Group $Name already exists."
    }
    else {
        New-ADGroup -Name $Name -SamAccountName $Name -GroupScope $Scope -GroupCategory Security `
            -Path $Path -Description $Description
        Write-Output "Created $Scope group $Name."
    }
}

function Add-LabGroupNesting {
    param([string]$Member, [string]$Group)
    if (Get-ADGroupMember -Identity $Group | Where-Object SamAccountName -eq $Member) {
        Write-Output "$Member is already in $Group."
    }
    else {
        Add-ADGroupMember -Identity $Group -Members $Member
        Write-Output "Added $Member to $Group."
    }
}

# 1. OU tree
Add-LabOU -Name $RootOU -Path $domainDn
foreach ($ou in 'Users', 'Groups', 'Computers', 'Servers', 'Admins') {
    Add-LabOU -Name $ou -Path $rootDn
}
foreach ($dept in $Department) {
    Add-LabOU -Name $dept -Path "OU=Users,$rootDn"
}

# 2. Groups
$groupsDn = "OU=Groups,$rootDn"
foreach ($dept in $Department) {
    Add-LabGroup -Name "GG_$dept" -Scope Global -Path $groupsDn -Description "Users of the $dept department"
    Add-LabGroup -Name "DL_$($dept)_RW" -Scope DomainLocal -Path $groupsDn -Description "Read/write on the $dept share"
}
Add-LabGroup -Name 'GG_Helpdesk' -Scope Global -Path $groupsDn -Description 'Helpdesk staff: password resets on OU=Users'
Add-LabGroup -Name 'DL_Public_RO' -Scope DomainLocal -Path $groupsDn -Description 'Read on the Public share'
Add-LabGroup -Name 'DL_Public_RW' -Scope DomainLocal -Path $groupsDn -Description 'Read/write on the Public share'

# 3. AGDLP nesting: global groups go into domain local groups, never users directly
foreach ($dept in $Department) {
    Add-LabGroupNesting -Member "GG_$dept" -Group "DL_$($dept)_RW"
    Add-LabGroupNesting -Member "GG_$dept" -Group 'DL_Public_RO'
}
if ($Department -contains 'IT') {
    Add-LabGroupNesting -Member 'GG_IT' -Group 'DL_Public_RW'
}

# 4. New computer accounts go to OU=Computers instead of the default CN=Computers container,
#    because GPOs can't be linked to a container
$computersDn = "OU=Computers,$rootDn"
if ((Get-ADDomain).ComputersContainer -eq $computersDn) {
    Write-Output "New computers already go to $computersDn."
}
else {
    redircmp.exe $computersDn
    Write-Output "New computers now go to $computersDn."
}
