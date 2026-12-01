<#
.SYNOPSIS
    Creates a dynamically expanding data VHDX and attaches it to a lab VM.

.DESCRIPTION
    Runs on the Hyper-V host, as administrator:

        powershell -ExecutionPolicy Bypass -File .\scripts\host\Add-LabDataDisk.ps1 -VMName FS01

    Creates <Root>\VMs\<VMName>\<VMName>-<Label>.vhdx and adds it to the VM's SCSI controller.
    Generation 2 VMs accept SCSI disks while running (hot add), so no restart is needed.

    Dynamic: the file starts at a few MB and only grows as data is written, up to SizeBytes.
    The disk is attached RAW; the guest initialises and formats it (scripts/fs01/Set-LabFileShares.ps1).

    Safe to run twice: does nothing if the disk is already attached.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$VMName,

    [string]$Label = 'Data',
    [uint64]$SizeBytes = 20GB,
    [string]$Root = 'C:\Hyper-V'
)

$ErrorActionPreference = 'Stop'

$vm = Get-VM -Name $VMName
$path = Join-Path $Root "VMs\$VMName\$VMName-$Label.vhdx"

if (Get-VMHardDiskDrive -VM $vm | Where-Object Path -eq $path) {
    Write-Output "$path is already attached to $VMName."
    return
}

if (Test-Path $path) {
    Write-Output "$path exists but isn't attached; attaching it."
}
else {
    New-VHD -Path $path -SizeBytes $SizeBytes -Dynamic | Out-Null
    Write-Output "Created dynamic VHDX $path (max $([math]::Round($SizeBytes / 1GB)) GB)."
}

Add-VMHardDiskDrive -VM $vm -ControllerType SCSI -Path $path
Write-Output "Attached $path to $VMName."
