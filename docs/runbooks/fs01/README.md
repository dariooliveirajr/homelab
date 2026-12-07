# FS01: File server

> **Status:** built (2026-12-01): domain member, data disk, shares, web host running the WG intranet. Not yet: FSRM quotas and file screens, shadow copies, drive mapping, backup.

Windows Server 2022 Core with file shares, FSRM, IIS (WG intranet), later the backup target and the event collector. IP 10.10.10.11.

## Build

Admin PowerShell on the host, from the repo folder. Every script is safe to run twice.

1. Create the VM and finish the first start (OOBE) **at the console first**, before any script:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\host\New-LabVM.ps1 -Name FS01 -Start
   vmconnect.exe localhost FS01
   ```
2. Name, static IP, DNS = DC01, time zone, then restart; activate:
   ```powershell
   $local = Get-Credential Administrator
   Invoke-Command -VMName FS01 -Credential $local -FilePath .\scripts\common\Set-LabServerIdentity.ps1 -ArgumentList 'FS01', '10.10.10.11', '10.10.10.10'
   Restart-VM FS01 -Force
   Invoke-Command -VMName FS01 -Credential $local { cscript //nologo C:\Windows\System32\slmgr.vbs /ato }
   ```
3. Join the domain into `OU=Servers` (refuses a wrong or pending name), restart, set the time source:
   ```powershell
   $cred = Get-Credential LAB\Administrator
   Invoke-Command -VMName FS01 -Credential $local -FilePath .\scripts\common\Join-LabDomain.ps1 -ArgumentList $cred, 'FS01'
   Restart-VM FS01 -Force
   Invoke-Command -VMName FS01 -Credential $cred -FilePath .\scripts\common\Set-LabTimeSource.ps1
   ```
4. Data disk, shares, permissions, firewall:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\host\Add-LabDataDisk.ps1 -VMName FS01
   Invoke-Command -VMName FS01 -Credential $cred -FilePath .\scripts\fs01\Set-LabFileShares.ps1
   ```
5. Web host for the WG intranet, then deploy the app (ADR-009):
   ```powershell
   $mod = Read-Host -AsSecureString 'Moderation password for the WG intranet'
   Invoke-Command -VMName FS01 -Credential $cred -FilePath .\scripts\fs01\Install-LabWebHost.ps1 -ArgumentList $mod
   powershell -ExecutionPolicy Bypass -File .\scripts\host\Publish-WgIntranet.ps1
   ```

6. Optional: read-only copy for friends on Cloudflare (ADR-010), see [Read-only copy for friends](#read-only-copy-for-friends).

## Configuration

| Item | Value |
| --- | --- |
| IP / DNS / time | 10.10.10.11/24, DNS 10.10.10.10, time from DC01 (Hyper-V time provider off) |
| OU | `OU=Servers,OU=LAB` → GPO `Servers - Windows Update` |
| Data disk | `D:` "Data", NTFS, 20 GB dynamic VHDX |
| Shares | `\\FS01\Departments` (ABE), `\\FS01\Public` (ABE); share: Administrators Full, Authenticated Users Change |
| NTFS | only `DL_` groups; Modify on the contents, read + create on the department folder itself |
| Firewall | SMB-In and ping for Domain and Private; HTTP (TCP 80) |
| Web | IIS site `wg-intranet` on port 80, app pool `wg-intranet` (no .NET, always running), Node.js 22.14 under HttpPlatformHandler |
| App folders | code `D:\Apps\wg-intranet\releases\<id>` (read-only for IIS), data `D:\AppData\wg-intranet\data`, logs `...\logs` |
| App config | app pool environment variables (`DATA_DIR`, `WG_LOG_DIR`, limits incl. `WG_STIMMEN_PRO_STUNDE`, `WG_ADMIN_PASSWORD`) |

## Checks

```powershell
Test-NetConnection 10.10.10.11 -Port 445
(Invoke-WebRequest http://10.10.10.11/api/health -UseBasicParsing).Content     # {"ok":true}
Invoke-Command -VMName FS01 -Credential $cred { Import-Module WebAdministration; (Get-ItemProperty IIS:\Sites\wg-intranet).physicalPath }
```

## Read-only copy for friends

> **Status:** scripts written, not yet run (ADR-010).

A static snapshot of the intranet (posts, suggestions, photos without location data, no tokens) on Cloudflare Pages. Cloudflare Access lets in only the e-mail addresses on its list; friends get a one-time code by mail and need no account. Writing stays in the home Wi-Fi.

**Once, at Cloudflare** (details in the app repo, `docs/BETRIEB.md`): Pages project `wg-netten-von-oben` (Direct Upload), Zero Trust with One-time PIN, an Access application for the `pages.dev` address with an *Allow* policy for the friends' addresses and the longest session (1 month), an API token with only *Account - Cloudflare Pages - Edit*, and the account ID. The addresses and the token never go into this repo.

**Once, on the host** (admin PowerShell, homelab repo folder; FS01 must run a release that contains `server\export.js`):

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\host\Publish-WgSnapshot.ps1 -Setup -RegisterTask   # asks for FS01 admin, token, account ID
powershell -ExecutionPolicy Bypass -File .\scripts\host\Publish-WgSnapshot.ps1                        # first run by hand
```

**Checks:** open the `pages.dev` address in a private window: Cloudflare asks for an e-mail address; an allowed one gets a code and sees the start page with the "Nur Lesezugriff" stamp, photos and the date of the snapshot in the footer; any other address is refused. Task: `Get-ScheduledTaskInfo 'Homelab - WG intranet snapshot'`. Logs: `%LOCALAPPDATA%\homelab\logs\wg-snapshot-*.log`.

| Symptom | Cause | Fix |
| --- | --- | --- |
| "server\export.js fehlt" | FS01 runs an older release | deploy a current release (`Publish-WgIntranet.ps1`) |
| "Schema-Version ... nötig ist 3" | the new release has not started yet, so the database is not migrated | open the intranet once, run again |
| Log says FS01 is not running | the lab was off at run time | nothing to do; the next run catches up |
| wrangler: authentication error | token expired or wrong permission | new token, `-Setup` again |
| Task never runs | it runs only while the user is logged on | log on; or run by hand |

## Backup and restore

Not set up yet (M5). Must include `D:\AppData\wg-intranet` (SQLite database, uploads, secret) and the shares on `D:\Shares`.

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| Name is `WIN-…` after the join; wrong IP from DHCP | Scripts ran before OOBE was finished; OOBE reset name and network | Finish OOBE first. `Rename-Computer -DomainCredential`, run `Set-LabServerIdentity.ps1` again |
| Time source `VM IC Time Synchronization Provider` | Hyper-V gives the VM the host's clock | `Set-LabTimeSource.ps1` |
| Port 445 times out from the network | `New-SmbShare` doesn't open the firewall; built-in rules only cover Private/Public | `Set-LabFileShares.ps1` step 5 (rules for Domain and Private) |
| App: 500.19, IIS log `500 19 33` | `<handlers>` locked at server level (0x80070021) | Feature delegation for the site, in `Install-LabWebHost.ps1` |
| Deploy: `Join-Path : ... Laufwerk "D" ... nicht vorhanden` (drive D not found) | `Join-Path` in Windows PowerShell 5.1 checks the drive on the host, but the path is on FS01 | fixed in `Publish-WgIntranet.ps1` (`[IO.Path]::Combine`); pull the repo |
| App: health check fails, deploy rolls back | see `D:\AppData\wg-intranet\logs\node*.log` and the IIS log substatus | fix, deploy again |
