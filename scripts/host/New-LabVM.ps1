#Requires -RunAsAdministrator
#Requires -Modules Hyper-V
<#
.SYNOPSIS
    Creates a lab server VM on a differencing disk of the sysprepped base image.

.DESCRIPTION
    Creates <Root>\VMs\<Name>\<Name>.vhdx as a differencing disk whose parent is the
    read-only base VHDX, then a Generation 2 VM on the LAB switch with dynamic memory,
    automatic checkpoints off, and a clean shutdown instead of saving
    the RAM to disk when the host shuts down. See ADR-004.

.EXAMPLE
    .\New-LabVM.ps1 -Name DC01

.EXAMPLE
    .\New-LabVM.ps1 -Name FS01 -MaximumMemoryBytes 2GB -Start
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
    [string]$Name,

    [string]$Root = 'C:\Hyper-V',
    [string]$BaseVhdPath = 'C:\Hyper-V\Base\WS2022-Core.vhdx',
    [string]$SwitchName = 'LAB',
    [int]$ProcessorCount = 2,
    [Int64]$StartupMemoryBytes = 1GB,
    [Int64]$MinimumMemoryBytes = 512MB,
    [Int64]$MaximumMemoryBytes = 2GB,
    [switch]$Start
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path $BaseVhdPath)) {
    throw "Base disk not found: $BaseVhdPath. Build it first (New-LabBaseVM.ps1, then sysprep)."
}
if (-not (Get-Item $BaseVhdPath).IsReadOnly) {
    Write-Warning "The base disk is not read-only. Set it with: Set-ItemProperty '$BaseVhdPath' -Name IsReadOnly -Value `$true"
}
if (Get-VM -Name $Name -ErrorAction SilentlyContinue) {
    Write-Output "VM '$Name' already exists. Nothing was changed."
    return
}

$vmFolder = Join-Path $Root "VMs\$Name"
$vhdPath = Join-Path $vmFolder "$Name.vhdx"
New-Item -ItemType Directory -Path $vmFolder -Force | Out-Null

if (-not (Test-Path $vhdPath)) {
    New-VHD -Path $vhdPath -ParentPath $BaseVhdPath -Differencing | Out-Null
}

New-VM -Name $Name -Generation 2 -MemoryStartupBytes $StartupMemoryBytes `
    -VHDPath $vhdPath -SwitchName $SwitchName -Path (Join-Path $Root 'VMs') | Out-Null

Set-VM -Name $Name -ProcessorCount $ProcessorCount -AutomaticCheckpointsEnabled $false `
    -DynamicMemory -MemoryMinimumBytes $MinimumMemoryBytes -MemoryMaximumBytes $MaximumMemoryBytes `
    -AutomaticStopAction ShutDown   # no .VMRS file the size of the RAM reserved on disk (default: Save)

Write-Output "Created VM '$Name' on differencing disk $vhdPath."

if ($Start) {
    Start-VM -Name $Name
    Write-Output "Started '$Name'. Connect with: vmconnect.exe localhost $Name"
}
