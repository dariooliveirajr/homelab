<#
.SYNOPSIS
    Shrinks the lab VMs' virtual disks: cleans up Windows inside each VM, then compacts the VHDX files.

.DESCRIPTION
    Runs on the Hyper-V host, as administrator, from the homelab repo folder:

        powershell -ExecutionPolicy Bypass -File .\scripts\host\Optimize-LabDisks.ps1

    Dynamic and differencing VHDX files grow whenever the guest writes (mostly Windows updates) and
    never shrink by themselves: what Windows deletes inside the VM stays allocated in the file.

    1. Inside each running VM, over PowerShell Direct: removes superseded update files
       (DISM /StartComponentCleanup /ResetBase), the Windows Update download cache and temp files,
       then runs ReTrim so the guest hands its free blocks back to the VHDX.
    2. Shuts the VMs down in the order given (FS01 before DC01: FS01 needs the domain controller).
    3. Compacts every VHDX attached to them with Optimize-VHD -Mode Full. The read-only base image
       (the parent of the differencing disks) is not touched.
    4. Starts the VMs that were running again, in reverse order, each after the previous one reports
       a heartbeat. This also happens if compacting fails.
    5. Prints the size of each VHDX before and after.

    After /ResetBase the updates installed so far can no longer be uninstalled; fine for a lab.
    The clean-up writes to the VHDX before anything gets smaller, so the host needs some free space
    (MinFreeGB). VMs with checkpoints are refused: compacting a checkpoint chain is not worth the risk.

    Safe to run twice: a second run just finds less to remove. Run it after a month with big updates.
#>
[CmdletBinding()]
param(
    # Shutdown order; the start order is the reverse
    [string[]]$VMName = @('FS01', 'DC01'),
    [pscredential]$Credential,
    # Only compact the VHDX files, no clean-up inside the VMs (for example when they are off already)
    [switch]$SkipGuestCleanup,
    # Leave the VMs off afterwards
    [switch]$NoRestart,
    [int]$MinFreeGB = 3,
    [int]$StartTimeoutSec = 300
)

$ErrorActionPreference = 'Stop'

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this script in PowerShell as administrator (Hyper-V and PowerShell Direct need it).'
}

$vms = foreach ($n in $VMName) { Get-VM -Name $n }
foreach ($vm in $vms) {
    if (Get-VMSnapshot -VM $vm) { throw "$($vm.Name) has checkpoints. Remove or apply them first (Get-VMSnapshot -VMName $($vm.Name))." }
    if ($vm.State -notin 'Running', 'Off') { throw "$($vm.Name) is '$($vm.State)'. Start it or shut it down properly first." }
}
$wasRunning = @($vms | Where-Object State -eq 'Running' | ForEach-Object Name)

$gb = { param($path) [math]::Round((Get-Item $path).Length / 1GB, 1) }
$disks = foreach ($vm in $vms) {
    foreach ($d in Get-VMHardDiskDrive -VM $vm) {
        [pscustomobject]@{ VM = $vm.Name; Path = $d.Path; BeforeGB = (& $gb $d.Path); AfterGB = $null }
    }
}

# 1. Clean up inside the VMs
if (-not $SkipGuestCleanup) {
    foreach ($qualifier in ($disks | ForEach-Object { Split-Path $_.Path -Qualifier } | Sort-Object -Unique)) {
        $freeGB = [math]::Round((Get-PSDrive $qualifier.TrimEnd(':')).Free / 1GB, 1)
        if ($freeGB -lt $MinFreeGB) {
            throw "Only $freeGB GB free on $qualifier. The clean-up writes to the VHDX first: free at least $MinFreeGB GB, or run with -SkipGuestCleanup."
        }
    }
    foreach ($n in $VMName | Where-Object { $_ -notin $wasRunning }) {
        Write-Warning "${n} is off: no clean-up inside it, only compacting."
    }
    if ($wasRunning -and -not $Credential) {
        $Credential = Get-Credential -UserName 'LAB\Administrator' -Message 'Domain admin for the lab VMs'
    }
    foreach ($n in $VMName | Where-Object { $_ -in $wasRunning }) {
        Write-Output "${n}: cleaning up Windows (5 to 20 minutes) ..."
        Invoke-Command -VMName $n -Credential $Credential -ScriptBlock {
            $free = { [math]::Round((Get-Volume -DriveLetter C).SizeRemaining / 1GB, 1) }
            $before = & $free
            & Dism.exe /Online /Cleanup-Image /StartComponentCleanup /ResetBase /Quiet /NoRestart
            if ($LASTEXITCODE -notin 0, 3010) { throw "DISM ended with exit code $LASTEXITCODE (log: C:\Windows\Logs\DISM\dism.log)." }
            Stop-Service wuauserv, bits -Force -ErrorAction SilentlyContinue
            Remove-Item C:\Windows\SoftwareDistribution\Download\*, C:\Windows\Temp\*, "$env:TEMP\*" -Recurse -Force -ErrorAction SilentlyContinue
            Start-Service wuauserv -ErrorAction SilentlyContinue
            Get-Volume | Where-Object { $_.DriveType -eq 'Fixed' -and $_.DriveLetter } | ForEach-Object { Optimize-Volume -DriveLetter $_.DriveLetter -ReTrim }
            "$($env:COMPUTERNAME): C: had $before GB free, now $(& $free) GB."
        }
    }
}

# 2.-4. Shut down, compact, start again
try {
    foreach ($n in $VMName) {
        if ((Get-VM -Name $n).State -ne 'Off') {
            Write-Output "Shutting down $n ..."
            Stop-VM -Name $n
        }
    }
    foreach ($d in $disks) {
        Write-Output "Compacting $($d.Path) ..."
        Optimize-VHD -Path $d.Path -Mode Full
        $d.AfterGB = & $gb $d.Path
    }
}
finally {
    if (-not $NoRestart) {
        $startOrder = @($VMName)
        [array]::Reverse($startOrder)
        foreach ($n in $startOrder | Where-Object { $_ -in $wasRunning }) {
            Write-Output "Starting $n ..."
            Start-VM -Name $n
            $deadline = (Get-Date).AddSeconds($StartTimeoutSec)
            while ((Get-VM -Name $n).Heartbeat -notlike 'Ok*') {
                if ((Get-Date) -gt $deadline) { Write-Warning "${n} sent no heartbeat within $StartTimeoutSec s; starting the next VM anyway."; break }
                Start-Sleep -Seconds 5
            }
        }
    }
}

# 5. Result
$disks | Format-Table VM, @{ n = 'File'; e = { Split-Path $_.Path -Leaf } }, BeforeGB, AfterGB -AutoSize | Out-String -Width 120 | Write-Output
$done = @($disks | Where-Object { $null -ne $_.AfterGB })
$saved = [math]::Round(($done | Measure-Object BeforeGB -Sum).Sum - ($done | Measure-Object AfterGB -Sum).Sum, 1)
Write-Output "Freed on the host: about $saved GB."
