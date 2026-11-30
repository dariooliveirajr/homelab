<#
.SYNOPSIS
    Sets the domain password and lockout policy, a stricter policy for admins, and the lab's GPOs.

.DESCRIPTION
    Runs INSIDE DC01 as a domain admin, after New-LabADStructure.ps1. From the host:

        $cred = Get-Credential LAB\Administrator
        Invoke-Command -VMName DC01 -Credential $cred -FilePath .\scripts\dc01\Set-LabGroupPolicy.ps1

    1. Default Domain Policy, [System Access] section of its security template (GptTmpl.inf):
       minimum length 12, complexity on, history 24, no expiry, lockout after 5 bad passwords
       for 15 minutes. Done in the GPO itself, like GPMC does, because a domain's password policy
       comes from the GPO linked at the domain root: values set any other way (for example
       Set-ADDefaultDomainPasswordPolicy) are overwritten at the next policy refresh.
    2. Fine-grained password policy "PSO - Admins" for Domain Admins: minimum length 15, expires
       after 180 days.
    3. GPO "Users - Desktop restrictions" (no Control Panel, no registry editor, no command
       prompt; scripts still run), linked to every department OU except IT.
    4. GPO "Computers - Windows Update" (download and install automatically at 03:00), linked to
       OU=Computers. GPO "Servers - Windows Update" (download, admin installs), linked to OU=Servers.
       Domain controllers get no update GPO: they are patched by hand, last (ADR / runbook).

    Safe to run twice: each step checks first; registry values are overwritten with the same value.
#>
[CmdletBinding()]
param(
    [string]$RootOU = 'LAB',
    [string[]]$RestrictedDepartment = @('Sales', 'Finance', 'HR'),
    [int]$MinPasswordLength = 12,
    [int]$LockoutThreshold = 5,
    [int]$LockoutMinutes = 15
)

$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory

if (-not (Get-WindowsFeature -Name GPMC).Installed) {
    Install-WindowsFeature -Name GPMC | Out-Null
    Write-Output 'Installed Group Policy Management.'
}
Import-Module GroupPolicy

$domain = Get-ADDomain
$rootDn = "OU=$RootOU,$($domain.DistinguishedName)"

function Add-LabGpo {
    param([string]$Name, [string]$Comment)
    if (Get-GPO -Name $Name -ErrorAction SilentlyContinue) {
        Write-Output "GPO '$Name' already exists."
    }
    else {
        New-GPO -Name $Name -Comment $Comment | Out-Null
        Write-Output "Created GPO '$Name'."
    }
}

function Add-LabGpoLink {
    param([string]$Name, [string]$Target)
    if ((Get-GPInheritance -Target $Target).GpoLinks.DisplayName -contains $Name) {
        Write-Output "GPO '$Name' is already linked to $Target."
    }
    else {
        New-GPLink -Name $Name -Target $Target | Out-Null
        Write-Output "Linked GPO '$Name' to $Target."
    }
}

# 1. Default Domain Policy: password and lockout settings in its security template
$ddpGuid = '{31B2F340-016D-11D2-945F-00C04FB984F9}'   # same GUID in every domain
$ddpPath = "$env:SystemRoot\SYSVOL\domain\Policies\$ddpGuid"
$infPath = "$ddpPath\MACHINE\Microsoft\Windows NT\SecEdit\GptTmpl.inf"

$wanted = [ordered]@{
    MinimumPasswordLength = $MinPasswordLength
    PasswordComplexity    = 1
    PasswordHistorySize   = 24
    MinimumPasswordAge    = 1
    MaximumPasswordAge    = -1     # never expires (NIST / Microsoft guidance). In GptTmpl.inf "never" is -1;
                                   # 0 (what GPMC shows) is rejected: SceCli event 1202, 0x57, and the whole
                                   # password group stays unapplied while the lockout group still applies.
    LockoutBadCount       = $LockoutThreshold
    ResetLockoutCount     = $LockoutMinutes
    LockoutDuration       = $LockoutMinutes
}

$lines = [System.Collections.Generic.List[string]](Get-Content -Path $infPath -Encoding Unicode)
$section = $lines.IndexOf('[System Access]')
if ($section -lt 0) { throw "No [System Access] section in $infPath." }

$changed = $false
foreach ($key in $wanted.Keys) {
    $newLine = "$key = $($wanted[$key])"
    $index = -1
    for ($i = $section + 1; $i -lt $lines.Count -and -not $lines[$i].StartsWith('['); $i++) {
        if ($lines[$i] -match "^\s*$key\s*=") { $index = $i; break }
    }
    if ($index -ge 0) {
        if ($lines[$index].Trim() -ne $newLine) { $lines[$index] = $newLine; $changed = $true }
    }
    else {
        $lines.Insert($section + 1, $newLine); $changed = $true
    }
}

if ($changed) {
    Set-Content -Path $infPath -Value $lines -Encoding Unicode

    # Raise the computer-side version in GPT.INI and in AD (they must match), so DCs apply the change
    $gptIni = "$ddpPath\GPT.INI"
    $gpoAd = Get-ADObject -Identity "CN=$ddpGuid,CN=Policies,CN=System,$($domain.DistinguishedName)" -Properties versionNumber
    $newVersion = [int]$gpoAd.versionNumber + 1
    (Get-Content -Path $gptIni) -replace '^Version=\d+', "Version=$newVersion" | Set-Content -Path $gptIni -Encoding Ascii
    Set-ADObject -Identity $gpoAd -Replace @{ versionNumber = $newVersion }

    gpupdate.exe /target:computer /force | Out-Null
    Write-Output "Default Domain Policy: password length $MinPasswordLength, lockout after $LockoutThreshold tries for $LockoutMinutes min (version $newVersion)."
}
else {
    Write-Output 'Default Domain Policy password and lockout settings are already set.'
}

# 2. Fine-grained password policy for admins
if (Get-ADFineGrainedPasswordPolicy -Filter "Name -eq 'PSO - Admins'") {
    Write-Output "Password policy 'PSO - Admins' already exists."
}
else {
    $pso = @{
        Name                        = 'PSO - Admins'
        Precedence                  = 10
        MinPasswordLength           = 15
        ComplexityEnabled           = $true
        PasswordHistoryCount        = 24
        MinPasswordAge              = '1.00:00:00'
        MaxPasswordAge              = '180.00:00:00'   # admin passwords still rotate
        LockoutThreshold            = $LockoutThreshold
        LockoutDuration             = "00:$($LockoutMinutes):00"
        LockoutObservationWindow    = "00:$($LockoutMinutes):00"
        ReversibleEncryptionEnabled = $false
    }
    New-ADFineGrainedPasswordPolicy @pso
    Write-Output "Created password policy 'PSO - Admins' (minimum length 15)."
}
if ((Get-ADFineGrainedPasswordPolicySubject -Identity 'PSO - Admins').Name -contains 'Domain Admins') {
    Write-Output "'PSO - Admins' already applies to Domain Admins."
}
else {
    Add-ADFineGrainedPasswordPolicySubject -Identity 'PSO - Admins' -Subjects 'Domain Admins'
    Write-Output "'PSO - Admins' now applies to Domain Admins."
}

# 3. Desktop restrictions for the non-IT departments (user settings)
$desktop = 'Users - Desktop restrictions'
Add-LabGpo -Name $desktop -Comment 'No Control Panel, registry editor or command prompt for non-IT staff'
Set-GPRegistryValue -Name $desktop -Key 'HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer' `
    -ValueName NoControlPanel -Type DWord -Value 1 | Out-Null
Set-GPRegistryValue -Name $desktop -Key 'HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\System' `
    -ValueName DisableRegistryTools -Type DWord -Value 1 | Out-Null
Set-GPRegistryValue -Name $desktop -Key 'HKCU\Software\Policies\Microsoft\Windows\System' `
    -ValueName DisableCMD -Type DWord -Value 2 | Out-Null   # 2 = block the prompt, still run logon scripts
Write-Output "Set the settings of '$desktop'."
foreach ($dept in $RestrictedDepartment) {
    Add-LabGpoLink -Name $desktop -Target "OU=$dept,OU=Users,$rootDn"
}

# 4. Windows Update (computer settings)
$auKey = 'HKLM\Software\Policies\Microsoft\Windows\WindowsUpdate\AU'

$clientsWu = 'Computers - Windows Update'
Add-LabGpo -Name $clientsWu -Comment 'Clients: download and install updates automatically every day at 03:00'
Set-GPRegistryValue -Name $clientsWu -Key $auKey -ValueName NoAutoUpdate -Type DWord -Value 0 | Out-Null
Set-GPRegistryValue -Name $clientsWu -Key $auKey -ValueName AUOptions -Type DWord -Value 4 | Out-Null            # 4 = auto download and schedule the install
Set-GPRegistryValue -Name $clientsWu -Key $auKey -ValueName ScheduledInstallDay -Type DWord -Value 0 | Out-Null  # 0 = every day
Set-GPRegistryValue -Name $clientsWu -Key $auKey -ValueName ScheduledInstallTime -Type DWord -Value 3 | Out-Null # 03:00
Write-Output "Set the settings of '$clientsWu'."
Add-LabGpoLink -Name $clientsWu -Target "OU=Computers,$rootDn"

$serversWu = 'Servers - Windows Update'
Add-LabGpo -Name $serversWu -Comment 'Servers: download updates automatically, an admin installs them in a maintenance window'
Set-GPRegistryValue -Name $serversWu -Key $auKey -ValueName NoAutoUpdate -Type DWord -Value 0 | Out-Null
Set-GPRegistryValue -Name $serversWu -Key $auKey -ValueName AUOptions -Type DWord -Value 3 | Out-Null            # 3 = auto download, notify to install
Write-Output "Set the settings of '$serversWu'."
Add-LabGpoLink -Name $serversWu -Target "OU=Servers,$rootDn"
