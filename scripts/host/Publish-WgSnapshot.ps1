<#
.SYNOPSIS
    Publishes a read-only snapshot of the WG intranet (posts, suggestions, photos) to Cloudflare Pages,
    where Cloudflare Access lets only invited friends see it. See ADR-010.

.DESCRIPTION
    Runs on the Hyper-V host, as administrator (PowerShell Direct needs it), from the homelab repo folder.

    Once, to store the secrets and (optionally) register a daily scheduled task:

        powershell -ExecutionPolicy Bypass -File .\scripts\host\Publish-WgSnapshot.ps1 -Setup -RegisterTask

    Then, by hand or from the task:

        powershell -ExecutionPolicy Bypass -File .\scripts\host\Publish-WgSnapshot.ps1

    1. Skips quietly if FS01 is not running (the lab runs on demand).
    2. On FS01, over PowerShell Direct: the app repo's deploy\windows\Export-WgSnapshot.ps1 reads the
       database read-only and writes JSON plus the photos that are in use, without location data, as a ZIP.
    3. Copies the ZIP to the host.
    4. The app repo's deploy\windows\Publish-WgSnapshot.ps1 builds the read-only site and uploads it
       with wrangler. The Cloudflare API token is set for this process only and removed afterwards.

    Secrets: the FS01 credential and the Cloudflare API token are stored with Export-Clixml in
    %LOCALAPPDATA%\homelab, encrypted with DPAPI for this Windows user on this machine. Nothing secret is
    in Git. The list of friends who may see the site lives only in Cloudflare Access.

    The scheduled task runs as the current user "only when logged on" (DPAPI needs the user's logon
    session) with "start when available", so a run missed while the laptop was off happens at the next
    logon. Log files: %LOCALAPPDATA%\homelab\logs, kept for 30 days.
#>
[CmdletBinding(DefaultParameterSetName = 'Publish')]
param(
    [Parameter(ParameterSetName = 'Setup', Mandatory)]
    [switch]$Setup,
    [Parameter(ParameterSetName = 'Setup')]
    [switch]$RegisterTask,
    # Daily start time of the task; outside the usual working hours so the laptop is more likely on
    [Parameter(ParameterSetName = 'Setup')]
    [string]$At = '19:40',
    # Default: the app repo next to the homelab repo (set below: $PSScriptRoot is empty in
    # parameter defaults in Windows PowerShell 5.1)
    [string]$AppRepo,
    [string]$VMName = 'FS01',
    [string]$ProjectName = 'wg-netten-von-oben',
    [string]$SecretFile = (Join-Path $env:LOCALAPPDATA 'homelab\wg-snapshot.clixml'),
    [string]$LogDir = (Join-Path $env:LOCALAPPDATA 'homelab\logs'),
    [string]$TaskName = 'Homelab - WG intranet snapshot'
)

$ErrorActionPreference = 'Stop'
if (-not $AppRepo) {
    $homelab = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $AppRepo = Join-Path (Split-Path $homelab -Parent) 'wg_intranet_netten_von_oben'
}
$exportScript = Join-Path $AppRepo 'deploy\windows\Export-WgSnapshot.ps1'
$publishScript = Join-Path $AppRepo 'deploy\windows\Publish-WgSnapshot.ps1'
if (-not (Test-Path $exportScript) -or -not (Test-Path $publishScript)) {
    throw "App repo not found or too old (no deploy\windows\*-WgSnapshot.ps1): $AppRepo"
}

# --- Setup: store secrets, optionally register the task -------------------------------------------
if ($Setup) {
    $vmCredential = Get-Credential -UserName 'LAB\Administrator' -Message "Domain admin for $VMName"
    $apiToken = Read-Host -AsSecureString 'Cloudflare API token (permission: Account - Cloudflare Pages - Edit)'
    $accountId = Read-Host 'Cloudflare account ID'
    New-Item -Path (Split-Path $SecretFile -Parent) -ItemType Directory -Force | Out-Null
    @{ VmCredential = $vmCredential; ApiToken = $apiToken; AccountId = $accountId.Trim() } | Export-Clixml -Path $SecretFile
    Write-Output "Secrets stored (DPAPI, this user on this machine only): $SecretFile"

    if ($RegisterTask) {
        $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -AppRepo "{1}" -VMName "{2}" -ProjectName "{3}" -SecretFile "{4}" -LogDir "{5}"' -f `
            $PSCommandPath, $AppRepo, $VMName, $ProjectName, $SecretFile, $LogDir
        $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arguments
        $trigger = New-ScheduledTaskTrigger -Daily -At $At
        $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -RunOnlyIfNetworkAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 1) -MultipleInstances IgnoreNew
        $principal = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Highest
        Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force | Out-Null
        Write-Output "Scheduled task '$TaskName' registered: daily at $At, catches up after a missed run."
    }
    return
}

# --- Publish ---------------------------------------------------------------------------------------
New-Item -Path $LogDir -ItemType Directory -Force | Out-Null
Get-ChildItem $LogDir -Filter 'wg-snapshot-*.log' | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-30) } | Remove-Item -Force
Start-Transcript -Path (Join-Path $LogDir ('wg-snapshot-{0:yyyyMMdd-HHmmss}.log' -f (Get-Date))) | Out-Null

$session = $null
$localZip = Join-Path $env:TEMP 'wg-snapshot.zip'
try {
    if (-not (Test-Path $SecretFile)) { throw "No secrets yet. Run this script once with -Setup: $SecretFile" }
    $secrets = Import-Clixml -Path $SecretFile

    $vm = Get-VM -Name $VMName -ErrorAction SilentlyContinue
    if (-not $vm -or $vm.State -ne 'Running') {
        Write-Output "$VMName is not running: nothing to publish this time."
        return
    }

    # 1. Export on FS01
    $session = New-PSSession -VMName $VMName -Credential $secrets.VmCredential
    $out = Invoke-Command -Session $session -FilePath $exportScript
    $remoteZip = ($out | Select-Object -Last 1).ToString().Trim()
    Write-Output "Snapshot on ${VMName}: $remoteZip"

    # 2. Copy to the host
    if (Test-Path $localZip) { Remove-Item $localZip -Force }
    Copy-Item -Path $remoteZip -Destination $localZip -FromSession $session
    Write-Output "Copied to $localZip"

    # 3. Build and upload; the token exists only in this process's environment
    $env:CLOUDFLARE_API_TOKEN = [Net.NetworkCredential]::new('', $secrets.ApiToken).Password
    $env:CLOUDFLARE_ACCOUNT_ID = $secrets.AccountId
    & $publishScript -SnapshotZip $localZip -ProjectName $ProjectName
}
finally {
    Remove-Item Env:\CLOUDFLARE_API_TOKEN, Env:\CLOUDFLARE_ACCOUNT_ID -ErrorAction SilentlyContinue
    if ($session) { Remove-PSSession $session }
    if (Test-Path $localZip) { Remove-Item $localZip -Force }
    Stop-Transcript | Out-Null
}
