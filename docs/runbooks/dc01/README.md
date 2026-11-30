# DC01: Domain controller

> **Status:** M1 and M2 built (2026-11-30): AD DS, DNS, DHCP, AD Recycle Bin; OUs, users, groups, password policy, GPOs, helpdesk delegation. Testing the GPOs and the delegation from a client waits for CL01 (M4).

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
7. OU tree, groups and users (M2). The initial user password goes in the password manager; users must change it at first sign-in:
   ```powershell
   Invoke-Command -VMName DC01 -Credential $cred -FilePath .\scripts\dc01\New-LabADStructure.ps1
   $users = Import-Csv .\scripts\dc01\lab-users.csv
   $pw = Read-Host -AsSecureString 'Initial password for the lab users'
   Invoke-Command -VMName DC01 -Credential $cred -FilePath .\scripts\dc01\Import-LabUsers.ps1 -ArgumentList $users, $pw
   ```
8. Helpdesk delegation, password policy and GPOs:
   ```powershell
   Invoke-Command -VMName DC01 -Credential $cred -FilePath .\scripts\dc01\Grant-LabHelpdeskRights.ps1
   Invoke-Command -VMName DC01 -Credential $cred -FilePath .\scripts\dc01\Set-LabGroupPolicy.ps1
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

### Directory and policies (M2)

| Item | Value | Why |
| --- | --- | --- |
| OU tree | `OU=LAB` → Users (IT, Sales, Finance, HR), Groups, Computers, Servers, Admins; protected from deletion | GPOs and delegation need OUs, not the default containers |
| New computers | `redircmp` → `OU=Computers,OU=LAB` | Computer GPOs apply from the first start |
| Groups | `GG_<Dept>`, `GG_Helpdesk` (global); `DL_<Dept>_RW`, `DL_Public_RO`, `DL_Public_RW` (domain local) | AGDLP: permissions go only to DL groups |
| Users | 10 made-up users from `scripts/dc01/lab-users.csv`; must change the password at first sign-in | |
| Domain password policy | Length 12, complexity, history 24, never expires, lockout after 5 tries for 15 min (Default Domain Policy) | NIST / Microsoft baseline |
| `PSO - Admins` | Domain Admins: length 15, expires after 180 days | Stricter for privileged accounts |
| `Users - Desktop restrictions` | No Control Panel, registry editor or command prompt; linked to Sales, Finance, HR | IT keeps its tools |
| `Computers - Windows Update` | Install automatically every day at 03:00; linked to `OU=Computers` | |
| `Servers - Windows Update` | Download only, an admin installs; linked to `OU=Servers` | DCs get none: patched by hand, last |
| Helpdesk delegation | `GG_Helpdesk` on users below `OU=Users`: Reset Password, write pwdLastSet and lockoutTime | Least privilege; nothing on `OU=Admins` |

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
| A new user is left disabled after a failed import | `New-ADUser` creates the account before it sets the password; a rejected password leaves it disabled | Fixed in `Import-LabUsers.ps1` (it removes the half-created account). By hand: `Set-ADAccountPassword -Reset`, then `Enable-ADAccount` |
| Password policy half applied: lockout is new, length still 7 | `MaximumPasswordAge = 0` in `GptTmpl.inf` is invalid ("never" is `-1`); SceCli event 1202, 0x57 | Fixed in `Set-LabGroupPolicy.ps1`. Check `Get-ADDefaultDomainPasswordPolicy` after every change |
| Ping to 10.10.10.1 fails from DC01 | The host firewall (Public profile) blocks ICMP | Not a fault; test with `Resolve-DnsName` or `Test-NetConnection` instead |
