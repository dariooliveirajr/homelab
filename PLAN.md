# Plan

Tick tasks off as they're done; every finished milestone adds or updates a runbook in `docs/runbooks/`. Milestone 1 is the core of any Windows network.

## Must-have

### M0: Prepare the host

- [x] Enable Hyper-V → `scripts/host/Enable-LabHyperV.ps1` (admin), then reboot
- [x] Download the Windows Server 2022 evaluation ISO to `C:\Hyper-V\ISO\` (not in the repo)
- [x] Check `Get-NetNat` for an existing NAT (WSL2, Docker, VPN)
- [x] Script: create internal switch `LAB`, host IP 10.10.10.1/24, `New-NetNat` for 10.10.10.0/24 → `scripts/host/New-LabNetwork.ps1`
- [ ] Enable RDP on the host so the Mac can manage the lab

### M1: Base image and domain controller

- [x] Install Server 2022 Core in a Gen 2 VM, patch it, sysprep it → base VHDX (`scripts/host/New-LabBaseVM.ps1`)
- [x] Script: create a VM from the base with a differencing disk → `scripts/host/New-LabVM.ps1`
- [x] DC01: static IP 10.10.10.10, rename, install AD DS, promote, new forest `lab.internal`
- [x] DNS: forwarders for internet names, reverse lookup zone for 10.10.10.0/24
- [x] DHCP: authorise in AD, scope 10.10.10.100–199, options for router 10.10.10.1 and DNS 10.10.10.10
- [x] Turn on the AD Recycle Bin
- [x] Activate the evaluation online within 10 days (DC01: expires 29 May 2027)

### M2: Users, groups, GPOs

- [x] OU structure: `LAB/Users` (one OU per department), `LAB/Groups`, `LAB/Computers`, `LAB/Servers`, `LAB/Admins` → `scripts/dc01/New-LabADStructure.ps1`
- [x] Script: create users from a CSV → `scripts/dc01/Import-LabUsers.ps1` (`scripts/dc01/lab-users.csv`, made-up names)
- [x] Group model: users → global groups → domain local groups → permissions (AGDLP)
- [x] GPOs: password and lockout policy (+ PSO for admins), desktop restrictions, Windows Update settings → `scripts/dc01/Set-LabGroupPolicy.ps1`
- [x] Delegate password resets and unlocks on `LAB/Users` to a helpdesk group → `scripts/dc01/Grant-LabHelpdeskRights.ps1`

### M3: File server

- [x] FS01: static IP 10.10.10.11, join domain (`scripts/common/Join-LabDomain.ps1`)
- [x] FS01: extra data VHDX → `scripts/host/Add-LabDataDisk.ps1`
- [x] Shares (`Departments` with one folder per department, `Public`), share vs NTFS permissions, access-based enumeration → `scripts/fs01/Set-LabFileShares.ps1`
- [ ] FSRM quotas and file screens
- [ ] Shadow copies on the data volume
- [ ] GPO drive mapping per department (moved from M2: needs the shares)

### M3b: The lab in the home LAN, and a website (ADR-008)

- [x] IIS on FS01 with a static test page (site `Intranet`, `D:\Sites\Intranet`); replaced by the real app in M3c
- [x] FRITZ!Box: reserve the laptop's address 192.168.178.33, add the IPv4 route 10.10.10.0/24 → 192.168.178.33
- [x] Host routes instead of NAT → `scripts/host/New-LabNetwork.ps1` (mode `Routed`)
- [x] Test from a home device (phone, Mac): `http://10.10.10.11`, and the lab still reaches the internet (proven: FS01 downloaded Node from nodejs.org through the FRITZ!Box)
- [ ] Optional: name resolution for home devices (`lab.internal`): per device (NRPT on Windows, `/etc/resolver` on the Mac) or DNS on the phone for tests

### M3c: The WG intranet app on FS01 (ADR-009)

- [x] FS01 web host: Node.js 22.14, HttpPlatformHandler, app pool and site `wg-intranet` → `scripts/fs01/Install-LabWebHost.ps1`
- [x] First manual deploy: build → copy → install with health check and rollback → `scripts/host/Publish-WgIntranet.ps1` (uses the app repo's `deploy/windows`)
- [ ] CI/CD: GitHub Actions runner on FS01 as a service, deploy workflow in the app repo (only on push to `main`; fork PRs need approval)
- [ ] App: trust the client IP forwarded by IIS (`X-Forwarded-For` from 127.0.0.1), then lower the per-IP limits again
- [ ] Backup of `D:\AppData\wg-intranet` (with M5)
- [ ] Nice-to-have: HTTPS with a certificate from a lab CA
- [ ] Rerun `Install-LabWebHost.ps1` (new app pool variable `WG_STIMMEN_PRO_STUNDE`) and deploy a release with the suggestions page and `server\export.js`
- [ ] Read-only copy for friends on Cloudflare Pages behind Cloudflare Access (ADR-010): Cloudflare set up (Pages project, Access with one-time PIN, API token), `scripts/host/Publish-WgSnapshot.ps1 -Setup -RegisterTask`, first run, checked from outside with an allowed and a refused address. Scripts written, not yet run.

Later in M3 (postponed): FSRM quotas and file screens, shadow copies, drive mapping.

### M4: Client

- [ ] Move Downloads (about 24 GB) to cloud storage first, so at least 40 GB stay free after CL01 (ADR-004)
- [ ] CL01: Windows 11 Enterprise eval, or the fallback from ADR-006; record which one in ADR-006
- [ ] Join the domain, check `gpresult /r`, mapped drives, RSAT

### M5: Backup and restore

- [ ] Windows Server Backup: DC01 system state and FS01 data, on a schedule
- [ ] Encrypt the pendrive with BitLocker To Go
- [ ] Weekly copy of the backup folder from the host to the pendrive (scheduled task); measure the size and keep as many weeks as fit in 14.8 GB
- [ ] Optional off-site: an encrypted copy to my cloud storage
- [ ] Restore tests (ADR-007), each written up in `docs/runbooks/backup/README.md`

### M6: Monitoring and patching

- [ ] Windows Event Forwarding: DC01 and CL01 → FS01
- [ ] Health check script with HTML report → `scripts/fs01/Get-LabHealth.ps1`, run as a scheduled task
- [ ] Patching through GPO, with a documented update order (DC last, one at a time)

### Throughout: Break and fix

Break something on purpose, fix it, and log it in `docs/incidents/`:

- [ ] Full disk on FS01
- [ ] DNS misconfigured on the client
- [ ] Locked-out user
- [ ] DHCP scope exhausted
- [ ] DC01 down: what still works, what doesn't
- [ ] Time skew breaks Kerberos

## Nice-to-have

- [ ] IIS site on FS01 with HTTPS
- [ ] AD CS on FS01 (Enterprise CA), autoenrolled certificates, IIS certificate from it
- [ ] Second DC for redundancy (if RAM allows)
- [ ] Windows Admin Center on the host
- [ ] Entra ID / Intune: only if a free tenant works without a payment card
- [ ] PSScriptAnalyzer passing in CI with no warnings

## Resource budget (estimates, to be measured)

| | RAM | Disk |
| --- | --- | --- |
| Host Windows 10 + apps | about 6–8 GB | — |
| Base image (Server 2022 Core) | — | about 10 GB |
| DC01 | 2 GB | a few GB on top of the base |
| FS01 | 2 GB | a few GB + data disk |
| CL01 (on demand) | 4 GB | about 20 GB |

With DC01 and FS01 running, close heavy apps on the host. Start CL01 only when you need it.
