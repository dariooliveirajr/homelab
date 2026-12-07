<#
.SYNOPSIS
    Manual deployment of the WG intranet to FS01: build a release in the app repo, copy it to FS01,
    install it there (switch, health check, rollback). See ADR-009.

.DESCRIPTION
    Runs on the Hyper-V host, as administrator, from the homelab repo folder:

        powershell -ExecutionPolicy Bypass -File .\scripts\host\Publish-WgIntranet.ps1

    1. Builds the release with the app repo's deploy\windows\New-WgRelease.ps1 (npm, tests, build, ZIP)
    2. Copies the ZIP to FS01 (D:\Apps\wg-intranet\incoming) over PowerShell Direct
    3. Runs the app repo's deploy\windows\Install-WgRelease.ps1 on FS01

    The same two app-repo scripts are what the CI/CD pipeline will run later; this script is the
    manual version of that pipeline. FS01 must be prepared with scripts/fs01/Install-LabWebHost.ps1.
#>
[CmdletBinding()]
param(
    # Default: the app repo next to the homelab repo (set below: $PSScriptRoot is empty in
    # parameter defaults in Windows PowerShell 5.1)
    [string]$AppRepo,
    [string]$VMName = 'FS01',
    [pscredential]$Credential,
    [string]$ZipPath,
    [switch]$SkipTests,
    [string]$Incoming = 'D:\Apps\wg-intranet\incoming'
)

$ErrorActionPreference = 'Stop'
if (-not $AppRepo) {
    $homelab = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $AppRepo = Join-Path (Split-Path $homelab -Parent) 'wg_intranet_netten_von_oben'
}
if (-not (Test-Path (Join-Path $AppRepo 'deploy\windows\Install-WgRelease.ps1'))) {
    throw "App repo not found or without deploy\windows: $AppRepo"
}
if (-not $Credential) { $Credential = Get-Credential -UserName 'LAB\Administrator' -Message "Domain admin for $VMName" }

# 1. Build
if (-not $ZipPath) {
    $out = & (Join-Path $AppRepo 'deploy\windows\New-WgRelease.ps1') -SkipTests:$SkipTests
    $ZipPath = ($out | Select-Object -Last 1).ToString().Trim()
}
Write-Output "Release: $ZipPath"

# 2. Copy to FS01
$session = New-PSSession -VMName $VMName -Credential $Credential
try {
    Invoke-Command -Session $session { New-Item -Path $using:Incoming -ItemType Directory -Force | Out-Null }
    # Not Join-Path: in PowerShell 5.1 it checks that drive D: exists here on the host, but the path is on FS01
    $remoteZip = [IO.Path]::Combine($Incoming, (Split-Path $ZipPath -Leaf))
    Copy-Item -Path $ZipPath -Destination $remoteZip -ToSession $session -Force
    Write-Output "Copied to ${VMName}:$remoteZip"

    # 3. Install on FS01
    Invoke-Command -Session $session -FilePath (Join-Path $AppRepo 'deploy\windows\Install-WgRelease.ps1') -ArgumentList $remoteZip
}
finally {
    Remove-PSSession $session
}
