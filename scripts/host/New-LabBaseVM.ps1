#Requires -RunAsAdministrator
#Requires -Modules Hyper-V
<#
.SYNOPSIS
    Creates the VM used to build the Windows Server 2022 Core base image.

.DESCRIPTION
    Creates the C:\Hyper-V folders and a Generation 2 VM with a new dynamic VHDX,
    the installation ISO in its DVD drive (first boot device), and a connection
    to the LAB switch. You then install Server Core, patch it and run sysprep;
    the VHDX becomes the read-only parent disk for every lab server (ADR-004).

.PARAMETER IsoPath
    Path to the Windows Server 2022 evaluation ISO.

.EXAMPLE
    .\New-LabBaseVM.ps1 -IsoPath 'C:\Hyper-V\ISO\WS2022-eval.iso'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path $_ -PathType Leaf })]
    [string]$IsoPath,

    [string]$Name = 'BASE-2022',
    [string]$Root = 'C:\Hyper-V',
    [string]$SwitchName = 'LAB',
    [UInt64]$DiskSizeBytes = 40GB,
    [Int64]$MemoryBytes = 2GB
)

$ErrorActionPreference = 'Stop'

foreach ($dir in 'ISO', 'Base', 'VMs') {
    New-Item -ItemType Directory -Path (Join-Path $Root $dir) -Force | Out-Null
}

$vhdPath = Join-Path $Root 'Base\WS2022-Core.vhdx'

if (Get-VM -Name $Name -ErrorAction SilentlyContinue) {
    Write-Output "VM '$Name' already exists. Nothing was changed."
    return
}
if (Test-Path $vhdPath) {
    Write-Warning "$vhdPath already exists. Remove it or choose another path; nothing was changed."
    return
}

New-VM -Name $Name -Generation 2 -MemoryStartupBytes $MemoryBytes `
    -NewVHDPath $vhdPath -NewVHDSizeBytes $DiskSizeBytes `
    -SwitchName $SwitchName -Path (Join-Path $Root 'VMs') | Out-Null

Set-VM -Name $Name -ProcessorCount 2 -AutomaticCheckpointsEnabled $false -StaticMemory

$dvd = Add-VMDvdDrive -VMName $Name -Path $IsoPath -Passthru
Set-VMFirmware -VMName $Name -FirstBootDevice $dvd

Write-Output "Created VM '$Name' with $vhdPath."
Write-Output "Next: vmconnect.exe localhost $Name  -> click Start in that window, then press a key at once at 'Press any key to boot from CD or DVD' (the prompt lasts only a few seconds)"
