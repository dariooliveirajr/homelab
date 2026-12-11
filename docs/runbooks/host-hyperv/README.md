# Host: Hyper-V on Windows 10 Pro

> **Status:** Hyper-V and lab network built (2026-11-30); base image next

The laptop that runs the lab: Hyper-V, the `LAB` internal switch routed into the home LAN (ADR-008), the base image and VM creation scripts.

## Build

Run in PowerShell **as administrator** (Start menu → right-click Windows PowerShell → Run as administrator):

1. Enable Hyper-V, then restart:
   ```powershell
   cd $env:USERPROFILE\Documents\homelab
   powershell -ExecutionPolicy Bypass -File .\scripts\host\Enable-LabHyperV.ps1
   ```
2. After the restart, create the lab network:
   ```powershell
   cd $env:USERPROFILE\Documents\homelab
   powershell -ExecutionPolicy Bypass -File .\scripts\host\New-LabNetwork.ps1
   ```
   Check it: `Get-VMSwitch LAB`, `Get-NetIPAddress -InterfaceAlias 'vEthernet (LAB)'`, `Get-NetNat`.
3. Download the Windows Server 2022 evaluation ISO from the Microsoft Evaluation Center as `C:\Hyper-V\ISO\WS2022-eval.iso`. ISOs never go into the repo (`.gitignore`).
4. Build the base image:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\host\New-LabBaseVM.ps1 -IsoPath C:\Hyper-V\ISO\WS2022-eval.iso
   vmconnect.exe localhost BASE-2022
   ```
   Click **Start** in the console window and press a key at once at "Press any key to boot from CD or DVD". Install Server 2022 Standard Evaluation (without Desktop Experience). In `sconfig`, set a temporary IP (10.10.10.5/24, gateway 10.10.10.1, DNS 1.1.1.1) and install all updates. Then run `sysprep /generalize /oobe /shutdown`.
5. Lock the base: `Remove-VM BASE-2022 -Force`, then `Set-ItemProperty C:\Hyper-V\Base\WS2022-Core.vhdx -Name IsReadOnly -Value $true`.
6. Create servers from it: `.\scripts\host\New-LabVM.ps1 -Name DC01 -Start`.

## Configuration

What was set and why.

## Disk space

The VM disks are dynamic and differencing VHDX files. They grow with every write inside the VM, mostly Windows updates, and never shrink by themselves. The web app is not the cause: its data lives on `FS01-Data.vhdx`.

When the host runs low on space, or after a month with big updates, run in PowerShell as administrator:

```powershell
cd $env:USERPROFILE\Documents\homelab
powershell -ExecutionPolicy Bypass -File .\scripts\host\Optimize-LabDisks.ps1
```

It cleans up Windows inside DC01 and FS01 (old update files, update cache, temp, then ReTrim), shuts them down (FS01 first), compacts each VHDX with `Optimize-VHD`, starts them again (DC01 first) and prints the sizes before and after. It needs about 3 GB free on the host first, because the clean-up writes to the VHDX before anything gets smaller. With the VMs already off: `-SkipGuestCleanup`. Afterwards the installed updates can no longer be uninstalled (`/ResetBase`).

Check: `Get-ChildItem C:\Hyper-V\VMs\*\*.vhdx | Select-Object Name, Length`.

## Backup and restore

What is backed up, where to, and the last tested restore (date and result).

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| Boot summary: "SCSI DVD: The boot loader failed", then network and disk fail too | Nobody pressed a key at "Press any key to boot from CD or DVD"; the prompt lasts only a few seconds | **Restart now** in the console and press a key at once. Open `vmconnect` before starting the VM. Check the ISO only if that fails (mount it, look for `efi\boot\bootx64.efi`) |
| Host disk full, VMs paused ("Paused-Critical") | VHDX files grew with Windows updates | Free a few GB (move ISOs or other large files), resume the VMs, then run `Optimize-LabDisks.ps1` (see [Disk space](#disk-space)) |
| `Get-VMSwitch`: "You do not have the required permission" | Not running as administrator | Run PowerShell as administrator, or join the local Hyper-V Administrators group |
