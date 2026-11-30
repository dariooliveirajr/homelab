# DC01: Domain controller

> **Status:** M1 built (2026-11-30): AD DS, DNS, DHCP, AD Recycle Bin. M2 (OUs, users, groups) in progress.

Windows Server 2022 Standard (evaluation) Core with AD DS, DNS and DHCP for `lab.internal`. IP 10.10.10.10.

## Build

Admin PowerShell on the host, from the repo folder. Every script is safe to run twice.

1. Create the VM from the base image and start it:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\host\New-LabVM.ps1 -Name DC01 -Start
   ```
2. First start (OOBE) in `vmconnect localhost DC01`: region, keyboard, then a password for the local Administrator (password manager).
3. Name, static IP, DNS and time zone, over PowerShell Direct, then restart:
   ```powershell
   $cred = Get-Credential Administrator
   Invoke-Command -VMName DC01 -Credential $cred -FilePath .\scripts\common\Set-LabServerIdentity.ps1 -ArgumentList 'DC01', '10.10.10.10'
   Restart-VM DC01 -Force
   ```
4. Activate the evaluation (within 10 days of the first start):
   ```powershell
   Invoke-Command -VMName DC01 -Credential $cred { cscript //nologo C:\Windows\System32\slmgr.vbs /ato }
   ```
5. AD DS and the new forest. DC01 restarts by itself, so the command ends with a connection error:
   ```powershell
   $dsrm = Read-Host -AsSecureString 'DSRM password'
   Invoke-Command -VMName DC01 -Credential $cred -FilePath .\scripts\dc01\Install-LabForest.ps1 -ArgumentList $dsrm
   ```
6. Reverse DNS zone, DHCP and the AD Recycle Bin, now as the domain admin:
   ```powershell
   $cred = Get-Credential LAB\Administrator
   Invoke-Command -VMName DC01 -Credential $cred -FilePath .\scripts\dc01\Set-LabDC01Services.ps1
   ```

## Configuration

| Item | Value | Why |
| --- | --- | --- |
| Domain / NetBIOS | `lab.internal` / `LAB` | `.internal` is reserved for private use, so it never clashes with a public name (ADR-005) |
| Functional level | Windows Server 2016 (domain and forest) | The highest level Server 2022 offers |
| FSMO roles | All five on DC01 | Only DC |
| IP / gateway | 10.10.10.10/24, gateway 10.10.10.1 (host, WinNAT) | ADR-003 |
| DNS client | 127.0.0.1 and itself (set by the promotion) | A DC uses AD DNS |
| DNS forwarders | 1.1.1.1, 8.8.8.8 | Copied from the DNS settings before promotion; resolve internet names |
| Reverse zone | `10.10.10.in-addr.arpa`, AD-integrated, forest-wide | IP → name lookups |
| DHCP scope | 10.10.10.100–199, 8-day lease | .1–.99 stay static (runbook index IP plan) |
| DHCP options | 003 router 10.10.10.1, 006 DNS 10.10.10.10, 015 domain `lab.internal` | Clients must use the DC as DNS |
| DHCP authorisation | Authorised in AD | Unauthorised Windows DHCP servers stay inactive |
| AD Recycle Bin | Enabled (can't be turned off) | Restore deleted objects with their attributes and memberships |
| Activation | Evaluation, expires 29 May 2027 | `slmgr /xpr` |
| Time zone | W. Europe Standard Time | DC01 is the PDC Emulator, the domain's time source |

## Checks

From the host, no credentials needed:

```powershell
Test-NetConnection 10.10.10.10 -Port 389
Resolve-DnsName _ldap._tcp.dc._msdcs.lab.internal -Type SRV -Server 10.10.10.10
Resolve-DnsName microsoft.com -Server 10.10.10.10
Resolve-DnsName 10.10.10.10 -Server 10.10.10.10
```

Expected: port open, `dc01.lab.internal:389`, an internet address, `dc01.lab.internal`.

## Backup and restore

Not set up yet (M5): system state with Windows Server Backup to FS01, weekly copy to the pendrive.

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| `Invoke-Command -VMName` fails with an access or credential error after the promotion | The local account is gone; the DC only has domain accounts | Use `LAB\Administrator` |
| The first start after promotion takes several minutes ("Applying computer settings") | Normal: AD is initialising | Wait |
| Warnings during the promotion about NT 4.0 cryptography and DNS delegation | Normal for a new forest with a private name | None needed |
| Ping to 10.10.10.1 fails from DC01 | The host firewall (Public profile) blocks ICMP | Not a fault; test with `Resolve-DnsName` or `Test-NetConnection` instead |
